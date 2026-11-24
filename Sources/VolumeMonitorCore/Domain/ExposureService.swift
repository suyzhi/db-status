import Foundation
import UserNotifications

/// 声暴露阈值通知抽象，将通知投递与计量逻辑解耦，也便于在无 App Bundle 的单测中注入桩实现。
@MainActor
public protocol ExposureAlertDelivering {
    func requestAuthorization()
    func deliverThresholdAlert(threshold: Double)
}

@MainActor
public struct UserNotificationExposureAlertDeliverer: ExposureAlertDelivering {
    public init() {}

    public func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    public func deliverThresholdAlert(threshold: Double) {
        let content = UNMutableNotificationContent()
        content.title = threshold >= 1 ? "过去 7 天的声暴露额度已用完" : "过去 7 天的声暴露额度已达 80%"
        content.body = "建议降低音量或暂停聆听。数值为估算，不是医疗或专业测量结果。"
        let request = UNNotificationRequest(
            identifier: "exposure-\(Int(threshold * 100))",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }
}

@MainActor
public final class ExposureService {
    private let store: LocalDataStore
    private let preferences: AppPreferences
    private let alertDeliverer: any ExposureAlertDelivering
    private var currentMinute: Date?
    private var pendingBucket: ExposureBucket?
    private var sessionEnergy = 0.0
    private var sessionDuration = 0.0
    private var sessionPeak: Double?
    private var cachedSevenDayEnergy = 0.0
    private var sevenDayEnergyComputedAt = Date.distantPast
    private var lastNotifiedThreshold = 0.0
    private var lastPruneDate: Date?

    public init(
        store: LocalDataStore = .shared,
        preferences: AppPreferences = .shared,
        alertDeliverer: any ExposureAlertDelivering = UserNotificationExposureAlertDeliverer()
    ) {
        self.store = store
        self.preferences = preferences
        self.alertDeliverer = alertDeliverer
        lastNotifiedThreshold = preferences.lastExposureNotificationThreshold
        reloadSevenDayEnergy()
        pruneOldBuckets()
        lastPruneDate = .now
    }

    public func requestNotificationAuthorization() {
        alertDeliverer.requestAuthorization()
    }

    /// 累计一段有声时间的声暴露。
    /// - levelDBA：这段时间的 LAeq（由音频线程累加的真实能量换算）
    /// - peakDBA：这段时间的 LAFmax
    /// - duration：有声时长，来自音频帧数而不是墙钟——主线程定时器被 App Nap
    ///   或卡顿推迟时，能量也不会丢。
    /// - currentLevelDBA：当前显示电平，只用于"剩余时间"估算。
    public func ingest(
        levelDBA: Double?,
        peakDBA: Double?,
        duration: Double,
        deviceUID: String?,
        currentLevelDBA: Double?,
        appEnergy: [String: Double] = [:],
        volumeScalar: Float? = nil,
        frequencyCalibrationApplied: Bool? = nil,
        at date: Date = .now
    ) -> ExposureSummary {
        guard let levelDBA,
              levelDBA.isFinite,
              let deviceUID,
              duration > 0 else {
            // 没有新读数（无声 / 暂停监测）时也要把已经过去的那一分钟写盘，
            // 否则它会一直挂在 pendingBucket 里，被 summary 无限期计入。
            let minute = Calendar.current.dateInterval(of: .minute, for: date)?.start ?? date
            if let pendingBucket, pendingBucket.minute < minute {
                flushPendingBucket()
                currentMinute = nil
            }
            return summary(currentLevel: currentLevelDBA)
        }
        let duration = min(duration, 60)
        let peak = peakDBA.flatMap { $0.isFinite ? max($0, levelDBA) : nil } ?? levelDBA

        let minute = Calendar.current.dateInterval(of: .minute, for: date)?.start ?? date
        if currentMinute != minute {
            flushPendingBucket()
            currentMinute = minute
            pendingBucket = ExposureBucket(
                minute: minute,
                normalizedEnergyAt80Seconds: 0,
                measuredDuration: 0,
                peakDBA: peak,
                deviceUID: deviceUID
            )
        }

        let energy = ExposureMath.normalizedEnergyAt80(levelDBA: levelDBA, duration: duration)
        if var bucket = pendingBucket {
            // App 份额只表示比例：把这段真实能量按比例分给各 App。
            let attributedTotal = appEnergy.values.reduce(0) { $0 + max(0, $1) }
            let attributed = attributedTotal > 0
                ? appEnergy.compactMapValues { $0 > 0 ? energy * $0 / attributedTotal : nil }
                : nil
            bucket.absorb(ExposureBucket(
                minute: minute,
                normalizedEnergyAt80Seconds: energy,
                measuredDuration: duration,
                peakDBA: peak,
                deviceUID: deviceUID,
                appEnergy: attributed,
                volumeMin: volumeScalar,
                volumeMax: volumeScalar,
                calibratedSeconds: frequencyCalibrationApplied.map { $0 ? duration : 0 }
            ))
            pendingBucket = bucket
        }
        sessionEnergy += energy
        sessionDuration += duration
        sessionPeak = max(sessionPeak ?? peak, peak)

        let result = summary(currentLevel: currentLevelDBA, includePending: true)
        notifyIfNeeded(doseFraction: result.doseFraction)
        return result
    }

    public func currentSummary(levelDBA: Double?) -> ExposureSummary {
        summary(currentLevel: levelDBA, includePending: true)
    }

    /// 最近 `days` 天（含今天）每天的能量与收听时长，包含尚未写盘的当前分钟。
    public func dailyStats(days: Int, now: Date = .now) -> [DailyExposureStat] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        guard let first = calendar.date(byAdding: .day, value: -(days - 1), to: today) else { return [] }
        var energy = Array(repeating: 0.0, count: days)
        var seconds = Array(repeating: 0.0, count: days)
        var buckets = store.exposureBuckets.filter { $0.minute >= first }
        if let pendingBucket, pendingBucket.minute >= first { buckets.append(pendingBucket) }
        var indexCache: [Int: Int] = [:]
        let timeZone = calendar.timeZone
        for bucket in buckets {
            let local = bucket.minute.timeIntervalSince1970 + Double(timeZone.secondsFromGMT(for: bucket.minute))
            let dayKey = Int((local / 86_400).rounded(.down))
            let index = indexCache[dayKey] ?? {
                let value = calendar.dateComponents([.day], from: first, to: calendar.startOfDay(for: bucket.minute)).day ?? -1
                indexCache[dayKey] = value
                return value
            }()
            guard energy.indices.contains(index) else { continue }
            energy[index] += bucket.normalizedEnergyAt80Seconds
            seconds[index] += bucket.measuredDuration
        }
        return (0..<days).compactMap { index in
            calendar.date(byAdding: .day, value: index, to: first).map {
                DailyExposureStat(day: $0, energy: energy[index], seconds: seconds[index])
            }
        }
    }

    public func resetSession() {
        sessionEnergy = 0
        sessionDuration = 0
        sessionPeak = nil
    }

    public func flush() {
        flushPendingBucket()
    }

    private func summary(currentLevel: Double?, includePending: Bool = true) -> ExposureSummary {
        reloadSevenDayEnergyIfStale()
        let pendingEnergy = includePending ? pendingBucket?.normalizedEnergyAt80Seconds ?? 0 : 0
        let dose = ExposureMath.doseFraction(
            normalizedEnergyAt80: cachedSevenDayEnergy + pendingEnergy,
            mode: preferences.exposureMode
        )
        return ExposureSummary(
            doseFraction: dose,
            sessionLAeq: ExposureMath.equivalentLevelDBA(
                normalizedEnergyAt80: sessionEnergy,
                duration: sessionDuration
            ),
            sessionPeakDBA: sessionPeak,
            remainingTimeAtCurrentLevel: currentLevel.flatMap {
                ExposureMath.remainingTime(
                    levelDBA: $0,
                    currentDose: dose,
                    mode: preferences.exposureMode
                )
            }
        )
    }

    private func flushPendingBucket() {
        guard let bucket = pendingBucket, bucket.measuredDuration > 0 else {
            pendingBucket = nil
            return
        }
        do {
            try store.merge(bucket: bucket)
            reloadSevenDayEnergy()
            pruneOldBucketsIfDue()
        } catch {
            NSLog("VolumeMonitor exposure persistence failed: %@", error.localizedDescription)
        }
        pendingBucket = nil
    }

    private func reloadSevenDayEnergy(now: Date = .now) {
        let cutoff = now.addingTimeInterval(-7 * 24 * 60 * 60)
        cachedSevenDayEnergy = store.exposureBuckets
            .filter { $0.minute >= cutoff }
            .reduce(0) { $0 + $1.normalizedEnergyAt80Seconds }
        sevenDayEnergyComputedAt = now
    }

    /// 7 天窗口随时间滑动：只在写入分钟桶后重算的话，长时间无声（不再写桶）时
    /// 旧能量永远滑不出窗口，额度会一直停在高位。所以至少每分钟按当前时间重算一次。
    private func reloadSevenDayEnergyIfStale(now: Date = .now) {
        guard abs(now.timeIntervalSince(sevenDayEnergyComputedAt)) >= 60 else { return }
        reloadSevenDayEnergy(now: now)
    }

    private func pruneOldBuckets(now: Date = .now) {
        let cutoff = now.addingTimeInterval(-8 * 7 * 24 * 60 * 60)
        do {
            try store.pruneBuckets(before: cutoff)
        } catch {
            NSLog("VolumeMonitor exposure pruning failed: %@", error.localizedDescription)
        }
    }

    /// 长时间不重启也要定期清理 8 周以前的桶，否则文件会无限增长。
    private func pruneOldBucketsIfDue(now: Date = .now) {
        if let lastPruneDate, now.timeIntervalSince(lastPruneDate) < 6 * 60 * 60 { return }
        lastPruneDate = now
        pruneOldBuckets(now: now)
    }

    private func notifyIfNeeded(doseFraction: Double) {
        if doseFraction < 0.7 {
            lastNotifiedThreshold = 0
            preferences.lastExposureNotificationThreshold = 0
        }
        let threshold = doseFraction >= 1 ? 1.0 : doseFraction >= 0.8 ? 0.8 : 0
        let notifiedRecently = preferences.lastExposureNotificationDate.map {
            Date().timeIntervalSince($0) < 24 * 60 * 60
        } ?? false
        guard threshold > lastNotifiedThreshold || !notifiedRecently else { return }
        guard threshold > 0 else { return }
        lastNotifiedThreshold = threshold
        preferences.lastExposureNotificationThreshold = threshold
        preferences.lastExposureNotificationDate = .now
        alertDeliverer.deliverThresholdAlert(threshold: threshold)
    }
}
