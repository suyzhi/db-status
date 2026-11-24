import AppKit
import SwiftUI
import VolumeMonitorAudio
import VolumeMonitorCore

@MainActor
final class CalibrationWizardWindowController: NSWindowController, NSWindowDelegate {
    let viewModel: CalibrationWizardViewModel

    init(
        outputMonitor: OutputDeviceMonitor,
        profiles: ProfileRepository,
        calibrationStore: CalibrationStore,
        dataStore: LocalDataStore = .shared,
        onSaved: @escaping () -> Void
    ) {
        viewModel = CalibrationWizardViewModel(
            outputMonitor: outputMonitor,
            profiles: profiles,
            calibrationStore: calibrationStore,
            dataStore: dataStore
        )
        viewModel.onSaved = onSaved
        // VM_CALIBRATION_STEP=1…6 仅供调试/截图：直接显示某一步的版面。
        if let raw = ProcessInfo.processInfo.environment["VM_CALIBRATION_STEP"],
           let number = Int(raw), let step = CalibrationWizardStep(rawValue: number) {
            viewModel.step = step
        }
        let hostingController = NSHostingController(
            rootView: CalibrationWizardView(viewModel: viewModel)
        )
        let window = NSWindow(contentViewController: hostingController)
        window.title = "EM258 耳机校准"
        window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.setContentSize(NSSize(width: 820, height: 640))
        window.center()
        super.init(window: window)
        window.delegate = self
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func showWindow(_ sender: Any?) {
        viewModel.prepareForPresentation()
        super.showWindow(sender)
    }

    func windowWillClose(_ notification: Notification) {
        viewModel.cancel()
    }

    func stopCalibration() {
        viewModel.cancel()
    }
}

struct CalibrationWizardView: View {
    @ObservedObject var viewModel: CalibrationWizardViewModel

    var body: some View {
        HStack(spacing: 0) {
            CalibrationStepRail(viewModel: viewModel)
                .frame(width: 210)
                .background(Color.primary.opacity(0.035))
            Divider()
            VStack(alignment: .leading, spacing: 16) {
                Group {
                    switch viewModel.step {
                    case .microphone: MicrophoneCalibrationStep(viewModel: viewModel)
                    case .installation: InstallationCalibrationStep(viewModel: viewModel)
                    case .frequency: FrequencyCalibrationStep(viewModel: viewModel)
                    case .volume: VolumeCalibrationStep(viewModel: viewModel)
                    case .validation: ValidationCalibrationStep(viewModel: viewModel)
                    case .absolute: AbsoluteCalibrationStep(viewModel: viewModel)
                    }
                }
                .id(viewModel.step)
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .move(edge: .trailing)),
                    removal: .opacity
                ))
                Spacer(minLength: 0)
                if viewModel.isBusy {
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressTrack(fraction: viewModel.progressFraction)
                        Text(viewModel.progressMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .contentTransition(.opacity)
                    }
                    .card(padding: 12)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
                if !viewModel.errorMessage.isEmpty {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.loud)
                        Text(viewModel.errorMessage)
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button("仅重测当前阶段") { viewModel.retryCurrentStep() }
                            .disabled(viewModel.isBusy)
                    }
                    .card(padding: 12)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .animation(.spring(response: 0.4, dampingFraction: 0.88), value: viewModel.step)
            .animation(.easeInOut(duration: 0.25), value: viewModel.isBusy)
            .animation(.easeInOut(duration: 0.25), value: viewModel.errorMessage)
        }
        .frame(minWidth: 760, minHeight: 600)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { viewModel.prepare() }
    }
}

/// 左侧步骤栏：已完成打勾，当前步骤高亮。
private struct CalibrationStepRail: View {
    @ObservedObject var viewModel: CalibrationWizardViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("EM258 校准").font(.system(size: 17, weight: .semibold))
                Text(viewModel.headphoneProfile?.name ?? "未配置耳机档案")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.bottom, 22)
            ForEach(CalibrationWizardStep.allCases, id: \.rawValue) { item in
                let state = stepState(item)
                HStack(alignment: .top, spacing: 10) {
                    VStack(spacing: 0) {
                        ZStack {
                            Circle()
                                .fill(state == .upcoming ? Theme.track : (state == .done ? Theme.safe : Theme.accent))
                                .frame(width: 24, height: 24)
                            if state == .done {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.white)
                                    .transition(.scale.combined(with: .opacity))
                            } else {
                                Text("\(item.rawValue)")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(state == .upcoming ? Color.secondary : Color.white)
                            }
                        }
                        if item != CalibrationWizardStep.allCases.last {
                            Rectangle()
                                .fill(state == .done ? Theme.safe.opacity(0.6) : Theme.track)
                                .frame(width: 2, height: 22)
                        }
                    }
                    Text(item.title)
                        .font(.system(size: 13, weight: state == .current ? .semibold : .regular))
                        .foregroundStyle(state == .upcoming ? .secondary : .primary)
                        .padding(.top, 3)
                }
                .animation(.spring(response: 0.4, dampingFraction: 0.8), value: state)
            }
            Spacer()
            Label("麦克风只在这个窗口内使用", systemImage: "mic.slash")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(20)
    }

    private enum StepState { case done, current, upcoming }

    private func stepState(_ item: CalibrationWizardStep) -> StepState {
        if viewModel.saved { return .done }
        if item.rawValue < viewModel.step.rawValue { return .done }
        return item == viewModel.step ? .current : .upcoming
    }
}
