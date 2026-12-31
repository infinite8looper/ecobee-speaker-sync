import Foundation

/// Stereo windowed-sinc resampler whose rate can change a little on every call.
final class Resampler {
    private static let taps = 48
    private static let phases = 512
    private let table: [Float]
    private var history: [Float]
    /// Position of the next output frame, in input frames from the start of `history`.
    private var position = 0.0

    init(inputRate: Double, outputRate: Double) {
        let taps = Self.taps, phases = Self.phases
        // Cut off just below the lower of the two Nyquist frequencies.
        let cutoff = min(1, outputRate / inputRate) * 0.93
        func bessel(_ x: Double) -> Double {
            var sum = 1.0, term = 1.0
            for k in 1..<30 { term *= (x / 2 / Double(k)) * (x / 2 / Double(k)); sum += term }
            return sum
        }
        var t = [Float](repeating: 0, count: (phases + 1) * taps)
        for p in 0...phases {
            var row = [Double](repeating: 0, count: taps)
            for i in 0..<taps {
                let x = Double(i - taps / 2 + 1) - Double(p) / Double(phases)
                let w = x / Double(taps / 2)
                let window = abs(w) >= 1 ? 0 : bessel(9 * (1 - w * w).squareRoot()) / bessel(9)
                let sinc = x == 0 ? 1 : sin(.pi * x * cutoff) / (.pi * x * cutoff)
                row[i] = sinc * cutoff * window
            }
            let gain = row.reduce(0, +)
            for i in 0..<taps { t[p * taps + i] = Float(row[i] / gain) }
        }
        table = t
        history = [Float](repeating: 0, count: taps * 2)
    }

    /// `step` is the number of input frames per output frame.
    func process(_ input: UnsafeBufferPointer<Float>, step: Double, into output: inout [Int16]) {
        history.append(contentsOf: input)
        let taps = Self.taps, frames = history.count / 2
        history.withUnsafeBufferPointer { h in
            table.withUnsafeBufferPointer { t in
                while Int(position) + taps <= frames {
                    let base = Int(position)
                    let exact = (position - Double(base)) * Double(Self.phases)
                    let phase = Int(exact), mix = Float(exact - Double(phase))
                    var left: Float = 0, right: Float = 0
                    for i in 0..<taps {
                        let a = t[phase * taps + i], c = a + (t[(phase + 1) * taps + i] - a) * mix
                        left += h[(base + i) * 2] * c
                        right += h[(base + i) * 2 + 1] * c
                    }
                    output.append(Self.sample(left))
                    output.append(Self.sample(right))
                    position += step
                }
            }
        }
        let used = min(Int(position), frames)
        history.removeFirst(used * 2)
        position -= Double(used)
    }

    private static func sample(_ x: Float) -> Int16 { Int16(max(-32768, min(32767, (x * 32768).rounded()))) }
}
