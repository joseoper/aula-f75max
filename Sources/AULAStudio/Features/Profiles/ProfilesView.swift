import AulaDesignSystem
import AulaKit
import SwiftUI

/// Profiles: named snapshots of the current lighting, keyboard settings
/// and Display preferences (fit, playback speed, crop, last GIF).
/// Applying one goes through `KeyboardStore`/`KeyboardControl`, exactly like
/// editing the Lighting and Settings screens by hand; the Display part is
/// written via `DisplayPreferences.save()`, which notifies `DisplayView`.
struct ProfilesView: View {
    @Environment(KeyboardStore.self) private var keyboardStore
    @Environment(ToastCenter.self) private var toasts

    @State private var profileStore = ProfileStore()
    @State private var selectedID: UUID?
    @State private var newProfileName = ""
    @State private var draftName = ""
    @State private var isConfirmingDelete = false

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            listPane
                .frame(width: 300)

            Divider()

            detailPane
        }
        .background(Palette.canvas)
        .onAppear { selectFirstIfNeeded() }
        .onChange(of: profileStore.profiles.map(\.id)) { selectFirstIfNeeded() }
        .onChange(of: selectedID) { _, _ in syncDraftName() }
    }

    // MARK: - List

    private var listPane: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text("Profiles").font(Typography.largeTitle).foregroundStyle(Palette.textPrimary)
                Text("Save the current lighting and keyboard settings, then switch between them here.")
                    .font(Typography.body)
                    .foregroundStyle(Palette.textSecondary)
            }

            if let lastError = profileStore.lastError {
                Callout(.danger, title: String(localized: "Profiles", bundle: .module), message: lastError)
            }

            StudioCard(padding: Spacing.md) {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    SectionHeader(String(localized: "Save current", bundle: .module))
                    TextField("Profile name", text: $newProfileName)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(saveCurrentAsProfile)
                    Button("Save Current as Profile", action: saveCurrentAsProfile)
                        .buttonStyle(.studioPrimary)
                        .disabled(newProfileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            if profileStore.profiles.isEmpty {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Label("No profiles yet", systemImage: "person.crop.rectangle.stack")
                        .font(Typography.headline)
                        .foregroundStyle(Palette.textPrimary)
                    Text("Save the current settings above to create your first profile.")
                        .font(Typography.body)
                        .foregroundStyle(Palette.textSecondary)
                }
            } else {
                ScrollView {
                    VStack(spacing: Spacing.xs) {
                        ForEach(profileStore.profiles) { profile in
                            ProfileRow(
                                profile: profile,
                                isSelected: profile.id == selectedID,
                                isCurrent: profileStore.matchesCurrent(profile, store: keyboardStore)
                            ) {
                                selectedID = profile.id
                            }
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(Spacing.lg)
        .background(Palette.surface)
    }

    // MARK: - Detail

    @ViewBuilder
    private var detailPane: some View {
        if let profile = selectedProfile {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    if let reason = keyboardStore.control.unavailableReason {
                        Callout(.info, title: String(localized: "Applying updates the app now, the keyboard over USB-C", bundle: .module), message: reason)
                    }

                    StudioCard(radius: Radius.xl, padding: Spacing.lg) {
                        VStack(alignment: .leading, spacing: Spacing.md) {
                            SectionHeader(profile.isBuiltIn ? String(localized: "Built-in profile", bundle: .module) : String(localized: "Profile", bundle: .module)) {
                                if profileStore.matchesCurrent(profile, store: keyboardStore) {
                                    Label("Current", systemImage: "checkmark.circle.fill")
                                        .font(Typography.caption)
                                        .foregroundStyle(Palette.success)
                                }
                            }

                            VStack(alignment: .leading, spacing: Spacing.xs) {
                                Text("Name").font(Typography.label).foregroundStyle(Palette.textSecondary)
                                HStack(spacing: Spacing.sm) {
                                    TextField("Profile name", text: $draftName)
                                        .textFieldStyle(.roundedBorder)
                                        .onSubmit(commitRename)
                                    Button("Rename", action: commitRename)
                                        .buttonStyle(.studioSecondary)
                                        .disabled(draftName.trimmingCharacters(in: .whitespacesAndNewlines) == profile.name
                                                  || draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                }
                                if profile.isBuiltIn {
                                    Text("Built-in profiles can be renamed, duplicated and applied, but not deleted.")
                                        .font(Typography.caption)
                                        .foregroundStyle(Palette.textTertiary)
                                }
                            }

                            HStack(spacing: Spacing.sm) {
                                Button("Apply", action: applySelected)
                                    .buttonStyle(.studioPrimary)
                                Button("Duplicate", action: duplicateSelected)
                                    .buttonStyle(.studioSecondary)
                                Spacer(minLength: 0)
                                Button("Delete", role: .destructive) { isConfirmingDelete = true }
                                    .buttonStyle(.studioSecondary)
                                    .disabled(profile.isBuiltIn)
                                    .help(profile.isBuiltIn ? String(localized: "Built-in profiles can't be deleted", bundle: .module) : String(localized: "Delete this profile", bundle: .module))
                            }
                        }
                    }

                    snapshotCard(profile)
                }
                .padding(Spacing.xl)
                .pageContainer(.readable)
            }
            .confirmationDialog(
                "Delete “\(profile.name)”?",
                isPresented: $isConfirmingDelete,
                titleVisibility: .visible
            ) {
                Button("Delete", role: .destructive, action: deleteSelected)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This profile will be removed. Your keyboard's current settings won't change.")
            }
        } else {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Label("No profile selected", systemImage: "person.crop.rectangle.stack")
                    .font(Typography.headline)
                    .foregroundStyle(Palette.textPrimary)
                Text("Save the current settings to create a profile, then select it here to apply, duplicate or delete it.")
                    .font(Typography.body)
                    .foregroundStyle(Palette.textSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(Spacing.xl)
        }
    }

    private func snapshotCard(_ profile: KeyboardProfile) -> some View {
        let lighting = profile.lighting
        let settings = profile.keyboardSettings
        return StudioCard(radius: Radius.xl, padding: Spacing.lg) {
            VStack(alignment: .leading, spacing: Spacing.md) {
                SectionHeader(String(localized: "Snapshot", bundle: .module), subtitle: String(localized: "Saved \(profile.updatedAt.formatted(date: .abbreviated, time: .shortened))", bundle: .module))

                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("Lighting").font(Typography.label).foregroundStyle(Palette.textSecondary)
                    PropertyRow(String(localized: "Effect", bundle: .module), value: lighting.mode.title)
                    PropertyRow(String(localized: "Color", bundle: .module), value: lighting.multicolor ? String(localized: "Multicolor palette", bundle: .module) : lighting.color.hexString, monospaced: !lighting.multicolor)
                    PropertyRow(String(localized: "Brightness", bundle: .module), value: String(localized: "\(lighting.brightness) of \(LightingSettings.levelRange.upperBound)", bundle: .module))
                    PropertyRow(String(localized: "Speed", bundle: .module), value: String(localized: "\(lighting.speed) of \(LightingSettings.levelRange.upperBound)", bundle: .module))
                    if lighting.mode.supportsDirection {
                        PropertyRow(String(localized: "Direction", bundle: .module), value: lighting.direction.title)
                    }
                }

                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("Keyboard settings").font(Typography.label).foregroundStyle(Palette.textSecondary)
                    PropertyRow(String(localized: "Response level", bundle: .module), value: String(localized: "\(settings.responseLevel) of \(KeyboardSettings.responseLevels.upperBound)", bundle: .module))
                    PropertyRow(String(localized: "Sleep after", bundle: .module), value: settings.sleepTime.title)
                    PropertyRow(String(localized: "Disabled keys", bundle: .module), value: disabledKeysSummary(settings))
                    PropertyRow(String(localized: "Fn switch (media keys)", bundle: .module), value: settings.fnSwitch ? String(localized: "On", bundle: .module) : String(localized: "Off", bundle: .module))
                }

                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("Display").font(Typography.label).foregroundStyle(Palette.textSecondary)
                    if let display = profile.display {
                        PropertyRow(String(localized: "Sizing", bundle: .module), value: DisplayEncoder.FitMode(rawValue: display.fitModeRaw)?.title ?? display.fitModeRaw)
                        PropertyRow(String(localized: "Playback speed", bundle: .module), value: DisplayEncoder.PlaybackSpeed(rawValue: display.playbackSpeedFactor)?.title ?? String(format: "%.1fx", display.playbackSpeedFactor))
                        PropertyRow(String(localized: "Crop", bundle: .module), value: String(format: "%.1fx · %.2f / %.2f", display.cropZoom, display.cropPanX, display.cropPanY))
                        PropertyRow(String(localized: "GIF", bundle: .module), value: display.lastGIFFileName ?? String(localized: "None", bundle: .module), monospaced: display.lastGIFFileName != nil)
                    } else {
                        PropertyRow(String(localized: "Display", bundle: .module), value: String(localized: "Not included", bundle: .module))
                    }
                }
            }
        }
    }

    private func disabledKeysSummary(_ settings: KeyboardSettings) -> String {
        var names: [String] = []
        if settings.disableWindowsKey { names.append("Windows") }
        if settings.disableAltF4 { names.append("Alt+F4") }
        if settings.disableAltTab { names.append("Alt+Tab") }
        return names.isEmpty ? String(localized: "None", bundle: .module) : names.joined(separator: ", ")
    }

    // MARK: - Actions

    private var selectedProfile: KeyboardProfile? {
        selectedID.flatMap { profileStore.profile(id: $0) }
    }

    private func saveCurrentAsProfile() {
        guard let created = profileStore.create(name: newProfileName, from: keyboardStore) else { return }
        newProfileName = ""
        selectedID = created.id
        toasts.show(Toast(.success, String(localized: "Saved “\(created.name)”", bundle: .module), message: String(localized: "Lighting and keyboard settings captured.", bundle: .module)))
    }

    private func applySelected() {
        guard let profile = selectedProfile else { return }
        profileStore.apply(profile, to: keyboardStore)
        toasts.show(Toast(.success, String(localized: "Applied “\(profile.name)”", bundle: .module)))
    }

    private func duplicateSelected() {
        guard let profile = selectedProfile,
              let copy = profileStore.duplicate(id: profile.id) else { return }
        selectedID = copy.id
        toasts.show(Toast(.success, String(localized: "Duplicated as “\(copy.name)”", bundle: .module)))
    }

    private func deleteSelected() {
        guard let profile = selectedProfile else { return }
        if profileStore.delete(id: profile.id) {
            selectedID = nil
            selectFirstIfNeeded()
            toasts.show(Toast(.success, String(localized: "Deleted “\(profile.name)”", bundle: .module)))
        }
    }

    private func commitRename() {
        guard let profile = selectedProfile else { return }
        if profileStore.rename(id: profile.id, to: draftName) {
            syncDraftName()
        }
    }

    // MARK: - Helpers

    private func selectFirstIfNeeded() {
        guard selectedProfile == nil else { return }
        selectedID = profileStore.profiles.first?.id
    }

    private func syncDraftName() {
        draftName = selectedProfile?.name ?? ""
    }
}

private struct ProfileRow: View {
    @Environment(\.studioAccent) private var accent
    let profile: KeyboardProfile
    let isSelected: Bool
    let isCurrent: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack(spacing: Spacing.xs) {
                    Text(profile.name)
                        .font(Typography.label)
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(1)
                    if profile.isBuiltIn {
                        Text(String(localized: "Built-in", bundle: .module))
                            .font(Typography.caption)
                            .foregroundStyle(Palette.textTertiary)
                            .padding(.horizontal, Spacing.xxs)
                            .padding(.vertical, 1)
                            .background(Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                    }
                    Spacer(minLength: 0)
                    if isCurrent {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Palette.success)
                            .accessibilityLabel(String(localized: "Current settings", bundle: .module))
                    }
                }
                Text(profile.lighting.mode.title)
                    .font(Typography.caption)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Spacing.sm)
            .background(isSelected ? accent.opacity(0.12) : (isHovered ? Palette.surfaceRaised : Palette.surface),
                        in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .strokeBorder(isSelected ? accent : Palette.stroke, lineWidth: isSelected ? 1.5 : 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(Motion.snappy, value: isHovered)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
