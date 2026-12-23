import Foundation
import UniformTypeIdentifiers

public enum FileKind: String, Sendable, CaseIterable, Codable {
    case image, video, audio, pdf, subtitles, other
}

public enum Format: String, Sendable, CaseIterable, Codable, Identifiable {
    // images
    case jpeg, png, heic, tiff, bmp, gif, webp, raw
    // video
    case mp4, mov, m4v
    // audio
    case m4a, wav, aiff, caf, flac, alac, mp3
    // documents
    case pdf, txt
    // subtitles
    case srt, vtt
    // other
    case zip

    public var id: String { rawValue }

    public var kind: FileKind {
        switch self {
        case .jpeg, .png, .heic, .tiff, .bmp, .gif, .webp, .raw:
            return .image
        case .mp4, .mov, .m4v:
            return .video
        case .m4a, .wav, .aiff, .caf, .flac, .alac, .mp3:
            return .audio
        case .pdf:
            return .pdf
        case .srt, .vtt:
            return .subtitles
        case .txt, .zip:
            return .other
        }
    }

    public var displayName: String {
        switch self {
        case .jpeg: return "JPEG"
        case .png: return "PNG"
        case .heic: return "HEIC"
        case .tiff: return "TIFF"
        case .bmp: return "BMP"
        case .gif: return "GIF"
        case .webp: return "WebP"
        case .raw: return "RAW"
        case .mp4: return "MP4"
        case .mov: return "MOV"
        case .m4v: return "M4V"
        case .m4a: return "M4A"
        case .wav: return "WAV"
        case .aiff: return "AIFF"
        case .caf: return "CAF"
        case .flac: return "FLAC"
        case .alac: return "ALAC"
        case .mp3: return "MP3"
        case .pdf: return "PDF"
        case .txt: return "Text"
        case .srt: return "SRT"
        case .vtt: return "VTT"
        case .zip: return "ZIP"
        }
    }

    public var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .png: return "png"
        case .heic: return "heic"
        case .tiff: return "tiff"
        case .bmp: return "bmp"
        case .gif: return "gif"
        case .webp: return "webp"
        case .raw: return "dng"
        case .mp4: return "mp4"
        case .mov: return "mov"
        case .m4v: return "m4v"
        case .m4a: return "m4a"
        case .wav: return "wav"
        case .aiff: return "aiff"
        case .caf: return "caf"
        case .flac: return "flac"
        case .alac: return "m4a"
        case .mp3: return "mp3"
        case .pdf: return "pdf"
        case .txt: return "txt"
        case .srt: return "srt"
        case .vtt: return "vtt"
        case .zip: return "zip"
        }
    }

    public var hint: String {
        switch self {
        case .jpeg: return "Works everywhere"
        case .png: return "Keeps transparency"
        case .heic: return "Smallest photo"
        case .tiff: return "Lossless, large"
        case .bmp: return "Uncompressed"
        case .gif: return "Animated or simple"
        case .webp: return "Small, for the web"
        case .raw: return "Camera original"
        case .mp4: return "Plays everywhere"
        case .mov: return "Apple's format"
        case .m4v: return "For Apple TV and iTunes"
        case .m4a: return "Small audio"
        case .wav: return "Uncompressed audio"
        case .aiff: return "Uncompressed, Apple"
        case .caf: return "Core Audio"
        case .flac: return "Lossless, smaller"
        case .alac: return "Apple Lossless"
        case .mp3: return "Plays everywhere"
        case .pdf: return "One page per image"
        case .txt: return "Plain text"
        case .srt: return "Most players"
        case .vtt: return "For the web"
        case .zip: return "One file for all"
        }
    }

    public var utType: UTType {
        switch self {
        case .jpeg: return .jpeg
        case .png: return .png
        case .heic: return .heic
        case .tiff: return .tiff
        case .bmp: return .bmp
        case .gif: return .gif
        case .webp: return .webP
        case .raw: return .rawImage
        case .mp4: return .mpeg4Movie
        case .mov: return .quickTimeMovie
        case .m4v: return UTType("com.apple.m4v-video") ?? .mpeg4Movie
        case .m4a: return .mpeg4Audio
        case .wav: return .wav
        case .aiff: return .aiff
        case .caf: return UTType("com.apple.coreaudio-format") ?? .audio
        case .flac: return UTType("org.xiph.flac") ?? .audio
        case .alac: return .mpeg4Audio
        case .mp3: return .mp3
        case .pdf: return .pdf
        case .txt: return .plainText
        case .srt: return UTType("public.srt") ?? UTType(filenameExtension: "srt") ?? .text
        case .vtt: return UTType(filenameExtension: "vtt") ?? .text
        case .zip: return .zip
        }
    }

    /// Best-effort detection from a file extension (case-insensitive). Returns nil when unknown.
    public static func detect(fileExtension: String) -> Format? {
        let ext = fileExtension.lowercased()
        switch ext {
        case "jpg", "jpeg", "jpe":
            return .jpeg
        case "png":
            return .png
        case "heic", "heif", "heics":
            return .heic
        case "tif", "tiff":
            return .tiff
        case "bmp":
            return .bmp
        case "gif":
            return .gif
        case "webp":
            return .webp
        case "dng", "cr2", "cr3", "nef", "arw", "raf", "orf", "rw2", "srw", "pef":
            return .raw
        case "mp4":
            return .mp4
        case "mov", "qt":
            return .mov
        case "m4v":
            return .m4v
        case "m4a", "aac":
            return .m4a
        case "wav":
            return .wav
        case "aif", "aiff":
            return .aiff
        case "caf":
            return .caf
        case "flac":
            return .flac
        case "alac":
            return .alac
        case "mp3":
            return .mp3
        case "pdf":
            return .pdf
        case "txt":
            return .txt
        case "srt":
            return .srt
        case "vtt":
            return .vtt
        case "zip":
            return .zip
        default:
            return nil
        }
    }

    /// Detection from a UTType: check conformance against each case's utType, most specific first.
    public static func detect(utType: UTType) -> Format? {
        // Most specific first: raw before generic image; m4v before mp4.
        let order: [Format] = [
            .raw, .heic, .webp, .jpeg, .png, .tiff, .bmp, .gif,
            .m4v, .mov, .mp4,
            .alac, .m4a, .flac, .wav, .aiff, .caf, .mp3,
            .pdf, .txt, .srt, .vtt, .zip
        ]
        for format in order {
            if utType.conforms(to: format.utType) {
                return format
            }
        }
        return nil
    }
}
