import Foundation

public enum ExposureMath {
    public static let referenceDuration: Double = 40 * 60 * 60

    public static func normalizedEnergyAt80(levelDBA: Double, duration: Double) -> Double {
        guard duration > 0, levelDBA.isFinite else { return 0 }
        return duration * pow(10, (levelDBA - 80) / 10)
    }

    public static func doseFraction(normalizedEnergyAt80: Double, mode: ExposureMode) -> Double {
        let denominator = referenceDuration * pow(10, (mode.baselineDBA - 80) / 10)
        guard denominator > 0 else { return 0 }
        return max(0, normalizedEnergyAt80 / denominator)
    }

    public static func equivalentLevelDBA(normalizedEnergyAt80: Double, duration: Double) -> Double? {
        guard normalizedEnergyAt80 > 0, duration > 0 else { return nil }
        return 80 + 10 * log10(normalizedEnergyAt80 / duration)
    }

    public static func remainingTime(levelDBA: Double, currentDose: Double, mode: ExposureMode) -> Double? {
        guard levelDBA.isFinite, currentDose < 1 else { return currentDose >= 1 ? 0 : nil }
        let remainingEnergy = (1 - currentDose)
            * referenceDuration
            * pow(10, (mode.baselineDBA - 80) / 10)
        let energyPerSecond = pow(10, (levelDBA - 80) / 10)
        guard energyPerSecond > 0 else { return nil }
        return remainingEnergy / energyPerSecond
    }
}
