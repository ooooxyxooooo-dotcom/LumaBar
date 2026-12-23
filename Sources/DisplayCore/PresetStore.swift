import Foundation

public final class PresetStore: ObservableObject {
    @Published public private(set) var presets: [DisplayPreset] = []

    public let storageURL: URL

    public init(storageURL: URL? = nil) {
        if let storageURL {
            self.storageURL = storageURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            self.storageURL = appSupport
                .appendingPathComponent("LumaBar", isDirectory: true)
                .appendingPathComponent("presets.json")
        }
        load()
    }

    public func load() {
        guard FileManager.default.fileExists(atPath: storageURL.path) else {
            presets = []
            return
        }
        do {
            let data = try Data(contentsOf: storageURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            presets = try decoder.decode([DisplayPreset].self, from: data)
        } catch {
            presets = []
        }
    }

    @discardableResult
    public func savePreset(name: String, from displays: [DisplayInfo]) -> DisplayPreset {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? "预设 \(presets.count + 1)" : trimmed
        let entries = displays.compactMap { display -> DisplayPresetEntry? in
            guard display.isOnline, !display.isDisconnectedSoft else { return nil }
            let mode = display.currentMode
            return DisplayPresetEntry(
                displayUUID: display.uuid,
                displayName: display.name,
                width: mode?.width ?? display.nativeWidth,
                height: mode?.height ?? display.nativeHeight,
                isHiDPI: mode?.isHiDPI ?? false,
                refreshRate: mode?.refreshRate ?? 60,
                rotation: display.rotation,
                isMain: display.isMain,
                brightness: display.brightness,
                contrast: display.contrast,
                volume: display.volume,
                dimmingMode: display.dimmingMode,
                softwareColor: display.softwareColor,
                ddcRedGain: display.ddcColorSupported ? display.ddcRedGain : nil,
                ddcGreenGain: display.ddcColorSupported ? display.ddcGreenGain : nil,
                ddcBlueGain: display.ddcColorSupported ? display.ddcBlueGain : nil,
                iccProfilePath: display.activeColorProfilePath
            )
        }
        let preset = DisplayPreset(name: finalName, entries: entries)
        presets.insert(preset, at: 0)
        persist()
        return preset
    }

    public func deletePreset(id: UUID) {
        presets.removeAll { $0.id == id }
        persist()
    }

    private func persist() {
        do {
            let dir = storageURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(presets)
            try data.write(to: storageURL, options: .atomic)
        } catch {
            // Silently ignore write failures in non-critical persistence path.
        }
    }
}
