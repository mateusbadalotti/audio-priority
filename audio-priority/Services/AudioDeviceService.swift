import Foundation
import CoreAudio
import AudioToolbox

final class AudioDeviceService: @unchecked Sendable {
    var onDevicesChanged: (() -> Void)?
    var onDefaultChanged: (() -> Void)?
    var onVolumeChanged: (() -> Void)?

    private var listenerBlock: AudioObjectPropertyListenerBlock?
    private var volumeListenerBlock: AudioObjectPropertyListenerBlock?
    private var monitoredDeviceIds: [AudioDeviceType: AudioObjectID] = [:]

    @concurrent
    func getDevices() async -> [AudioDevice]? {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var dataSize: UInt32 = 0
        var status = AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &propertyAddress,
            0,
            nil,
            &dataSize
        )

        guard status == noErr else { return nil }

        let deviceCount = Int(dataSize) / MemoryLayout<AudioObjectID>.size
        guard deviceCount > 0 else { return [] }
        var deviceIds = [AudioObjectID](repeating: 0, count: deviceCount)

        status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &propertyAddress,
            0,
            nil,
            &dataSize,
            &deviceIds
        )

        guard status == noErr else { return nil }

        var devices: [AudioDevice] = []

        for deviceId in deviceIds.prefix(Int(dataSize) / MemoryLayout<AudioObjectID>.size) {
            let hasInput = canBeDefault(deviceId: deviceId, scope: kAudioDevicePropertyScopeInput)
            let hasOutput = canBeDefault(deviceId: deviceId, scope: kAudioDevicePropertyScopeOutput)
            if !hasInput && !hasOutput {
                continue
            }

            guard let name = getDeviceName(id: deviceId) else { continue }
            guard let uid = getDeviceUID(id: deviceId) else { continue }

            let hardware = AudioHardwareDevice(id: deviceId)
            let transport = (try? hardware.transportType) ?? kAudioDeviceTransportTypeUnknown
            let streams = (try? hardware.streams) ?? []
            func device(_ type: AudioDeviceType) -> AudioDevice {
                let direction: AudioHardwareDirection = type == .input ? .input : .output
                let terminal = try? streams.first { try $0.direction == direction }?.terminalType
                return AudioDevice(
                    id: deviceId, uid: uid, name: name, type: type,
                    transport: transport, terminal: terminal ?? kAudioStreamTerminalTypeUnknown
                )
            }

            if hasInput {
                devices.append(device(.input))
            }
            if hasOutput {
                devices.append(device(.output))
            }
        }

        return devices
    }

    func getCurrentDefaultDevice(type: AudioDeviceType) -> AudioObjectID? {
        let selector: AudioObjectPropertySelector = type == .input
            ? kAudioHardwarePropertyDefaultInputDevice
            : kAudioHardwarePropertyDefaultOutputDevice

        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var deviceId: AudioObjectID = 0
        var dataSize = UInt32(MemoryLayout<AudioObjectID>.size)

        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &propertyAddress,
            0,
            nil,
            &dataSize,
            &deviceId
        )

        return status == noErr && deviceId != kAudioObjectUnknown ? deviceId : nil
    }

    func setDefaultDevice(_ deviceId: AudioObjectID, type: AudioDeviceType) -> Bool {
        let selector: AudioObjectPropertySelector = type == .input
            ? kAudioHardwarePropertyDefaultInputDevice
            : kAudioHardwarePropertyDefaultOutputDevice

        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var mutableDeviceId = deviceId
        let dataSize = UInt32(MemoryLayout<AudioObjectID>.size)

        return AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &propertyAddress,
            0,
            nil,
            dataSize,
            &mutableDeviceId
        ) == noErr
    }

    private func volumeAddress(for type: AudioDeviceType) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: type == .input ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    private func muteAddress(for type: AudioDeviceType) -> AudioObjectPropertyAddress {
        var address = volumeAddress(for: type)
        address.mSelector = kAudioDevicePropertyMute
        return address
    }

    func isMuted(for device: AudioDevice) -> Bool? {
        var address = muteAddress(for: device.type)
        var writable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(device.id, &address, &writable) == noErr,
              writable.boolValue else { return nil }
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device.id, &address, 0, nil, &size, &muted) == noErr else { return nil }
        return muted != 0
    }

    func toggleMute(for device: AudioDevice) -> Bool {
        guard let muted = isMuted(for: device),
              getCurrentDefaultDevice(type: device.type) == device.id else { return false }
        var address = muteAddress(for: device.type)
        var value: UInt32 = muted ? 0 : 1
        return AudioObjectSetPropertyData(device.id, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
    }

    func setVolume(_ volume: Float, for device: AudioDevice) -> Bool {
        guard volume.isFinite, getCurrentDefaultDevice(type: device.type) == device.id else { return false }
        var address = volumeAddress(for: device.type)
        var level = max(0, min(1, volume))
        return AudioObjectSetPropertyData(
            device.id,
            &address,
            0,
            nil,
            UInt32(MemoryLayout<Float32>.size),
            &level
        ) == noErr
    }

    func getVolume(for device: AudioDevice) -> Float? {
        var propertyAddress = volumeAddress(for: device.type)
        var writable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(device.id, &propertyAddress, &writable) == noErr,
              writable.boolValue else { return nil }

        var volume: Float32 = 0
        var dataSize = UInt32(MemoryLayout<Float32>.size)

        let status = AudioObjectGetPropertyData(
            device.id,
            &propertyAddress,
            0,
            nil,
            &dataSize,
            &volume
        )

        guard status == noErr else { return nil }
        // Some devices report a -inf dB (silent) gain as an infinite volume.
        return volume.isFinite ? max(0, min(1, volume)) : 0
    }

    func startListening() {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        listenerBlock = { [weak self] count, addresses in
            let changes = UnsafeBufferPointer(start: addresses, count: Int(count))
            self?.updateVolumeListeners()
            if changes.contains(where: { $0.mSelector == kAudioHardwarePropertyDevices }) {
                self?.onDevicesChanged?()
            } else {
                self?.onDefaultChanged?()
            }
        }

        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &propertyAddress,
            DispatchQueue.main,
            listenerBlock!
        )

        // Also listen to default device changes
        var inputDefaultAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &inputDefaultAddress,
            DispatchQueue.main,
            listenerBlock!
        )

        var outputDefaultAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &outputDefaultAddress,
            DispatchQueue.main,
            listenerBlock!
        )

        updateVolumeListeners()
    }

    private func updateVolumeListeners() {
        let block: AudioObjectPropertyListenerBlock = volumeListenerBlock ?? { [weak self] _, _ in
            self?.onVolumeChanged?()
        }
        volumeListenerBlock = block

        for type in [AudioDeviceType.input, .output] {
            let current = getCurrentDefaultDevice(type: type)
            guard monitoredDeviceIds[type] != current else { continue }
            let previous = monitoredDeviceIds.removeValue(forKey: type)
            for var address in [volumeAddress(for: type), muteAddress(for: type)] {
                if let previous {
                    AudioObjectRemovePropertyListenerBlock(previous, &address, DispatchQueue.main, block)
                }
                if let current, AudioObjectAddPropertyListenerBlock(current, &address, DispatchQueue.main, block) == noErr {
                    monitoredDeviceIds[type] = current
                }
            }
        }
    }

    private func removeVolumeListeners() {
        guard let block = volumeListenerBlock else { return }
        for (type, deviceId) in monitoredDeviceIds {
            for var address in [volumeAddress(for: type), muteAddress(for: type)] {
                AudioObjectRemovePropertyListenerBlock(deviceId, &address, DispatchQueue.main, block)
            }
        }
        monitoredDeviceIds.removeAll()
        volumeListenerBlock = nil
    }

    func stopListening() {
        removeVolumeListeners()
        guard let block = listenerBlock else { return }

        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &propertyAddress,
            DispatchQueue.main,
            block
        )

        // Also remove default device change listeners
        var inputDefaultAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &inputDefaultAddress,
            DispatchQueue.main,
            block
        )

        var outputDefaultAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &outputDefaultAddress,
            DispatchQueue.main,
            block
        )

        listenerBlock = nil
    }

    private func canBeDefault(deviceId: AudioObjectID, scope: AudioObjectPropertyScope) -> Bool {
        guard hasStreams(deviceId: deviceId, scope: scope) else { return false }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceCanBeDefaultDevice,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var allowed: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceId, &address, 0, nil, &size, &allowed)
        return status != noErr || allowed != 0
    }

    private func hasStreams(deviceId: AudioObjectID, scope: AudioObjectPropertyScope) -> Bool {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )

        var dataSize: UInt32 = 0
        let status = AudioObjectGetPropertyDataSize(
            deviceId,
            &propertyAddress,
            0,
            nil,
            &dataSize
        )

        return status == noErr && dataSize > 0
    }

    private func getDeviceName(id: AudioObjectID) -> String? {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceNameCFString,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var name: Unmanaged<CFString>?
        var dataSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)

        let status = AudioObjectGetPropertyData(
            id,
            &propertyAddress,
            0,
            nil,
            &dataSize,
            &name
        )

        guard status == noErr, let name else { return nil }
        return name.takeRetainedValue() as String
    }

    private func getDeviceUID(id: AudioObjectID) -> String? {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var uid: Unmanaged<CFString>?
        var dataSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)

        let status = AudioObjectGetPropertyData(
            id,
            &propertyAddress,
            0,
            nil,
            &dataSize,
            &uid
        )

        guard status == noErr, let uid else { return nil }
        return uid.takeRetainedValue() as String
    }

    deinit {
        stopListening()
    }
}

enum BluetoothBattery {
    static func address(in identifier: String) -> String? {
        guard let match = identifier.prefixMatch(of: /([0-9a-fA-F]{2}(?:[:-][0-9a-fA-F]{2}){5})(?::|$)/) else {
            return nil
        }
        return match.1.uppercased().replacingOccurrences(of: "-", with: ":")
    }

    @concurrent
    static func readLevels() async -> [String: Int] {
        let profiler = Process()
        profiler.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        profiler.arguments = ["SPBluetoothDataType", "-xml", "-timeout", "5"]
        let output = Pipe()
        profiler.standardOutput = output
        do {
            try profiler.run()
            let data = try output.fileHandleForReading.readToEnd()
            profiler.waitUntilExit()
            guard profiler.terminationStatus == 0, let data else { return [:] }
            return levels(from: data)
        } catch {
            return [:]
        }
    }

    static func levels(from data: Data) -> [String: Int] {
        guard let report = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [[String: Any]],
              let items = report.first?["_items"] as? [[String: Any]],
              let connected = items.first?["device_connected"] as? [[String: [String: Any]]] else { return [:] }

        var levels: [String: Int] = [:]
        for device in connected.flatMap(\.values) {
            guard let identifier = device["device_address"] as? String,
                  let address = address(in: identifier) else { continue }
            func percentage(_ key: String) -> Int? {
                guard let value = device[key] as? String,
                      let level = Int(value.trimmingCharacters(in: CharacterSet(charactersIn: "% "))),
                      (0...100).contains(level) else { return nil }
                return level
            }
            levels[address] = percentage("device_batteryLevelMain")
                ?? ["device_batteryLevelLeft", "device_batteryLevelRight"].compactMap(percentage).min()
        }
        return levels
    }
}
