import SwiftUI
import VolumeMonitorCore

/// 编辑一个设备档案的全部参数。只在需要时弹出，平时不常驻。
struct ProfileEditorSheet: View {
    @ObservedObject var settings: SettingsViewModel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(settings.editingExists ? "编辑档案" : "新建档案").font(.headline)
                    Text("\(settings.deviceName) · \(settings.deviceUID)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }
            .padding(20)
            Form {
                Section {
                    TextField("档案名称", text: $settings.profileName)
                    Picker("档案类型", selection: $settings.kind) {
                        ForEach(TransducerKind.allCases, id: \.self) { kind in
                            Text(kind.displayName).tag(kind)
                        }
                    }
                }
                if settings.kind == .wiredHeadphones {
                    Section {
                        Picker("灵敏度单位", selection: $settings.sensitivityUnit) {
                            Text("dB/V").tag("dbPerVolt")
                            Text("dB/mW").tag("dbPerMilliwatt")
                        }
                        TextField("灵敏度数值", text: $settings.sensitivityValue)
                        if settings.sensitivityUnit == "dbPerMilliwatt" {
                            TextField("阻抗 (Ω)", text: $settings.impedanceOhms)
                        }
                        TextField("灵敏度测量频率 (Hz)", text: $settings.sensitivityReferenceHz)
                        TextField("输出源最大 Vrms", text: $settings.maxOutputVRMS)
                        TextField("音量曲线（可选）", text: $settings.volumeCurveText)
                    } header: {
                        Text("耳机规格")
                    } footer: {
                        Text("测量频率按规格填写，例如“110 dB @ 1 V / 500 Hz”填 500。音量曲线例如 25=-32, 50=-19, 100=0；有 EM258 校准时以实测为准。")
                    }
                } else {
                    Section {
                        TextField("音量%=dBA", text: $settings.acousticPointsText)
                    } header: {
                        Text("声学校准点")
                    } footer: {
                        Text("例如 25=70, 50=82, 100=96；请使用可追溯的参考测量，扬声器需在固定聆听位置校准。")
                    }
                }
                Section {
                    TextField("手动校准偏移 (dB，可选)", text: $settings.calibrationOffsetDB)
                    TextField("规格/校准来源（必填）", text: $settings.reference)
                } footer: {
                    Text(settings.calibrationStatus)
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            HStack {
                if settings.editingExists {
                    Button("删除档案", role: .destructive) { settings.removeProfile() }
                }
                if settings.hasCurrentCalibration {
                    Button("删除 EM258 校准", role: .destructive) { settings.removeCalibration() }
                }
                Spacer()
                Button("取消") { settings.showEditor = false }
                    .keyboardShortcut(.cancelAction)
                Button("保存") { settings.saveProfile() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
            .padding(20)
        }
        .frame(width: 540, height: 620)
    }
}
