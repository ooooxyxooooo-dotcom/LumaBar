import Foundation

public struct DimmingOutput: Equatable {
    public let hardwareLevel: Double
    public let softwareOverlayAlpha: Double
    public let gammaScale: Double
    public let effectiveControl: EffectiveControlKind

    public init(
        hardwareLevel: Double,
        softwareOverlayAlpha: Double,
        gammaScale: Double,
        effectiveControl: EffectiveControlKind
    ) {
        self.hardwareLevel = hardwareLevel
        self.softwareOverlayAlpha = softwareOverlayAlpha
        self.gammaScale = gammaScale
        self.effectiveControl = effectiveControl
    }
}

public enum DisplayModeLogic {
    /// Strict safety guard: never allow soft-disconnecting the last active display.
    public static func canSoftDisconnect(activeDisplayCount: Int) -> Bool {
        activeDisplayCount >= 2
    }

    /// Deduplicates display modes sharing `(width, height, isHiDPI, roundedRefreshRate)`,
    /// preferring `isCurrent` first and keeping a deterministic order (width asc, height asc, HiDPI first, refresh desc).
    public static func deduplicateAndSort(_ modes: [DisplayModeOption]) -> [DisplayModeOption] {
        var bestByKey: [String: DisplayModeOption] = [:]
        for mode in modes {
            guard mode.width > 0, mode.height > 0 else { continue }
            let key = "\(mode.width)x\(mode.height)-\(mode.isHiDPI ? "hi" : "lo")-\(mode.roundedRefreshRate)"
            if let existing = bestByKey[key] {
                if mode.isCurrent && !existing.isCurrent {
                    bestByKey[key] = mode
                } else if !existing.isCurrent && mode.isNative && !existing.isNative {
                    bestByKey[key] = mode
                }
            } else {
                bestByKey[key] = mode
            }
        }
        return bestByKey.values.sorted { lhs, rhs in
            if lhs.width != rhs.width { return lhs.width < rhs.width }
            if lhs.height != rhs.height { return lhs.height < rhs.height }
            if lhs.isHiDPI != rhs.isHiDPI { return lhs.isHiDPI && !rhs.isHiDPI }
            return lhs.refreshRate > rhs.refreshRate
        }
    }

    /// Returns one representative mode per `(width, height, isHiDPI)` sorted ascending for the resolution slider and list.
    /// Prefers current mode, then target refresh rate, then highest refresh rate.
    public static func uniqueResolutionSteps(
        modes: [DisplayModeOption],
        hiDPIOnly: Bool,
        preferredRefreshRate: Double? = nil
    ) -> [DisplayModeOption] {
        let filtered = hiDPIOnly ? modes.filter { $0.isHiDPI } : modes
        var grouped: [String: [DisplayModeOption]] = [:]
        for mode in filtered {
            grouped[mode.resolutionKey, default: []].append(mode)
        }
        let representatives = grouped.values.compactMap { group -> DisplayModeOption? in
            if let current = group.first(where: { $0.isCurrent }) {
                return current
            }
            if let preferred = preferredRefreshRate,
               let exact = group.min(by: { abs($0.refreshRate - preferred) < abs($1.refreshRate - preferred) }) {
                if abs(exact.refreshRate - preferred) < 0.5 {
                    return exact
                }
            }
            return group.max(by: { $0.refreshRate < $1.refreshRate })
        }
        return representatives.sorted { lhs, rhs in
            if lhs.width != rhs.width { return lhs.width < rhs.width }
            if lhs.height != rhs.height { return lhs.height < rhs.height }
            return lhs.isHiDPI && !rhs.isHiDPI
        }
    }

    /// Returns distinct available refresh rates for a specific `(width, height, isHiDPI)` sorted descending.
    public static func refreshRates(
        for width: Int,
        height: Int,
        isHiDPI: Bool,
        in modes: [DisplayModeOption]
    ) -> [DisplayModeOption] {
        let matches = modes.filter { $0.width == width && $0.height == height && $0.isHiDPI == isHiDPI }
        var byRate: [Int: DisplayModeOption] = [:]
        for m in matches {
            let key = m.roundedRefreshRate
            if let existing = byRate[key] {
                if m.isCurrent && !existing.isCurrent {
                    byRate[key] = m
                }
            } else {
                byRate[key] = m
            }
        }
        return byRate.values.sorted { $0.refreshRate > $1.refreshRate }
    }

    /// Computes hardware brightness, overlay alpha, and gamma scale for a desired UI brightness `[0, 1]`.
    public static func computeDimming(
        targetBrightness: Double,
        dimmingMode: DimmingMode,
        isBuiltin: Bool,
        ddcSupported: Bool
    ) -> DimmingOutput {
        let target = max(0, min(1, targetBrightness))

        if isBuiltin {
            switch dimmingMode {
            case .softwareOnly:
                return softwareOnlyOutput(target: target)
            case .ddcPlusSoftware:
                if target >= 0.2 {
                    let hw = (target - 0.2) / 0.8
                    return DimmingOutput(hardwareLevel: hw, softwareOverlayAlpha: 0, gammaScale: 1, effectiveControl: .ddcPlusSoftware)
                } else {
                    let overlay = (1.0 - (target / 0.2)) * 0.85
                    return DimmingOutput(hardwareLevel: 0, softwareOverlayAlpha: overlay, gammaScale: 1, effectiveControl: .ddcPlusSoftware)
                }
            case .auto, .ddcOnly:
                return DimmingOutput(hardwareLevel: target, softwareOverlayAlpha: 0, gammaScale: 1, effectiveControl: .appleNative)
            }
        }

        if ddcSupported {
            switch dimmingMode {
            case .auto, .ddcOnly:
                return DimmingOutput(hardwareLevel: target, softwareOverlayAlpha: 0, gammaScale: 1, effectiveControl: .ddcHardware)
            case .ddcPlusSoftware:
                if target >= 0.2 {
                    let hw = (target - 0.2) / 0.8
                    return DimmingOutput(hardwareLevel: hw, softwareOverlayAlpha: 0, gammaScale: 1, effectiveControl: .ddcPlusSoftware)
                } else {
                    let overlay = (1.0 - (target / 0.2)) * 0.85
                    return DimmingOutput(hardwareLevel: 0, softwareOverlayAlpha: overlay, gammaScale: 1, effectiveControl: .ddcPlusSoftware)
                }
            case .softwareOnly:
                return softwareOnlyOutput(target: target)
            }
        }

        return softwareOnlyOutput(target: target)
    }

    /// Maps a hardware brightness readback `[0, 1]` back to the UI slider value,
    /// returning `nil` when the UI is in pure software dimming mode so the slider is not overwritten.
    public static func uiBrightnessFromHardware(
        _ hardwareLevel: Double,
        dimmingMode: DimmingMode,
        isBuiltin: Bool,
        ddcSupported: Bool,
        currentUIBrightness: Double
    ) -> Double? {
        if dimmingMode == .softwareOnly || (!isBuiltin && !ddcSupported) {
            return nil
        }
        let hw = max(0, min(1, hardwareLevel))
        if dimmingMode == .ddcPlusSoftware {
            if hw <= 0.001 && currentUIBrightness < 0.2 {
                return currentUIBrightness
            }
            return 0.2 + hw * 0.8
        }
        return hw
    }

    private static func softwareOnlyOutput(target: Double) -> DimmingOutput {
        if target >= 0.3 {
            let gamma = 0.35 + ((target - 0.3) / 0.7) * 0.65
            return DimmingOutput(hardwareLevel: 1.0, softwareOverlayAlpha: 0, gammaScale: gamma, effectiveControl: .software)
        } else {
            let overlay = (1.0 - (target / 0.3)) * 0.85
            return DimmingOutput(hardwareLevel: 1.0, softwareOverlayAlpha: overlay, gammaScale: 0.35, effectiveControl: .software)
        }
    }
}
