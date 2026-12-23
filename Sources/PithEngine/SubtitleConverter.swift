import Foundation
import PithCore

public struct SubtitleConverter: Sendable {
    public init() {}

    public func convert(_ input: URL, to format: Format, output: URL) throws {
        let text = try Self.read(input)
        let sourceFormat = Self.formatForExtension(input.pathExtension)
        let cues: [Cue]
        switch sourceFormat {
        case .srt:
            cues = try Subtitles.parseSRT(text)
        case .vtt:
            cues = try Subtitles.parseVTT(text)
        default:
            throw ConvertError.unsupported("This file isn't a subtitle file.")
        }
        let result: String
        switch format {
        case .srt:
            result = Subtitles.srt(cues)
        case .vtt:
            result = Subtitles.vtt(cues)
        case .txt:
            result = cues.map { $0.text }.joined(separator: "\n\n")
        default:
            throw ConvertError.unsupported("Subtitles can't be saved as \(format.displayName).")
        }
        try Self.write(result, to: output)
    }

    public func shift(_ input: URL, by seconds: Double, output: URL) throws {
        guard seconds.isFinite else {
            throw ConvertError.unsupported("Pick a shift.")
        }
        let text = try Self.read(input)
        let sourceFormat = Self.formatForExtension(input.pathExtension)
        let cues: [Cue]
        switch sourceFormat {
        case .srt:
            cues = try Subtitles.parseSRT(text)
        case .vtt:
            cues = try Subtitles.parseVTT(text)
        default:
            throw ConvertError.unsupported("This file isn't a subtitle file.")
        }
        let shifted = Subtitles.shifted(cues, by: seconds)
        let result: String
        switch sourceFormat {
        case .vtt:
            result = Subtitles.vtt(shifted)
        default:
            result = Subtitles.srt(shifted)
        }
        try Self.write(result, to: output)
    }

    private static func formatForExtension(_ ext: String) -> Format? {
        switch ext.lowercased() {
        case "srt": return .srt
        case "vtt": return .vtt
        default: return nil
        }
    }

    private static func read(_ input: URL) throws -> String {
        let data: Data
        do {
            data = try Data(contentsOf: input)
        } catch {
            throw ConvertError.unreadable("This file can't be read.")
        }
        if let text = String(data: data, encoding: .utf8) {
            return text
        }
        if let text = String(data: data, encoding: .windowsCP1252) {
            return text
        }
        throw ConvertError.unreadable("This file can't be read.")
    }

    private static func write(_ text: String, to output: URL) throws {
        do {
            try text.data(using: .utf8)?.write(to: output, options: .atomic)
        } catch {
            throw ConvertError.failed("Could not save the subtitles.")
        }
    }
}
