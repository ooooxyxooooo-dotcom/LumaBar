import ColorSync
import CoreGraphics
import Foundation

/// Lists and switches ColorSync ICC display profiles per monitor.
public enum ColorProfileController {
    public struct ProfileListing {
        public let profiles: [ColorProfileOption]
        public let activePath: String?
        public let defaultProfileID: String
    }

    public static func listProfiles(for displayID: CGDirectDisplayID) -> ProfileListing {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else {
            return ProfileListing(profiles: [], activePath: nil, defaultProfileID: "1")
        }

        let deviceClass = kColorSyncDisplayDeviceClass.takeUnretainedValue()
        let deviceInfo = ColorSyncDeviceCopyDeviceInfo(deviceClass, uuid)?.takeRetainedValue() as? [String: Any]
        let factory = deviceInfo?["FactoryProfiles"] as? [String: Any]
        let custom = deviceInfo?["CustomProfiles"] as? [String: Any]
        let defaultID = factory?["DeviceDefaultProfileID"] as? String ?? "1"

        var factoryURL: URL?
        if let entry = factory?[defaultID] as? [String: Any],
           let url = entry["DeviceProfileURL"] as? URL {
            factoryURL = url
        }

        let customURL = custom?[defaultID] as? URL
        let activePath = customURL?.path ?? factoryURL?.path

        var byPath: [String: ColorProfileOption] = [:]
        if let factoryURL {
            let label = factoryURL.deletingPathExtension().lastPathComponent
            byPath[factoryURL.path] = ColorProfileOption(
                id: factoryURL.path,
                name: "\(label)（出厂）",
                path: factoryURL.path,
                isFactoryDefault: true
            )
        }

        let collected = enumerateDisplayICCProfiles()
        for item in collected {
            if byPath[item.path] == nil {
                byPath[item.path] = ColorProfileOption(
                    id: item.path,
                    name: item.name,
                    path: item.path,
                    isFactoryDefault: false
                )
            }
        }

        let sorted = byPath.values.sorted { lhs, rhs in
            if lhs.isFactoryDefault != rhs.isFactoryDefault {
                return lhs.isFactoryDefault && !rhs.isFactoryDefault
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        return ProfileListing(
            profiles: sorted,
            activePath: activePath,
            defaultProfileID: defaultID
        )
    }

    /// Assigns a custom ICC profile URL to the display's default mode, or restores factory default when `url == nil`.
    @discardableResult
    public static func setCustomProfile(url: URL?, for displayID: CGDirectDisplayID) -> Bool {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else {
            return false
        }
        let listing = listProfiles(for: displayID)
        let deviceClass = kColorSyncDisplayDeviceClass.takeUnretainedValue()
        let value: Any = url ?? (kCFNull as CFNull)
        let dict = [listing.defaultProfileID: value] as CFDictionary
        return ColorSyncDeviceSetCustomProfiles(deviceClass, uuid, dict)
    }

    private static func enumerateDisplayICCProfiles() -> [(name: String, path: String)] {
        let holder = UnsafeMutablePointer<[(name: String, path: String)]>.allocate(capacity: 1)
        holder.initialize(to: [])
        defer {
            holder.deinitialize(count: 1)
            holder.deallocate()
        }

        ColorSyncIterateInstalledProfiles({ dict, userInfo -> Bool in
            let classKey = kColorSyncProfileClass.takeUnretainedValue() as String
            let descKey = kColorSyncProfileDescription.takeUnretainedValue() as String
            let urlKey = kColorSyncProfileURL.takeUnretainedValue() as String
            guard let info = dict as? [String: Any],
                  let pClass = info[classKey] as? String,
                  pClass == "mntr",
                  let name = info[descKey] as? String,
                  let url = info[urlKey] as? URL,
                  let ptr = userInfo?.assumingMemoryBound(to: [(name: String, path: String)].self) else {
                return true
            }
            ptr.pointee.append((name: name, path: url.path))
            return true
        }, nil, holder, nil)

        return holder.pointee
    }
}
