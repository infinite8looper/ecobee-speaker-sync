import Foundation

/// Maps audio frames to the wall-clock instant at which every speaker plays them.
struct Timeline {
    static let sampleRate = 44_100
    static let bytesPerFrame = 4
    /// 441 frames are exactly 10 ms, so block boundaries are whole milliseconds.
    static let blockFrames = 441
    static let blockMs = 10
    static let blockBytes = blockFrames * bytesPerFrame

    let originUnixMs: Int
    private(set) var blocksProduced = 0

    init(originUnixMs: Int) { self.originUnixMs = originUnixMs }

    /// When the next block to be produced will be heard.
    var nextBlockUnixMs: Int { originUnixMs + blocksProduced * Self.blockMs }

    /// Blocks to produce now so that audio is written `leadMs` before it is heard.
    func blocksDue(nowMs: Int, leadMs: Int) -> Int {
        max(0, (nowMs + leadMs - nextBlockUnixMs) / Self.blockMs)
    }

    mutating func advance(blocks: Int) { blocksProduced += blocks }

    static func nowMs() -> Int {
        var t = timespec()
        clock_gettime(CLOCK_REALTIME, &t)
        return t.tv_sec * 1000 + t.tv_nsec / 1_000_000
    }
}
