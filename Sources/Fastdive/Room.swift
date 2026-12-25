import AppKit
import AudioToolbox
import CoreAudio
import IOKit.pwr_mgt

/// Whether other voices than the person's may be in the room: a call, or a film on the speakers.
enum Room {
    static var isShared: Bool {
        isInCall || (speakersAreOpen && isPlaying)
    }

    /// Another app plays something.
    private static var isPlaying: Bool { others.contains { get($0, kAudioProcessPropertyIsRunningOutput, UInt32(0)) != 0 } }

    /// The person seems to show something to others: an app fills a screen and keeps it awake, and
    /// nothing plays, or it would be a film.
    @MainActor static var isPresenting: Bool {
        guard keepsAwake, !isPlaying else { return false }
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.contains { window in
            guard let bounds = window[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds),
                  let pid = window[kCGWindowOwnerPID as String] as? pid_t, NSRunningApplication(processIdentifier: pid)?.activationPolicy == .regular else { return false }
            // Beside the camera a full screen starts a little lower.
            return NSScreen.screens.contains { screen in
                let full = Stage.flip(screen.frame)
                return frame.width >= full.width && frame.maxY >= full.maxY && frame.minY <= full.minY + screen.safeAreaInsets.top + 2
            }
        }
    }

    /// Another app keeps the screen from going dark.
    private static var keepsAwake: Bool {
        var all: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&all) == kIOReturnSuccess, let all = all?.takeRetainedValue() as? [Int: [[String: Any]]] else { return false }
        return all.contains { pid, held in
            pid != Int(getpid()) && held.contains { [kIOPMAssertPreventUserIdleDisplaySleep, kIOPMAssertionTypeNoDisplaySleep].contains($0[kIOPMAssertionTypeKey] as? String ?? "") }
        }
    }

    /// Another app listens to the microphone, so other people may hear what is said here.
    static var isInCall: Bool { others.contains { get($0, kAudioProcessPropertyIsRunningInput, UInt32(0)) != 0 } }

    /// Whether anybody could hear Fastdive speak: there is a sound output, and it is turned up.
    static var isAudible: Bool {
        let volume = get(output, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, Float32(1), kAudioObjectPropertyScopeOutput)
        return output != 0 && get(output, kAudioDevicePropertyMute, UInt32(0), kAudioObjectPropertyScopeOutput) == 0 && volume > 0
    }

    private static var others: [AudioObjectID] {
        processes().filter { get($0, kAudioProcessPropertyPID, pid_t(0)) != getpid() && !isSystem($0) }
    }

    private static var output: AudioObjectID {
        return get(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(0))
    }

    /// The sound goes to speakers. What plays in headphones reaches no microphone.
    private static var speakersAreOpen: Bool {
        let device = output
        let transport = get(device, kAudioDevicePropertyTransportType, UInt32(0))
        if transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE { return false }
        // The headphone socket of a Mac is another source of its own device.
        let source = get(device, kAudioDevicePropertyDataSource, UInt32(0), kAudioObjectPropertyScopeOutput)
        let muted = get(device, kAudioDevicePropertyMute, UInt32(0), kAudioObjectPropertyScopeOutput)
        return source != 0x6864_706E && muted == 0
    }

    /// Parts of macOS that hold the microphone for themselves.
    private static func isSystem(_ process: AudioObjectID) -> Bool {
        let name = get(process, kAudioProcessPropertyBundleID, nil as Unmanaged<CFString>?)?.takeRetainedValue() as String? ?? ""
        return name.isEmpty || ["com.apple.CoreSpeech", "com.apple.corespeechd", "com.apple.controlcenter", "com.apple.audio", "com.apple.systemsound"].contains { name.hasPrefix($0) }
    }

    private static func processes() -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(0)
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var all = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &all) == noErr else { return [] }
        return all
    }

    private static func get<T>(_ object: AudioObjectID, _ what: AudioObjectPropertySelector, _ none: T, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> T {
        var address = AudioObjectPropertyAddress(mSelector: what, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var value = none
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : none
    }
}
