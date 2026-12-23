import Foundation
import SwiftUI
import Observation
import ImageIO
import UniformTypeIdentifiers
import PithCore
import PithEngine

#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

// MARK: - Data

public struct PickedFile: Identifiable, Sendable, Equatable {
    public let id: UUID
    public var url: URL
    public var name: String
    public var format: Format?
    public var bytes: Int64
    public var detail: String

    public init(id: UUID = UUID(), url: URL, name: String, format: Format?, bytes: Int64, detail: String) {
        self.id = id
        self.url = url
        self.name = name
        self.format = format
        self.bytes = bytes
        self.detail = detail
    }
}

public struct RecentItem: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var date: Date
    public var title: String
    public var summary: String
    public var beforeBytes: Int64
    public var afterBytes: Int64
    public var outputs: [String]
    public var kind: FileKind

    public init(
        id: UUID = UUID(),
        date: Date,
        title: String,
        summary: String,
        beforeBytes: Int64,
        afterBytes: Int64,
        outputs: [String],
        kind: FileKind
    ) {
        self.id = id
        self.date = date
        self.title = title
        self.summary = summary
        self.beforeBytes = beforeBytes
        self.afterBytes = afterBytes
        self.outputs = outputs
        self.kind = kind
    }
}

public enum Phase: Equatable, Sendable {
    case choosing
    case running(progress: Double, label: String)
    case done(DoneInfo)
    case failed(String)
}

public struct DoneInfo: Equatable, Sendable {
    public var outputs: [URL]
    public var text: String?
    public var beforeBytes: Int64
    public var afterBytes: Int64
    public var title: String
    public var subtitle: String

    public init(outputs: [URL], text: String?, beforeBytes: Int64, afterBytes: Int64, title: String, subtitle: String) {
        self.outputs = outputs
        self.text = text
        self.beforeBytes = beforeBytes
        self.afterBytes = afterBytes
        self.title = title
        self.subtitle = subtitle
    }
}

// MARK: - Model

@MainActor
@Observable
public final class PithModel {
    public let root: URL
    public var selection: [PickedFile] = [] {
        didSet { if !selection.isEmpty { sheetOpen = true } }
    }
    /// Drives the file sheet. Set by picking files, cleared by close().
    public var sheetOpen = false
    public var recents: [RecentItem] = []
    public var phase: Phase = .choosing
    public var lastChoice: [Format: Format] = [:]
    public var imageOptions: ImageOptions = ImageOptions(quality: 0.85, maxPixelSize: nil, keepMetadata: false)
    /// Plain video conversions keep the original quality unless the user picks another.
    public var videoQuality: VideoQuality = .original
    public var audioOptions = AudioOptions()

    /// The current options as one value, for tool panels to adjust and run.
    public var toolSettings: ToolSettings {
        var settings = ToolSettings()
        settings.image = imageOptions
        settings.videoQuality = videoQuality
        settings.audio = audioOptions
        return settings
    }

    private let inbox: URL
    private let outputsFolder: URL
    private let recentsFile: URL
    /// Deleted items whose files are kept until Undo is no longer offered.
    private let deletedFile: URL
    private var deleted: [RecentItem] = []
    private var runTask: Task<Void, Never>?
    /// Demo mode draws the demo clip off the main thread, so the Home screen appears at once.
    private var demoSourceTask: Task<Void, Never>?
    private let imageConverter = ImageConverter()

    private static let lastChoiceKey = "pith.lastChoice"
    private static let imageOptionsKey = "pith.imageOptions"

    public init(root: URL, demo: Bool = false) {
        self.root = root
        self.inbox = root.appendingPathComponent("Inbox", isDirectory: true)
        self.outputsFolder = root.appendingPathComponent("Outputs", isDirectory: true)
        self.recentsFile = root.appendingPathComponent("recents.json")
        self.deletedFile = root.appendingPathComponent("deleted.json")

        try? FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: outputsFolder, withIntermediateDirectories: true)

        loadLastChoice()
        loadImageOptions()
        loadRecents()
        purgeDeleted()

        if demo {
            seedDemo()
        }
    }

    // MARK: Outputs and tools

    public func outputs() -> [Format] {
        let formats = selection.compactMap(\.format)
        guard !formats.isEmpty else { return [] }
        var list = Catalog.outputs(forSelection: formats, caps: Engine.capabilities)
        if let remembered = lastChoice[formats[0]], let index = list.firstIndex(of: remembered) {
            let moved = list.remove(at: index)
            list.insert(moved, at: 0)
        }
        return list
    }

    public func tools() -> [Tool] {
        let formats = selection.compactMap(\.format)
        guard !formats.isEmpty else { return [] }
        var list = Catalog.tools(forSelection: formats)
        // Compressing a picture means aiming at a file size by lowering the quality, which only
        // JPEG and HEIC can do.
        if formats.contains(where: { $0.kind == .image && $0 != .jpeg && $0 != .heic }) {
            list.removeAll { $0 == .compress }
        }
        return list
    }

    // MARK: Import

    public func importFiles(_ urls: [URL]) async {
        var picked: [PickedFile] = []
        for original in urls {
            // The demo clip is drawn in the background at launch; wait for it before opening.
            if let task = demoSourceTask, Self.isDemoClipName(original.lastPathComponent) {
                await task.value
            }
            let url = legacyDemoAlias(original)
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }

            let name = url.lastPathComponent
            let destination = uniqueURL(in: inbox, name: name)
            do {
                try FileManager.default.copyItem(at: url, to: destination)
            } catch {
                continue
            }
            picked.append(await describe(destination))
        }
        guard !picked.isEmpty else { return }
        selection = picked
        phase = .choosing
    }

    public func importData(_ data: Data, suggestedName: String) async {
        let destination = uniqueURL(in: inbox, name: suggestedName)
        do {
            try data.write(to: destination)
        } catch {
            return
        }
        selection = [await describe(destination)]
        phase = .choosing
    }

    private func describe(_ url: URL) async -> PickedFile {
        let name = url.lastPathComponent
        let ext = url.pathExtension
        let format = Format.detect(fileExtension: ext)
        let bytes = fileSize(url)
        let detail = await detailText(for: url, format: format, bytes: bytes)
        return PickedFile(url: url, name: name, format: format, bytes: bytes, detail: detail)
    }

    private func detailText(for url: URL, format: Format?, bytes: Int64) async -> String {
        let size = ByteSize.string(bytes)
        guard let format else { return size }
        switch format.kind {
        case .image:
            if let pixel = try? imageConverter.pixelSize(of: url) {
                return "Photo · \(Int(pixel.width)) × \(Int(pixel.height)) · \(size)"
            }
            return "Photo · \(size)"
        case .video:
            if let info = try? await VideoConverter().info(url) {
                let seconds = Int(info.duration.rounded())
                let dims = "\(Int(info.size.width)) × \(Int(info.size.height))"
                return "Video · \(dims) · \(seconds / 60):\(String(format: "%02d", seconds % 60)) · \(size)"
            }
            return "Video · \(size)"
        case .audio:
            if let duration = try? await AudioConverter().duration(url) {
                let seconds = Int(duration.rounded())
                return "Audio · \(seconds / 60):\(String(format: "%02d", seconds % 60)) · \(size)"
            }
            return "Audio · \(size)"
        case .pdf:
            if let pages = try? PDFTools().pageCount(url) {
                return "PDF · \(pages) \(pages == 1 ? "page" : "pages") · \(size)"
            }
            return "PDF · \(size)"
        default:
            return size
        }
    }

    // MARK: Run

    /// The job in flight, so the sheet can highlight the chip even when the run didn't start from a tap.
    public private(set) var runningJob: Job?
    private var lastSettings: ToolSettings?

    /// Runs the job that failed again, whichever screen started it.
    func retry() {
        guard case .failed = phase, let job = runningJob else { return }
        run(job, settings: lastSettings)
    }

    public func run(_ job: Job, settings: ToolSettings? = nil) {
        guard !selection.isEmpty else { return }
        let inputs = selection.map(\.url)
        let before = selection.reduce(Int64(0)) { $0 + $1.bytes }
        let label = jobLabel(job)
        var options = settings ?? toolSettings
        if case .tool(_, let jobSettings) = job, settings == nil { options = jobSettings }
        runningJob = job
        lastSettings = settings
        phase = .running(progress: 0, label: label)

        runTask?.cancel()
        runTask = Task { [weak self] in
            guard let self else { return }
            let handler: ProgressHandler = { fraction in
                Task { @MainActor in
                    if case .running = self.phase {
                        self.phase = .running(progress: min(max(fraction, 0), 1), label: label)
                    }
                }
            }
            do {
                let result = try await Convert.run(job, inputs: inputs, into: self.outputsFolder, options: options, progress: handler)
                if Task.isCancelled { return }
                await self.finish(job: job, result: result, before: before)
            } catch {
                if Task.isCancelled { return }
                self.phase = .failed(error.localizedDescription)
            }
        }
    }

    private func finish(job: Job, result: JobResult, before: Int64) async {
        let after = result.outputs.reduce(Int64(0)) { $0 + fileSize($1) }
        let title = result.outputs.first?.lastPathComponent ?? "Done"
        let subtitle = ByteSize.change(from: before, to: after)
        let info = DoneInfo(
            outputs: result.outputs,
            text: result.text,
            beforeBytes: before,
            afterBytes: after,
            title: title,
            subtitle: subtitle
        )
        phase = .done(info)

        let item = RecentItem(
            date: Date(),
            title: title,
            summary: summaryText(job: job),
            beforeBytes: before,
            afterBytes: after,
            outputs: result.outputs.map(\.lastPathComponent),
            kind: selection.first?.format?.kind ?? .other
        )
        recents.insert(item, at: 0)
        if recents.count > 50 { recents = Array(recents.prefix(50)) }
        saveRecents()
    }

    public func cancel() {
        runTask?.cancel()
        runTask = nil
        phase = .choosing
    }

    /// Closing slides the sheet away first; the selection is cleared once it's gone,
    /// so the sheet never shows empty while it animates out.
    public func close() {
        runTask?.cancel()
        runTask = nil
        sheetOpen = false
    }

    public func clearSelection() {
        guard !sheetOpen else { return }
        selection = []
        phase = .choosing
    }

    // MARK: Recents

    /// Takes the item off the list. Its files stay until `purge(_:)`, so `restore(_:)` can bring it back.
    public func delete(_ item: RecentItem) {
        deleted.append(item)
        saveDeleted()
        recents.removeAll { $0.id == item.id }
        saveRecents()
    }

    /// Undoes `delete(_:)`. Does nothing once the item has been purged.
    public func restore(_ item: RecentItem) {
        guard deleted.contains(where: { $0.id == item.id }) else { return }
        let index = recents.firstIndex { $0.date < item.date } ?? recents.endIndex
        recents.insert(item, at: index)
        saveRecents()
        deleted.removeAll { $0.id == item.id }
        saveDeleted()
    }

    /// Removes the files of a deleted item for good.
    public func purge(_ item: RecentItem) {
        guard deleted.contains(where: { $0.id == item.id }) else { return }
        removeFiles(of: item)
        deleted.removeAll { $0.id == item.id }
        saveDeleted()
    }

    /// Clears out deletions left over from an earlier launch.
    private func purgeDeleted() {
        guard let data = try? Data(contentsOf: deletedFile),
              let leftovers = try? JSONDecoder().decode([RecentItem].self, from: data) else { return }
        let listed = Set(recents.map(\.id))
        for item in leftovers where !listed.contains(item.id) {
            removeFiles(of: item)
        }
        try? FileManager.default.removeItem(at: deletedFile)
    }

    private func removeFiles(of item: RecentItem) {
        let inUse = Set(recents.flatMap(\.outputs))
        for url in outputURLs(item) where !inUse.contains(url.lastPathComponent) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func saveDeleted() {
        guard let data = try? JSONEncoder().encode(deleted) else { return }
        try? data.write(to: deletedFile)
    }

    public func outputURLs(_ item: RecentItem) -> [URL] {
        item.outputs.map { outputsFolder.appendingPathComponent($0) }
    }

    // MARK: Persistence

    private func loadRecents() {
        guard let data = try? Data(contentsOf: recentsFile),
              let decoded = try? JSONDecoder().decode([RecentItem].self, from: data) else { return }
        recents = decoded
    }

    private func saveRecents() {
        guard let data = try? JSONEncoder().encode(recents) else { return }
        try? data.write(to: recentsFile)
    }

    private func loadLastChoice() {
        guard let raw = UserDefaults.standard.dictionary(forKey: Self.lastChoiceKey) as? [String: String] else { return }
        var map: [Format: Format] = [:]
        for (key, value) in raw {
            if let from = Format.detect(fileExtension: key), let to = Format.detect(fileExtension: value) {
                map[from] = to
            }
        }
        lastChoice = map
    }

    private func saveLastChoice() {
        var raw: [String: String] = [:]
        for (from, to) in lastChoice {
            raw[from.fileExtension] = to.fileExtension
        }
        UserDefaults.standard.set(raw, forKey: Self.lastChoiceKey)
    }

    private func loadImageOptions() {
        guard let data = UserDefaults.standard.data(forKey: Self.imageOptionsKey),
              let decoded = try? JSONDecoder().decode(StoredImageOptions.self, from: data) else { return }
        imageOptions = decoded.options
    }

    private func saveImageOptions() {
        guard let data = try? JSONEncoder().encode(StoredImageOptions(options: imageOptions)) else { return }
        UserDefaults.standard.set(data, forKey: Self.imageOptionsKey)
    }

    // MARK: Helpers

    private static func isDemoClipName(_ name: String) -> Bool {
        name == "Coast drive.mov" || name == "Skate clip.mov"
    }

    /// The demo clip used to be called "Skate clip.mov". That name
    /// opens the new clip when it sits beside it.
    private func legacyDemoAlias(_ url: URL) -> URL {
        guard url.lastPathComponent == "Skate clip.mov" else { return url }
        let replacement = url.deletingLastPathComponent().appendingPathComponent("Coast drive.mov")
        return FileManager.default.fileExists(atPath: replacement.path) ? replacement : url
    }

    private func uniqueURL(in folder: URL, name: String) -> URL {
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

    private func jobLabel(_ job: Job) -> String {
        switch job {
        case .convert(let format): return "Converting to \(format.displayName)"
        case .tool(let tool, _): return tool.title
        }
    }

    private func summaryText(job: Job) -> String {
        switch job {
        case .convert(let format):
            let from = selection.first?.format?.displayName ?? "File"
            return "\(from) → \(format.displayName)"
        case .tool(let tool, _):
            return tool.title
        }
    }

    // MARK: Demo

    private func seedDemo() {
        let now = Date()
        let samples: [(String, String, Int64, Int64, FileKind, TimeInterval)] = [
            ("Lake Powell sunrise.jpg", "PNG → JPEG", 8_400_000, 1_100_000, .image, -3_600),
            ("Lease, signed.pdf", "12 photos → PDF", 9_600_000, 2_100_000, .pdf, -86_400),
            ("Coast drive.mp4", "MOV → MP4", 214_000_000, 38_000_000, .video, -172_800),
            ("Voice memo 14.m4a", "WAV → M4A", 9_800_000, 1_900_000, .audio, -432_000)
        ]
        // Demo mode starts from a clean slate, so reruns don't pile up "Canyon sunrise 3.jpg".
        let fm = FileManager.default
        for folder in [outputsFolder, inbox] {
            for url in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
                try? fm.removeItem(at: url)
            }
        }
        // Real files for the recent row, so each tile has a thumbnail to draw.
        if let thumb = PithSamples.scene(width: 480, height: 360, palette: PithSamples.sunrise),
           let data = PithSamples.encode(thumb, as: .jpeg) {
            try? data.write(to: outputsFolder.appendingPathComponent("Lake Powell sunrise.jpg"))
        }
        PithSamples.pdf(to: outputsFolder.appendingPathComponent("Lease, signed.pdf"))
        PithSamples.video(to: outputsFolder.appendingPathComponent("Coast drive.mp4"),
                          seconds: 2, width: 640, height: 360)
        #if os(iOS)
        // The -PithOpenFile launch argument opens a source file from Documents by name, so demo mode stages
        // the clip the demo describes there too. It is a real six-second .mov, drawn in the
        // background so a full-resolution clip doesn't delay the Home screen.
        if let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            let url = documents.appendingPathComponent("Coast drive.mov")
            demoSourceTask = Task.detached(priority: .userInitiated) {
                _ = PithSamples.video(to: url, seconds: 6, width: 1280, height: 720)
            }
        }
        #endif
        recents = samples.map { name, summary, before, after, kind, offset in
            RecentItem(
                date: now.addingTimeInterval(offset),
                title: name,
                summary: summary,
                beforeBytes: before,
                afterBytes: after,
                outputs: [name],
                kind: kind
            )
        }
        saveRecents()
    }

    /// Imports the code-made sample photo into the Inbox and selects it.
    public func importSamplePhoto() async {
        guard let data = PithSamples.samplePNG() else { return }
        try? FileManager.default.removeItem(at: inbox.appendingPathComponent("Canyon sunrise.png"))
        await importData(data, suggestedName: "Canyon sunrise.png")
    }
}

private struct StoredImageOptions: Codable {
    var quality: Double
    var maxPixelSize: Int?
    var keepMetadata: Bool

    init(options: ImageOptions) {
        self.quality = options.quality
        self.maxPixelSize = options.maxPixelSize
        self.keepMetadata = options.keepMetadata
    }

    var options: ImageOptions {
        ImageOptions(quality: quality, maxPixelSize: maxPixelSize, keepMetadata: keepMetadata)
    }
}

func fileSize(_ url: URL) -> Int64 {
    let values = try? url.resourceValues(forKeys: [.fileSizeKey])
    return Int64(values?.fileSize ?? 0)
}

// MARK: - Thumbnailer

@MainActor
final class Thumbnailer {
    static let shared = Thumbnailer()

    private var cache: [String: CGImage] = [:]

    func thumbnail(for url: URL, maxSize: CGSize = CGSize(width: 160, height: 160)) async -> CGImage? {
        let key = url.path
        if let cached = cache[key] { return cached }

        let format = Format.detect(fileExtension: url.pathExtension)
        var image: CGImage?
        switch format?.kind {
        case .image:
            image = Self.imageThumbnail(url, maxSize: maxSize)
        case .video:
            image = try? await VideoConverter().frame(url, at: 0, maxSize: maxSize)
        default:
            image = nil
        }
        if let image { cache[key] = image }
        return image
    }

    private static func imageThumbnail(_ url: URL, maxSize: CGSize) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(max(maxSize.width, maxSize.height))
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
