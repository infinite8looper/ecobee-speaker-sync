import Foundation
import os

/// Streams to one speaker through one cliairplay process. Used only on the engine's queue.
final class Sender {
    enum State: Equatable { case connecting, ready, starting, playing, flushing, closedByReceiver, failed(String) }

    let speaker: Speaker
    private(set) var state = State.connecting
    private(set) var lastStart: (requestedMs: Int, actualMs: Int)?
    private(set) var realignments = 0
    private(set) var endedAtMs: Int?

    private var helper: Helper?
    private var commandFD: Int32 = -1
    private var audioFD: Int32 = -1
    private let commandPath: String
    private let audio = Pipe()
    private var queue = Data()
    private var stopping = false
    private var volume: Int
    private var sentVolume: Int?
    private var volumeSentAtMs = 0
    private static let log = Logger(subsystem: "io.github.infinite8looper.ecobee-speaker-sync", category: "sender")
    private static let maxQueuedBytes = Timeline.sampleRate * Timeline.bytesPerFrame * 4

    init(speaker: Speaker, tool: URL, volume: Int, on dispatchQueue: DispatchQueue) {
        self.speaker = speaker
        self.volume = volume
        commandPath = NSTemporaryDirectory() + "ecobee-speaker-sync-\(UUID().uuidString).pipe"
        guard mkfifo(commandPath, 0o600) == 0 else { fail("Could not create a control pipe"); return }
        // Read-write, so opening does not wait for the sender to open its end.
        commandFD = open(commandPath, O_RDWR | O_NONBLOCK | O_CLOEXEC)
        audioFD = audio.fileHandleForWriting.fileDescriptor
        _ = fcntl(audioFD, F_SETFL, fcntl(audioFD, F_GETFL) | O_NONBLOCK)
        _ = fcntl(audioFD, F_SETFD, FD_CLOEXEC)
        let arguments = speaker.senderArguments + [
            "--port", String(speaker.port), "--volume", String(volume),
            "--client-name", "Mac", "--cmdpipe", commandPath, speaker.address,
        ]
        do {
            helper = try Helper(executable: tool, arguments: arguments, stdin: audio, queue: dispatchQueue,
                                onLine: { [weak self] in self?.handle(line: $0) },
                                onExit: { [weak self] in self?.exited(status: $0) })
        } catch { fail(error.localizedDescription) }
    }

    deinit { close() }

    var isActive: Bool {
        switch state {
        case .failed, .closedByReceiver: false
        default: true
        }
    }

    /// Begins at the instant the next block written will be heard.
    func start(atUnixMs ms: Int, joining: Bool) {
        state = .starting
        send((joining ? "START_JOIN=1\n" : "") + "START_UNIX_MS=\(ms)\nACTION=START\n")
    }

    func write(_ block: Data) {
        guard state == .starting || state == .playing else { return }
        queue.append(block)
        drain()
        if queue.count > Self.maxQueuedBytes { fail("The speaker stopped accepting audio") }
    }

    func drain() {
        while !queue.isEmpty {
            let n = queue.withUnsafeBytes { Darwin.write(audioFD, $0.baseAddress!, $0.count) }
            if n > 0 { queue.removeFirst(n) } else { return }
        }
    }

    func setVolume(_ volume: Int) { self.volume = volume }

    /// Sends the latest volume, at most ten times a second. The first one goes out even if it is
    /// the starting volume, because the sender does not pass on a starting volume of 0.
    func syncVolume(_ now: Int) {
        guard isActive, state != .connecting, volume != sentVolume, now - volumeSentAtMs >= 100 else { return }
        sentVolume = volume
        volumeSentAtMs = now
        send("VOLUME=\(volume)\n")
    }

    func stop() {
        guard !stopping else { return }
        stopping = true
        send("ACTION=DISCONNECT\n")
        let helper = helper
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { helper?.terminate() }
    }

    func terminateNow() { helper?.terminate() }

    private func send(_ text: String) {
        guard commandFD >= 0 else { return }
        let bytes = Array(text.utf8)
        _ = Darwin.write(commandFD, bytes, bytes.count)
    }

    private func handle(line: String) {
        // Holds the speaker's answer to a volume change.
        if line.contains("volume ->") { Self.log.notice("\(line, privacy: .public)") }
        guard isActive, let status = SenderStatus(line: line) else { return }
        switch status {
        case .connected: break
        case .clock(let mode, let clock):
            if clock == "stalled" { fail("The speaker did not answer the shared clock"); return }
            if state == .connecting, mode == "ntp" || clock == "ready" { state = .ready }
        case .started(let requested, let actual):
            lastStart = (requested, actual)
            if abs(actual - requested) > 5, realignments < 3 {
                // It would play behind the group: flush, then join again at a later block.
                realignments += 1
                state = .flushing
                queue.removeAll()
                send("ACTION=FLUSH\n")
            } else { state = .playing }
        case .flushed: if state == .flushing { state = .ready }
        case .receiverClosed: state = .closedByReceiver; endedAtMs = Timeline.nowMs()
        case .error(let message): fail(message)
        }
    }

    private func exited(status: Int32) {
        if isActive, !stopping { fail("The AirPlay sender stopped (status \(status))") }
        close()
    }

    private func fail(_ message: String) {
        state = .failed(message)
        endedAtMs = Timeline.nowMs()
        helper?.terminate()
    }

    private func close() {
        if commandFD >= 0 { Darwin.close(commandFD); commandFD = -1 }
        unlink(commandPath)
    }
}
