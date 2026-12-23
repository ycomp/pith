import SwiftUI
import ImageIO
import UniformTypeIdentifiers
import PithCore
import PithEngine

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// MARK: - Routes

enum FileRoute: Hashable {
    case tool(Tool)
    case allTools
}

// MARK: - File screen

/// A file is open: the hero and its light, then the format dial, tools and action.
public struct FileSheet: View {
    let model: PithModel

    @Environment(ToastCenter.self) private var toasts
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var path = NavigationPath()
    @State private var showOptions = false
    @State private var showExporter = false

    @State private var formatPosition: CGFloat = 0
    @State private var sizePosition: CGFloat = 0
    @State private var compressMode = false

    @State private var thumbnail: CGImage?
    @State private var glowColors: KilnGlowColors = .warm
    @State private var glowStrength: Double = 0
    @State private var appeared = false
    @State private var hasAppeared = false
    @State private var didHandleToolArg = false

    @State private var estimateBytes: Int64?
    @State private var breathTask: Task<Void, Never>?

    public init(model: PithModel) {
        self.model = model
    }

    // MARK: Derived state

    private var file: PickedFile? { model.selection.first }
    private var inputKind: FileKind { file?.format?.kind ?? .other }
    private var isImage: Bool { inputKind == .image }

    private var isDone: Bool { if case .done = model.phase { return true }; return false }
    private var isRunning: Bool { if case .running = model.phase { return true }; return false }
    private var isFailed: Bool { if case .failed = model.phase { return true }; return false }

    private var doneInfo: DoneInfo? {
        if case .done(let info) = model.phase { return info }
        return nil
    }

    private var textResult: String? {
        guard let info = doneInfo, info.outputs.isEmpty, let text = info.text, !text.isEmpty else { return nil }
        return text
    }

    private var formats: [Format] { Self.arrangedFormats(model.outputs()) }
    private var defaultFormatIndex: Int { formats.isEmpty ? 0 : min(2, formats.count - 1) }

    private var currentFormat: Format? {
        guard !formats.isEmpty else { return nil }
        let index = max(0, min(formats.count - 1, Int(formatPosition.rounded())))
        return formats[index]
    }

    private var beforeBytes: Int64 {
        model.selection.reduce(Int64(0)) { $0 + $1.bytes }
    }

    // MARK: Sizes

    private struct SizeTarget: Identifiable, Equatable {
        let label: String
        let bytes: Int64?
        let note: String
        var id: String { label }
    }

    private var sizeTargets: [SizeTarget] {
        var list = [SizeTarget(label: "Original", bytes: nil, note: "Original · full size, top quality")]
        let candidates: [(Int64, String, String)] = [
            (1_000_000, "1 MB", "1 MB · easy to email"),
            (500_000, "500 KB", "500 KB · looks the same on a phone"),
            (200_000, "200 KB", "200 KB · fine for messages"),
            (100_000, "100 KB", "100 KB · small, softer")
        ]
        for (bytes, label, note) in candidates where beforeBytes <= 0 || bytes < beforeBytes {
            list.append(SizeTarget(label: label, bytes: bytes, note: note))
        }
        return list
    }

    private var currentSizeTarget: SizeTarget {
        let targets = sizeTargets
        let index = max(0, min(targets.count - 1, Int(sizePosition.rounded())))
        return targets[index]
    }

    /// Compression starts at 200 KB, a common size to send.
    private var defaultSizeIndex: Int {
        let targets = sizeTargets
        if let index = targets.firstIndex(where: { $0.label == "200 KB" }) { return index }
        return max(0, targets.count - 1)
    }

    private var dialLabels: [String] {
        compressMode ? sizeTargets.map(\.label) : formats.map(\.displayName)
    }

    private var dialPosition: CGFloat { compressMode ? sizePosition : formatPosition }

    private var selectedStep: Int { Int(dialPosition.rounded()) }

    // MARK: Sizes shown in the name line

    private var displayBytes: Int64 {
        switch model.phase {
        case .done(let info):
            return info.afterBytes
        case .running(let progress, _):
            let target: Int64
            if compressMode {
                target = currentSizeTarget.bytes ?? beforeBytes
            } else {
                target = estimateBytes ?? beforeBytes
            }
            return beforeBytes + Int64((Double(target - beforeBytes) * progress).rounded())
        default:
            return beforeBytes
        }
    }

    private var nameLine: String {
        guard let file else { return "" }
        if model.selection.count > 1 {
            return "\(file.name) +\(model.selection.count - 1)"
        }
        return file.name
    }

    private var detailLine: String {
        guard let file else { return "" }
        let parts = file.detail.components(separatedBy: " · ")
        let middle = parts.count > 2 ? parts.dropFirst().dropLast().joined(separator: " · ") : ""
        return middle.isEmpty ? ByteSize.string(displayBytes) : "\(middle) · \(ByteSize.string(displayBytes))"
    }

    // MARK: Notes

    private var noteText: String {
        if let info = doneInfo {
            return doneNote(info)
        }
        if isFailed { return "" }
        if compressMode {
            return currentSizeTarget.note
        }
        guard let format = currentFormat else { return "" }
        guard let estimateBytes, estimateBytes > 0 else { return format.hint }
        return "about \(ByteSize.string(estimateBytes)) · \(lowerFirst(format.hint))"
    }

    private func doneNote(_ info: DoneInfo) -> String {
        var parts: [String] = []
        if let url = info.outputs.first,
           let format = Format.detect(fileExtension: url.pathExtension) {
            parts.append(format.displayName)
        }
        parts.append(ByteSize.string(info.afterBytes))
        let change = ByteSize.change(from: info.beforeBytes, to: info.afterBytes)
        if change != "Same size" {
            parts.append(change)
        }
        return parts.joined(separator: " · ")
    }

    private func lowerFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.lowercased() + text.dropFirst()
    }

    private var showsOptions: Bool {
        switch inputKind {
        case .image, .video, .audio: return true
        default: return false
        }
    }

    // MARK: Body

    public var body: some View {
        NavigationStack(path: $path) {
            GeometryReader { geo in
                let heroWidth = max(120, geo.size.width - 100)
                let heroHeight = heroWidth * 0.75
                ZStack(alignment: .topLeading) {
                    Pith.Color.bg
                        .ignoresSafeArea()

                    VStack(spacing: 0) {
                        if dynamicTypeSize.isAccessibilitySize {
                            ScrollView {
                                fileContent(width: geo.size.width, heroWidth: heroWidth, heroHeight: heroHeight)
                                    .padding(.bottom, 58 + geo.safeAreaInsets.bottom + 16)
                            }
                            .overlay(alignment: .bottom) {
                                LinearGradient(
                                    colors: [Pith.Color.bg.opacity(0), Pith.Color.bg],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                                .frame(height: 24)
                                .allowsHitTesting(false)
                            }
                        } else {
                            fileContent(width: geo.size.width, heroWidth: heroWidth, heroHeight: heroHeight)
                            Spacer(minLength: 16)
                        }

                        bottomActions
                            .padding(.horizontal, 24)
                            .opacity(appeared ? 1 : 0)
                            .offset(y: appeared || reduceMotion ? 0 : 8)
                            .animation(fadeEntrance(delay: 0.46), value: appeared)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

                    closeButton
                        .padding(.leading, 16)
                        .padding(.top, 6)
                        .zIndex(4)
                }
            }
            .background(Pith.Color.bg.ignoresSafeArea())
            .navigationDestination(for: FileRoute.self) { route in
                switch route {
                case .tool(let tool):
                    ToolPanelHost(model: model, tool: tool)
                case .allTools:
                    ToolsListPanel(model: model)
                }
            }
            .pithHiddenNavBar()
        }
        .onAppear(perform: appear)
        .onChange(of: model.selection.map(\.id)) { _, _ in resetForSelection() }
        .onChange(of: isDone) { _, done in
            guard done else { return }
            if let info = doneInfo, !info.outputs.isEmpty {
                path = NavigationPath()
            }
            breathe()
        }
        .task(id: file?.url) { await loadHero() }
        .task(id: estimateKey) { await updateEstimate() }
        .sheet(isPresented: $showOptions) {
            OptionsSheet(model: model, kind: inputKind)
                .presentationDetents([.medium])
        }
        .sheet(isPresented: $showExporter) {
            #if os(iOS)
            DocumentExporter(urls: doneInfo?.outputs ?? []) { showExporter = false }
                .ignoresSafeArea()
            #else
            EmptyView()
            #endif
        }
        .sensoryFeedback(.selection, trigger: selectedStep)
        .sensoryFeedback(.success, trigger: isDone)
        .sensoryFeedback(.error, trigger: failureTrigger)
    }

    /// Everything above the bottom action. It scrolls at accessibility sizes so the button is never covered.
    @ViewBuilder
    private func fileContent(width: CGFloat, heroWidth: CGFloat, heroHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 50)

            ZStack(alignment: .top) {
                KilnHeroTint(colors: glowColors, strength: glowStrength)
                    .frame(width: width, height: 150)
                    .offset(y: heroHeight)
                KilnHeroView(
                    image: thumbnail,
                    kind: inputKind,
                    colors: glowColors,
                    strength: glowStrength,
                    width: heroWidth,
                    height: heroHeight
                )
                // The picture starts in the Home well and springs up to the hero.
                .scaleEffect(appeared || reduceMotion ? 1 : 0.88)
                .offset(y: appeared || reduceMotion ? 0 : 230)
                .opacity(appeared ? 1 : 0)
                .animation(
                    reduceMotion ? .easeOut(duration: 0.2) : Pith.springBig,
                    value: appeared
                )
            }
            .frame(width: width, height: heroHeight)

            nameMeta
                .padding(.top, 20)
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared || reduceMotion ? 0 : 8)
                .animation(fadeEntrance(delay: 0.26), value: appeared)

            if let text = textResult {
                textBlock(text)
                    .padding(.top, 28)
                    .opacity(appeared ? 1 : 0)
                    .animation(fadeEntrance(delay: 0.32), value: appeared)
            } else {
                dialSection
                    .padding(.top, 28)
                    .opacity(appeared ? 1 : 0)
                    .offset(y: appeared || reduceMotion ? 0 : 8)
                    .animation(fadeEntrance(delay: 0.32), value: appeared)

                noteSection
                    .padding(.top, 12)
                    .opacity(appeared ? 1 : 0)
                    .animation(fadeEntrance(delay: 0.36), value: appeared)

                toolsSection
                    .padding(.top, 40)
                    .opacity(appeared ? 1 : 0)
                    .offset(y: appeared || reduceMotion ? 0 : 8)
                    .animation(fadeEntrance(delay: 0.42), value: appeared)
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Hero load

    private func loadHero() async {
        guard let file else { return }
        let kind = file.format?.kind ?? .other
        let size = CGSize(width: 1100, height: 825)
        let image = await ThumbnailLoader.load(for: file.url, kind: kind, maxSize: size)
        let colors = await KilnPaletteStore.shared.colors(for: file.url, kind: kind)
        guard !Task.isCancelled else { return }
        thumbnail = image
        glowColors = colors
    }

    private func resetForSelection() {
        compressMode = false
        sizePosition = 0
        formatPosition = CGFloat(defaultFormatIndex)
        estimateBytes = nil
        thumbnail = nil
        glowColors = .warm
    }

    // MARK: Appearance & motion

    private func appear() {
        guard !hasAppeared else { return }
        hasAppeared = true
        formatPosition = CGFloat(defaultFormatIndex)

        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : Pith.springBig) {
            appeared = true
        }

        if reduceMotion {
            glowStrength = 0.85
        } else {
            glowStrength = 0
            withAnimation(.easeOut(duration: 0.5)) { glowStrength = 1 }
            Task {
                try? await Task.sleep(nanoseconds: 750_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.3)) { glowStrength = 0.85 }
            }
        }

        if !didHandleToolArg {
            didHandleToolArg = true
            // Testing launch argument: -PithTool <tool> opens a tool panel directly.
            if let raw = UserDefaults.standard.string(forKey: "PithTool"), let tool = Tool(rawValue: raw) {
                path.append(FileRoute.tool(tool))
            }
        }
    }

    private func breathe() {
        guard !reduceMotion else {
            glowStrength = 0.85
            return
        }
        breathTask?.cancel()
        withAnimation(.easeOut(duration: 0.16)) { glowStrength = 1.0 }
        breathTask = Task {
            try? await Task.sleep(nanoseconds: 220_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.35)) { glowStrength = 0.85 }
        }
    }

    private func fadeEntrance(delay: Double) -> Animation {
        reduceMotion ? .easeOut(duration: 0.2) : .easeOut(duration: 0.25).delay(delay)
    }

    private var selectionAnimation: Animation {
        reduceMotion ? .linear(duration: 0.01) : Pith.spring
    }

    // MARK: Header

    private var nameMeta: some View {
        VStack(spacing: 6) {
            Text(nameLine)
                .font(.body.weight(.semibold))
                .foregroundStyle(Pith.Color.ink)
                .lineLimit(1)
                .truncationMode(.middle)
                .multilineTextAlignment(.center)
            Text(detailLine)
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(Pith.Color.ink2)
                .lineLimit(1)
                .contentTransition(.numericText())
                .animation(.easeOut(duration: 0.2), value: displayBytes)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(nameLine), \(detailLine)")
    }

    private var closeButton: some View {
        Button {
            model.close()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Pith.Color.ink2)
                .frame(width: 30, height: 30)
                .background(Pith.Color.fill, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
    }

    // MARK: Dial & note

    @ViewBuilder
    private var dialSection: some View {
        if !dialLabels.isEmpty {
            KilnDial(labels: dialLabels, position: dialPosition) { index in
                select(index)
            }
            .disabled(isRunning)
            .opacity(isRunning ? 0.55 : 1)
        }
    }

    @ViewBuilder
    private var noteSection: some View {
        if case .failed(let message) = model.phase {
            HStack(spacing: 10) {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(Pith.Color.ink2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .truncationMode(.tail)
                Button("Try again") {
                    model.retry()
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Pith.Color.accent)
                .buttonStyle(.plain)
                .accessibilityLabel("Try again")
            }
            .padding(.horizontal, 24)
            .frame(minHeight: 18)
        } else if noteText.isEmpty {
            EmptyView()
        } else if showsOptions && !compressMode && !isDone && !isRunning {
            Button {
                showOptions = true
            } label: {
                Text(noteText)
                    .font(.footnote)
                    .foregroundStyle(Pith.Color.ink2)
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, minHeight: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 24)
            .accessibilityLabel(noteText)
            .accessibilityHint("Opens conversion options")
        } else {
            Text(noteText)
                .font(.footnote)
                .foregroundStyle(Pith.Color.ink2)
                .multilineTextAlignment(.center)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 18)
                .padding(.horizontal, 24)
                .accessibilityLabel(noteText)
        }
    }

    private func select(_ index: Int) {
        guard !isRunning else { return }
        if compressMode {
            guard index != Int(sizePosition.rounded()) else { return }
            if isDone || isFailed { model.phase = .choosing }
            withAnimation(selectionAnimation) { sizePosition = CGFloat(index) }
        } else {
            guard index != Int(formatPosition.rounded()) else { return }
            if isDone || isFailed { model.phase = .choosing }
            withAnimation(selectionAnimation) { formatPosition = CGFloat(index) }
        }
    }

    // MARK: Tools

    private struct QuickTool: Identifiable {
        let tool: Tool?
        let title: String
        let accessibilityTitle: String
        let symbol: String
        let isMore: Bool
        var id: String { isMore ? "more" : (tool?.rawValue ?? title) }
    }

    private var quickTools: [QuickTool] {
        let tools = model.tools()
        guard !tools.isEmpty else { return [] }
        func item(_ tool: Tool) -> QuickTool {
            QuickTool(
                tool: tool,
                title: shortTitle(tool),
                accessibilityTitle: tool.title,
                symbol: symbol(for: tool),
                isMore: false
            )
        }
        if tools.count <= 5 {
            return tools.map(item)
        }
        return tools.prefix(4).map(item) + [
            QuickTool(tool: nil, title: "More", accessibilityTitle: "More tools", symbol: "ellipsis", isMore: true)
        ]
    }

    @ViewBuilder
    private var toolsSection: some View {
        if dynamicTypeSize.isAccessibilitySize {
            toolsList
        } else {
            toolsRow
        }
    }

    /// At accessibility sizes each tool is a full row, so its label never truncates.
    private var toolsList: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(quickTools) { item in
                Button {
                    activate(item)
                } label: {
                    HStack(spacing: 14) {
                        ZStack {
                            Circle()
                                .fill(isActive(item) ? Color.primary.opacity(0.10) : Color.clear)
                            Circle()
                                .strokeBorder(Pith.Color.hairline, lineWidth: 1)
                            Image(systemName: item.symbol)
                                .font(.system(size: 18, weight: .regular))
                                .foregroundStyle(Pith.Color.icon)
                        }
                        .frame(width: 44, height: 44)

                        Text(item.accessibilityTitle)
                            .font(.body)
                            .foregroundStyle(Pith.Color.ink2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 52)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PithButtonStyle())
                .accessibilityLabel(item.accessibilityTitle)
            }
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var toolsRow: some View {
        HStack(alignment: .top, spacing: 9) {
            ForEach(quickTools) { item in
                Button {
                    activate(item)
                } label: {
                    VStack(spacing: 9) {
                        ZStack {
                            Circle()
                                .fill(isActive(item) ? Color.primary.opacity(0.10) : Color.clear)
                            Circle()
                                .strokeBorder(Pith.Color.hairline, lineWidth: 1)
                            Image(systemName: item.symbol)
                                .font(.system(size: 18, weight: .regular))
                                .foregroundStyle(Pith.Color.icon)
                        }
                        .frame(width: 44, height: 44)

                        Text(item.title)
                            .font(.caption2)
                            .foregroundStyle(Pith.Color.ink2)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .frame(maxWidth: 68)
                    }
                    .frame(maxWidth: 68)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PithButtonStyle())
                .accessibilityLabel(item.accessibilityTitle)
            }
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func isActive(_ item: QuickTool) -> Bool {
        compressMode && item.tool == .compress
    }

    private func activate(_ item: QuickTool) {
        guard !isRunning else { return }
        if item.isMore {
            path.append(FileRoute.allTools)
            return
        }
        guard let tool = item.tool else { return }
        if tool == .compress && isImage {
            if isDone || isFailed { model.phase = .choosing }
            withAnimation(selectionAnimation) {
                compressMode.toggle()
                if compressMode { sizePosition = CGFloat(defaultSizeIndex) }
            }
            return
        }
        path.append(FileRoute.tool(tool))
    }

    private func symbol(for tool: Tool) -> String {
        switch tool {
        case .compress: return "arrow.down.right.and.arrow.up.left"
        case .resize: return "arrow.up.left.and.arrow.down.right"
        case .stripMetadata: return "location.slash"
        case .copyText: return "text.viewfinder"
        case .readQR: return "qrcode.viewfinder"
        case .compressVideo: return "film"
        case .trim: return "scissors"
        case .speed: return "gauge.with.dots.needle.67percent"
        case .mute: return "speaker.slash"
        case .extractAudio: return "waveform"
        case .merge: return "doc.on.doc"
        case .split: return "square.split.2x1"
        case .removePages: return "trash"
        case .pdfToImages: return "photo.on.rectangle"
        case .pdfToText: return "doc.plaintext"
        case .imagesToPDF: return "doc.richtext"
        case .shiftTiming: return "clock.arrow.2.circlepath"
        case .makeZip: return "doc.zipper"
        }
    }

    private func shortTitle(_ tool: Tool) -> String {
        switch tool {
        case .compress: return "Compress"
        case .resize: return "Resize"
        case .stripMetadata: return "Remove info"
        case .copyText: return "Copy text"
        case .readQR: return "QR"
        case .compressVideo: return "Compress"
        case .trim: return "Trim"
        case .speed: return "Speed"
        case .mute: return "Mute"
        case .extractAudio: return "Audio"
        case .merge: return "Merge"
        case .split: return "Split"
        case .removePages: return "Pages"
        case .pdfToImages: return "Images"
        case .pdfToText: return "Copy text"
        case .imagesToPDF: return "PDF"
        case .shiftTiming: return "Shift"
        case .makeZip: return "ZIP"
        }
    }

    // MARK: Text result

    private func textBlock(_ text: String) -> some View {
        ScrollView {
            Text(text)
                .font(.body)
                .foregroundStyle(Pith.Color.ink)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Pith.Color.fill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .frame(maxHeight: 220)
        .padding(.horizontal, 24)
    }

    // MARK: Bottom action

    @ViewBuilder
    private var bottomActions: some View {
        if let text = textResult {
            Button {
                copyText(text)
            } label: {
                primaryLabel("Copy")
            }
            .buttonStyle(PithButtonStyle())
            .accessibilityLabel("Copy text")
        } else if let info = doneInfo, !info.outputs.isEmpty {
            HStack(spacing: 12) {
                ShareLink(items: info.outputs) {
                    primaryLabel("Share")
                }
                .buttonStyle(PithButtonStyle())
                .accessibilityLabel("Share")

                if canSaveToPhotos(info) {
                    Button {
                        save(info)
                    } label: {
                        outlineLabel("Save to Photos")
                    }
                    .buttonStyle(PithButtonStyle())
                    .accessibilityLabel("Save to Photos")
                } else {
                    Button {
                        showExporter = true
                    } label: {
                        outlineLabel("Save to Files")
                    }
                    .buttonStyle(PithButtonStyle())
                    .accessibilityLabel("Save to Files")
                }
            }
        } else if !formats.isEmpty || compressMode {
            Button {
                runSelected()
            } label: {
                primaryLabel(runLabel, progress: runProgress)
            }
            .buttonStyle(PithButtonStyle())
            .disabled(isRunning)
            .accessibilityLabel(accessibilityRunLabel)
            .accessibilityValue(isRunning ? "\(Int(runProgress * 100)) percent" : "")
        }
    }

    private var runLabel: String {
        if isRunning { return "Converting" }
        return compressMode ? "Compress" : "Convert"
    }

    private var accessibilityRunLabel: String {
        if isRunning { return "Converting" }
        if compressMode { return "Compress" }
        if let format = currentFormat { return "Convert to \(format.displayName)" }
        return "Convert"
    }

    private var runProgress: Double {
        if case .running(let progress, _) = model.phase { return progress }
        return 0
    }

    private func primaryLabel(_ title: String, progress: Double = 0) -> some View {
        ZStack(alignment: .bottomLeading) {
            Text(title)
                .font(.body.weight(.semibold))
                .tracking(-0.1)
                .foregroundStyle(Pith.Color.onAccent)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if isRunning {
                GeometryReader { geo in
                    Rectangle()
                        .fill(Color.white.opacity(0.85))
                        .frame(width: max(0, (geo.size.width - 28) * progress), height: 3)
                        .offset(x: 14)
                }
                .frame(height: 3)
                .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 58)
        .background(Pith.Color.accent, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func outlineLabel(_ title: String) -> some View {
        Text(title)
            .font(.body.weight(.semibold))
            .tracking(-0.1)
            .foregroundStyle(Pith.Color.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity)
            .frame(height: 58)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Pith.Color.hairlineStrong, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func canSaveToPhotos(_ info: DoneInfo) -> Bool {
        if let url = info.outputs.first, let format = Format.detect(fileExtension: url.pathExtension) {
            return format.kind == .image || format.kind == .video
        }
        return inputKind == .image || inputKind == .video
    }

    // MARK: Run

    private func runSelected() {
        guard !isRunning else { return }
        if compressMode {
            let target = currentSizeTarget
            var settings = model.toolSettings
            // Each picture is aimed at the chosen size; "Original" only saves it again.
            settings.image.quality = target.bytes == nil ? 1.0 : 0.95
            settings.image.targetBytes = target.bytes.map { Int($0) }
            let job = Job.tool(.compress, settings)
            model.run(job, settings: settings)
        } else if let format = currentFormat {
            let job = Job.convert(to: format)
            model.run(job)
        }
    }

    private func save(_ info: DoneInfo) {
        Task {
            let ok = await saveToPhotos(info.outputs)
            toasts.show(ok ? "Saved to Photos" : "Allow Photos access in Settings")
        }
    }

    private func copyText(_ text: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
        toasts.show("Copied")
    }

    // MARK: Estimate

    private struct EstimateKey: Hashable {
        var url: URL?
        var format: String?
        var quality: Double
        var maxPixel: Int?
        var keepMetadata: Bool
        var compress: Bool
        var finished: Bool
        var count: Int
    }

    private var estimateKey: EstimateKey {
        EstimateKey(
            url: file?.url,
            format: currentFormat?.rawValue,
            quality: model.imageOptions.quality,
            maxPixel: model.imageOptions.maxPixelSize,
            keepMetadata: model.imageOptions.keepMetadata,
            compress: compressMode,
            finished: isDone,
            count: model.selection.count
        )
    }

    private func updateEstimate() async {
        estimateBytes = nil
        guard model.selection.count == 1, !compressMode, !isDone, isImage,
              let file, let format = currentFormat, format.kind == .image else { return }
        try? await Task.sleep(nanoseconds: 250_000_000)
        guard !Task.isCancelled else { return }
        let bytes = await KilnEstimate.bytes(input: file.url, format: format, options: model.imageOptions)
        guard !Task.isCancelled else { return }
        estimateBytes = bytes
    }

    // MARK: Feedback

    private var failureTrigger: Bool { isFailed }

    // MARK: Formats

    /// Best output first; the dial centres it so there is room to read both sides.
    static func arrangedFormats(_ outputs: [Format]) -> [Format] {
        guard outputs.count > 1 else { return outputs }
        var list = outputs
        let first = list.removeFirst()
        list.insert(first, at: min(2, list.count))
        return list
    }
}

// MARK: - Estimate

/// Converts to a temporary file once per URL/format/options and reports the size.
@MainActor
enum KilnEstimate {
    private static var cache: [String: Int64] = [:]

    static func bytes(input: URL, format: Format, options: ImageOptions) async -> Int64? {
        let key = "\(input.path)|\(format.rawValue)|\(options.quality)|\(options.maxPixelSize ?? 0)|\(options.keepMetadata)"
        if let cached = cache[key] { return cached }
        let result = await Task.detached(priority: .utility) { () -> Int64? in
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("kiln-estimate-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let output = folder.appendingPathComponent("estimate.\(format.fileExtension)")
            do {
                try await ImageConverter().convert(input, to: format, output: output, options: options)
                let attributes = try FileManager.default.attributesOfItem(atPath: output.path)
                return (attributes[.size] as? NSNumber)?.int64Value
            } catch {
                return nil
            }
        }.value
        if let result {
            if cache.count > 60 { cache.removeAll() }
            cache[key] = result
        }
        return result
    }
}

// MARK: - Options sheet

struct OptionsSheet: View {
    let model: PithModel
    let kind: FileKind

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Pith.Space.l) {
                    switch kind {
                    case .image: imageOptions
                    case .video: videoOptions
                    case .audio: audioOptions
                    default: EmptyView()
                    }
                }
                .padding(Pith.Space.l)
            }
            .background(Pith.Color.bg)
            .navigationTitle("Options")
            .pithInlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var imageOptions: some View {
        VStack(alignment: .leading, spacing: Pith.Space.l) {
            VStack(alignment: .leading, spacing: Pith.Space.s) {
                Text("Quality").font(.footnote.weight(.semibold)).foregroundStyle(Pith.Color.ink2)
                Slider(value: Binding(
                    get: { model.imageOptions.quality },
                    set: { model.imageOptions.quality = snapQuality($0) }
                ), in: 0.5...1.0, step: 0.01)
                .tint(Pith.Color.accent)
                .accessibilityLabel("Quality")
            }
            VStack(alignment: .leading, spacing: Pith.Space.s) {
                Text("Size").font(.footnote.weight(.semibold)).foregroundStyle(Pith.Color.ink2)
                Picker("Size", selection: Binding(
                    get: { model.imageOptions.maxPixelSize ?? 0 },
                    set: { model.imageOptions.maxPixelSize = $0 == 0 ? nil : $0 }
                )) {
                    Text("Original").tag(0)
                    Text("4K").tag(3840)
                    Text("2048").tag(2048)
                    Text("1080").tag(1080)
                }
                .pickerStyle(.segmented)
            }
            Toggle("Keep location & camera info", isOn: Binding(
                get: { model.imageOptions.keepMetadata },
                set: { model.imageOptions.keepMetadata = $0 }
            ))
            .tint(Pith.Color.accent)
        }
    }

    private var videoOptions: some View {
        Picker("Quality", selection: Binding(
            get: { model.videoQuality },
            set: { model.videoQuality = $0 }
        )) {
            ForEach(VideoQuality.allCases, id: \.self) { q in
                Text(videoName(q)).tag(q)
            }
        }
        .pickerStyle(.inline)
    }

    private var audioOptions: some View {
        Picker("Bitrate", selection: Binding(
            get: { model.audioOptions.bitrate },
            set: { model.audioOptions.bitrate = $0 }
        )) {
            Text("128 kbps").tag(128_000)
            Text("192 kbps").tag(192_000)
            Text("256 kbps").tag(256_000)
        }
        .pickerStyle(.inline)
    }

    private func videoName(_ q: VideoQuality) -> String {
        switch q {
        case .original: return "Original"
        case .high: return "High"
        case .medium: return "Medium"
        case .small: return "Small"
        }
    }

    private func snapQuality(_ value: Double) -> Double {
        let stops: [Double] = [0.5, 0.7, 0.85, 1.0]
        return stops.min(by: { abs($0 - value) < abs($1 - value) }) ?? value
    }
}

// MARK: - Tool panel host

struct ToolPanelHost: View {
    let model: PithModel
    let tool: Tool

    var body: some View {
        // The panel draws its own top bar: back chevron and the tool name.
        #if os(iOS)
        panel.navigationBarBackButtonHidden(true)
        #else
        panel
        #endif
    }

    private var panel: some View {
        ToolPanel(model: model, tool: tool)
            .pithHiddenNavBar()
            .background(Pith.Color.bg)
    }
}

// MARK: - All tools

struct ToolsListPanel: View {
    let model: PithModel

    var body: some View {
        ScrollView {
            let tools = model.tools()
            VStack(spacing: 0) {
                ForEach(Array(tools.enumerated()), id: \.element) { index, tool in
                    NavigationLink(value: FileRoute.tool(tool)) {
                        HStack(spacing: Pith.Space.m) {
                            Image(systemName: tool.symbol)
                                .font(.system(size: 20))
                                .frame(width: 26)
                                .foregroundStyle(Pith.Color.ink)
                            Text(tool.title)
                                .font(.body)
                                .foregroundStyle(Pith.Color.ink)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Pith.Color.ink3)
                        }
                        .frame(minHeight: 44)
                        .padding(.vertical, 4)
                        .padding(.horizontal, 16)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tool.title)

                    if index < tools.count - 1 {
                        Divider()
                            .overlay(Pith.Color.line)
                            .padding(.leading, 58)
                    }
                }
            }
            .background(
                RoundedRectangle(cornerRadius: Pith.Radius.card, style: .continuous)
                    .fill(Pith.Color.surface)
            )
            .pithShadow()
            .padding(Pith.Space.l)
        }
        .background(Pith.Color.bg)
        .navigationTitle("Tools")
        .pithInlineTitle()
        .pithVisibleNavBar()
    }
}
