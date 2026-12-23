import CoreGraphics
import Foundation

public struct DisplayModeOption: Identifiable, Hashable, Codable {
    public let id: String
    public let width: Int
    public let height: Int
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let refreshRate: Double
    public let isHiDPI: Bool
    public let isNative: Bool
    public let isCurrent: Bool
    public let ioModeID: Int32

    public init(
        id: String,
        width: Int,
        height: Int,
        pixelWidth: Int,
        pixelHeight: Int,
        refreshRate: Double,
        isHiDPI: Bool,
        isNative: Bool,
        isCurrent: Bool,
        ioModeID: Int32
    ) {
        self.id = id
        self.width = width
        self.height = height
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.refreshRate = refreshRate
        self.isHiDPI = isHiDPI
        self.isNative = isNative
        self.isCurrent = isCurrent
        self.ioModeID = ioModeID
    }

    public var roundedRefreshRate: Int {
        if refreshRate <= 0 { return 0 }
        return Int(refreshRate.rounded())
    }

    public var resolutionLabel: String {
        "\(width) × \(height)"
    }

    public var refreshRateLabel: String {
        if refreshRate <= 0 { return "默认" }
        let rounded = refreshRate.rounded()
        if abs(refreshRate - rounded) < 0.05 {
            return "\(Int(rounded)) Hz"
        }
        return String(format: "%.2f Hz", refreshRate)
    }

    public var resolutionKey: String {
        "\(width)x\(height)-\(isHiDPI ? "hi" : "lo")"
    }
}

public enum DimmingMode: String, CaseIterable, Codable, Identifiable {
    case auto
    case ddcOnly
    case ddcPlusSoftware
    case softwareOnly

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: return "自动"
        case .ddcOnly: return "仅 DDC 硬件"
        case .ddcPlusSoftware: return "DDC + 软件超低亮度"
        case .softwareOnly: return "仅软件调光"
        }
    }
}

public enum EffectiveControlKind: String, Codable {
    case appleNative
    case ddcHardware
    case ddcPlusSoftware
    case software

    public var badgeText: String {
        switch self {
        case .appleNative: return "Apple 原生"
        case .ddcHardware: return "DDC 硬件"
        case .ddcPlusSoftware: return "DDC + 软调"
        case .software: return "软件调光"
        }
    }
}

public struct ColorProfileOption: Identifiable, Hashable, Codable {
    public let id: String
    public let name: String
    public let path: String
    public let isFactoryDefault: Bool

    public init(id: String, name: String, path: String, isFactoryDefault: Bool = false) {
        self.id = id
        self.name = name
        self.path = path
        self.isFactoryDefault = isFactoryDefault
    }
}

public struct SoftwareColorSettings: Equatable, Hashable, Codable {
    public var colorTempKelvin: Double
    public var tint: Double
    public var gamma: Double
    public var highlights: Double
    public var shadows: Double
    public var whites: Double
    public var blacks: Double
    public var contrast: Double
    public var redGain: Double
    public var greenGain: Double
    public var blueGain: Double

    public static let neutral = SoftwareColorSettings()

    public init(
        colorTempKelvin: Double = 6500,
        tint: Double = 0.0,
        gamma: Double = 1.0,
        highlights: Double = 0.0,
        shadows: Double = 0.0,
        whites: Double = 0.0,
        blacks: Double = 0.0,
        contrast: Double = 0.0,
        redGain: Double = 1.0,
        greenGain: Double = 1.0,
        blueGain: Double = 1.0
    ) {
        self.colorTempKelvin = max(2700, min(9500, colorTempKelvin))
        self.tint = max(-0.5, min(0.5, tint))
        self.gamma = max(0.60, min(1.60, gamma))
        self.highlights = max(-1.0, min(1.0, highlights))
        self.shadows = max(-1.0, min(1.0, shadows))
        self.whites = max(-0.5, min(0.5, whites))
        self.blacks = max(-0.5, min(0.5, blacks))
        self.contrast = max(-0.5, min(0.5, contrast))
        self.redGain = max(0.20, min(1.0, redGain))
        self.greenGain = max(0.20, min(1.0, greenGain))
        self.blueGain = max(0.20, min(1.0, blueGain))
    }

    enum CodingKeys: String, CodingKey {
        case colorTempKelvin, tint, gamma, highlights, shadows, whites, blacks, contrast
        case redGain, greenGain, blueGain
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            colorTempKelvin: try c.decodeIfPresent(Double.self, forKey: .colorTempKelvin) ?? 6500,
            tint: try c.decodeIfPresent(Double.self, forKey: .tint) ?? 0.0,
            gamma: try c.decodeIfPresent(Double.self, forKey: .gamma) ?? 1.0,
            highlights: try c.decodeIfPresent(Double.self, forKey: .highlights) ?? 0.0,
            shadows: try c.decodeIfPresent(Double.self, forKey: .shadows) ?? 0.0,
            whites: try c.decodeIfPresent(Double.self, forKey: .whites) ?? 0.0,
            blacks: try c.decodeIfPresent(Double.self, forKey: .blacks) ?? 0.0,
            contrast: try c.decodeIfPresent(Double.self, forKey: .contrast) ?? 0.0,
            redGain: try c.decodeIfPresent(Double.self, forKey: .redGain) ?? 1.0,
            greenGain: try c.decodeIfPresent(Double.self, forKey: .greenGain) ?? 1.0,
            blueGain: try c.decodeIfPresent(Double.self, forKey: .blueGain) ?? 1.0
        )
    }

    public var isNeutral: Bool {
        abs(colorTempKelvin - 6500) < 25 &&
        abs(tint) < 0.005 &&
        abs(gamma - 1.0) < 0.01 &&
        abs(highlights) < 0.005 &&
        abs(shadows) < 0.005 &&
        abs(whites) < 0.005 &&
        abs(blacks) < 0.005 &&
        abs(contrast) < 0.005 &&
        abs(redGain - 1.0) < 0.005 &&
        abs(greenGain - 1.0) < 0.005 &&
        abs(blueGain - 1.0) < 0.005
    }
}

public struct DisplayInfo: Identifiable {
    public let id: CGDirectDisplayID
    public let uuid: String
    public var name: String
    public var vendorID: UInt32
    public var modelID: UInt32
    public var serialNumber: UInt32
    public var isBuiltin: Bool
    public var isMain: Bool
    public var isOnline: Bool
    public var isDisconnectedSoft: Bool
    public var mirrorMasterID: CGDirectDisplayID?
    public var rotation: Int
    public var nativeWidth: Int
    public var nativeHeight: Int
    public var currentMode: DisplayModeOption?
    public var modes: [DisplayModeOption]
    public var ddcSupported: Bool
    public var ddcAudioSupported: Bool
    public var ddcColorSupported: Bool
    public var ddcColorPreset: UInt16?
    public var ddcRedGain: Double
    public var ddcGreenGain: Double
    public var ddcBlueGain: Double
    public var ddcSharpnessSupported: Bool
    public var ddcSharpness: Double
    public var softwareColor: SoftwareColorSettings
    public var availableColorProfiles: [ColorProfileOption]
    public var activeColorProfilePath: String?
    public var brightness: Double
    public var contrast: Double
    public var volume: Double
    public var isMuted: Bool
    public var dimmingMode: DimmingMode
    public var effectiveControl: EffectiveControlKind
    public var isBlackedOut: Bool

    public init(
        id: CGDirectDisplayID,
        uuid: String,
        name: String,
        vendorID: UInt32 = 0,
        modelID: UInt32 = 0,
        serialNumber: UInt32 = 0,
        isBuiltin: Bool = false,
        isMain: Bool = false,
        isOnline: Bool = true,
        isDisconnectedSoft: Bool = false,
        mirrorMasterID: CGDirectDisplayID? = nil,
        rotation: Int = 0,
        nativeWidth: Int = 0,
        nativeHeight: Int = 0,
        currentMode: DisplayModeOption? = nil,
        modes: [DisplayModeOption] = [],
        ddcSupported: Bool = false,
        ddcAudioSupported: Bool = false,
        ddcColorSupported: Bool = false,
        ddcColorPreset: UInt16? = nil,
        ddcRedGain: Double = 0.5,
        ddcGreenGain: Double = 0.5,
        ddcBlueGain: Double = 0.5,
        ddcSharpnessSupported: Bool = false,
        ddcSharpness: Double = 0.5,
        softwareColor: SoftwareColorSettings = .neutral,
        availableColorProfiles: [ColorProfileOption] = [],
        activeColorProfilePath: String? = nil,
        brightness: Double = 1.0,
        contrast: Double = 0.75,
        volume: Double = 0.5,
        isMuted: Bool = false,
        dimmingMode: DimmingMode = .auto,
        effectiveControl: EffectiveControlKind = .software,
        isBlackedOut: Bool = false
    ) {
        self.id = id
        self.uuid = uuid
        self.name = name
        self.vendorID = vendorID
        self.modelID = modelID
        self.serialNumber = serialNumber
        self.isBuiltin = isBuiltin
        self.isMain = isMain
        self.isOnline = isOnline
        self.isDisconnectedSoft = isDisconnectedSoft
        self.mirrorMasterID = mirrorMasterID
        self.rotation = rotation
        self.nativeWidth = nativeWidth
        self.nativeHeight = nativeHeight
        self.currentMode = currentMode
        self.modes = modes
        self.ddcSupported = ddcSupported
        self.ddcAudioSupported = ddcAudioSupported
        self.ddcColorSupported = ddcColorSupported
        self.ddcColorPreset = ddcColorPreset
        self.ddcRedGain = ddcRedGain
        self.ddcGreenGain = ddcGreenGain
        self.ddcBlueGain = ddcBlueGain
        self.ddcSharpnessSupported = ddcSharpnessSupported
        self.ddcSharpness = ddcSharpness
        self.softwareColor = softwareColor
        self.availableColorProfiles = availableColorProfiles
        self.activeColorProfilePath = activeColorProfilePath
        self.brightness = brightness
        self.contrast = contrast
        self.volume = volume
        self.isMuted = isMuted
        self.dimmingMode = dimmingMode
        self.effectiveControl = effectiveControl
        self.isBlackedOut = isBlackedOut
    }
}

public struct DisplayPresetEntry: Codable, Identifiable, Hashable {
    public var id: String { displayUUID }
    public let displayUUID: String
    public let displayName: String
    public let width: Int
    public let height: Int
    public let isHiDPI: Bool
    public let refreshRate: Double
    public let rotation: Int
    public let isMain: Bool
    public let brightness: Double
    public let contrast: Double
    public let volume: Double
    public let dimmingMode: DimmingMode
    public let softwareColor: SoftwareColorSettings
    public let ddcRedGain: Double?
    public let ddcGreenGain: Double?
    public let ddcBlueGain: Double?
    public let iccProfilePath: String?

    public init(
        displayUUID: String,
        displayName: String,
        width: Int,
        height: Int,
        isHiDPI: Bool,
        refreshRate: Double,
        rotation: Int,
        isMain: Bool,
        brightness: Double,
        contrast: Double,
        volume: Double,
        dimmingMode: DimmingMode,
        softwareColor: SoftwareColorSettings = .neutral,
        ddcRedGain: Double? = nil,
        ddcGreenGain: Double? = nil,
        ddcBlueGain: Double? = nil,
        iccProfilePath: String? = nil
    ) {
        self.displayUUID = displayUUID
        self.displayName = displayName
        self.width = width
        self.height = height
        self.isHiDPI = isHiDPI
        self.refreshRate = refreshRate
        self.rotation = rotation
        self.isMain = isMain
        self.brightness = brightness
        self.contrast = contrast
        self.volume = volume
        self.dimmingMode = dimmingMode
        self.softwareColor = softwareColor
        self.ddcRedGain = ddcRedGain
        self.ddcGreenGain = ddcGreenGain
        self.ddcBlueGain = ddcBlueGain
        self.iccProfilePath = iccProfilePath
    }

    enum CodingKeys: String, CodingKey {
        case displayUUID, displayName, width, height, isHiDPI, refreshRate, rotation, isMain
        case brightness, contrast, volume, dimmingMode
        case softwareColor, ddcRedGain, ddcGreenGain, ddcBlueGain, iccProfilePath
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        displayUUID = try c.decode(String.self, forKey: .displayUUID)
        displayName = try c.decode(String.self, forKey: .displayName)
        width = try c.decode(Int.self, forKey: .width)
        height = try c.decode(Int.self, forKey: .height)
        isHiDPI = try c.decode(Bool.self, forKey: .isHiDPI)
        refreshRate = try c.decode(Double.self, forKey: .refreshRate)
        rotation = try c.decode(Int.self, forKey: .rotation)
        isMain = try c.decode(Bool.self, forKey: .isMain)
        brightness = try c.decode(Double.self, forKey: .brightness)
        contrast = try c.decode(Double.self, forKey: .contrast)
        volume = try c.decode(Double.self, forKey: .volume)
        dimmingMode = try c.decode(DimmingMode.self, forKey: .dimmingMode)
        softwareColor = try c.decodeIfPresent(SoftwareColorSettings.self, forKey: .softwareColor) ?? .neutral
        ddcRedGain = try c.decodeIfPresent(Double.self, forKey: .ddcRedGain)
        ddcGreenGain = try c.decodeIfPresent(Double.self, forKey: .ddcGreenGain)
        ddcBlueGain = try c.decodeIfPresent(Double.self, forKey: .ddcBlueGain)
        iccProfilePath = try c.decodeIfPresent(String.self, forKey: .iccProfilePath)
    }
}

public struct DisplayPreset: Codable, Identifiable, Hashable {
    public let id: UUID
    public var name: String
    public var createdAt: Date
    public var entries: [DisplayPresetEntry]

    public init(id: UUID = UUID(), name: String, createdAt: Date = Date(), entries: [DisplayPresetEntry]) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.entries = entries
    }
}

public enum RevertAction {
    case mode(CGDisplayMode)
    case rotation(Int)
}

public struct RevertPendingState {
    public let displayID: CGDirectDisplayID
    public let displayName: String
    public let description: String
    public let action: RevertAction
    public var remainingSeconds: Int

    public init(
        displayID: CGDirectDisplayID,
        displayName: String,
        description: String,
        action: RevertAction,
        remainingSeconds: Int = 10
    ) {
        self.displayID = displayID
        self.displayName = displayName
        self.description = description
        self.action = action
        self.remainingSeconds = remainingSeconds
    }
}

public enum OSDKind {
    case brightness
    case contrast
    case volume
    case mute
}
