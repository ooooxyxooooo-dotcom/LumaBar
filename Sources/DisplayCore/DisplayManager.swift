import AppKit
import CoreGraphics
import Foundation
import IOKit

private struct DisconnectedDisplaySnapshot {
    let displayID: CGDirectDisplayID
    let uuid: String
    let name: String
    let vendorID: UInt32
    let modelID: UInt32
    let serialNumber: UInt32
    let nativeWidth: Int
    let nativeHeight: Int
}

@MainActor
public final class DisplayManager: ObservableObject {
    @Published public private(set) var displays: [DisplayInfo] = []
    @Published public var selectedDisplayID: CGDirectDisplayID?
    @Published public private(set) var revertPending: RevertPendingState?
    @Published public var lastStatusMessage: String?

    public let ddc = DDCController()
    public let overlay = OverlayWindowController()

    private var cgModesByDisplay: [CGDirectDisplayID: [Int32: CGDisplayMode]] = [:]
    private var softDisconnected: [CGDirectDisplayID: DisconnectedDisplaySnapshot] = [:]
    private var dimmingModesByUUID: [String: DimmingMode] = [:]
    private var brightnessByUUID: [String: Double] = [:]
    private var contrastByUUID: [String: Double] = [:]
    private var volumeByUUID: [String: Double] = [:]
    private var muteByUUID: [String: Bool] = [:]
    private var ddcSupportByUUID: [String: Bool] = [:]
    private var ddcAudioByUUID: [String: Bool] = [:]
    private var ddcColorSupportByUUID: [String: Bool] = [:]
    private var ddcColorPresetByUUID: [String: UInt16] = [:]
    private var ddcRedByUUID: [String: Double] = [:]
    private var ddcGreenByUUID: [String: Double] = [:]
    private var ddcBlueByUUID: [String: Double] = [:]
    private var ddcSharpnessSupportByUUID: [String: Bool] = [:]
    private var ddcSharpnessByUUID: [String: Double] = [:]
    private var softwareColorByUUID: [String: SoftwareColorSettings] = [:]
    private var blackoutIDs: Set<CGDirectDisplayID> = []

    private var revertTimer: Timer?
    private var reconfigureDebounce: DispatchWorkItem?
    private var callbackContext: UnsafeMutableRawPointer?
    private var wakeObserver: NSObjectProtocol?
    private var isProbingDDC = false
    private var probeGeneration = 0
    private var lastUserWriteAt: [String: Date] = [:]

    private let prefsKeyDimmingModes = "LumaBar.dimmingModes"
    private let prefsKeySoftwareColor = "LumaBar.softwareColor"

    public init() {
        loadPreferences()
        overlay.onEscapeAllBlackouts = { [weak self] in
            guard let self else { return }
            self.blackoutIDs.removeAll()
            self.syncBlackoutFlags()
            self.lastStatusMessage = "已通过 Esc 恢复黑屏护屏"
        }
        registerReconfigurationCallback()
        registerWakeObserver()
        refreshDisplays()
    }

    deinit {
        if let ctx = callbackContext {
            CGDisplayRemoveReconfigurationCallback(displayReconfigurationCallback, ctx)
            callbackContext = nil
        }
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        revertTimer?.invalidate()
        reconfigureDebounce?.cancel()
    }

    public func shutdown() {
        if let ctx = callbackContext {
            CGDisplayRemoveReconfigurationCallback(displayReconfigurationCallback, ctx)
            callbackContext = nil
        }
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        revertTimer?.invalidate()
        revertTimer = nil
        reconfigureDebounce?.cancel()
        reconfigureDebounce = nil
        overlay.clearAll()
    }

    public var activeOnlineCount: Int {
        displays.filter { $0.isOnline && !$0.isDisconnectedSoft }.count
    }

    public var canSoftDisconnectAny: Bool {
        DisplayModeLogic.canSoftDisconnect(activeDisplayCount: activeOnlineCount) && PrivateAPIs.shared.hasSoftDisconnect
    }

    public func display(for id: CGDirectDisplayID) -> DisplayInfo? {
        displays.first { $0.id == id }
    }

    public func refreshDisplays() {
        var count: UInt32 = 0
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        CGGetOnlineDisplayList(16, &ids, &count)
        let onlineIDs = Array(ids.prefix(Int(count)))

        let framebufferMeta = Self.readFramebufferMetadata()
        cgModesByDisplay.removeAll()

        var nextDisplays: [DisplayInfo] = []
        var externalIDs: [CGDirectDisplayID] = []

        for displayID in onlineIDs {
            let uuid = Self.displayUUID(for: displayID)
            let isBuiltin = CGDisplayIsBuiltin(displayID) != 0
            let isMain = CGDisplayIsMain(displayID) != 0
            let vendor = CGDisplayVendorNumber(displayID)
            let model = CGDisplayModelNumber(displayID)
            let serial = CGDisplaySerialNumber(displayID)
            let rotation = Int(CGDisplayRotation(displayID).rounded())
            let mirrorMaster = CGDisplayMirrorsDisplay(displayID)
            let mirrorMasterID: CGDirectDisplayID? = (mirrorMaster != kCGNullDirectDisplay) ? mirrorMaster : nil

            let name = Self.resolveDisplayName(
                displayID: displayID,
                isBuiltin: isBuiltin,
                vendor: vendor,
                model: model,
                framebufferMeta: framebufferMeta
            )

            let rawModeList = Self.collectDisplayModes(for: displayID)
            cgModesByDisplay[displayID] = rawModeList.cgModesByIOID
            let sortedModes = DisplayModeLogic.deduplicateAndSort(rawModeList.options)
            let currentMode = sortedModes.first(where: { $0.isCurrent }) ?? rawModeList.currentOption

            let nativeW = rawModeList.nativeWidth > 0 ? rawModeList.nativeWidth : (currentMode?.pixelWidth ?? 0)
            let nativeH = rawModeList.nativeHeight > 0 ? rawModeList.nativeHeight : (currentMode?.pixelHeight ?? 0)

            let dimmingMode = dimmingModesByUUID[uuid] ?? .auto
            let ddcSupported = ddcSupportByUUID[uuid] ?? false
            let ddcAudio = ddcAudioByUUID[uuid] ?? false
            let ddcColor = ddcColorSupportByUUID[uuid] ?? false
            let softwareColor = softwareColorByUUID[uuid] ?? .neutral
            let profileListing = ColorProfileController.listProfiles(for: displayID)

            var brightness = brightnessByUUID[uuid] ?? 1.0
            if isBuiltin, let native = PrivateAPIs.shared.getBuiltinBrightness(displayID: displayID) {
                brightness = native
                brightnessByUUID[uuid] = native
            }

            let dimming = DisplayModeLogic.computeDimming(
                targetBrightness: brightness,
                dimmingMode: dimmingMode,
                isBuiltin: isBuiltin,
                ddcSupported: ddcSupported
            )

            let info = DisplayInfo(
                id: displayID,
                uuid: uuid,
                name: name,
                vendorID: vendor,
                modelID: model,
                serialNumber: serial,
                isBuiltin: isBuiltin,
                isMain: isMain,
                isOnline: true,
                isDisconnectedSoft: false,
                mirrorMasterID: mirrorMasterID,
                rotation: rotation,
                nativeWidth: nativeW,
                nativeHeight: nativeH,
                currentMode: currentMode,
                modes: sortedModes,
                ddcSupported: ddcSupported,
                ddcAudioSupported: ddcAudio,
                ddcColorSupported: ddcColor,
                ddcColorPreset: ddcColorPresetByUUID[uuid],
                ddcRedGain: ddcRedByUUID[uuid] ?? 0.5,
                ddcGreenGain: ddcGreenByUUID[uuid] ?? 0.5,
                ddcBlueGain: ddcBlueByUUID[uuid] ?? 0.5,
                ddcSharpnessSupported: ddcSharpnessSupportByUUID[uuid] ?? false,
                ddcSharpness: ddcSharpnessByUUID[uuid] ?? 0.5,
                softwareColor: softwareColor,
                availableColorProfiles: profileListing.profiles,
                activeColorProfilePath: profileListing.activePath,
                brightness: brightness,
                contrast: contrastByUUID[uuid] ?? 0.75,
                volume: volumeByUUID[uuid] ?? 0.5,
                isMuted: muteByUUID[uuid] ?? false,
                dimmingMode: dimmingMode,
                effectiveControl: dimming.effectiveControl,
                isBlackedOut: blackoutIDs.contains(displayID)
            )
            nextDisplays.append(info)

            overlay.setDimmingAlpha(dimming.softwareOverlayAlpha, for: displayID)

            if !softwareColor.isNeutral || abs(dimming.gammaScale - 1.0) >= 0.005 {
                let lut = ColorAdjustmentLogic.buildTransferLUT(
                    brightnessGammaScale: dimming.gammaScale,
                    color: softwareColor,
                    tableSize: 256
                )
                Self.applyTransferLUT(lut, for: displayID)
            }

            if !isBuiltin {
                externalIDs.append(displayID)
            }
        }

        // Append soft-disconnected displays so users can reconnect them in one click.
        for snapshot in softDisconnected.values where !onlineIDs.contains(snapshot.displayID) {
            nextDisplays.append(
                DisplayInfo(
                    id: snapshot.displayID,
                    uuid: snapshot.uuid,
                    name: snapshot.name,
                    vendorID: snapshot.vendorID,
                    modelID: snapshot.modelID,
                    serialNumber: snapshot.serialNumber,
                    isOnline: false,
                    isDisconnectedSoft: true,
                    nativeWidth: snapshot.nativeWidth,
                    nativeHeight: snapshot.nativeHeight
                )
            )
        }

        displays = nextDisplays
        overlay.resyncFrames()

        if let selected = selectedDisplayID, displays.contains(where: { $0.id == selected }) {
            // keep selection
        } else {
            selectedDisplayID = displays.first(where: { $0.isMain && $0.isOnline })?.id ?? displays.first?.id
        }

        guard !externalIDs.isEmpty else {
            ddc.refreshServices(externalDisplayIDs: [])
            return
        }
        guard !isProbingDDC else { return }
        isProbingDDC = true
        probeGeneration += 1
        let gen = probeGeneration

        ddc.refreshServices(externalDisplayIDs: externalIDs) { [weak self] in
            guard let self, self.probeGeneration == gen else { return }
            self.probeDDCAsync(for: externalIDs, generation: gen)
        }
    }

    private func probeDDCAsync(for externalIDs: [CGDirectDisplayID], generation: Int) {
        let group = DispatchGroup()

        for displayID in externalIDs {
            guard let info = display(for: displayID) else { continue }
            let uuid = info.uuid

            group.enter()
            ddc.readVCP(displayID: displayID, vcp: DDCVCPCode.brightness) { [weak self] value in
                Task { @MainActor in
                    defer { group.leave() }
                    guard let self, self.probeGeneration == generation else { return }
                    let supported = (value != nil)
                    self.ddcSupportByUUID[uuid] = supported
                    let canUpdateValue = !self.isRecentlyWritten(uuid: uuid, vcp: DDCVCPCode.brightness)
                    self.updateDisplayEntry(id: displayID) { entry in
                        entry.ddcSupported = supported
                        if let value, canUpdateValue,
                           let mapped = DisplayModeLogic.uiBrightnessFromHardware(
                               value.normalized,
                               dimmingMode: entry.dimmingMode,
                               isBuiltin: entry.isBuiltin,
                               ddcSupported: supported,
                               currentUIBrightness: entry.brightness
                           ) {
                            self.brightnessByUUID[uuid] = mapped
                            entry.brightness = mapped
                        }
                        let dimming = DisplayModeLogic.computeDimming(
                            targetBrightness: entry.brightness,
                            dimmingMode: entry.dimmingMode,
                            isBuiltin: entry.isBuiltin,
                            ddcSupported: supported
                        )
                        entry.effectiveControl = dimming.effectiveControl
                    }
                }
            }

            group.enter()
            ddc.readVCP(displayID: displayID, vcp: DDCVCPCode.contrast) { [weak self] value in
                Task { @MainActor in
                    defer { group.leave() }
                    guard let self, self.probeGeneration == generation, let value else { return }
                    guard !self.isRecentlyWritten(uuid: uuid, vcp: DDCVCPCode.contrast) else { return }
                    self.contrastByUUID[uuid] = value.normalized
                    self.updateDisplayEntry(id: displayID) { $0.contrast = value.normalized }
                }
            }

            group.enter()
            ddc.readVCP(displayID: displayID, vcp: DDCVCPCode.volume) { [weak self] value in
                Task { @MainActor in
                    defer { group.leave() }
                    guard let self, self.probeGeneration == generation else { return }
                    let audioOK = (value != nil)
                    self.ddcAudioByUUID[uuid] = audioOK
                    let canUpdateValue = !self.isRecentlyWritten(uuid: uuid, vcp: DDCVCPCode.volume)
                    if let value, canUpdateValue {
                        self.volumeByUUID[uuid] = value.normalized
                    }
                    self.updateDisplayEntry(id: displayID) { entry in
                        entry.ddcAudioSupported = audioOK
                        if let value, canUpdateValue {
                            entry.volume = value.normalized
                        }
                    }
                }
            }

            probeDDCColor(for: displayID, uuid: uuid, group: group, generation: generation)
        }

        group.notify(queue: .main) { [weak self] in
            Task { @MainActor in
                guard let self, self.probeGeneration == generation else { return }
                self.isProbingDDC = false
            }
        }
    }

    private func probeDDCColor(for displayID: CGDirectDisplayID, uuid: String, group: DispatchGroup? = nil, generation: Int? = nil) {
        group?.enter()
        ddc.readVCP(displayID: displayID, vcp: DDCVCPCode.colorPreset) { [weak self] value in
            Task { @MainActor in
                defer { group?.leave() }
                guard let self else { return }
                if let generation, self.probeGeneration != generation { return }
                guard let value, !self.isRecentlyWritten(uuid: uuid, vcp: DDCVCPCode.colorPreset) else { return }
                self.ddcColorPresetByUUID[uuid] = value.current
                self.updateDisplayEntry(id: displayID) { $0.ddcColorPreset = value.current }
            }
        }
        group?.enter()
        ddc.readVCP(displayID: displayID, vcp: DDCVCPCode.redGain) { [weak self] value in
            Task { @MainActor in
                defer { group?.leave() }
                guard let self else { return }
                if let generation, self.probeGeneration != generation { return }
                let supported = (value != nil)
                self.ddcColorSupportByUUID[uuid] = supported
                let canUpdate = !self.isRecentlyWritten(uuid: uuid, vcp: DDCVCPCode.redGain)
                if let value, canUpdate { self.ddcRedByUUID[uuid] = value.normalized }
                self.updateDisplayEntry(id: displayID) { entry in
                    entry.ddcColorSupported = supported
                    if let value, canUpdate { entry.ddcRedGain = value.normalized }
                }
            }
        }
        group?.enter()
        ddc.readVCP(displayID: displayID, vcp: DDCVCPCode.greenGain) { [weak self] value in
            Task { @MainActor in
                defer { group?.leave() }
                guard let self else { return }
                if let generation, self.probeGeneration != generation { return }
                guard let value, !self.isRecentlyWritten(uuid: uuid, vcp: DDCVCPCode.greenGain) else { return }
                self.ddcGreenByUUID[uuid] = value.normalized
                self.updateDisplayEntry(id: displayID) { $0.ddcGreenGain = value.normalized }
            }
        }
        group?.enter()
        ddc.readVCP(displayID: displayID, vcp: DDCVCPCode.blueGain) { [weak self] value in
            Task { @MainActor in
                defer { group?.leave() }
                guard let self else { return }
                if let generation, self.probeGeneration != generation { return }
                guard let value, !self.isRecentlyWritten(uuid: uuid, vcp: DDCVCPCode.blueGain) else { return }
                self.ddcBlueByUUID[uuid] = value.normalized
                self.updateDisplayEntry(id: displayID) { $0.ddcBlueGain = value.normalized }
            }
        }
        group?.enter()
        ddc.readVCP(displayID: displayID, vcp: DDCVCPCode.sharpness) { [weak self] value in
            Task { @MainActor in
                defer { group?.leave() }
                guard let self else { return }
                if let generation, self.probeGeneration != generation { return }
                let supported = (value != nil)
                self.ddcSharpnessSupportByUUID[uuid] = supported
                let canUpdate = !self.isRecentlyWritten(uuid: uuid, vcp: DDCVCPCode.sharpness)
                if let value, canUpdate { self.ddcSharpnessByUUID[uuid] = value.normalized }
                self.updateDisplayEntry(id: displayID) { entry in
                    entry.ddcSharpnessSupported = supported
                    if let value, canUpdate { entry.ddcSharpness = value.normalized }
                }
            }
        }
    }

    // MARK: - Brightness, Contrast, Volume

    public func setBrightness(_ value: Double, for displayID: CGDirectDisplayID, showOSD: Bool = false) {
        guard let info = display(for: displayID), info.isOnline else { return }
        let clamped = max(0, min(1, value))
        brightnessByUUID[info.uuid] = clamped

        let output = DisplayModeLogic.computeDimming(
            targetBrightness: clamped,
            dimmingMode: info.dimmingMode,
            isBuiltin: info.isBuiltin,
            ddcSupported: info.ddcSupported
        )

        if info.isBuiltin {
            if info.dimmingMode != .softwareOnly {
                PrivateAPIs.shared.setBuiltinBrightness(displayID: displayID, value: output.hardwareLevel)
            }
        } else if info.ddcSupported && info.dimmingMode != .softwareOnly {
            markUserWrite(uuid: info.uuid, vcp: DDCVCPCode.brightness)
            ddc.writeNormalizedVCP(displayID: displayID, vcp: DDCVCPCode.brightness, normalized: output.hardwareLevel)
        }

        overlay.setDimmingAlpha(output.softwareOverlayAlpha, for: displayID)
        applyCombinedTransfer(for: displayID, brightnessGammaScale: output.gammaScale, softwareColor: info.softwareColor)

        updateDisplayEntry(id: displayID) { entry in
            entry.brightness = clamped
            entry.effectiveControl = output.effectiveControl
        }

        if showOSD {
            overlay.showOSD(kind: .brightness, title: info.name, value: clamped, on: displayID)
        }
    }

    public func setContrast(_ value: Double, for displayID: CGDirectDisplayID, showOSD: Bool = false) {
        guard let info = display(for: displayID), info.isOnline, info.ddcSupported else { return }
        let clamped = max(0, min(1, value))
        contrastByUUID[info.uuid] = clamped
        markUserWrite(uuid: info.uuid, vcp: DDCVCPCode.contrast)
        ddc.writeNormalizedVCP(displayID: displayID, vcp: DDCVCPCode.contrast, normalized: clamped)
        updateDisplayEntry(id: displayID) { $0.contrast = clamped }
        if showOSD {
            overlay.showOSD(kind: .contrast, title: info.name, value: clamped, on: displayID)
        }
    }

    public func setVolume(_ value: Double, for displayID: CGDirectDisplayID, showOSD: Bool = false) {
        guard let info = display(for: displayID), info.isOnline, info.ddcAudioSupported else { return }
        let clamped = max(0, min(1, value))
        volumeByUUID[info.uuid] = clamped
        muteByUUID[info.uuid] = (clamped <= 0.001)
        markUserWrite(uuid: info.uuid, vcp: DDCVCPCode.volume)
        ddc.writeNormalizedVCP(displayID: displayID, vcp: DDCVCPCode.volume, normalized: clamped)
        updateDisplayEntry(id: displayID) {
            $0.volume = clamped
            $0.isMuted = (clamped <= 0.001)
        }
        if showOSD {
            overlay.showOSD(kind: .volume, title: info.name, value: clamped, isMuted: clamped <= 0.001, on: displayID)
        }
    }

    public func toggleMute(for displayID: CGDirectDisplayID, showOSD: Bool = false) {
        guard let info = display(for: displayID), info.isOnline, info.ddcAudioSupported else { return }
        let nextMuted = !info.isMuted
        muteByUUID[info.uuid] = nextMuted
        ddc.writeRawVCP(
            displayID: displayID,
            vcp: DDCVCPCode.audioMute,
            value: nextMuted ? DDCVCPCode.muteValue : DDCVCPCode.unmuteValue,
            immediate: true
        )
        updateDisplayEntry(id: displayID) { $0.isMuted = nextMuted }
        if showOSD {
            overlay.showOSD(kind: .mute, title: info.name, value: info.volume, isMuted: nextMuted, on: displayID)
        }
    }

    public func setDimmingMode(_ mode: DimmingMode, for displayID: CGDirectDisplayID) {
        guard let info = display(for: displayID) else { return }
        dimmingModesByUUID[info.uuid] = mode
        savePreferences()
        updateDisplayEntry(id: displayID) { $0.dimmingMode = mode }
        // Re-apply current brightness under the new dimming strategy.
        setBrightness(info.brightness, for: displayID, showOSD: false)
    }

    // MARK: - Color Tuning & ICC Profiles

    public func setSoftwareColor(_ settings: SoftwareColorSettings, for displayID: CGDirectDisplayID) {
        guard let info = display(for: displayID), info.isOnline else { return }
        softwareColorByUUID[info.uuid] = settings
        savePreferences()

        let dimming = DisplayModeLogic.computeDimming(
            targetBrightness: info.brightness,
            dimmingMode: info.dimmingMode,
            isBuiltin: info.isBuiltin,
            ddcSupported: info.ddcSupported
        )
        applyCombinedTransfer(for: displayID, brightnessGammaScale: dimming.gammaScale, softwareColor: settings)
        updateDisplayEntry(id: displayID) { $0.softwareColor = settings }
    }

    public func applyQuickColorPreset(_ preset: QuickColorPreset, for displayID: CGDirectDisplayID) {
        setSoftwareColor(preset.settings, for: displayID)
    }

    public func resetSoftwareColor(for displayID: CGDirectDisplayID) {
        setSoftwareColor(.neutral, for: displayID)
    }

    public func setDDCRGBGain(red: Double? = nil, green: Double? = nil, blue: Double? = nil, for displayID: CGDirectDisplayID) {
        guard let info = display(for: displayID), info.isOnline, info.ddcColorSupported else { return }
        if let red {
            let clamped = max(0, min(1, red))
            ddcRedByUUID[info.uuid] = clamped
            markUserWrite(uuid: info.uuid, vcp: DDCVCPCode.redGain)
            ddc.writeNormalizedVCP(displayID: displayID, vcp: DDCVCPCode.redGain, normalized: clamped)
            updateDisplayEntry(id: displayID) { $0.ddcRedGain = clamped }
        }
        if let green {
            let clamped = max(0, min(1, green))
            ddcGreenByUUID[info.uuid] = clamped
            markUserWrite(uuid: info.uuid, vcp: DDCVCPCode.greenGain)
            ddc.writeNormalizedVCP(displayID: displayID, vcp: DDCVCPCode.greenGain, normalized: clamped)
            updateDisplayEntry(id: displayID) { $0.ddcGreenGain = clamped }
        }
        if let blue {
            let clamped = max(0, min(1, blue))
            ddcBlueByUUID[info.uuid] = clamped
            markUserWrite(uuid: info.uuid, vcp: DDCVCPCode.blueGain)
            ddc.writeNormalizedVCP(displayID: displayID, vcp: DDCVCPCode.blueGain, normalized: clamped)
            updateDisplayEntry(id: displayID) { $0.ddcBlueGain = clamped }
        }
    }

    public func setDDCColorPreset(_ presetValue: UInt16, for displayID: CGDirectDisplayID) {
        guard let info = display(for: displayID), info.isOnline, info.ddcColorSupported else { return }
        ddcColorPresetByUUID[info.uuid] = presetValue
        markUserWrite(uuid: info.uuid, vcp: DDCVCPCode.colorPreset)
        ddc.writeRawVCP(displayID: displayID, vcp: DDCVCPCode.colorPreset, value: presetValue, immediate: true)
        updateDisplayEntry(id: displayID) { $0.ddcColorPreset = presetValue }

        let uuid = info.uuid
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.probeDDCColor(for: displayID, uuid: uuid)
        }
    }

    public func setDDCSharpness(_ value: Double, for displayID: CGDirectDisplayID) {
        guard let info = display(for: displayID), info.isOnline, info.ddcSharpnessSupported else { return }
        let clamped = max(0, min(1, value))
        ddcSharpnessByUUID[info.uuid] = clamped
        markUserWrite(uuid: info.uuid, vcp: DDCVCPCode.sharpness)
        ddc.writeNormalizedVCP(displayID: displayID, vcp: DDCVCPCode.sharpness, normalized: clamped)
        updateDisplayEntry(id: displayID) { $0.ddcSharpness = clamped }
    }

    public func setColorProfile(path: String?, for displayID: CGDirectDisplayID) {
        let url = path.map { URL(fileURLWithPath: $0) }
        let ok = ColorProfileController.setCustomProfile(url: url, for: displayID)
        if !ok {
            lastStatusMessage = "切换色彩描述文件失败"
            return
        }
        let listing = ColorProfileController.listProfiles(for: displayID)
        updateDisplayEntry(id: displayID) { entry in
            entry.availableColorProfiles = listing.profiles
            entry.activeColorProfilePath = listing.activePath
        }
    }

    public func resetAllSoftwareDimming() {
        overlay.clearAll()
        blackoutIDs.removeAll()
        softwareColorByUUID.removeAll()
        savePreferences()
        CGDisplayRestoreColorSyncSettings()
        for idx in displays.indices {
            let d = displays[idx]
            displays[idx].softwareColor = .neutral
            displays[idx].isBlackedOut = false
            if d.dimmingMode == .softwareOnly || (!d.isBuiltin && !d.ddcSupported) {
                brightnessByUUID[d.uuid] = 1.0
                displays[idx].brightness = 1.0
            } else if d.dimmingMode == .ddcPlusSoftware && d.brightness < 0.2 {
                brightnessByUUID[d.uuid] = 0.2
                displays[idx].brightness = 0.2
            }
        }
        lastStatusMessage = "已恢复所有显示器色彩与遮罩"
    }

    // MARK: - Resolution, Rotation, Main Display, Mirroring

    public func applyMode(_ option: DisplayModeOption, to displayID: CGDirectDisplayID, withRevertGuard: Bool = true) {
        guard let targetMode = cgModesByDisplay[displayID]?[option.ioModeID],
              let info = display(for: displayID) else {
            lastStatusMessage = "无法找到目标显示模式"
            return
        }
        let previousMode = CGDisplayCopyDisplayMode(displayID)
        let err = CGDisplaySetDisplayMode(displayID, targetMode, nil)
        guard err == .success else {
            lastStatusMessage = "切换分辨率失败 (\(err.rawValue))"
            return
        }

        if withRevertGuard, let previousMode {
            startRevertGuard(
                displayID: displayID,
                displayName: info.name,
                description: "已切换至 \(option.resolutionLabel) @ \(option.refreshRateLabel)\(option.isHiDPI ? " HiDPI" : "")",
                action: .mode(previousMode)
            )
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.refreshDisplays()
        }
    }

    public func setRotation(_ angle: Int, for displayID: CGDirectDisplayID, withRevertGuard: Bool = true) {
        guard [0, 90, 180, 270].contains(angle),
              let info = display(for: displayID) else { return }
        let previousRotation = Int(CGDisplayRotation(displayID).rounded())
        guard previousRotation != angle else { return }

        guard PrivateAPIs.shared.setDisplayRotation(displayID: displayID, angle: UInt32(angle)) else {
            lastStatusMessage = "当前系统不支持旋转 API"
            return
        }

        if withRevertGuard {
            startRevertGuard(
                displayID: displayID,
                displayName: info.name,
                description: "已旋转至 \(angle)°",
                action: .rotation(previousRotation)
            )
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.refreshDisplays()
        }
    }

    public func setAsMainDisplay(_ displayID: CGDirectDisplayID) {
        let targetBounds = CGDisplayBounds(displayID)
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let cfg = config else { return }

        for info in displays where info.isOnline && !info.isDisconnectedSoft {
            let b = CGDisplayBounds(info.id)
            let newX = Int32((b.origin.x - targetBounds.origin.x).rounded())
            let newY = Int32((b.origin.y - targetBounds.origin.y).rounded())
            CGConfigureDisplayOrigin(cfg, info.id, newX, newY)
        }

        let result = CGCompleteDisplayConfiguration(cfg, .permanently)
        if result != .success {
            lastStatusMessage = "设置主屏失败 (\(result.rawValue))"
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            self?.refreshDisplays()
        }
    }

    public func setMirroring(displayID: CGDirectDisplayID, masterID: CGDirectDisplayID?) {
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let cfg = config else { return }
        CGConfigureDisplayMirrorOfDisplay(cfg, displayID, masterID ?? kCGNullDirectDisplay)
        let result = CGCompleteDisplayConfiguration(cfg, .permanently)
        if result != .success {
            lastStatusMessage = "镜像设置失败 (\(result.rawValue))"
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.refreshDisplays()
        }
    }

    // MARK: - Blackout & Soft Disconnect

    public func toggleBlackout(for displayID: CGDirectDisplayID) {
        let shouldEnable = !blackoutIDs.contains(displayID)
        if shouldEnable {
            blackoutIDs.insert(displayID)
        } else {
            blackoutIDs.remove(displayID)
        }
        overlay.setBlackout(shouldEnable, for: displayID)
        syncBlackoutFlags()
    }

    public func softDisconnect(_ displayID: CGDirectDisplayID) {
        guard canSoftDisconnectAny else {
            lastStatusMessage = "仅 1 台活跃显示器，禁止软断开（请使用黑屏护屏）"
            return
        }
        guard let info = display(for: displayID), info.isOnline else { return }

        softDisconnected[displayID] = DisconnectedDisplaySnapshot(
            displayID: displayID,
            uuid: info.uuid,
            name: info.name,
            vendorID: info.vendorID,
            modelID: info.modelID,
            serialNumber: info.serialNumber,
            nativeWidth: info.nativeWidth,
            nativeHeight: info.nativeHeight
        )

        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let cfg = config else { return }
        let err = PrivateAPIs.shared.configureDisplayEnabled(cfg, displayID: displayID, enabled: false)
        guard err == .success else {
            CGCancelDisplayConfiguration(cfg)
            softDisconnected.removeValue(forKey: displayID)
            lastStatusMessage = "软断开失败 (\(err.rawValue))"
            return
        }
        let done = CGCompleteDisplayConfiguration(cfg, .permanently)
        if done != .success {
            softDisconnected.removeValue(forKey: displayID)
            lastStatusMessage = "软断开提交失败 (\(done.rawValue))"
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.refreshDisplays()
        }
    }

    public func reconnect(_ displayID: CGDirectDisplayID) {
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let cfg = config else { return }
        let err = PrivateAPIs.shared.configureDisplayEnabled(cfg, displayID: displayID, enabled: true)
        guard err == .success else {
            CGCancelDisplayConfiguration(cfg)
            lastStatusMessage = "重新连接失败 (\(err.rawValue))"
            return
        }
        let done = CGCompleteDisplayConfiguration(cfg, .permanently)
        if done == .success {
            softDisconnected.removeValue(forKey: displayID)
        } else {
            lastStatusMessage = "重新连接提交失败 (\(done.rawValue))"
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.refreshDisplays()
        }
    }

    // MARK: - Presets

    public func applyPreset(_ preset: DisplayPreset) {
        for entry in preset.entries {
            guard let target = displays.first(where: { $0.isOnline && $0.uuid == entry.displayUUID })
                ?? displays.first(where: { $0.isOnline && $0.name == entry.displayName }) else {
                continue
            }

            setDimmingMode(entry.dimmingMode, for: target.id)
            setSoftwareColor(entry.softwareColor, for: target.id)
            setBrightness(entry.brightness, for: target.id, showOSD: false)
            if target.ddcSupported {
                setContrast(entry.contrast, for: target.id, showOSD: false)
            }
            if target.ddcAudioSupported {
                setVolume(entry.volume, for: target.id, showOSD: false)
            }
            if target.ddcColorSupported {
                setDDCRGBGain(red: entry.ddcRedGain, green: entry.ddcGreenGain, blue: entry.ddcBlueGain, for: target.id)
            }
            if let path = entry.iccProfilePath, FileManager.default.fileExists(atPath: path) {
                setColorProfile(path: path, for: target.id)
            }

            if let mode = target.modes.first(where: {
                $0.width == entry.width && $0.height == entry.height && $0.isHiDPI == entry.isHiDPI && abs($0.refreshRate - entry.refreshRate) < 1.0
            }) ?? target.modes.first(where: {
                $0.width == entry.width && $0.height == entry.height && $0.isHiDPI == entry.isHiDPI
            }) {
                applyMode(mode, to: target.id, withRevertGuard: false)
            }

            if entry.rotation != target.rotation {
                setRotation(entry.rotation, for: target.id, withRevertGuard: false)
            }
            if entry.isMain && !target.isMain {
                setAsMainDisplay(target.id)
            }
        }
        lastStatusMessage = "已应用预设：\(preset.name)"
    }

    // MARK: - Revert Guard

    public func confirmPendingChange() {
        revertTimer?.invalidate()
        revertTimer = nil
        revertPending = nil
    }

    public func revertPendingChange() {
        guard let pending = revertPending else { return }
        revertTimer?.invalidate()
        revertTimer = nil
        revertPending = nil

        switch pending.action {
        case .mode(let prevMode):
            CGDisplaySetDisplayMode(pending.displayID, prevMode, nil)
        case .rotation(let prevAngle):
            PrivateAPIs.shared.setDisplayRotation(displayID: pending.displayID, angle: UInt32(prevAngle))
        }

        lastStatusMessage = "已恢复原显示设置"
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.refreshDisplays()
        }
    }

    private func startRevertGuard(displayID: CGDirectDisplayID, displayName: String, description: String, action: RevertAction) {
        let preservedAction: RevertAction
        if let existing = revertPending, existing.displayID == displayID {
            switch (existing.action, action) {
            case (.mode, .mode), (.rotation, .rotation):
                preservedAction = existing.action
            default:
                preservedAction = action
            }
        } else {
            preservedAction = action
        }

        revertTimer?.invalidate()
        revertPending = RevertPendingState(
            displayID: displayID,
            displayName: displayName,
            description: description,
            action: preservedAction,
            remainingSeconds: 10
        )
        revertTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, var pending = self.revertPending else { return }
                pending.remainingSeconds -= 1
                if pending.remainingSeconds <= 0 {
                    self.revertPendingChange()
                } else {
                    self.revertPending = pending
                }
            }
        }
    }

    // MARK: - Helpers

    private func updateDisplayEntry(id: CGDirectDisplayID, _ mutate: (inout DisplayInfo) -> Void) {
        guard let idx = displays.firstIndex(where: { $0.id == id }) else { return }
        mutate(&displays[idx])
    }

    private func syncBlackoutFlags() {
        for idx in displays.indices {
            displays[idx].isBlackedOut = blackoutIDs.contains(displays[idx].id)
        }
    }

    private func applyCombinedTransfer(
        for displayID: CGDirectDisplayID,
        brightnessGammaScale: Double,
        softwareColor: SoftwareColorSettings
    ) {
        let lut = ColorAdjustmentLogic.buildTransferLUT(
            brightnessGammaScale: brightnessGammaScale,
            color: softwareColor,
            tableSize: 256
        )
        if lut.isIdentity {
            let allNeutral = displays.filter { $0.isOnline && !$0.isDisconnectedSoft }.allSatisfy { d in
                if d.id == displayID { return true }
                let dim = DisplayModeLogic.computeDimming(
                    targetBrightness: d.brightness,
                    dimmingMode: d.dimmingMode,
                    isBuiltin: d.isBuiltin,
                    ddcSupported: d.ddcSupported
                )
                return d.softwareColor.isNeutral && dim.gammaScale >= 0.995
            }
            if allNeutral {
                CGDisplayRestoreColorSyncSettings()
                return
            }
        }
        Self.applyTransferLUT(lut, for: displayID)
    }

    private static func applyTransferLUT(_ lut: RGBTransferLUT, for displayID: CGDirectDisplayID) {
        var r = lut.red
        var g = lut.green
        var b = lut.blue
        CGSetDisplayTransferByTable(displayID, UInt32(r.count), &r, &g, &b)
    }

    private func markUserWrite(uuid: String, vcp: UInt8) {
        lastUserWriteAt["\(uuid)-\(vcp)"] = Date()
    }

    private func isRecentlyWritten(uuid: String, vcp: UInt8) -> Bool {
        guard let last = lastUserWriteAt["\(uuid)-\(vcp)"] else { return false }
        return Date().timeIntervalSince(last) < 2.0
    }

    private func loadPreferences() {
        if let raw = UserDefaults.standard.dictionary(forKey: prefsKeyDimmingModes) as? [String: String] {
            for (uuid, value) in raw {
                if let mode = DimmingMode(rawValue: value) {
                    dimmingModesByUUID[uuid] = mode
                }
            }
        }
        if let colorData = UserDefaults.standard.data(forKey: prefsKeySoftwareColor),
           let decoded = try? JSONDecoder().decode([String: SoftwareColorSettings].self, from: colorData) {
            softwareColorByUUID = decoded
        }
    }

    private func savePreferences() {
        var raw: [String: String] = [:]
        for (uuid, mode) in dimmingModesByUUID {
            raw[uuid] = mode.rawValue
        }
        UserDefaults.standard.set(raw, forKey: prefsKeyDimmingModes)
        if let encoded = try? JSONEncoder().encode(softwareColorByUUID) {
            UserDefaults.standard.set(encoded, forKey: prefsKeySoftwareColor)
        }
    }

    private func registerReconfigurationCallback() {
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        callbackContext = ctx
        CGDisplayRegisterReconfigurationCallback(displayReconfigurationCallback, ctx)
    }

    private func registerWakeObserver() {
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                Task { @MainActor in
                    self?.refreshDisplays()
                }
            }
        }
    }

    fileprivate func scheduleReconfigureRefresh() {
        reconfigureDebounce?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.refreshDisplays()
            }
        }
        reconfigureDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    private static func displayUUID(for displayID: CGDirectDisplayID) -> String {
        if let cfUUID = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue(),
           let str = CFUUIDCreateString(kCFAllocatorDefault, cfUUID) as String? {
            return str
        }
        return "\(CGDisplayVendorNumber(displayID))-\(CGDisplayModelNumber(displayID))-\(CGDisplaySerialNumber(displayID))"
    }

    private struct FramebufferMetadata {
        let vendor: UInt32
        let model: UInt32
        let serial: UInt32
        let productName: String
        let nativeWidth: Int
        let nativeHeight: Int
    }

    private static func readFramebufferMetadata() -> [FramebufferMetadata] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOMobileFramebufferShim"), &iterator) == KERN_SUCCESS else {
            return []
        }
        defer { IOObjectRelease(iterator) }

        var results: [FramebufferMetadata] = []
        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            defer {
                IOObjectRelease(entry)
                entry = IOIteratorNext(iterator)
            }
            guard let attrs = IORegistryEntryCreateCFProperty(entry, "DisplayAttributes" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any],
                  let prod = attrs["ProductAttributes"] as? [String: Any] else {
                continue
            }
            let name = prod["ProductName"] as? String ?? ""
            let vendor = (prod["LegacyManufacturerID"] as? NSNumber)?.uint32Value ?? 0
            let model = (prod["ProductID"] as? NSNumber)?.uint32Value ?? 0
            let serial = (prod["SerialNumber"] as? NSNumber)?.uint32Value ?? 0
            let natW = (attrs["NativeFormatHorizontalPixels"] as? NSNumber)?.intValue ?? 0
            let natH = (attrs["NativeFormatVerticalPixels"] as? NSNumber)?.intValue ?? 0
            results.append(FramebufferMetadata(
                vendor: vendor,
                model: model,
                serial: serial,
                productName: name,
                nativeWidth: natW,
                nativeHeight: natH
            ))
        }
        return results
    }

    private static func resolveDisplayName(
        displayID: CGDirectDisplayID,
        isBuiltin: Bool,
        vendor: UInt32,
        model: UInt32,
        framebufferMeta: [FramebufferMetadata]
    ) -> String {
        if let screen = NSScreen.screens.first(where: {
            guard let n = $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
            return CGDirectDisplayID(n.uint32Value) == displayID
        }) {
            let name = screen.localizedName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty {
                return name
            }
        }
        if let meta = framebufferMeta.first(where: { $0.vendor == vendor && $0.model == model && !$0.productName.isEmpty }) {
            return meta.productName
        }
        if let info = PrivateAPIs.shared.displayInfoDictionary(displayID: displayID),
           let names = info["DisplayProductName"] as? [String: String],
           let first = names.values.first, !first.isEmpty {
            return first
        }
        return isBuiltin ? "内置显示器" : "外接显示器 \(displayID)"
    }

    private struct CollectedModes {
        let options: [DisplayModeOption]
        let currentOption: DisplayModeOption?
        let cgModesByIOID: [Int32: CGDisplayMode]
        let nativeWidth: Int
        let nativeHeight: Int
    }

    private static func collectDisplayModes(for displayID: CGDirectDisplayID) -> CollectedModes {
        let opts = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        let allModes = CGDisplayCopyAllDisplayModes(displayID, opts) as? [CGDisplayMode] ?? []
        let currentCG = CGDisplayCopyDisplayMode(displayID)
        let currentID = currentCG?.ioDisplayModeID ?? -1

        var maxPixelW = 0
        var maxPixelH = 0
        for m in allModes {
            if m.pixelWidth > maxPixelW {
                maxPixelW = m.pixelWidth
                maxPixelH = m.pixelHeight
            }
        }

        var options: [DisplayModeOption] = []
        var byID: [Int32: CGDisplayMode] = [:]
        var currentOption: DisplayModeOption?

        for mode in allModes {
            guard mode.width > 0, mode.height > 0 else { continue }
            guard mode.isUsableForDesktopGUI() else { continue }
            let isHiDPI = mode.pixelWidth > mode.width
            let isCurrent = mode.ioDisplayModeID == currentID
            let isNative = (mode.pixelWidth == maxPixelW && mode.pixelHeight == maxPixelH)
            let option = DisplayModeOption(
                id: "\(displayID)-\(mode.ioDisplayModeID)",
                width: mode.width,
                height: mode.height,
                pixelWidth: mode.pixelWidth,
                pixelHeight: mode.pixelHeight,
                refreshRate: mode.refreshRate,
                isHiDPI: isHiDPI,
                isNative: isNative,
                isCurrent: isCurrent,
                ioModeID: mode.ioDisplayModeID
            )
            options.append(option)
            byID[mode.ioDisplayModeID] = mode
            if isCurrent {
                currentOption = option
            }
        }

        return CollectedModes(
            options: options,
            currentOption: currentOption,
            cgModesByIOID: byID,
            nativeWidth: maxPixelW,
            nativeHeight: maxPixelH
        )
    }
}

private func displayReconfigurationCallback(
    display: CGDirectDisplayID,
    flags: CGDisplayChangeSummaryFlags,
    userInfo: UnsafeMutableRawPointer?
) {
    guard let userInfo else { return }
    let manager = Unmanaged<DisplayManager>.fromOpaque(userInfo).takeUnretainedValue()
    Task { @MainActor in
        manager.scheduleReconfigureRefresh()
    }
}
