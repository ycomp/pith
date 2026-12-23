import Foundation
import AVFoundation
import CoreMedia
import PithCore

public enum Job: Sendable, Equatable {
    case convert(to: Format)
    case tool(Tool, ToolSettings)
}

public struct ToolSettings: Sendable, Equatable, Codable {
    public var image = ImageOptions()
    public var videoQuality = VideoQuality.medium
    public var audio = AudioOptions()
    public var start: Double = 0
    public var end: Double = 0
    public var speed: Double = 1
    public var shift: Double = 0
    public var pages: [Int] = []
    public init() {}
}

public struct JobResult: Sendable, Equatable {
    public var outputs: [URL]
    public var text: String?
    public init(outputs: [URL], text: String? = nil) {
        self.outputs = outputs
        self.text = text
    }
}

public enum Convert {

    public static func run(_ job: Job, inputs: [URL], into folder: URL, options: ToolSettings = ToolSettings(), progress: ProgressHandler? = nil) async throws -> JobResult {
        var outputs: [URL] = []
        do {
            let result: JobResult
            switch job {
            case .convert(let format):
                result = try await runConvert(format, inputs: inputs, folder: folder, options: options, outputs: &outputs, progress: progress)
            case .tool(let tool, let settings):
                result = try await runTool(tool, settings: settings, inputs: inputs, folder: folder, outputs: &outputs, progress: progress)
            }
            try checkNotCancelled()
            return result
        } catch {
            // The job reports no result, so the files it already made would only be left lying around.
            for url in outputs { try? FileManager.default.removeItem(at: url) }
            throw error
        }
    }

    /// Notes finished files, so they can be removed if a later one fails or the job is canceled.
    /// A file finished after the cancel isn't noted: a newer job may already be using its name.
    private static func add(_ files: [URL], to outputs: inout [URL]) throws {
        try checkNotCancelled()
        outputs.append(contentsOf: files)
    }

    // MARK: - Convert

    private static func runConvert(_ format: Format, inputs: [URL], folder: URL, options: ToolSettings, outputs: inout [URL], progress: ProgressHandler?) async throws -> JobResult {
        let count = inputs.count
        for (index, input) in inputs.enumerated() {
            let handler = slice(progress, index: index, count: count)
            try add(try await convertOne(input, to: format, folder: folder, options: options, progress: handler), to: &outputs)
        }
        progress?(1)
        return JobResult(outputs: outputs)
    }

    private static func convertOne(_ input: URL, to format: Format, folder: URL, options: ToolSettings, progress: ProgressHandler?) async throws -> [URL] {
        switch inputKind(input) {
        case .image:
            // ImageConverter has no PDF writer, so image → PDF goes through PDFTools.
            if format == .pdf {
                let output = outputURL(for: input, suffix: "", format: .pdf, folder: folder)
                try await PDFTools().imagesToPDF([input], pageSize: PageSize.letter, margin: 36, output: output, progress: progress)
                return [output]
            }
            guard format.kind == .image else {
                throw ConvertError.unsupported("This image can't be saved as \(format.displayName).")
            }
            let output = outputURL(for: input, suffix: "", format: format, folder: folder)
            try await ImageConverter().convert(input, to: format, output: output, options: options.image, progress: progress)
            return [output]

        case .video:
            if format.kind == .video {
                let output = outputURL(for: input, suffix: "", format: format, folder: folder)
                try await VideoConverter().convert(input, to: format, quality: options.videoQuality, output: output, progress: progress)
                return [output]
            }
            if format.kind == .audio {
                let output = outputURL(for: input, suffix: "", format: format, folder: folder)
                try await AudioConverter().convert(input, to: format, options: options.audio, output: output, progress: progress)
                return [output]
            }
            throw ConvertError.unsupported("This video can't be saved as \(format.displayName).")

        case .audio:
            let output = outputURL(for: input, suffix: "", format: format, folder: folder)
            try await AudioConverter().convert(input, to: format, options: options.audio, output: output, progress: progress)
            return [output]

        case .subtitle:
            let output = outputURL(for: input, suffix: "", format: format, folder: folder)
            try SubtitleConverter().convert(input, to: format, output: output)
            progress?(1)
            return [output]

        case .pdf:
            if format.kind == .image {
                return try await PDFTools().pagesToImages(input, format: format, into: folder, progress: progress)
            }
            if format == .txt {
                let text = try await PDFTools().text(input, progress: progress)
                let output = outputURL(for: input, suffix: "", format: .txt, folder: folder)
                try checkNotCancelled()
                try writeText(text, to: output)
                progress?(1)
                return [output]
            }
            throw ConvertError.unsupported("This PDF can't be saved as \(format.displayName).")

        case .other:
            throw ConvertError.unsupported("This file can't be converted.")
        }
    }

    // MARK: - Tools

    private static func runTool(_ tool: Tool, settings: ToolSettings, inputs: [URL], folder: URL, outputs: inout [URL], progress: ProgressHandler?) async throws -> JobResult {
        switch tool {

        case .resize, .compress, .stripMetadata:
            let count = inputs.count
            for (index, input) in inputs.enumerated() {
                let handler = slice(progress, index: index, count: count)
                let suffix: String
                switch tool {
                case .resize: suffix = " small"
                case .compress: suffix = " compressed"
                default: suffix = " clean"
                }
                // A picture is saved in the format its data is in, so that names the file.
                let format = inputKind(input) == .image
                    ? try ImageConverter().rewriteFormat(of: input)
                    : formatForExtension(input.pathExtension) ?? .jpeg
                let output = outputURL(for: input, suffix: suffix, format: format, folder: folder)
                var options = settings.image
                if tool == .stripMetadata {
                    options.keepMetadata = false
                    options.quality = 0.95
                }
                switch inputKind(input) {
                case .pdf where tool == .compress:
                    try await PDFTools().compress(input, output: output, progress: handler)
                case .video where tool == .stripMetadata:
                    try await VideoConverter().removeMetadata(input, output: output, progress: handler)
                default:
                    try await ImageConverter().rewrite(input, output: output, options: options, progress: handler)
                }
                try add([output], to: &outputs)
            }
            progress?(1)
            return JobResult(outputs: outputs)

        case .readQR:
            var texts: [String] = []
            let count = inputs.count
            for (index, input) in inputs.enumerated() {
                let handler = slice(progress, index: index, count: count)
                let codes = try await TextReader().codes(inImageAt: input)
                texts.append(codes.joined(separator: "\n"))
                handler?(1)
            }
            progress?(1)
            return JobResult(outputs: [], text: texts.joined(separator: "\n"))

        case .copyText:
            var texts: [String] = []
            let count = inputs.count
            for (index, input) in inputs.enumerated() {
                let handler = slice(progress, index: index, count: count)
                texts.append(try await TextReader().text(inImageAt: input))
                handler?(1)
            }
            progress?(1)
            return JobResult(outputs: [], text: texts.joined(separator: "\n"))

        case .compressVideo:
            let count = inputs.count
            for (index, input) in inputs.enumerated() {
                let handler = slice(progress, index: index, count: count)
                let format = formatForExtension(input.pathExtension) ?? .mp4
                let output = outputURL(for: input, suffix: " compressed", format: format, folder: folder)
                try await VideoConverter().compress(input, quality: settings.videoQuality, output: output, progress: handler)
                try add([output], to: &outputs)
            }
            progress?(1)
            return JobResult(outputs: outputs)

        case .trim:
            let count = inputs.count
            for (index, input) in inputs.enumerated() {
                let handler = slice(progress, index: index, count: count)
                let kind = inputKind(input)
                var format = formatForExtension(input.pathExtension) ?? (kind == .video ? .mp4 : .m4a)
                // MP3 can be read but not written; the trimmed audio is AAC.
                if format == .mp3 { format = .m4a }
                let output = outputURL(for: input, suffix: " trimmed", format: format, folder: folder)
                if kind == .video {
                    try await VideoConverter().trim(input, start: settings.start, end: settings.end, output: output, progress: handler)
                } else {
                    try await AudioConverter().trim(input, start: settings.start, end: settings.end, output: output, progress: handler)
                }
                try add([output], to: &outputs)
            }
            progress?(1)
            return JobResult(outputs: outputs)

        case .speed:
            let count = inputs.count
            for (index, input) in inputs.enumerated() {
                let handler = slice(progress, index: index, count: count)
                let format = formatForExtension(input.pathExtension) ?? .mp4
                let output = outputURL(for: input, suffix: " \(settings.speed)x", format: format, folder: folder)
                try await VideoConverter().changeSpeed(input, speed: settings.speed, output: output, progress: handler)
                try add([output], to: &outputs)
            }
            progress?(1)
            return JobResult(outputs: outputs)

        case .mute:
            let count = inputs.count
            for (index, input) in inputs.enumerated() {
                let handler = slice(progress, index: index, count: count)
                let format = formatForExtension(input.pathExtension) ?? .mp4
                let output = outputURL(for: input, suffix: " silent", format: format, folder: folder)
                try await VideoConverter().removeAudio(input, output: output, progress: handler)
                try add([output], to: &outputs)
            }
            progress?(1)
            return JobResult(outputs: outputs)

        case .extractAudio:
            let count = inputs.count
            for (index, input) in inputs.enumerated() {
                let handler = slice(progress, index: index, count: count)
                let output = outputURL(for: input, suffix: "", format: .m4a, folder: folder)
                try await AudioConverter().convert(input, to: .m4a, options: settings.audio, output: output, progress: handler)
                try add([output], to: &outputs)
            }
            progress?(1)
            return JobResult(outputs: outputs)

        case .merge:
            guard let first = inputs.first else {
                throw ConvertError.unsupported("Pick at least one file.")
            }
            let format = formatForExtension(first.pathExtension) ?? .mp4
            let output = outputURL(for: first, suffix: " merged", format: format, folder: folder)
            if format == .pdf {
                try await PDFTools().merge(inputs, output: output, progress: progress)
            } else {
                try await mergeMedia(inputs, to: format, output: output, progress: progress)
            }
            progress?(1)
            return JobResult(outputs: [output])

        case .split:
            let count = inputs.count
            for (index, input) in inputs.enumerated() {
                let handler = slice(progress, index: index, count: count)
                let format = formatForExtension(input.pathExtension) ?? .mp4
                if format == .pdf {
                    try add(try await PDFTools().split(input, into: folder, progress: handler), to: &outputs)
                } else {
                    let output = outputURL(for: input, suffix: " part", format: format, folder: folder)
                    try await splitMedia(input, to: format, output: output, progress: handler)
                    try add([output], to: &outputs)
                }
            }
            progress?(1)
            return JobResult(outputs: outputs)

        case .removePages:
            let count = inputs.count
            for (index, input) in inputs.enumerated() {
                let handler = slice(progress, index: index, count: count)
                let output = outputURL(for: input, suffix: " pages", format: .pdf, folder: folder)
                let total = try PDFTools().pageCount(input)
                let removed = Set(settings.pages)
                var keep: [Int] = []
                if total > 0 {
                    // settings.pages is 1-based; keepPages takes 0-based indexes.
                    for page in 1...total where !removed.contains(page) {
                        keep.append(page - 1)
                    }
                }
                guard !keep.isEmpty else {
                    throw ConvertError.unsupported("There are no pages left to keep.")
                }
                try await PDFTools().keepPages(input, pages: keep, output: output)
                handler?(1)
                try add([output], to: &outputs)
            }
            progress?(1)
            return JobResult(outputs: outputs)

        case .pdfToImages:
            let count = inputs.count
            for (index, input) in inputs.enumerated() {
                let handler = slice(progress, index: index, count: count)
                try add(try await PDFTools().pagesToImages(input, format: .png, into: folder, progress: handler), to: &outputs)
            }
            progress?(1)
            return JobResult(outputs: outputs)

        case .pdfToText:
            var texts: [String] = []
            let count = inputs.count
            for (index, input) in inputs.enumerated() {
                let handler = slice(progress, index: index, count: count)
                texts.append(try await PDFTools().text(input, progress: handler))
            }
            progress?(1)
            return JobResult(outputs: [], text: texts.joined(separator: "\n"))

        case .imagesToPDF:
            guard let first = inputs.first else {
                throw ConvertError.unsupported("Pick at least one image.")
            }
            let output = outputURL(for: first, suffix: "", format: .pdf, folder: folder)
            try await PDFTools().imagesToPDF(inputs, pageSize: PageSize.letter, margin: 36, output: output, progress: progress)
            progress?(1)
            return JobResult(outputs: [output])

        case .shiftTiming:
            let count = inputs.count
            for (index, input) in inputs.enumerated() {
                let handler = slice(progress, index: index, count: count)
                let format = formatForExtension(input.pathExtension) ?? .srt
                let output = outputURL(for: input, suffix: " shifted", format: format, folder: folder)
                try SubtitleConverter().shift(input, by: settings.shift, output: output)
                handler?(1)
                try add([output], to: &outputs)
            }
            progress?(1)
            return JobResult(outputs: outputs)

        case .makeZip:
            guard let first = inputs.first else {
                throw ConvertError.unsupported("Pick at least one file.")
            }
            let output = outputURL(for: first, suffix: "", format: .zip, folder: folder)
            try Zipper().zip(inputs, output: output)
            progress?(1)
            return JobResult(outputs: [output])
        }
    }

    // MARK: - Merge / split (video and audio only; PDFs go through PDFTools)

    private static func mergeMedia(_ inputs: [URL], to format: Format, output: URL, progress: ProgressHandler?) async throws {
        let composition = AVMutableComposition()
        var cursor = CMTime.zero
        for input in inputs {
            let asset = AVURLAsset(url: input)
            let duration: CMTime
            let tracks: [AVAssetTrack]
            do {
                duration = try await asset.load(.duration)
                tracks = try await asset.load(.tracks)
            } catch {
                throw ConvertError.unreadable("This file can't be read.")
            }
            guard duration.seconds.isFinite, duration.seconds > 0 else {
                throw ConvertError.unreadable("This file can't be read.")
            }
            for source in tracks where source.mediaType == .video || source.mediaType == .audio {
                if let track = composition.addMutableTrack(withMediaType: source.mediaType, preferredTrackID: kCMPersistentTrackID_Invalid) {
                    try? track.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: source, at: cursor)
                }
            }
            cursor = CMTimeAdd(cursor, duration)
        }
        let fileType: AVFileType = format == .mov ? .mov : .mp4
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            throw ConvertError.unsupported("These files can't be merged.")
        }
        try? FileManager.default.removeItem(at: output)
        do {
            try await session.export(to: output, as: fileType)
        } catch {
            throw ConvertError.failed("Could not merge the files.")
        }
        progress?(1)
    }

    private static func splitMedia(_ input: URL, to format: Format, output: URL, progress: ProgressHandler?) async throws {
        let asset = AVURLAsset(url: input)
        let duration: CMTime
        do {
            duration = try await asset.load(.duration)
        } catch {
            throw ConvertError.unreadable("This file can't be read.")
        }
        let seconds = duration.seconds
        guard seconds.isFinite, seconds > 0 else {
            throw ConvertError.unreadable("This file can't be read.")
        }
        let half = CMTime(seconds: seconds / 2, preferredTimescale: 600)
        let fileType: AVFileType = format == .mov ? .mov : .mp4
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw ConvertError.unsupported("This file can't be split.")
        }
        session.timeRange = CMTimeRange(start: .zero, duration: half)
        try? FileManager.default.removeItem(at: output)
        do {
            try await session.export(to: output, as: fileType)
        } catch {
            throw ConvertError.failed("Could not split the file.")
        }
        progress?(1)
    }

    // MARK: - Helpers

    private enum InputKind {
        case image, video, audio, subtitle, pdf, other
    }

    private static func inputKind(_ url: URL) -> InputKind {
        switch formatForExtension(url.pathExtension) {
        case .jpeg, .png, .heic, .tiff, .bmp, .gif, .webp, .raw: return .image
        case .mp4, .mov, .m4v: return .video
        case .m4a, .wav, .aiff, .caf, .flac, .alac, .mp3: return .audio
        case .srt, .vtt: return .subtitle
        case .pdf: return .pdf
        default: return .other
        }
    }

    private static func formatForExtension(_ ext: String) -> Format? {
        Format.detect(fileExtension: ext)
    }

    /// Turns one input's 0…1 progress into the job's overall 0…1 progress.
    private static func slice(_ progress: ProgressHandler?, index: Int, count: Int) -> ProgressHandler? {
        guard let progress = progress else { return nil }
        let total = Double(max(count, 1))
        let base = Double(index)
        return { value in progress((base + value) / total) }
    }

    private static func outputURL(for input: URL, suffix: String, format: Format, folder: URL) -> URL {
        let name = Naming.outputName(for: input.lastPathComponent, format: format, suffix: suffix, existing: existingNames(in: folder))
        return folder.appendingPathComponent(name)
    }

    private static func existingNames(in folder: URL) -> Set<String> {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return Set(names)
    }

    private static func writeText(_ text: String, to output: URL) throws {
        do {
            try Data(text.utf8).write(to: output, options: .atomic)
        } catch {
            throw ConvertError.failed("Could not save the text.")
        }
    }
}
