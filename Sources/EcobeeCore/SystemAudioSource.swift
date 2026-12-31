import AudioToolbox
import CoreAudio
import Foundation

/// Captures everything the Mac plays, and mutes the Mac's own output while doing so.
public final class SystemAudioSource: AudioSource {
    public struct CaptureError: LocalizedError {
        let step: String, status: OSStatus
        public var errorDescription: String? { "Could not capture the Mac's audio (\(step), \(status))" }
    }

    public let isLive = true
    private let queue = DispatchQueue(label: "capture", qos: .userInteractive)
    private let lock = NSLock()
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var procedure: AudioDeviceIOProcID?
    private var buffer: CaptureBuffer?
    private var outputListener: AudioObjectPropertyListenerBlock?

    public init() {}
    deinit { stop() }

    public func start() throws {
        stop()
        do { try open() } catch { stop(); throw error }
        // The capture format follows the output device, so start over when that changes.
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            close()
            try? open()
        }
        var address = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, listener)
        outputListener = listener
    }

    public func stop() {
        if let listener = outputListener {
            var address = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, listener)
            outputListener = nil
        }
        queue.sync { close() }
    }

    public func read(maxBytes: Int) -> Data { lock.withLock { buffer }?.read(maxBytes: maxBytes) ?? Data() }
    public func discardBacklog() { lock.withLock { buffer }?.discardBacklog() }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        .init(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private func check(_ status: OSStatus, _ step: String) throws {
        if status != noErr { throw CaptureError(step: step, status: status) }
    }

    private func open() throws {
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        description.name = "Ecobee Speaker Sync"
        description.isPrivate = true
        description.muteBehavior = .mutedWhenTapped
        try check(AudioHardwareCreateProcessTap(description, &tap), "tap")

        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout.size(ofValue: format))
        var address = Self.address(kAudioTapPropertyFormat)
        try check(AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &format), "format")
        guard format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mBitsPerChannel == 32,
              format.mChannelsPerFrame == 2, format.mSampleRate > 0 else {
            throw CaptureError(step: "unexpected format", status: 0)
        }
        let capture = CaptureBuffer(inputRate: format.mSampleRate)
        lock.withLock { buffer = capture }

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Ecobee Speaker Sync",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString]],
        ]
        try check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &device), "device")
        try check(AudioDeviceCreateIOProcIDWithBlock(&procedure, device, queue) { _, input, _, _, _ in
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            if buffers.count == 1, let data = buffers[0].mData {
                capture.push(UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self),
                                                 count: Int(buffers[0].mDataByteSize) / 4))
            } else if buffers.count == 2, let l = buffers[0].mData, let r = buffers[1].mData {
                let left = l.assumingMemoryBound(to: Float.self), right = r.assumingMemoryBound(to: Float.self)
                let mixed = (0..<Int(buffers[0].mDataByteSize) / 4).flatMap { [left[$0], right[$0]] }
                mixed.withUnsafeBufferPointer { capture.push($0) }
            }
        }, "callback")
        try check(AudioDeviceStart(device, procedure), "start")
    }

    private func close() {
        if let procedure {
            AudioDeviceStop(device, procedure)
            AudioDeviceDestroyIOProcID(device, procedure)
        }
        procedure = nil
        if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device) }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        device = AudioObjectID(kAudioObjectUnknown)
        tap = AudioObjectID(kAudioObjectUnknown)
        lock.withLock { buffer = nil }
    }
}
