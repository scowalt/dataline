#if os(macOS)
import CoreAudio
import DatalineCore
import Foundation
import os

public enum CallDetector {
    private struct ZoomAudio: Equatable {
        var microphone = false
        var speaker = false
    }

    private static let interval = Duration.seconds(2)
    private static let logger = Logger(subsystem: "com.scowalt.dataline", category: "calls")

    public static func changes() -> AsyncStream<CallChange> {
        AsyncStream { continuation in
            let task = Task {
                var presence = CallPresence()
                var logged = ZoomAudio()
                while !Task.isCancelled {
                    let uses = audioUses()
                    let zoom = uses.filter(\.isCallApp)
                    let audio = ZoomAudio(microphone: zoom.contains(where: \.input), speaker: zoom.contains(where: \.output))
                    if audio != logged {
                        logger.notice("Zoom audio: microphone \(audio.microphone ? "on" : "off", privacy: .public), speaker \(audio.speaker ? "on" : "off", privacy: .public)")
                        logged = audio
                    }
                    if let change = presence.add(uses, at: Date()) { continuation.yield(change) }
                    try? await Task.sleep(for: interval)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func audioUses() -> [AudioUse] {
        var address = property(kAudioHardwarePropertyProcessObjectList)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var processes = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &processes) == noErr else { return [] }
        return processes.prefix(Int(size) / MemoryLayout<AudioObjectID>.size).compactMap { process in
            guard let bundleID = bundleID(of: process) else { return nil }
            return AudioUse(
                bundleID: bundleID,
                input: flag(kAudioProcessPropertyIsRunningInput, of: process),
                output: flag(kAudioProcessPropertyIsRunningOutput, of: process)
            )
        }
    }

    private static func property(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private static func bundleID(of process: AudioObjectID) -> String? {
        var address = property(kAudioProcessPropertyBundleID)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(process, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    private static func flag(_ selector: AudioObjectPropertySelector, of process: AudioObjectID) -> Bool {
        var address = property(selector)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(process, &address, 0, nil, &size, &value) == noErr && value != 0
    }
}
#endif
