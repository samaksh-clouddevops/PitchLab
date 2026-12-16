import Foundation
import CoreAudio
import AudioToolbox

public struct AudioDeviceDescriptor: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let hasInput: Bool
    public let hasOutput: Bool

    public init(id: String, name: String, hasInput: Bool, hasOutput: Bool) {
        self.id = id
        self.name = name
        self.hasInput = hasInput
        self.hasOutput = hasOutput
    }
}

public enum AudioDeviceManager {
    public static var defaultInputDeviceID: AudioDeviceID? {
        defaultDeviceID(kAudioHardwarePropertyDefaultInputDevice)
    }

    private static func defaultDeviceID(_ selector: AudioObjectPropertySelector) -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioDeviceID(0)
        var byteCount = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &byteCount, &deviceID) == noErr,
              deviceID != kAudioObjectUnknown else { return nil }
        return deviceID
    }

    /// Resolve system defaults when opening Settings and starting each capture.
    public static func timingKey(input: String, output: String) -> String {
        func uid(_ selection: String, _ selector: AudioObjectPropertySelector) -> String {
            guard selection.isEmpty, let id = defaultDeviceID(selector) else { return selection }
            return stringProperty(id, selector: kAudioDevicePropertyDeviceUID) ?? selection
        }
        return PracticeCaptureTiming.settingsKey(
            input: uid(input, kAudioHardwarePropertyDefaultInputDevice),
            output: uid(output, kAudioHardwarePropertyDefaultOutputDevice))
    }

    public static func devices() -> [AudioDeviceDescriptor] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var byteCount: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &byteCount) == noErr else { return [] }
        let count = Int(byteCount) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &byteCount, &deviceIDs) == noErr else { return [] }
        return deviceIDs.compactMap { deviceID in
            guard let id = stringProperty(deviceID, selector: kAudioDevicePropertyDeviceUID),
                  let name = stringProperty(deviceID, selector: kAudioObjectPropertyName) else { return nil }
            return AudioDeviceDescriptor(
                id: id,
                name: name,
                hasInput: hasStreams(deviceID, scope: kAudioDevicePropertyScopeInput),
                hasOutput: hasStreams(deviceID, scope: kAudioDevicePropertyScopeOutput)
            )
        }
    }

    public static func deviceID(forUniqueID uniqueID: String) -> AudioDeviceID? {
        devices().first(where: { $0.id == uniqueID }).flatMap { descriptor in
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDevices,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var byteCount: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &byteCount) == noErr else { return nil }
            var ids = [AudioDeviceID](repeating: 0, count: Int(byteCount) / MemoryLayout<AudioDeviceID>.size)
            guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &byteCount, &ids) == noErr else { return nil }
            return ids.first { stringProperty($0, selector: kAudioDevicePropertyDeviceUID) == descriptor.id }
        }
    }

    private static func stringProperty(_ deviceID: AudioObjectID, selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: CFString = "" as CFString
        var byteCount = UInt32(MemoryLayout<CFString>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(deviceID, &address, 0, nil, &byteCount, $0)
        }
        guard status == noErr else { return nil }
        return value as String
    }

    private static func hasStreams(_ deviceID: AudioObjectID, scope: AudioObjectPropertyScope) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var byteCount: UInt32 = 0
        return AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &byteCount) == noErr && byteCount >= UInt32(MemoryLayout<AudioStreamID>.size)
    }
}
