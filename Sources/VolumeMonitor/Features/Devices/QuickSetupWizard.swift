import Combine
import Foundation
import VolumeMonitorAudio
import VolumeMonitorCore

/// 官方标称参数明确的有线耳机预设。所有值均为厂商公开标称，结果属
/// "规格估算"；输出源按典型 1.0 Vrms 估算（可在高级选项中调整）。
struct WiredPreset: Identifiable {
    let id: String
    let manufacturer: String
    let name: String
    let sensitivity: SensitivitySpec

    var equivalentDBV: Float? { sensitivity.dbPerVolt }

    var summary: String {
        switch sensitivity {
        case .dbPerVolt(let v):
            return String(format: "%.0f dB/V", v)
        case .dbPerMilliwatt(let v, let ohm):
            return String(format: "%.0f dB/mW · %.0f Ω", v, ohm)
        }
    }

    static let library: [WiredPreset] = [
        WiredPreset(
            id: "sony-mdr7506",
            manufacturer: "索尼",
            name: "MDR-7506（监听头戴）",
            sensitivity: .dbPerMilliwatt(value: 106, impedanceOhms: 63)
        ),
        WiredPreset(
            id: "sennheiser-hd600",
            manufacturer: "森海塞尔",
            name: "HD 600（开放头戴）",
            sensitivity: .dbPerMilliwatt(value: 97, impedanceOhms: 300)
        ),
        WiredPreset(
            id: "audio-technica-ath-m50x",
            manufacturer: "铁三角",
            name: "ATH-M50x（监听头戴）",
            sensitivity: .dbPerMilliwatt(value: 99, impedanceOhms: 38)
        ),
    ]
}

@MainActor
final class QuickSetupWizardViewModel: ObservableObject {
    enum Step: Equatable {
        case kind
        case wired
        case bluetooth
        case confirm
    }

    @Published var step: Step = .kind
    @Published var selectedKind: TransducerKind?
    @Published var selectedPreset: WiredPreset?
    /// 蓝牙/音箱引导式实测：系统音量 25% / 50% / 100% 时的 dBA 读数。
    @Published var btReadingsString: [String] = ["", "", ""]
    @Published var profileName = ""
    @Published var message = ""

    private let outputMonitor: OutputDeviceMonitor
    private let profiles: ProfileRepository

    var deviceName: String { outputMonitor.snapshot().name ?? "当前设备" }
    var deviceUID: String? { outputMonitor.snapshot().uid }

    var canSave: Bool {
        guard let uid = deviceUID, !uid.isEmpty else { return false }
        switch step {
        case .kind:
            return selectedKind != nil
        case .wired:
            return selectedPreset != nil
        case .bluetooth:
            return btReadings.count >= 1
        case .confirm:
            return (selectedKind == .wiredHeadphones && selectedPreset != nil)
                || (selectedKind == .calibratedDevice && btReadings.count >= 1)
        }
    }

    var btReadings: [(scalar: Float, dba: Float)] {
        let pairs: [(scalar: Float, index: Int)] = [(0.25, 0), (0.5, 1), (1.0, 2)]
        return pairs.compactMap { pair in
            let text = btReadingsString.indices.contains(pair.index) ? btReadingsString[pair.index] : ""
            guard let value = Float(text), value.isFinite else { return nil }
            return (pair.scalar, value)
        }
    }

    init(outputMonitor: OutputDeviceMonitor, profiles: ProfileRepository) {
        self.outputMonitor = outputMonitor
        self.profiles = profiles
        profileName = outputMonitor.snapshot().name ?? "我的耳机"
    }

    func save() -> Bool {
        guard let uid = deviceUID, !uid.isEmpty else {
            message = "当前无法读取输出设备 UID，请先在高级选项中绑定。"
            return false
        }
        let profile: TransducerProfile
        switch selectedKind {
        case .wiredHeadphones:
            guard let preset = selectedPreset else { return false }
            profile = TransducerProfile(
                name: "\(preset.manufacturer) \(preset.name)",
                deviceUID: uid,
                kind: .wiredHeadphones,
                sensitivity: preset.sensitivity,
                outputSource: OutputSourceProfile(maxOutputVRMS: 1.0, volumeCurve: []),
                reference: "\(preset.manufacturer) \(preset.name) 官方标称参数（参考值）",
                isConfirmed: true
            )
        case .calibratedDevice:
            let points = btReadings.map {
                AcousticCalibrationPoint(volumeScalar: $0.scalar, fullScaleDBA: $0.dba)
            }
            guard !points.isEmpty else {
                message = "请至少填写一个音量档位的实测 dBA 读数。"
                return false
            }
            let name = profileName.trimmingCharacters(in: .whitespaces)
            profile = TransducerProfile(
                name: name.isEmpty ? deviceName : name,
                deviceUID: uid,
                kind: .calibratedDevice,
                acousticCalibrationPoints: points,
                reference: "用户使用分贝仪在 25%/50%/100% 系统音量实测",
                isConfirmed: true
            )
        case nil:
            return false
        }
        do {
            try profiles.save(profile)
            return true
        } catch {
            message = "保存失败：\(error.localizedDescription)"
            return false
        }
    }
}
