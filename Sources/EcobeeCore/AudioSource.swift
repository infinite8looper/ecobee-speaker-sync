import Foundation

/// Supplies 44.1 kHz stereo 16-bit PCM. Used only on the engine's queue.
public protocol AudioSource: AnyObject {
    /// Live sound cannot wait: what arrives while the speakers connect is dropped.
    var isLive: Bool { get }
    func start() throws
    func stop()
    /// Up to `maxBytes` bytes in whole frames; empty when there is nothing yet.
    func read(maxBytes: Int) -> Data
    func discardBacklog()
}
