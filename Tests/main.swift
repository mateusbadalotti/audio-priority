import SwiftUI
import CoreAudio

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

let jack = AudioDevice(id: 6, uid: "jack", name: "USB", type: .output, terminal: kAudioStreamTerminalTypeHeadphones)
let jackInput = AudioDevice(id: 6, uid: "jack", name: "USB", type: .input)
assert(jack.icon == .headphones && jackInput.icon == .microphone)
assert(jack.renamed(to: "Office").icon == .headphones)
assert(AudioDevice(id: 7, uid: "dp", name: "Monitor", type: .output, transport: kAudioDeviceTransportTypeDisplayPort).icon == .display)
assert(AudioDevice(id: 8, uid: "air", name: "AirPods Pro", type: .output).icon == .airPodsPro)
priorities.setIcon(.speakers, for: jack)
assert(reopened.customIcons()[jack.iconKey] == .speakers)
assert(reopened.customIcons()[jackInput.iconKey] == nil)
priorities.setIcon(nil, for: jack)
assert(reopened.customIcons().isEmpty)
for icon in DeviceIcon.allCases {
    assert(NSImage(systemSymbolName: icon.rawValue, accessibilityDescription: nil) != nil, icon.title)
}

defaults.set(["monitor", "monitor", "headset"], forKey: "speakerPriorities")
assert(priorities.sortByPriority(devices, type: .output) == [monitor, headset, speakers])
priorities.savePriorities([speakers, monitor], type: .output)
assert(priorities.sortByPriority(devices, type: .output) == [speakers, headset, monitor])
assert(priorities.sortByPriority(devices, type: .input) == devices)

defaults.set(["headset": 0.5, "monitor": -1, "speakers": 2], forKey: "lockedSpeakerVolumes")
assert(priorities.lockedVolumes(for: .output) == ["headset": 0.5])
assert(priorities.lockedVolumes(for: .input).isEmpty)

let list = DeviceListView(
    devices: devices, currentDeviceId: nil, onMove: { _, _ in }, onSelect: { _ in }, onSetIcon: { _, _ in }
)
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

let bluetoothReport = try PropertyListSerialization.data(fromPropertyList: [
    ["_items": [["device_connected": [
        ["Headset": ["device_address": "AA:BB:CC:DD:EE:01", "device_batteryLevelMain": "0%"]],
        ["Headset": ["device_address": "AA:BB:CC:DD:EE:02", "device_batteryLevelLeft": "80%",
                     "device_batteryLevelRight": "65%", "device_batteryLevelCase": "10%"]],
        ["Speaker": ["device_address": "AA:BB:CC:DD:EE:03", "device_batteryLevelMain": "101%"]],
        ["Mic": ["device_address": "AA:BB:CC:DD:EE:04"]]
    ]]]]
], format: .xml, options: 0)
let levels = BluetoothBattery.levels(from: bluetoothReport)
assert(levels == ["AA:BB:CC:DD:EE:01": 0, "AA:BB:CC:DD:EE:02": 65])
for type in [AudioDeviceType.input, .output] {
    let device = AudioDevice(id: 4, uid: "aa-bb-cc-dd-ee-02:\(type.rawValue)", name: "Headset", type: type)
    assert(BluetoothBattery.address(in: device.renamed(to: "Desk").uid).flatMap { levels[$0] } == 65)
}
assert(BluetoothBattery.address(in: speakers.uid) == nil)
assert(BluetoothBattery.levels(from: Data()).isEmpty)

let output = AudioDevice(id: 4, uid: "aa-bb-cc-dd-ee-02:output", name: "Headset", type: .output)
let mic = AudioDevice(id: 5, uid: "aa-bb-cc-dd-ee-02:input", name: "Headset", type: .input)
assert(SwitchNoticeView(devices: [output, mic]).combinesRoles)
assert(!SwitchNoticeView(devices: [output, mic.renamed(to: "Mic")]).combinesRoles)
assert(!SwitchNoticeView(devices: [headset, mic]).combinesRoles)
assert(!SwitchNoticeView(devices: [mic]).combinesRoles)

let notice = SwitchNotice()
notice.queue(output) { _ in fatalError("Opening the menu must cancel pending notices") }
notice.isMenuOpen = true
notice.queue(mic) { _ in fatalError("An open menu must suppress new notices") }
notice.isMenuOpen = false
try await Task.sleep(for: .milliseconds(400))
var checkedRoles: [AudioDeviceType] = []
for device in [mic, output, output] {
    notice.queue(device) { type in
        checkedRoles.append(type)
        return nil
    }
}
try await Task.sleep(for: .milliseconds(400))
assert(checkedRoles == [.output, .input])
print("Priority, device icon, volume lock, drag, Bluetooth battery and switch notice checks passed.")
