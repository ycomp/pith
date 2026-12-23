import SwiftUI
import Observation
import PhotosUI
import UniformTypeIdentifiers
import PithCore
import PithEngine

#if os(iOS)
import PhotosUI
import UIKit
#elseif os(macOS)
import AppKit
#endif

// MARK: - Toast

@MainActor
@Observable
final class ToastCenter {
    var text: String?
    var undo: (() -> Void)?

    private var dismissTask: Task<Void, Never>?
    /// Runs once the current Undo can no longer be tapped.
    private var expire: (() -> Void)?

    func show(_ text: String, undo: (() -> Void)? = nil, onExpire: (() -> Void)? = nil) {
        finishPending()
        expire = onExpire
        self.text = text
        self.undo = undo
        dismissTask?.cancel()
        let duration: UInt64 = undo == nil ? 1_600_000_000 : 4_000_000_000
        dismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: duration)
            guard !Task.isCancelled else { return }
            self?.text = nil
            self?.undo = nil
            self?.finishPending()
        }
    }

    /// Takes the current Undo, so it runs once and its expiry never does.
    func performUndo() {
        let action = undo
        dismissTask?.cancel()
        expire = nil
        text = nil
        undo = nil
        action?()
    }

    private func finishPending() {
        let action = expire
        expire = nil
        action?()
    }
}

struct ToastView: View {
    let text: String
    var undo: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            Text(text)
                .font(.footnote.weight(.medium))
                .foregroundStyle(Pith.Color.bg)
            if let undo {
                Button("Undo", action: undo)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Pith.Color.bg)
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Capsule().fill(Pith.Color.ink))
        .accessibilityElement(children: .combine)
    }
}

/// Provides the toast center and shows its toast at the bottom of this layer.
private struct ToastHost: ViewModifier {
    let toasts: ToastCenter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .environment(toasts)
            .overlay(alignment: .bottom) {
                if let text = toasts.text {
                    ToastView(text: text, undo: toasts.undo == nil ? nil : { toasts.performUndo() })
                        .padding(.bottom, 12)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? .easeInOut(duration: 0.2) : Pith.spring, value: toasts.text)
    }
}

extension View {
    func pithToasts(_ toasts: ToastCenter) -> some View { modifier(ToastHost(toasts: toasts)) }
}

// MARK: - Root

public struct PithRootView: View {
    @State private var model: PithModel
    @State private var toasts = ToastCenter()

    /// An optional leading button (for example Back) when another app embeds this view.
    private let leading: AnyView?

    public init(model: PithModel) {
        _model = State(initialValue: model)
        self.leading = nil
    }

    public init<Leading: View>(model: PithModel, @ViewBuilder leading: () -> Leading) {
        _model = State(initialValue: model)
        self.leading = AnyView(leading())
    }

    public var body: some View {
        HomeView(model: model, leading: leading)
            .background(Pith.Color.bg.ignoresSafeArea())
            .pithToasts(toasts)
            .modifier(FilePresentation(model: model, toasts: toasts))
    }
}

/// A file opens full screen. macOS has no `fullScreenCover`, so it gets a sheet.
private struct FilePresentation: ViewModifier {
    let model: PithModel
    let toasts: ToastCenter

    private var binding: Binding<Bool> {
        Binding(
            get: { model.sheetOpen },
            set: { if !$0 { model.close() } }
        )
    }

    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .fullScreenCover(isPresented: binding, onDismiss: { model.clearSelection() }) {
                // A cover doesn't inherit environment set below it, so it gets the toasts too.
                FileSheet(model: model)
                    .pithToasts(toasts)
            }
        #else
        content
            .sheet(isPresented: binding, onDismiss: { model.clearSelection() }) {
                FileSheet(model: model)
                    .pithToasts(toasts)
            }
        #endif
    }
}

// MARK: - Home

struct HomeView: View {
    @Bindable var model: PithModel
    var leading: AnyView? = nil
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme

    @State private var showFiles = false
    @State private var pasteGate = PasteGate()
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var dropTargeted = false

    var body: some View {
        GeometryReader { geo in
            let side = max(160, min(340, geo.size.width - 48))
            if typeSize.isAccessibilitySize {
                ScrollView {
                    VStack(alignment: .leading, spacing: 32) {
                        wordmark
                        well(side: side)
                        recentSection
                    }
                    .padding(.horizontal, 32)
                    .padding(.top, 8)
                    .padding(.bottom, 32)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                // The well sits below centre; the extra gap grows with the screen.
                let push = min(105, max(0, (geo.size.height - 660) * 0.52))
                VStack(alignment: .leading, spacing: 0) {
                    wordmark
                    Spacer(minLength: 16)
                    Color.clear.frame(height: push)
                    well(side: side)
                        .frame(maxWidth: .infinity)
                    Spacer(minLength: 24)
                    recentSection
                }
                .padding(.top, 8)
                .padding(.bottom, 24)
                .padding(.horizontal, 32)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .background(Pith.Color.bg.ignoresSafeArea())
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result {
                Task { await model.importFiles(urls) }
            }
        }
        .onChange(of: photoItems) { _, items in
            guard !items.isEmpty else { return }
            Task { await loadPhotos(items) }
        }
    }

    @ViewBuilder
    private var wordmark: some View {
        if let leading {
            HStack(alignment: .center, spacing: 8) {
                leading
                wordmarkText
            }
        } else {
            wordmarkText
        }
    }

    private var wordmarkText: some View {
        Text("Kiln")
            .font(.title2.weight(.bold))
            .tracking(-0.2)
            .foregroundStyle(Pith.Color.ink)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: Well

    private func well(side: CGFloat) -> some View {
        let radius: CGFloat = 44
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return ZStack {
            shape.fill(Pith.Color.well)

            // Warm pooled light at the bottom; it rises while a drag hovers.
            RadialGradient(
                colors: [
                    Pith.Color.accent.opacity((dropTargeted ? 0.20 : 0.10) * (scheme == .light ? 0.6 : 1)),
                    Pith.Color.accent.opacity(0)
                ],
                center: UnitPoint(x: 0.5, y: 1.0),
                startRadius: 0,
                endRadius: side * 0.67
            )
            .animation(.easeInOut(duration: 0.2), value: dropTargeted)

            KilnInnerShadow(
                radius: radius,
                color: scheme == .dark ? .black.opacity(0.8) : .white.opacity(0.9)
            )

            // 1 pt top inner highlight, then the faint all-round hairline.
            shape
                .strokeBorder(
                    scheme == .dark ? Color.white.opacity(0.06) : Color.white.opacity(0.75),
                    lineWidth: 1
                )
                .mask(
                    LinearGradient(
                        colors: [.black, .clear],
                        startPoint: .top,
                        endPoint: .center
                    )
                )

            shape
                .strokeBorder(Pith.Color.hairline.opacity(0.55), lineWidth: 0.5)

            VStack(spacing: 24) {
                Text("Drop, paste or pick")
                    .font(.title2.weight(.semibold))
                    .tracking(-0.3)
                    .foregroundStyle(Pith.Color.ink)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)

                picker(maxWidth: min(264, side - 56))
            }
            .padding(.horizontal, 24)
        }
        .frame(width: side, height: side)
        .clipShape(shape)
        .contentShape(shape)
        .onDrop(of: [.fileURL, .image, .movie], isTargeted: $dropTargeted) { providers in
            handleDrop(providers)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Drop, paste or pick a file")
    }

    private func picker(maxWidth: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return HStack(spacing: 0) {
            PhotosPicker(
                selection: $photoItems,
                maxSelectionCount: 50,
                matching: .any(of: [.images, .videos])
            ) {
                segment("Photos", symbol: "photo")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Photos, pick photos or videos")

            segmentDivider

            Button {
                showFiles = true
            } label: {
                segment("Files", symbol: "folder")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Files, any file")

            segmentDivider

            Button {
                paste()
            } label: {
                segment("Paste", symbol: "doc.on.clipboard")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Paste, from clipboard")
        }
        .frame(width: maxWidth, height: 60)
        .background(Pith.Color.segmentFill, in: shape)
        .overlay(shape.strokeBorder(Pith.Color.segmentStroke, lineWidth: 1))
        .clipShape(shape)
    }

    // PhotosPicker's label closure is nonisolated on macOS, so this builder is too.
    nonisolated private func segment(_ title: String, symbol: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .regular))
                .frame(width: 24, height: 24)
            Text(title)
                .font(.footnote)
                .minimumScaleFactor(0.7)
                .lineLimit(1)
        }
        .foregroundStyle(Pith.Color.ink2)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }

    private var segmentDivider: some View {
        Rectangle()
            .fill(Pith.Color.segmentStroke)
            .frame(width: 1)
            .accessibilityHidden(true)
    }

    // MARK: Recent

    @ViewBuilder
    private var recentSection: some View {
        if !model.recents.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text("Recent")
                    .font(.footnote)
                    .foregroundStyle(Pith.Color.ink2)
                    .accessibilityAddTraits(.isHeader)

                if typeSize.isAccessibilitySize {
                    // At accessibility sizes names wrap beside a small thumbnail instead of truncating.
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(model.recents) { item in
                            RecentCard(model: model, item: item)
                        }
                    }
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 11) {
                            ForEach(model.recents) { item in
                                RecentCard(model: model, item: item)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: Actions

    private func loadPhotos(_ items: [PhotosPickerItem]) async {
        // Stage every picked item, then import once so a multi-selection stays one selection.
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("kiln-photos-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        var urls: [URL] = []
        for (index, item) in items.enumerated() {
            guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
            let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
            let name = items.count == 1 ? "Photo.\(ext)" : "Photo \(index + 1).\(ext)"
            let url = folder.appendingPathComponent(name)
            if (try? data.write(to: url)) != nil { urls.append(url) }
        }
        photoItems = []
        if !urls.isEmpty {
            await model.importFiles(urls)
        }
    }

    private func paste() {
        #if os(iOS)
        // Reading the clipboard can block for seconds (another device, the paste prompt), so it stays off the main thread.
        // A paste that arrives after another file was opened is dropped, so it can't replace that file.
        pasteGate.paste(read: { () -> (Data?, [URL]) in
            let board = UIPasteboard.general
            if let data = board.image?.pngData() { return (data, []) }
            return (nil, board.urls ?? [])
        }, isLate: { model.sheetOpen }) { data, urls in
            if let data {
                await model.importData(data, suggestedName: "Pasted image.png")
            } else if !urls.isEmpty {
                await model.importFiles(urls)
            } else {
                toasts.show("Nothing to paste")
            }
        }
        #else
        toasts.show("Nothing to paste")
        #endif
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !providers.isEmpty else { return false }
        Task {
            let urls = await Self.droppedURLs(from: providers)
            guard !urls.isEmpty else {
                toasts.show("Couldn't read that file")
                return
            }
            await model.importFiles(urls)
        }
        return true
    }

    private static func droppedURLs(from providers: [NSItemProvider]) async -> [URL] {
        var result: [URL] = []
        for provider in providers {
            if let url = await droppedURL(from: provider) {
                result.append(url)
            }
        }
        return result
    }

    private static func droppedURL(from provider: NSItemProvider) async -> URL? {
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            if let url = await fileURL(from: provider) { return url }
        }
        for type in [UTType.image, UTType.movie, UTType.video, UTType.data]
        where provider.hasItemConformingToTypeIdentifier(type.identifier) {
            if let url = await copyData(from: provider, type: type) { return url }
        }
        return nil
    }

    private static func fileURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let data = item as? Data {
                    if let url = URL(dataRepresentation: data, relativeTo: nil) {
                        continuation.resume(returning: url)
                        return
                    }
                    if let text = String(data: data, encoding: .utf8), let url = URL(string: text) {
                        continuation.resume(returning: url)
                        return
                    }
                }
                if let url = item as? URL {
                    continuation.resume(returning: url)
                    return
                }
                if let text = item as? String, let url = URL(string: text) {
                    continuation.resume(returning: url)
                    return
                }
                continuation.resume(returning: nil)
            }
        }
    }

    private static func copyData(from provider: NSItemProvider, type: UTType) async -> URL? {
        let registered = provider.registeredTypeIdentifiers
            .compactMap { UTType($0) }
            .first { $0.conforms(to: type) } ?? type
        let ext = registered.preferredFilenameExtension ?? "dat"
        let suggested = provider.suggestedName ?? "Dropped file"
        let base = suggested.contains(".") ? suggested : "\(suggested).\(ext)"
        let name = "kiln-drop-\(UUID().uuidString)-\(base)"
        return await withCheckedContinuation { continuation in
            provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in
                guard let data else {
                    continuation.resume(returning: nil)
                    return
                }
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
                do {
                    try data.write(to: url)
                    continuation.resume(returning: url)
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}

// MARK: - Recent card

private struct RecentCard: View {
    let model: PithModel
    let item: RecentItem
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var thumbnail: CGImage?

    private var big: Bool { typeSize.isAccessibilitySize }

    var body: some View {
        Group {
            if big {
                HStack(alignment: .top, spacing: 14) {
                    thumbnailView(size: 56, radius: 12)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Pith.Color.ink)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(meta)
                            .font(.footnote)
                            .foregroundStyle(Pith.Color.ink2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    thumbnailView(size: 88, radius: 18)

                    Text(item.title)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Pith.Color.ink)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.top, 10)

                    Text(meta)
                        .font(.footnote)
                        .foregroundStyle(Pith.Color.ink2)
                        .lineLimit(1)
                        .padding(.top, 3)
                }
                .frame(width: 118, alignment: .leading)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { open() }
        .contextMenu {
            Button {
                open()
            } label: {
                Label("Open", systemImage: "arrow.up.forward.app")
            }
            if !model.outputURLs(item).isEmpty {
                ShareLink(items: model.outputURLs(item)) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            }
            Button(role: .destructive) {
                delete()
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.title), \(meta)")
        .accessibilityAddTraits(.isButton)
        .task(id: item.id) {
            guard let url = model.outputURLs(item).first else { return }
            thumbnail = await ThumbnailLoader.load(
                for: url,
                kind: item.kind,
                maxSize: CGSize(width: 264, height: 264)
            )
        }
    }

    private func thumbnailView(size: CGFloat, radius: CGFloat) -> some View {
        Group {
            if let thumbnail {
                Image(decorative: thumbnail, scale: 1)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .regular))
                    .foregroundStyle(Pith.Color.ink2)
            }
        }
        .frame(width: size, height: size)
        .background(Pith.Color.fill)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    private var symbol: String {
        switch item.kind {
        case .image: return "photo"
        case .video: return "film"
        case .audio: return "waveform"
        case .pdf: return "doc.text"
        case .subtitles: return "captions.bubble"
        case .other: return "doc"
        }
    }

    private var meta: String {
        var parts: [String] = []
        if let format = Format.detect(fileExtension: (item.title as NSString).pathExtension) {
            parts.append(format.displayName)
        } else if let last = item.summary.components(separatedBy: "→").last {
            let trimmed = last.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { parts.append(trimmed) }
        }
        if item.beforeBytes > 0, item.afterBytes < item.beforeBytes {
            let saved = Double(item.beforeBytes - item.afterBytes) / Double(item.beforeBytes)
            parts.append("\u{2212}\(Int((saved * 100).rounded()))%")
        }
        if parts.isEmpty { parts.append(item.summary) }
        return parts.joined(separator: " · ")
    }

    private func open() {
        let urls = model.outputURLs(item)
        let url = urls.first ?? model.root
        let format = Format.detect(fileExtension: (item.title as NSString).pathExtension)
        let detail = ByteSize.string(item.afterBytes)
        let info = DoneInfo(
            outputs: urls,
            text: nil,
            beforeBytes: item.beforeBytes,
            afterBytes: item.afterBytes,
            title: item.title,
            subtitle: ByteSize.change(from: item.beforeBytes, to: item.afterBytes)
        )
        model.selection = [
            PickedFile(url: url, name: item.title, format: format, bytes: item.afterBytes, detail: detail)
        ]
        model.phase = .done(info)
    }

    private func delete() {
        let removed = item
        model.delete(removed)
        toasts.show(
            "Deleted",
            undo: { model.restore(removed) },
            onExpire: { model.purge(removed) }
        )
    }
}

// MARK: - Previews

#Preview("Home, empty") {
    PithRootView(model: PithModel(root: FileManager.default.temporaryDirectory.appendingPathComponent("kiln-preview-empty")))
}

#Preview("Home, seeded") {
    PithRootView(model: PithModel(root: FileManager.default.temporaryDirectory.appendingPathComponent("kiln-preview-demo"), demo: true))
}
