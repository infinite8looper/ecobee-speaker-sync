import Foundation

/// Plays one audio source on every wanted speaker at the same instant.
public final class Engine: @unchecked Sendable {
    public enum Phase: Equatable, Sendable {
        case stopped, noSpeakers, connecting, playing
        /// The speakers were released after a long silence. Sound brings them back.
        case resting
    }

    public enum SpeakerState: Equatable, Sendable {
        case connecting, playing, usedByAnotherApp, failed(String)
    }

    public struct Snapshot: Equatable, Sendable {
        public var phase: Phase = .stopped
        /// Sound was captured in the last two seconds.
        public var hasSound = false
        public var sourceError: String?
        public var speakers: [String: SpeakerState] = [:]
        public init() {}
    }

    struct Target { let speaker: Speaker; var volume: Int }

    /// How long before it is heard audio is handed to the senders.
    static let leadMs = 1500
    static let connectTimeoutMs = 10_000
    static let retryMs = 5_000

    private let queue = DispatchQueue(label: "engine", qos: .userInteractive)
    private let source: AudioSource
    private let senderTool: URL
    private let idleTimeoutMs: Int
    private let onChange: @Sendable (Snapshot) -> Void

    private var timer: DispatchSourceTimer?
    private var sourceRunning = false
    private var sourceError: String?
    private var sourceRetryMs = 0
    private var resting = false
    private var pending = Data()
    private var clockHelper: Helper?
    private var targets: [String: Target] = [:]
    private var senders: [String: Sender] = [:]
    private var timeline: Timeline?
    private var connectingSinceMs: Int?
    private var lastAudioMs = 0
    private var silentSinceMs = 0
    private var activity: NSObjectProtocol?
    private var last = Snapshot()

    public init(source: AudioSource, senderTool: URL, idleTimeoutMs: Int = 600_000,
                onChange: @escaping @Sendable (Snapshot) -> Void) {
        signal(SIGPIPE, SIG_IGN)
        self.source = source
        self.senderTool = senderTool
        self.idleTimeoutMs = idleTimeoutMs
        self.onChange = onChange
    }

    public func start() {
        queue.async { [self] in
            guard timer == nil else { return }
            resting = false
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
            stopSource()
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
                sender.setVolume(target.volume)
            }
            targets = next
            if targets.isEmpty { endSession(); stopSource() }
        }
    }

    /// Start reports per speaker, for checking alignment.
    func startReports() -> [String: (requestedMs: Int, actualMs: Int)] {
        queue.sync { senders.compactMapValues { $0.lastStart } }
    }

    private func tick() {
        let now = Timeline.nowMs()
        if !targets.isEmpty { startSource(now) }
        if timeline != nil { play(now) }
        else if connectingSinceMs != nil { connect(now) }
        else if sourceRunning, !resting || hearsSound(now) {
            resting = false
            connectingSinceMs = now
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleSystemSleepDisabled, .latencyCritical], reason: "Playing on ecobees")
            connect(now)
        }
        senders.values.forEach { $0.syncVolume(now) }
        publish()
    }

    private func startSource(_ now: Int) {
        guard !sourceRunning, now >= sourceRetryMs else { return }
        do {
            try source.start()
            sourceRunning = true
            sourceError = nil
        } catch {
            sourceError = error.localizedDescription
            sourceRetryMs = now + 3000
        }
    }

    /// Also gives the Mac its own sound back.
    private func stopSource() {
        if sourceRunning { source.stop() }
        sourceRunning = false
        pending.removeAll()
        resting = false
        lastAudioMs = 0
    }

    /// Reads up to one block into `pending`, and notes whether it holds any sound.
    private func fillPending(_ now: Int) {
        let data = source.read(maxBytes: Timeline.blockBytes - pending.count)
        if data.contains(where: { $0 != 0 }) { lastAudioMs = now }
        pending.append(data)
    }

    private func hearsSound(_ now: Int) -> Bool {
        if source.isLive { pending.removeAll() }
        fillPending(now)
        return lastAudioMs == now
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
        silentSinceMs = now
        if source.isLive { source.discardBacklog(); pending.removeAll() }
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
            fillPending(now)
            // When nothing plays the stream continues as silence, which keeps the group aligned.
            var block = pending
            pending.removeAll(keepingCapacity: true)
            block.append(Data(count: Timeline.blockBytes - block.count))
            senders.values.forEach { $0.write(block) }
            line.advance(blocks: 1)
        }
        senders.values.forEach { $0.drain() }
        timeline = line
        if now - max(lastAudioMs, silentSinceMs) > idleTimeoutMs { endSession(); resting = true }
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
        s.hasSound = Timeline.nowMs() - lastAudioMs < 2000
        s.sourceError = sourceError
        s.phase = timer == nil ? .stopped : targets.isEmpty ? .noSpeakers
            : timeline != nil ? .playing : resting ? .resting : .connecting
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
