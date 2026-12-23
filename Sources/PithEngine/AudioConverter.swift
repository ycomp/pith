import Foundation
import PithCore
import AVFoundation
import AudioToolbox
import CoreMedia

public struct AudioOptions: Sendable, Equatable, Codable {
    public var bitrate: Int
    public var sampleRate: Double?
    public init(bitrate: Int = 192_000, sampleRate: Double? = nil) {
        self.bitrate = bitrate
        self.sampleRate = sampleRate
    }
}

private final class ExtAudioFileHandle {
    let ref: ExtAudioFileRef
    init(_ ref: ExtAudioFileRef) { self.ref = ref }
    deinit { ExtAudioFileDispose(ref) }
}

public struct AudioConverter: Sendable {
    public init() {}

    private static let videoExtensions: Set<String> = ["mp4", "mov", "m4v"]

    public func duration(_ input: URL) async throws -> Double {
        let asset = AVURLAsset(url: input)
        do {
            let d = try await asset.load(.duration)
            let s = d.seconds
            return s.isFinite ? max(0, s) : 0
        } catch {
            throw ConvertError.unreadable("This audio can't be read.")
        }
    }

    public func convert(_ input: URL, to format: Format, options: AudioOptions = .init(), output: URL, progress: ProgressHandler? = nil) async throws {
        if format == .mp3 {
            throw ConvertError.unsupported("This phone can't make MP3 files. M4A plays everywhere MP3 does.")
        }
        let spec = try Self.outputSpec(for: format, options: options)
        let source = try await Self.audioSource(input)
        defer { if let temp = source.temp { try? FileManager.default.removeItem(at: temp) } }
        try await Self.copyAudio(from: source.url, to: output, spec: spec, start: nil, end: nil, progress: progress)
    }

    public func trim(_ input: URL, start: Double, end: Double, output: URL, progress: ProgressHandler? = nil) async throws {
        guard start.isFinite, end.isFinite, end - start >= 0.1 else {
            throw ConvertError.unsupported("Pick a longer part.")
        }
        let format = Self.formatForExtension(output.pathExtension) ?? .m4a
        let spec = try Self.outputSpec(for: format, options: .init())
        let source = try await Self.audioSource(input)
        defer { if let temp = source.temp { try? FileManager.default.removeItem(at: temp) } }
        try await Self.copyAudio(from: source.url, to: output, spec: spec, start: max(0, start), end: end, progress: progress)
    }

    // MARK: - Source resolution

    private struct AudioSource {
        var url: URL
        var temp: URL?
    }

    private static func audioSource(_ input: URL) async throws -> AudioSource {
        let ext = input.pathExtension.lowercased()
        if videoExtensions.contains(ext) {
            let temp = FileManager.default.temporaryDirectory
                .appendingPathComponent("pith-audio-\(UUID().uuidString).m4a")
            let asset = AVURLAsset(url: input)
            guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
                throw ConvertError.unsupported("This video has no audio.")
            }
            do {
                try await session.export(to: temp, as: .m4a)
            } catch {
                throw ConvertError.failed("Could not read the video's audio.")
            }
            return AudioSource(url: temp, temp: temp)
        }
        return AudioSource(url: input, temp: nil)
    }

    // MARK: - Output spec

    private struct OutputSpec {
        var fileType: AudioFileTypeID
        var formatID: AudioFormatID
        var sampleRate: Double
        var channels: UInt32
        var bitsPerChannel: UInt32
        var bytesPerFrame: UInt32
        var framesPerPacket: UInt32
        var bitrate: Int
        var isCompressed: Bool
    }

    private static func outputSpec(for format: Format, options: AudioOptions) throws -> OutputSpec {
        let rate = (options.sampleRate.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }) ?? 44_100
        let bitrate = options.bitrate > 0 ? options.bitrate : 192_000
        switch format {
        case .m4a:
            return OutputSpec(fileType: kAudioFileM4AType, formatID: kAudioFormatMPEG4AAC, sampleRate: rate, channels: 2, bitsPerChannel: 0, bytesPerFrame: 0, framesPerPacket: 1024, bitrate: bitrate, isCompressed: true)
        case .alac:
            return OutputSpec(fileType: kAudioFileM4AType, formatID: kAudioFormatAppleLossless, sampleRate: rate, channels: 2, bitsPerChannel: 16, bytesPerFrame: 0, framesPerPacket: 4096, bitrate: 0, isCompressed: true)
        case .wav:
            return OutputSpec(fileType: kAudioFileWAVEType, formatID: kAudioFormatLinearPCM, sampleRate: rate, channels: 2, bitsPerChannel: 16, bytesPerFrame: 4, framesPerPacket: 1, bitrate: 0, isCompressed: false)
        case .aiff:
            return OutputSpec(fileType: kAudioFileAIFFType, formatID: kAudioFormatLinearPCM, sampleRate: rate, channels: 2, bitsPerChannel: 16, bytesPerFrame: 4, framesPerPacket: 1, bitrate: 0, isCompressed: false)
        case .caf:
            return OutputSpec(fileType: kAudioFileCAFType, formatID: kAudioFormatLinearPCM, sampleRate: rate, channels: 2, bitsPerChannel: 16, bytesPerFrame: 4, framesPerPacket: 1, bitrate: 0, isCompressed: false)
        case .flac:
            return OutputSpec(fileType: kAudioFileFLACType, formatID: kAudioFormatFLAC, sampleRate: rate, channels: 2, bitsPerChannel: 16, bytesPerFrame: 0, framesPerPacket: 4096, bitrate: 0, isCompressed: true)
        default:
            throw ConvertError.unsupported("This phone can't make \(format.displayName) files.")
        }
    }

    private static func formatForExtension(_ ext: String) -> Format? {
        switch ext.lowercased() {
        case "m4a": return .m4a
        case "alac": return .alac
        case "wav": return .wav
        case "aiff", "aif": return .aiff
        case "caf": return .caf
        case "flac": return .flac
        default: return nil
        }
    }

    // MARK: - Copy loop

    private static func copyAudio(from input: URL, to output: URL, spec: OutputSpec, start: Double?, end: Double?, progress: ProgressHandler?) async throws {
        try? FileManager.default.removeItem(at: output)
        let inputURL = input
        let outputURL = output
        let total = await (try? AudioConverter().duration(inputURL)) ?? 0
        try await Task.detached(priority: .userInitiated) {
            var readStatus = noErr
            var readRef: ExtAudioFileRef?
            readStatus = ExtAudioFileOpenURL(inputURL as CFURL, &readRef)
            guard readStatus == noErr, let readRef else {
                throw ConvertError.failed("Audio error \(readStatus).")
            }
            let reader = ExtAudioFileHandle(readRef)

            var clientFormat = AudioStreamBasicDescription(
                mSampleRate: 0,
                mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                mBytesPerPacket: 0,
                mFramesPerPacket: 1,
                mBytesPerFrame: 0,
                mChannelsPerFrame: 2,
                mBitsPerChannel: 32,
                mReserved: 0
            )
            var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            var status = ExtAudioFileGetProperty(reader.ref, kExtAudioFileProperty_FileDataFormat, &size, &clientFormat)
            if status != noErr {
                throw ConvertError.failed("Audio error \(status).")
            }
            let sourceRate = clientFormat.mSampleRate
            let sourceChannels = clientFormat.mChannelsPerFrame
            let channels: UInt32 = sourceChannels > 0 ? min(sourceChannels, 2) : 2
            let rate = sourceRate > 0 ? sourceRate : 44_100
            clientFormat = AudioStreamBasicDescription(
                mSampleRate: rate,
                mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                mBytesPerPacket: 4 * channels,
                mFramesPerPacket: 1,
                mBytesPerFrame: 4 * channels,
                mChannelsPerFrame: channels,
                mBitsPerChannel: 32,
                mReserved: 0
            )
            status = ExtAudioFileSetProperty(reader.ref, kExtAudioFileProperty_ClientDataFormat, UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &clientFormat)
            if status != noErr {
                throw ConvertError.failed("Audio error \(status).")
            }

            if let start, start > 0 {
                let frame = AVAudioFramePosition(start * rate)
                status = ExtAudioFileSeek(reader.ref, frame)
                if status != noErr {
                    throw ConvertError.failed("Audio error \(status).")
                }
            }

            var writeRef: ExtAudioFileRef?
            var fileFormat = AudioStreamBasicDescription(
                mSampleRate: spec.sampleRate,
                mFormatID: spec.formatID,
                // AIFF stores big-endian samples; WAV and CAF little-endian.
                mFormatFlags: spec.formatID == kAudioFormatLinearPCM
                    ? kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked | (spec.fileType == kAudioFileAIFFType ? kAudioFormatFlagIsBigEndian : 0)
                    : 0,
                mBytesPerPacket: spec.bytesPerFrame,
                mFramesPerPacket: spec.framesPerPacket,
                mBytesPerFrame: spec.bytesPerFrame,
                mChannelsPerFrame: spec.channels,
                mBitsPerChannel: spec.bitsPerChannel,
                mReserved: 0
            )
            status = ExtAudioFileCreateWithURL(outputURL as CFURL, spec.fileType, &fileFormat, nil, AudioFileFlags.eraseFile.rawValue, &writeRef)
            guard status == noErr, let writeRef else {
                throw ConvertError.failed("Audio error \(status).")
            }
            let writer = ExtAudioFileHandle(writeRef)

            var writeClient = clientFormat
            status = ExtAudioFileSetProperty(writer.ref, kExtAudioFileProperty_ClientDataFormat, UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &writeClient)
            if status != noErr {
                throw ConvertError.failed("Audio error \(status).")
            }

            if spec.isCompressed && spec.bitrate > 0 {
                var converter: AudioConverterRef?
                var converterSize = UInt32(MemoryLayout<AudioConverterRef?>.size)
                status = ExtAudioFileGetProperty(writer.ref, kExtAudioFileProperty_AudioConverter, &converterSize, &converter)
                if status == noErr, let converter {
                    var bitrate = UInt32(spec.bitrate)
                    _ = AudioConverterSetProperty(converter, kAudioConverterEncodeBitRate, UInt32(MemoryLayout<UInt32>.size), &bitrate)
                    // Tell ExtAudioFile the converter changed, so the new bitrate is used.
                    var config: CFPropertyList? = nil
                    _ = ExtAudioFileSetProperty(writer.ref, kExtAudioFileProperty_ConverterConfig, UInt32(MemoryLayout<CFPropertyList?>.size), &config)
                }
            }


            let chunkFrames: UInt32 = 4096
            let byteCount = Int(chunkFrames) * Int(clientFormat.mBytesPerFrame)
            let buffer = UnsafeMutableRawPointer.allocate(byteCount: byteCount, alignment: 16)
            defer { buffer.deallocate() }

            let endFrame: AVAudioFramePosition? = end.map { AVAudioFramePosition($0 * rate) }
            var framesDone: AVAudioFramePosition = 0
            let totalFrames = total > 0 ? AVAudioFramePosition(total * rate) : 0

            while true {
                if Task.isCancelled { throw ConvertError.cancelled }
                var frames = chunkFrames
                if let endFrame {
                    let remaining = endFrame - (AVAudioFramePosition((start ?? 0) * rate) + framesDone)
                    if remaining <= 0 { break }
                    frames = UInt32(min(AVAudioFramePosition(chunkFrames), remaining))
                }
                var audioBuffer = AudioBufferList(
                    mNumberBuffers: 1,
                    mBuffers: AudioBuffer(mNumberChannels: channels, mDataByteSize: UInt32(byteCount), mData: buffer)
                )
                status = ExtAudioFileRead(reader.ref, &frames, &audioBuffer)
                if status != noErr {
                    throw ConvertError.failed("Audio error \(status).")
                }
                if frames == 0 { break }
                var outBuffer = AudioBufferList(
                    mNumberBuffers: 1,
                    mBuffers: AudioBuffer(mNumberChannels: channels, mDataByteSize: frames * clientFormat.mBytesPerFrame, mData: buffer)
                )
                status = ExtAudioFileWrite(writer.ref, frames, &outBuffer)
                if status != noErr {
                    throw ConvertError.failed("Audio error \(status).")
                }
                framesDone += AVAudioFramePosition(frames)
                if totalFrames > 0, let progress {
                    let value = Double(framesDone) / Double(totalFrames)
                    progress(value.isFinite ? min(max(value, 0), 1) : 0)
                }
            }
            progress?(1)
        }.value
    }
}
