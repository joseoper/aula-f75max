import AulaKit
import Foundation

extension Notification.Name {
    /// Posted by `DisplayPreferences.save()` whenever the persisted display
    /// preferences change (including saves that originate outside
    /// `DisplayView`, e.g. applying a profile). The notification's
    /// `userInfo[DisplayPreferences.originUserInfoKey]` carries the saving
    /// origin's `UUID` so a saver can ignore its own echo.
    static let displayPreferencesDidChange = Notification.Name("AULAStudio.displayPreferencesDidChange")
}

/// The Display screen's persisted preferences (fit, playback speed, crop and
/// last GIF), backed by the `UserDefaults` keys/formats `DisplayView` has
/// always used:
///
/// - `display.lastGIFFileName.v1` — library-relative GIF filename (`String`)
/// - `display.fitMode.v1` — `DisplayEncoder.FitMode.rawValue` (`String`)
/// - `display.playbackSpeed.v1` — `DisplayEncoder.PlaybackSpeed.factor` (`Double`)
/// - `display.crop.v1` — JSON-encoded `DisplayEncoder.CropTransform` (`Data`)
struct DisplayPreferences: Equatable, Sendable {
    var fitMode: DisplayEncoder.FitMode
    var playbackSpeed: DisplayEncoder.PlaybackSpeed
    var crop: DisplayEncoder.CropTransform
    var lastGIFFileName: String?

    /// `userInfo` key carrying the `UUID` passed as `save(origin:)`.
    static let originUserInfoKey = "AULAStudio.displayPreferences.origin"

    enum DefaultsKey {
        static let lastGIF = "display.lastGIFFileName.v1"
        static let fitMode = "display.fitMode.v1"
        static let playbackSpeed = "display.playbackSpeed.v1"
        static let crop = "display.crop.v1"
    }

    init(
        fitMode: DisplayEncoder.FitMode,
        playbackSpeed: DisplayEncoder.PlaybackSpeed,
        crop: DisplayEncoder.CropTransform,
        lastGIFFileName: String?
    ) {
        self.fitMode = fitMode
        self.playbackSpeed = playbackSpeed
        self.crop = crop.clamped
        self.lastGIFFileName = lastGIFFileName
    }

    /// Reads the current preferences from `UserDefaults`, applying the same
    /// fallbacks `DisplayView.restoreLastSelection` used: `.fill` fit,
    /// `.normalSpeed` speed and identity crop when a key is missing/invalid.
    static func current(defaults: UserDefaults = .standard) -> DisplayPreferences {
        let fitMode = defaults.string(forKey: DefaultsKey.fitMode)
            .flatMap(DisplayEncoder.FitMode.init(rawValue:)) ?? .fill
        let playbackSpeed = DisplayEncoder.PlaybackSpeed(rawValue: defaults.double(forKey: DefaultsKey.playbackSpeed)) ?? .normalSpeed
        let crop = defaults.data(forKey: DefaultsKey.crop)
            .flatMap { try? JSONDecoder().decode(DisplayEncoder.CropTransform.self, from: $0) }?
            .clamped ?? .identity
        return DisplayPreferences(
            fitMode: fitMode,
            playbackSpeed: playbackSpeed,
            crop: crop,
            lastGIFFileName: defaults.string(forKey: DefaultsKey.lastGIF)
        )
    }

    /// Writes the preferences in the exact formats above and posts
    /// `.displayPreferencesDidChange`. A `nil` `lastGIFFileName` leaves the
    /// stored last-GIF key untouched (the pre-existing `DisplayView`
    /// behaviour: saving other preferences never forgets the last GIF;
    /// `DisplayView.clear()` removes that key explicitly).
    ///
    /// - Parameter origin: token echoed in the notification's `userInfo` so
    ///   the saver (e.g. `DisplayView`) can recognise and ignore its own
    ///   notification. Callers outside `DisplayView` (profile apply) use the
    ///   default fresh token.
    func save(origin: UUID = UUID(), defaults: UserDefaults = .standard) {
        if let lastGIFFileName {
            defaults.set(lastGIFFileName, forKey: DefaultsKey.lastGIF)
        }
        defaults.set(fitMode.rawValue, forKey: DefaultsKey.fitMode)
        defaults.set(playbackSpeed.factor, forKey: DefaultsKey.playbackSpeed)
        if let data = try? JSONEncoder().encode(crop.clamped) {
            defaults.set(data, forKey: DefaultsKey.crop)
        }
        NotificationCenter.default.post(
            name: .displayPreferencesDidChange,
            object: nil,
            userInfo: [Self.originUserInfoKey: origin]
        )
    }
}
