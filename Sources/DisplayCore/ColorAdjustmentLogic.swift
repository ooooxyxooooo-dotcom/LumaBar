import Foundation

public struct RGBTransferFormula: Equatable {
    public let redMax: Double
    public let greenMax: Double
    public let blueMax: Double
    public let gamma: Double

    public init(redMax: Double, greenMax: Double, blueMax: Double, gamma: Double) {
        self.redMax = redMax
        self.greenMax = greenMax
        self.blueMax = blueMax
        self.gamma = gamma
    }

    public var isIdentity: Bool {
        abs(redMax - 1.0) < 0.004 &&
        abs(greenMax - 1.0) < 0.004 &&
        abs(blueMax - 1.0) < 0.004 &&
        abs(gamma - 1.0) < 0.005
    }
}

public struct RGBTransferLUT: Equatable {
    public let red: [Float]
    public let green: [Float]
    public let blue: [Float]
    public let isIdentity: Bool

    public init(red: [Float], green: [Float], blue: [Float], isIdentity: Bool) {
        self.red = red
        self.green = green
        self.blue = blue
        self.isIdentity = isIdentity
    }
}

public enum QuickColorPreset: String, CaseIterable, Identifiable {
    case standard
    case reading
    case warmEyeCare
    case night
    case cinema
    case cool

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .standard: return "标准"
        case .reading: return "阅读"
        case .warmEyeCare: return "护眼"
        case .night: return "夜间"
        case .cinema: return "影院"
        case .cool: return "冷色"
        }
    }

    public var settings: SoftwareColorSettings {
        switch self {
        case .standard:
            return SoftwareColorSettings(colorTempKelvin: 6500, gamma: 1.0)
        case .reading:
            return SoftwareColorSettings(colorTempKelvin: 5000, gamma: 1.0)
        case .warmEyeCare:
            return SoftwareColorSettings(colorTempKelvin: 4200, gamma: 1.02)
        case .night:
            return SoftwareColorSettings(colorTempKelvin: 3200, gamma: 1.05)
        case .cinema:
            return SoftwareColorSettings(colorTempKelvin: 6500, gamma: 1.12, contrast: 0.08)
        case .cool:
            return SoftwareColorSettings(colorTempKelvin: 7800, gamma: 1.0)
        }
    }
}

public enum ColorAdjustmentLogic {
    /// Converts color temperature (2700K–9500K) to normalized RGB gains anchored so 6500K == (1, 1, 1).
    public static func kelvinToNormalizedRGB(_ kelvin: Double) -> (r: Double, g: Double, b: Double) {
        let clamped = max(2700, min(9500, kelvin))
        let raw = rawTannerHellandRGB(clamped)
        let ref = rawTannerHellandRGB(6500)

        var r = raw.r / max(ref.r, 0.001)
        var g = raw.g / max(ref.g, 0.001)
        var b = raw.b / max(ref.b, 0.001)

        let peak = max(r, max(g, b))
        if peak > 0 {
            r /= peak
            g /= peak
            b /= peak
        }
        return (
            r: max(0.2, min(1.0, r)),
            g: max(0.2, min(1.0, g)),
            b: max(0.2, min(1.0, b))
        )
    }

    /// Builds a 256-entry (or custom-sized) monotonic RGB tone-curve LUT combining
    /// blacks, whites, shadows, highlights, S-curve contrast, gamma, color temperature, tint, and RGB gains.
    public static func buildTransferLUT(
        brightnessGammaScale: Double,
        color: SoftwareColorSettings,
        tableSize: Int = 256
    ) -> RGBTransferLUT {
        let size = max(2, tableSize)
        let bScale = max(0.1, min(1.0, brightnessGammaScale))
        let kelvinRGB = kelvinToNormalizedRGB(color.colorTempKelvin)

        let tint = max(-0.5, min(0.5, color.tint))
        let tintR = tint < 0 ? (1.0 + tint * 0.30) : 1.0
        let tintG = tint > 0 ? (1.0 - tint * 0.30) : 1.0
        let tintB = tint < 0 ? (1.0 + tint * 0.30) : 1.0

        let rScale = max(0.05, min(1.0, bScale * kelvinRGB.r * tintR * color.redGain))
        let gScale = max(0.05, min(1.0, bScale * kelvinRGB.g * tintG * color.greenGain))
        let bScaleCh = max(0.05, min(1.0, bScale * kelvinRGB.b * tintB * color.blueGain))

        let blacks = max(-0.5, min(0.5, color.blacks))
        let whites = max(-0.5, min(0.5, color.whites))
        let shadows = max(-1.0, min(1.0, color.shadows))
        let highlights = max(-1.0, min(1.0, color.highlights))
        let contrast = max(-0.5, min(0.5, color.contrast))
        let gamma = max(0.60, min(1.60, color.gamma))

        var rTable = [Float](repeating: 0, count: size)
        var gTable = [Float](repeating: 0, count: size)
        var bTable = [Float](repeating: 0, count: size)

        let denom = Double(size - 1)
        for i in 0..<size {
            let x = Double(i) / denom
            var y = x

            // 1. Blacks
            if blacks >= 0 {
                let floor = blacks * 0.25
                y = floor + y * (1.0 - floor)
            } else {
                let toe = -blacks * 0.18
                y = max(0.0, (y - toe) / max(0.01, 1.0 - toe))
            }

            // 2. Whites
            if whites >= 0 {
                let ceil = max(0.5, 1.0 - whites * 0.22)
                y = min(1.0, y / ceil)
            } else {
                y = y * (1.0 + whites * 0.25)
            }

            // 3. Shadows & Highlights
            let wShadow = sin(.pi * y) * (1.0 - y) * (1.0 - y)
            let wHighlight = sin(.pi * y) * y * y
            y = max(0.0, min(1.0, y + shadows * 0.45 * wShadow + highlights * 0.45 * wHighlight))

            // 4. Contrast S-curve
            y = max(0.0, min(1.0, y - contrast * 0.18 * sin(2.0 * .pi * y)))

            // 5. Gamma
            y = pow(max(0.0, min(1.0, y)), gamma)

            // 6. Scale per channel & clamp
            rTable[i] = Float(max(0.0, min(1.0, y * rScale)))
            gTable[i] = Float(max(0.0, min(1.0, y * gScale)))
            bTable[i] = Float(max(0.0, min(1.0, y * bScaleCh)))
        }

        // Enforce monotonicity to prevent tone inversion under extreme combinations.
        for i in 1..<size {
            if rTable[i] < rTable[i - 1] { rTable[i] = rTable[i - 1] }
            if gTable[i] < gTable[i - 1] { gTable[i] = gTable[i - 1] }
            if bTable[i] < bTable[i - 1] { bTable[i] = bTable[i - 1] }
        }

        let isIdentity = color.isNeutral && abs(bScale - 1.0) < 0.004
        return RGBTransferLUT(red: rTable, green: gTable, blue: bTable, isIdentity: isIdentity)
    }

    /// Combines software brightness gamma scale with color temperature, RGB gains, and gamma curve.
    public static func computeTransferFormula(
        brightnessGammaScale: Double,
        color: SoftwareColorSettings
    ) -> RGBTransferFormula {
        let bScale = max(0.1, min(1.0, brightnessGammaScale))
        let kelvinRGB = kelvinToNormalizedRGB(color.colorTempKelvin)
        let rMax = max(0.05, min(1.0, bScale * kelvinRGB.r * color.redGain))
        let gMax = max(0.05, min(1.0, bScale * kelvinRGB.g * color.greenGain))
        let bMax = max(0.05, min(1.0, bScale * kelvinRGB.b * color.blueGain))
        let gamma = max(0.60, min(1.60, color.gamma))
        return RGBTransferFormula(redMax: rMax, greenMax: gMax, blueMax: bMax, gamma: gamma)
    }

    private static func rawTannerHellandRGB(_ kelvin: Double) -> (r: Double, g: Double, b: Double) {
        let temp = kelvin / 100.0
        let r: Double
        let g: Double
        let b: Double

        if temp <= 66 {
            r = 255
            g = 99.4708025861 * log(temp) - 161.1195681661
            if temp <= 19 {
                b = 0
            } else {
                b = 138.5177312231 * log(temp - 10) - 305.0447927307
            }
        } else {
            r = 329.698727446 * pow(temp - 60, -0.1332047592)
            g = 288.1221695283 * pow(temp - 60, -0.0755148492)
            b = 255
        }

        return (
            r: max(0, min(255, r)) / 255.0,
            g: max(0, min(255, g)) / 255.0,
            b: max(0, min(255, b)) / 255.0
        )
    }
}
