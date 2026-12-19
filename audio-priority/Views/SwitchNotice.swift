import SwiftUI
import CoreAudio

@MainActor
final class SwitchNotice {
    var isMenuOpen = false {
        didSet {
            if isMenuOpen {
                task?.cancel()
                pending.removeAll()
                dismiss()
            }
        }
    }

    private var pending: [AudioDeviceType: AudioDevice] = [:]
    private var task: Task<Void, Never>?
    private var panel: NSPanel?

    private func dismiss() {
        panel?.orderOut(nil)
        panel = nil
    }

    func queue(_ device: AudioDevice, currentID: @escaping (AudioDeviceType) -> AudioObjectID?) {
        guard !isMenuOpen else { return }
        pending[device.type] = device
        task?.cancel()
        task = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled, let self else { return }
            let devices = [pending[.output], pending[.input]].compactMap { $0 }
                .filter { currentID($0.type) == $0.id }
            pending.removeAll()
            dismiss()
            guard !devices.isEmpty else { return }
            show(devices)
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let panel else { return }
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                await NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.18
                    panel.animator().alphaValue = 0
                }
            }
            if !Task.isCancelled { dismiss() }
        }
    }

    private func show(_ devices: [AudioDevice]) {
        let icons = NSApp.windows.filter { $0.level == .statusBar && $0.isVisible && $0.screen != nil }
        let pointer = NSEvent.mouseLocation
        guard let icon = icons.first(where: { $0.screen?.frame.contains(pointer) == true }) ?? icons.first,
              let screen = icon.screen else { return }

        let host = NSHostingView(rootView: SwitchNoticeView(devices: devices))
        let size = host.fittingSize
        let margin: CGFloat = 6
        let bounds = screen.visibleFrame.insetBy(dx: margin, dy: 0)
        let x = min(max(icon.frame.midX - size.width / 2, bounds.minX), bounds.maxX - size.width)
        let y = min(icon.frame.minY, bounds.maxY) - margin - size.height
        let window = NSPanel(
            contentRect: NSRect(origin: NSPoint(x: x, y: y), size: size),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = host
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.ignoresMouseEvents = true
        window.level = .popUpMenu
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel = window
        window.orderFrontRegardless()
        let announcement = devices.map { "\($0.type == .input ? "Microphone" : "Output"): \($0.name)" }
        AccessibilityNotification.Announcement(announcement.joined(separator: ", ")).post()
    }
}

struct SwitchNoticeView: View {
    let devices: [AudioDevice]

    var combinesRoles: Bool {
        guard devices.count == 2, devices[0].name == devices[1].name else { return false }
        if devices[0].uid == devices[1].uid { return true }
        guard let address = BluetoothBattery.address(in: devices[0].uid) else { return false }
        return address == BluetoothBattery.address(in: devices[1].uid)
    }

    var body: some View {
        let combined = combinesRoles
        VStack(alignment: .leading, spacing: 6) {
            ForEach(combined ? [devices[0]] : devices, id: \.type) { device in
                HStack(spacing: 8) {
                    HStack(spacing: 3) {
                        LiquidGlassAudioIcon(systemName: device.icon.rawValue)
                        if combined, let input = devices.last, input.icon != device.icon {
                            LiquidGlassAudioIcon(systemName: input.icon.rawValue)
                        }
                    }
                    .foregroundStyle(Color.accentColor)
                    Text(device.name)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(maxWidth: LiquidGlassMetrics.popoverWidth)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: LiquidGlassMetrics.panelCornerRadius))
    }
}
