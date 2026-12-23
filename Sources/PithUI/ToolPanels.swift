import SwiftUI
import AVFoundation
import CoreGraphics
import ImageIO
import PithCore
import PithEngine

/// Routes a tool to its panel view.
struct ToolPanel: View {
    let model: PithModel
    let tool: Tool

    var body: some View {
        switch tool {
        case .resize: ResizePanel(model: model)
        case .compress: CompressImagePanel(model: model)
        case .compressVideo: CompressVideoPanel(model: model)
        case .trim: TrimPanel(model: model)
        case .speed: SpeedPanel(model: model)
        case .removePages: RemovePagesPanel(model: model)
        case .shiftTiming: ShiftTimingPanel(model: model)
        case .readQR, .copyText: TextResultPanel(model: model, tool: tool)
        default: InstantToolPanel(model: model, tool: tool)
        }
    }
}

// MARK: - Copy

/// One plain-English sentence per tool, plus small shared counters.
private enum ToolCopy {
    static func explanation(for tool: Tool) -> String {
        switch tool {
        case .compress:
            return "Makes the photo smaller to send or store. Lower quality saves more space."
        case .resize:
            return "Sets the longest side. Smaller pictures load and send faster."
        case .stripMetadata:
            return "Saves a copy without where and when it was taken, or the camera details."
        case .copyText:
            return "Finds the text in this picture and copies it."
        case .readQR:
            return "Reads any QR code or barcode in this picture."
        case .compressVideo:
            return "Makes the video smaller. Pick how sharp it should stay."
        case .trim:
            return "Keeps only the part between the two handles."
        case .speed:
            return "Plays faster or slower."
        case .mute:
            return "Saves a copy of the video without its sound."
        case .extractAudio:
            return "Saves just the sound from this video."
        case .merge:
            return "Puts all the pages into one PDF."
        case .split:
            return "Saves each page as its own PDF."
        case .removePages:
            return "Tap the pages to remove."
        case .pdfToImages:
            return "Saves each page as a picture."
        case .pdfToText:
            return "Finds the text in this PDF and copies it."
        case .imagesToPDF:
            return "Puts the pictures into one PDF."
        case .shiftTiming:
            return "Moves every subtitle earlier or later to match the video."
        case .makeZip:
            return "Packs everything into one .zip file."
        }
    }

    static func pages(_ count: Int) -> String {
        "\(count) \(count == 1 ? "page" : "pages")"
    }

    static func files(_ count: Int) -> String {
        "\(count) \(count == 1 ? "file" : "files")"
    }
}

// MARK: - Shared chrome

/// The one action at the bottom of every panel: the file screen's Convert button.
private struct PanelPrimaryButton: View {
    let title: String
    var enabled: Bool = true
    var running: Bool = false
    var progress: Double = 0
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme

    private var fill: Color {
        if enabled { return Pith.Color.accent }
        return scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)
    }

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .bottomLeading) {
                Text(title)
                    .font(.body.weight(.semibold))
                    .tracking(-0.1)
                    .foregroundStyle(enabled ? Pith.Color.onAccent : Pith.Color.ink2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if running && enabled {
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
            .background(fill, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(PithButtonStyle())
        .disabled(!enabled || running)
        .accessibilityLabel(title)
        .accessibilityValue(running ? "\(Int(progress * 100)) percent" : "")
    }
}

/// Every tool panel: a plain top bar, the file's small glowing hero, then the control on bare background.
private struct PanelScaffold<Content: View>: View {
    let model: PithModel
    let title: String
    let explanation: String
    let buttonTitle: String
    var buttonEnabled: Bool = true
    let content: () -> Content
    let action: () -> Void

    init(
        model: PithModel,
        title: String,
        explanation: String,
        buttonTitle: String,
        buttonEnabled: Bool = true,
        @ViewBuilder _ content: @escaping () -> Content,
        action: @escaping () -> Void
    ) {
        self.model = model
        self.title = title
        self.explanation = explanation
        self.buttonTitle = buttonTitle
        self.buttonEnabled = buttonEnabled
        self.content = content
        self.action = action
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var thumbnail: CGImage?
    @State private var glowColors: KilnGlowColors = .warm

    private var file: PickedFile? { model.selection.first }
    private var kind: FileKind { file?.format?.kind ?? .other }
    private var isRunning: Bool { if case .running = model.phase { return true }; return false }
    private var runProgress: Double {
        if case .running(let progress, _) = model.phase { return progress }
        return 0
    }

    /// The file's own shape, 4:3 when there is no picture to measure.
    private var aspect: CGFloat {
        guard let thumbnail, thumbnail.width > 0, thumbnail.height > 0 else { return 4.0 / 3.0 }
        return CGFloat(thumbnail.width) / CGFloat(thumbnail.height)
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar

            ScrollView {
                VStack(spacing: 0) {
                    hero
                    nameMeta
                        .padding(.top, 12)
                    Text(explanation)
                        .font(.subheadline)
                        .foregroundStyle(Pith.Color.ink2)
                        .multilineTextAlignment(.center)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 8)
                        .padding(.horizontal, 24)
                    content()
                        .padding(.top, 28)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 28)
                }
                .frame(maxWidth: .infinity)
            }

            if case .failed(let message) = model.phase {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(Pith.Color.ink2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 24)
            }

            PanelPrimaryButton(
                title: buttonTitle,
                enabled: buttonEnabled,
                running: isRunning,
                progress: runProgress,
                action: action
            )
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, 8)
        }
        .background(Pith.Color.bg.ignoresSafeArea())
        .onAppear {
            // An earlier failure belongs to the screen it happened on.
            if case .failed = model.phase { model.phase = .choosing }
        }
        .onDisappear {
            if case .failed = model.phase { model.phase = .choosing }
        }
        .task(id: file?.url) { await loadHero() }
    }

    private var topBar: some View {
        ZStack {
            Text(title)
                .font(.body.weight(.semibold))
                .foregroundStyle(Pith.Color.ink)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .padding(.horizontal, 64)

            HStack {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Pith.Color.ink)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
                Spacer(minLength: 0)
            }
            .padding(.leading, 8)
        }
        .frame(minHeight: 44)
    }

    private var hero: some View {
        let width: CGFloat = 160
        let height = width / max(aspect, 0.3)
        return KilnHeroView(
            image: thumbnail,
            kind: kind,
            colors: glowColors,
            strength: 0.6,
            width: width,
            height: height,
            radius: 20
        )
        .padding(.top, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(headerTitle), \(headerDetail)")
    }

    private var nameMeta: some View {
        VStack(spacing: 3) {
            Text(headerTitle)
                .font(.body.weight(.semibold))
                .foregroundStyle(Pith.Color.ink)
                .multilineTextAlignment(.center)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                .truncationMode(.middle)
                .fixedSize(horizontal: false, vertical: true)
            Text(headerDetail)
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(Pith.Color.ink2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
    }

    private var headerTitle: String {
        model.selection.count > 1 ? "\(model.selection.count) files" : (model.selection.first?.name ?? "")
    }

    private var headerDetail: String {
        if model.selection.count > 1 {
            let total = model.selection.reduce(Int64(0)) { $0 + $1.bytes }
            return "\(ByteSize.string(total)) together"
        }
        return model.selection.first?.detail ?? ""
    }

    private func loadHero() async {
        guard let file else { return }
        let kind = file.format?.kind ?? .other
        let image = await ThumbnailLoader.load(
            for: file.url,
            kind: kind,
            maxSize: CGSize(width: 480, height: 480)
        )
        let colors = await KilnPaletteStore.shared.colors(for: file.url, kind: kind)
        guard !Task.isCancelled else { return }
        thumbnail = image
        glowColors = colors
    }
}

// MARK: - Resize

struct ResizePanel: View {
    let model: PithModel
    @State private var longest: Int = 2048
    @State private var custom: String = ""
    @State private var showCustom = false
    @State private var estimateBytes: Int64?

    @Environment(\.colorScheme) private var scheme

    private let presets = [3840, 2048, 1080, 720]

    private var dialPosition: CGFloat {
        CGFloat(presets.firstIndex(of: longest) ?? 1)
    }

    var body: some View {
        PanelScaffold(
            model: model,
            title: Tool.resize.title,
            explanation: ToolCopy.explanation(for: .resize),
            buttonTitle: "Resize"
        ) {
            VStack(spacing: 0) {
                KilnDial(labels: presets.map(label), position: dialPosition) { index in
                    withAnimation(Pith.spring) {
                        longest = presets[index]
                        custom = ""
                        showCustom = false
                    }
                }
                .accessibilityLabel("Longest side")

                Text(note)
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(Pith.Color.ink2)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 18)
                    .padding(.top, 12)

                Button {
                    showCustom.toggle()
                } label: {
                    Text("Custom size")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Pith.Color.accent)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Custom size")
                .accessibilityValue(showCustom ? "Shown" : "Hidden")
                .padding(.top, 10)

                if showCustom {
                    TextField("Longest side in pixels", text: $custom)
                        .font(.body)
                        .monospacedDigit()
                        .multilineTextAlignment(.center)
                        .textFieldStyle(.plain)
                        .pithNumberPad()
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(
                            (scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                        .onChange(of: custom) { _, newValue in
                            if let value = Int(newValue), value > 0 { longest = value }
                        }
                        .accessibilityLabel("Custom longest side")
                        .padding(.top, 12)
                }
            }
        } action: {
            var settings = model.toolSettings
            settings.image.maxPixelSize = longest
            model.run(.tool(.resize, settings), settings: settings)
        }
        .task(id: estimateKey) {
            estimateBytes = nil
            guard let file = model.selection.first, let format = file.format else { return }
            var options = model.imageOptions
            options.maxPixelSize = longest
            let bytes = await KilnEstimate.bytes(input: file.url, format: format, options: options)
            guard !Task.isCancelled else { return }
            estimateBytes = bytes
        }
    }

    private var estimateKey: String {
        "\(model.selection.first?.url.path ?? "")|\(longest)|\(model.imageOptions.quality)|\(model.imageOptions.keepMetadata)"
    }

    private func label(_ value: Int) -> String {
        value.formatted()
    }

    private var note: String {
        let size = "\(longest.formatted()) px"
        guard let estimateBytes, estimateBytes > 0 else { return size }
        return "\(size) · about \(ByteSize.string(estimateBytes))"
    }
}

// MARK: - Compress image

struct CompressImagePanel: View {
    let model: PithModel
    @State private var quality: Double = 0.7
    @State private var estimateBytes: Int64?
    @State private var isEstimating = true

    @ScaledMetric(relativeTo: .title3) private var estimateSize: CGFloat = 22

    private var originalBytes: Int64 { model.selection.first?.bytes ?? 0 }
    private var isPDF: Bool { model.selection.first?.format == .pdf }
    private var alreadySmall: Bool {
        guard originalBytes > 0, let estimateBytes else { return false }
        return estimateBytes >= originalBytes
    }

    var body: some View {
        PanelScaffold(
            model: model,
            title: Tool.compress.title,
            explanation: isPDF
                ? "Saves every page as a picture to make the file smaller. Text can no longer be selected."
                : ToolCopy.explanation(for: .compress),
            buttonTitle: "Compress",
            buttonEnabled: !alreadySmall
        ) {
            VStack(spacing: 0) {
                Text(estimateText)
                    .font(.system(size: estimateSize, weight: .semibold))
                    .monospacedDigit()
                    .tracking(-0.2)
                    .foregroundStyle(Pith.Color.ink)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 28)
                    .accessibilityLabel(estimateAccessibility)

                // The PDF compressor has no quality setting.
                if !isPDF {
                    KilnSlider(value: $quality, range: 0.5...1.0)
                        .padding(.top, 16)

                    HStack {
                        Text("Smaller")
                        Spacer(minLength: 0)
                        Text("Sharper")
                    }
                    .font(.footnote)
                    .foregroundStyle(Pith.Color.ink2)
                    .padding(.top, 8)
                    .accessibilityHidden(true)
                }

                if alreadySmall {
                    Text("This file is already small. Compressing won't save space.")
                        .font(.footnote)
                        .foregroundStyle(Pith.Color.ink2)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 16)
                }
            }
        } action: {
            var settings = model.toolSettings
            settings.image.quality = quality
            model.run(.tool(.compress, settings), settings: settings)
        }
        .task(id: quality) {
            estimateBytes = nil
            isEstimating = true
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            let bytes = await estimateSize()
            guard !Task.isCancelled else { return }
            estimateBytes = bytes
            isEstimating = false
        }
    }

    private var estimateText: String {
        if let estimateBytes { return "about \(ByteSize.string(estimateBytes))" }
        return isEstimating ? "Estimating…" : ""
    }

    private var estimateAccessibility: String {
        if let estimateBytes { return "About \(ByteSize.string(estimateBytes)) after compression" }
        return isEstimating ? "Estimating size" : ""
    }

    private func estimateSize() async -> Int64? {
        guard let url = model.selection.first?.url else { return nil }
        let ext = url.pathExtension.isEmpty ? "jpg" : url.pathExtension
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("estimate-\(UUID().uuidString).\(ext)")
        defer { try? FileManager.default.removeItem(at: temp) }
        var options = model.imageOptions
        options.quality = quality
        do {
            if isPDF {
                try await PDFTools().compress(url, output: temp)
            } else {
                try await ImageConverter().rewrite(url, output: temp, options: options)
            }
            let attributes = try FileManager.default.attributesOfItem(atPath: temp.path)
            return (attributes[.size] as? NSNumber)?.int64Value
        } catch {
            return nil
        }
    }
}

/// A matte slider: a 2 pt track, accent up to the thumb, a white 22 pt thumb.
private struct KilnSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>

    @Environment(\.colorScheme) private var scheme

    private let thumb: CGFloat = 22

    var body: some View {
        GeometryReader { geo in
            let usable = max(geo.size.width - thumb, 1)
            let span = max(range.upperBound - range.lowerBound, 0.0001)
            let fraction = min(max((value - range.lowerBound) / span, 0), 1)
            let x = thumb / 2 + usable * fraction

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(trackColor)
                    .frame(height: 2)
                    .padding(.horizontal, thumb / 2)
                Capsule()
                    .fill(Pith.Color.accent)
                    .frame(width: x, height: 2)
                Circle()
                    .fill(Color.white)
                    .frame(width: thumb, height: thumb)
                    .shadow(color: .black.opacity(0.28), radius: 5, y: 1)
                    .offset(x: x - thumb / 2)
            }
            .frame(width: geo.size.width, height: 44)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        let fraction = min(max((gesture.location.x - thumb / 2) / usable, 0), 1)
                        value = range.lowerBound + Double(fraction) * span
                    }
            )
        }
        .frame(height: 44)
        .accessibilityElement()
        .accessibilityLabel("Quality")
        .accessibilityValue("\(Int((value * 100).rounded())) percent")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment:
                value = min(range.upperBound, value + 0.05)
            case .decrement:
                value = max(range.lowerBound, value - 0.05)
            @unknown default:
                break
            }
        }
    }

    private var trackColor: Color {
        scheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.16)
    }
}

// MARK: - Compress video

struct CompressVideoPanel: View {
    let model: PithModel
    @State private var quality: VideoQuality = .high
    @State private var duration: Double = 0

    private var dialPosition: CGFloat {
        CGFloat(VideoQuality.allCases.firstIndex(of: quality) ?? 1)
    }

    private func resolution(_ q: VideoQuality) -> String {
        switch q {
        case .original: return "Original"
        case .high: return "Full size, HEVC"
        case .medium: return "Up to 1080p"
        case .small: return "Up to 720p"
        }
    }

    var body: some View {
        PanelScaffold(
            model: model,
            title: Tool.compressVideo.title,
            explanation: ToolCopy.explanation(for: .compressVideo),
            buttonTitle: "Compress"
        ) {
            VStack(spacing: 0) {
                KilnDial(labels: VideoQuality.allCases.map(title), position: dialPosition) { index in
                    withAnimation(Pith.spring) {
                        quality = VideoQuality.allCases[index]
                    }
                }
                .accessibilityLabel("Video size")

                Text(note)
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(Pith.Color.ink2)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 18)
                    .padding(.top, 12)
                    .accessibilityLabel(note)
            }
        } action: {
            var settings = model.toolSettings
            settings.videoQuality = quality
            model.run(.tool(.compressVideo, settings), settings: settings)
        }
        .task(id: model.selection.first?.id) {
            guard let url = model.selection.first?.url else { return }
            var seconds = 0.0
            if let time = try? await AVURLAsset(url: url).load(.duration) {
                seconds = time.seconds
            }
            if !(seconds.isFinite && seconds > 0) {
                seconds = (try? await VideoConverter().info(url))?.duration ?? 0
            }
            duration = seconds.isFinite ? max(0, seconds) : 0
        }
    }

    private func title(_ q: VideoQuality) -> String {
        switch q {
        case .original: return "Original"
        case .high: return "High"
        case .medium: return "Medium"
        case .small: return "Small"
        }
    }

    /// Rough sizes from the preset's typical bitrate; the real export is close, not exact.
    private var note: String {
        let originalBytes = model.selection.first?.bytes ?? 0
        switch quality {
        case .original:
            guard originalBytes > 0 else { return "Original" }
            return "Original · \(ByteSize.string(originalBytes))"
        case .high:
            return "\(resolution(quality)) · \(estimate(bitrate: 5_300_000))"
        case .medium:
            return "\(resolution(quality)) · \(estimate(bitrate: 3_200_000))"
        case .small:
            return "\(resolution(quality)) · \(estimate(bitrate: 1_100_000))"
        }
    }

    private func estimate(bitrate: Double) -> String {
        guard duration > 0 else { return "smaller video" }
        let bytes = Int64((duration * bitrate / 8).rounded())
        return "about \(ByteSize.string(bytes))"
    }
}

// MARK: - Trim

struct TrimPanel: View {
    let model: PithModel
    @State private var start: Double = 0
    @State private var end: Double = 0
    @State private var duration: Double = 0
    @State private var frames: [CGImage] = []

    private var isAudio: Bool { model.selection.first?.format?.kind == .audio }
    // Trimming the whole clip would only make a copy, so the button waits until a handle moves.
    private var rangeValid: Bool { duration > 0 && end - start >= 0.5 && (start > 0.05 || end < duration - 0.05) }

    var body: some View {
        PanelScaffold(
            model: model,
            title: Tool.trim.title,
            explanation: ToolCopy.explanation(for: .trim),
            buttonTitle: "Trim",
            buttonEnabled: rangeValid
        ) {
            VStack(alignment: .leading, spacing: Pith.Space.m) {
                // Handles sit on the filmstrip itself, like trimming in Photos.
                ZStack {
                    strip.padding(.horizontal, TrimRangeTrack.inset)
                    TrimRangeTrack(start: $start, end: $end, duration: duration)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: Pith.Space.s) {
                        Text("Start \(TrimTime.text(start))")
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(Pith.Color.ink2)
                            .fixedSize()
                        Spacer(minLength: Pith.Space.xs)
                        Text("Keeps \(TrimTime.seconds(end - start))")
                            .font(.body.weight(.semibold).monospacedDigit())
                            .foregroundStyle(Pith.Color.ink)
                            .fixedSize()
                        Spacer(minLength: Pith.Space.xs)
                        Text("End \(TrimTime.text(end))")
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(Pith.Color.ink2)
                            .fixedSize()
                    }
                    VStack(spacing: 6) {
                        Text("Keeps \(TrimTime.seconds(end - start))")
                            .font(.body.weight(.semibold).monospacedDigit())
                            .foregroundStyle(Pith.Color.ink)
                        HStack(spacing: 18) {
                            Text("Start \(TrimTime.text(start))")
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(Pith.Color.ink2)
                            Text("End \(TrimTime.text(end))")
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(Pith.Color.ink2)
                        }
                    }
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Start \(TrimTime.text(start)), keeps \(TrimTime.seconds(end - start)), end \(TrimTime.text(end))")
            }
        } action: {
            var settings = model.toolSettings
            settings.start = start
            settings.end = end
            model.run(.tool(.trim, settings), settings: settings)
        }
        .task(id: model.selection.first?.id) {
            await load()
        }
    }

    @ViewBuilder
    private var strip: some View {
        if isAudio || frames.isEmpty {
            RoundedRectangle(cornerRadius: Pith.Radius.chip, style: .continuous)
                .fill(Pith.Color.fill)
                .frame(height: 56)
        } else {
            HStack(spacing: 2) {
                ForEach(Array(frames.enumerated()), id: \.offset) { _, image in
                    // A fill-scaled image reports its full width; overlaying it on a flexible
                    // clear frame keeps the strip inside the screen.
                    Color.clear
                        .frame(maxWidth: .infinity)
                        .frame(height: 56)
                        .overlay {
                            Image(decorative: image, scale: 1)
                                .resizable()
                                .scaledToFill()
                        }
                        .clipped()
                }
            }
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: Pith.Radius.chip, style: .continuous))
        }
    }

    private func load() async {
        guard let file = model.selection.first else { return }
        let url = file.url

        // Read the length before anything else, and read it with AVURLAsset so it works
        // for both sound and video regardless of which tracks the file has.
        var seconds = 0.0
        if let time = try? await AVURLAsset(url: url).load(.duration) {
            seconds = time.seconds
        }
        if !(seconds.isFinite && seconds > 0) {
            if isAudio {
                seconds = (try? await AudioConverter().duration(url)) ?? 0
            } else {
                seconds = (try? await VideoConverter().info(url))?.duration ?? 0
            }
        }
        let total = seconds.isFinite ? max(0, seconds) : 0
        duration = total
        start = 0
        end = total

        guard !isAudio, total > 0 else { return }
        var images: [CGImage] = []
        for i in 0..<8 {
            let t = total * Double(i) / 8.0
            if let frame = try? await VideoConverter().frame(url, at: t, maxSize: CGSize(width: 160, height: 160)) {
                images.append(frame)
            }
        }
        frames = images
    }
}

/// One trim bar with a handle at each end: the kept part is accent, the rest is dimmed.
private struct TrimRangeTrack: View {
    @Binding var start: Double
    @Binding var end: Double
    let duration: Double

    private let minGap: Double = 0.5
    static let inset: CGFloat = 22
    private var inset: CGFloat { Self.inset }
    private let barHeight: CGFloat = 56
    @State private var startAnchor: Double?
    @State private var endAnchor: Double?

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, inset * 2 + 1)
            let span = max(width - inset * 2, 1)
            let xStart = x(for: start, span: span)
            let xEnd = x(for: end, span: span)
            ZStack(alignment: .topLeading) {
                // Full-width base: without it the stack is only as wide as its widest piece
                // and gets centered, which shifts every offset.
                Color.clear.frame(width: width, height: barHeight)
                // Dim what gets cut, frame what stays.
                Rectangle()
                    .fill(Pith.Color.bg.opacity(0.7))
                    .frame(width: max(0, xStart - inset), height: barHeight)
                    .offset(x: inset)
                Rectangle()
                    .fill(Pith.Color.bg.opacity(0.7))
                    .frame(width: max(0, width - inset - xEnd), height: barHeight)
                    .offset(x: xEnd)
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Pith.Color.accent, lineWidth: 3)
                    .frame(width: max(0, xEnd - xStart), height: barHeight)
                    .offset(x: xStart)
                handle(isStart: true, span: span)
                    .offset(x: xStart - inset)
                handle(isStart: false, span: span)
                    .offset(x: xEnd - inset)
            }
            .frame(width: width, height: barHeight)
        }
        .frame(height: barHeight)
    }

    private func x(for value: Double, span: CGFloat) -> CGFloat {
        guard duration > 0 else { return inset }
        let fraction = min(max(value / duration, 0), 1)
        return inset + span * CGFloat(fraction)
    }

    private func handle(isStart: Bool, span: CGFloat) -> some View {
        let value = isStart ? start : end
        return UnevenRoundedRectangle(
            topLeadingRadius: isStart ? 6 : 0, bottomLeadingRadius: isStart ? 6 : 0,
            bottomTrailingRadius: isStart ? 0 : 6, topTrailingRadius: isStart ? 0 : 6,
            style: .continuous
        )
            .fill(Pith.Color.accent)
            .overlay {
                Capsule().fill(Color.white.opacity(0.9)).frame(width: 3, height: 18)
            }
            .frame(width: 14, height: barHeight)
            .offset(x: isStart ? -7 : 7)
            .frame(width: inset * 2, height: barHeight)
            .contentShape(Rectangle())
            .gesture(dragGesture(isStart: isStart, span: span))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(isStart ? "Start" : "End")
            .accessibilityValue(TrimTime.text(value))
            .accessibilityAdjustableAction { direction in
                adjust(isStart: isStart, direction: direction)
            }
    }

    private func dragGesture(isStart: Bool, span: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard duration > 0 else { return }
                let delta = Double(value.translation.width / span) * duration
                if isStart {
                    if startAnchor == nil { startAnchor = start }
                    let anchor = startAnchor ?? start
                    start = min(max(anchor + delta, 0), max(0, end - minGap))
                } else {
                    if endAnchor == nil { endAnchor = end }
                    let anchor = endAnchor ?? end
                    end = max(min(anchor + delta, duration), min(start + minGap, duration))
                }
            }
            .onEnded { _ in
                startAnchor = nil
                endAnchor = nil
            }
    }

    private func adjust(isStart: Bool, direction: AccessibilityAdjustmentDirection) {
        guard duration > 0 else { return }
        if isStart {
            switch direction {
            case .increment:
                start = min(start + 0.5, max(0, end - minGap))
            case .decrement:
                start = max(start - 0.5, 0)
            @unknown default:
                break
            }
        } else {
            switch direction {
            case .increment:
                end = min(end + 0.5, duration)
            case .decrement:
                end = max(end - 0.5, min(start + minGap, duration))
            @unknown default:
                break
            }
        }
    }
}

private enum TrimTime {
    static func text(_ value: Double) -> String {
        guard value.isFinite else { return "0:00.0" }
        let tenths = Int((max(0, value) * 10).rounded())
        let minutes = tenths / 600
        let seconds = Double(tenths % 600) / 10
        return String(format: "%d:%04.1f", minutes, seconds)
    }

    static func seconds(_ value: Double) -> String {
        guard value.isFinite else { return "0.0 s" }
        return String(format: "%.1f s", max(0, value))
    }
}

// MARK: - Speed

struct SpeedPanel: View {
    let model: PithModel
    @State private var speed: Double = 1
    @State private var duration: Double = 0

    private let options: [Double] = [0.5, 1, 1.5, 2, 4]

    private var dialPosition: CGFloat {
        CGFloat(options.firstIndex(of: speed) ?? 1)
    }

    var body: some View {
        PanelScaffold(
            model: model,
            title: Tool.speed.title,
            explanation: ToolCopy.explanation(for: .speed),
            buttonTitle: "Change speed"
        ) {
            VStack(spacing: 0) {
                KilnDial(labels: options.map(label), position: dialPosition) { index in
                    withAnimation(Pith.spring) {
                        speed = options[index]
                    }
                }
                .accessibilityLabel("Speed")

                Text(note)
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(Pith.Color.ink2)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 18)
                    .padding(.top, 12)
                    .accessibilityLabel(note)
            }
        } action: {
            var settings = model.toolSettings
            settings.speed = speed
            model.run(.tool(.speed, settings), settings: settings)
        }
        .task(id: model.selection.first?.id) {
            guard let url = model.selection.first?.url else { return }
            var seconds = 0.0
            if let time = try? await AVURLAsset(url: url).load(.duration) {
                seconds = time.seconds
            }
            if !(seconds.isFinite && seconds > 0) {
                if model.selection.first?.format?.kind == .audio {
                    seconds = (try? await AudioConverter().duration(url)) ?? 0
                } else {
                    seconds = (try? await VideoConverter().info(url))?.duration ?? 0
                }
            }
            duration = seconds.isFinite ? max(0, seconds) : 0
        }
    }

    private var note: String {
        guard duration > 0 else { return "" }
        return "New length \(time(duration / speed))"
    }

    private func label(_ value: Double) -> String {
        value == value.rounded() ? "\(Int(value))×" : "\(value)×"
    }

    private func time(_ value: Double) -> String {
        guard value.isFinite else { return "0:00" }
        let total = Int(value.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

// MARK: - Remove pages

struct RemovePagesPanel: View {
    let model: PithModel
    @State private var pages: [CGImage] = []
    @State private var removed: Set<Int> = []
    @State private var problem: String?

    private var canRemove: Bool {
        !pages.isEmpty && !removed.isEmpty && removed.count < pages.count
    }

    var body: some View {
        PanelScaffold(
            model: model,
            title: Tool.removePages.title,
            explanation: ToolCopy.explanation(for: .removePages),
            buttonTitle: removed.isEmpty ? "Remove pages" : "Remove \(removed.count) page\(removed.count == 1 ? "" : "s")",
            buttonEnabled: canRemove
        ) {
            VStack(spacing: 14) {
                GeometryReader { geo in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 10) {
                            ForEach(Array(pages.enumerated()), id: \.offset) { index, image in
                                pageThumb(index: index, image: image)
                            }
                        }
                        .padding(.vertical, 8)
                        .padding(.horizontal, 2)
                        .frame(minWidth: geo.size.width, alignment: .center)
                    }
                }
                .frame(height: 128)

                if let problem {
                    Text(problem)
                        .font(.footnote)
                        .foregroundStyle(Pith.Color.ink2)
                        .multilineTextAlignment(.center)
                }

                if !removed.isEmpty {
                    Text("Removing \(removed.count) of \(pages.count) page\(pages.count == 1 ? "" : "s")")
                        .font(.footnote)
                        .monospacedDigit()
                        .foregroundStyle(Pith.Color.ink2)
                        .multilineTextAlignment(.center)
                }
            }
        } action: {
            var settings = model.toolSettings
            settings.pages = removed.sorted().map { $0 + 1 }
            model.run(.tool(.removePages, settings), settings: settings)
        }
        .task(id: model.selection.first?.id) {
            await load()
        }
    }

    private func pageThumb(index: Int, image: CGImage) -> some View {
        let marked = removed.contains(index)
        return Button {
            if marked { removed.remove(index) } else { removed.insert(index) }
        } label: {
            Image(decorative: image, scale: 1)
                .resizable()
                .scaledToFit()
                .frame(height: 96)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .opacity(marked ? 0.3 : 1)
                .overlay(alignment: .topTrailing) {
                    if marked {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Pith.Color.onAccent)
                            .frame(width: 20, height: 20)
                            .background(Pith.Color.accent, in: Circle())
                            .offset(x: 6, y: -6)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(PithButtonStyle())
        .accessibilityLabel("Page \(index + 1)\(marked ? ", marked for removal" : "")")
        .accessibilityAddTraits(marked ? .isSelected : [])
    }

    private func load() async {
        guard let url = model.selection.first?.url else { return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pages-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var urls: [URL] = []
        problem = nil
        do {
            urls = try await PDFTools().pagesToImages(url, format: .png, scale: 0.3, into: folder)
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
        }
        pages = urls.compactMap { u in
            guard let source = CGImageSourceCreateWithURL(u as CFURL, nil) else { return nil }
            return CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        removed = []
    }
}

// MARK: - Shift timing

struct ShiftTimingPanel: View {
    let model: PithModel
    @State private var shift: Double = 0

    var body: some View {
        PanelScaffold(
            model: model,
            title: Tool.shiftTiming.title,
            explanation: ToolCopy.explanation(for: .shiftTiming),
            buttonTitle: "Shift timing"
        ) {
            HStack(spacing: 24) {
                stepButton(symbol: "minus") { adjust(-0.1) }

                Text(String(format: "%+.1f s", shift))
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                    .tracking(-0.2)
                    .foregroundStyle(Pith.Color.ink)
                    .frame(minWidth: 110)

                stepButton(symbol: "plus") { adjust(0.1) }
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Shift amount")
            .accessibilityValue(String(format: "%+.1f seconds", shift))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: adjust(0.1)
                case .decrement: adjust(-0.1)
                @unknown default: break
                }
            }
        } action: {
            var settings = model.toolSettings
            settings.shift = shift
            model.run(.tool(.shiftTiming, settings), settings: settings)
        }
    }

    private func stepButton(symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Pith.Color.ink)
                .frame(width: 44, height: 44)
                .background(Circle().strokeBorder(Pith.Color.hairline, lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(PithButtonStyle())
        .accessibilityHidden(true)
    }

    private func adjust(_ delta: Double) {
        shift = min(10, max(-10, shift + delta))
    }
}

// MARK: - Text result (QR, copy text)

struct TextResultPanel: View {
    let model: PithModel
    let tool: Tool

    private var resultText: String? {
        guard case .done(let info) = model.phase, let text = info.text, !text.isEmpty else { return nil }
        return text
    }

    var body: some View {
        PanelScaffold(
            model: model,
            title: tool.title,
            explanation: ToolCopy.explanation(for: tool),
            buttonTitle: tool.title
        ) {
            if let text = resultText {
                Text(text)
                    .font(.body)
                    .foregroundStyle(Pith.Color.ink)
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
            }
        } action: {
            model.run(.tool(tool, model.toolSettings))
        }
    }
}

// MARK: - Instant tools

struct InstantToolPanel: View {
    let model: PithModel
    let tool: Tool
    @State private var pageCount: Int?
    @State private var hasLocation: Bool?

    var body: some View {
        PanelScaffold(
            model: model,
            title: tool.title,
            explanation: ToolCopy.explanation(for: tool),
            buttonTitle: tool.title
        ) {
            if let fact {
                Text(fact)
                    .font(.body)
                    .foregroundStyle(Pith.Color.ink)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel(fact)
            }
        } action: {
            model.run(.tool(tool, model.toolSettings))
        }
        .task(id: tool) {
            guard let file = model.selection.first else { return }
            switch tool {
            case .split, .pdfToImages, .pdfToText:
                pageCount = try? PDFTools().pageCount(file.url)
            case .stripMetadata:
                if file.format?.kind == .image {
                    hasLocation = ImageConverter().hasLocation(file.url)
                }
            default:
                break
            }
        }
    }

    private var fact: String? {
        let count = model.selection.count
        switch tool {
        case .split:
            guard let pageCount else { return nil }
            return "\(ToolCopy.pages(pageCount)) → \(ToolCopy.files(pageCount))"
        case .makeZip:
            let total = model.selection.reduce(Int64(0)) { $0 + $1.bytes }
            return "\(ToolCopy.files(count)) · \(ByteSize.string(total))"
        case .merge:
            return "\(ToolCopy.files(count)) → one PDF"
        case .imagesToPDF:
            return "\(count) \(count == 1 ? "picture" : "pictures") → one PDF"
        case .pdfToImages:
            guard let pageCount else { return nil }
            return "\(ToolCopy.pages(pageCount)) → \(pageCount == 1 ? "1 picture" : "\(pageCount) pictures")"
        case .pdfToText:
            guard let pageCount else { return nil }
            return ToolCopy.pages(pageCount)
        case .stripMetadata:
            guard let hasLocation else { return nil }
            return hasLocation ? "This photo has location info." : "This photo has no location info."
        default:
            return nil
        }
    }
}
