import Observation
import SwiftUI

enum AppSection: String, CaseIterable, Identifiable, Hashable {
    case dashboard, lighting, display, keymap, macros, profiles, firmware, settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dashboard: String(localized: "Dashboard", bundle: .module)
        case .lighting: String(localized: "Lighting", bundle: .module)
        case .display: String(localized: "Display", bundle: .module)
        case .keymap: String(localized: "Keymap", bundle: .module)
        case .macros: String(localized: "Macros", bundle: .module)
        case .profiles: String(localized: "Profiles", bundle: .module)
        case .firmware: String(localized: "Firmware", bundle: .module)
        case .settings: String(localized: "Settings", bundle: .module)
        }
    }

    var symbol: String {
        switch self {
        case .dashboard: "square.grid.2x2"
        case .lighting: "light.max"
        case .display: "photo.on.rectangle"
        case .keymap: "keyboard"
        case .macros: "record.circle"
        case .profiles: "person.crop.rectangle.stack"
        case .firmware: "cpu"
        case .settings: "gearshape"
        }
    }

    /// ⌘1 through ⌘8
    var shortcut: KeyEquivalent {
        KeyEquivalent(Character(String((AppSection.allCases.firstIndex(of: self) ?? 0) + 1)))
    }
}

/// Navigation state shared by the sidebar, the command palette and menu commands.
@MainActor
@Observable
final class AppRouter {
    var section: AppSection = .dashboard
    var isCommandPaletteOpen = false
    var selectedKeyIDs: Set<String> = []
    var showsKeyTester = false
    /// Notices the user closed. Kept in memory only, so they show again next launch.
    var dismissedNotices: Set<String> = []
}
