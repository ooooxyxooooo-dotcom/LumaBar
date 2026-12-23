import AppKit
import CoreGraphics
import DisplayCore
import SwiftUI

@MainActor
final class AppUIState: ObservableObject {
    @Published var showingSettings = false
    @Published var hiDPIOnly = false
    @Published var showResolutionList = false
    @Published var showFineTone = false
    @Published var showAdvancedRGB = false
    @Published var draggingResolutionIndex: Int?
    @Published var presetName = ""
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var displayManager: DisplayManager!
    private var presetStore: PresetStore!
    private var mediaKeyInterceptor: MediaKeyInterceptor!
    private var uiState: AppUIState!
    private var settingsState: SettingsViewState!

    func applicationDidFinishLaunching(_ notification: Notification) {
        displayManager = DisplayManager()
        presetStore = PresetStore()
        uiState = AppUIState()
        settingsState = SettingsViewState()

        let interceptBrightness = UserDefaults.standard.object(forKey: "LumaBar.interceptBrightnessKeys") as? Bool ?? true
        let interceptVolume = UserDefaults.standard.object(forKey: "LumaBar.interceptVolumeKeys") as? Bool ?? false
        mediaKeyInterceptor = MediaKeyInterceptor(
            isBrightnessEnabled: interceptBrightness,
            isVolumeEnabled: interceptVolume
        )
        mediaKeyInterceptor.onAction = { [weak self] action, targetDisplayID in
            self?.handleMediaKeyAction(action, targetDisplayID: targetDisplayID)
        }
        mediaKeyInterceptor.startIfPermitted()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "display.2", accessibilityDescription: "LumaBar")
            image?.isTemplate = true
            button.image = image
            button.action = #selector(togglePopover(_:))
            button.target = self
            button.toolTip = "LumaBar"
        }

        popover = NSPopover()
        popover.contentSize = NSSize(width: 360, height: 600)
        popover.behavior = .transient
        popover.animates = true
        popover.contentViewController = NSHostingController(
            rootView: PopoverRootView(
                displayManager: displayManager,
                presetStore: presetStore,
                uiState: uiState,
                settingsState: settingsState,
                mediaKeyInterceptor: mediaKeyInterceptor
            )
        )
    }

    func applicationWillTerminate(_ notification: Notification) {
        mediaKeyInterceptor?.stop()
        displayManager?.shutdown()
        CGDisplayRestoreColorSyncSettings()
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            settingsState.refreshStatus()
            displayManager.refreshDisplays()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func handleMediaKeyAction(_ action: MediaKeyInterceptor.MediaKeyAction, targetDisplayID: CGDirectDisplayID) {
        guard let info = displayManager.display(for: targetDisplayID)
            ?? displayManager.displays.first(where: { $0.isMain && $0.isOnline }) else {
            return
        }
        let step = 1.0 / 16.0
        switch action {
        case .brightnessUp:
            displayManager.setBrightness(info.brightness + step, for: info.id, showOSD: true)
        case .brightnessDown:
            displayManager.setBrightness(info.brightness - step, for: info.id, showOSD: true)
        case .volumeUp:
            if info.ddcAudioSupported {
                displayManager.setVolume(info.volume + step, for: info.id, showOSD: true)
            }
        case .volumeDown:
            if info.ddcAudioSupported {
                displayManager.setVolume(info.volume - step, for: info.id, showOSD: true)
            }
        case .muteToggle:
            if info.ddcAudioSupported {
                displayManager.toggleMute(for: info.id, showOSD: true)
            }
        }
    }
}
