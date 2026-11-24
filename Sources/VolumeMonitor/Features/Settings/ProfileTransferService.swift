import AppKit
import Foundation
import UniformTypeIdentifiers
import VolumeMonitorCore

/// 封装档案导入/导出与声暴露 CSV 导出的 AppKit 文件面板与交互流程。
@MainActor
enum ProfileTransferService {
    static func exportExposureCSV(historyPoints: [ExposureHistoryPoint]) -> String? {
        let panel = NSSavePanel()
        panel.title = "导出本地声暴露记录"
        panel.nameFieldStringValue = "VolumeMonitor-exposure.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        guard panel.runModal() == .OK, let url = panel.url else { return nil }

        let formatter = ISO8601DateFormatter()
        var csv = "minute,equivalent_dBA,peak_dBA,device_uid\n"
        for point in historyPoints {
            let uid = point.deviceUID.replacingOccurrences(of: "\"", with: "\"\"")
            csv += "\(formatter.string(from: point.minute)),\(point.equivalentLevelDBA),\(point.peakDBA),\"\(uid)\"\n"
        }
        do {
            try csv.write(to: url, atomically: true, encoding: .utf8)
            return "CSV 已导出"
        } catch {
            return "CSV 导出失败：\(error.localizedDescription)"
        }
    }

    static func exportProfiles(
        profiles: [TransducerProfile],
        calibrations: [CalibrationProfile]
    ) -> String? {
        let panel = NSSavePanel()
        panel.title = "导出设备档案与校准"
        panel.nameFieldStringValue = "VolumeMonitor-档案.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return nil }

        let bundle = ProfileExportBundle(
            exportedAt: .now,
            profiles: profiles,
            calibrations: calibrations
        )
        do {
            try bundle.encoded().write(to: url, options: [.atomic])
            return "已导出 \(bundle.profiles.count) 个档案、\(bundle.calibrations.count) 个校准"
        } catch {
            return "导出失败：\(error.localizedDescription)"
        }
    }

    static func importProfiles(
        profiles: ProfileRepository,
        calibrationStore: CalibrationStore,
        dataStore: LocalDataStore,
        currentDevice: OutputDeviceSnapshot
    ) -> (message: String, didImport: Bool)? {
        let panel = NSOpenPanel()
        panel.title = "导入设备档案与校准"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return nil }

        let bundle: ProfileExportBundle
        do {
            bundle = try ProfileExportBundle.decode(Data(contentsOf: url))
        } catch {
            return ("导入失败：\(error.localizedDescription)", false)
        }

        var importedNames: [String] = []
        var calibrationCount = 0
        var problems: [String] = []
        for original in bundle.profiles {
            var profile = original
            var reboundUID: String?
            if let currentUID = currentDevice.uid, original.deviceUID != currentUID {
                switch askBinding(
                    for: original,
                    existingOnCurrent: profiles.profile(for: currentUID),
                    currentUID: currentUID,
                    currentName: currentDevice.name
                ) {
                case .bindToCurrent:
                    profile.deviceUID = currentUID
                    reboundUID = currentUID
                case .keepOriginal:
                    break
                case .skip:
                    continue
                }
            }
            do {
                try profiles.save(profile)
                importedNames.append(profile.name)
            } catch {
                problems.append("\(profile.name)：\(error.localizedDescription)")
                continue
            }
            for calibration in bundle.calibrations(for: original, reboundTo: reboundUID, deviceName: currentDevice.name) {
                do {
                    try calibrationStore.save(calibration)
                    calibrationCount += 1
                } catch {
                    problems.append("\(profile.name) 的校准：\(error.localizedDescription)")
                }
            }
        }

        if !importedNames.isEmpty {
            try? dataStore.addAnnotation(ExposureAnnotation(
                title: "导入档案",
                detail: "\(importedNames.joined(separator: "、"))（含 \(calibrationCount) 个校准）；此后相关设备的数值口径随之改变"
            ))
        }
        let message = (["已导入 \(importedNames.count) 个档案、\(calibrationCount) 个校准"] + problems)
            .joined(separator: "；")
        return (message, true)
    }

    private enum ImportBinding { case bindToCurrent, keepOriginal, skip }

    private static func askBinding(
        for profile: TransducerProfile,
        existingOnCurrent: TransducerProfile?,
        currentUID: String,
        currentName: String?
    ) -> ImportBinding {
        let alert = NSAlert()
        alert.messageText = "导入「\(profile.name)」"
        var info = "档案原来绑定的设备 UID：\(profile.deviceUID)\n当前输出设备：\(currentName ?? currentUID)"
        if let existingOnCurrent, existingOnCurrent.id != profile.id {
            info += "\n\n绑定到当前设备会替换它现有的档案「\(existingOnCurrent.name)」。"
        }
        alert.informativeText = info + "\n\n换了电脑或转接头时，设备 UID 通常会变。"
        alert.addButton(withTitle: "绑定到当前输出设备")
        alert.addButton(withTitle: "保留原设备 UID")
        alert.addButton(withTitle: "跳过")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return .bindToCurrent
        case .alertSecondButtonReturn: return .keepOriginal
        default: return .skip
        }
    }
}
