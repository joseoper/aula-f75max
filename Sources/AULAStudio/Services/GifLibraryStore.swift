import CoreGraphics
import Foundation
import ImageIO
import Observation

/// User's imported pictures/GIFs (EP1-2), persisted under
/// `Application Support/AULAStudio/GifLibrary/`:
///
/// - one copied file per import (`originalName` kept for display),
/// - a PNG thumbnail of the first frame per import (when decodable),
/// - a `library.json` metadata file (favourite flag, dates).
///
/// `@Observable` like `KeyboardStore`; `DisplayView` owns one as `@State`
/// (AppEnvironment injection is outside this task's edit surface).
@MainActor
@Observable
final class GifLibraryStore {
    struct Item: Identifiable, Codable, Equatable, Sendable {
        let id: UUID
        /// Filename inside the library directory (relative, collision-free).
        var fileName: String
        /// Name the user picked it under, for display.
        var originalName: String
        var thumbnailFileName: String?
        var isFavorite: Bool
        var addedAt: Date
        var lastUsedAt: Date?

        var displayName: String { originalName.isEmpty ? fileName : originalName }
    }

    private(set) var items: [Item] = []

    /// Favourites first, then most recently used, then newest added.
    var sortedItems: [Item] {
        items.sorted { lhs, rhs in
            if lhs.isFavorite != rhs.isFavorite { return lhs.isFavorite }
            let lhsUsed = lhs.lastUsedAt ?? lhs.addedAt
            let rhsUsed = rhs.lastUsedAt ?? rhs.addedAt
            if lhsUsed != rhsUsed { return lhsUsed > rhsUsed }
            return lhs.addedAt > rhs.addedAt
        }
    }

    let directory: URL

    private var metadataURL: URL { directory.appendingPathComponent("library.json") }

    init(directory: URL? = nil) {
        self.directory = directory ?? Self.defaultDirectory()
        try? FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
        load()
    }

    static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("AULAStudio", isDirectory: true)
            .appendingPathComponent("GifLibrary", isDirectory: true)
    }

    // MARK: Import / access

    /// Copies `data` into the library, writes a thumbnail, records metadata
    /// and returns the new item. Throws if the copy cannot be written.
    @discardableResult
    func importItem(originalName: String, data: Data) throws -> Item {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let id = UUID()
        let ext = (originalName as NSString).pathExtension.isEmpty ? "bin" : (originalName as NSString).pathExtension
        let fileName = "\(id.uuidString).\(ext)"
        try data.write(to: url(forFileName: fileName), options: .atomic)
        var thumbnailFileName: String?
        if let thumbnail = Self.makeThumbnailPNG(from: data) {
            let name = "\(id.uuidString)-thumb.png"
            if (try? thumbnail.write(to: url(forFileName: name), options: .atomic)) != nil {
                thumbnailFileName = name
            }
        }
        let item = Item(
            id: id,
            fileName: fileName,
            originalName: originalName,
            thumbnailFileName: thumbnailFileName,
            isFavorite: false,
            addedAt: Date(),
            lastUsedAt: Date()
        )
        items.append(item)
        persist()
        return item
    }

    func data(for item: Item) -> Data? {
        try? Data(contentsOf: url(forFileName: item.fileName))
    }

    func thumbnailData(for item: Item) -> Data? {
        guard let name = item.thumbnailFileName else { return nil }
        return try? Data(contentsOf: url(forFileName: name))
    }

    func item(forFileName fileName: String) -> Item? {
        items.first { $0.fileName == fileName }
    }

    // MARK: Mutations

    func markUsed(id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].lastUsedAt = Date()
        persist()
    }

    func setFavorite(_ isFavorite: Bool, id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].isFavorite = isFavorite
        persist()
    }

    func toggleFavorite(id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].isFavorite.toggle()
        persist()
    }

    func remove(id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let item = items.remove(at: index)
        try? FileManager.default.removeItem(at: url(forFileName: item.fileName))
        if let thumb = item.thumbnailFileName {
            try? FileManager.default.removeItem(at: url(forFileName: thumb))
        }
        persist()
    }

    // MARK: Persistence

    private func url(forFileName fileName: String) -> URL {
        directory.appendingPathComponent(fileName)
    }

    private func load() {
        guard let data = try? Data(contentsOf: metadataURL),
              let decoded = try? JSONDecoder().decode([Item].self, from: data) else { return }
        // Drop entries whose copied file vanished (manual cleanup).
        items = decoded.filter { FileManager.default.fileExists(atPath: url(forFileName: $0.fileName).path) }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: metadataURL, options: .atomic)
    }

    // MARK: Thumbnails

    /// First frame scaled to fit 128x128, as PNG data. `nil` if undecodable.
    static func makeThumbnailPNG(from data: Data, maxSide: CGFloat = 128) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let scale = min(maxSide / CGFloat(image.width), maxSide / CGFloat(image.height), 1)
        let width = max(1, Int((CGFloat(image.width) * scale).rounded()))
        let height = max(1, Int((CGFloat(image.height) * scale).rounded()))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let thumbnail = context.makeImage() else { return nil }
        let png = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, thumbnail, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return png as Data
    }
}
