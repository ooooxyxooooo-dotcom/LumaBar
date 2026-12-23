import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Intercepts hardware brightness/volume media keys via `CGEventTap` when Accessibility permission is granted.
public final class MediaKeyInterceptor {
    public enum MediaKeyAction {
        case brightnessUp
        case brightnessDown
        case volumeUp
        case volumeDown
        case muteToggle
    }

    public var isBrightnessEnabled: Bool {
        didSet { updateTapState() }
    }
    public var isVolumeEnabled: Bool {
        didSet { updateTapState() }
    }

    public var onAction: ((MediaKeyAction, CGDirectDisplayID) -> Void)?

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    public init(isBrightnessEnabled: Bool = true, isVolumeEnabled: Bool = false) {
        self.isBrightnessEnabled = isBrightnessEnabled
        self.isVolumeEnabled = isVolumeEnabled
    }

    deinit {
        stop()
    }

    public static func hasAccessibilityPermission(prompt: Bool = false) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    public static func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    public var isRunning: Bool {
        eventTap != nil
    }

    public func startIfPermitted() {
        guard isBrightnessEnabled || isVolumeEnabled else {
            stop()
            return
        }
        guard Self.hasAccessibilityPermission(prompt: false) else {
            stop()
            return
        }
        guard eventTap == nil else { return }

        let mask = CGEventMask(1 << 14) // NX_SYSDEFINED
        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, refcon -> Unmanaged<CGEvent>? in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let interceptor = Unmanaged<MediaKeyInterceptor>.fromOpaque(refcon).takeUnretainedValue()
                return interceptor.handleEvent(type: type, event: event)
            },
            userInfo: userInfo
        ) else {
            return
        }

        eventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        runLoopSource = source
        if let source {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    public func stop() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        runLoopSource = nil
        eventTap = nil
    }

    private func updateTapState() {
        if isBrightnessEnabled || isVolumeEnabled {
            startIfPermitted()
        } else {
            stop()
        }
    }

    private func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        guard type.rawValue == 14, // NX_SYSDEFINED
              let nsEvent = NSEvent(cgEvent: event),
              nsEvent.subtype.rawValue == 8 else { // NX_SUBTYPE_AUX_CONTROL_BUTTONS
            return Unmanaged.passUnretained(event)
        }

        let data1 = nsEvent.data1
        let keyCode = Int32((data1 & 0xFFFF0000) >> 16)
        let keyFlags = (data1 & 0x0000FFFF)
        let keyState = (keyFlags & 0xFF00) >> 8
        let isKeyDown = keyState == 0x0A
        let isKeyUp = keyState == 0x0B

        let action: MediaKeyAction?
        switch keyCode {
        case 2: // NX_KEYTYPE_BRIGHTNESS_UP
            action = isBrightnessEnabled ? .brightnessUp : nil
        case 3: // NX_KEYTYPE_BRIGHTNESS_DOWN
            action = isBrightnessEnabled ? .brightnessDown : nil
        case 0: // NX_KEYTYPE_SOUND_UP
            action = isVolumeEnabled ? .volumeUp : nil
        case 1: // NX_KEYTYPE_SOUND_DOWN
            action = isVolumeEnabled ? .volumeDown : nil
        case 7: // NX_KEYTYPE_MUTE
            action = isVolumeEnabled ? .muteToggle : nil
        default:
            action = nil
        }

        guard let action else {
            return Unmanaged.passUnretained(event)
        }

        // Consume both keyDown and keyUp for intercepted keys to prevent leaked system OSD events.
        guard isKeyDown || isKeyUp else {
            return Unmanaged.passUnretained(event)
        }

        if isKeyDown {
            let targetDisplay = Self.displayUnderMouse()
            DispatchQueue.main.async { [weak self] in
                self?.onAction?(action, targetDisplay)
            }
        }
        return nil // Consume handled event
    }

    private static func displayUnderMouse() -> CGDirectDisplayID {
        let mouse = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }),
           let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
            return CGDirectDisplayID(number.uint32Value)
        }
        return CGMainDisplayID()
    }
}
