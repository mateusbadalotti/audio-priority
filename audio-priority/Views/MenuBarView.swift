import SwiftUI
import CoreAudio
import AppKit

private enum VolumeConstants {
    static let minVolume: Float = 0
    static let maxVolume: Float = 1
    static let percentScale: Float = 100
    static let percentTextWidth: CGFloat = 36
    static let scrollStep: Float = 0.02
    static let muteAnimationSpeed = 1.5
    static let lowVolumeThreshold: Float = 0.33
    static let midVolumeThreshold: Float = 0.66
}

struct MenuBarView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(AudioManager.self) private var audioManager
    @State private var batteryLevels: [String: Int] = [:]

    private var bluetoothAddresses: Set<String> {
        Set((audioManager.speakerDevices + audioManager.inputDevices).compactMap {
            BluetoothBattery.address(in: $0.uid)
        })
    }

    var body: some View {
        VStack(spacing: LiquidGlassMetrics.sectionSpacing) {
            SpeakersPanel()
            MicrophonesPanel()
            if let device = audioManager.failedSelection {
                HStack {
                    Label("Could not switch to \(device.name).", systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .lineLimit(2)
                    Spacer()
                    Button {
                        audioManager.failedSelection = nil
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss")
                }
                .padding(.horizontal, LiquidGlassMetrics.panelPadding)
            }
            FooterPanel()
        }
        .padding(LiquidGlassMetrics.outerPadding)
        .frame(width: LiquidGlassMetrics.popoverWidth)
        .background(
            Color(nsColor: .windowBackgroundColor)
                .overlay(Color.black.opacity(colorScheme == .dark ? 0.40 : 0))
        )
        .environment(\.batteryLevels, batteryLevels)
        .task(id: bluetoothAddresses) {
            guard !bluetoothAddresses.isEmpty else {
                batteryLevels = [:]
                return
            }
            while !Task.isCancelled {
                let levels = await BluetoothBattery.readLevels()
                guard !Task.isCancelled else { return }
                batteryLevels = levels
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }
}

struct AudioContextMenu: View {
    let audioManager: AudioManager

    var body: some View {
        Button(audioManager.isOutputMuted == true ? "Unmute speakers" : "Mute speakers") {
            if !audioManager.toggleMute(for: .output) { NSSound.beep() }
        }
        .disabled(audioManager.isOutputMuted == nil)
        Button(audioManager.isInputMuted == true ? "Unmute microphone" : "Mute microphone") {
            if !audioManager.toggleMute(for: .input) { NSSound.beep() }
        }
        .disabled(audioManager.isInputMuted == nil)
        Button("Auto-switch") {
            audioManager.setAutoSwitchEnabled(!audioManager.isAutoSwitchEnabled)
        }
        .badge(audioManager.isAutoSwitchEnabled ? Text("✓") : nil)
        .accessibilityValue(audioManager.isAutoSwitchEnabled ? "On" : "Off")
        Divider()
        Button("Quit") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}

private struct SpeakersPanel: View {
    @Environment(AudioManager.self) private var audioManager

    var body: some View {
        DeviceSectionView(
            devices: audioManager.speakerDevices,
            currentDeviceId: audioManager.currentOutputId,
            ignoredDevices: audioManager.hiddenSpeakerDevices,
            type: .output,
            onMove: audioManager.moveSpeakerDevice,
            onSelect: audioManager.selectDevice,
            onSetIcon: audioManager.setIcon,
            onHide: audioManager.hideDevice,
            onRename: audioManager.renameDevice,
            onRestoreName: audioManager.restoreOriginalName
        ) {
            OutputVolumeSliderView()
                .id(audioManager.currentOutputId)
        }
    }
}

private struct MicrophonesPanel: View {
    @Environment(AudioManager.self) private var audioManager

    var body: some View {
        DeviceSectionView(
            devices: audioManager.inputDevices,
            currentDeviceId: audioManager.currentInputId,
            ignoredDevices: audioManager.hiddenInputDevices,
            type: .input,
            onMove: audioManager.moveInputDevice,
            onSelect: audioManager.selectDevice,
            onSetIcon: audioManager.setIcon,
            onHide: audioManager.hideDevice,
            onRename: audioManager.renameDevice,
            onRestoreName: audioManager.restoreOriginalName
        ) {
            MicVolumeSliderView()
                .id(audioManager.currentInputId)
        }
    }
}

private struct FooterPanel: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AudioManager.self) private var audioManager

    private var autoSwitchBinding: Binding<Bool> {
        Binding(
            get: { audioManager.isAutoSwitchEnabled },
            set: { isEnabled in
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) {
                    audioManager.setAutoSwitchEnabled(isEnabled)
                }
            }
        )
    }

    var body: some View {
        HStack(spacing: 8) {
            Toggle("Auto-switch", isOn: autoSwitchBinding)
                .toggleStyle(.switch)
                .controlSize(.small)
                .font(.system(size: 13, weight: .medium))
                .help("Switch to the highest-priority device when devices connect or disconnect")

            Spacer(minLength: 0)

            IgnoredDevicesMenu()

            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Image(systemName: "power")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: LiquidGlassMetrics.iconButtonSize, height: LiquidGlassMetrics.iconButtonSize)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut("q")
            .accessibilityLabel("Quit AudioPriority")
            .help("Quit AudioPriority")
        }
        .padding(.leading, LiquidGlassMetrics.panelPadding)
        .padding(.trailing, 6)
    }
}

struct OutputVolumeSliderView: View {
    @Environment(AudioManager.self) private var audioManager

    private var volumeIcon: String {
        if audioManager.volume <= VolumeConstants.minVolume {
            return "speaker.fill"
        } else if audioManager.volume < VolumeConstants.lowVolumeThreshold {
            return "speaker.wave.1.fill"
        } else if audioManager.volume < VolumeConstants.midVolumeThreshold {
            return "speaker.wave.2.fill"
        } else {
            return "speaker.wave.3.fill"
        }
    }

    var body: some View {
        SmoothVolumeSlider(
            title: "Speakers",
            icon: audioManager.isOutputMuted == true ? "speaker.slash.fill" : volumeIcon,
            isMuted: audioManager.isOutputMuted,
            muteLabel: audioManager.isOutputMuted == true ? "Unmute speakers" : "Mute speakers",
            onToggleMute: { audioManager.toggleMute(for: .output) },
            accessibilityLabel: "Output volume",
            lockAccessibilityLabel: audioManager.isOutputVolumeLocked
                ? "Unlock speaker volume"
                : "Lock speaker volume",
            value: audioManager.volume,
            isAvailable: audioManager.isOutputVolumeAvailable,
            isLocked: audioManager.isOutputVolumeLocked,
            onChange: audioManager.setVolume,
            onToggleLock: audioManager.toggleOutputVolumeLock
        )
    }
}

struct MicVolumeSliderView: View {
    @Environment(AudioManager.self) private var audioManager

    var body: some View {
        SmoothVolumeSlider(
            title: "Microphones",
            icon: audioManager.isInputMuted == true ? "mic.slash.fill" : "mic.fill",
            isMuted: audioManager.isInputMuted,
            muteLabel: audioManager.isInputMuted == true ? "Unmute microphone" : "Mute microphone",
            onToggleMute: { audioManager.toggleMute(for: .input) },
            accessibilityLabel: "Microphone volume",
            lockAccessibilityLabel: audioManager.isInputVolumeLocked
                ? "Unlock microphone volume"
                : "Lock microphone volume",
            value: audioManager.micVolume,
            isAvailable: audioManager.isInputVolumeAvailable,
            isLocked: audioManager.isInputVolumeLocked,
            onChange: audioManager.setMicVolume,
            onToggleLock: audioManager.toggleInputVolumeLock
        )
    }
}

struct SmoothVolumeSlider: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let title: LocalizedStringResource
    let icon: String
    let isMuted: Bool?
    let muteLabel: LocalizedStringResource
    let onToggleMute: () -> Bool
    @State private var muteFailed = false
    @State private var isHoveringMute = false
    let accessibilityLabel: LocalizedStringResource
    let lockAccessibilityLabel: LocalizedStringResource
    let value: Float
    let isAvailable: Bool
    let isLocked: Bool
    let onChange: (Float) -> Void
    let onToggleLock: () -> Void

    private var percentText: String {
        if !isAvailable {
            return "-"
        }
        let percent = Int((value * VolumeConstants.percentScale).rounded())
        return "\(percent)%"
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Button {
                    muteFailed = !onToggleMute()
                } label: {
                    LiquidGlassAudioIcon(systemName: icon)
                        .foregroundStyle(isMuted == true ? Color.red : Color.primary)
                        .contentTransition(
                            reduceMotion ? .identity : .symbolEffect(.replace, options: .speed(VolumeConstants.muteAnimationSpeed))
                        )
                        .animation(
                            reduceMotion ? nil : .easeInOut(duration: 0.15).speed(VolumeConstants.muteAnimationSpeed),
                            value: isMuted
                        )
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: icon)
                        .padding(4)
                        .background(Color.primary.opacity(isHoveringMute && isMuted != nil ? 0.1 : 0), in: Circle())
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { isHoveringMute = $0 }
                .padding(-4)
                .disabled(isMuted == nil)
                .accessibilityLabel(muteLabel)
                .help(isMuted == nil ? Text("Mute unavailable on this device") : Text(muteLabel))
                .alert("Could not change mute on this device.", isPresented: $muteFailed) {
                    Button("OK", role: .cancel) {}
                }

                Text(title)
                    .font(.system(size: 13, weight: .semibold))

                Spacer(minLength: 8)

                Text(percentText)
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .frame(width: VolumeConstants.percentTextWidth, alignment: .trailing)
                    .accessibilityHidden(true)

                Button(action: onToggleLock) {
                    Image(systemName: isLocked ? "lock.fill" : "lock.open")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(isLocked ? Color.accentColor : Color.secondary)
                        .frame(
                            width: LiquidGlassMetrics.audioIconSize,
                            height: LiquidGlassMetrics.audioIconSize
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!isAvailable && !isLocked)
                .accessibilityLabel(lockAccessibilityLabel)
                .help(Text(lockAccessibilityLabel))
            }

            if isAvailable && isLocked {
                Slider(value: .constant(value))
                    .controlSize(.small)
                    .allowsHitTesting(false)
                    .focusable(false)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(accessibilityLabel)
                    .accessibilityValue("\(percentText), locked")
            } else {
                Slider(value: Binding(get: { value }, set: { onChange($0) }))
                    .controlSize(.small)
                    .disabled(!isAvailable)
                    .accessibilityLabel(accessibilityLabel)
                    .accessibilityValue(isAvailable ? percentText : "Volume unavailable")
            }
        }
        .contentShape(Rectangle())
        .contextMenu {
            Button(action: onToggleLock) {
                Label {
                    Text(lockAccessibilityLabel)
                } icon: {
                    Image(systemName: isLocked ? "lock.open" : "lock")
                }
            }
            .disabled(!isAvailable && !isLocked)
        }
        .onScrollWheel { delta in
            guard isAvailable, !isLocked else { return }
            let newVolume = value + Float(delta) * VolumeConstants.scrollStep
            onChange(max(VolumeConstants.minVolume, min(VolumeConstants.maxVolume, newVolume)))
        }
    }
}

struct ScrollWheelModifier: ViewModifier {
    let onScroll: (CGFloat) -> Void

    func body(content: Content) -> some View {
        content.background(
            ScrollWheelReceiver(onScroll: onScroll)
        )
    }
}

struct ScrollWheelReceiver: NSViewRepresentable {
    let onScroll: (CGFloat) -> Void

    func makeNSView(context: Context) -> ScrollWheelNSView {
        let view = ScrollWheelNSView()
        view.onScroll = onScroll
        return view
    }

    func updateNSView(_ nsView: ScrollWheelNSView, context: Context) {
        nsView.onScroll = onScroll
    }
}

final class ScrollWheelNSView: NSView {
    var onScroll: ((CGFloat) -> Void)?

    override func scrollWheel(with event: NSEvent) {
        onScroll?(event.deltaY)
    }
}

extension View {
    func onScrollWheel(_ action: @escaping (CGFloat) -> Void) -> some View {
        modifier(ScrollWheelModifier(onScroll: action))
    }
}

struct DeviceSectionView<Header: View>: View {
    let devices: [AudioDevice]
    let currentDeviceId: AudioObjectID?
    let ignoredDevices: [AudioDevice]
    let type: AudioDeviceType
    let onMove: (IndexSet, Int) -> Void
    let onSelect: (AudioDevice) -> Void
    let onSetIcon: (DeviceIcon?, AudioDevice) -> Void
    var onHide: ((AudioDevice) -> Void)?
    var onRename: ((AudioDevice, String) -> Void)?
    var onRestoreName: ((AudioDevice) -> Void)?
    @ViewBuilder let header: Header

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if devices.isEmpty && ignoredDevices.isEmpty {
                Label {
                    Text(type == .input ? "No microphones connected" : "No speakers connected")
                } icon: {
                    LiquidGlassAudioIcon(systemName: type == .input ? "mic.fill" : "speaker.fill")
                }
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 6)
            } else {
                header
            }

            if !devices.isEmpty {
                DeviceListView(
                    devices: devices,
                    currentDeviceId: currentDeviceId,
                    onMove: onMove,
                    onSelect: onSelect,
                    onSetIcon: onSetIcon,
                    onHide: onHide,
                    onRename: onRename,
                    onRestoreName: onRestoreName
                )
            } else if !ignoredDevices.isEmpty {
                IgnoredDeviceRecovery(type: type, devices: ignoredDevices)
            }
        }
        .padding(LiquidGlassMetrics.panelPadding)
        .liquidGlassPanel(cornerRadius: LiquidGlassMetrics.panelCornerRadius)
    }
}

private struct IgnoredDeviceRecovery: View {
    @Environment(AudioManager.self) private var audioManager
    let type: AudioDeviceType
    let devices: [AudioDevice]

    var body: some View {
        HStack {
            Label(type == .input ? "All microphones ignored" : "All speakers ignored", systemImage: "eye.slash")
                .foregroundStyle(.secondary)
            Spacer()
            if devices.count == 1, let device = devices.first {
                Button("Show") {
                    audioManager.unhideDevice(device)
                }
                .help("Show \(device.name)")
                .accessibilityLabel("Show \(device.name)")
            } else {
                Menu("Show") {
                    RestoreDeviceButtons(devices: devices)
                }
                .fixedSize()
                .accessibilityLabel(type == .input ? "Show a microphone" : "Show a speaker")
            }
        }
        .font(.system(size: 12))
        .controlSize(.small)
    }
}

struct IgnoredDevicesMenu: View {
    @Environment(AudioManager.self) private var audioManager

    private var ignoredCount: Int {
        audioManager.hiddenSpeakerDevices.count + audioManager.hiddenInputDevices.count
    }

    var body: some View {
        if ignoredCount > 0 {
            Menu {
                ignoredSection("Speakers", devices: audioManager.hiddenSpeakerDevices)
                ignoredSection("Microphones", devices: audioManager.hiddenInputDevices)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "eye.slash")
                    Text("\(ignoredCount) ignored")
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                }
                .font(.system(size: 12))
                .frame(height: LiquidGlassMetrics.iconButtonSize)
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .foregroundStyle(Color.primary.opacity(0.8))
            .accessibilityLabel("\(ignoredCount) ignored devices")
            .help("Show ignored devices")
            .accessibilityHint("Choose a device to stop ignoring it")

            Divider()
                .frame(height: 14)
        }
    }

    @ViewBuilder
    private func ignoredSection(_ title: LocalizedStringKey, devices: [AudioDevice]) -> some View {
        if !devices.isEmpty {
            Section(title) {
                RestoreDeviceButtons(devices: devices)
            }
        }
    }
}

private struct RestoreDeviceButtons: View {
    @Environment(AudioManager.self) private var audioManager
    let devices: [AudioDevice]

    var body: some View {
        ForEach(devices) { device in
            Button {
                audioManager.unhideDevice(device)
            } label: {
                Label(device.name, systemImage: device.icon.rawValue)
            }
        }
    }
}
