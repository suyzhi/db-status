import Combine
import Foundation
import SwiftUI

/// 电平条的临界阻尼物理状态与边缘渐变计算（纯值类型，便于精确单元测试）。
///
/// 采用解析解临界阻尼二阶弹簧（ζ = 1.0，角频率 ω = 16 rad/s）：
/// - 阶跃响应在 ~0.25 s 内收敛约 91%（~0.30 s 收敛 95%），无过冲回弹；
/// - 位置与速度 C¹ 连续，可将 10 Hz 的 Fast 声级采样无缝融合成流畅的惯性滑动；
/// - 无声（level == nil）时目标归零至 40 dBA，同时 presence 柔和淡出。
struct LevelMeterPhysics: Equatable, Sendable {
    /// 量程范围与刻度总数（每 1.25 dBA 一格）。
    static let range = LevelZone.meterRange
    static let tickCount = 49
    /// 临界阻尼自然角频率（rad/s），对应 ~0.25 s 收敛手感。
    static let angularFrequency: Double = 16.0
    /// 有声淡入时间常数（秒）。
    static let fadeInTau: Double = 0.07
    /// 静音淡出时间常数（秒），使游标随回落至左端柔和消失。
    static let fadeOutTau: Double = 0.13
    /// 单帧积分时间上限（秒），防止窗口切回或偶发卡顿引起大步跳变。
    static let maxDeltaTime: TimeInterval = 1.0 / 20.0
    /// 49 根刻度的相邻间距。
    static let tickStep: Double = 1.0 / Double(tickCount - 1)
    /// 边缘柔光过渡宽度（覆盖约 1.15 个刻度间距）。
    static let edgeFeatherWidth: Double = tickStep * 1.15
    /// 指针跨 80 / 85 dBA 阈值时的颜色平滑过渡半宽（dBA）。
    static let zoneBlendHalfWidthDBA: Double = 0.75

    static func fraction(_ value: Double) -> Double {
        (min(max(value, range.lowerBound), range.upperBound) - range.lowerBound)
            / (range.upperBound - range.lowerBound)
    }

    private static let positionEpsilon: Double = 0.0005
    private static let velocityEpsilon: Double = 0.002
    private static let presenceEpsilon: Double = 0.002

    private(set) var fraction: Double = 0
    private(set) var velocity: Double = 0
    private(set) var presence: Double = 0
    private(set) var targetFraction: Double = 0
    private(set) var targetPresence: Double = 0

    init(initialLevel: Double? = nil) {
        snap(to: initialLevel)
    }

    var isSettled: Bool {
        abs(fraction - targetFraction) <= Self.positionEpsilon
            && abs(velocity) <= Self.velocityEpsilon
            && abs(presence - targetPresence) <= Self.presenceEpsilon
    }

    /// 立刻对齐到目标声级（用于打开弹窗、切回概览页或开启减弱动态效果时）。
    mutating func snap(to level: Double?) {
        let target = level.map(Self.fraction) ?? 0
        let active = level == nil ? 0.0 : 1.0
        fraction = target
        velocity = 0
        presence = active
        targetFraction = target
        targetPresence = active
    }

    /// 更新目标声级，保留当前位置与速度以维持惯性连续。
    mutating func setTarget(_ level: Double?) {
        targetFraction = level.map(Self.fraction) ?? 0
        targetPresence = level == nil ? 0.0 : 1.0
    }

    /// 按时间步长 dt（秒）推进一次临界阻尼弹簧与可见度过渡。
    mutating func step(dt rawDT: TimeInterval) {
        guard rawDT > 0, rawDT.isFinite else { return }
        let dt = min(rawDT, Self.maxDeltaTime)

        // 临界阻尼二阶弹簧解析解：y'' + 2ωy' + ω²y = 0
        let omega = Self.angularFrequency
        let y0 = fraction - targetFraction
        let v0 = velocity
        let decay = exp(-omega * dt)
        let c2 = v0 + omega * y0
        let nextY = (y0 + c2 * dt) * decay
        let nextV = (v0 - omega * c2 * dt) * decay

        let rawFraction = targetFraction + nextY
        if rawFraction <= 0 {
            fraction = 0
            velocity = max(0, nextV)
        } else if rawFraction >= 1 {
            fraction = 1
            velocity = min(0, nextV)
        } else {
            fraction = rawFraction
            velocity = nextV
        }

        // 游标与刻度整体显隐的一阶平滑淡入/淡出
        let tau = targetPresence >= presence ? Self.fadeInTau : Self.fadeOutTau
        let alpha = 1 - exp(-dt / tau)
        presence = min(max(presence + (targetPresence - presence) * alpha, 0), 1)

        if isSettled {
            fraction = targetFraction
            velocity = 0
            presence = targetPresence
        }
    }

    /// 计算单个刻度的点亮混合权重（0 = 未亮，1 = 全亮），在前沿形成平滑柔光过渡。
    static func tickLitAmount(
        tickFraction: Double,
        currentFraction: Double,
        presence: Double
    ) -> Double {
        guard presence > 0 else { return 0 }
        let signedDelta = tickFraction - currentFraction
        if signedDelta <= 0 { return presence }
        if signedDelta >= edgeFeatherWidth { return 0 }
        let t = 1 - signedDelta / edgeFeatherWidth
        return smoothstep(t) * presence
    }

    /// 计算指针在 80 / 85 dBA 阈值附近的三段色彩权重（safe, caution, loud）。
    static func pointerColorWeights(dBA: Double) -> (safe: Double, caution: Double, loud: Double) {
        let cautionMix = smoothstep(
            (dBA - (LevelZone.cautionThreshold - zoneBlendHalfWidthDBA))
                / (zoneBlendHalfWidthDBA * 2)
        )
        let loudMix = smoothstep(
            (dBA - (LevelZone.loudThreshold - zoneBlendHalfWidthDBA))
                / (zoneBlendHalfWidthDBA * 2)
        )
        let safeWeight = 1 - cautionMix
        let cautionWeight = cautionMix * (1 - loudMix)
        let loudWeight = cautionMix * loudMix
        return (safeWeight, cautionWeight, loudWeight)
    }

    static func smoothstep(_ x: Double) -> Double {
        let clamped = min(max(x, 0), 1)
        return clamped * clamped * (3 - 2 * clamped)
    }
}

/// 驱动 LevelMeter 的帧步进状态机。
/// 物理变量不标 `@Published`，避免在 `TimelineView` 绘制期触发视图状态修改警告；
/// 仅在启停动画或强制对齐时更新少量 `@Published` 开关，收敛静止后自动停帧以节省电量。
@MainActor
private final class LevelMeterAnimator: ObservableObject {
    @Published private(set) var isAnimating = false
    @Published private(set) var snapVersion = 0

    private var physics = LevelMeterPhysics()
    private var hasInitialized = false
    private var lastFrameDate: Date?
    private var pauseCheckScheduled = false

    func snap(to level: Double?) {
        hasInitialized = true
        physics.snap(to: level)
        lastFrameDate = nil
        pauseCheckScheduled = false
        if isAnimating { isAnimating = false }
        snapVersion &+= 1
    }

    func setTarget(_ level: Double?) {
        guard hasInitialized else {
            snap(to: level)
            return
        }
        physics.setTarget(level)
        if physics.isSettled {
            if isAnimating {
                isAnimating = false
                lastFrameDate = nil
            }
            return
        }
        if !isAnimating {
            lastFrameDate = Date()
            isAnimating = true
        }
    }

    func pause() {
        lastFrameDate = nil
        pauseCheckScheduled = false
        if isAnimating { isAnimating = false }
    }

    func renderState(
        at date: Date,
        fallbackLevel: Double?,
        isPaused: Bool,
        reduceMotion: Bool
    ) -> (fraction: Double, presence: Double) {
        if reduceMotion || !hasInitialized {
            return (fallbackLevel.map(LevelMeter.fraction) ?? 0, fallbackLevel == nil ? 0 : 1)
        }
        guard !isPaused else {
            return (physics.fraction, physics.presence)
        }
        if isAnimating {
            if let last = lastFrameDate {
                let dt = date.timeIntervalSince(last)
                if dt > 0 {
                    physics.step(dt: dt)
                }
            }
            lastFrameDate = date

            if physics.isSettled && !pauseCheckScheduled {
                pauseCheckScheduled = true
                DispatchQueue.main.async { [weak self] in
                    self?.finishIfSettled()
                }
            }
        }
        return (physics.fraction, physics.presence)
    }

    private func finishIfSettled() {
        pauseCheckScheduled = false
        guard physics.isSettled else { return }
        lastFrameDate = nil
        if isAnimating { isAnimating = false }
    }
}

/// 40~100 dBA 的 49 刻度精密发丝标尺，带临界阻尼游标指针与亚刻度边缘柔光过渡。
struct LevelMeter: View {
    let level: Double?
    var showPointer: Bool = true
    var paused: Bool = false

    nonisolated static let range = LevelMeterPhysics.range
    nonisolated static let tickCount = LevelMeterPhysics.tickCount

    @StateObject private var animator = LevelMeterAnimator()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.self) private var environment

    nonisolated static func fraction(_ value: Double) -> Double {
        LevelMeterPhysics.fraction(value)
    }

    var body: some View {
        let shouldPauseTimeline = paused || reduceMotion || !animator.isAnimating
        let palette = ResolvedPalette(in: environment)

        VStack(alignment: .leading, spacing: 4) {
            TimelineView(.animation(paused: shouldPauseTimeline)) { context in
                let _ = animator.snapVersion
                let state = animator.renderState(
                    at: context.date,
                    fallbackLevel: level,
                    isPaused: paused,
                    reduceMotion: reduceMotion
                )

                Canvas { graphics, size in
                    drawMeter(
                        in: &graphics,
                        size: size,
                        fraction: state.fraction,
                        presence: state.presence,
                        palette: palette
                    )
                }
            }
            .frame(height: showPointer ? 26 : 19)

            GeometryReader { proxy in
                let width = proxy.size.width
                ZStack(alignment: .leading) {
                    Text("40")
                    Text("60")
                        .position(x: width * Self.fraction(60), y: 6)
                    Text("80")
                        .foregroundStyle(Theme.caution)
                        .position(x: width * Self.fraction(80), y: 6)
                    Text("85")
                        .foregroundStyle(Theme.loud)
                        .position(x: width * Self.fraction(85) + 4, y: 6)
                    Text("100")
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .frame(height: 13)
            .font(.system(size: 10, weight: .medium).monospacedDigit())
            .foregroundStyle(Theme.inkSecondary)
        }
        .onAppear {
            animator.snap(to: level)
        }
        .onChange(of: level) {
            if paused { return }
            if reduceMotion {
                animator.snap(to: level)
            } else {
                animator.setTarget(level)
            }
        }
        .onChange(of: paused) {
            if paused {
                animator.pause()
            } else {
                animator.snap(to: level)
            }
        }
        .onChange(of: reduceMotion) {
            if reduceMotion {
                animator.snap(to: level)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(level.map { "当前 \(Int($0.rounded())) dBA，\(LevelZone(dBA: $0).label)" } ?? "当前无声级")
    }

    private func drawMeter(
        in graphics: inout GraphicsContext,
        size: CGSize,
        fraction: Double,
        presence: Double,
        palette: ResolvedPalette
    ) {
        let padX: CGFloat = 1
        let usableW = max(size.width - padX * 2, 1)
        let topOffset: CGFloat = showPointer ? 7 : 1
        let tickBottom = size.height - 1
        let maxTickH = max(tickBottom - topOffset, 6)

        // 顶部微型游标指针（连续亚像素滑动，跨区平滑变色，静音时随回落淡出）
        if showPointer && presence > 0.002 {
            let px = padX + usableW * fraction
            var tri = Path()
            tri.move(to: CGPoint(x: px, y: 6.0))
            tri.addLine(to: CGPoint(x: px - 3.5, y: 0.5))
            tri.addLine(to: CGPoint(x: px + 3.5, y: 0.5))
            tri.closeSubpath()

            let currentDBA = Self.range.lowerBound + fraction * (Self.range.upperBound - Self.range.lowerBound)
            let weights = LevelMeterPhysics.pointerColorWeights(dBA: currentDBA)
            let pointerColor = palette.pointerColor(
                safeWeight: weights.safe,
                cautionWeight: weights.caution,
                loudWeight: weights.loud,
                opacity: presence
            )
            graphics.fill(tri, with: .color(pointerColor))
        }

        // 49 根发丝刻度线（前沿亚刻度柔光过渡，消除逐格硬闪烁）
        for index in 0..<Self.tickCount {
            let frac = Double(index) / Double(Self.tickCount - 1)
            let db = Self.range.lowerBound + frac * (Self.range.upperBound - Self.range.lowerBound)
            let x = padX + usableW * frac
            let isMajor = index == 0 || index == 16 || index == 32 || index == 36 || index == 48
            let isMid = index % 4 == 0
            let tickH = isMajor ? maxTickH : (isMid ? maxTickH * 0.74 : maxTickH * 0.58)
            let yTop = showPointer
                ? topOffset + (maxTickH - tickH)
                : (size.height - tickH) / 2
            let tickW: CGFloat = isMajor ? 1.8 : 1.35

            let unlit: Color.Resolved
            if index == 32 {
                unlit = palette.cautionLandmark
            } else if index == 36 {
                unlit = palette.loudLandmark
            } else {
                unlit = palette.tickUnlit
            }

            let lit: Color.Resolved
            if db > LevelZone.loudThreshold {
                lit = palette.loud
            } else if db > LevelZone.cautionThreshold {
                lit = palette.caution
            } else {
                lit = palette.ink
            }

            let litAmount = LevelMeterPhysics.tickLitAmount(
                tickFraction: frac,
                currentFraction: fraction,
                presence: presence
            )
            let color = ResolvedPalette.blend(unlit, lit, t: litAmount)
            let rect = CGRect(x: x - tickW / 2, y: yTop, width: tickW, height: tickH)
            graphics.fill(Path(roundedRect: rect, cornerRadius: 0.7), with: .color(color))
        }
    }
}

/// 预先在当前外观环境中解析后的色彩集合，支持在 Canvas 渲染闭包中安全做预乘线性插值。
private struct ResolvedPalette: Sendable {
    let ink: Color.Resolved
    let caution: Color.Resolved
    let loud: Color.Resolved
    let tickUnlit: Color.Resolved
    let cautionLandmark: Color.Resolved
    let loudLandmark: Color.Resolved

    init(in environment: EnvironmentValues) {
        ink = Theme.ink.resolve(in: environment)
        caution = Theme.caution.resolve(in: environment)
        loud = Theme.loud.resolve(in: environment)
        tickUnlit = Theme.tickUnlit.resolve(in: environment)
        cautionLandmark = Theme.caution.opacity(0.75).resolve(in: environment)
        loudLandmark = Theme.loud.opacity(0.75).resolve(in: environment)
    }

    func pointerColor(
        safeWeight: Double,
        cautionWeight: Double,
        loudWeight: Double,
        opacity: Double
    ) -> Color {
        let ws = Float(safeWeight)
        let wc = Float(cautionWeight)
        let wl = Float(loudWeight)
        let a = (ink.opacity * ws + caution.opacity * wc + loud.opacity * wl) * Float(min(max(opacity, 0), 1))
        guard a > 0.0001 else { return .clear }
        let totalAlpha = max(ink.opacity * ws + caution.opacity * wc + loud.opacity * wl, 0.0001)
        let r = (ink.linearRed * ink.opacity * ws + caution.linearRed * caution.opacity * wc + loud.linearRed * loud.opacity * wl) / totalAlpha
        let g = (ink.linearGreen * ink.opacity * ws + caution.linearGreen * caution.opacity * wc + loud.linearGreen * loud.opacity * wl) / totalAlpha
        let b = (ink.linearBlue * ink.opacity * ws + caution.linearBlue * caution.opacity * wc + loud.linearBlue * loud.opacity * wl) / totalAlpha
        return Color(Color.Resolved(colorSpace: .sRGBLinear, red: r, green: g, blue: b, opacity: a))
    }

    /// 预乘线性空间颜色插值，确保浅色/深色模式下由半透明未亮刻度向全亮语义色过渡时颜色纯净无发灰。
    static func blend(_ from: Color.Resolved, _ to: Color.Resolved, t: Double) -> Color {
        if t <= 0.001 { return Color(from) }
        if t >= 0.999 { return Color(to) }
        let mix = Float(t)
        let inv = 1 - mix
        let outAlpha = from.opacity * inv + to.opacity * mix
        guard outAlpha > 0.0001 else { return .clear }
        let r = (from.linearRed * from.opacity * inv + to.linearRed * to.opacity * mix) / outAlpha
        let g = (from.linearGreen * from.opacity * inv + to.linearGreen * to.opacity * mix) / outAlpha
        let b = (from.linearBlue * from.opacity * inv + to.linearBlue * to.opacity * mix) / outAlpha
        return Color(Color.Resolved(colorSpace: .sRGBLinear, red: r, green: g, blue: b, opacity: outAlpha))
    }
}
