import AVFoundation
import CoreAudio
import XCTest
@testable import EcobeeCore

final class CaptureTests: XCTestCase {
    /// Amplitude of `frequency` in the left channel, and the RMS of everything else.
    private func analyse(_ s: [Int16], frequency: Double, rate: Double = 44_100) -> (amplitude: Double, residue: Double) {
        let n = s.count / 2
        var c = 0.0, q = 0.0
        for i in 0..<n {
            let p = 2 * .pi * frequency * Double(i) / rate
            c += Double(s[i * 2]) * cos(p); q += Double(s[i * 2]) * sin(p)
        }
        c *= 2 / Double(n); q *= 2 / Double(n)
        var e = 0.0
        for i in 0..<n {
            let p = 2 * .pi * frequency * Double(i) / rate
            let d = Double(s[i * 2]) - c * cos(p) - q * sin(p)
            e += d * d
        }
        return ((c * c + q * q).squareRoot(), (e / Double(n)).squareRoot())
    }

    private func sine(_ frequency: Double, rate: Double, frames: Int, from start: Int = 0, amplitude: Double = 0.5) -> [Float] {
        (0..<frames).flatMap { i -> [Float] in
            let v = Float(amplitude * sin(2 * .pi * frequency * Double(start + i) / rate))
            return [v, v]
        }
    }

    func testResamplerKeepsTonesAndRemovesWhatCannotBePlayed() {
        for (frequency, rate) in [(1000.0, 48_000.0), (15_000, 48_000), (1000, 96_000), (1000, 44_100)] {
            var out: [Int16] = []
            sine(frequency, rate: rate, frames: Int(rate)).withUnsafeBufferPointer {
                Resampler(inputRate: rate, outputRate: 44_100).process($0, step: rate / 44_100, into: &out)
            }
            let (amplitude, residue) = analyse(Array(out[2000..<82_000]), frequency: frequency)
            XCTAssertEqual(amplitude, 16_384, accuracy: 60, "\(frequency) Hz at \(rate)")
            XCTAssertLessThan(residue, 2, "\(frequency) Hz at \(rate)")
        }
        var out: [Int16] = []
        sine(30_000, rate: 96_000, frames: 96_000).withUnsafeBufferPointer {
            Resampler(inputRate: 96_000, outputRate: 44_100).process($0, step: 96_000 / 44_100, into: &out)
        }
        XCTAssertLessThan(out[2000..<80_000].map { abs(Int($0)) }.max()!, 4)
    }

    /// Two minutes with a capture clock 300 ppm off, both ways: no gaps, and the reserve stays level.
    func testReserveStaysLevelWhenTheClocksDiffer() {
        for ppm in [300.0, -300.0] {
            let buffer = CaptureBuffer(inputRate: 48_000)
            var pushed = 0, gaps = 0, primed = false
            for tick in 1...12_000 {
                let due = Int(Double(tick) * 480 * (1 + ppm / 1_000_000))
                while pushed + 512 <= due {
                    [Float](repeating: 0.1, count: 1024).withUnsafeBufferPointer { buffer.push($0) }
                    pushed += 512
                }
                let n = buffer.read(maxBytes: Timeline.blockBytes).count
                if n == Timeline.blockBytes { primed = true } else if primed { gaps += 1 }
            }
            XCTAssertEqual(gaps, 0, "\(ppm) ppm")
            XCTAssertEqual(Double(buffer.fillFrames), 4410, accuracy: 1500, "\(ppm) ppm")
        }
    }

    /// Captures a tone that is played only to a virtual audio device, so nothing can be heard.
    /// The terminal needs the System Audio Recording permission.
    func testCapturesWhatTheMacPlays() throws {
        let device = try XCTUnwrap(virtualOutput(), "Needs a virtual audio device such as BlackHole")
        let player = AVAudioEngine()
        var id = device
        let unit = try XCTUnwrap(player.outputNode.audioUnit)
        XCTAssertEqual(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, 4), noErr)
        var used = AudioObjectID(0), size = UInt32(4)
        AudioUnitGetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &used, &size)
        guard used == device else { return XCTFail("The tone would go to another device") }
        var n = 0
        let tone = AVAudioSourceNode(format: AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!) { _, _, frames, list in
            for buffer in UnsafeMutableAudioBufferListPointer(list) {
                let p = buffer.mData!.assumingMemoryBound(to: Float.self)
                for i in 0..<Int(frames) { p[i] = Float(0.01 * sin(2 * .pi * 997 * Double(n + i) / 48_000)) }
            }
            n += Int(frames)
            return noErr
        }
        player.attach(tone)
        player.connect(tone, to: player.mainMixerNode, format: nil)
        try player.start()
        defer { player.stop() }

        let source = SystemAudioSource()
        try source.start()
        defer { source.stop() }
        var data = Data()
        for _ in 0..<300 { usleep(10_000); data.append(source.read(maxBytes: Timeline.blockBytes)) }
        let samples = data.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        XCTAssertGreaterThan(samples.count, 2 * 44_100 * 2)
        // Short enough that the rate correction does not blur the tone.
        let (amplitude, residue) = analyse(Array(samples.suffix(8820)), frequency: 997)
        XCTAssertGreaterThan(amplitude, 100)
        XCTAssertLessThan(residue, amplitude / 5)
    }

    func testMacVolumeAndMuteScaleTheSliders() {
        XCTAssertEqual(MacVolume.Level(volume: 0.5, muted: false).applied(to: 80), 40)
        XCTAssertEqual(MacVolume.Level(volume: 0.5, muted: true).applied(to: 80), 0)
        XCTAssertEqual(MacVolume.Level(volume: nil, muted: false).applied(to: 80), 80)
    }

    /// Changes the volume and mute of a virtual device, which has no speaker, and puts them back.
    func testFollowsTheVolumeKeysOfADevice() throws {
        let device = try XCTUnwrap(virtualOutput(), "Needs a virtual audio device such as BlackHole")
        var volume = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                                mScope: kAudioObjectPropertyScopeOutput, mElement: 0)
        var mute = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute,
                                              mScope: kAudioObjectPropertyScopeOutput, mElement: 0)
        var oldVolume = Float32(0), oldMute = UInt32(0), size = UInt32(4)
        XCTAssertEqual(AudioObjectGetPropertyData(device, &volume, 0, nil, &size, &oldVolume), noErr)
        XCTAssertEqual(AudioObjectGetPropertyData(device, &mute, 0, nil, &size, &oldMute), noErr)
        defer {
            AudioObjectSetPropertyData(device, &volume, 0, nil, 4, &oldVolume)
            AudioObjectSetPropertyData(device, &mute, 0, nil, 4, &oldMute)
        }
        var seen: [MacVolume.Level] = []
        let follower = MacVolume(device: device) { seen.append($0) }
        var newVolume: Float32 = oldVolume > 0.5 ? 0.25 : 0.75, muted = UInt32(1), unmuted = UInt32(0)
        AudioObjectSetPropertyData(device, &volume, 0, nil, 4, &newVolume)
        AudioObjectSetPropertyData(device, &mute, 0, nil, 4, &unmuted)
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(follower.level.volume ?? -1, Double(newVolume), accuracy: 0.05)
        XCTAssertFalse(follower.level.muted)
        AudioObjectSetPropertyData(device, &mute, 0, nil, 4, &muted)
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertTrue(follower.level.muted)
        XCTAssertEqual(seen.last, follower.level)
    }

    private func virtualOutput() -> AudioObjectID? {
        func address(_ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
            .init(mSelector: s, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        }
        let system = AudioObjectID(kAudioObjectSystemObject)
        var a = address(kAudioHardwarePropertyDevices), size: UInt32 = 0
        AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size)
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / 4)
        AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids)
        return ids.first { id in
            var kind = address(kAudioDevicePropertyTransportType), value: UInt32 = 0, n = UInt32(4)
            var streams = address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput), bytes: UInt32 = 0
            return AudioObjectGetPropertyData(id, &kind, 0, nil, &n, &value) == noErr && value == kAudioDeviceTransportTypeVirtual
                && AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &bytes) == noErr && bytes > 0
        }
    }
}
