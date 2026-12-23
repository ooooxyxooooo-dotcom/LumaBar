import Foundation

public enum DDCVCPCode {
    public static let brightness: UInt8 = 0x10
    public static let contrast: UInt8 = 0x12
    public static let colorPreset: UInt8 = 0x14
    public static let redGain: UInt8 = 0x16
    public static let greenGain: UInt8 = 0x18
    public static let blueGain: UInt8 = 0x1A
    public static let volume: UInt8 = 0x62
    public static let sharpness: UInt8 = 0x87
    public static let audioMute: UInt8 = 0x8D

    public static let muteValue: UInt16 = 1
    public static let unmuteValue: UInt16 = 2
}

public enum DDCColorPresetOption: UInt16, CaseIterable, Identifiable {
    case sRGB = 1
    case k5000 = 4
    case k6500 = 5
    case k7500 = 6
    case k9300 = 8
    case user1 = 11

    public var id: UInt16 { rawValue }

    public var label: String {
        switch self {
        case .sRGB: return "sRGB"
        case .k5000: return "5000K"
        case .k6500: return "6500K"
        case .k7500: return "7500K"
        case .k9300: return "9300K"
        case .user1: return "用户"
        }
    }
}

public struct VCPValue: Equatable {
    public let current: UInt16
    public let max: UInt16

    public init(current: UInt16, max: UInt16) {
        self.current = current
        self.max = max
    }

    public var normalized: Double {
        guard max > 0 else { return 0 }
        return Swift.max(0, Swift.min(1, Double(current) / Double(max)))
    }
}

public struct EDIDIdentity: Equatable {
    public let vendorID: UInt32
    public let modelID: UInt32
    public let serialNumber: UInt32

    public init(vendorID: UInt32, modelID: UInt32, serialNumber: UInt32) {
        self.vendorID = vendorID
        self.modelID = modelID
        self.serialNumber = serialNumber
    }
}

public enum DDCProtocol {
    public static let chipAddress: UInt32 = 0x37
    public static let dataAddress: UInt32 = 0x51
    public static let edidAddress: UInt32 = 0x50
    public static let hostWriteSeed: UInt8 = 0x6E
    public static let replyChecksumSeed: UInt8 = 0x50

    /// Builds a 4-byte DDC/CI Get VCP Feature packet written to subaddress `0x51`.
    public static func buildGetVCPPacket(vcp: UInt8) -> [UInt8] {
        var packet: [UInt8] = [0x82, 0x01, vcp, 0x00]
        var checksum: UInt8 = hostWriteSeed ^ UInt8(dataAddress)
        for index in 0..<3 {
            checksum ^= packet[index]
        }
        packet[3] = checksum
        return packet
    }

    /// Builds a 6-byte DDC/CI Set VCP Feature packet written to subaddress `0x51`.
    public static func buildSetVCPPacket(vcp: UInt8, value: UInt16) -> [UInt8] {
        let high = UInt8((value >> 8) & 0xFF)
        let low = UInt8(value & 0xFF)
        var packet: [UInt8] = [0x84, 0x03, vcp, high, low, 0x00]
        var checksum: UInt8 = hostWriteSeed ^ UInt8(dataAddress)
        for index in 0..<5 {
            checksum ^= packet[index]
        }
        packet[5] = checksum
        return packet
    }

    /// Parses an 11-byte (or padded 12-byte) DDC/CI Get VCP Feature Reply packet.
    /// Format: `[0x6E, 0x88, 0x02, resultCode, vcpCode, type, maxH, maxL, curH, curL, checksum]`
    public static func parseGetVCPReply(_ bytes: [UInt8], expectedVCP: UInt8) -> VCPValue? {
        guard bytes.count >= 11 else { return nil }
        guard bytes[0] == hostWriteSeed else { return nil }
        guard (bytes[1] & 0x7F) >= 8 else { return nil }
        guard bytes[2] == 0x02 else { return nil }
        guard bytes[3] == 0x00 else { return nil }
        guard bytes[4] == expectedVCP else { return nil }

        let expectedChecksum = bytes[0..<10].reduce(replyChecksumSeed, ^)
        guard bytes[10] == expectedChecksum else { return nil }

        let maxVal = (UInt16(bytes[6]) << 8) | UInt16(bytes[7])
        let curVal = (UInt16(bytes[8]) << 8) | UInt16(bytes[9])
        guard maxVal > 0 else { return nil }
        return VCPValue(current: min(curVal, maxVal), max: maxVal)
    }

    /// Parses vendor ID, product/model ID, and 32-bit serial number from a 128-byte EDID block.
    public static func parseEDIDIdentifiers(_ edid: [UInt8]) -> EDIDIdentity? {
        let header: [UInt8] = [0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x00]
        guard edid.count >= 16 else { return nil }
        guard Array(edid[0..<8]) == header else { return nil }

        let vendorID = (UInt32(edid[8]) << 8) | UInt32(edid[9])
        let modelID = UInt32(edid[10]) | (UInt32(edid[11]) << 8)
        let serialNumber =
            UInt32(edid[12]) |
            (UInt32(edid[13]) << 8) |
            (UInt32(edid[14]) << 16) |
            (UInt32(edid[15]) << 24)
        return EDIDIdentity(vendorID: vendorID, modelID: modelID, serialNumber: serialNumber)
    }
}
