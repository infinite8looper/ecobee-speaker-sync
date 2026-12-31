import Foundation

/// Reads PCM from one source process and plays it on every wanted speaker at the same instant.
public final class Engine: @unchecked Sendable {
    public struct Command: Sendable {
        public let executable: URL
        public let arguments: [String]
        public init(executable: URL, arguments: [String]) {
            self.executable = executable
            self.arguments = arguments
        }

        /// librespot as a Spotify Connect speaker. It keeps no Spotify credentials on disk.
        public static func librespot(at url: URL, name: String) -> Command {
            Command(executable: url, arguments: [
                "--name", name, "--backend", "pipe", "--format", "S16", "--bitrate", "320",
                "--device-type", "speaker", "--group",
                "--disable-audio-cache", "--disable-credential-cache",
            ])
        }
    }

    public enum Phase: Equatable, Sendable { case stopped, waiting, connecting, playing }

    public enum SpeakerState: Equatable, Sendable {
        case connecting, playing, usedByAnotherApp, failed(String)
    }

    public struct Snapshot: Equatable, Sendable {
        public var phase: Phase = .stopped
        public var sourceRunning = false
        public var speakers: [String: SpeakerState] = [:]
        public init() {}
    }

    struct Target { let speaker: Speaker; var volume: Int }

    /// How long before it is heard audio is handed to the senders.
    static let leadMs = 1500
    static let connectTimeoutMs = 10_000
    static let retryMs = 5_000

    private let queue = DispatchQueue(label: "engine", qos: .userInteractive)
    private let sourceCommand: Command
    private let senderTool: URL
    private let idleTimeoutMs: Int
    private let onChange: @Sendable (Snapshot) -> Void

    private var timer: DispatchSourceTimer?
    private var source: Helper?
    private var sourcePipe: Pipe?
    private var sourceEndedAtMs: Int?
    private var pending = Data()
    private var clockHelper: Helper?
    private var targets: [String: Target] = [:]
    private var senders: [String: Sender] = [:]
    private var timeline: Timeline?
    private var connectingSinceMs: Int?
    private var lastAudioMs = 0
    private var activity: NSObjectProtocol?
    private var last = Snapshot()

    public init(source: Command, senderTool: URL, idleTimeoutMs: Int = 20_000,
                onChange: @escaping @Sendable (Snapshot) -> Void) {
        signal(SIGPIPE, SIG_IGN)
        sourceCommand = source
        self.senderTool = senderTool
        self.idleTimeoutMs = idleTimeoutMs
        self.onChange = onChange
    }

    public func start() {
        queue.async { [self] in
            guard timer == nil else { return }
            let t = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
            t.schedule(deadline: .now(), repeating: .milliseconds(10), leeway: .milliseconds(1))
            t.setEventHandler { [weak self] in self?.tick() }
            timer = t
            t.resume()
        }
    }

    /// Stops playback and every child process before returning.
    public func stop() {
        queue.sync {
            timer?.cancel()
            timer = nil
            senders.values.forEach { $0.stop() }
            source?.terminate()
            source = nil
        }
        // Lets the speakers hear the disconnect before the processes end.
        usleep(300_000)
        queue.sync {
            senders.values.forEach { $0.terminateNow() }
            endSession()
            publish()
        }
    }

    /// The speakers that should play, with their volumes (0-100).
    public func setSpeakers(_ wanted: [(speaker: Speaker, volume: Int)]) {
        queue.async { [self] in
            var next: [String: Target] = [:]
            for w in wanted { next[w.speaker.id] = Target(speaker: w.speaker, volume: w.volume) }
            for (id, sender) in senders {
                guard let target = next[id], target.speaker.address == sender.speaker.address,
                      target.speaker.port == sender.speaker.port else {
                    sender.stop()
                    senders[id] = nil
                    continue
                }
                if target.volume != targets[id]?.volume { sender.setVolume(target.volume) }
            }
            targets = next
            if senders.isEmpty, targets.isEmpty { endSession() }
        }
    }

    /// Start reports per speaker, for checking alignment.
    func startReports() -> [String: (requestedMs: Int, actualMs: Int)] {
        queue.sync { senders.compactMapValues { $0.lastStart } }
    }

    private func tick() {
        let now = Timeline.nowMs()
        keepSourceRunning(now)
        if timeline != nil { play(now) }
        else if connectingSinceMs != nil { connect(now) }
        else if !targets.isEmpty, fillPending(upTo: Timeline.blockBytes) {
            connectingSinceMs = now
            lastAudioMs = now
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleSystemSleepDisabled, .latencyCritical], reason: "Playing Spotify")
            connect(now)
        }
        publish()
    }

    private func keepSourceRunning(_ now: Int) {
        guard source == nil, now - (sourceEndedAtMs ?? 0) > 3000 else { return }
        let pipe = Pipe()
        do {
            source = try Helper(executable: sourceCommand.executable, arguments: sourceCommand.arguments,
                                stdout: pipe, queue: queue, onLine: { _ in },
                                onExit: { [weak self] _ in
                                    self?.source = nil
                                    self?.sourceEndedAtMs = Timeline.nowMs()
                                })
            let fd = pipe.fileHandleForReading.fileDescriptor
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
            sourcePipe = pipe
        } catch { sourceEndedAtMs = now }
    }

    /// Reads what the source has, up to `count` bytes held. False when nothing is held.
    private func fillPending(upTo count: Int) -> Bool {
        guard let fd = sourcePipe?.fileHandleForReading.fileDescriptor else { return !pending.isEmpty }
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while pending.count < count {
            let n = read(fd, &buffer, min(buffer.count, count - pending.count))
            if n <= 0 { break }
            pending.append(contentsOf: buffer[0..<n])
        }
        return !pending.isEmpty
    }

    /// Creates missing senders, and replaces failed ones after a pause.
    private func ensureSenders(_ now: Int) {
        for (id, target) in targets {
            if let existing = senders[id] {
                guard case .failed = existing.state, now - (existing.endedAtMs ?? now) > Self.retryMs else { continue }
            }
            if target.speaker.usesSharedClock, clockHelper == nil {
                clockHelper = try? Helper(executable: senderTool, arguments: ["--ptp-daemon"], queue: queue,
                                          onLine: { _ in }, onExit: { [weak self] _ in self?.clockHelper = nil })
            }
            senders[id] = Sender(speaker: target.speaker, tool: senderTool, volume: target.volume, on: queue)
        }
    }

    /// Waits for the whole group, so that everything starts together.
    private func connect(_ now: Int) {
        ensureSenders(now)
        let ready = senders.values.filter { $0.state == .ready }
        let waiting = senders.values.contains { $0.state == .connecting }
        guard !ready.isEmpty, !waiting || now - (connectingSinceMs ?? now) > Self.connectTimeoutMs else { return }
        let line = Timeline(originUnixMs: now + Self.leadMs)
        ready.forEach { $0.start(atUnixMs: line.originUnixMs, joining: false) }
        timeline = line
        connectingSinceMs = nil
        lastAudioMs = now
    }

    private func play(_ now: Int) {
        guard var line = timeline else { return }
        ensureSenders(now)
        let due = line.blocksDue(nowMs: now, leadMs: Self.leadMs)
        // The Mac slept or stalled: the old timeline cannot be caught up.
        if due * Timeline.blockMs > Self.leadMs { endSession(); return }
        for _ in 0..<due {
            for sender in senders.values where sender.state == .ready {
                sender.start(atUnixMs: line.nextBlockUnixMs, joining: true)
            }
            if fillPending(upTo: Timeline.blockBytes) { lastAudioMs = now }
            // While Spotify is paused the stream continues as silence, which keeps the group aligned.
            var block = pending
            pending.removeAll(keepingCapacity: true)
            let partial = block.count % Timeline.bytesPerFrame
            if partial != 0 { pending = Data(block.suffix(partial)); block.removeLast(partial) }
            block.append(Data(count: Timeline.blockBytes - block.count))
            senders.values.forEach { $0.write(block) }
            line.advance(blocks: 1)
        }
        senders.values.forEach { $0.drain() }
        timeline = line
        if now - lastAudioMs > idleTimeoutMs { endSession() }
    }

    private func endSession() {
        senders.values.forEach { $0.stop() }
        senders.removeAll()
        timeline = nil
        connectingSinceMs = nil
        let clock = clockHelper
        clockHelper = nil
        clock?.terminate()
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    private func publish() {
        var s = Snapshot()
        s.sourceRunning = source != nil
        s.phase = timer == nil ? .stopped : timeline != nil ? .playing : connectingSinceMs != nil ? .connecting : .waiting
        s.speakers = senders.mapValues {
            switch $0.state {
            case .playing: .playing
            case .closedByReceiver: .usedByAnotherApp
            case .failed(let m): .failed(m)
            default: .connecting
            }
        }
        if s != last { last = s; onChange(s) }
    }
}
