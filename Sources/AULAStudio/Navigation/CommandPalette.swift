import AulaDesignSystem
import AulaKit
import SwiftUI

/// ⌘K: jump anywhere or run any action from the keyboard.
struct CommandPalette: View {
    @Environment(KeyboardStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(ToastCenter.self) private var toasts
    @AppStorage(PreferenceKey.appearance) private var appearance = AppearancePreference.system.rawValue

    @State private var query = ""
    @State private var highlighted = 0
    @FocusState private var isSearchFocused: Bool

    struct Command: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let symbol: String
        let perform: @MainActor () -> Void
    }

    private var commands: [Command] {
        var result: [Command] = AppSection.allCases.map { section in
            Command(id: "nav.\(section.id)", title: section.title, subtitle: String(localized: "Go to · ⌘\(String(section.shortcut.character))", bundle: .module), symbol: section.symbol) {
                router.section = section
            }
        }
        result += LightingMode.allCases.map { mode in
            Command(id: "light.\(mode.id)", title: String(localized: "Lighting: \(mode.title)", bundle: .module), subtitle: String(localized: "Effect", bundle: .module), symbol: mode.symbolName) {
                store.lighting.mode = mode
                toasts.show(Toast(.success, String(localized: "Lighting set to \(mode.title)", bundle: .module)))
            }
        }
        result += AppearancePreference.allCases.map { option in
            Command(id: "appearance.\(option.id)", title: String(localized: "Appearance: \(option.title)", bundle: .module), subtitle: String(localized: "Theme", bundle: .module), symbol: "circle.lefthalf.filled") {
                appearance = option.rawValue
            }
        }
        result += [
            Command(id: "tester", title: router.showsKeyTester ? String(localized: "Hide Key Tester", bundle: .module) : String(localized: "Show Key Tester", bundle: .module), subtitle: String(localized: "Dashboard", bundle: .module), symbol: "keyboard.badge.eye") {
                router.section = .dashboard
                router.showsKeyTester.toggle()
            },
            Command(id: "legends", title: String(localized: "Legends: \(store.legendMode == .mac ? "Windows" : "Mac")", bundle: .module), subtitle: String(localized: "Keyboard", bundle: .module), symbol: "command") {
                store.legendMode = store.legendMode == .mac ? .windows : .mac
            },
            Command(id: "input", title: String(localized: "Allow Input Monitoring", bundle: .module), subtitle: String(localized: "Permissions", bundle: .module), symbol: "hand.raised") {
                store.requestInputMonitoring()
            },
            Command(id: "diagnostics", title: String(localized: "HID Diagnostics", bundle: .module), subtitle: String(localized: "Settings → Developer", bundle: .module), symbol: "stethoscope") {
                router.section = .settings
            },
            Command(id: "clock", title: String(localized: "Sync Keyboard Clock", bundle: .module), subtitle: String(localized: "USB-C", bundle: .module), symbol: "clock.arrow.2.circlepath") {
                guard store.control.supportsClockSync else {
                    toasts.show(Toast(.warning, String(localized: "Connect USB-C to sync the clock", bundle: .module)))
                    return
                }
                Task {
                    await store.control.syncClock()
                    toasts.show(store.control.clockStatus == .done
                        ? Toast(.success, String(localized: "Keyboard clock synced", bundle: .module))
                        : Toast(.error, String(localized: "Clock sync failed", bundle: .module)))
                }
            },
            Command(id: "upload", title: String(localized: "Upload Image to Screen", bundle: .module), subtitle: String(localized: "Display", bundle: .module), symbol: "photo.on.rectangle") {
                router.section = .display
            },
            Command(id: "keyboardSettings", title: String(localized: "Sleep Time & Key Response", bundle: .module), subtitle: String(localized: "Settings → Keyboard", bundle: .module), symbol: "moon.zzz") {
                router.section = .settings
            },
        ]
        return result
    }

    private var filtered: [Command] {
        let terms = query.lowercased().split(separator: " ")
        guard !terms.isEmpty else { return Array(commands.prefix(12)) }
        return commands.filter { command in
            let haystack = "\(command.title) \(command.subtitle)".lowercased()
            return terms.allSatisfy { haystack.contains($0) }
        }
    }

    var body: some View {
        let results = filtered

        VStack(spacing: 0) {
            HStack(spacing: Spacing.sm) {
                Image(systemName: "magnifyingglass").foregroundStyle(Palette.textTertiary)
                TextField("Search commands, effects, sections…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 17))
                    .focused($isSearchFocused)
                    .onSubmit { run(results) }
                Text("esc")
                    .font(Typography.caption)
                    .foregroundStyle(Palette.textTertiary)
                    .padding(.horizontal, Spacing.xs)
                    .padding(.vertical, Spacing.xxxs)
                    .background(Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: Radius.xs))
            }
            .padding(Spacing.md)

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: Spacing.xxxs) {
                        if results.isEmpty {
                            Text("No matches").font(Typography.body).foregroundStyle(Palette.textTertiary).padding(Spacing.xl)
                        }
                        ForEach(Array(results.enumerated()), id: \.element.id) { index, command in
                            row(command, isHighlighted: index == highlighted)
                                .id(index)
                                .onTapGesture {
                                    highlighted = index
                                    run(results)
                                }
                        }
                    }
                    .padding(Spacing.xs)
                }
                .frame(maxHeight: 360)
                .onChange(of: highlighted) { _, index in proxy.scrollTo(index) }
            }
        }
        .frame(width: 560)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Radius.xl, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: Radius.xl, style: .continuous).strokeBorder(Palette.stroke, lineWidth: 1) }
        .elevation(.floating)
        .onAppear {
            query = ""
            highlighted = 0
            isSearchFocused = true
        }
        .onChange(of: query) { highlighted = 0 }
        .onKeyPress(.downArrow) {
            highlighted = min(highlighted + 1, max(results.count - 1, 0))
            return .handled
        }
        .onKeyPress(.upArrow) {
            highlighted = max(highlighted - 1, 0)
            return .handled
        }
        .onKeyPress(.escape) {
            router.isCommandPaletteOpen = false
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Command palette")
    }

    private func row(_ command: Command, isHighlighted: Bool) -> some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: command.symbol)
                .frame(width: 24, height: 24)
                .foregroundStyle(isHighlighted ? Palette.textPrimary : Palette.textSecondary)
            Text(command.title).font(Typography.body).foregroundStyle(Palette.textPrimary)
            Spacer()
            Text(command.subtitle).font(Typography.caption).foregroundStyle(Palette.textTertiary)
        }
        .padding(.horizontal, Spacing.sm)
        .padding(.vertical, Spacing.xs)
        .background(isHighlighted ? Palette.strokeStrong : .clear, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityAddTraits(isHighlighted ? [.isButton, .isSelected] : .isButton)
    }

    private func run(_ results: [Command]) {
        guard results.indices.contains(highlighted) else { return }
        router.isCommandPaletteOpen = false
        results[highlighted].perform()
    }
}
