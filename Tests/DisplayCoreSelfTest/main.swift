import DisplayCore
import Foundation

var passed = 0
var failed = 0

func expect(_ condition: @autoclosure () -> Bool, _ message: String, line: Int = #line) {
    if condition() {
        passed += 1
    } else {
        failed += 1
        fputs("FAIL [line \(line)]: \(message)\n", stderr)
    }
}

func runTests() {
    // 1. DDC Get VCP packet (brightness)
    do {
        let packet = DDCProtocol.buildGetVCPPacket(vcp: DDCVCPCode.brightness)
        let expectedChecksum: UInt8 = 0x6E ^ 0x51 ^ 0x82 ^ 0x01 ^ 0x10
        expect(packet == [0x82, 0x01, 0x10, expectedChecksum], "Get VCP 0x10 packet mismatch")
    }

    // 2. DDC Set VCP packet (volume & mute)
    do {
        let packet = DDCProtocol.buildSetVCPPacket(vcp: DDCVCPCode.volume, value: 0x0032)
        let expectedChecksum: UInt8 = 0x6E ^ 0x51 ^ 0x84 ^ 0x03 ^ 0x62 ^ 0x00 ^ 0x32
        expect(packet == [0x84, 0x03, 0x62, 0x00, 0x32, expectedChecksum], "Set VCP volume packet mismatch")

        let mutePacket = DDCProtocol.buildSetVCPPacket(vcp: DDCVCPCode.audioMute, value: DDCVCPCode.muteValue)
        let muteChecksum: UInt8 = 0x6E ^ 0x51 ^ 0x84 ^ 0x03 ^ 0x8D ^ 0x00 ^ 0x01
        expect(mutePacket == [0x84, 0x03, 0x8D, 0x00, 0x01, muteChecksum], "Set VCP mute packet mismatch")
    }

    // 3. Parse real captured hardware reply
    do {
        let raw: [UInt8] = [0x6E, 0x88, 0x02, 0x00, 0x10, 0x00, 0x00, 0x64, 0x00, 0x10, 0xD0, 0x00]
        let value = DDCProtocol.parseGetVCPReply(raw, expectedVCP: DDCVCPCode.brightness)
        expect(value == VCPValue(current: 16, max: 100), "Real hardware DDC reply parse mismatch")
        expect(abs((value?.normalized ?? -1) - 0.16) < 0.0001, "Normalized brightness mismatch")
    }

    // 4. Reject invalid DDC replies
    do {
        let valid: [UInt8] = [0x6E, 0x88, 0x02, 0x00, 0x10, 0x00, 0x00, 0x64, 0x00, 0x10, 0xD0, 0x00]

        var badChecksum = valid
        badChecksum[10] ^= 0xFF
        expect(DDCProtocol.parseGetVCPReply(badChecksum, expectedVCP: DDCVCPCode.brightness) == nil, "Should reject bad checksum")

        expect(DDCProtocol.parseGetVCPReply(valid, expectedVCP: DDCVCPCode.contrast) == nil, "Should reject wrong VCP")

        var errorReply = valid
        errorReply[3] = 0x01
        errorReply[10] = errorReply[0..<10].reduce(DDCProtocol.replyChecksumSeed, ^)
        expect(DDCProtocol.parseGetVCPReply(errorReply, expectedVCP: DDCVCPCode.brightness) == nil, "Should reject error reply")

        expect(DDCProtocol.parseGetVCPReply(Array(valid.prefix(8)), expectedVCP: DDCVCPCode.brightness) == nil, "Should reject truncated packet")
    }

    // 5. EDID parsing
    do {
        var edid = [UInt8](repeating: 0, count: 128)
        let header: [UInt8] = [0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x00]
        for (i, b) in header.enumerated() { edid[i] = b }
        edid[8] = 0x26; edid[9] = 0x13
        edid[10] = 0x26; edid[11] = 0x20
        edid[12] = 0x01; edid[13] = 0x00; edid[14] = 0x00; edid[15] = 0x00

        let parsed = DDCProtocol.parseEDIDIdentifiers(edid)
        expect(parsed == EDIDIdentity(vendorID: 9747, modelID: 8230, serialNumber: 1), "EDID parse mismatch")

        var bad = edid
        bad[0] = 0x01
        expect(DDCProtocol.parseEDIDIdentifiers(bad) == nil, "Should reject bad EDID header")
        expect(DDCProtocol.parseEDIDIdentifiers([0x00, 0xFF]) == nil, "Should reject short EDID")
    }

    // 6. Soft disconnect safety guard
    do {
        expect(!DisplayModeLogic.canSoftDisconnect(activeDisplayCount: 0), "0 displays must block disconnect")
        expect(!DisplayModeLogic.canSoftDisconnect(activeDisplayCount: 1), "1 display must block disconnect")
        expect(DisplayModeLogic.canSoftDisconnect(activeDisplayCount: 2), "2 displays should allow disconnect")
        expect(DisplayModeLogic.canSoftDisconnect(activeDisplayCount: 3), "3 displays should allow disconnect")
    }

    // 7. Deduplication, HiDPI filter, refresh rates
    do {
        let modes = [
            DisplayModeOption(id: "1", width: 1600, height: 900, pixelWidth: 3200, pixelHeight: 1800, refreshRate: 60.0, isHiDPI: true, isNative: false, isCurrent: true, ioModeID: 1),
            DisplayModeOption(id: "2", width: 1600, height: 900, pixelWidth: 3200, pixelHeight: 1800, refreshRate: 60.01, isHiDPI: true, isNative: false, isCurrent: false, ioModeID: 2),
            DisplayModeOption(id: "3", width: 1600, height: 900, pixelWidth: 3200, pixelHeight: 1800, refreshRate: 75.0, isHiDPI: true, isNative: false, isCurrent: false, ioModeID: 3),
            DisplayModeOption(id: "4", width: 1920, height: 1080, pixelWidth: 1920, pixelHeight: 1080, refreshRate: 60.0, isHiDPI: false, isNative: true, isCurrent: false, ioModeID: 4),
            DisplayModeOption(id: "5", width: 1280, height: 720, pixelWidth: 2560, pixelHeight: 1440, refreshRate: 60.0, isHiDPI: true, isNative: false, isCurrent: false, ioModeID: 5)
        ]

        let deduped = DisplayModeLogic.deduplicateAndSort(modes)
        expect(deduped.count == 4, "Deduplicated count should be 4, got \(deduped.count)")
        expect(deduped.first?.width == 1280, "Smallest mode should sort first")

        let hiSteps = DisplayModeLogic.uniqueResolutionSteps(modes: deduped, hiDPIOnly: true)
        expect(hiSteps.map(\.width) == [1280, 1600], "HiDPI steps mismatch")
        expect(hiSteps[1].isCurrent, "Should prefer current mode in group")

        let rates = DisplayModeLogic.refreshRates(for: 1600, height: 900, isHiDPI: true, in: deduped)
        expect(rates.map(\.roundedRefreshRate) == [75, 60], "Refresh rates should sort desc")
    }

    // 8. Dimming mapping modes
    do {
        let ddc = DisplayModeLogic.computeDimming(targetBrightness: 0.5, dimmingMode: .auto, isBuiltin: false, ddcSupported: true)
        expect(ddc.effectiveControl == .ddcHardware, "Auto external DDC should select ddcHardware")
        expect(abs(ddc.hardwareLevel - 0.5) < 0.001, "DDC hardware level mismatch")
        expect(abs(ddc.softwareOverlayAlpha - 0.0) < 0.001, "DDC overlay alpha should be 0")

        let hybridHigh = DisplayModeLogic.computeDimming(targetBrightness: 0.6, dimmingMode: .ddcPlusSoftware, isBuiltin: false, ddcSupported: true)
        expect(hybridHigh.effectiveControl == .ddcPlusSoftware, "Hybrid mode mismatch")
        expect(abs(hybridHigh.hardwareLevel - 0.5) < 0.001, "Hybrid high hw mismatch")
        expect(abs(hybridHigh.softwareOverlayAlpha - 0.0) < 0.001, "Hybrid high overlay should be 0")

        let hybridLow = DisplayModeLogic.computeDimming(targetBrightness: 0.1, dimmingMode: .ddcPlusSoftware, isBuiltin: false, ddcSupported: true)
        expect(abs(hybridLow.hardwareLevel - 0.0) < 0.001, "Hybrid low hw should be 0")
        expect(abs(hybridLow.softwareOverlayAlpha - 0.425) < 0.001, "Hybrid low overlay mismatch")

        let softFallback = DisplayModeLogic.computeDimming(targetBrightness: 0.15, dimmingMode: .auto, isBuiltin: false, ddcSupported: false)
        expect(softFallback.effectiveControl == .software, "Fallback should be software")
        expect(softFallback.softwareOverlayAlpha > 0.3, "Fallback overlay should be active")

        let builtin = DisplayModeLogic.computeDimming(targetBrightness: 0.7, dimmingMode: .auto, isBuiltin: true, ddcSupported: false)
        expect(builtin.effectiveControl == .appleNative, "Builtin should be appleNative")
        expect(abs(builtin.hardwareLevel - 0.7) < 0.001, "Builtin hw level mismatch")
    }

    // 9. PresetStore persistence
    do {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let fileURL = tmpDir.appendingPathComponent("presets.json")

        let store = PresetStore(storageURL: fileURL)
        expect(store.presets.isEmpty, "New store should be empty")

        let sample = DisplayInfo(
            id: 3,
            uuid: "UUID-TEST-1",
            name: "HDMI",
            isMain: true,
            rotation: 0,
            nativeWidth: 1920,
            nativeHeight: 1080,
            currentMode: DisplayModeOption(id: "m1", width: 1600, height: 900, pixelWidth: 3200, pixelHeight: 1800, refreshRate: 60, isHiDPI: true, isNative: false, isCurrent: true, ioModeID: 1),
            brightness: 0.42,
            contrast: 0.70,
            volume: 0.30,
            dimmingMode: .ddcPlusSoftware
        )

        let saved = store.savePreset(name: "夜间办公", from: [sample])
        expect(store.presets.count == 1, "Store should contain 1 preset")

        let reloaded = PresetStore(storageURL: fileURL)
        expect(reloaded.presets.count == 1, "Reloaded store should contain 1 preset")
        expect(reloaded.presets[0].name == "夜间办公", "Preset name mismatch")
        expect(abs(reloaded.presets[0].entries[0].brightness - 0.42) < 0.0001, "Preset brightness mismatch")
        expect(reloaded.presets[0].entries[0].dimmingMode == .ddcPlusSoftware, "Preset dimmingMode mismatch")

        reloaded.deletePreset(id: saved.id)
        expect(reloaded.presets.isEmpty, "Deleted preset should disappear")
        let afterDelete = PresetStore(storageURL: fileURL)
        expect(afterDelete.presets.isEmpty, "Reloaded store after delete should be empty")
    }

    // 10. DDC color VCP packets
    do {
        for vcp in [DDCVCPCode.colorPreset, DDCVCPCode.redGain, DDCVCPCode.greenGain, DDCVCPCode.blueGain] {
            let p = DDCProtocol.buildGetVCPPacket(vcp: vcp)
            let expected: UInt8 = 0x6E ^ 0x51 ^ 0x82 ^ 0x01 ^ vcp
            expect(p == [0x82, 0x01, vcp, expected], "Get VCP color packet mismatch for 0x\(String(vcp, radix: 16))")
        }
    }

    // 11. Color temperature & transfer formula
    do {
        let neutral = ColorAdjustmentLogic.kelvinToNormalizedRGB(6500)
        expect(abs(neutral.r - 1.0) < 0.001 && abs(neutral.g - 1.0) < 0.001 && abs(neutral.b - 1.0) < 0.001, "6500K should normalize to (1,1,1)")

        let warm = ColorAdjustmentLogic.kelvinToNormalizedRGB(3200)
        expect(warm.r > warm.g && warm.g > warm.b, "3200K should attenuate green then blue")

        let cool = ColorAdjustmentLogic.kelvinToNormalizedRGB(9000)
        expect(cool.b >= cool.g && cool.g > cool.r, "9000K should attenuate red below blue")

        let identity = ColorAdjustmentLogic.computeTransferFormula(brightnessGammaScale: 1.0, color: .neutral)
        expect(identity.isIdentity, "Neutral color + full brightness should be identity")

        let combined = ColorAdjustmentLogic.computeTransferFormula(
            brightnessGammaScale: 0.8,
            color: SoftwareColorSettings(colorTempKelvin: 3500, gamma: 1.15)
        )
        expect(!combined.isIdentity, "Combined warm+gamma should not be identity")
        expect(combined.redMax <= 0.801 && combined.blueMax < combined.redMax, "Combined formula should scale by brightness and kelvin")
        expect(abs(combined.gamma - 1.15) < 0.001, "Gamma should pass through")
    }

    // 12. Backward-compatible preset decoding (legacy JSON without color fields)
    do {
        let legacyJSON = """
        {
          "displayUUID": "UUID-LEGACY",
          "displayName": "Legacy",
          "width": 1600,
          "height": 900,
          "isHiDPI": true,
          "refreshRate": 60,
          "rotation": 0,
          "isMain": true,
          "brightness": 0.5,
          "contrast": 0.7,
          "volume": 0.4,
          "dimmingMode": "auto"
        }
        """.data(using: .utf8)!
        let decoded = try? JSONDecoder().decode(DisplayPresetEntry.self, from: legacyJSON)
        expect(decoded != nil, "Legacy preset JSON should decode cleanly")
        expect(decoded?.softwareColor == .neutral, "Legacy preset should default softwareColor to neutral")
        expect(decoded?.ddcRedGain == nil && decoded?.iccProfilePath == nil, "Legacy preset optional color fields should be nil")
    }

    // 13. 256-entry tone-curve LUT (highlights, shadows, blacks, whites, monotonicity)
    do {
        let neutralLUT = ColorAdjustmentLogic.buildTransferLUT(brightnessGammaScale: 1.0, color: .neutral, tableSize: 256)
        expect(neutralLUT.isIdentity, "Neutral LUT should be identity")
        expect(abs(Double(neutralLUT.red[0]) - 0.0) < 0.001 && abs(Double(neutralLUT.red[128]) - (128.0 / 255.0)) < 0.001 && abs(Double(neutralLUT.red[255]) - 1.0) < 0.001, "Neutral LUT should be linear")

        let hiDown = ColorAdjustmentLogic.buildTransferLUT(
            brightnessGammaScale: 1.0,
            color: SoftwareColorSettings(highlights: -0.8),
            tableSize: 256
        )
        expect(hiDown.red[204] < Float(204.0 / 255.0), "Negative highlights should pull down upper tones")
        expect(abs(hiDown.red[0]) < 0.001, "Highlights should preserve black point")

        let shUp = ColorAdjustmentLogic.buildTransferLUT(
            brightnessGammaScale: 1.0,
            color: SoftwareColorSettings(shadows: 0.8),
            tableSize: 256
        )
        expect(shUp.red[51] > Float(51.0 / 255.0), "Positive shadows should lift lower tones")
        expect(abs(shUp.red[255] - 1.0) < 0.001, "Shadows should preserve white point")

        let blackLift = ColorAdjustmentLogic.buildTransferLUT(
            brightnessGammaScale: 1.0,
            color: SoftwareColorSettings(blacks: 0.4),
            tableSize: 256
        )
        expect(blackLift.red[0] > 0.05, "Positive blacks should lift black floor")

        let whiteRoll = ColorAdjustmentLogic.buildTransferLUT(
            brightnessGammaScale: 1.0,
            color: SoftwareColorSettings(whites: -0.4),
            tableSize: 256
        )
        expect(whiteRoll.red[255] < 0.95, "Negative whites should lower white ceiling")

        let extreme = ColorAdjustmentLogic.buildTransferLUT(
            brightnessGammaScale: 1.0,
            color: SoftwareColorSettings(highlights: -1.0, shadows: 1.0, whites: 0.5, blacks: -0.5, contrast: 0.5),
            tableSize: 256
        )
        let monotonicR = zip(extreme.red, extreme.red.dropFirst()).allSatisfy { $0 <= $1 }
        let monotonicG = zip(extreme.green, extreme.green.dropFirst()).allSatisfy { $0 <= $1 }
        let monotonicB = zip(extreme.blue, extreme.blue.dropFirst()).allSatisfy { $0 <= $1 }
        expect(monotonicR && monotonicG && monotonicB, "Extreme LUT must remain monotonic")

        // DDC Sharpness 0x87 packet
        let sharpPkt = DDCProtocol.buildGetVCPPacket(vcp: DDCVCPCode.sharpness)
        expect(sharpPkt == [0x82, 0x01, 0x87, 0x6E ^ 0x51 ^ 0x82 ^ 0x01 ^ 0x87], "DDC sharpness packet mismatch")

        // Backward-compatible SoftwareColorSettings decoding
        let oldColorJSON = #"{"colorTempKelvin":5000,"gamma":1.1,"redGain":1,"greenGain":1,"blueGain":1}"#.data(using: .utf8)!
        let oldColor = try? JSONDecoder().decode(SoftwareColorSettings.self, from: oldColorJSON)
        expect(oldColor != nil && oldColor?.highlights == 0 && oldColor?.shadows == 0 && oldColor?.tint == 0, "Old SoftwareColorSettings JSON should decode with 0 defaults")
    }

    // 14. Dimming hardware-to-UI reverse mapping
    do {
        let autoMapped = DisplayModeLogic.uiBrightnessFromHardware(0.45, dimmingMode: .auto, isBuiltin: false, ddcSupported: true, currentUIBrightness: 0.8)
        expect(abs((autoMapped ?? -1) - 0.45) < 0.001, "Auto DDC readback should map directly")

        let hybridHigh = DisplayModeLogic.uiBrightnessFromHardware(0.5, dimmingMode: .ddcPlusSoftware, isBuiltin: false, ddcSupported: true, currentUIBrightness: 0.8)
        expect(abs((hybridHigh ?? -1) - 0.6) < 0.001, "Hybrid readback 0.5 hw should map to 0.6 UI")

        let hybridLow = DisplayModeLogic.uiBrightnessFromHardware(0.0, dimmingMode: .ddcPlusSoftware, isBuiltin: false, ddcSupported: true, currentUIBrightness: 0.1)
        expect(abs((hybridLow ?? -1) - 0.1) < 0.001, "Hybrid readback at 0 hw should preserve sub-0.2 UI brightness")

        let softwareOnly = DisplayModeLogic.uiBrightnessFromHardware(0.9, dimmingMode: .softwareOnly, isBuiltin: false, ddcSupported: true, currentUIBrightness: 0.3)
        expect(softwareOnly == nil, "SoftwareOnly mode should ignore hardware readback")

        let nonDDC = DisplayModeLogic.uiBrightnessFromHardware(0.9, dimmingMode: .auto, isBuiltin: false, ddcSupported: false, currentUIBrightness: 0.3)
        expect(nonDDC == nil, "Non-DDC external display should ignore hardware readback")
    }
}

runTests()
print("DisplayCoreSelfTest: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
