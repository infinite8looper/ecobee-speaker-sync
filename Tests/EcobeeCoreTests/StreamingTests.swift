import XCTest
@testable import EcobeeCore

/// Streams through the real sender to real AirPlay receivers (shairport-sync) that write
/// what they would play to a file, so these tests make no sound.
/// Needs `scripts/fetch-cliairplay.sh` and `brew install shairport-sync`.
final class StreamingTests: XCTestCase {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    static let sender = root.appendingPathComponent("build/helpers/cliairplay")

    private var folder: URL!
    private var receivers: [Process] = []
    private var engine: Engine?
    private var snapshot = Snapshot()
    typealias Snapshot = Engine.Snapshot
    private let lock = NSLock()

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: Self.sender.path),
                      "Run scripts/fetch-cliairplay.sh first")
    }

    override func tearDown() {
        engine?.stop()
        receivers.forEach { $0.terminate(); $0.waitUntilExit() }
        try? FileManager.default.removeItem(at: folder)
    }

    private static func brewTool(_ name: String) throws -> URL {
        let path = ["/opt/homebrew/bin/", "/usr/local/bin/"].map { $0 + name }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
        return URL(fileURLWithPath: try XCTUnwrap(path, "brew install \(name)"))
    }

    private func receiver(_ index: Int, basePort: Int, obeysVolume: Bool = false) throws -> (Speaker, URL) {
        let port = basePort + index
        let config = folder.appendingPathComponent("\(index).conf"), out = folder.appendingPathComponent("\(index).out")
        try """
        general = { name = "Rx\(port)"; port = \(port); udp_port_base = \(port + 1000 + index * 20);
          output_backend = "stdout"; interpolation = "basic"; ignore_volume_control = "\(obeysVolume ? "no" : "yes")"; };
        """.write(to: config, atomically: true, encoding: .utf8)
        FileManager.default.createFile(atPath: out.path, contents: nil)
        let p = Process()
        p.executableURL = try Self.brewTool("shairport-sync")
        p.arguments = ["-c", config.path]
        p.standardOutput = try FileHandle(forWritingTo: out)
        p.standardError = FileHandle.nullDevice
        try p.run()
        receivers.append(p)
        let speaker = Speaker(id: "rx\(index)", name: "Rx\(index)", address: "127.0.0.1", port: port, txt: [:],
                              overrideArguments: ["--protocol", "raop", "--et", "0,1", "--cn", "0,1"])
        return (speaker, out)
    }

    /// Noise, so that any position in it can be found again exactly.
    private func noise(seconds: Int) throws -> (Data, URL) {
        var data = Data(count: seconds * 176_400)
        data.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, $0.count) }
        let url = folder.appendingPathComponent("source.bin")
        try data.write(to: url)
        return (data, url)
    }

    /// Reads a file as it grows. Unlike captured audio, it waits for the speakers.
    private final class FileSource: AudioSource {
        let isLive = false
        private let url: URL
        private var handle: FileHandle?
        init(_ url: URL) { self.url = url }
        func start() throws { handle = try FileHandle(forReadingFrom: url) }
        func stop() { handle = nil }
        func read(maxBytes: Int) -> Data { (try? handle?.read(upToCount: maxBytes)) ?? Data() }
        func discardBacklog() {}
    }

    private func makeEngine(playing file: URL, idleTimeoutMs: Int = 20_000) -> Engine {
        let e = Engine(source: FileSource(file), senderTool: Self.sender, idleTimeoutMs: idleTimeoutMs) { [weak self] s in
            guard let self else { return }
            lock.withLock { self.snapshot = s }
        }
        engine = e
        return e
    }

    private func current() -> Snapshot { lock.withLock { snapshot } }

    private func waitUntil(_ what: String, timeout: Double = 12, _ condition: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > end { XCTFail("Timed out: \(what); \(current())"); return }
            usleep(50_000)
        }
    }

    func testGroupStartsTogetherAndAudioIsUnchanged() throws {
        let (a, outA) = try receiver(0, basePort: 5610), (b, outB) = try receiver(1, basePort: 5610)
        let (pcm, file) = try noise(seconds: 4)
        sleep(1)
        let e = makeEngine(playing: file)
        e.setSpeakers([(a, 50), (b, 50)])
        e.start()
        waitUntil("both playing") { current().speakers == ["rx0": .playing, "rx1": .playing] }
        let reports = e.startReports()
        XCTAssertEqual(reports["rx0"]?.actualMs, reports["rx1"]?.actualMs)
        XCTAssertEqual(reports["rx0"]?.actualMs, reports["rx0"]?.requestedMs)
        sleep(6)
        for out in [outA, outB] {
            let heard = try Data(contentsOf: out)
            XCTAssertNotNil(heard.range(of: pcm), "the 4 s must arrive complete and bit for bit")
        }
    }

    func testLateSpeakerJoinsAtTheRightPlace() throws {
        let (a, _) = try receiver(0, basePort: 5630), (b, outB) = try receiver(1, basePort: 5630)
        let (pcm, file) = try noise(seconds: 9)
        sleep(1)
        let e = makeEngine(playing: file)
        e.setSpeakers([(a, 50)])
        e.start()
        waitUntil("first playing") { current().speakers["rx0"] == .playing }
        sleep(1)
        e.setSpeakers([(a, 50), (b, 50)])
        waitUntil("second playing") { current().speakers["rx1"] == .playing }
        let reports = e.startReports()
        let first = try XCTUnwrap(reports["rx0"]), second = try XCTUnwrap(reports["rx1"])
        XCTAssertEqual(second.actualMs, second.requestedMs)
        sleep(4)
        // What the second speaker plays first must be what the first plays at that instant.
        let offset = (second.actualMs - first.actualMs) / 10 * Timeline.blockBytes
        XCTAssertGreaterThan(offset, 0)
        let heard = try Data(contentsOf: outB)
        XCTAssertNotNil(heard.range(of: pcm[offset..<(offset + 176_400)]))
        XCTAssertNil(heard.range(of: pcm[(offset - 64)..<offset]), "nothing earlier may be played")
    }

    func testReleasesSpeakersAfterAPauseAndResumes() throws {
        let (a, out) = try receiver(0, basePort: 5650)
        let (_, file) = try noise(seconds: 1)
        sleep(1)
        let e = makeEngine(playing: file, idleTimeoutMs: 3000)
        e.setSpeakers([(a, 50)])
        e.start()
        waitUntil("playing") { current().speakers["rx0"] == .playing }
        waitUntil("released") { current().phase == .resting && current().speakers.isEmpty }
        var more = Data(count: 176_400)
        more.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, $0.count) }
        let h = try FileHandle(forWritingTo: file)
        try h.seekToEnd()
        try h.write(contentsOf: more)
        waitUntil("playing again") { current().speakers["rx0"] == .playing }
        waitUntil("resumed audio heard") { ((try? Data(contentsOf: out))?.range(of: more)) != nil }
    }

    func testUnreachableSpeakerDoesNotStopTheOthers() throws {
        let (a, out) = try receiver(0, basePort: 5670)
        let (pcm, file) = try noise(seconds: 2)
        sleep(1)
        let gone = Speaker(id: "gone", name: "Gone", address: "127.0.0.1", port: 5699, txt: [:],
                           overrideArguments: ["--protocol", "raop", "--et", "0,1", "--cn", "0,1"])
        let e = makeEngine(playing: file)
        e.setSpeakers([(a, 50), (gone, 50)])
        e.start()
        waitUntil("playing") { current().speakers["rx0"] == .playing }
        waitUntil("failure shown") { if case .failed = current().speakers["gone"] { true } else { false } }
        waitUntil("audio heard") { ((try? Data(contentsOf: out))?.range(of: pcm)) != nil }
    }

    /// Loudness (RMS) of the last second that the receiver would have played.
    private func loudness(_ out: URL) throws -> Double {
        let data = try Data(contentsOf: out)
        let samples = Data(data.dropLast(data.count % 4).suffix(176_400)).withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        return (samples.reduce(0) { $0 + Double($1) * Double($1) } / Double(max(1, samples.count))).squareRoot()
    }

    func testVolumeChangesReachTheSpeakerWhilePlaying() throws {
        let (a, out) = try receiver(0, basePort: 5730, obeysVolume: true)
        let (_, file) = try noise(seconds: 20)
        sleep(1)
        let e = makeEngine(playing: file)
        e.setSpeakers([(a, 0)])
        e.start()
        waitUntil("playing") { current().speakers["rx0"] == .playing }
        sleep(3)
        // The receiver adds dither of about 0.7 even when muted.
        XCTAssertLessThan(try loudness(out), 2, "a speaker that starts at 0 must be silent")
        // Many quick changes, as when a slider is dragged: the last one must win.
        for v in 1...100 { e.setSpeakers([(a, v)]); usleep(3000) }
        sleep(3)
        let full = try loudness(out)
        XCTAssertGreaterThan(full, 10_000)
        e.setSpeakers([(a, 40)])
        sleep(3)
        let low = try loudness(out)
        XCTAssertGreaterThan(low, 0)
        XCTAssertLessThan(low, full / 3)
        e.setSpeakers([(a, 0)])
        sleep(3)
        XCTAssertLessThan(try loudness(out), 2)
    }

    /// Turning the engine off must release the source, or the Mac would stay muted.
    func testStoppingReleasesTheSource() throws {
        let (a, _) = try receiver(0, basePort: 5690)
        sleep(1)
        let source = CountingSource()
        let e = Engine(source: source, senderTool: Self.sender) { _ in }
        engine = e
        e.start()
        usleep(200_000)
        XCTAssertFalse(source.running, "nothing may be captured while no speaker is chosen")
        e.setSpeakers([(a, 50)])
        usleep(200_000)
        XCTAssertTrue(source.running)
        e.setSpeakers([])
        usleep(200_000)
        XCTAssertFalse(source.running)
        e.setSpeakers([(a, 50)])
        usleep(200_000)
        e.stop()
        XCTAssertFalse(source.running)
    }

    private final class CountingSource: AudioSource {
        let isLive = true
        private(set) var running = false
        func start() { running = true }
        func stop() { running = false }
        func read(maxBytes: Int) -> Data { Data(count: maxBytes) }
        func discardBacklog() {}
    }
}
