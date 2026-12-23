import Foundation
import PithCore
import PithEngine

/// The engine side of Pare. Photos search JPEG quality, videos pick the highest
/// export preset whose estimated size fits, PDFs go through PDFKit's repaginate.
enum PareCompressor {
    static func compress(
        file: PareFile,
        target: PareTarget,
        goalBytes: Int64?,
        into folder: URL,
        progress: ProgressHandler? = nil
    ) async throws -> PareCompressionResult {
        let before = file.bytes
        switch file.kind {
        case .image:
            return try await compressImage(file, target: target, goalBytes: goalBytes,
                                           before: before, into: folder, progress: progress)
        case .video:
            return try await compressVideo(file, target: target, goalBytes: goalBytes,
                                           before: before, into: folder, progress: progress)
        case .pdf:
            return try await compressPDF(file, target: target, goalBytes: goalBytes,
                                         before: before, into: folder, progress: progress)
        default:
            throw ConvertError.unsupported("Pare only shrinks photos, videos and PDFs.")
        }
    }

    // MARK: - Photos

    private static func compressImage(
        _ file: PareFile,
        target: PareTarget,
        goalBytes: Int64?,
        before: Int64,
        into folder: URL,
        progress: ProgressHandler?
    ) async throws -> PareCompressionResult {
        let temp = try makeTemp()
        defer { try? FileManager.default.removeItem(at: temp) }

        // WhatsApp photos are re-encoded to WhatsApp's own standard, not a byte cap.
        if target.isPhotoQuality(for: .image) {
            let quality = 0.8
            let output = temp.appendingPathComponent("photo.jpg")
            try await ImageConverter().convert(
                file.url, to: .jpeg, output: output,
                options: ImageOptions(quality: quality, maxPixelSize: 1600, keepMetadata: false)
            )
            progress?(1)
            let after = fileSize(output)
            let final = try moveToOutput(output, from: file, folder: folder)
            return PareCompressionResult(
                outputs: [final], beforeBytes: before, afterBytes: after, fit: true,
                limitBytes: nil, targetName: target.name
            )
        }

        guard let goal = goalBytes else {
            throw ConvertError.unsupported("Pick a size for this file.")
        }

        // Binary search the quality axis. Every attempt writes its own file so the
        // best one can be moved straight to the output folder.
        var low = 0.05
        var high = 0.95
        var attempts: [(quality: Double, url: URL, bytes: Int64)] = []
        var smallest: (quality: Double, url: URL, bytes: Int64)?
        let iterations = 6

        for index in 0..<iterations {
            let quality = (low + high) / 2
            let output = temp.appendingPathComponent("photo-\(index).jpg")
            try await ImageConverter().convert(
                file.url, to: .jpeg, output: output,
                options: ImageOptions(quality: quality, maxPixelSize: nil, keepMetadata: false)
            )
            let bytes = fileSize(output)
            attempts.append((quality, output, bytes))
            if smallest == nil || bytes < smallest!.bytes {
                smallest = (quality, output, bytes)
            }
            if bytes <= goal {
                low = quality
            } else {
                high = quality
            }
            progress?(Double(index + 1) / Double(iterations) * 0.95)
        }

        let bestFit = attempts.filter { $0.bytes <= goal }.max { $0.quality < $1.quality }
        let chosen = bestFit ?? smallest
        guard let chosen else {
            throw ConvertError.failed("Couldn’t compress this photo.")
        }
        let final = try moveToOutput(chosen.url, from: file, folder: folder)
        progress?(1)
        let after = fileSize(final)
        let fit = after <= goal
        return PareCompressionResult(
            outputs: [final],
            beforeBytes: before,
            afterBytes: after,
            fit: fit,
            limitBytes: goal,
            targetName: target.name,
            smallestBytes: fit ? nil : (smallest?.bytes ?? after)
        )
    }

    // MARK: - Videos

    private static func compressVideo(
        _ file: PareFile,
        target: PareTarget,
        goalBytes: Int64?,
        before: Int64,
        into folder: URL,
        progress: ProgressHandler?
    ) async throws -> PareCompressionResult {
        guard let goal = goalBytes else {
            throw ConvertError.unsupported("Pick a size for this video.")
        }
        let info = try? await VideoConverter().info(file.url)
        let duration = max(info?.duration ?? 0, 1)

        // The same rough bitrates Kiln's compress panel quotes.
        func estimate(_ quality: VideoQuality) -> Int64 {
            let bitrate: Double
            switch quality {
            case .original: return before
            case .high: bitrate = 5_300_000
            case .medium: bitrate = 3_200_000
            case .small: bitrate = 1_100_000
            }
            return Int64(bitrate * duration / 8)
        }

        // Highest preset whose estimate fits; otherwise the lowest.
        let candidates: [VideoQuality] = [.high, .medium, .small]
        var quality = candidates.first { estimate($0) <= goal } ?? .small

        let ext = ["mov", "mp4", "m4v"].contains(file.url.pathExtension.lowercased())
            ? file.url.pathExtension.lowercased() : "mp4"
        let temp = try makeTemp()
        defer { try? FileManager.default.removeItem(at: temp) }

        func export(_ quality: VideoQuality, progress base: Double, span: Double) async throws -> URL {
            let output = temp.appendingPathComponent("video.\(ext)")
            try? FileManager.default.removeItem(at: output)
            let handler: ProgressHandler?
            if let report = progress {
                handler = { value in
                    report(base + min(max(value, 0), 1) * span)
                }
            } else {
                handler = nil
            }
            try await VideoConverter().compress(file.url, quality: quality, output: output, progress: handler)
            return output
        }

        var output = try await export(quality, progress: 0, span: 0.9)
        if fileSize(output) > goal, quality != .small {
            quality = .small
            output = try await export(quality, progress: 0.9, span: 0.09)
        }
        progress?(1)
        let outFormat: Format = ext == "mov" ? .mov : (ext == "m4v" ? .m4v : .mp4)
        let final = try moveToOutput(output, from: file, folder: folder, format: outFormat)
        let finalSize = fileSize(final)
        let fit = finalSize <= goal
        return PareCompressionResult(
            outputs: [final],
            beforeBytes: before,
            afterBytes: finalSize,
            fit: finalSize <= goal,
            limitBytes: goal,
            targetName: target.name,
            smallestBytes: fit ? nil : finalSize
        )
    }

    // MARK: - PDFs

    private static func compressPDF(
        _ file: PareFile,
        target: PareTarget,
        goalBytes: Int64?,
        before: Int64,
        into folder: URL,
        progress: ProgressHandler?
    ) async throws -> PareCompressionResult {
        guard let goal = goalBytes else {
            throw ConvertError.unsupported("Pick a size for this PDF.")
        }
        let temp = try makeTemp()
        defer { try? FileManager.default.removeItem(at: temp) }
        let output = temp.appendingPathComponent("document.pdf")
        try await PDFTools().compress(file.url, output: output, progress: progress)
        progress?(1)
        let final = try moveToOutput(output, from: file, folder: folder, format: .pdf)
        let after = fileSize(final)
        let fit = after <= goal
        return PareCompressionResult(
            outputs: [final],
            beforeBytes: before,
            afterBytes: after,
            fit: fit,
            limitBytes: goal,
            targetName: target.name,
            smallestBytes: fit ? nil : after
        )
    }

    // MARK: - Helpers

    private static func makeTemp() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("pare-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func moveToOutput(
        _ source: URL,
        from file: PareFile,
        folder: URL,
        format: Format? = nil
    ) throws -> URL {
        // A canceled job must not put its file over a newer one's.
        try Task.checkCancellation()
        let existing = Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
        let outFormat = format ?? Format.detect(fileExtension: source.pathExtension) ?? .jpeg
        let name = Naming.outputName(for: file.name, format: outFormat, suffix: "compressed", existing: existing)
        let destination = folder.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: destination)
        do {
            try FileManager.default.moveItem(at: source, to: destination)
        } catch {
            throw ConvertError.failed("Couldn’t save the compressed file.")
        }
        return destination
    }
}
