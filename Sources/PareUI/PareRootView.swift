import SwiftUI
import CoreGraphics
import PithCore
import AsciiRevealKit

/// Pare: one sentence you finish by tapping words, then one button that shrinks
/// the file until it fits.
public struct PareRootView: View {
    @Bindable private var model: PareModel

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @ScaledMetric(relativeTo: .title2) private var scaledWordmark: CGFloat = 22
    @ScaledMetric(relativeTo: .footnote) private var scaledSmall: CGFloat = 13
    @ScaledMetric(relativeTo: .body) private var scaledBody: CGFloat = 17

    @State private var showExporter = false
    @State private var shareRecent: PareRecent?

    /// An optional leading button (for example Back) when another app embeds this view.
    private let leading: AnyView?

    public init(model: PareModel) {
        self.model = model
        self.leading = nil
    }

    public init<Leading: View>(model: PareModel, @ViewBuilder leading: () -> Leading) {
        self.model = model
        self.leading = AnyView(leading())
    }

    private var wordmarkSize: CGFloat { min(scaledWordmark, 32) }
    private var smallSize: CGFloat { min(scaledSmall, 18) }
    private var bodySize: CGFloat { min(scaledBody, 24) }

    public var body: some View {
        GeometryReader { geo in
            let width = max(220, geo.size.width - 64)
            ZStack(alignment: .bottom) {
                PareTheme.Color.bg.ignoresSafeArea()

                if typeSize.isAccessibilitySize {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            wordmark
                            Color.clear.frame(height: 20)
                            PareSentenceBlock(model: model, width: width)
                            if showsBottom {
                                bottomSection.padding(.top, 40)
                            }
                            PareBottomControls(model: model, showExporter: $showExporter)
                                .padding(.top, 32)
                        }
                        .padding(.horizontal, 32)
                        .padding(.top, 8)
                        .padding(.bottom, 32)
                    }
                    .scrollIndicators(.hidden)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        wordmark.padding(.top, 6)
                        Color.clear.frame(height: 128)
                        PareSentenceBlock(model: model, width: width)
                        Spacer(minLength: 16)
                        if showsBottom { bottomSection }
                    }
                    .padding(.horizontal, 32)
                    .padding(.bottom, 24)
                    .overlay(alignment: .bottom) {
                        PareBottomControls(model: model, showExporter: $showExporter)
                            .padding(.horizontal, 32)
                            .padding(.bottom, 14)
                    }
                }
            }
        }
        .sheet(isPresented: $model.filePickerOpen) {
            PareFilePickerSheet(model: model)
        }
        .sheet(isPresented: $model.folderPickerOpen) {
            PareFolderPicker(
                onPick: { url in
                    model.folderPickerOpen = false
                    Task { await model.setDownloadsFolder(url) }
                },
                onCancel: { model.folderPickerOpen = false }
            )
        }
        .sheet(isPresented: $showExporter) {
            PareDocumentExporter(urls: model.shareItems()) { showExporter = false }
        }
        .sheet(item: $shareRecent) { recent in
            PareShareSheet(items: [recent.outputURL])
        }
        .overlay(alignment: .top) { notice }
        .environment(\.asciiRevealTheme, PareTheme.asciiReveal)
        .environment(\.asciiRevealConfig, .default)
        .animation(reduceMotion ? .easeOut(duration: 0.2) : PareTheme.fade, value: model.notice)
        .task { await model.refreshSuggestions() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await model.refreshSuggestions() }
        }
    }

    // MARK: Brand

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
        Text("Pare")
            .font(.system(size: wordmarkSize, weight: .bold))
            .tracking(-0.2)
            .foregroundStyle(PareTheme.Color.ink)
            .accessibilityAddTraits(.isHeader)
    }

    private var showsBottom: Bool {
        model.file == nil && !model.isDone
    }

    private var showsPhotoSetup: Bool {
        !model.isDemo && !model.photoAccess.isGranted && model.photoAccess != .unavailable
    }

    private var showsFolderSetup: Bool {
        !model.isDemo && !model.hasDownloadsFolder
    }

    private var showsEmptyStatus: Bool {
        model.suggestions.isEmpty && model.recents.isEmpty
            && !showsPhotoSetup && !showsFolderSetup && !model.photoAccess.isLimited
    }

    // MARK: Bottom section

    private var bottomSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !model.suggestions.isEmpty {
                sectionHeader("Worth shrinking")
                ForEach(Array(model.suggestions.enumerated()), id: \.element.id) { index, suggestion in
                    suggestionRow(suggestion, index: index)
                }
                if model.photoAccess.isLimited {
                    chooseMorePhotosRow
                }
            }

            if !model.recents.isEmpty {
                if !model.suggestions.isEmpty { Color.clear.frame(height: 26) }
                sectionHeader("Recent")
                recentRows
            }

            if showsPhotoSetup || showsFolderSetup || showsEmptyStatus
                || (model.photoAccess.isLimited && model.suggestions.isEmpty) {
                if !model.suggestions.isEmpty || !model.recents.isEmpty {
                    Color.clear.frame(height: 22)
                }
                if showsPhotoSetup { photoSetupRow }
                if showsFolderSetup { folderSetupRow }
                if model.photoAccess.isLimited && model.suggestions.isEmpty {
                    chooseMorePhotosRow
                }
                if showsEmptyStatus { emptyStatusRow }
            }
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: smallSize))
            .foregroundStyle(PareTheme.Color.ink2)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: Worth shrinking

    private func suggestionRow(_ suggestion: PareSuggestion, index: Int) -> some View {
        Button {
            Task { await model.loadSuggestion(suggestion) }
        } label: {
            HStack(alignment: .center, spacing: 14) {
                if model.exportingSuggestionID == suggestion.id {
                    PareLoadingThumb(size: 28)
                } else {
                    PareSuggestionThumb(suggestion: suggestion, size: 28,
                                        reloadToken: model.demoFilesReady ? 1 : 0)
                }
                (Text(suggestion.name).foregroundColor(PareTheme.Color.ink)
                    + Text(PareSuggestionText.detail(bytes: suggestion.bytes, date: suggestion.date,
                                                     now: .now, inCloud: suggestion.inCloud))
                        .foregroundColor(PareTheme.Color.ink2))
                    .font(.system(size: smallSize))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 15)
            .contentShape(Rectangle())
            .overlay(alignment: .top) {
                if index > 0 {
                    Rectangle()
                        .fill(PareTheme.Color.line)
                        .frame(height: 1)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(model.exportingSuggestionID != nil)
        .accessibilityLabel(suggestionAccessibilityLabel(suggestion))
        .accessibilityHint(suggestion.inCloud
            ? "This file is in iCloud"
            : "Loads it into the sentence")
    }

    private func suggestionAccessibilityLabel(_ suggestion: PareSuggestion) -> String {
        let size = ByteSize.string(suggestion.bytes)
        if suggestion.inCloud { return "\(suggestion.name), \(size), in iCloud" }
        return "\(suggestion.name), \(size), \(PareSuggestionText.age(suggestion.date, now: .now))"
    }

    // MARK: Sources

    private var photoSetupRow: some View {
        Button {
            switch model.photoAccess {
            case .notDetermined:
                Task { await model.requestPhotoAccess() }
            default:
                model.openSettings()
            }
        } label: {
            setupRowLabel(
                symbol: "photo.on.rectangle",
                title: model.photoAccess == .notDetermined
                    ? "Show big photos and videos"
                    : "Photos access is off",
                detail: model.photoAccess == .notDetermined ? nil : " · Settings"
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(model.photoAccess == .notDetermined
            ? "Show big photos and videos"
            : "Photos access is off. Opens Settings")
    }

    private var folderSetupRow: some View {
        Button {
            model.folderPickerOpen = true
        } label: {
            setupRowLabel(symbol: "folder", title: "Pick your Downloads folder", detail: nil)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Pick your Downloads folder")
    }

    private var chooseMorePhotosRow: some View {
        Button {
            model.chooseMorePhotos()
        } label: {
            Text("Choose more photos")
                .font(.system(size: smallSize))
                .foregroundStyle(PareTheme.Color.ink2)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Choose more photos")
    }

    @ViewBuilder
    private var emptyStatusRow: some View {
        if model.suggestionsLoading {
            PareSuggestionSkeleton(textSize: smallSize)
        } else {
            PareEmptyScan(textSize: smallSize)
        }
    }

    private func setupRowLabel(symbol: String, title: String, detail: String?) -> some View {
        HStack(alignment: .center, spacing: 14) {
            setupIcon(symbol)
            (Text(title).foregroundColor(PareTheme.Color.ink)
                + Text(detail ?? "").foregroundColor(PareTheme.Color.ink2))
                .font(.system(size: smallSize))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 15)
        .contentShape(Rectangle())
        .overlay(alignment: .top) {
            if showsPhotoSetup && symbol == "folder" {
                Rectangle()
                    .fill(PareTheme.Color.line)
                    .frame(height: 1)
            }
        }
    }

    private func setupIcon(_ symbol: String) -> some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(PareTheme.Color.surface)
            .frame(width: 28, height: 28)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(PareTheme.Color.ink2)
            }
            .accessibilityHidden(true)
    }

    // MARK: Recent

    private var recentRows: some View {
        ForEach(Array(model.recents.enumerated()), id: \.element.id) { index, recent in
            Button {
                shareRecent = recent
            } label: {
                HStack(alignment: .center, spacing: 14) {
                    PareRecentThumb(recent: recent, size: 28)
                    (Text(recent.name).foregroundColor(PareTheme.Color.ink)
                        + Text(detail(for: recent)).foregroundColor(PareTheme.Color.ink2))
                        .font(.system(size: smallSize))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 15)
                .contentShape(Rectangle())
                .overlay(alignment: .top) {
                    if index > 0 {
                        Rectangle()
                            .fill(PareTheme.Color.line)
                            .frame(height: 1)
                    }
                }
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button("Share") { shareRecent = recent }
                Button("Remove from recents", role: .destructive) {
                    model.removeRecent(id: recent.id)
                }
            }
            .accessibilityLabel("\(recent.name), \(ByteSize.string(recent.beforeBytes)) to \(ByteSize.string(recent.afterBytes)), for \(recent.targetName)")
            .accessibilityHint("Shares the shrunken file")
        }
    }

    private func detail(for recent: PareRecent) -> String {
        " · \(ByteSize.string(recent.beforeBytes)) → \(ByteSize.string(recent.afterBytes)), for \(recent.targetName)"
    }

    // MARK: Notice

    @ViewBuilder
    private var notice: some View {
        if let text = model.notice {
            Text(text)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(PareTheme.Color.ink)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(PareTheme.Color.surface, in: Capsule())
                .overlay { Capsule().strokeBorder(PareTheme.Color.hairline, lineWidth: 0.5) }
                .padding(.top, 8)
                .transition(.opacity)
        }
    }
}

// MARK: - Bottom controls

/// Its own view so a change of picker state reliably refreshes what sits at the
/// bottom (the arrow hides while the target picker is open).
private struct PareBottomControls: View {
    @Bindable var model: PareModel
    @Binding var showExporter: Bool

    @ScaledMetric(relativeTo: .body) private var scaledBody: CGFloat = 17
    @ScaledMetric(relativeTo: .footnote) private var scaledSmall: CGFloat = 13

    private var bodySize: CGFloat { min(scaledBody, 24) }
    private var smallSize: CGFloat { min(scaledSmall, 18) }

    @ViewBuilder
    var body: some View {
        if model.isDone {
            doneControls
        } else if let file = model.file {
            if model.alreadyFits {
                shareButton(items: [file.url])
            } else if !model.targetPickerOpen {
                goControls
            }
        }
    }

    private var goControls: some View {
        HStack(alignment: .center, spacing: 16) {
            if let about = aboutText {
                Text("about \(about)")
                    .font(.system(size: smallSize))
                    .foregroundStyle(PareTheme.Color.ink2)
                    .accessibilityLabel("About \(about)")
            }
            Spacer(minLength: 0)
            goButton
        }
    }

    private var aboutText: String? {
        model.aboutBytes.map(ByteSize.string)
    }

    private var goButton: some View {
        Button {
            model.shrink()
        } label: {
            ZStack {
                Circle()
                    .fill(PareTheme.Color.accent)
                if model.isRunning {
                    Circle()
                        .trim(from: 0, to: min(max(model.progress, 0), 1))
                        .stroke(Color.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(10)
                        .animation(.linear(duration: 0.15), value: model.progress)
                } else {
                    Image(systemName: "arrow.right")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 72, height: 72)
            .contentShape(Circle())
        }
        .buttonStyle(ParePressStyle())
        .accessibilityLabel(model.isRunning
            ? "Shrinking, \(Int(model.progress * 100)) percent"
            : "Shrink to fit \(model.target.name)")
    }

    private var doneControls: some View {
        VStack(spacing: 12) {
            HStack(spacing: 0) {
                Button {
                    model.startOver()
                } label: {
                    doneTextLabel("Shrink another")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Shrink another")

                saveMenu
            }
            // The controls container already insets by 32; −8 leaves the pair at 24.
            .padding(.horizontal, -8)

            shareButton(items: model.shareItems())
        }
    }

    private func doneTextLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(PareTheme.Color.ink2)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
    }

    private var saveMenu: some View {
        Menu {
            if let file = model.file, file.kind == .image || file.kind == .video {
                Button("Save to Photos") {
                    Task {
                        let saved = await pareSaveToPhotos(model.shareItems())
                        model.showNotice(saved ? "Saved to Photos" : "Couldn’t save to Photos")
                    }
                }
            }
            Button("Save to Files") { showExporter = true }
        } label: {
            doneTextLabel("Save")
        }
        .accessibilityLabel("Save")
    }

    private func shareButton(items: [URL]) -> some View {
        ShareLink(items: items) {
            Text("Share")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(PareTheme.Color.onAccent)
                .frame(maxWidth: .infinity)
                .frame(height: 58)
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(PareTheme.Color.accent)
                )
                .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(ParePressStyle())
        .accessibilityLabel("Share")
    }
}

// MARK: - Shared bits

struct ParePressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(PareTheme.spring, value: configuration.isPressed)
    }
}

/// A 28 pt suggestion tile: a Photos thumbnail, a file's own thumbnail (with
/// the Downloads folder's security scope held while reading), or a glyph.
private struct PareSuggestionThumb: View {
    let suggestion: PareSuggestion
    let size: CGFloat
    var reloadToken = 0

    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFill()
            } else {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(PareTheme.Color.surface)
                    .overlay {
                        Image(systemName: symbol)
                            .font(.system(size: size * 0.43, weight: .regular))
                            .foregroundStyle(PareTheme.Color.ink2)
                    }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .task(id: "\(suggestion.id)|\(reloadToken)") {
            switch suggestion.source {
            case .photo(let identifier):
                image = await PareSuggestionImages.photo(
                    localIdentifier: identifier,
                    pixels: size * 4
                )
            case .file, .demo:
                guard let url = suggestion.previewURL else { return }
                let scope = suggestion.securityScope
                let scoped = scope?.startAccessingSecurityScopedResource() ?? false
                defer { if scoped { scope?.stopAccessingSecurityScopedResource() } }
                image = await PareThumbnails.load(
                    for: url,
                    kind: suggestion.kind,
                    maxSize: CGSize(width: size * 4, height: size * 4)
                )
            }
        }
        .accessibilityHidden(true)
    }

    private var symbol: String {
        switch suggestion.kind {
        case .image: return "photo"
        case .video: return "film"
        case .audio: return "waveform"
        case .pdf: return "doc"
        case .subtitles: return "captions.bubble"
        case .other: return "doc"
        }
    }
}

/// A 28 pt recent tile: the output file's real thumbnail when it is still on
/// disk, otherwise a glyph for the file's kind.
private struct PareRecentThumb: View {
    let recent: PareRecent
    let size: CGFloat

    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFill()
            } else {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(PareTheme.Color.surface)
                    .overlay {
                        Image(systemName: symbol)
                            .font(.system(size: size * 0.43, weight: .regular))
                            .foregroundStyle(PareTheme.Color.ink2)
                    }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .task(id: recent.outputURL) {
            guard FileManager.default.fileExists(atPath: recent.outputURL.path) else { return }
            image = await PareThumbnails.load(
                for: recent.outputURL,
                kind: recent.kind,
                maxSize: CGSize(width: size * 4, height: size * 4)
            )
        }
        .accessibilityHidden(true)
    }

    private var symbol: String {
        switch recent.kind {
        case .image: return "photo"
        case .video: return "film"
        case .audio: return "waveform"
        case .pdf: return "doc"
        case .subtitles: return "captions.bubble"
        case .other: return "doc"
        }
    }
}

public struct PareEmptyScan: View {
    let textSize: CGFloat
    public init(textSize: CGFloat = 13) { self.textSize = textSize }
    public var body: some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(PareTheme.Color.surface)
                .frame(width: 28, height: 28)
                .overlay {
                    Image(systemName: "photo.on.rectangle")
                        .font(.system(size: 12.5))
                        .foregroundStyle(PareTheme.Color.ink2)
                }
            Text("No big recent files to shrink.")
                .font(.system(size: textSize))
                .foregroundStyle(PareTheme.Color.ink2)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 15)
        .accessibilityElement(children: .combine)
    }
}

/// The "Worth shrinking" list in its real layout while the scan runs: the header,
/// then rows shaped like suggestions, each line held as ASCII glyphs.
public struct PareSuggestionSkeleton: View {
    /// Row templates with the rhythm of real suggestion rows, short enough that the
    /// monospaced glyphs fit one line on a 390 pt phone.
    public static let rows = [
        "IMG_0002.MOV · 50.0 MB · today",
        "IMG_0001.HEIC · 9.0 MB · today",
        "Screen.mov · 31.0 MB · today"
    ]

    /// Generic placeholder glyphs used while scanning so neither live shimmer nor
    /// Reduce Motion ever displays fake filenames before the scan finishes.
    public static let placeholderRows = [
        "············ · ···· · ·····",
        "············· · ··· · ·····",
        "·········· · ···· · ·····"
    ]

    let textSize: CGFloat

    public init(textSize: CGFloat = 13) {
        self.textSize = textSize
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Looking for big recent files…")
                .font(.system(size: textSize))
                .foregroundStyle(PareTheme.Color.ink2)
                .padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
            ForEach(Array(Self.placeholderRows.enumerated()), id: \.offset) { index, template in
                HStack(alignment: .center, spacing: 14) {
                    PareLoadingThumb(size: 28)
                    AsciiRevealText(
                        text: template,
                        loading: true,
                        loadingTemplate: template,
                        loadingLabel: "Looking for big recent files",
                        font: .system(size: textSize)
                    )
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 15)
                .overlay(alignment: .top) {
                    if index > 0 {
                        Rectangle()
                            .fill(PareTheme.Color.line)
                            .frame(height: 1)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Looking for big recent files")
    }
}

/// A 28 pt thumb slot held by ASCII glyphs while a file loads, in place of a spinner.
public struct PareLoadingThumb: View {
    let size: CGFloat

    public init(size: CGFloat = 28) {
        self.size = size
    }

    public var body: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(PareTheme.Color.loadingSurface)
            .frame(width: size, height: size)
            .overlay {
                AsciiRevealText(
                    text: "::",
                    loading: true,
                    loadingTemplate: "::",
                    loadingLabel: "Loading",
                    font: .system(size: 11, design: .monospaced)
                )
            }
            .accessibilityHidden(true)
    }
}
