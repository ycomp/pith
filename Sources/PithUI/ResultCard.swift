import SwiftUI
import PithCore
import ImageIO
import PithEngine
import AVFoundation
import PDFKit
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// The result card shown in the sheet once a job finishes.
public struct ResultCard: View {
    let model: PithModel
    let info: DoneInfo
    let kind: FileKind
    let onConvertAgain: () -> Void

    @Environment(ToastCenter.self) private var toasts
    @State private var showExporter = false

    public init(model: PithModel, info: DoneInfo, kind: FileKind, onConvertAgain: @escaping () -> Void) {
        self.model = model
        self.info = info
        self.kind = kind
        self.onConvertAgain = onConvertAgain
    }

    private var isText: Bool { info.text != nil && info.outputs.isEmpty }
    private var smaller: Bool { info.afterBytes < info.beforeBytes }
    private var canSaveToPhotos: Bool { kind == .image || kind == .video }

    public var body: some View {
        VStack(alignment: .leading, spacing: Pith.Space.l) {
            header
            if isText {
                textBlock
            } else {
                sizeRow
                subtitleLine
            }
            actionGrid
            Button("Convert to something else", action: onConvertAgain)
                .font(.body.weight(.semibold))
                .foregroundStyle(Pith.Color.accent)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .padding(Pith.Space.l)
        .background(Pith.Color.surface, in: RoundedRectangle(cornerRadius: Pith.Radius.result, style: .continuous))
        .pithShadow(radius: Pith.Radius.result)
        .sheet(isPresented: $showExporter) {
            #if os(iOS)
            DocumentExporter(urls: info.outputs) { showExporter = false }
                .ignoresSafeArea()
            #else
            EmptyView()
            #endif
        }
    }

    private var header: some View {
        HStack(spacing: Pith.Space.m) {
            ResultThumbnail(url: info.outputs.first, kind: kind, size: 72, radius: 14)
            VStack(alignment: .leading, spacing: Pith.Space.xs) {
                HStack(spacing: Pith.Space.s) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(Pith.Color.ok)
                        .accessibilityHidden(true)
                    Text(info.title)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Pith.Color.ink)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var sizeRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: Pith.Space.s) {
            Text(ByteSize.string(info.beforeBytes))
                .font(.body)
                .monospacedDigit()
                .foregroundStyle(Pith.Color.ink3)
                .strikethrough(smaller)
            if !smaller {
                Image(systemName: "arrow.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Pith.Color.ink3)
                    .accessibilityHidden(true)
            }
            Text(ByteSize.string(info.afterBytes))
                .font(.system(size: 28, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(Pith.Color.ink)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(ByteSize.string(info.beforeBytes)) to \(ByteSize.string(info.afterBytes))")
    }

    private var subtitleLine: some View {
        Text(info.subtitle)
            .font(.footnote)
            .monospacedDigit()
            .foregroundStyle(smaller ? Pith.Color.ok : Pith.Color.ink2)
    }

    private var textBlock: some View {
        VStack(alignment: .leading, spacing: Pith.Space.s) {
            Text(info.text ?? "")
                .font(.body)
                .foregroundStyle(Pith.Color.ink)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Pith.Space.m)
                .background(Pith.Color.fill, in: RoundedRectangle(cornerRadius: Pith.Radius.chip, style: .continuous))
            HStack(spacing: Pith.Space.m) {
                Button("Copy") {
                    #if os(iOS)
                    UIPasteboard.general.string = info.text
                    #endif
                    toasts.show("Copied")
                }
                .font(.body.weight(.semibold))
                .foregroundStyle(Pith.Color.accent)
                .frame(minHeight: 44)
                if let url = URL(string: info.text ?? ""), url.scheme == "http" || url.scheme == "https" {
                    Link("Open link", destination: url)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Pith.Color.accent)
                        .frame(minHeight: 44)
                }
            }
        }
    }

    private var actionGrid: some View {
        HStack(spacing: Pith.Space.s) {
            if !info.outputs.isEmpty {
                ShareLink(items: info.outputs) {
                    actionTile(symbol: "square.and.arrow.up", caption: "Share", primary: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Share")
            }
            if canSaveToPhotos {
                Button {
                    Task {
                        let ok = await saveToPhotos(info.outputs)
                        toasts.show(ok ? "Saved to Photos" : "Allow Photos access in Settings")
                    }
                } label: {
                    actionTile(symbol: "photo", caption: "Save to Photos", primary: false)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Save to Photos")
            }
            if !info.outputs.isEmpty {
                Button {
                    showExporter = true
                } label: {
                    actionTile(symbol: "folder", caption: "Save to Files", primary: false)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Save to Files")
            }
        }
    }

    private func actionTile(symbol: String, caption: String, primary: Bool) -> some View {
        VStack(spacing: Pith.Space.s) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .semibold))
            Text(caption)
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(primary ? Pith.Color.bg : Pith.Color.ink)
        .frame(maxWidth: .infinity, minHeight: 72)
        .background(
            primary ? Pith.Color.accent : Pith.Color.fill,
            in: RoundedRectangle(cornerRadius: Pith.Radius.chip, style: .continuous)
        )
    }
}

/// Small thumbnail used in the result card and sheet header.
struct ResultThumbnail: View {
    let url: URL?
    let kind: FileKind
    let size: CGFloat
    let radius: CGFloat

    @State private var loaded: CGImage?

    private var maxSize: CGSize { CGSize(width: size * 2, height: size * 2) }

    private var syncImage: CGImage? {
        guard let url else { return nil }
        return ThumbnailLoader.image(for: url, kind: kind, maxSize: maxSize)
    }

    var body: some View {
        Group {
            if let image = syncImage ?? loaded {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.4))
                    .foregroundStyle(Pith.Color.ink2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Pith.Color.fill)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .accessibilityHidden(true)
        .task(id: url) {
            guard syncImage == nil, let url else { return }
            loaded = nil
            let image = await ThumbnailLoader.load(for: url, kind: kind, maxSize: maxSize)
            // Keep the frame even if this load was canceled by a re-render; it is cached anyway.
            withAnimation(.easeOut(duration: 0.2)) {
                loaded = image
            }
        }
    }

    private var symbol: String {
        switch kind {
        case .image: return "photo"
        case .video: return "film"
        case .audio: return "waveform"
        case .pdf: return "doc.richtext"
        case .subtitles: return "captions.bubble"
        case .other: return "doc"
        }
    }
}

/// Loads a thumbnail image for a file, cached by URL and pixel size.
enum ThumbnailLoader {
    nonisolated(unsafe) private static let cache: NSCache<NSString, CGImageBox> = {
        let cache = NSCache<NSString, CGImageBox>()
        cache.countLimit = 160
        return cache
    }()

    private static func key(_ url: URL, _ maxSize: CGSize) -> NSString {
        "\(url.path)|\(Int(maxSize.width))x\(Int(maxSize.height))" as NSString
    }

    static func image(for url: URL, kind: FileKind, maxSize: CGSize) -> CGImage? {
        let key = key(url, maxSize)
        if let box = cache.object(forKey: key) { return box.image }
        guard kind == .image else { return nil }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(max(maxSize.width, maxSize.height))
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        cache.setObject(CGImageBox(image), forKey: key)
        return image
    }

    /// Returns the cached thumbnail, the synchronous image path, or a freshly
    /// generated video frame or PDF page image.
    static func load(for url: URL, kind: FileKind, maxSize: CGSize) async -> CGImage? {
        if let image = image(for: url, kind: kind, maxSize: maxSize) { return image }
        switch kind {
        case .video:
            return await videoImage(for: url, maxSize: maxSize)
        case .pdf:
            return await pdfImage(for: url, maxSize: maxSize)
        case .image, .audio, .subtitles, .other:
            return nil
        }
    }

    private static func videoImage(for url: URL, maxSize: CGSize) async -> CGImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        if maxSize.width.isFinite, maxSize.height.isFinite, maxSize.width > 0, maxSize.height > 0 {
            generator.maximumSize = maxSize
        }
        var start = 0.5
        if let duration = try? await asset.load(.duration), duration.isNumeric, duration.seconds < 0.5 {
            start = 0
        }
        var image: CGImage?
        if let result = try? await generator.image(at: CMTime(seconds: start, preferredTimescale: 600)) {
            image = result.image
        } else if start != 0, let result = try? await generator.image(at: .zero) {
            image = result.image
        }
        if let image {
            cache.setObject(CGImageBox(image), forKey: key(url, maxSize))
        }
        return image
    }

    private static func pdfImage(for url: URL, maxSize: CGSize) async -> CGImage? {
        guard let page = PDFDocument(url: url)?.page(at: 0) else { return nil }
        let size = CGSize(width: max(maxSize.width, 1), height: max(maxSize.height, 1))
        #if canImport(UIKit)
        guard let image = page.thumbnail(of: size, for: page.shownBox).cgImage else { return nil }
        #else
        let thumbnail = page.thumbnail(of: size, for: page.shownBox)
        var rect = CGRect(origin: .zero, size: thumbnail.size)
        guard let image = thumbnail.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        #endif
        cache.setObject(CGImageBox(image), forKey: key(url, maxSize))
        return image
    }
}

final class CGImageBox {
    let image: CGImage
    init(_ image: CGImage) { self.image = image }
}
