import AppKit
import AulaDesignSystem
import Combine
import AulaKit
import SwiftUI
import UniformTypeIdentifiers

/// Upload pictures and animated GIFs to the keyboard's 128×128 screen.
struct DisplayView: View {
    @Environment(KeyboardStore.self) private var store
    @Environment(ToastCenter.self) private var toasts

    @State private var fileName: String?
    @State private var sourceData: Data?
    @State private var frames: [DisplayEncoder.Frame] = []
    @State private var sourceFrameCount = 0
    @State private var fit: DisplayEncoder.FitMode = .fill
    @State private var playbackSpeed: DisplayEncoder.PlaybackSpeed = .normalSpeed
    @State private var crop: DisplayEncoder.CropTransform = .identity
    @State private var isImporting = false
    @State private var isDecoding = false
    @State private var decodeError: String?
    @State private var isDropTargeted = false
    // EP1-2 library (BUG-3 restores the last pick from it on appear).
    @State private var library = GifLibraryStore()
    @State private var lastLibraryFileName: String?
    @State private var favoritesOnly = false
    @State private var didRestoreLastSelection = false
    @State private var reencodeTask: Task<Void, Never>?
    // Live drag state for pan & zoom (EP1-3); committed on gesture end.
    @State private var panDragTranslation: CGSize = .zero
    @State private var panDragStart: DisplayEncoder.CropTransform?

    /// Token identifying this view's own `DisplayPreferences.save()` calls,
    /// so `.displayPreferencesDidChange` handler can ignore its own echo.
    @State private var preferencesOrigin = UUID()

    /// Measured on the F75 Max: about 145 ms per 4096-byte chunk over USB-C.
    private static let secondsPerChunk = 0.145

    var body: some View {
        let control = store.control

        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Display").font(Typography.largeTitle).foregroundStyle(Palette.textPrimary)
                    Text("Put a picture or animated GIF on your keyboard's screen.")
                        .font(Typography.body)
                        .foregroundStyle(Palette.textSecondary)
                }

                if let reason = control.displayUnavailableReason {
                    Callout(.info, title: String(localized: "Connect USB-C to upload", bundle: .module), message: reason)
                }

                HStack(alignment: .top, spacing: Spacing.xl) {
                    preview
                    details(control: control)
                }

                libraryPanel

                widgetsPanel(control: control)
            }
            .padding(Spacing.xl)
            .pageContainer(.regular)
        }
        .background(Palette.canvas)
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.gif, .png, .jpeg, .heic, .webP, .bmp, .tiff, .image]) { result in
            if case .success(let url) = result { load(url) }
        }
        .onChange(of: fit) {
            persistDisplayDefaults()
            reencode()
        }
        .onChange(of: playbackSpeed) {
            persistDisplayDefaults()
            reencode()
        }
        .onChange(of: crop.zoom) { scheduleReencode() }
        .onAppear { restoreLastSelection() }
        .onReceive(NotificationCenter.default.publisher(for: .displayPreferencesDidChange)) { notification in
            handleExternalDisplayPreferences(notification)
        }
    }

    // MARK: Preview

    private var preview: some View {
        VStack(spacing: Spacing.sm) {
            ZStack {
                RoundedRectangle(cornerRadius: Radius.xl, style: .continuous)
                    .fill(Color.black)
                if frames.isEmpty {
                    VStack(spacing: Spacing.sm) {
                        Image(systemName: isDecoding ? "hourglass" : "photo.badge.plus")
                            .font(.system(size: 36, weight: .light))
                        Text(isDecoding ? "Preparing…" : "Drop an image or GIF here")
                            .font(Typography.label)
                    }
                    .foregroundStyle(.white.opacity(0.6))
                } else {
                    AnimatedFramesView(frames: frames)
                        .frame(width: 384, height: 384)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                        .offset(panDragTranslation)
                }
            }
            .frame(width: 416, height: 416)
            .overlay {
                RoundedRectangle(cornerRadius: Radius.xl, style: .continuous)
                    .strokeBorder(isDropTargeted ? store.studioAccent : Palette.strokeStrong, lineWidth: isDropTargeted ? 3 : 1)
            }
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first else { return false }
                load(url)
                return true
            } isTargeted: { isDropTargeted = $0 }
            .accessibilityLabel(frames.isEmpty ? String(localized: "Screen preview, empty", bundle: .module) : String(localized: "Screen preview, \(frames.count) frames", bundle: .module))
            .gesture(panGesture)

            Text("Actual size on the keyboard: 128 × 128 pixels")
                .font(Typography.caption)
                .foregroundStyle(Palette.textTertiary)
        }
    }

    // MARK: Details

    private func details(control: KeyboardControl) -> some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            StudioCard(padding: Spacing.lg) {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    SectionHeader(String(localized: "Image", bundle: .module), subtitle: fileName ?? String(localized: "PNG, JPEG, GIF, HEIC, WebP, BMP or TIFF", bundle: .module))
                    HStack(spacing: Spacing.xs) {
                        Button(frames.isEmpty ? "Choose File…" : "Choose Another…") { isImporting = true }
                            .buttonStyle(.studioSecondary)
                            .disabled(control.isUploading)
                        if !frames.isEmpty {
                            Button("Clear") { clear() }
                                .buttonStyle(.studioSecondary)
                                .disabled(control.isUploading)
                        }
                    }
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text("Sizing").font(Typography.label).foregroundStyle(Palette.textSecondary)
                        StudioSegmentedControl(DisplayEncoder.FitMode.allCases, selection: $fit) { Text($0.title) }
                            .disabled(control.isUploading)
                    }
                    cropControls
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text("Playback speed").font(Typography.label).foregroundStyle(Palette.textSecondary)
                        StudioSegmentedControl(DisplayEncoder.PlaybackSpeed.allCases, selection: $playbackSpeed) { Text($0.title) }
                            .disabled(control.isUploading)
                        Text("Delays under 30 ms are normalized to the 30 ms hardware minimum.")
                            .font(Typography.caption)
                            .foregroundStyle(Palette.textTertiary)
                    }
                    if let decodeError {
                        Callout(.danger, title: String(localized: "Couldn't open this file", bundle: .module), message: decodeError)
                    }
                    if !frames.isEmpty {
                        VStack(spacing: Spacing.xs) {
                            PropertyRow(String(localized: "Frames", bundle: .module), value: frameSummary)
                            PropertyRow(String(localized: "Length", bundle: .module), value: String(format: "%.1f s", Double(frames.map(\.delayMilliseconds).reduce(0, +)) / 1000))
                            PropertyRow(String(localized: "Upload time", bundle: .module), value: uploadEstimate)
                        }
                    }
                }
            }

            StudioCard(padding: Spacing.lg) {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    SectionHeader(String(localized: "Upload", bundle: .module))
                    if let upload = control.upload {
                        ProgressView(value: upload.fraction)
                        HStack {
                            Text(String(localized: "\(Int(upload.fraction * 100))% · \(upload.sent) of \(upload.total) parts", bundle: .module))
                            Spacer()
                            if let remaining = upload.remaining {
                                Text(String(localized: "About \(Self.format(seconds: remaining)) left", bundle: .module))
                            }
                        }
                        .font(Typography.caption)
                        .foregroundStyle(Palette.textSecondary)
                        Text("Keep the cable connected until the upload finishes.")
                            .font(Typography.caption)
                            .foregroundStyle(Palette.textTertiary)
                    } else {
                        Button {
                            Task { await upload() }
                        } label: {
                            Label("Upload to Keyboard", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.studioPrimary)
                        .disabled(frames.isEmpty || control.displayUnavailableReason != nil || isDecoding)

                        switch control.uploadStatus {
                        case .done:
                            Callout(.success, title: String(localized: "On your keyboard", bundle: .module), message: String(localized: "The keyboard confirmed every part of the upload.", bundle: .module))
                        case .failed(let message):
                            Callout(.danger, title: String(localized: "Upload didn't finish", bundle: .module), message: message)
                        default:
                            EmptyView()
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Pan & zoom (EP1-3)

    @ViewBuilder
    private var cropControls: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            StudioSlider(
                String(localized: "Zoom", bundle: .module),
                value: Binding(
                    get: { crop.zoom },
                    set: { crop = crop.with(zoom: $0) }
                ),
                in: DisplayEncoder.CropTransform.zoomRange,
                format: { String(format: "%.1fx", $0) }
            )
            .disabled(frames.isEmpty || fit == .stretch)
            HStack(spacing: Spacing.xs) {
                Text("Pan: drag the preview")
                    .font(Typography.caption)
                    .foregroundStyle(Palette.textTertiary)
                Spacer()
                if !crop.isIdentity {
                    Text(String(format: "%.2f / %.2f", crop.panX, crop.panY))
                        .font(Typography.caption.monospacedDigit())
                        .foregroundStyle(Palette.textTertiary)
                    Button("Reset crop") {
                        crop = .identity
                        persistDisplayDefaults()
                        reencode()
                    }
                    .buttonStyle(.studioSecondary)
                    .controlSize(.small)
                    .disabled(store.control.isUploading)
                }
            }
            if fit == .stretch {
                Text("Crop is ignored while Stretch is selected.")
                    .font(Typography.caption)
                    .foregroundStyle(Palette.textTertiary)
            }
        }
    }

    private var panGesture: some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                guard !frames.isEmpty, fit != .stretch else { return }
                if panDragStart == nil { panDragStart = crop }
                panDragTranslation = value.translation
            }
            .onEnded { value in
                guard let start = panDragStart, !frames.isEmpty, fit != .stretch else {
                    panDragTranslation = .zero
                    panDragStart = nil
                    return
                }
                // Half the 384pt preview == pan 1.0, matching the preview scale.
                crop = start.with(
                    panX: start.panX + Double(value.translation.width) / 192,
                    panY: start.panY + Double(value.translation.height) / 192
                )
                panDragTranslation = .zero
                panDragStart = nil
                persistDisplayDefaults()
                reencode()
            }
    }

    // MARK: System widget & watchfaces (EP4)

    private func widgetsPanel(control: KeyboardControl) -> some View {
        WidgetsPanel(
            batteryPercent: store.displayedBatteryLevel.map(Double.init),
            isDemo: store.isDemo,
            isAvailable: control.displayUnavailableReason == nil,
            isUploading: control.isUploading,
            unavailableReason: control.displayUnavailableReason,
            onSend: { framesToSend, label in await upload(framesToSend, label: label) }
        )
    }

    // MARK: GIF library (EP1-2)

    private var libraryPanel: some View {
        StudioCard(padding: Spacing.lg) {
            VStack(alignment: .leading, spacing: Spacing.md) {
                SectionHeader(String(localized: "My GIFs", bundle: .module), subtitle: String(localized: "Imported images and GIFs, stored on this Mac", bundle: .module)) {
                    HStack(spacing: Spacing.xs) {
                        Button(favoritesOnly ? "Show all" : "Favourites only") {
                            favoritesOnly.toggle()
                        }
                        .buttonStyle(.studioSecondary)
                        .controlSize(.small)
                        Button("Upload…") { isImporting = true }
                            .buttonStyle(.studioSecondary)
                            .controlSize(.small)
                    }
                }
                let visible = library.sortedItems.filter { !favoritesOnly || $0.isFavorite }
                if visible.isEmpty {
                    Text(library.items.isEmpty
                        ? "No GIFs yet. Upload one and it will be kept here."
                        : "No favourites yet. Tap a star to favourite a GIF.")
                        .font(Typography.body)
                        .foregroundStyle(Palette.textSecondary)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: Spacing.sm)], spacing: Spacing.sm) {
                        ForEach(visible) { item in
                            libraryItem(item)
                        }
                    }
                }
            }
        }
    }

    private func libraryItem(_ item: GifLibraryStore.Item) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            ZStack(alignment: .topTrailing) {
                thumbnail(for: item)
                    .frame(maxWidth: .infinity)
                    .frame(height: 72)
                    .background(Color.black, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                Button {
                    library.toggleFavorite(id: item.id)
                } label: {
                    Image(systemName: item.isFavorite ? "star.fill" : "star")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(item.isFavorite ? Color.yellow : Color.white.opacity(0.85))
                        .padding(6)
                        .background(Color.black.opacity(0.45), in: Circle())
                }
                .buttonStyle(.plain)
                .help(item.isFavorite ? String(localized: "Remove favourite", bundle: .module) : String(localized: "Favourite", bundle: .module))
                .accessibilityLabel(item.isFavorite ? String(localized: "Remove favourite", bundle: .module) : String(localized: "Favourite", bundle: .module))
                .padding(4)
            }
            .contentShape(Rectangle())
            .onTapGesture { load(item) }
            Text(item.displayName)
                .font(Typography.caption)
                .foregroundStyle(Palette.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .overlay {
            if item.fileName == lastLibraryFileName {
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .strokeBorder(store.studioAccent, lineWidth: 2)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(item.isFavorite ? String(localized: "\(item.displayName), favourite", bundle: .module) : item.displayName)
    }

    @ViewBuilder
    private func thumbnail(for item: GifLibraryStore.Item) -> some View {
        if let data = library.thumbnailData(for: item), let image = NSImage(data: data) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.medium)
                .scaledToFit()
        } else {
            Image(systemName: "photo")
                .font(.system(size: 20, weight: .light))
                .foregroundStyle(.white.opacity(0.6))
        }
    }

    private var frameSummary: String {
        if sourceFrameCount > DisplayEncoder.maxFrames {
            return String(localized: "\(frames.count) (sampled from \(sourceFrameCount))", bundle: .module)
        }
        return "\(frames.count)"
    }

    private var uploadEstimate: String {
        let bytes = DisplayEncoder.headerLength + frames.count * DisplayEncoder.bytesPerFrame
        let chunks = (bytes + DisplayEncoder.chunkLength - 1) / DisplayEncoder.chunkLength
        return String(localized: "About \(Self.format(seconds: Double(chunks) * Self.secondsPerChunk))", bundle: .module)
    }

    private static func format(seconds: Double) -> String {
        seconds < 60 ? String(localized: "\(max(1, Int(seconds.rounded()))) s", bundle: .module) : String(localized: "\(Int(seconds) / 60) min \(Int(seconds) % 60) s", bundle: .module)
    }

    // MARK: Actions

    private func load(_ url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            // Keep a copy in the library (EP1-2); fall back to the raw data
            // if the copy fails so the upload flow still works.
            if let item = try? library.importItem(originalName: url.lastPathComponent, data: data) {
                lastLibraryFileName = item.fileName
            } else {
                lastLibraryFileName = nil
            }
            sourceData = data
            fileName = url.lastPathComponent
            store.control.clearUploadStatus()
            persistDisplayDefaults()
            reencode()
        } catch {
            decodeError = error.localizedDescription
        }
    }

    private func load(_ item: GifLibraryStore.Item) {
        guard let data = library.data(for: item) else {
            decodeError = String(localized: "That file is no longer in your library.", bundle: .module)
            return
        }
        library.markUsed(id: item.id)
        lastLibraryFileName = item.fileName
        sourceData = data
        fileName = item.displayName
        store.control.clearUploadStatus()
        persistDisplayDefaults()
        reencode()
    }

    /// Debounced re-encode for continuous controls (zoom slider drags).
    private func scheduleReencode() {
        reencodeTask?.cancel()
        reencodeTask = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            persistDisplayDefaults()
            reencode()
        }
    }

    private func reencode() {
        guard let data = sourceData else { return }
        let fit = fit
        let playbackSpeed = playbackSpeed
        let crop = crop.clamped
        isDecoding = true
        decodeError = nil
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<([DisplayEncoder.Frame], Int), Error> in
                Result {
                    let count = CGImageSourceCreateWithData(data as CFData, nil).map(CGImageSourceGetCount) ?? 0
                    return (try DisplayEncoder.frames(from: data, fit: fit, playbackSpeed: playbackSpeed, crop: crop), count)
                }
            }.value
            isDecoding = false
            switch result {
            case .success(let (decoded, count)):
                frames = decoded
                sourceFrameCount = count
            case .failure(let error):
                frames = []
                decodeError = error.localizedDescription
            }
        }
    }

    private func clear() {
        sourceData = nil
        frames = []
        fileName = nil
        decodeError = nil
        lastLibraryFileName = nil
        UserDefaults.standard.removeObject(forKey: DisplayPreferences.DefaultsKey.lastGIF)
        store.control.clearUploadStatus()
    }

    // MARK: Persistence (BUG-3)

    /// Persists via `DisplayPreferences` (same keys/formats as before),
    /// tagged with this view's origin token so the
    /// `.displayPreferencesDidChange` handler ignores the echo.
    private func persistDisplayDefaults() {
        DisplayPreferences(
            fitMode: fit,
            playbackSpeed: playbackSpeed,
            crop: crop,
            lastGIFFileName: lastLibraryFileName
        ).save(origin: preferencesOrigin)
    }

    private func restoreLastSelection() {
        guard !didRestoreLastSelection else { return }
        didRestoreLastSelection = true
        let preferences = DisplayPreferences.current()
        fit = preferences.fitMode
        playbackSpeed = preferences.playbackSpeed
        crop = preferences.crop
        guard let last = preferences.lastGIFFileName,
              let item = library.item(forFileName: last),
              let data = library.data(for: item) else { return }
        library.markUsed(id: item.id)
        lastLibraryFileName = item.fileName
        sourceData = data
        fileName = item.displayName
        reencode()
    }

    /// Reloads preferences saved elsewhere (e.g. applying a profile writes
    /// them via `ProfileStore.apply`). Loop guard: our own saves carry
    /// `preferencesOrigin` and are ignored here; this handler never saves
    /// itself — the `onChange` handlers re-persist any state change with our
    /// origin token, whose echo is then ignored, so the cycle terminates.
    /// A save carrying identical values is also a no-op.
    private func handleExternalDisplayPreferences(_ notification: Notification) {
        if let origin = notification.userInfo?[DisplayPreferences.originUserInfoKey] as? UUID,
           origin == preferencesOrigin { return }
        let preferences = DisplayPreferences.current()
        let gifChanged = preferences.lastGIFFileName != nil && preferences.lastGIFFileName != lastLibraryFileName
        guard preferences.fitMode != fit || preferences.playbackSpeed != playbackSpeed || preferences.crop != crop.clamped || gifChanged else { return }
        fit = preferences.fitMode
        playbackSpeed = preferences.playbackSpeed
        crop = preferences.crop
        if gifChanged, let last = preferences.lastGIFFileName,
           let item = library.item(forFileName: last),
           let data = library.data(for: item) {
            library.markUsed(id: item.id)
            lastLibraryFileName = item.fileName
            sourceData = data
            fileName = item.displayName
        }
        reencode()
    }

    private func upload() async {
        await upload(frames, label: fileName)
    }

    /// Shared upload path: GIFs and EP4 widgets/watchfaces both go through
    /// `KeyboardControl.uploadScreen` (which encodes via
    /// `DisplayEncoder.stream(for:)`), so progress/status/toasts match.
    private func upload(_ framesToUpload: [DisplayEncoder.Frame], label: String?) async {
        let success = await store.control.uploadScreen(framesToUpload)
        toasts.show(success
            ? Toast(.success, String(localized: "Screen updated", bundle: .module), message: label)
            : Toast(.error, String(localized: "Upload didn't finish", bundle: .module)))
    }
}

/// Plays fitted frames at their own delays, with crisp pixel scaling.
private struct AnimatedFramesView: View {
    let frames: [DisplayEncoder.Frame]

    var body: some View {
        let total = max(1, frames.reduce(0) { $0 + max($1.delayMilliseconds, 30) })
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: frames.count < 2)) { timeline in
            let elapsed = Int(timeline.date.timeIntervalSinceReferenceDate * 1000) % total
            Image(decorative: frame(at: elapsed), scale: 1)
                .resizable()
                .interpolation(.none)
        }
    }

    private func frame(at millisecond: Int) -> CGImage {
        var remaining = millisecond
        for frame in frames {
            remaining -= max(frame.delayMilliseconds, 30)
            if remaining < 0 { return frame.image }
        }
        return frames[0].image
    }
}
