import Foundation
import Testing
@testable import VolumeMonitor

@Suite struct LevelMeterPhysicsTests {
    @Test func criticallyDampedStepConvergesWithoutOvershoot() {
        var physics = LevelMeterPhysics(initialLevel: 40)
        physics.setTarget(100) // fraction: 0.0 -> 1.0
        #expect(!physics.isSettled)

        var previous = physics.fraction
        // 按 60 Hz 步进 0.25 s（15 帧）
        for _ in 0..<15 {
            physics.step(dt: 1.0 / 60.0)
            #expect(physics.fraction >= previous)
            #expect(physics.fraction <= 1.0)
            previous = physics.fraction
        }
        // 约 0.25 s 应收敛约 90% 左右，且无任何过冲
        #expect(physics.fraction > 0.88 && physics.fraction < 0.94)

        // 继续推进至完全静止
        for _ in 0..<45 {
            physics.step(dt: 1.0 / 60.0)
            #expect(physics.fraction <= 1.0)
        }
        #expect(physics.isSettled)
        #expect(physics.fraction == 1.0)
        #expect(physics.velocity == 0)
    }

    @Test func riseAndFallAreSymmetric() {
        var rising = LevelMeterPhysics(initialLevel: 50)
        rising.setTarget(80)

        var falling = LevelMeterPhysics(initialLevel: 80)
        falling.setTarget(50)

        let startRise = rising.fraction
        let startFall = falling.fraction
        for _ in 0..<12 {
            rising.step(dt: 1.0 / 60.0)
            falling.step(dt: 1.0 / 60.0)
            let riseDelta = rising.fraction - startRise
            let fallDelta = startFall - falling.fraction
            #expect(abs(riseDelta - fallDelta) < 1e-9)
        }
    }

    @Test func silenceGlidesBackToOriginAndFadesOut() {
        var physics = LevelMeterPhysics(initialLevel: 76)
        #expect(physics.presence == 1.0)

        physics.setTarget(nil)
        #expect(!physics.isSettled)

        // 中途（~0.12 s）：游标已向左回滑，但仍部分可见而非瞬间消失
        for _ in 0..<7 {
            physics.step(dt: 1.0 / 60.0)
        }
        #expect(physics.fraction > 0.05 && physics.fraction < LevelMeter.fraction(76))
        #expect(physics.presence > 0.25 && physics.presence < 0.85)

        // 充分时间后平滑回落到 0 并淡出静止
        for _ in 0..<90 {
            physics.step(dt: 1.0 / 60.0)
        }
        #expect(physics.isSettled)
        #expect(physics.fraction == 0)
        #expect(physics.presence == 0)
    }

    @Test func snapImmediatelyAlignsWithoutMotion() {
        var physics = LevelMeterPhysics(initialLevel: 45)
        physics.setTarget(90)
        physics.step(dt: 0.05)
        #expect(physics.velocity > 0)

        physics.snap(to: 70)
        #expect(physics.isSettled)
        #expect(abs(physics.fraction - LevelMeter.fraction(70)) < 1e-12)
        #expect(physics.velocity == 0)
        #expect(physics.presence == 1)

        physics.snap(to: nil)
        #expect(physics.isSettled)
        #expect(physics.fraction == 0)
        #expect(physics.presence == 0)
    }

    @Test func clampsHugeFrameDeltaTimeToPreventJump() {
        var physics = LevelMeterPhysics(initialLevel: 40)
        physics.setTarget(100)
        physics.step(dt: 5.0) // 模拟窗口卡顿或睡眠唤醒后的巨大 dt
        // 被限制在 maxDeltaTime (50ms) 内，不会一步跳满
        #expect(physics.fraction > 0.10 && physics.fraction < 0.30)
    }

    @Test func subTickEdgeFeatheringTransitionsSmoothly() {
        let current = 0.5
        // 指针及左侧全亮
        #expect(LevelMeterPhysics.tickLitAmount(tickFraction: 0.4, currentFraction: current, presence: 1) == 1)
        #expect(LevelMeterPhysics.tickLitAmount(tickFraction: 0.5, currentFraction: current, presence: 1) == 1)
        // 前沿半格处部分点亮，随距离单调衰减至 0
        let aheadHalf = LevelMeterPhysics.tickLitAmount(
            tickFraction: current + LevelMeterPhysics.tickStep * 0.5,
            currentFraction: current,
            presence: 1
        )
        let aheadOne = LevelMeterPhysics.tickLitAmount(
            tickFraction: current + LevelMeterPhysics.tickStep,
            currentFraction: current,
            presence: 1
        )
        let farAhead = LevelMeterPhysics.tickLitAmount(
            tickFraction: current + LevelMeterPhysics.tickStep * 1.5,
            currentFraction: current,
            presence: 1
        )
        #expect(aheadHalf > aheadOne && aheadOne > 0 && aheadHalf < 1)
        #expect(farAhead == 0)
        // 无声完全淡出后所有刻度熄灭
        #expect(LevelMeterPhysics.tickLitAmount(tickFraction: 0, currentFraction: 0, presence: 0) == 0)
    }

    @Test func pointerColorWeightsBlendAcrossThresholds() {
        let safe = LevelMeterPhysics.pointerColorWeights(dBA: 65)
        #expect(safe.safe == 1 && safe.caution == 0 && safe.loud == 0)

        let at80 = LevelMeterPhysics.pointerColorWeights(dBA: 80)
        #expect(abs(at80.safe - 0.5) < 1e-9)
        #expect(abs(at80.caution - 0.5) < 1e-9)
        #expect(at80.loud == 0)

        let at85 = LevelMeterPhysics.pointerColorWeights(dBA: 85)
        #expect(at85.safe == 0)
        #expect(abs(at85.caution - 0.5) < 1e-9)
        #expect(abs(at85.loud - 0.5) < 1e-9)

        let loud = LevelMeterPhysics.pointerColorWeights(dBA: 92)
        #expect(loud.safe == 0 && loud.caution == 0 && loud.loud == 1)
    }
}
