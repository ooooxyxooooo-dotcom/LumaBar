import CoreGraphics
import Foundation
import IOKit

/// Dynamically resolves private macOS display frameworks via `dlopen`/`dlsym`.
/// All symbols are optional so missing APIs on future macOS versions degrade safely.
public final class PrivateAPIs {
    public static let shared = PrivateAPIs()

    public typealias IOAVServiceCreateFn = @convention(c) (CFAllocator?) -> Unmanaged<CFTypeRef>?
    public typealias IOAVServiceCreateWithServiceFn = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
    public typealias IOAVServiceWriteI2CFn = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn
    public typealias IOAVServiceReadI2CFn = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn

    public typealias DisplayServicesGetBrightnessFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    public typealias DisplayServicesSetBrightnessFn = @convention(c) (CGDirectDisplayID, Float) -> Int32
    public typealias DisplayServicesCanChangeBrightnessFn = @convention(c) (CGDirectDisplayID) -> Bool

    public typealias CoreDisplayCreateInfoDictionaryFn = @convention(c) (CGDirectDisplayID) -> Unmanaged<CFDictionary>?

    public typealias SLSConfigureDisplayEnabledFn = @convention(c) (CGDisplayConfigRef?, CGDirectDisplayID, Bool) -> CGError
    public typealias SLSSetDisplayRotationFn = @convention(c) (CGDirectDisplayID, UInt32) -> Void

    public let ioAVServiceCreate: IOAVServiceCreateFn?
    public let ioAVServiceCreateWithService: IOAVServiceCreateWithServiceFn?
    public let ioAVServiceWriteI2C: IOAVServiceWriteI2CFn?
    public let ioAVServiceReadI2C: IOAVServiceReadI2CFn?

    public let displayServicesGetBrightness: DisplayServicesGetBrightnessFn?
    public let displayServicesSetBrightness: DisplayServicesSetBrightnessFn?
    public let displayServicesCanChangeBrightness: DisplayServicesCanChangeBrightnessFn?

    public let coreDisplayCreateInfoDictionary: CoreDisplayCreateInfoDictionaryFn?

    public let slsConfigureDisplayEnabled: SLSConfigureDisplayEnabledFn?
    public let slsSetDisplayRotation: SLSSetDisplayRotationFn?

    private init() {
        let ioKit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY)
        let displayServices = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
        let coreDisplay = dlopen("/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay", RTLD_LAZY)
        let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)

        ioAVServiceCreate = Self.loadSymbol(ioKit, "IOAVServiceCreate", as: IOAVServiceCreateFn.self)
        ioAVServiceCreateWithService = Self.loadSymbol(ioKit, "IOAVServiceCreateWithService", as: IOAVServiceCreateWithServiceFn.self)
        ioAVServiceWriteI2C = Self.loadSymbol(ioKit, "IOAVServiceWriteI2C", as: IOAVServiceWriteI2CFn.self)
        ioAVServiceReadI2C = Self.loadSymbol(ioKit, "IOAVServiceReadI2C", as: IOAVServiceReadI2CFn.self)

        displayServicesGetBrightness = Self.loadSymbol(displayServices, "DisplayServicesGetBrightness", as: DisplayServicesGetBrightnessFn.self)
        displayServicesSetBrightness = Self.loadSymbol(displayServices, "DisplayServicesSetBrightness", as: DisplayServicesSetBrightnessFn.self)
        displayServicesCanChangeBrightness = Self.loadSymbol(displayServices, "DisplayServicesCanChangeBrightness", as: DisplayServicesCanChangeBrightnessFn.self)

        coreDisplayCreateInfoDictionary = Self.loadSymbol(coreDisplay, "CoreDisplay_DisplayCreateInfoDictionary", as: CoreDisplayCreateInfoDictionaryFn.self)

        slsConfigureDisplayEnabled = Self.loadSymbol(skyLight, "SLSConfigureDisplayEnabled", as: SLSConfigureDisplayEnabledFn.self)
        slsSetDisplayRotation = Self.loadSymbol(skyLight, "SLSSetDisplayRotation", as: SLSSetDisplayRotationFn.self)
    }

    private static func loadSymbol<T>(_ handle: UnsafeMutableRawPointer?, _ name: String, as type: T.Type) -> T? {
        guard let handle, let sym = dlsym(handle, name) else {
            return nil
        }
        return unsafeBitCast(sym, to: type)
    }

    public var hasDDC: Bool {
        ioAVServiceWriteI2C != nil && ioAVServiceReadI2C != nil && (ioAVServiceCreateWithService != nil || ioAVServiceCreate != nil)
    }

    public var hasSoftDisconnect: Bool {
        slsConfigureDisplayEnabled != nil
    }

    public var hasRotation: Bool {
        slsSetDisplayRotation != nil
    }

    public func canChangeBuiltinBrightness(displayID: CGDirectDisplayID) -> Bool {
        guard let fn = displayServicesCanChangeBrightness else { return false }
        return fn(displayID)
    }

    public func getBuiltinBrightness(displayID: CGDirectDisplayID) -> Double? {
        guard let fn = displayServicesGetBrightness else { return nil }
        var value: Float = 0
        guard fn(displayID, &value) == 0 else { return nil }
        return Double(max(0, min(1, value)))
    }

    @discardableResult
    public func setBuiltinBrightness(displayID: CGDirectDisplayID, value: Double) -> Bool {
        guard let fn = displayServicesSetBrightness else { return false }
        let clamped = Float(max(0, min(1, value)))
        return fn(displayID, clamped) == 0
    }

    public func displayInfoDictionary(displayID: CGDirectDisplayID) -> [String: Any]? {
        guard let fn = coreDisplayCreateInfoDictionary,
              let unmanaged = fn(displayID) else {
            return nil
        }
        return unmanaged.takeRetainedValue() as? [String: Any]
    }

    @discardableResult
    public func configureDisplayEnabled(_ config: CGDisplayConfigRef?, displayID: CGDirectDisplayID, enabled: Bool) -> CGError {
        guard let fn = slsConfigureDisplayEnabled else {
            return .cannotComplete
        }
        return fn(config, displayID, enabled)
    }

    @discardableResult
    public func setDisplayRotation(displayID: CGDirectDisplayID, angle: UInt32) -> Bool {
        guard let fn = slsSetDisplayRotation else { return false }
        fn(displayID, angle)
        return true
    }
}
