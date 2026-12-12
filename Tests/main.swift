import SwiftUI

let suite = "AudioPriorityTests.\(UUID().uuidString)"
let defaults = UserDefaults(suiteName: suite)!
defer { defaults.removePersistentDomain(forName: suite) }

let priorities = PriorityManager(defaults: defaults)
let headset = AudioDevice(id: 1, uid: "headset", name: "Headset", type: .output)
let monitor = AudioDevice(id: 2, uid: "monitor", name: "Monitor", type: .output)
let speakers = AudioDevice(id: 3, uid: "speakers", name: "Speakers", type: .output)
let devices = [headset, monitor, speakers]

priorities.savePriorities(devices, type: .output)
priorities.savePriorities([speakers, headset], type: .output)
let reopened = PriorityManager(defaults: defaults)
assert(reopened.sortByPriority(devices, type: .output) == [speakers, monitor, headset])
priorities.setCustomName("Desk", for: monitor)
assert(reopened.customNames()[monitor.uid] == "Desk")
priorities.restoreOriginalName(for: monitor)
assert(reopened.customNames().isEmpty)

defaults.set(["monitor", "monitor", "headset"], forKey: "speakerPriorities")
assert(priorities.sortByPriority(devices, type: .output) == [monitor, headset, speakers])
priorities.savePriorities([speakers, monitor], type: .output)
assert(priorities.sortByPriority(devices, type: .output) == [speakers, headset, monitor])
assert(priorities.sortByPriority(devices, type: .input) == devices)

defaults.set(["headset": 0.5, "monitor": -1, "speakers": 2], forKey: "lockedSpeakerVolumes")
assert(priorities.lockedVolumes(for: .output) == ["headset": 0.5])
assert(priorities.lockedVolumes(for: .input).isEmpty)

let list = DeviceListView(devices: devices, currentDeviceId: nil, onMove: { _, _ in }, onSelect: { _ in })
for source in devices.indices {
    for destination in devices.indices where source != destination {
        let offset = CGFloat(destination - source) * 32
        var reordered = devices
        let insertion = list.moveDestination(from: source, offset: offset)!
        reordered.move(fromOffsets: IndexSet(integer: source), toOffset: insertion)
        assert(reordered[list.targetRow(from: source, offset: offset)] == devices[source])
    }
}
assert(list.moveDestination(from: 0, offset: 32) == 2)
assert(list.moveDestination(from: 1, offset: -32) == 0)
assert(list.moveDestination(from: 0, offset: 500) == devices.count)
assert(list.moveDestination(from: 1, offset: 5) == nil)
assert(list.moveDestination(from: 2, offset: 32) == nil)
print("Priority, volume lock and drag checks passed.")
