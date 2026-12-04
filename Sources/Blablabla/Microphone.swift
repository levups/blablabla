@preconcurrency import AVFoundation
import CoreAudio

/// The audio inputs, and the one Blablabla listens to: the system default, or one
/// picked in Settings. A picked one is kept by its UID (device IDs change when it
/// is plugged in again); while it is unplugged, the system default is used.
enum Microphone {
    struct Device: Hashable, Identifiable {
        /// The device's UID, stable across reconnections and restarts.
        let id: String
        let name: String
        let audioID: AudioDeviceID
    }

    private static let key = "microphone"
    private static let nameKey = "microphoneName"

    /// The UID of the microphone picked in Settings; nil follows the system default.
    /// A CoreAudio-made aggregate picked before they were hidden counts as none.
    static var selected: String? {
        get { UserDefaults.standard.string(forKey: key).flatMap { isSystemAggregate($0) ? nil : $0 } }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    /// The picked microphone's name, to show it while it is unplugged.
    static var selectedName: String? {
        get { UserDefaults.standard.string(forKey: nameKey) }
        set { UserDefaults.standard.set(newValue, forKey: nameKey) }
    }

    /// Every device with at least one input channel a person can pick, in CoreAudio's order.
    static func inputs() -> [Device] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            guard inputChannels(id) > 0, let uid = string(id, kAudioDevicePropertyDeviceUID),
                  isOffered(uid: uid, hidden: uint32(id, kAudioDevicePropertyIsHidden) == 1,
                            privateAggregate: isPrivateAggregate(id)),
                  let name = string(id, kAudioObjectPropertyName) else { return nil }
            return Device(id: uid, name: name, audioID: id)
        }
    }

    /// Whether a device belongs in the menu. CoreAudio makes private aggregates on the fly
    /// (AVAudioEngine does, in this very process): they are not microphones and vanish
    /// with their owner. Aggregates made in Audio MIDI Setup are public and stay.
    nonisolated static func isOffered(uid: String, hidden: Bool, privateAggregate: Bool) -> Bool {
        !hidden && !privateAggregate && !isSystemAggregate(uid)
    }

    /// CoreAudio's default-device aggregates (`CADefaultDeviceAggregate-<pid>-<n>`).
    nonisolated static func isSystemAggregate(_ uid: String) -> Bool {
        uid.hasPrefix("CADefaultDeviceAggregate")
    }

    /// The input macOS uses (System Settings › Sound › Input).
    static var defaultInput: AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != 0 else { return nil }
        return device
    }

    static var defaultName: String? { defaultInput.flatMap { string($0, kAudioObjectPropertyName) } }

    /// Points the engine's input at the picked microphone, or at the system default when
    /// none is picked or it is unplugged. Only while the engine is stopped.
    static func apply(to engine: AVAudioEngine) {
        let picked = selected.flatMap { uid in inputs().first { $0.id == uid } }
        guard var device = picked?.audioID ?? defaultInput else { return }
        let status: OSStatus? = engine.inputNode.withAudioUnit { unit in
            guard let unit else { return nil }
            var current = AudioDeviceID(0)
            var size = UInt32(MemoryLayout<AudioDeviceID>.size)
            AudioUnitGetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &current, &size)
            guard current != device else { return nil }
            return AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                        &device, UInt32(MemoryLayout<AudioDeviceID>.size))
        }
        guard let status else { return }
        let name = string(device, kAudioObjectPropertyName) ?? "?"
        Log.write(status == noErr ? "microphone: \(name)" : "microphone: can't switch to \(name) (\(status))")
    }

    private static func inputChannels(_ id: AudioDeviceID) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration, mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    /// An aggregate whose composition says private: made by a process for itself.
    private static func isPrivateAggregate(_ id: AudioDeviceID) -> Bool {
        guard uint32(id, kAudioDevicePropertyTransportType) == kAudioDeviceTransportTypeAggregate else { return false }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioAggregateDevicePropertyComposition, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFDictionary>?
        var size = UInt32(MemoryLayout<Unmanaged<CFDictionary>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr,
              let composition = value?.takeRetainedValue() as? [String: Any] else { return false }
        return (composition[kAudioAggregateDeviceIsPrivateKey] as? NSNumber)?.boolValue ?? false
    }

    private static func uint32(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    private static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }
}
