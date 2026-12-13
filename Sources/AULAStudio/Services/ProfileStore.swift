import AulaKit
import Foundation
import Observation

/// The Display-screen portion of a profile snapshot: fit mode, playback
/// speed, crop transform and the last GIF's library filename. Stored as
/// plain scalars so `profiles.json` stays decoupled from `DisplayEncoder`.
struct DisplayProfileSnapshot: Codable, Hashable, Sendable {
    var fitModeRaw: String
    var playbackSpeedFactor: Double
    var cropZoom: Double
    var cropPanX: Double
    var cropPanY: Double
    var lastGIFFileName: String?

    init(
        fitModeRaw: String,
        playbackSpeedFactor: Double,
        cropZoom: Double,
        cropPanX: Double,
        cropPanY: Double,
        lastGIFFileName: String?
    ) {
        self.fitModeRaw = fitModeRaw
        self.playbackSpeedFactor = playbackSpeedFactor
        self.cropZoom = cropZoom
        self.cropPanX = cropPanX
        self.cropPanY = cropPanY
        self.lastGIFFileName = lastGIFFileName
    }

    init(_ preferences: DisplayPreferences) {
        let crop = preferences.crop.clamped
        self.init(
            fitModeRaw: preferences.fitMode.rawValue,
            playbackSpeedFactor: preferences.playbackSpeed.factor,
            cropZoom: crop.zoom,
            cropPanX: crop.panX,
            cropPanY: crop.panY,
            lastGIFFileName: preferences.lastGIFFileName
        )
    }

    /// The live preferences this snapshot applies, with the same fallbacks
    /// as `DisplayPreferences.current()` for unrecognised raw values.
    func preferences() -> DisplayPreferences {
        DisplayPreferences(
            fitMode: DisplayEncoder.FitMode(rawValue: fitModeRaw) ?? .fill,
            playbackSpeed: DisplayEncoder.PlaybackSpeed(rawValue: playbackSpeedFactor) ?? .normalSpeed,
            crop: DisplayEncoder.CropTransform(zoom: cropZoom, panX: cropPanX, panY: cropPanY),
            lastGIFFileName: lastGIFFileName
        )
    }
}

/// One named snapshot of the keyboard's lighting, device settings and
/// Display preferences.
struct KeyboardProfile: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    /// Seeded factory profiles ("Default", "Gaming"). They can be renamed,
    /// duplicated and applied, but never deleted.
    var isBuiltIn: Bool
    var createdAt: Date
    var updatedAt: Date
    var lighting: LightingSettings
    var keyboardSettings: KeyboardSettings
    /// Display preferences snapshot. Optional so profiles saved before
    /// display state was captured (and the built-ins) still decode; `nil`
    /// means applying the profile leaves the Display screen untouched.
    var display: DisplayProfileSnapshot?

    init(
        id: UUID = UUID(),
        name: String,
        isBuiltIn: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        lighting: LightingSettings,
        keyboardSettings: KeyboardSettings,
        display: DisplayProfileSnapshot? = nil
    ) {
        self.id = id
        self.name = name
        self.isBuiltIn = isBuiltIn
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.lighting = lighting
        self.keyboardSettings = keyboardSettings
        self.display = display
    }
}

/// Owns the user's profiles and persists them as JSON in
/// `Application Support/AULAStudio/profiles.json`.
///
/// Deliberately decoupled from `KeyboardStore` at init time (the store is
/// passed to each operation) so the view can own a `ProfileStore` directly
/// without needing an environment-injection change.
@MainActor
@Observable
final class ProfileStore {
    private(set) var profiles: [KeyboardProfile] = []
    /// Last persistence failure, shown by the view instead of failing silently.
    private(set) var lastError: String?

    private let fileURL: URL

    init(fileURL: URL = ProfileStore.defaultFileURL()) {
        self.fileURL = fileURL
        load()
    }

    static func defaultFileURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("AULAStudio", isDirectory: true)
            .appendingPathComponent("profiles.json")
    }

    // MARK: - Snapshot / apply

    /// The current lighting + keyboard settings + Display preferences, as a
    /// profile snapshot.
    func snapshot(from store: KeyboardStore) -> (lighting: LightingSettings, keyboardSettings: KeyboardSettings, display: DisplayProfileSnapshot) {
        (store.lighting, store.control.settings, DisplayProfileSnapshot(DisplayPreferences.current()))
    }

    /// Whether `profile` exactly matches what the keyboard is set to right
    /// now. The Display snapshot is compared too when the profile has one.
    func matchesCurrent(_ profile: KeyboardProfile, store: KeyboardStore) -> Bool {
        guard profile.lighting == store.lighting && profile.keyboardSettings == store.control.settings else { return false }
        guard let display = profile.display else { return true }
        return display == DisplayProfileSnapshot(DisplayPreferences.current())
    }

    /// Applies a profile through the same paths the Lighting/Settings screens
    /// use: `KeyboardStore.lighting` (persists + `KeyboardControl.applyLighting`)
    /// and `KeyboardControl.settings` (persists + queues the settings write).
    /// A captured Display snapshot is written through `DisplayPreferences.save()`
    /// last, which posts `.displayPreferencesDidChange` so a live `DisplayView`
    /// reloads and re-encodes.
    func apply(_ profile: KeyboardProfile, to store: KeyboardStore) {
        store.lighting = profile.lighting
        store.control.settings = profile.keyboardSettings
        if let display = profile.display {
            display.preferences().save()
        }
    }

    // MARK: - CRUD

    /// Creates a profile from the keyboard's current settings.
    @discardableResult
    func create(name: String, from store: KeyboardStore) -> KeyboardProfile? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let snap = snapshot(from: store)
        let profile = KeyboardProfile(
            name: uniqueName(trimmed),
            lighting: snap.lighting,
            keyboardSettings: snap.keyboardSettings,
            display: snap.display
        )
        profiles.append(profile)
        persist()
        return profile
    }

    @discardableResult
    func rename(id: UUID, to newName: String) -> Bool {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = profiles.firstIndex(where: { $0.id == id }),
              profiles[index].name != trimmed else { return false }
        profiles[index].name = uniqueName(trimmed, excluding: id)
        profiles[index].updatedAt = Date()
        persist()
        return true
    }

    /// Duplicates a profile. The copy is never built-in, so it can be deleted
    /// even when the original cannot.
    @discardableResult
    func duplicate(id: UUID) -> KeyboardProfile? {
        guard let source = profiles.first(where: { $0.id == id }) else { return nil }
        let copy = KeyboardProfile(
            name: uniqueName(String(localized: "\(source.name) Copy", bundle: .module)),
            isBuiltIn: false,
            lighting: source.lighting,
            keyboardSettings: source.keyboardSettings,
            display: source.display
        )
        profiles.append(copy)
        persist()
        return copy
    }

    /// Deletes a profile. Built-ins are not deletable.
    @discardableResult
    func delete(id: UUID) -> Bool {
        guard let index = profiles.firstIndex(where: { $0.id == id }),
              !profiles[index].isBuiltIn else { return false }
        profiles.remove(at: index)
        persist()
        return true
    }

    func profile(id: UUID) -> KeyboardProfile? {
        profiles.first { $0.id == id }
    }

    // MARK: - Persistence

    private func load() {
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([KeyboardProfile].self, from: data),
           !decoded.isEmpty {
            profiles = decoded
            return
        }
        // First launch (or an unreadable/empty file): seed the built-ins.
        profiles = Self.builtIns()
        persist()
    }

    private func persist() {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(profiles)
            try data.write(to: fileURL, options: .atomic)
            lastError = nil
        } catch {
            lastError = String(localized: "Profiles couldn't be saved: \(error.localizedDescription)", bundle: .module)
        }
    }

    private func uniqueName(_ base: String, excluding excludedID: UUID? = nil) -> String {
        let taken = Set(profiles.filter { $0.id != excludedID }.map(\.name))
        guard taken.contains(base) else { return base }
        var counter = 2
        while taken.contains("\(base) \(counter)") { counter += 1 }
        return "\(base) \(counter)"
    }

    /// Factory built-ins. These are fixed snapshots authored here, not a read
    /// of the connected keyboard (the firmware can't report settings back).
    static func builtIns(now: Date = Date()) -> [KeyboardProfile] {
        [
            KeyboardProfile(
                name: "Default",
                isBuiltIn: true,
                createdAt: now,
                updatedAt: now,
                lighting: LightingSettings(),
                keyboardSettings: KeyboardSettings()
            ),
            KeyboardProfile(
                name: "Gaming",
                isBuiltIn: true,
                createdAt: now,
                updatedAt: now,
                lighting: LightingSettings(
                    mode: .breathing,
                    color: LEDColor(rgb: 0xFF2D55),
                    brightness: 5,
                    speed: 4,
                    direction: .right,
                    multicolor: false
                ),
                keyboardSettings: KeyboardSettings(
                    responseLevel: 1,
                    sleepTime: .never,
                    disableWindowsKey: true,
                    disableAltF4: false,
                    disableAltTab: true,
                    fnSwitch: false
                )
            ),
        ]
    }
}
