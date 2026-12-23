import Foundation
import SwiftUI
import Observation
import PithCore
import PithEngine

#if os(iOS)
import Photos
import UIKit
#endif

// MARK: - Data

public struct PareFile: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var url: URL
    public var name: String
    public var kind: FileKind
    public var bytes: Int64
    public var detail: String

    public init(id: UUID = UUID(), url: URL, name: String, kind: FileKind, bytes: Int64, detail: String = "") {
        self.id = id
        self.url = url
        self.name = name
        self.kind = kind
        self.bytes = bytes
        self.detail = detail
    }

    /// The token's short name: no extension, trimmed so one long name can't
    /// push the whole sentence off the screen.
    public var shortName: String {
        let base = (name as NSString).deletingPathExtension
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 18 else { return trimmed.isEmpty ? "File" : trimmed }
        return String(trimmed.prefix(17)) + "…"
    }
}

/// One finished shrink, kept for the Recent list. Codable so the list survives
/// relaunches; an entry whose output file has gone is dropped on load.
public struct PareRecent: Identifiable, Equatable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var kind: FileKind
    public var beforeBytes: Int64
    public var afterBytes: Int64
    public var targetName: String
    public var outputURL: URL
    public var date: Date

    public init(id: UUID = UUID(), name: String, kind: FileKind, beforeBytes: Int64,
                afterBytes: Int64, targetName: String, outputURL: URL, date: Date = .now) {
        self.id = id
        self.name = name
        self.kind = kind
        self.beforeBytes = beforeBytes
        self.afterBytes = afterBytes
        self.targetName = targetName
        self.outputURL = outputURL
        self.date = date
    }
}

public struct PareCompressionResult: Equatable, Sendable {
    public var outputs: [URL]
    public var beforeBytes: Int64
    public var afterBytes: Int64
    /// True when the result is inside the target.
    public var fit: Bool
    public var limitBytes: Int64?
    public var targetName: String
    /// When it didn't fit: the smallest result the engine managed.
    public var smallestBytes: Int64?

    public init(outputs: [URL], beforeBytes: Int64, afterBytes: Int64, fit: Bool,
                limitBytes: Int64?, targetName: String, smallestBytes: Int64? = nil) {
        self.outputs = outputs
        self.beforeBytes = beforeBytes
        self.afterBytes = afterBytes
        self.fit = fit
        self.limitBytes = limitBytes
        self.targetName = targetName
        self.smallestBytes = smallestBytes
    }
}

public enum ParePhase: Equatable, Sendable {
    case idle
    case running(Double)
    case done(PareCompressionResult)
    case failed(String)
}

/// Everything the sentence’s words depend on. Only these changes start a reflow;
/// progress ticks do not.
public struct PareSentenceState: Equatable, Sendable {
    public var file: PareFile?
    /// Only the name matters to the sentence; a custom number typing does not reflow it.
    public var targetName: String
    public var done: Bool
    public var targetActive: Bool

    public init(file: PareFile?, targetName: String, done: Bool, targetActive: Bool) {
        self.file = file
        self.targetName = targetName
        self.done = done
        self.targetActive = targetActive
    }
}

// MARK: - Model

@MainActor
@Observable
public final class PareModel {
    public let root: URL
    public var file: PareFile?
    public var target: PareTarget
    public var phase: ParePhase = .idle
    public var filePickerOpen = false
    public var targetPickerOpen = false
    public var notice: String?

    /// Finished shrinks, newest first, at most 20. Persisted next to the model's root.
    public var recents: [PareRecent] = []

    /// Up to five big recent files worth shrinking, videos first.
    public var suggestions: [PareSuggestion] = []
    /// Whether Photos can be read. Never requested on launch.
    public private(set) var photoAccess: ParePhotoAccess = .notDetermined
    /// True once a Downloads folder bookmark resolves.
    public private(set) var hasDownloadsFolder = false
    public private(set) var suggestionsLoading = false
    /// Set once the demo's clips are on disk, so their row thumbnails reload.
    public private(set) var demoFilesReady = false
    /// The suggestion row currently exporting (or copying) a file.
    public var exportingSuggestionID: String?
    public var folderPickerOpen = false
    /// The demo uses fixed suggestions and never touches Photos or Files.
    public let isDemo: Bool

    /// Set when a custom target is being typed.
    public var customEditing = false

    private let inbox: URL
    private let outputsFolder: URL
    private var runTask: Task<Void, Never>?
    private var noticeTask: Task<Void, Never>?
    private var demoVideoTask: Task<Void, Never>?
    private var demoScreenVideoTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var shrunkKeys: Set<String> = []
    /// The source key of the file currently in the sentence, when it came from
    /// a suggestion. On a finished shrink that key is remembered as shrunk.
    private var loadedSuggestionKey: String?

    private static let targetKey = "pare.lastTarget"
    private static let customKey = "pare.customMB"

    public init(root: URL, demo: Bool = false) {
        self.root = root
        self.inbox = root.appendingPathComponent("Inbox", isDirectory: true)
        self.outputsFolder = root.appendingPathComponent("Outputs", isDirectory: true)
        self.target = Self.loadTarget()
        self.isDemo = demo
        try? FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: outputsFolder, withIntermediateDirectories: true)
        loadRecents()
        loadShrunk()
        syncPhotoAccess()
        if demo { seedDemo() }
    }

    // MARK: Derived state

    public var isDone: Bool {
        if case .done = phase { return true }
        return false
    }

    public var doneResult: PareCompressionResult? {
        if case .done(let result) = phase { return result }
        return nil
    }

    public var isRunning: Bool {
        if case .running = phase { return true }
        return false
    }

    public var progress: Double {
        if case .running(let value) = phase { return value }
        return 0
    }

    public var sentenceState: PareSentenceState {
        PareSentenceState(file: file, targetName: target.name, done: isDone, targetActive: file != nil)
    }

    /// The current file already sits inside the target, so there is nothing to shrink.
    public var alreadyFits: Bool {
        guard phase == .idle, let file else { return false }
        guard !target.isPhotoQuality(for: file.kind), !target.isHalfSize else { return false }
        guard let limit = target.byteLimit(kind: file.kind) else { return false }
        return file.bytes <= limit
    }

    /// The byte goal shown in the hint, when the target has a numeric one.
    public var goalBytes: Int64? {
        guard let file else { return nil }
        return target.goalBytes(for: file.bytes, fileKind: file.kind)
    }

    public var goalText: String {
        target.goalText(for: file?.kind)
    }

    /// The estimate shown next to the go button, and on the right of the hint
    /// while the shrink runs: just under the cap.
    public var aboutBytes: Int64? {
        guard let goal = goalBytes else { return nil }
        return target.isHalfSize ? goal : Int64(Double(goal) * 0.96)
    }

    // MARK: File picking

    public func openDocumentFile(named rawName: String) async {
        let names = rawName.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
        for name in names {
            let url = documentURL(named: name) ?? inbox.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            await importFiles([url])
            return
        }
    }

    public func importFiles(_ urls: [URL], sourceKey: String? = nil) async {
        guard let original = urls.first else { return }
        let scoped = original.startAccessingSecurityScopedResource()
        defer { if scoped { original.stopAccessingSecurityScopedResource() } }

        let format = Format.detect(fileExtension: original.pathExtension)
        let kind = format?.kind ?? .other
        guard kind == .image || kind == .video || kind == .pdf else {
            showNotice("Pare only shrinks photos, videos and PDFs.")
            return
        }
        let destination = uniqueURL(in: inbox, name: original.lastPathComponent)
        do {
            try FileManager.default.copyItem(at: original, to: destination)
        } catch {
            showNotice("Couldn’t open that file.")
            return
        }
        await adopt(destination, kind: kind, sourceKey: sourceKey)
    }

    public func importData(_ data: Data, suggestedName: String, kind: FileKind?) async {
        guard let kind, kind == .image || kind == .video || kind == .pdf else {
            showNotice("Pare only shrinks photos, videos and PDFs.")
            return
        }
        let destination = uniqueURL(in: inbox, name: suggestedName)
        do {
            try data.write(to: destination)
        } catch {
            showNotice("Couldn’t open that file.")
            return
        }
        await adopt(destination, kind: kind, sourceKey: nil)
    }

    /// Makes a file that is already in the inbox the sentence's file.
    private func adopt(_ url: URL, kind: FileKind, sourceKey: String?) async {
        // Say why now: a small locked PDF would otherwise be reported as already fitting.
        if kind == .pdf {
            do {
                _ = try PDFTools().pageCount(url)
            } catch let error as ConvertError where error == .unsupported("This PDF is locked.") {
                try? FileManager.default.removeItem(at: url)
                showNotice(error.localizedDescription)
                return
            } catch {}
        }
        runTask?.cancel()
        let picked = await describe(url, kind: kind)
        withAnimation(PareTheme.fade) {
            file = picked
            phase = .idle
            targetPickerOpen = false
            customEditing = target.kind == .custom
            loadedSuggestionKey = sourceKey
        }
    }

    private func describe(_ url: URL, kind: FileKind) async -> PareFile {
        let bytes = fileSize(url)
        return PareFile(
            url: url,
            name: url.lastPathComponent,
            kind: kind,
            bytes: bytes,
            detail: await detailText(for: url, kind: kind, bytes: bytes)
        )
    }

    private func detailText(for url: URL, kind: FileKind, bytes: Int64) async -> String {
        let size = ByteSize.string(bytes)
        switch kind {
        case .video:
            if let info = try? await VideoConverter().info(url) {
                let seconds = Int(info.duration.rounded())
                return "\(size) · \(seconds / 60):\(String(format: "%02d", seconds % 60))"
            }
            return size
        case .pdf:
            if let pages = try? PDFTools().pageCount(url) {
                return "\(size) · \(pages) \(pages == 1 ? "page" : "pages")"
            }
            return size
        default:
            return size
        }
    }

    // MARK: Target

    public func selectTarget(_ new: PareTarget, closePicker: Bool = true) {
        target = new
        customEditing = new.kind == .custom
        saveTarget()
        if closePicker {
            withAnimation(PareTheme.fade) { targetPickerOpen = false }
        }
    }

    public func selectTarget(named raw: String, closePicker: Bool = true) {
        let match = PareTarget.kinds.first {
            $0.rawValue.caseInsensitiveCompare(raw) == .orderedSame || summaryName($0).caseInsensitiveCompare(raw) == .orderedSame
        }
        var next = PareTarget(kind: match ?? .discord, customMB: target.customMB)
        if next.kind == .custom { next.customMB = target.customMB }
        selectTarget(next, closePicker: closePicker)
    }

    private func summaryName(_ kind: PareTarget.Kind) -> String {
        PareTarget(kind: kind, customMB: target.customMB).name
    }

    public func updateCustomMB(_ value: Double) {
        let clamped = max(0.1, min(10_000, value))
        guard clamped != target.customMB else { return }
        target.customMB = clamped
        saveTarget()
    }

    public func updateCustomText(_ text: String) {
        let normalized = text.replacingOccurrences(of: ",", with: ".")
        if let value = Double(normalized) { updateCustomMB(value) }
    }

    // MARK: Shrink

    public func shrink() {
        // After a failure the button tries again.
        if case .failed = phase { phase = .idle }
        guard let file, phase == .idle, !alreadyFits else { return }
        targetPickerOpen = false
        customEditing = false
        phase = .running(0)
        let before = file.bytes
        let target = target
        let goal = target.goalBytes(for: before, fileKind: file.kind)

        runTask?.cancel()
        runTask = Task { [weak self] in
            guard let self else { return }
            let handler: ProgressHandler = { fraction in
                Task { @MainActor in
                    guard case .running = self.phase else { return }
                    self.phase = .running(min(max(fraction, 0), 1))
                }
            }
            do {
                let result = try await PareCompressor.compress(
                    file: file,
                    target: target,
                    goalBytes: goal,
                    into: self.outputsFolder,
                    progress: handler
                )
                if Task.isCancelled { return }
                self.phase = .done(result)
                self.recordRecent(result, name: file.name, kind: file.kind, targetName: target.name)
                if let key = self.loadedSuggestionKey {
                    self.markShrunk(key)
                }
            } catch is CancellationError {
                if Task.isCancelled { return }
                self.phase = .idle
            } catch {
                if Task.isCancelled { return }
                self.phase = .failed(error.localizedDescription)
            }
        }
    }

    public func cancel() {
        runTask?.cancel()
        runTask = nil
        phase = .idle
    }

    /// "Shrink another": back to the empty sentence, remembering the target.
    public func startOver() {
        runTask?.cancel()
        runTask = nil
        withAnimation(PareTheme.fade) {
            file = nil
            phase = .idle
            targetPickerOpen = false
            customEditing = false
            loadedSuggestionKey = nil
        }
    }

    public func showNotice(_ text: String) {
        notice = text
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    // MARK: Share / save

    public func shareItems() -> [URL] {
        if let result = doneResult { return result.outputs }
        if let file { return [file.url] }
        return []
    }

    // MARK: Recents

    private var recentsURL: URL {
        root.appendingPathComponent("recents.json")
    }

    /// Adds a finished shrink to the top of the list and persists it.
    func recordRecent(_ result: PareCompressionResult, name: String, kind: FileKind, targetName: String) {
        guard let output = result.outputs.first else { return }
        let base = (name as NSString).deletingPathExtension
        let displayName = base.trimmingCharacters(in: .whitespacesAndNewlines)
        recordRecent(PareRecent(
            name: displayName.isEmpty ? name : displayName,
            kind: kind,
            beforeBytes: result.beforeBytes,
            afterBytes: result.afterBytes,
            targetName: targetName,
            outputURL: output
        ))
    }

    func recordRecent(_ recent: PareRecent) {
        recents.insert(recent, at: 0)
        if recents.count > 20 {
            recents.removeLast(recents.count - 20)
        }
        saveRecents()
    }

    public func removeRecent(id: UUID) {
        recents.removeAll { $0.id == id }
        saveRecents()
    }

    private func loadRecents() {
        guard let data = try? Data(contentsOf: recentsURL),
              let decoded = try? JSONDecoder().decode([PareRecent].self, from: data) else {
            return
        }
        recents = Array(decoded.filter { FileManager.default.fileExists(atPath: $0.outputURL.path) }.prefix(20))
    }

    private func saveRecents() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(recents) else { return }
        try? data.write(to: recentsURL, options: .atomic)
    }

    // MARK: Suggestions

    private var downloadsBookmarkURL: URL {
        root.appendingPathComponent(PareDownloadsScanner.bookmarkName)
    }

    private var shrunkURL: URL {
        root.appendingPathComponent("shrunk.json")
    }

    /// Reads the current Photos permission without ever prompting.
    private func syncPhotoAccess() {
        #if os(iOS)
        photoAccess = ParePhotoAccess(PHPhotoLibrary.authorizationStatus(for: .readWrite))
        #else
        photoAccess = .unavailable
        #endif
    }

    /// Rescans Photos and the Downloads folder. Called on appear and whenever
    /// the app returns to the foreground; both kinds of scanning happen off the
    /// main thread, and the results are ranked here.
    public func refreshSuggestions() async {
        guard !isDemo else { return }
        refreshTask?.cancel()
        let task = Task { [weak self] in
            guard let self else { return }
            await self.loadSuggestions()
        }
        refreshTask = task
        await task.value
    }

    private func loadSuggestions() async {
        syncPhotoAccess()
        suggestionsLoading = true
        defer { suggestionsLoading = false }

        let now = Date()
        let hidden = shrunkKeys
        let access = photoAccess

        var folder: URL?
        #if os(iOS)
        if let resolved = PareDownloadsScanner.resolveBookmark(at: downloadsBookmarkURL) {
            folder = resolved.url
            if resolved.stale {
                _ = PareDownloadsScanner.saveBookmark(for: resolved.url, at: downloadsBookmarkURL)
            }
        }
        #endif
        hasDownloadsFolder = folder != nil

        let photoCandidates: [PareSuggestion]
        if access.isGranted {
            photoCandidates = await ParePhotoScanner.suggestions(now: now)
        } else {
            photoCandidates = []
        }

        let fileCandidates: [PareSuggestion]
        if let folder {
            fileCandidates = await PareDownloadsScanner.suggestions(folder: folder, now: now)
        } else {
            fileCandidates = []
        }

        guard !Task.isCancelled else { return }
        let ranked = PareSuggestionRules.rank(photoCandidates + fileCandidates, hidden: hidden, now: now)
        withAnimation(PareTheme.fade) { suggestions = ranked }
    }

    /// The only place Photos access is asked for; the setup row calls it.
    public func requestPhotoAccess() async {
        #if os(iOS)
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        photoAccess = ParePhotoAccess(status)
        await refreshSuggestions()
        #endif
    }

    public func openSettings() {
        #if os(iOS)
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
        #endif
    }

    public func chooseMorePhotos() {
        #if os(iOS)
        parePresentLimitedLibraryPicker { [weak self] in
            Task { @MainActor in
                await self?.refreshSuggestions()
            }
        }
        #endif
    }

    /// Saves the picked folder's bookmark and lists it immediately.
    public func setDownloadsFolder(_ url: URL) async {
        guard PareDownloadsScanner.saveBookmark(for: url, at: downloadsBookmarkURL) else {
            showNotice("Couldn’t use that folder.")
            return
        }
        hasDownloadsFolder = true
        await refreshSuggestions()
    }

    public func loadSuggestion(at index: Int) async {
        guard suggestions.indices.contains(index) else { return }
        await loadSuggestion(suggestions[index])
    }

    /// Loads a suggestion as the sentence's file. Photos are exported to the
    /// inbox first (never from iCloud); Downloads files are copied in.
    public func loadSuggestion(_ suggestion: PareSuggestion) async {
        guard file == nil, !isRunning, exportingSuggestionID == nil else { return }
        if suggestion.inCloud {
            showNotice("That file is in iCloud. Save it to this iPhone first.")
            return
        }
        exportingSuggestionID = suggestion.id
        defer { exportingSuggestionID = nil }

        switch suggestion.source {
        case .photo(let identifier):
            guard let url = await ParePhotoScanner.export(identifier: identifier, to: inbox) else {
                showNotice("Couldn’t get that photo.")
                return
            }
            await adopt(url, kind: suggestion.kind, sourceKey: suggestion.id)
        case .file(let url):
            let scope = suggestion.securityScope
            let scoped = scope?.startAccessingSecurityScopedResource() ?? false
            defer { if scoped { scope?.stopAccessingSecurityScopedResource() } }
            await importFiles([url], sourceKey: suggestion.id)
        case .demo(let url):
            await importFiles([url], sourceKey: suggestion.id)
        }
    }

    private func markShrunk(_ key: String) {
        guard shrunkKeys.insert(key).inserted else { return }
        saveShrunk()
        withAnimation(PareTheme.fade) {
            suggestions.removeAll { $0.id == key }
        }
    }

    private func loadShrunk() {
        guard let data = try? Data(contentsOf: shrunkURL),
              let keys = try? JSONDecoder().decode([String].self, from: data) else { return }
        shrunkKeys = Set(keys)
    }

    private func saveShrunk() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(Array(shrunkKeys).sorted()) else { return }
        try? data.write(to: shrunkURL, options: .atomic)
    }

    // MARK: Persistence

    private static func loadTarget() -> PareTarget {
        let defaults = UserDefaults.standard
        let custom = defaults.double(forKey: customKey)
        let kind = defaults.string(forKey: targetKey).flatMap(PareTarget.Kind.init(rawValue:)) ?? .discord
        return PareTarget(kind: kind, customMB: custom > 0 ? custom : 25)
    }

    private func saveTarget() {
        UserDefaults.standard.set(target.kind.rawValue, forKey: Self.targetKey)
        UserDefaults.standard.set(target.customMB, forKey: Self.customKey)
    }

    // MARK: Helpers

    private var documentsFolder: URL? {
        #if os(iOS)
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        #else
        root.appendingPathComponent("Documents", isDirectory: true)
        #endif
    }

    private func documentURL(named name: String) -> URL? {
        guard let documentsFolder else { return nil }
        let url = documentsFolder.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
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

    // MARK: Demo seed

    private func seedDemo() {
        let fm = FileManager.default
        for folder in [inbox, outputsFolder] {
            for url in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
                try? fm.removeItem(at: url)
            }
        }
        guard let documentsFolder else { return }
        try? fm.createDirectory(at: documentsFolder, withIntermediateDirectories: true)

        let sunset = documentsFolder.appendingPathComponent("Sunset.png")
        if fileSize(sunset) < 1_000_000 {
            PareSamples.sunsetPNG(to: sunset)
        }

        let canyon = documentsFolder.appendingPathComponent("Canyon sunrise.png")
        if !fm.fileExists(atPath: canyon.path) {
            PareSamples.sunrisePNG(to: canyon)
        }

        let lease = documentsFolder.appendingPathComponent("Lease draft.pdf")
        if !fm.fileExists(atPath: lease.path) {
            PareSamples.pdf(to: lease)
        }

        // The demo's Recent list, recorded through the same path a real shrink uses.
        // The entries point at the demo pictures so their thumbnails are real.
        recents = []
        recordRecent(PareRecent(
            name: "Sunset", kind: .image, beforeBytes: 4_100_000, afterBytes: 900_000,
            targetName: "Messages", outputURL: sunset, date: .now.addingTimeInterval(-86_400)
        ))
        recordRecent(PareRecent(
            name: "Lease draft", kind: .pdf, beforeBytes: 12_000_000, afterBytes: 1_800_000,
            targetName: "Mail", outputURL: lease, date: .now.addingTimeInterval(-3_600)
        ))
        recordRecent(PareRecent(
            name: "Canyon sunrise", kind: .image, beforeBytes: 2_300_000, afterBytes: 410_000,
            targetName: "Mail", outputURL: canyon, date: .now
        ))

        // A short clip padded to 48 MB, so it is genuinely over Discord's limit.
        // Kept between launches once it is big enough.
        let clip = documentsFolder.appendingPathComponent("Coast drive.mov")
        if fileSize(clip) < 40_000_000 {
            demoVideoTask = Task.detached(priority: .userInitiated) {
                _ = PareSamples.video(to: clip, seconds: 3, width: 960, height: 540,
                                      bitrate: 34_000_000, padTo: 48_000_000)
            }
        }

        // A second, shorter clip for the "Screen recording" suggestion.
        let screen = documentsFolder.appendingPathComponent("Screen recording.mov")
        if fileSize(screen) < 25_000_000 {
            demoScreenVideoTask = Task.detached(priority: .userInitiated) {
                _ = PareSamples.video(to: screen, seconds: 2, width: 960, height: 540,
                                      bitrate: 26_000_000, padTo: 31_000_000)
            }
        }

        seedDemoSuggestions(coast: clip, screen: screen, photo: canyon, pdf: lease)
    }

    /// Five made-up demo rows. Sizes and dates are fixed; the
    /// pictures are the real demo samples, and tapping loads the matching file.
    private func seedDemoSuggestions(coast: URL, screen: URL, photo: URL, pdf: URL) {
        let now = Date()
        suggestions = [
            PareSuggestion(
                id: "demo:video-yesterday", name: "Video from yesterday", kind: .video,
                bytes: 84_000_000, date: now.addingTimeInterval(-86_400),
                source: .demo(coast), previewURL: coast
            ),
            PareSuggestion(
                id: "demo:coast", name: "Coast drive.mov", kind: .video,
                bytes: 48_000_000, date: now.addingTimeInterval(-3 * 86_400),
                source: .demo(coast), previewURL: coast
            ),
            PareSuggestion(
                id: "demo:screen", name: "Screen recording", kind: .video,
                bytes: 31_000_000, date: now.addingTimeInterval(-5 * 86_400),
                source: .demo(screen), previewURL: screen
            ),
            PareSuggestion(
                id: "demo:lease", name: "Lease scan.pdf", kind: .pdf,
                bytes: 12_000_000, date: now.addingTimeInterval(-2 * 86_400),
                source: .demo(pdf), previewURL: pdf
            ),
            PareSuggestion(
                id: "demo:photo", name: "IMG_4120.HEIC", kind: .image,
                bytes: 7_200_000, date: now.addingTimeInterval(-6 * 86_400),
                source: .demo(photo), previewURL: photo
            )
        ]
    }

    /// Waits for the demo clips if the simulator is still drawing them.
    public func waitForDemoFiles() async {
        await demoVideoTask?.value
        await demoScreenVideoTask?.value
        demoFilesReady = true
    }
}

// MARK: - File size

func fileSize(_ url: URL) -> Int64 {
    let values = try? url.resourceValues(forKeys: [.fileSizeKey])
    return Int64(values?.fileSize ?? 0)
}
