import Combine
import Foundation
import VolumeMonitorAudio
import VolumeMonitorCore

struct DeviceCardInfo: Identifiable {
    enum BadgeStyle { case measured, calibrated, warning, neutral }

    var id: String { deviceUID }
    let deviceUID: String
    let title: String
    let subtitle: String
    let isCurrent: Bool
    let hasProfile: Bool
    let canCalibrate: Bool
    let badge: String
    let badgeStyle: BadgeStyle
    let facts: [(label: String, value: String)]
    let checks: [String]
    let frequencyPoints: [FrequencyCalibrationPoint]
    let issue: String?
}

@MainActor
final class DevicesModel: ObservableObject {
    @Published private(set) var cards: [DeviceCardInfo] = []

    private let profiles: ProfileRepository
    private let calibrationStore: CalibrationStore
    private let outputMonitor: OutputDeviceMonitor

    init(
        profiles: ProfileRepository,
        calibrationStore: CalibrationStore,
        outputMonitor: OutputDeviceMonitor
    ) {
        self.profiles = profiles
        self.calibrationStore = calibrationStore
        self.outputMonitor = outputMonitor
    }

    func reload() {
        let current = outputMonitor.snapshot()
        var result = profiles.allProfiles.map { card(for: $0, current: current) }
        if let uid = current.uid, !result.contains(where: { $0.deviceUID == uid }) {
            result.append(DeviceCardInfo(
                deviceUID: uid,
                title: current.name ?? uid,
                subtitle: "当前输出 · 尚未配置档案",
                isCurrent: true,
                hasProfile: false,
                canCalibrate: false,
                badge: "未配置",
                badgeStyle: .warning,
                facts: [],
                checks: [],
                frequencyPoints: [],
                issue: nil
            ))
        }
        cards = result.sorted {
            if $0.isCurrent != $1.isCurrent { return $0.isCurrent }
            return $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
    }

    private func card(for profile: TransducerProfile, current: OutputDeviceSnapshot) -> DeviceCardInfo {
        let isCurrent = profile.deviceUID == current.uid
        var facts: [(String, String)] = []
        var checks: [String] = []
        var frequencyPoints: [FrequencyCalibrationPoint] = []
        var badge = "规格估算"
        var style = DeviceCardInfo.BadgeStyle.neutral
        var issue: String?

        switch profile.kind {
        case .wiredHeadphones:
            switch profile.sensitivity {
            case .dbPerVolt(let value):
                facts.append(("灵敏度", "\(Self.number(value)) dB/V @ \(Int(profile.sensitivityReferenceHz ?? 1_000)) Hz"))
            case .dbPerMilliwatt(let value, let impedance):
                facts.append(("灵敏度", "\(Self.number(value)) dB/mW · \(Self.number(impedance)) Ω"))
            case nil:
                break
            }
            if let source = profile.outputSource {
                facts.append(("最大输出", "\(Self.number(source.maxOutputVRMS)) Vrms"))
            }
        case .calibratedDevice:
            badge = "声学校准点"
            facts.append(("校准点", "\(profile.acousticCalibrationPoints.count) 个"))
        }
        if let offset = profile.calibration?.offsetDB {
            facts.append(("手动偏移", String(format: "%+.1f dB", offset)))
        }

        switch calibrationStore.resolution(headphoneProfileID: profile.id, outputDeviceUID: profile.deviceUID) {
        case .active(let calibration):
            if calibration.frequencyCalibrationUsable {
                checks.append("频响 \(calibration.frequencyPoints.count) 点")
                frequencyPoints = calibration.frequencyPoints
            }
            if calibration.volumeCalibrationUsable {
                checks.append(calibration.volumeCurveCoversFullScale ? "音量曲线 25%–100%" : "音量曲线 30%–70%（旧版）")
            }
            if calibration.absoluteCalibrationMode == .acousticReference,
               calibration.absoluteValidationIssue == nil,
               let reference = calibration.acousticReference {
                checks.append("对标：\(reference.referenceDescription)")
                facts.append(("50% 音量满幅", String(format: "%.1f dB SPL", reference.fullScaleRMSSPLAtReferenceVolume)))
                badge = "实测绝对校准"
                style = .measured
            } else {
                checks.append("绝对值按耳机规格换算")
                badge = "已校准"
                style = .calibrated
            }
            facts.append(("校准日期", calibration.createdAt.formatted(date: .abbreviated, time: .omitted)))
        case .invalid(let reason):
            badge = "校准不可用"
            style = .warning
            issue = reason
        case .outputMismatch, .notCalibrated:
            break
        }

        return DeviceCardInfo(
            deviceUID: profile.deviceUID,
            title: profile.name,
            subtitle: isCurrent ? "\(current.name ?? "当前设备") · 当前输出" : profile.deviceUID,
            isCurrent: isCurrent,
            hasProfile: true,
            canCalibrate: isCurrent && profile.kind == .wiredHeadphones,
            badge: badge,
            badgeStyle: style,
            facts: facts,
            checks: checks,
            frequencyPoints: frequencyPoints,
            issue: issue
        )
    }

    private static func number(_ value: Float) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.2f", value)
    }
}
