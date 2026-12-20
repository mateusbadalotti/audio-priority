import SwiftUI
import CoreAudio
import Observation

@main
struct AudioPriorityApp: App {
    @State private var audioManager: AudioManager

    init() {
        let manager = AudioManager()
        _audioManager = State(initialValue: manager)
        NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) { event in
            guard event.type == .rightMouseDown || event.modifierFlags.contains(.control),
                  let window = event.window, window.level == .statusBar else { return event }
            let menu = NSHostingMenu(rootView: AudioContextMenu(audioManager: manager))
            menu.showsStateColumn = false
            let menuOffset = NSPoint(x: -4, y: -6)
            let anchor = NSPoint(x: window.frame.minX + menuOffset.x, y: window.frame.minY + menuOffset.y)
            manager.switchNotice.isMenuOpen = true
            menu.popUp(positioning: nil, at: anchor, in: nil)
            manager.switchNotice.isMenuOpen = false
            return nil
        }
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarView()
                .environment(audioManager)
                .onAppear { audioManager.switchNotice.isMenuOpen = true }
                .onDisappear { audioManager.switchNotice.isMenuOpen = false }
        } label: {
            Image(systemName: audioManager.outputIcon)
                .accessibilityLabel("AudioPriority")
        }
        .menuBarExtraStyle(.window)
    }
}

@Observable
@MainActor
final class AudioManager {
    let switchNotice = SwitchNotice()
    var isAutoSwitchEnabled: Bool {
        didSet {
            defaults.set(isAutoSwitchEnabled, forKey: autoSwitchDefaultsKey)
        }
    }
    var inputDevices: [AudioDevice] = []
    var speakerDevices: [AudioDevice] = []
    var hiddenInputDevices: [AudioDevice] = []
    var hiddenSpeakerDevices: [AudioDevice] = []
    var currentInputId: AudioObjectID?
    var currentOutputId: AudioObjectID?
    var volume: Float = 0
    var micVolume: Float = 0
    private(set) var isInputMuted: Bool?
    private(set) var isOutputMuted: Bool?
    var failedSelection: AudioDevice?
    var isOutputVolumeAvailable: Bool = false
    var isInputVolumeAvailable: Bool = false
    private(set) var lockedInputVolumes: [String: Float] = [:]
    private(set) var lockedOutputVolumes: [String: Float] = [:]
    private let defaults = UserDefaults.standard
    private let autoSwitchDefaultsKey = "autoSwitchEnabled"
    private let deviceService = AudioDeviceService()
    private let priorityManager = PriorityManager()
    private var cachedDevices: [AudioDevice] = []
    private var pendingDeviceRefresh: Task<Void, Never>?
    private var pendingVolumeRefresh: DispatchWorkItem?

    private enum RefreshConstants {
        static let deviceDebounce: TimeInterval = 0.08
        static let volumeDebounce: TimeInterval = 0.03
        static let volumeComparisonTolerance: Float = 0.0001
    }

    var isOutputVolumeLocked: Bool {
        lockedVolume(for: .output) != nil
    }

    var outputIcon: String {
        currentDevice(for: .output)?.icon.rawValue ?? "speaker.wave.2.fill"
    }

    var isInputVolumeLocked: Bool {
        lockedVolume(for: .input) != nil
    }

    func toggleMute(for type: AudioDeviceType) -> Bool {
        guard let device = currentDevice(for: type) else { return false }
        let success = deviceService.toggleMute(for: device)
        refreshDefaults()
        return success
    }

    func setVolume(_ newVolume: Float) {
        guard !isOutputVolumeLocked, let device = currentDevice(for: .output) else { return }
        if deviceService.setVolume(newVolume, for: device) {
            volume = newVolume
        } else {
            refreshDefaults()
        }
    }

    func setMicVolume(_ newVolume: Float) {
        guard !isInputVolumeLocked, let device = currentDevice(for: .input) else { return }
        if deviceService.setVolume(newVolume, for: device) {
            micVolume = newVolume
        } else {
            refreshDefaults()
        }
    }

    init() {
        isAutoSwitchEnabled = defaults.object(forKey: autoSwitchDefaultsKey) as? Bool ?? true
        lockedInputVolumes = priorityManager.lockedVolumes(for: .input)
        lockedOutputVolumes = priorityManager.lockedVolumes(for: .output)
        deviceService.onDevicesChanged = { [weak self] in
            self?.scheduleDeviceRefresh()
        }
        deviceService.onDefaultChanged = { [weak self] in
            self?.refreshDefaults()
        }
        deviceService.onVolumeChanged = { [weak self] in
            self?.scheduleVolumeRefresh()
        }
        deviceService.startListening()
        scheduleDeviceRefresh(delay: 0)
    }

    private func refreshDefaults() {
        currentInputId = deviceService.getCurrentDefaultDevice(type: .input)
        currentOutputId = deviceService.getCurrentDefaultDevice(type: .output)
        isInputMuted = currentDevice(for: .input).flatMap(deviceService.isMuted)
        isOutputMuted = currentDevice(for: .output).flatMap(deviceService.isMuted)
        if let failedSelection, currentDevice(for: failedSelection.type)?.id == failedSelection.id {
            self.failedSelection = nil
        }
        let input = activeVolume(for: .input)
        let output = activeVolume(for: .output)
        isInputVolumeAvailable = input != nil
        isOutputVolumeAvailable = output != nil
        micVolume = input ?? 0
        volume = output ?? 0
    }

    private func applyDeviceSnapshot(_ allConnectedDevices: [AudioDevice]) {
        let names = priorityManager.customNames()
        let icons = priorityManager.customIcons()
        let displayDevices = allConnectedDevices.map { device in
            var display = device.renamed(to: names[device.uid] ?? device.originalName)
            display.customIcon = icons[device.iconKey]
            return display
        }
        cachedDevices = displayDevices
        if let failedSelection {
            self.failedSelection = displayDevices.first {
                $0.id == failedSelection.id && $0.type == failedSelection.type
            }
        }
        let connectedInputs = displayDevices.filter { $0.type == .input }
        let connectedOutputs = displayDevices.filter { $0.type == .output }

        let hiddenInputUIDs = priorityManager.hiddenUIDs(for: .input)
        var visibleInputs: [AudioDevice] = []
        var regularHiddenInputs: [AudioDevice] = []
        for device in connectedInputs {
            if hiddenInputUIDs.contains(device.uid) {
                regularHiddenInputs.append(device)
            } else {
                visibleInputs.append(device)
            }
        }
        inputDevices = priorityManager.sortByPriority(visibleInputs, type: .input)
        hiddenInputDevices = regularHiddenInputs

        let hiddenOutputUIDs = priorityManager.hiddenUIDs(for: .output)
        var visibleOutputs: [AudioDevice] = []
        var regularHiddenOutputs: [AudioDevice] = []
        for device in connectedOutputs {
            if hiddenOutputUIDs.contains(device.uid) {
                regularHiddenOutputs.append(device)
            } else {
                visibleOutputs.append(device)
            }
        }
        speakerDevices = priorityManager.sortByPriority(visibleOutputs, type: .output)
        hiddenSpeakerDevices = regularHiddenOutputs
    }

    private func scheduleDeviceRefresh(delay: TimeInterval = RefreshConstants.deviceDebounce) {
        pendingDeviceRefresh?.cancel()
        let notify = !cachedDevices.isEmpty && !switchNotice.isMenuOpen
        let previousInput = currentDevice(for: .input)?.uid
        let previousOutput = currentDevice(for: .output)?.uid
        pendingDeviceRefresh = Task { [weak self, deviceService] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let devices = await deviceService.getDevices(),
                  !Task.isCancelled, let self else { return }
            let previousInputs = inputDevices.map(\.id)
            let previousOutputs = speakerDevices.map(\.id)
            applyDeviceSnapshot(devices)
            refreshDefaults()
            if previousInputs != inputDevices.map(\.id) {
                applyPriority(for: .input, notify: notify && previousInput != inputDevices.first?.uid)
            }
            if previousOutputs != speakerDevices.map(\.id) {
                applyPriority(for: .output, notify: notify && previousOutput != speakerDevices.first?.uid)
            }
        }
    }

    private func scheduleVolumeRefresh() {
        pendingVolumeRefresh?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.refreshDefaults()
        }
        pendingVolumeRefresh = workItem
        DispatchQueue.main.asyncAfter(
            deadline: .now() + RefreshConstants.volumeDebounce,
            execute: workItem
        )
    }

    func setAutoSwitchEnabled(_ enabled: Bool) {
        isAutoSwitchEnabled = enabled
        applyPriority(for: .input)
        applyPriority(for: .output)
    }

    func hideDevice(_ device: AudioDevice) {
        priorityManager.hideDevice(device)
        applyDeviceSnapshot(cachedDevices)
        applyPriority(for: device.type)
    }

    func unhideDevice(_ device: AudioDevice) {
        priorityManager.unhideDevice(device)
        applyDeviceSnapshot(cachedDevices)
        applyPriority(for: device.type)
    }

    func renameDevice(_ device: AudioDevice, to proposedName: String) {
        let name = proposedName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }

        if name == device.originalName {
            priorityManager.restoreOriginalName(for: device)
        } else {
            priorityManager.setCustomName(name, for: device)
        }
        applyDeviceSnapshot(cachedDevices)
    }

    func restoreOriginalName(for device: AudioDevice) {
        priorityManager.restoreOriginalName(for: device)
        applyDeviceSnapshot(cachedDevices)
    }

    func setIcon(_ icon: DeviceIcon?, for device: AudioDevice) {
        priorityManager.setIcon(icon, for: device)
        applyDeviceSnapshot(cachedDevices)
    }

    func toggleOutputVolumeLock() {
        toggleVolumeLock(for: .output)
    }

    func toggleInputVolumeLock() {
        toggleVolumeLock(for: .input)
    }

    func moveInputDevice(from source: IndexSet, to destination: Int) {
        inputDevices.move(fromOffsets: source, toOffset: destination)
        priorityManager.savePriorities(inputDevices, type: .input)
        applyPriority(for: .input)
    }

    func moveSpeakerDevice(from source: IndexSet, to destination: Int) {
        speakerDevices.move(fromOffsets: source, toOffset: destination)
        priorityManager.savePriorities(speakerDevices, type: .output)
        applyPriority(for: .output)
    }

    private func applyPriority(for type: AudioDeviceType, notify: Bool = false) {
        guard isAutoSwitchEnabled else { return }
        let devices = type == .input ? inputDevices : speakerDevices
        if let first = devices.first {
            selectDevice(first)
            if notify, failedSelection != first {
                switchNotice.queue(first, currentID: deviceService.getCurrentDefaultDevice)
            }
        }
    }

    func selectDevice(_ device: AudioDevice) {
        if failedSelection?.type == device.type {
            failedSelection = nil
        }
        guard deviceService.getCurrentDefaultDevice(type: device.type) != device.id else { return }
        if !deviceService.setDefaultDevice(device.id, type: device.type) {
            failedSelection = device
        }
        refreshDefaults()
    }

    private func toggleVolumeLock(for type: AudioDeviceType) {
        guard let device = currentDevice(for: type) else { return }
        var lockedVolumes = type == .input ? lockedInputVolumes : lockedOutputVolumes

        if lockedVolumes[device.uid] != nil {
            lockedVolumes.removeValue(forKey: device.uid)
            priorityManager.setLockedVolume(nil, for: device)
        } else {
            guard deviceService.getCurrentDefaultDevice(type: type) == device.id,
                  let currentVolume = deviceService.getVolume(for: device) else { return }
            lockedVolumes[device.uid] = currentVolume
            priorityManager.setLockedVolume(currentVolume, for: device)
        }

        if type == .input {
            lockedInputVolumes = lockedVolumes
        } else {
            lockedOutputVolumes = lockedVolumes
        }
    }

    private func currentDevice(for type: AudioDeviceType) -> AudioDevice? {
        let currentId = type == .input ? currentInputId : currentOutputId
        return cachedDevices.first { $0.type == type && $0.id == currentId }
    }

    private func lockedVolume(for type: AudioDeviceType) -> Float? {
        guard let device = currentDevice(for: type) else { return nil }
        let lockedVolumes = type == .input ? lockedInputVolumes : lockedOutputVolumes
        return lockedVolumes[device.uid]
    }

    private func activeVolume(for type: AudioDeviceType) -> Float? {
        guard let device = currentDevice(for: type),
              let level = deviceService.getVolume(for: device) else { return nil }
        guard let locked = lockedVolume(for: type),
              abs(level - locked) > RefreshConstants.volumeComparisonTolerance,
              deviceService.setVolume(locked, for: device) else { return level }
        return locked
    }
}
