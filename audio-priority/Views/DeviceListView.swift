import SwiftUI
import CoreAudio

extension EnvironmentValues {
    @Entry var batteryLevels: [String: Int] = [:]
}

struct DeviceListView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let devices: [AudioDevice]
    let currentDeviceId: AudioObjectID?
    let onMove: (IndexSet, Int) -> Void
    let onSelect: (AudioDevice) -> Void
    let onSetIcon: (DeviceIcon?, AudioDevice) -> Void
    var onHide: ((AudioDevice) -> Void)?
    var onRename: ((AudioDevice, String) -> Void)?
    var onRestoreName: ((AudioDevice) -> Void)?

    @GestureState private var drag: (index: Int, offset: CGFloat)?
    @State private var deviceBeingRenamed: AudioDevice?
    @State private var proposedName = ""
    @State private var isRenameDialogPresented = false

    private let maxVisibleRows = 6
    private let rowHeight: CGFloat = 30
    private let rowSpacing: CGFloat = 2

    private var rowStride: CGFloat { rowHeight + rowSpacing }

    private var dropRow: Int? {
        guard let drag else { return nil }
        return targetRow(from: drag.index, offset: drag.offset)
    }

    private var moveAnimation: Animation? {
        reduceMotion ? nil : .snappy(duration: 0.16)
    }

    init(
        devices: [AudioDevice],
        currentDeviceId: AudioObjectID?,
        onMove: @escaping (IndexSet, Int) -> Void,
        onSelect: @escaping (AudioDevice) -> Void,
        onSetIcon: @escaping (DeviceIcon?, AudioDevice) -> Void,
        onHide: ((AudioDevice) -> Void)? = nil,
        onRename: ((AudioDevice, String) -> Void)? = nil,
        onRestoreName: ((AudioDevice) -> Void)? = nil
    ) {
        self.devices = devices
        self.currentDeviceId = currentDeviceId
        self.onMove = onMove
        self.onSelect = onSelect
        self.onSetIcon = onSetIcon
        self.onHide = onHide
        self.onRename = onRename
        self.onRestoreName = onRestoreName
    }

    var body: some View {
        Group {
            if devices.count > maxVisibleRows {
                ScrollView {
                    rows
                }
                .frame(height: CGFloat(maxVisibleRows) * rowStride - rowSpacing)
            } else {
                rows
            }
        }
        .alert(
            "Rename device",
            isPresented: $isRenameDialogPresented,
            presenting: deviceBeingRenamed
        ) { device in
            TextField("Device name", text: $proposedName)
            Button("Cancel", role: .cancel) {
                deviceBeingRenamed = nil
            }
            Button("Save") {
                onRename?(device, proposedName)
                deviceBeingRenamed = nil
            }
            .disabled(proposedName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } message: { device in
            Text("Original name: \(device.originalName)")
        }
    }

    private var rows: some View {
        VStack(spacing: rowSpacing) {
            ForEach(devices.enumerated(), id: \.element.id) { index, device in
                DraggableDeviceRow(
                    device: device,
                    index: previewIndex(for: index),
                    isSelected: device.id == currentDeviceId,
                    onSelect: { onSelect(device) },
                    onSetIcon: { onSetIcon($0, device) },
                    onHide: onHide,
                    onRename: onRename == nil ? nil : { beginRenaming(device) },
                    onRestoreName: onRestoreName,
                    onMoveUp: index > 0 ? { move(from: index, to: index - 1) } : nil,
                    onMoveDown: index < devices.count - 1 ? { move(from: index, to: index + 2) } : nil,
                    isDragging: drag?.index == index,
                    rowHeight: rowHeight,
                    deviceCount: devices.count
                )
                .gesture(dragGesture(for: index, device: device))
                .offset(y: rowOffset(for: index))
                .animation(drag?.index == index ? nil : moveAnimation, value: dropRow)
                .zIndex(drag?.index == index ? 1 : 0)
            }
        }
        .background(alignment: .top) {
            if let dropRow {
                RoundedRectangle(cornerRadius: LiquidGlassMetrics.controlCornerRadius, style: .continuous)
                    .fill(Color.accentColor.opacity(0.14))
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .frame(height: rowHeight)
                    .offset(y: CGFloat(dropRow) * rowStride)
                    .animation(moveAnimation, value: dropRow)
                    .accessibilityHidden(true)
            }
        }
    }

    private func beginRenaming(_ device: AudioDevice) {
        proposedName = device.name
        deviceBeingRenamed = device
        isRenameDialogPresented = true
    }

    private func move(from index: Int, to destination: Int) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) {
            onMove(IndexSet(integer: index), destination)
        }
    }

    func targetRow(from index: Int, offset: CGFloat) -> Int {
        let change = Int((offset / rowStride).rounded())
        return max(0, min(devices.count - 1, index + change))
    }

    func moveDestination(from index: Int, offset: CGFloat) -> Int? {
        let target = targetRow(from: index, offset: offset)
        guard target != index else { return nil }
        return target > index ? target + 1 : target
    }

    private func previewIndex(for index: Int) -> Int {
        guard let drag, let target = dropRow else { return index }
        if index == drag.index { return target }
        if index > drag.index && index <= target { return index - 1 }
        if index < drag.index && index >= target { return index + 1 }
        return index
    }

    private func rowOffset(for index: Int) -> CGFloat {
        guard let drag else { return 0 }
        if index == drag.index {
            let top = -CGFloat(index) * rowStride
            let bottom = CGFloat(devices.count - 1 - index) * rowStride
            return max(top, min(bottom, drag.offset))
        }
        return CGFloat(previewIndex(for: index) - index) * rowStride
    }

    private func dragGesture(for index: Int, device: AudioDevice) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .global)
            .updating($drag) { value, state, _ in
                state = (index, value.translation.height)
            }
            .onEnded { value in
                guard devices.indices.contains(index), devices[index].id == device.id else { return }
                guard let target = moveDestination(from: index, offset: value.translation.height) else { return }
                move(from: index, to: target)
            }
    }
}

struct DraggableDeviceRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.batteryLevels) private var batteryLevels

    let device: AudioDevice
    let index: Int
    let isSelected: Bool
    let onSelect: () -> Void
    let onSetIcon: (DeviceIcon?) -> Void
    var onHide: ((AudioDevice) -> Void)?
    var onRename: (() -> Void)?
    var onRestoreName: ((AudioDevice) -> Void)?
    var onMoveUp: (() -> Void)?
    var onMoveDown: (() -> Void)?
    let isDragging: Bool
    let rowHeight: CGFloat
    let deviceCount: Int

    @State private var isHovering = false

    private var showsHandle: Bool { isHovering && !isDragging }

    private var batteryLevel: Int? {
        BluetoothBattery.address(in: device.uid).flatMap { batteryLevels[$0] }
    }

    private var deviceStatus: String {
        let status = isSelected ? "Current device" : "Available device"
        guard let batteryLevel else { return status }
        return "\(status), battery \(batteryLevel)%"
    }

    var body: some View {
        Button(action: onSelect) {
            rowContent
        }
        .buttonStyle(.plain)
        .accessibilityLabel(device.name)
        .accessibilityValue(deviceStatus)
        .accessibilityHint("Priority \(index + 1) of \(deviceCount)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityActions {
            deviceActions
        }
        .help(device.hasCustomName ? "\(device.name) (\(device.originalName))" : device.name)
        .contentShape(Rectangle())
        .contextMenu {
            deviceActions
        }
        .overlay(alignment: .trailing) {
            if isHovering && !isDragging {
                moreActionsMenu
                    .padding(.trailing, 4)
                    .transition(.opacity)
            } else if isSelected {
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: LiquidGlassMetrics.iconButtonSize)
                    .padding(.trailing, 4)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.12)) {
                isHovering = hovering
            }
        }
    }

    @ViewBuilder
    private var deviceActions: some View {
        if onMoveUp != nil || onMoveDown != nil {
            if let onMoveUp {
                Button(action: onMoveUp) {
                    Label("Move up", systemImage: "arrow.up")
                }
            }
            if let onMoveDown {
                Button(action: onMoveDown) {
                    Label("Move down", systemImage: "arrow.down")
                }
            }
            Divider()
        }

        if let onRename {
            Button(action: onRename) {
                Label("Rename device...", systemImage: "pencil")
            }
        }

        if device.hasCustomName, let onRestoreName {
            Button {
                onRestoreName(device)
            } label: {
                Label("Restore original name", systemImage: "arrow.counterclockwise")
            }
        }

        Menu("Icon", systemImage: device.icon.rawValue) {
            iconOption(nil)
            Divider()
            ForEach(DeviceIcon.allCases, id: \.self) { icon in
                iconOption(icon)
            }
        }

        if let onHide {
            Divider()
            Button {
                onHide(device)
            } label: {
                let deviceLabel = device.type == .input ? "microphone" : "speaker"
                Label("Ignore \(deviceLabel)", systemImage: "eye.slash")
            }
        }
    }

    private func iconOption(_ icon: DeviceIcon?) -> some View {
        let selected = device.customIcon == icon
        let title = NSAttributedString(
            string: icon?.title ?? "Automatic",
            attributes: selected ? [.font: NSFont.boldSystemFont(ofSize: NSFont.systemFontSize)] : [:]
        )
        return Button {
            onSetIcon(icon)
        } label: {
            Label {
                Text(AttributedString(title))
            } icon: {
                Image(systemName: (icon ?? device.detectedIcon).rawValue)
            }
        }
        .labelStyle(.titleAndIcon)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var moreActionsMenu: some View {
        Menu {
            deviceActions
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: LiquidGlassMetrics.iconButtonSize, height: rowHeight)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityHidden(true)
    }

    private var rowContent: some View {
        HStack(spacing: 8) {
            PriorityBar(isActive: isSelected)

            ZStack {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .opacity(showsHandle ? 1 : 0)
                    .scaleEffect(showsHandle ? 1 : 0.8)

                Text("\(index + 1)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(isSelected || isDragging ? Color.accentColor : Color.primary.opacity(0.55))
                    .opacity(showsHandle ? 0 : 1)
                    .scaleEffect(showsHandle ? 0.8 : 1)
            }
            .frame(width: 16)
            .animation(
                reduceMotion ? nil : .easeInOut(duration: 0.12),
                value: isDragging
            )

            LiquidGlassAudioIcon(systemName: device.icon.rawValue, symbolSize: 13)
                .foregroundStyle(isSelected ? Color.accentColor : Color.primary.opacity(0.8))

            Text(device.name)
                .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(.primary)

            Spacer(minLength: 0)

            if let batteryLevel {
                let symbolStep = 25
                let charge = Int((Double(batteryLevel) / Double(symbolStep)).rounded()) * symbolStep
                HStack(spacing: 4) {
                    Image(systemName: "battery.\(charge)percent")
                    Text("\(batteryLevel)%")
                        .monospacedDigit()
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.primary.opacity(0.8))
                .fixedSize()
            }
        }
        .padding(.trailing, LiquidGlassMetrics.iconButtonSize)
        .padding(.horizontal, 8)
        .frame(height: rowHeight)
        .liquidGlassRowBackground(
            isActive: isHovering,
            isProminent: isSelected
        )
        .background {
            if isDragging {
                RoundedRectangle(cornerRadius: LiquidGlassMetrics.controlCornerRadius, style: .continuous)
                    .fill(.regularMaterial)
                    .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
            }
        }
        .animation(
            reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.7),
            value: isSelected
        )
        .overlay(
            RoundedRectangle(cornerRadius: LiquidGlassMetrics.controlCornerRadius, style: .continuous)
                .stroke(isDragging ? Color.accentColor : Color.clear, lineWidth: 1.5)
        )
        .scaleEffect(isDragging && !reduceMotion ? 0.96 : 1)
        .animation(
            reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.7),
            value: isDragging
        )
    }
}

struct PriorityBar: View {
    let isActive: Bool

    var body: some View {
        Capsule()
            .fill(isActive ? Color.accentColor : Color.primary.opacity(0.18))
            .frame(width: 3, height: isActive ? 16 : 8)
            .accessibilityHidden(true)
    }
}
