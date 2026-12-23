import AppKit
import CoreGraphics
import Foundation
import SwiftUI

/// Manages click-through software dimming overlays, blackout rescue overlays, and the OSD HUD pill.
@MainActor
public final class OverlayWindowController {
    private var dimmingWindows: [CGDirectDisplayID: NSWindow] = [:]
    private var blackoutWindows: [CGDirectDisplayID: NSWindow] = [:]
    private var osdWindow: NSWindow?
    private var osdHideWorkItem: DispatchWorkItem?
    private var osdToken: Int = 0
    private var globalEscMonitor: Any?
    private var localEscMonitor: Any?

    public var onEscapeAllBlackouts: (() -> Void)?

    public init() {}

    public func setDimmingAlpha(_ alpha: Double, for displayID: CGDirectDisplayID) {
        let clamped = max(0, min(0.85, alpha))
        if clamped <= 0.005 {
            if let window = dimmingWindows.removeValue(forKey: displayID) {
                window.orderOut(nil)
            }
            return
        }

        guard let screen = screen(for: displayID) else { return }
        let window: NSWindow
        if let existing = dimmingWindows[displayID] {
            window = existing
            window.setFrame(screen.frame, display: true)
        } else {
            window = makeOverlayWindow(frame: screen.frame, level: NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue - 1))
            dimmingWindows[displayID] = window
        }
        window.backgroundColor = NSColor.black.withAlphaComponent(clamped)
        window.orderFrontRegardless()
    }

    public func setBlackout(_ enabled: Bool, for displayID: CGDirectDisplayID) {
        if !enabled {
            if let window = blackoutWindows.removeValue(forKey: displayID) {
                window.orderOut(nil)
            }
            if blackoutWindows.isEmpty {
                stopEscapeMonitors()
            }
            return
        }

        guard let screen = screen(for: displayID) else { return }
        let window: NSWindow
        if let existing = blackoutWindows[displayID] {
            window = existing
            window.setFrame(screen.frame, display: true)
        } else {
            window = makeOverlayWindow(frame: screen.frame, level: .screenSaver)
            blackoutWindows[displayID] = window
        }
        window.backgroundColor = NSColor.black
        window.orderFrontRegardless()
        startEscapeMonitorsIfNeeded()
    }

    public func clearAllBlackouts() {
        for window in blackoutWindows.values {
            window.orderOut(nil)
        }
        blackoutWindows.removeAll()
        stopEscapeMonitors()
    }

    public func clearAllDimming() {
        for window in dimmingWindows.values {
            window.orderOut(nil)
        }
        dimmingWindows.removeAll()
    }

    public func clearAll() {
        clearAllDimming()
        clearAllBlackouts()
        osdHideWorkItem?.cancel()
        osdToken += 1
        osdWindow?.orderOut(nil)
    }

    /// Resizes active dimming and blackout overlays after resolution or rotation changes,
    /// and closes overlays whose displays are no longer online.
    public func resyncFrames() {
        for (displayID, window) in Array(dimmingWindows) {
            if let screen = screen(for: displayID) {
                window.setFrame(screen.frame, display: true)
            } else {
                window.orderOut(nil)
                dimmingWindows.removeValue(forKey: displayID)
            }
        }
        for (displayID, window) in Array(blackoutWindows) {
            if let screen = screen(for: displayID) {
                window.setFrame(screen.frame, display: true)
            } else {
                window.orderOut(nil)
                blackoutWindows.removeValue(forKey: displayID)
            }
        }
        if blackoutWindows.isEmpty {
            stopEscapeMonitors()
        }
    }

    public func showOSD(kind: OSDKind, title: String, value: Double, isMuted: Bool = false, on displayID: CGDirectDisplayID) {
        guard let screen = screen(for: displayID) ?? NSScreen.main else { return }
        let content = OSDPillView(kind: kind, title: title, value: max(0, min(1, value)), isMuted: isMuted)
        let hosting = NSHostingView(rootView: content)
        let osdSize = NSSize(width: 240, height: 84)
        hosting.frame = NSRect(origin: .zero, size: osdSize)

        let window: NSWindow
        if let existing = osdWindow {
            window = existing
            window.contentView = hosting
        } else {
            window = NSWindow(
                contentRect: NSRect(origin: .zero, size: osdSize),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = true
            window.ignoresMouseEvents = true
            window.level = .statusBar
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            window.contentView = hosting
            osdWindow = window
        }

        let originX = screen.frame.midX - osdSize.width / 2
        let originY = screen.frame.minY + 110
        window.setFrame(NSRect(x: originX, y: originY, width: osdSize.width, height: osdSize.height), display: true)
        window.alphaValue = 1.0
        window.orderFrontRegardless()

        osdHideWorkItem?.cancel()
        osdToken += 1
        let currentToken = osdToken
        let hideWork = DispatchWorkItem { [weak self] in
            guard let self, self.osdToken == currentToken, let win = self.osdWindow else { return }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.25
                win.animator().alphaValue = 0.0
            } completionHandler: { [weak self] in
                Task { @MainActor in
                    guard let self, self.osdToken == currentToken else { return }
                    win.orderOut(nil)
                }
            }
        }
        osdHideWorkItem = hideWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: hideWork)
    }

    private func makeOverlayWindow(frame: NSRect, level: NSWindow.Level) -> NSWindow {
        let window = NSWindow(
            contentRect: frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = level
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        window.isReleasedWhenClosed = false
        return window
    }

    private func screen(for displayID: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                return false
            }
            return CGDirectDisplayID(number.uint32Value) == displayID
        }
    }

    private func startEscapeMonitorsIfNeeded() {
        if globalEscMonitor == nil {
            globalEscMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                if event.keyCode == 53 { // Esc
                    Task { @MainActor in
                        self?.clearAllBlackouts()
                        self?.onEscapeAllBlackouts?()
                    }
                }
            }
        }
        if localEscMonitor == nil {
            localEscMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                if event.keyCode == 53 {
                    Task { @MainActor in
                        self?.clearAllBlackouts()
                        self?.onEscapeAllBlackouts?()
                    }
                    return nil
                }
                return event
            }
        }
    }

    private func stopEscapeMonitors() {
        if let monitor = globalEscMonitor {
            NSEvent.removeMonitor(monitor)
            globalEscMonitor = nil
        }
        if let monitor = localEscMonitor {
            NSEvent.removeMonitor(monitor)
            localEscMonitor = nil
        }
    }
}

private struct OSDPillView: View {
    let kind: OSDKind
    let title: String
    let value: Double
    let isMuted: Bool

    private var iconName: String {
        switch kind {
        case .brightness:
            return value > 0.5 ? "sun.max.fill" : "sun.min.fill"
        case .contrast:
            return "circle.lefthalf.filled"
        case .volume:
            if isMuted || value <= 0.001 { return "speaker.slash.fill" }
            return value > 0.5 ? "speaker.wave.3.fill" : "speaker.wave.1.fill"
        case .mute:
            return isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill"
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: iconName)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Spacer()
                Text(isMuted && (kind == .volume || kind == .mute) ? "静音" : "\(Int((value * 100).rounded()))%")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.14))
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: max(6, geo.size.width * (isMuted && kind == .volume ? 0 : value)))
                }
            }
            .frame(height: 8)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.18), lineWidth: 1)
        )
    }
}
