import SwiftUI
import VolumeMonitorCore

struct GeneralPage: View {
    @ObservedObject var settings: SettingsViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader(title: "通用")
                    .appearAnimation()

                // 监测开关组
                VStack(spacing: 0) {
                    settingRow("启用系统音频监测") {
                        Toggle("", isOn: Binding(
                            get: { settings.monitoringEnabled },
                            set: { settings.setMonitoringEnabled($0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                    }
                    HairlineDivider().padding(.horizontal, 16)
                    settingRow("登录时启动") {
                        Toggle("", isOn: Binding(
                            get: { settings.launchAtLogin },
                            set: { settings.setLaunchAtLogin($0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                    }
                }
                .card(padding: 0)
                .appearAnimation(delay: 0.03)

                // 显示与标准组
                VStack(alignment: .leading, spacing: 6) {
                    VStack(spacing: 0) {
                        settingRow("声暴露标准") {
                            Picker("", selection: Binding(
                                get: { settings.exposureMode },
                                set: { settings.setExposureMode($0) }
                            )) {
                                Text("WHO 成人（80 dBA）").tag(ExposureMode.adult)
                                Text("保守（75 dBA）").tag(ExposureMode.conservative)
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .frame(width: 280)
                        }
                        HairlineDivider().padding(.horizontal, 16)
                        settingRow("菜单栏显示") {
                            Picker("", selection: Binding(
                                get: { settings.statusBarDisplayMode },
                                set: { settings.setStatusBarDisplayMode($0) }
                            )) {
                                Text("实时 dBA").tag(StatusBarDisplayMode.estimatedDBA)
                                Text("7 天暴露 %").tag(StatusBarDisplayMode.sevenDayDose)
                                Text("RMS dBFS").tag(StatusBarDisplayMode.rmsDBFS)
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .frame(width: 280)
                        }
                    }
                    .card(padding: 0)
                    Text("过去 7 天滚动累计，按所选标准 40 小时为 100%。")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.inkTertiary)
                        .padding(.horizontal, 6)
                }
                .appearAnimation(delay: 0.06)

                // 权限与数据组
                VStack(alignment: .leading, spacing: 6) {
                    VStack(spacing: 0) {
                        settingRow("系统音频录制权限") {
                            Button("打开系统设置…") { settings.openAudioPermissionSettings() }
                        }
                        HairlineDivider().padding(.horizontal, 16)
                        settingRow("本地数据", subtitle: "分钟明细保留 8 周，每周汇总永久保留") {
                            Button("导出 CSV…") { settings.exportCSV() }
                        }
                    }
                    .card(padding: 0)
                }
                .appearAnimation(delay: 0.09)

                Text("音量监测根据系统音频与耳机参数估算耳边声压，用于了解个人聆听习惯；估算结果不代替专业测量或医疗建议。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.inkTertiary)
                    .padding(.horizontal, 6)
                    .appearAnimation(delay: 0.12)
            }
            .frame(maxWidth: 640, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.top, 12)
            .padding(.bottom, 92)
            .frame(maxWidth: .infinity)
        }
    }

    private func settingRow<Control: View>(
        _ title: String,
        subtitle: String? = nil,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.inkTertiary)
                }
            }
            Spacer(minLength: 12)
            control()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}
