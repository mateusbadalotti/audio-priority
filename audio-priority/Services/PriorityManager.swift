import Foundation

final class PriorityManager {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private let inputPrioritiesKey = "inputPriorities"
    private let outputPrioritiesKey = "speakerPriorities"
    private let hiddenInputsKey = "hiddenMics"
    private let hiddenOutputsKey = "hiddenSpeakers"
    private let customNamesKey = "customDeviceNames"
    private let customIconsKey = "customDeviceIcons"
    private let lockedInputVolumesKey = "lockedMicVolumes"
    private let lockedOutputVolumesKey = "lockedSpeakerVolumes"

    func setCustomName(_ name: String, for device: AudioDevice) {
        var names = customNames()
        names[device.uid] = name
        defaults.set(names, forKey: customNamesKey)
    }

    func restoreOriginalName(for device: AudioDevice) {
        var names = customNames()
        names.removeValue(forKey: device.uid)
        defaults.set(names, forKey: customNamesKey)
    }

    func lockedVolumes(for type: AudioDeviceType) -> [String: Float] {
        let key = type == .input ? lockedInputVolumesKey : lockedOutputVolumesKey
        let values = defaults.dictionary(forKey: key) ?? [:]

        return values.reduce(into: [:]) { result, item in
            if let number = item.value as? NSNumber, (0...1).contains(number.floatValue) {
                result[item.key] = number.floatValue
            }
        }
    }

    func setLockedVolume(_ volume: Float?, for device: AudioDevice) {
        let key = device.type == .input ? lockedInputVolumesKey : lockedOutputVolumesKey
        var values = lockedVolumes(for: device.type)
        values[device.uid] = volume
        defaults.set(values, forKey: key)
    }

    func customNames() -> [String: String] {
        defaults.dictionary(forKey: customNamesKey)?.compactMapValues { $0 as? String } ?? [:]
    }

    func customIcons() -> [String: DeviceIcon] {
        defaults.dictionary(forKey: customIconsKey)?.compactMapValues {
            ($0 as? String).flatMap(DeviceIcon.init(rawValue:))
        } ?? [:]
    }

    func setIcon(_ icon: DeviceIcon?, for device: AudioDevice) {
        var icons = customIcons()
        icons[device.iconKey] = icon
        defaults.set(icons.mapValues(\.rawValue), forKey: customIconsKey)
    }

    func hiddenUIDs(for type: AudioDeviceType) -> Set<String> {
        let key = type == .input ? hiddenInputsKey : hiddenOutputsKey
        let hidden = defaults.array(forKey: key) as? [String] ?? []
        return Set(hidden)
    }

    func hideDevice(_ device: AudioDevice) {
        if device.type == .input {
            var hidden = defaults.array(forKey: hiddenInputsKey) as? [String] ?? []
            if !hidden.contains(device.uid) {
                hidden.append(device.uid)
                defaults.set(hidden, forKey: hiddenInputsKey)
            }
            return
        }

        var hidden = defaults.array(forKey: hiddenOutputsKey) as? [String] ?? []
        if !hidden.contains(device.uid) {
            hidden.append(device.uid)
            defaults.set(hidden, forKey: hiddenOutputsKey)
        }
    }

    func unhideDevice(_ device: AudioDevice) {
        if device.type == .input {
            var hidden = defaults.array(forKey: hiddenInputsKey) as? [String] ?? []
            hidden.removeAll { $0 == device.uid }
            defaults.set(hidden, forKey: hiddenInputsKey)
            return
        }

        var hiddenOutputs = defaults.array(forKey: hiddenOutputsKey) as? [String] ?? []
        hiddenOutputs.removeAll { $0 == device.uid }
        defaults.set(hiddenOutputs, forKey: hiddenOutputsKey)
    }

    func sortByPriority(_ devices: [AudioDevice], type: AudioDeviceType) -> [AudioDevice] {
        let priorities = priorityList(for: type)
        let indexByUid = Dictionary(uniqueKeysWithValues: priorities.enumerated().map { ($0.element, $0.offset) })

        return devices.sorted { a, b in
            let indexA = indexByUid[a.uid] ?? Int.max
            let indexB = indexByUid[b.uid] ?? Int.max
            return indexA < indexB
        }
    }

    func savePriorities(_ devices: [AudioDevice], type: AudioDeviceType) {
        let key = type == .input ? inputPrioritiesKey : outputPrioritiesKey
        let visible = devices.map(\.uid)
        let visibleUIDs = Set(visible)
        var reordered = visible.makeIterator()
        var priorities = priorityList(for: type).map { uid in
            visibleUIDs.contains(uid) ? reordered.next() ?? uid : uid
        }
        priorities.append(contentsOf: reordered)
        defaults.set(priorities, forKey: key)
    }

    private func priorityList(for type: AudioDeviceType) -> [String] {
        let key = type == .input ? inputPrioritiesKey : outputPrioritiesKey
        var seen = Set<String>()
        return (defaults.stringArray(forKey: key) ?? []).filter { seen.insert($0).inserted }
    }
}
