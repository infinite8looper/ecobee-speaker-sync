import AudioToolbox
import CoreAudio
import Foundation

/// Follows the volume and mute of the Mac's output device, which the volume keys change.
/// Captured audio is taken before they apply, so they have to be passed on separately.
public final class MacVolume {
    public struct Level: Equatable, Sendable {
        /// 0-1, or nil when the output device has no volume control.
        public var volume: Double?
        public var muted: Bool
        public init(volume: Double?, muted: Bool) {
            self.volume = volume
            self.muted = muted
        }

        /// Loudness for a speaker whose own slider is at `slider` (0-100).
        public func applied(to slider: Double) -> Int {
            muted ? 0 : Int((slider * (volume ?? 1)).rounded())
        }
    }

    public private(set) var level = Level(volume: nil, muted: false)
    private let fixedDevice: AudioObjectID?
    private let onChange: (Level) -> Void
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var deviceListener: AudioObjectPropertyListenerBlock?
    private var defaultListener: AudioObjectPropertyListenerBlock?

    private static let system = AudioObjectID(kAudioObjectSystemObject)
    private static let levelProperties = [
        address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput),
        address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput),
    ]

    /// Reports changes on the main queue. Follows the default output unless `device` is given.
    public init(device: AudioObjectID? = nil, onChange: @escaping (Level) -> Void) {
        fixedDevice = device
        self.onChange = onChange
        if device == nil {
            let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.follow() }
            var a = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
            AudioObjectAddPropertyListenerBlock(Self.system, &a, .main, listener)
            defaultListener = listener
        }
        follow()
    }

    deinit {
        unfollow()
        if let defaultListener {
            var a = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
            AudioObjectRemovePropertyListenerBlock(Self.system, &a, .main, defaultListener)
        }
    }

    private func follow() {
        unfollow()
        device = fixedDevice ?? Self.read(Self.system, Self.address(kAudioHardwarePropertyDefaultOutputDevice),
                                          AudioObjectID(kAudioObjectUnknown)) ?? AudioObjectID(kAudioObjectUnknown)
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.update() }
        for var a in Self.levelProperties { AudioObjectAddPropertyListenerBlock(device, &a, .main, listener) }
        deviceListener = listener
        update()
    }

    private func unfollow() {
        guard let deviceListener else { return }
        for var a in Self.levelProperties { AudioObjectRemovePropertyListenerBlock(device, &a, .main, deviceListener) }
        self.deviceListener = nil
    }

    private func update() {
        let new = Level(volume: Self.read(device, Self.levelProperties[0], Float32(0)).map(Double.init),
                        muted: Self.read(device, Self.levelProperties[1], UInt32(0)) == 1)
        if new != level { level = new; onChange(new) }
    }

    private static func address(_ s: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        .init(mSelector: s, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func read<T: BitwiseCopyable>(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ initial: T) -> T? {
        var a = address, value = initial, size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(object, &a, 0, nil, &size, &value) == noErr ? value : nil
    }
}
