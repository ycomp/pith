import Foundation

public enum Tool: String, Sendable, CaseIterable, Codable, Identifiable {
    case resize, compress, stripMetadata, readQR, copyText
    case compressVideo, trim, speed, mute, extractAudio
    case merge, split, removePages, pdfToImages, pdfToText
    case imagesToPDF
    case shiftTiming
    case makeZip

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .resize: return "Resize"
        case .compress: return "Compress"
        case .stripMetadata: return "Remove location & info"
        case .readQR: return "Read QR code"
        case .copyText: return "Copy text"
        case .compressVideo: return "Compress"
        case .trim: return "Trim"
        case .speed: return "Speed"
        case .mute: return "Remove sound"
        case .extractAudio: return "Audio only"
        case .merge: return "Merge"
        case .split: return "Split"
        case .removePages: return "Remove pages"
        case .pdfToImages: return "Pages to images"
        case .pdfToText: return "Copy text"
        case .imagesToPDF: return "Make PDF"
        case .shiftTiming: return "Shift timing"
        case .makeZip: return "Make ZIP"
        }
    }

    public var symbol: String {
        switch self {
        case .resize: return "arrow.up.left.and.arrow.down.right"
        case .compress: return "arrow.down.right.and.arrow.up.left"
        case .stripMetadata: return "location.slash"
        case .readQR: return "qrcode.viewfinder"
        case .copyText: return "text.viewfinder"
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
}

public struct Capabilities: Sendable {
    /// Formats the engine can write on this device. The engine fills this in at run time (WebP writing depends on the OS).
    public var writable: Set<Format>

    public init(writable: Set<Format>) {
        self.writable = writable
    }

    /// Everything except .webp, .mp3, .raw (never writable).
    public static let standard: Capabilities = {
        var set = Set(Format.allCases)
        set.remove(.webp)
        set.remove(.mp3)
        set.remove(.raw)
        return Capabilities(writable: set)
    }()
}

public enum Catalog {
    /// Valid outputs for one input format, best first, never including the input itself.
    public static func outputs(for input: Format, caps: Capabilities = .standard) -> [Format] {
        let candidates: [Format]
        switch input.kind {
        case .image:
            switch input {
            case .heic, .raw:
                candidates = [.jpeg, .png, .heic, .webp, .pdf, .tiff, .gif, .bmp]
            case .png:
                candidates = [.jpeg, .webp, .png, .heic, .pdf, .tiff, .gif, .bmp]
            case .jpeg:
                candidates = [.png, .heic, .jpeg, .webp, .pdf, .tiff, .gif, .bmp]
            default:
                candidates = [.jpeg, .png, .heic, .webp, .pdf, .tiff, .gif, .bmp]
            }
        case .video:
            candidates = [.mp4, .mov, .m4v, .m4a, .wav]
        case .audio:
            candidates = [.m4a, .wav, .flac, .aiff, .alac, .caf]
        case .pdf:
            candidates = [.png, .jpeg, .txt]
        case .subtitles:
            switch input {
            case .srt: candidates = [.vtt]
            case .vtt: candidates = [.srt]
            default: candidates = []
            }
        case .other:
            candidates = []
        }
        return candidates.filter { $0 != input && caps.writable.contains($0) }
    }

    /// Tools for one input format.
    public static func tools(for input: Format) -> [Tool] {
        var result: [Tool]
        switch input.kind {
        case .image:
            result = [.compress, .resize, .stripMetadata, .copyText, .readQR, .imagesToPDF]
        case .video:
            result = [.compressVideo, .trim, .speed, .mute, .extractAudio, .stripMetadata]
        case .audio:
            result = [.trim]
        case .pdf:
            result = [.merge, .split, .removePages, .pdfToImages, .pdfToText, .compress]
        case .subtitles:
            result = [.shiftTiming]
        case .other:
            result = []
        }
        result.append(.makeZip)
        return result
    }

    /// Outputs valid for a whole selection: the intersection of each item's outputs, keeping the first item's order.
    public static func outputs(forSelection inputs: [Format], caps: Capabilities = .standard) -> [Format] {
        guard let first = inputs.first else { return [] }
        // Mixed kinds (a photo and a PDF) share no sensible output; offer tools like Make ZIP instead.
        guard inputs.allSatisfy({ $0.kind == first.kind }) else { return [] }
        var result = outputs(for: first, caps: caps)
        for input in inputs.dropFirst() {
            let allowed = Set(outputs(for: input, caps: caps))
            result = result.filter { allowed.contains($0) }
        }
        return result
    }

    /// Tools for a whole selection.
    public static func tools(forSelection inputs: [Format]) -> [Tool] {
        guard let first = inputs.first else { return [] }
        var result = tools(for: first)
        for input in inputs.dropFirst() {
            let allowed = Set(tools(for: input))
            result = result.filter { allowed.contains($0) }
        }
        let allPDF = inputs.allSatisfy { $0.kind == .pdf }
        let allImages = inputs.allSatisfy { $0.kind == .image }
        if !(allPDF && inputs.count >= 2) {
            result.removeAll { $0 == .merge }
        }
        if !(allImages && inputs.count >= 2) {
            result.removeAll { $0 == .imagesToPDF }
        }
        result.removeAll { $0 == .makeZip }
        result.append(.makeZip)
        return result
    }
}
