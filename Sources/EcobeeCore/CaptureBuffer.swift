import Foundation

/// Converts captured audio to the output rate and holds a small reserve. The capture clock and
/// the playback clock differ slightly, so the conversion rate follows the size of the reserve.
final class CaptureBuffer {
    static let targetFrames = 4410
    private static let maxFrames = 22_050
    private static let maxCorrection = 0.001

    private let lock = NSLock()
    private var resampler: Resampler
    private var inputRate: Double
    private var samples: [Int16] = []
    private var averageFill = Double(targetFrames)
    private var primed = false

    init(inputRate: Double) {
        self.inputRate = inputRate
        resampler = Resampler(inputRate: inputRate, outputRate: Double(Timeline.sampleRate))
    }

    var fillFrames: Int { lock.withLock { samples.count / 2 } }

    /// Interleaved stereo.
    func push(_ input: UnsafeBufferPointer<Float>) {
        lock.withLock {
            averageFill += (Double(samples.count / 2) - averageFill) * 0.01
            let error = (averageFill - Double(Self.targetFrames)) / Double(Self.targetFrames)
            let correction = max(-Self.maxCorrection, min(Self.maxCorrection, error * 0.002))
            resampler.process(input, step: inputRate / Double(Timeline.sampleRate) * (1 + correction), into: &samples)
            if samples.count / 2 > Self.maxFrames { trim() }
            if samples.count / 2 >= Self.targetFrames { primed = true }
        }
    }

    func read(maxBytes: Int) -> Data {
        lock.withLock {
            guard primed else { return Data() }
            let count = min(maxBytes / Timeline.bytesPerFrame * 2, samples.count)
            if count == samples.count { primed = false; averageFill = Double(Self.targetFrames) }
            let data = samples.withUnsafeBufferPointer { Data(buffer: UnsafeBufferPointer(rebasing: $0[0..<count])) }
            samples.removeFirst(count)
            return data
        }
    }

    func discardBacklog() { lock.withLock { trim() } }

    private func trim() {
        samples.removeFirst(max(0, samples.count - Self.targetFrames * 2))
        averageFill = Double(Self.targetFrames)
    }
}
