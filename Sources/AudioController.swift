import AudioToolbox
import CoreAudio
import Foundation

final class AudioController: @unchecked Sendable {
    struct State: Equatable {
        let deviceName: String
        let hasInputDevice: Bool
        let isMuted: Bool
        let canControl: Bool
    }

    var onStateChange: ((State) -> Void)?

    private let listenerQueue = DispatchQueue(label: "com.local.micmute.coreaudio")
    private var savedVolumes: [String: Float32] = [:]
    private var observedDeviceID: AudioDeviceID = kAudioObjectUnknown
    private var defaultDeviceListenerBlock: AudioObjectPropertyListenerBlock?
    private var devicePropertyListenerBlock: AudioObjectPropertyListenerBlock?

    init() {
        installDefaultInputDeviceListener()
        attachListenersToCurrentDevice()
    }

    deinit {
        removeDeviceListeners()
        removeDefaultInputDeviceListener()
    }

    // MARK: - Public API

    func currentState() -> State {
        guard let deviceID = defaultInputDeviceID() else {
            return State(
                deviceName: "No Input Device",
                hasInputDevice: false,
                isMuted: false,
                canControl: false
            )
        }

        let name = deviceName(for: deviceID) ?? "Unknown Microphone"
        let canControl = supportsMuteControl(deviceID) || supportsVolumeControl(deviceID)
        let muted = isDeviceMuted(deviceID)

        return State(
            deviceName: name,
            hasInputDevice: true,
            isMuted: muted,
            canControl: canControl
        )
    }

    @discardableResult
    func toggleMute() -> State {
        guard let deviceID = defaultInputDeviceID() else {
            let state = currentState()
            notifyState(state)
            return state
        }

        let currentlyMuted = isDeviceMuted(deviceID)
        setMuted(!currentlyMuted, on: deviceID)

        let updated = currentState()
        notifyState(updated)
        return updated
    }

    func setMuted(_ mute: Bool) {
        guard let deviceID = defaultInputDeviceID() else { return }
        setMuted(mute, on: deviceID)
        notifyState(currentState())
    }

    // MARK: - CoreAudio Read / Write

    private func defaultInputDeviceID() -> AudioDeviceID? {
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )

        guard status == noErr, deviceID != kAudioObjectUnknown else {
            return nil
        }
        return deviceID
    }

    private func deviceName(for deviceID: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &name)
        guard status == noErr, let cfName = name?.takeUnretainedValue() else {
            return nil
        }
        return cfName as String
    }

    private func deviceUID(for deviceID: AudioDeviceID) -> String {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var uid: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &uid)
        if status == noErr, let cfUID = uid?.takeUnretainedValue() {
            return cfUID as String
        }
        return String(deviceID)
    }

    private func inputChannelCount(for deviceID: AudioDeviceID) -> UInt32 {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &size) == noErr,
              size > 0 else {
            return 0
        }

        let rawPtr = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { rawPtr.deallocate() }

        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, rawPtr) == noErr else {
            return 0
        }

        let bufferList = UnsafeMutableAudioBufferListPointer(
            rawPtr.assumingMemoryBound(to: AudioBufferList.self)
        )
        return bufferList.reduce(0) { $0 + $1.mNumberChannels }
    }

    private func muteElements(for deviceID: AudioDeviceID) -> [UInt32] {
        var elements: [UInt32] = []
        if isSettable(deviceID, selector: kAudioDevicePropertyMute, element: kAudioObjectPropertyElementMain) {
            elements.append(kAudioObjectPropertyElementMain)
        }
        let channels = max(inputChannelCount(for: deviceID), 2)
        for ch in 1...channels {
            if isSettable(deviceID, selector: kAudioDevicePropertyMute, element: ch) {
                elements.append(ch)
            }
        }
        return elements
    }

    private func volumeElements(for deviceID: AudioDeviceID) -> [UInt32] {
        var elements: [UInt32] = []
        if isSettable(deviceID, selector: kAudioDevicePropertyVolumeScalar, element: kAudioObjectPropertyElementMain) {
            elements.append(kAudioObjectPropertyElementMain)
        }
        let channels = max(inputChannelCount(for: deviceID), 2)
        for ch in 1...channels {
            if isSettable(deviceID, selector: kAudioDevicePropertyVolumeScalar, element: ch) {
                elements.append(ch)
            }
        }
        return elements
    }

    private func hasVirtualMainVolume(_ deviceID: AudioDeviceID) -> Bool {
        isSettable(
            deviceID,
            selector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            element: kAudioObjectPropertyElementMain
        )
    }

    private func supportsMuteControl(_ deviceID: AudioDeviceID) -> Bool {
        !muteElements(for: deviceID).isEmpty
    }

    private func supportsVolumeControl(_ deviceID: AudioDeviceID) -> Bool {
        hasVirtualMainVolume(deviceID) || !volumeElements(for: deviceID).isEmpty
    }

    private func isSettable(
        _ deviceID: AudioDeviceID,
        selector: AudioObjectPropertySelector,
        element: AudioObjectPropertyElement
    ) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: element
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return false }
        var settable: DarwinBoolean = false
        let status = AudioObjectIsPropertySettable(deviceID, &address, &settable)
        return status == noErr && settable.boolValue
    }

    private func readMuteFlag(_ deviceID: AudioDeviceID, element: AudioObjectPropertyElement) -> Bool? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: element
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return nil }
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &muted)
        return status == noErr ? (muted != 0) : nil
    }

    private func readVolume(_ deviceID: AudioDeviceID) -> Float32? {
        if hasVirtualMainVolume(deviceID) {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: kAudioObjectPropertyElementMain
            )
            var volume: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &volume) == noErr {
                return volume
            }
        }

        for element in volumeElements(for: deviceID) {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: element
            )
            var volume: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &volume) == noErr {
                return volume
            }
        }
        return nil
    }

    private func writeVolume(_ volume: Float32, on deviceID: AudioDeviceID) {
        var value = max(0.0, min(1.0, volume))
        let size = UInt32(MemoryLayout<Float32>.size)

        if hasVirtualMainVolume(deviceID) {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &value)
            return
        }

        for element in volumeElements(for: deviceID) {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: element
            )
            AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &value)
        }
    }

    private func isDeviceMuted(_ deviceID: AudioDeviceID) -> Bool {
        let muteEls = muteElements(for: deviceID)
        if !muteEls.isEmpty {
            let flags = muteEls.compactMap { readMuteFlag(deviceID, element: $0) }
            if !flags.isEmpty && flags.allSatisfy({ $0 }) {
                return true
            }
        }

        if let vol = readVolume(deviceID) {
            return vol <= 0.001
        }

        return false
    }

    private func setMuted(_ mute: Bool, on deviceID: AudioDeviceID) {
        let uid = deviceUID(for: deviceID)

        if mute {
            if let currentVol = readVolume(deviceID), currentVol > 0.01 {
                savedVolumes[uid] = currentVol
            }
            for element in muteElements(for: deviceID) {
                var value: UInt32 = 1
                var address = AudioObjectPropertyAddress(
                    mSelector: kAudioDevicePropertyMute,
                    mScope: kAudioDevicePropertyScopeInput,
                    mElement: element
                )
                AudioObjectSetPropertyData(
                    deviceID,
                    &address,
                    0,
                    nil,
                    UInt32(MemoryLayout<UInt32>.size),
                    &value
                )
            }
            if supportsVolumeControl(deviceID) {
                writeVolume(0.0, on: deviceID)
            }
        } else {
            for element in muteElements(for: deviceID) {
                var value: UInt32 = 0
                var address = AudioObjectPropertyAddress(
                    mSelector: kAudioDevicePropertyMute,
                    mScope: kAudioDevicePropertyScopeInput,
                    mElement: element
                )
                AudioObjectSetPropertyData(
                    deviceID,
                    &address,
                    0,
                    nil,
                    UInt32(MemoryLayout<UInt32>.size),
                    &value
                )
            }
            if supportsVolumeControl(deviceID) {
                let restoreVol = savedVolumes[uid] ?? 0.75
                let targetVol: Float32 = restoreVol > 0.01 ? restoreVol : 0.75
                if (readVolume(deviceID) ?? 0.0) <= 0.01 {
                    writeVolume(targetVol, on: deviceID)
                }
            }
        }
    }

    // MARK: - CoreAudio Listeners

    private func installDefaultInputDeviceListener() {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            self.attachListenersToCurrentDevice()
            self.notifyState(self.currentState())
        }
        defaultDeviceListenerBlock = block

        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            listenerQueue,
            block
        )
    }

    private func removeDefaultInputDeviceListener() {
        guard let block = defaultDeviceListenerBlock else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            listenerQueue,
            block
        )
        defaultDeviceListenerBlock = nil
    }

    private func attachListenersToCurrentDevice() {
        removeDeviceListeners()
        guard let deviceID = defaultInputDeviceID() else { return }
        observedDeviceID = deviceID

        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            self.notifyState(self.currentState())
        }
        devicePropertyListenerBlock = block

        let selectors: [AudioObjectPropertySelector] = [
            kAudioDevicePropertyMute,
            kAudioDevicePropertyVolumeScalar,
            kAudioHardwareServiceDeviceProperty_VirtualMainVolume
        ]

        for selector in selectors {
            var address = AudioObjectPropertyAddress(
                mSelector: selector,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: kAudioObjectPropertyElementWildcard
            )
            AudioObjectAddPropertyListenerBlock(deviceID, &address, listenerQueue, block)
        }
    }

    private func removeDeviceListeners() {
        guard observedDeviceID != kAudioObjectUnknown,
              let block = devicePropertyListenerBlock else {
            return
        }

        let selectors: [AudioObjectPropertySelector] = [
            kAudioDevicePropertyMute,
            kAudioDevicePropertyVolumeScalar,
            kAudioHardwareServiceDeviceProperty_VirtualMainVolume
        ]

        for selector in selectors {
            var address = AudioObjectPropertyAddress(
                mSelector: selector,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: kAudioObjectPropertyElementWildcard
            )
            AudioObjectRemovePropertyListenerBlock(observedDeviceID, &address, listenerQueue, block)
        }

        observedDeviceID = kAudioObjectUnknown
        devicePropertyListenerBlock = nil
    }

    private func notifyState(_ state: State) {
        DispatchQueue.main.async { [weak self] in
            self?.onStateChange?(state)
        }
    }
}
