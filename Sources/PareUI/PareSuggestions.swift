import Foundation
import CoreGraphics
import PithCore

#if os(iOS)
import Photos
import UIKit
import UniformTypeIdentifiers
#endif

// MARK: - Value

/// One "Worth shrinking" row. Plain values only: the picture and any export
/// happen later, so the list can be built off the main thread.
///
/// `id` doubles as the key remembered in shrunk.json: a photo's local
/// identifier or a file's URL, so a shrunk file stays out of the list.
public struct PareSuggestion: Identifiable, Equatable, Sendable {
    public enum Source: Equatable, Sendable {
        /// A Photos asset, loaded through PHAssetResourceManager on tap.
        case photo(localIdentifier: String)
        /// A file in the user's Downloads folder, copied into the inbox on tap.
        case file(URL)
        /// A demo file, loaded straight from the sample documents.
        case demo(URL)
    }

    public var id: String
    public var name: String
    public var kind: FileKind
    public var bytes: Int64
    public var date: Date
    public var source: Source
    /// The asset is in iCloud and may not be downloaded: show "in iCloud" and
    /// don't try to export it.
    public var inCloud: Bool
    /// The file to draw a thumbnail from. Photos use their local identifier.
    public var previewURL: URL?
    /// The Downloads folder root, held security-scoped while reading a file.
    public var securityScope: URL?

    public init(id: String, name: String, kind: FileKind, bytes: Int64, date: Date,
                source: Source, inCloud: Bool = false, previewURL: URL? = nil,
                securityScope: URL? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.bytes = bytes
        self.date = date
        self.source = source
        self.inCloud = inCloud
        self.previewURL = previewURL
        self.securityScope = securityScope
    }
}

// MARK: - Rules

/// Which candidates are worth showing, and in what order. Pure values so the
/// thresholds and ordering can be tested without Photos or a file system.
public enum PareSuggestionRules {
    /// "Over 5 MB", in decimal bytes.
    public static let minimumBytes: Int64 = 5_000_000
    /// Only files from the last 14 days.
    public static let windowDays = 14
    /// The most rows shown.
    public static let limit = 5

    public static func isEligible(bytes: Int64, date: Date, now: Date) -> Bool {
        guard bytes > minimumBytes else { return false }
        let cutoff = now.addingTimeInterval(-Double(windowDays) * 86_400)
        return date > cutoff
    }

    /// Filters out small, old and already-shrunk candidates, then orders them
    /// videos first and newest first inside each group, capped at five.
    public static func rank(_ candidates: [PareSuggestion],
                            hidden: Set<String>,
                            now: Date) -> [PareSuggestion] {
        candidates
            .filter { !hidden.contains($0.id) && isEligible(bytes: $0.bytes, date: $0.date, now: now) }
            .sorted { lhs, rhs in
                let lhsVideo = lhs.kind == .video
                let rhsVideo = rhs.kind == .video
                if lhsVideo != rhsVideo { return lhsVideo }
                if lhs.date != rhs.date { return lhs.date > rhs.date }
                return lhs.id < rhs.id
            }
            .prefix(limit)
            .map { $0 }
    }
}

// MARK: - Photo access

public enum ParePhotoAccess: Equatable, Sendable {
    case notDetermined, denied, restricted, authorized, limited, unavailable

    public var isGranted: Bool { self == .authorized || self == .limited }
    public var isLimited: Bool { self == .limited }

    #if os(iOS)
    public init(_ status: PHAuthorizationStatus) {
        switch status {
        case .notDetermined: self = .notDetermined
        case .restricted: self = .restricted
        case .denied: self = .denied
        case .authorized: self = .authorized
        case .limited: self = .limited
        @unknown default: self = .denied
        }
    }
    #endif
}

// MARK: - Photos

#if os(iOS)
/// Finds big, recent videos and photos in the library. Reading resource sizes
/// and the fetch itself happen off the main thread; thumbnails are loaded later
/// by the rows, and an asset is only ever exported when it is already on disk.
public enum ParePhotoScanner {
    public static func suggestions(now: Date) async -> [PareSuggestion] {
        await Task.detached(priority: .utility) { scan(now: now) }.value
    }

    private static func scan(now: Date) -> [PareSuggestion] {
        let cutoff = now.addingTimeInterval(-Double(PareSuggestionRules.windowDays) * 86_400)
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "creationDate > %@", cutoff as NSDate)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = 200

        let fetch = PHAsset.fetchAssets(with: options)
        var found: [PareSuggestion] = []
        fetch.enumerateObjects { asset, _, _ in
            guard asset.mediaType == .image || asset.mediaType == .video,
                  let date = asset.creationDate, date > cutoff else { return }
            let resources = PHAssetResource.assetResources(for: asset)
            guard let resource = originalResource(resources) else { return }
            let bytes = fileSize(of: resource)
            guard bytes > PareSuggestionRules.minimumBytes else { return }
            let kind: FileKind = asset.mediaType == .video ? .video : .image
            found.append(PareSuggestion(
                id: asset.localIdentifier,
                name: PareSuggestionText.name(kind: kind, date: date, now: now),
                kind: kind,
                bytes: bytes,
                date: date,
                source: .photo(localIdentifier: asset.localIdentifier),
                inCloud: !locallyAvailable(resource)
            ))
        }
        return found
    }

    /// Writes the untouched original to `folder` and returns the file. Network
    /// access is off: an iCloud-only asset fails instead of downloading.
    public static func export(identifier: String, to folder: URL) async -> URL? {
        await Task.detached(priority: .userInitiated) {
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil)
            guard let asset = assets.firstObject else { return nil }
            let resources = PHAssetResource.assetResources(for: asset)
            guard let resource = originalResource(resources), locallyAvailable(resource) else { return nil }

            let original = resource.originalFilename
            let destination = uniqueURL(in: folder, name: original.isEmpty ? "Photo" : original)
            let options = PHAssetResourceRequestOptions()
            options.isNetworkAccessAllowed = false
            let wrote: Bool = await withCheckedContinuation { continuation in
                PHAssetResourceManager.default().writeData(
                    for: resource, toFile: destination, options: options
                ) { error in
                    continuation.resume(returning: error == nil)
                }
            }
            guard wrote else {
                try? FileManager.default.removeItem(at: destination)
                return nil
            }
            return destination
        }.value
    }

    private static func originalResource(_ resources: [PHAssetResource]) -> PHAssetResource? {
        // Prefer the untouched original over the edited full-size render.
        resources.first { $0.type == .photo || $0.type == .video }
            ?? resources.first { $0.type == .fullSizePhoto || $0.type == .fullSizeVideo }
    }

    private static func fileSize(of resource: PHAssetResource) -> Int64 {
        guard resource.responds(to: NSSelectorFromString("fileSize")) else { return 0 }
        return (resource.value(forKey: "fileSize") as? NSNumber)?.int64Value ?? 0
    }

    /// `locallyAvailable` is not in the public header, but Photos exposes it as
    /// a property; anything else is treated as local and the export is allowed
    /// to fail rather than reaching the network.
    private static func locallyAvailable(_ resource: PHAssetResource) -> Bool {
        let selector = NSSelectorFromString("locallyAvailable")
        guard resource.responds(to: selector) else { return true }
        return (resource.value(forKey: "locallyAvailable") as? Bool) ?? true
    }

    /// A file in `folder` named like the asset, with a suffix if it is taken.
    static func uniqueURL(in folder: URL, name: String) -> URL {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = folder.appendingPathComponent(name)
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            let next = ext.isEmpty ? "\(base) \(counter)" : "\(base) \(counter).\(ext)"
            candidate = folder.appendingPathComponent(next)
            counter += 1
        }
        return candidate
    }
}
#else
public enum ParePhotoScanner {
    public static func suggestions(now: Date) async -> [PareSuggestion] { [] }
    public static func export(identifier: String, to folder: URL) async -> URL? { nil }
}
#endif

/// A small photo thumbnail for a suggestion row. Network access stays off, so
/// an iCloud-only asset simply gets the row's glyph.
#if os(iOS)
public enum PareSuggestionImages {
    public static func photo(localIdentifier: String, pixels: CGFloat) async -> CGImage? {
        await Task.detached(priority: .utility) {
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
            guard let asset = assets.firstObject else { return nil }
            let options = PHImageRequestOptions()
            options.isSynchronous = true
            options.isNetworkAccessAllowed = false
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .fast
            var image: UIImage?
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: pixels, height: pixels),
                contentMode: .aspectFill,
                options: options
            ) { result, _ in
                image = result
            }
            return image?.cgImage
        }.value
    }
}
#else
public enum PareSuggestionImages {
    public static func photo(localIdentifier: String, pixels: CGFloat) async -> CGImage? { nil }
}
#endif

// MARK: - Downloads folder

#if os(iOS)
/// Reads the folder the user picked once, one level down plus one level of
/// subfolders. Resolving the bookmark is cheap; walking it is not, so the walk
/// runs off the main thread.
public enum PareDownloadsScanner {
    static let bookmarkName = "downloads.bookmark"

    public static func suggestions(folder: URL, now: Date) async -> [PareSuggestion] {
        await Task.detached(priority: .utility) { scan(folder: folder, now: now) }.value
    }

    private static func scan(folder: URL, now: Date) -> [PareSuggestion] {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }

        let cutoff = now.addingTimeInterval(-Double(PareSuggestionRules.windowDays) * 86_400)
        let keys: [URLResourceKey] = [
            .isDirectoryKey, .isRegularFileKey, .contentModificationDateKey, .fileSizeKey
        ]
        guard let enumerator = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }

        var found: [PareSuggestion] = []
        while let url = enumerator.nextObject() as? URL {
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isDirectory == true {
                // One level of subfolders only.
                if enumerator.level >= 2 { enumerator.skipDescendants() }
                continue
            }
            guard enumerator.level <= 2,
                  values?.isRegularFile == true,
                  let date = values?.contentModificationDate, date > cutoff,
                  let bytes = values?.fileSize, Int64(bytes) > PareSuggestionRules.minimumBytes,
                  let format = Format.detect(fileExtension: url.pathExtension),
                  format.kind == .image || format.kind == .video || format.kind == .pdf
            else { continue }

            found.append(PareSuggestion(
                id: url.standardizedFileURL.path,
                name: url.lastPathComponent,
                kind: format.kind,
                bytes: Int64(bytes),
                date: date,
                source: .file(url),
                previewURL: url,
                securityScope: folder
            ))
        }
        return found
    }

    public static func saveBookmark(for url: URL, at bookmarkURL: URL) -> Bool {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? url.bookmarkData(
            options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil
        ) else { return false }
        do {
            try data.write(to: bookmarkURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// Resolves the saved bookmark. Returns nil when there is none or it can no
    /// longer be opened (the caller shows the pick row again). `stale` asks the
    /// caller to save a fresh bookmark.
    public static func resolveBookmark(at bookmarkURL: URL) -> (url: URL, stale: Bool)? {
        guard let data = try? Data(contentsOf: bookmarkURL) else { return nil }
        var stale = false
        guard let url = try? URL(
            resolvingBookmarkData: data, options: [.withoutUI], relativeTo: nil,
            bookmarkDataIsStale: &stale
        ) else { return nil }
        return (url, stale)
    }
}
#else
public enum PareDownloadsScanner {
    static let bookmarkName = "downloads.bookmark"
    public static func suggestions(folder: URL, now: Date) async -> [PareSuggestion] { [] }
    public static func saveBookmark(for url: URL, at bookmarkURL: URL) -> Bool { false }
    public static func resolveBookmark(at bookmarkURL: URL) -> (url: URL, stale: Bool)? { nil }
}
#endif

// MARK: - Text

public enum PareSuggestionText {
    /// "Video from yesterday", "Photo from 3 days ago" — the row's bright name.
    public static func name(kind: FileKind, date: Date, now: Date) -> String {
        let phrase: String
        switch dayCount(date, now: now) {
        case ...0: phrase = "today"
        case 1: phrase = "yesterday"
        case 2...13: phrase = "\(dayCount(date, now: now)) days ago"
        default:
            let weeks = max(2, dayCount(date, now: now) / 7)
            phrase = "\(weeks) weeks ago"
        }
        switch kind {
        case .video: return "Video from \(phrase)"
        case .image: return "Photo from \(phrase)"
        default: return "File from \(phrase)"
        }
    }

    /// " · 84 MB · 2 days ago", or " · 84 MB · in iCloud".
    public static func detail(bytes: Int64, date: Date, now: Date, inCloud: Bool) -> String {
        let size = ByteSize.string(bytes)
        if inCloud { return " · \(size) · in iCloud" }
        return " · \(size) · \(age(date, now: now))"
    }

    public static func age(_ date: Date, now: Date) -> String {
        let days = dayCount(date, now: now)
        switch days {
        case ...0: return "today"
        case 1: return "1 day ago"
        default: return "\(days) days ago"
        }
    }

    /// Whole calendar days, so something from 11 pm yesterday reads as
    /// "yesterday" at 9 am today.
    static func dayCount(_ date: Date, now: Date) -> Int {
        let calendar = Calendar.current
        let from = calendar.startOfDay(for: date)
        let to = calendar.startOfDay(for: now)
        return calendar.dateComponents([.day], from: from, to: to).day ?? 0
    }
}
