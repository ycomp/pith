import Foundation
import PithCore
import AVFoundation
import CoreMedia
import CoreGraphics
import UniformTypeIdentifiers

public enum VideoQuality: String, Sendable, CaseIterable, Codable {
    case original, high, medium, small
}

public struct VideoInfo: Sendable, Equatable {
    public var duration: Double
    public var size: CGSize
    public var fps: Double
    public var hasAudio: Bool
}

public struct VideoConverter: Sendable {
    public init() {}

    private static let videoFormats: Set<Format> = [.mp4, .mov, .m4v]

    public func info(_ input: URL) async throws -> VideoInfo {
        let asset = AVURLAsset(url: input)
        let duration: CMTime
        let tracks: [AVAssetTrack]
        do {
            duration = try await asset.load(.duration)
            tracks = try await asset.load(.tracks)
        } catch {
            throw ConvertError.unreadable("This video can't be read.")
        }
        let videoTracks = tracks.filter { $0.mediaType == .video }
        let hasAudio = tracks.contains { $0.mediaType == .audio }
        guard let video = videoTracks.first else {
            throw ConvertError.unsupported("This file has no video track.")
        }
        let naturalSize: CGSize
        let transform: CGAffineTransform
        let fps: Float
        do {
            naturalSize = try await video.load(.naturalSize)
            transform = try await video.load(.preferredTransform)
            fps = try await video.load(.nominalFrameRate)
        } catch {
            throw ConvertError.unreadable("This video can't be read.")
        }
        let upright = naturalSize.applying(transform)
        let size = CGSize(width: abs(upright.width), height: abs(upright.height))
        let seconds = duration.seconds
        return VideoInfo(
            duration: seconds.isFinite ? max(0, seconds) : 0,
            size: size,
            fps: fps.isFinite ? Double(fps) : 0,
            hasAudio: hasAudio
        )
    }

    public func convert(_ input: URL, to format: Format, quality: VideoQuality = .original, output: URL, progress: ProgressHandler? = nil) async throws {
        guard Self.videoFormats.contains(format) else {
            throw ConvertError.unsupported("This video can't be saved as \(format.displayName).")
        }
        let asset = AVURLAsset(url: input)
        let fileType = try Self.fileType(for: format)
        let preset = try await Self.pickPreset(asset: asset, quality: quality, fileType: fileType)
        try await Self.export(asset: asset, preset: preset, fileType: fileType, timeRange: nil, output: output, progress: progress)
    }

    public func compress(_ input: URL, quality: VideoQuality = .medium, output: URL, progress: ProgressHandler? = nil) async throws {
        let asset = AVURLAsset(url: input)
        let format = Self.formatForExtension(output.pathExtension) ?? .mp4
        let fileType = try Self.fileType(for: format)
        let preset = try await Self.pickPreset(asset: asset, quality: quality, fileType: fileType)
        try await Self.export(asset: asset, preset: preset, fileType: fileType, timeRange: nil, output: output, progress: progress)
    }

    public func trim(_ input: URL, start: Double, end: Double, output: URL, progress: ProgressHandler? = nil) async throws {
        guard start.isFinite, end.isFinite, end - start >= 0.1 else {
            throw ConvertError.unsupported("Pick a longer part.")
        }
        let asset = AVURLAsset(url: input)
        let duration: CMTime
        do {
            duration = try await asset.load(.duration)
        } catch {
            throw ConvertError.unreadable("This video can't be read.")
        }
        let total = duration.seconds
        let clampedStart = max(0, min(start, total))
        let clampedEnd = max(clampedStart, min(end, total))
        guard clampedEnd - clampedStart >= 0.1 else {
            throw ConvertError.unsupported("Pick a longer part.")
        }
        let format = Self.formatForExtension(output.pathExtension) ?? .mp4
        let fileType = try Self.fileType(for: format)
        let preset = try await Self.pickPreset(asset: asset, quality: .original, fileType: fileType)
        let range = CMTimeRange(
            start: CMTime(seconds: clampedStart, preferredTimescale: 600),
            end: CMTime(seconds: clampedEnd, preferredTimescale: 600)
        )
        try await Self.export(asset: asset, preset: preset, fileType: fileType, timeRange: range, output: output, progress: progress)
    }

    public func changeSpeed(_ input: URL, speed: Double, output: URL, progress: ProgressHandler? = nil) async throws {
        guard speed.isFinite, speed >= 0.25, speed <= 4 else {
            throw ConvertError.unsupported("Speed must be between 0.25 and 4.")
        }
        let asset = AVURLAsset(url: input)
        let duration: CMTime
        let tracks: [AVAssetTrack]
        do {
            duration = try await asset.load(.duration)
            tracks = try await asset.load(.tracks)
        } catch {
            throw ConvertError.unreadable("This video can't be read.")
        }
        guard let sourceVideo = tracks.first(where: { $0.mediaType == .video }) else {
            throw ConvertError.unsupported("This file has no video track.")
        }
        let sourceAudio = tracks.first(where: { $0.mediaType == .audio })
        let composition = AVMutableComposition()
        guard let videoTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw ConvertError.failed("Could not build the video.")
        }
        let transform: CGAffineTransform
        do {
            transform = try await sourceVideo.load(.preferredTransform)
            try videoTrack.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: sourceVideo, at: .zero)
        } catch {
            throw ConvertError.unreadable("This video can't be read.")
        }
        videoTrack.preferredTransform = transform

        if let sourceAudio {
            if let audioTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                try? audioTrack.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: sourceAudio, at: .zero)
            }
        }

        let newDuration = CMTime(seconds: duration.seconds / speed, preferredTimescale: 600)
        composition.scaleTimeRange(CMTimeRange(start: .zero, duration: duration), toDuration: newDuration)

        let format = Self.formatForExtension(output.pathExtension) ?? .mp4
        let fileType = try Self.fileType(for: format)
        // Spectral time stretching keeps the pitch from 1/32x to 32x, so sound survives every speed offered.
        try await Self.export(asset: composition, preset: AVAssetExportPresetHighestQuality, fileType: fileType, timeRange: nil, pitch: .spectral, output: output, progress: progress)
    }

    /// Copies the picture and sound into a new file without the location and camera details.
    /// Frames are copied as they are when the container allows it.
    public func removeMetadata(_ input: URL, output: URL, progress: ProgressHandler? = nil) async throws {
        let asset = AVURLAsset(url: input)
        // Only picture and sound go into the new file: the other tracks of a video can carry
        // location too, and so can the metadata of the file and of each track.
        let composition = AVMutableComposition()
        var hasVideo = false
        do {
            for source in try await asset.load(.tracks) where source.mediaType == .video || source.mediaType == .audio {
                guard let track = composition.addMutableTrack(withMediaType: source.mediaType, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                    throw ConvertError.failed("Could not build the video.")
                }
                let range = try await source.load(.timeRange)
                try track.insertTimeRange(range, of: source, at: range.start)
                if source.mediaType == .video {
                    track.preferredTransform = try await source.load(.preferredTransform)
                    hasVideo = true
                }
            }
        } catch let error as ConvertError {
            throw error
        } catch {
            throw ConvertError.unreadable("This video can't be read.")
        }
        guard hasVideo else {
            throw ConvertError.unsupported("This file has no video track.")
        }
        let format = Self.formatForExtension(output.pathExtension) ?? .mp4
        let fileType = try Self.fileType(for: format)
        // Passthrough is left out of the list of presets reported for a composition, so ask about it directly.
        let preset: String
        if await AVAssetExportSession.compatibility(ofExportPreset: AVAssetExportPresetPassthrough, with: composition, outputFileType: fileType) {
            preset = AVAssetExportPresetPassthrough
        } else {
            preset = try await Self.pickPreset(asset: composition, quality: .original, fileType: fileType)
        }
        try await Self.export(asset: composition, preset: preset, fileType: fileType, timeRange: nil, stripMetadata: true, output: output, progress: progress)
    }

    public func removeAudio(_ input: URL, output: URL, progress: ProgressHandler? = nil) async throws {
        let asset = AVURLAsset(url: input)
        let duration: CMTime
        let tracks: [AVAssetTrack]
        do {
            duration = try await asset.load(.duration)
            tracks = try await asset.load(.tracks)
        } catch {
            throw ConvertError.unreadable("This video can't be read.")
        }
        guard let sourceVideo = tracks.first(where: { $0.mediaType == .video }) else {
            throw ConvertError.unsupported("This file has no video track.")
        }
        let composition = AVMutableComposition()
        guard let videoTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw ConvertError.failed("Could not build the video.")
        }
        let transform: CGAffineTransform
        do {
            transform = try await sourceVideo.load(.preferredTransform)
            try videoTrack.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: sourceVideo, at: .zero)
        } catch {
            throw ConvertError.unreadable("This video can't be read.")
        }
        videoTrack.preferredTransform = transform

        let format = Self.formatForExtension(output.pathExtension) ?? .mp4
        let fileType = try Self.fileType(for: format)
        let preset: String
        if await AVAssetExportSession.exportPresets(compatibleWith: composition).contains(AVAssetExportPresetPassthrough) {
            preset = AVAssetExportPresetPassthrough
        } else {
            preset = AVAssetExportPresetHighestQuality
        }
        try await Self.export(asset: composition, preset: preset, fileType: fileType, timeRange: nil, output: output, progress: progress)
    }

    public func frame(_ input: URL, at time: Double, maxSize: CGSize? = nil) async throws -> CGImage {
        guard time.isFinite else {
            throw ConvertError.unsupported("Pick a time.")
        }
        let asset = AVURLAsset(url: input)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        if let maxSize, maxSize.width.isFinite, maxSize.height.isFinite, maxSize.width > 0, maxSize.height > 0 {
            generator.maximumSize = maxSize
        }
        let cmTime = CMTime(seconds: max(0, time), preferredTimescale: 600)
        do {
            let (image, _) = try await generator.image(at: cmTime)
            return image
        } catch {
            throw ConvertError.failed("Could not read a frame.")
        }
    }

    // MARK: - Helpers

    private static func fileType(for format: Format) throws -> AVFileType {
        switch format {
        case .mp4: return .mp4
        case .mov: return .mov
        case .m4v: return .m4v
        default: throw ConvertError.unsupported("This video can't be saved as \(format.displayName).")
        }
    }

    private static func formatForExtension(_ ext: String) -> Format? {
        switch ext.lowercased() {
        case "mp4": return .mp4
        case "mov": return .mov
        case "m4v": return .m4v
        default: return nil
        }
    }

    private static func presetName(for quality: VideoQuality) -> String {
        switch quality {
        case .original: return AVAssetExportPresetPassthrough
        case .high: return AVAssetExportPresetHEVCHighestQuality
        case .medium: return AVAssetExportPreset1920x1080
        case .small: return AVAssetExportPreset1280x720
        }
    }

    private static func pickPreset(asset: AVAsset, quality: VideoQuality, fileType: AVFileType) async throws -> String {
        let compatible = await AVAssetExportSession.exportPresets(compatibleWith: asset)
        let candidates: [String]
        switch quality {
        case .original:
            // Copy the frames when possible; if it has to re-encode, HEVC keeps it from growing.
            candidates = [AVAssetExportPresetPassthrough, AVAssetExportPresetHEVCHighestQuality, AVAssetExportPresetHighestQuality]
        case .high:
            candidates = [AVAssetExportPresetHEVCHighestQuality, AVAssetExportPresetHighestQuality]
        case .medium:
            candidates = [AVAssetExportPreset1920x1080, AVAssetExportPreset1280x720, AVAssetExportPresetMediumQuality]
        case .small:
            candidates = [AVAssetExportPreset1280x720, AVAssetExportPresetLowQuality]
        }
        for name in candidates where compatible.contains(name) {
            // The synchronous supportedFileTypes can come back empty for passthrough before the
            // asset's tracks load, which silently forced a re-encode; ask the async check instead.
            if await AVAssetExportSession.compatibility(ofExportPreset: name, with: asset, outputFileType: fileType) {
                return name
            }
        }
        throw ConvertError.unsupported("This video can't be saved as \(fileTypeName(fileType)).")
    }

    private static func fileTypeName(_ type: AVFileType) -> String {
        switch type {
        case .mp4: return "MP4"
        case .mov: return "MOV"
        case .m4v: return "M4V"
        default: return "this format"
        }
    }

    private static func export(asset: AVAsset, preset: String, fileType: AVFileType, timeRange: CMTimeRange?, pitch: AVAudioTimePitchAlgorithm? = nil, stripMetadata: Bool = false, output: URL, progress: ProgressHandler?) async throws {
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw ConvertError.unsupported("This video can't be saved.")
        }
        if let timeRange {
            session.timeRange = timeRange
        }
        if let pitch {
            session.audioTimePitchAlgorithm = pitch
        }
        if stripMetadata {
            session.metadata = []
            session.metadataItemFilter = .forSharing()
        }
        try? FileManager.default.removeItem(at: output)
        do {
            if let progress {
                let states = session.states(updateInterval: 0.2)
                let task = Task {
                    for await state in states {
                        if case .exporting(let fraction) = state {
                            let value = fraction.totalUnitCount > 0 ? min(max(fraction.fractionCompleted, 0), 1) : 0
                            progress(value)
                        }
                    }
                }
                defer { task.cancel() }
                try await session.export(to: output, as: fileType)
            } else {
                try await session.export(to: output, as: fileType)
            }
        } catch is CancellationError {
            throw ConvertError.cancelled
        } catch {
            if Task.isCancelled { throw ConvertError.cancelled }
            throw ConvertError.failed("Could not save the video.")
        }
        progress?(1)
    }
}
