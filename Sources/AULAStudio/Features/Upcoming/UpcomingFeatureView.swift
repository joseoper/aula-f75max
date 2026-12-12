import AulaDesignSystem
import AulaKit
import SwiftUI

/// Roadmap screen for sections whose engines land in later phases. It's honest
/// about what's planned, which link each feature needs, and how much of the
/// protocol is known today.
struct UpcomingFeatureView: View {
    @Environment(KeyboardStore.self) private var store
    let section: AppSection

    private struct Plan {
        let phase: Int
        let summary: String
        let features: [String]
        let requires: String
        let protocolStatus: String
    }

    private var plan: Plan {
        switch section {
        case .keymap:
            Plan(
                phase: 7,
                summary: String(localized: "Remap any key, layer and knob action, with conflict detection.", bundle: .module),
                features: [String(localized: "Drag-and-drop remapping", bundle: .module), String(localized: "Media keys, app launch, Shortcuts, shell commands", bundle: .module), String(localized: "Knob rotate, press and long-press actions", bundle: .module), String(localized: "Hyper key", bundle: .module)],
                requires: String(localized: "USB-C (on-board), or any link for Mac-side remaps", bundle: .module),
                protocolStatus: String(localized: "The on-board keymap write format isn't documented yet, so it needs capture work. Mac-side remapping works without it.", bundle: .module)
            )
        case .macros:
            Plan(
                phase: 7,
                summary: String(localized: "Record, edit and loop macros on a visual timeline.", bundle: .module),
                features: [String(localized: "Live recording", bundle: .module), String(localized: "Keyboard, mouse and delay steps", bundle: .module), String(localized: "Loops, repeats, hold and release", bundle: .module), String(localized: "Per-app macros", bundle: .module)],
                requires: String(localized: "Any link (macros run on the Mac)", bundle: .module),
                protocolStatus: String(localized: "No firmware protocol needed. Runs in a Mac background agent.", bundle: .module)
            )
        case .profiles:
            Plan(
                phase: 9,
                summary: String(localized: "Unlimited profiles that switch automatically based on the frontmost app.", bundle: .module),
                features: [String(localized: "Work, Gaming, Coding, Figma presets", bundle: .module), String(localized: "Auto-switch by app", bundle: .module), String(localized: "JSON import and export with versioned migrations", bundle: .module), String(localized: "Smart automations (battery, charger, sunset)", bundle: .module)],
                requires: String(localized: "USB-C or 2.4G to apply lighting and settings", bundle: .module),
                protocolStatus: String(localized: "Built on the Phase 5 and Phase 7 engines.", bundle: .module)
            )
        case .firmware:
            Plan(
                phase: 8,
                summary: String(localized: "Check the firmware version and install updates safely.", bundle: .module),
                features: [String(localized: "Version detection", bundle: .module), String(localized: "Download and verify", bundle: .module), String(localized: "Progress and recovery mode", bundle: .module), String(localized: "Rollback", bundle: .module)],
                requires: String(localized: "USB-C", bundle: .module),
                protocolStatus: String(localized: "Blocked: AULA doesn't publish firmware images or an update protocol. A bad flash can brick the keyboard, so this ships only with vendor images and a documented bootloader.", bundle: .module)
            )
        default:
            Plan(phase: 0, summary: "", features: [], requires: "", protocolStatus: "")
        }
    }

    var body: some View {
        let plan = plan
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(String(localized: "Phase \(plan.phase)", bundle: .module))
                        .font(Typography.eyebrow)
                        .textCase(.uppercase)
                        .foregroundStyle(Palette.textTertiary)
                    Text(section.title).font(Typography.largeTitle).foregroundStyle(Palette.textPrimary)
                    Text(plan.summary).font(Typography.body).foregroundStyle(Palette.textSecondary)
                }

                StudioCard(radius: Radius.xl, padding: Spacing.lg) {
                    VStack(alignment: .leading, spacing: Spacing.md) {
                        SectionHeader(String(localized: "Planned", bundle: .module))
                        ForEach(plan.features, id: \.self) { feature in
                            Label(feature, systemImage: "circle.dashed")
                                .font(Typography.body)
                                .foregroundStyle(Palette.textPrimary)
                        }
                    }
                }

                HStack(alignment: .top, spacing: Spacing.md) {
                    StatCard(String(localized: "Requires", bundle: .module), value: plan.requires.components(separatedBy: " (").first ?? plan.requires, detail: plan.requires.contains("(") ? plan.requires : nil, symbol: "cable.connector")
                    StudioCard {
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            Text("Protocol status").font(Typography.label).foregroundStyle(Palette.textSecondary)
                            Text(plan.protocolStatus).font(Typography.body).foregroundStyle(Palette.textPrimary)
                        }
                    }
                }
            }
            .padding(Spacing.xl)
            .pageContainer(.readable)
        }
        .background(Palette.canvas)
    }
}
