import Foundation
import CoreAudio

enum AudioDeviceType: String, Codable {
    case input
    case output
}

enum DeviceIcon: String, CaseIterable {
    case speakers = "hifispeaker.2.fill"
    case headphones
    case earbuds
    case headset
    case airPods = "airpods"
    case airPodsPro = "airpodspro"
    case airPodsMax = "airpodsmax"
    case laptop = "laptopcomputer"
    case display
    case tv
    case airPlay = "airplayaudio"
    case microphone = "mic.fill"
    case webcam = "web.camera.fill"
    case virtual = "waveform"

    var title: String {
        switch self {
        case .speakers: "Speakers"
        case .headphones: "Headphones"
        case .earbuds: "Earbuds"
        case .headset: "Headset"
        case .airPods: "AirPods"
        case .airPodsPro: "AirPods Pro"
        case .airPodsMax: "AirPods Max"
        case .laptop: "Laptop"
        case .display: "Display"
        case .tv: "TV"
        case .airPlay: "AirPlay"
        case .microphone: "Microphone"
        case .webcam: "Webcam"
        case .virtual: "Virtual device"
        }
    }

    static func detect(name: String, type: AudioDeviceType, transport: UInt32, terminal: UInt32) -> DeviceIcon {
        let name = name.lowercased()
        if transport == kAudioDeviceTransportTypeVirtual || transport == kAudioDeviceTransportTypeAggregate {
            return .virtual
        }
        if type == .input {
            if terminal == kAudioStreamTerminalTypeHeadsetMicrophone { return .headset }
            if name.contains("webcam") || name.contains("camera") { return .webcam }
            return .microphone
        }
        if name.contains("airpods max") { return .airPodsMax }
        if name.contains("airpods pro") { return .airPodsPro }
        if name.contains("airpods") { return .airPods }
        if name.contains("buds") { return .earbuds }
        if terminal == kAudioStreamTerminalTypeHeadphones || name.contains("headphone") || name.contains("headset") {
            return .headphones
        }
        switch transport {
        case kAudioDeviceTransportTypeAirPlay: return .airPlay
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return .display
        case kAudioDeviceTransportTypeBuiltIn where name.contains("macbook"): return .laptop
        default: return .speakers
        }
    }
}

struct AudioDevice: Identifiable, Equatable, Hashable {
    let id: AudioObjectID
    let uid: String
    private(set) var name: String
    let originalName: String
    let type: AudioDeviceType
    let detectedIcon: DeviceIcon
    var customIcon: DeviceIcon?

    var icon: DeviceIcon { customIcon ?? detectedIcon }
    var iconKey: String { "\(type.rawValue):\(uid)" }

    var hasCustomName: Bool {
        name != originalName
    }

    init(
        id: AudioObjectID,
        uid: String,
        name: String,
        type: AudioDeviceType,
        transport: UInt32 = kAudioDeviceTransportTypeUnknown,
        terminal: UInt32 = kAudioStreamTerminalTypeUnknown
    ) {
        self.id = id
        self.uid = uid
        self.name = name
        self.originalName = name
        self.type = type
        self.detectedIcon = DeviceIcon.detect(name: name, type: type, transport: transport, terminal: terminal)
    }

    func renamed(to displayName: String) -> AudioDevice {
        var device = self
        device.name = displayName
        return device
    }
}
