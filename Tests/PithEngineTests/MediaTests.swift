import Testing
import PithCore
import Foundation
import AVFoundation
import AudioToolbox
import CoreMedia
import CoreGraphics
@testable import PithEngine
@testable import PithCore

private func tempFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("pith-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

func makeVideo(seconds: Double = 2, size: CGSize = CGSize(width: 320, height: 240), fps: Double = 30, withAudio: Bool = true, in folder: URL) async throws -> URL {
    let url = folder.appendingPathComponent("clip-\(UUID().uuidString).mov")
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: Int(size.width),
        AVVideoHeightKey: Int(size.height)
    ])
    videoInput.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
        kCVPixelBufferWidthKey as String: Int(size.width),
        kCVPixelBufferHeightKey as String: Int(size.height)
    ])
    writer.add(videoInput)

    let sampleRate = 44_100.0
    var asbd = AudioStreamBasicDescription(
        mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
        mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2,
        mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
    var audioFormat: CMAudioFormatDescription?
    var audioInput: AVAssetWriterInput?
    if withAudio {
        CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0, layout: nil,
                                       magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &audioFormat)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 1
        ])
        input.expectsMediaDataInRealTime = false
        writer.add(input)
        audioInput = input
    }

    guard writer.startWriting() else { throw ConvertError.failed("writer: \(String(describing: writer.error))") }
    writer.startSession(atSourceTime: .zero)

    func videoFrame(_ i: Int) -> CVPixelBuffer? {
        guard let pool = adaptor.pixelBufferPool else { return nil }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        guard let pixel = buffer else { return nil }
        CVPixelBufferLockBaseAddress(pixel, [])
        if let base = CVPixelBufferGetBaseAddress(pixel) {
            let bytesPerRow = CVPixelBufferGetBytesPerRow(pixel)
            let color: (UInt8, UInt8, UInt8) = (i / Int(fps)) % 2 == 0 ? (200, 40, 40) : (40, 40, 200)
            for y in 0..<Int(size.height) {
                let row = base.advanced(by: y * bytesPerRow).assumingMemoryBound(to: UInt8.self)
                for x in 0..<Int(size.width) {
                    row[x * 4] = color.2; row[x * 4 + 1] = color.1; row[x * 4 + 2] = color.0; row[x * 4 + 3] = 255
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(pixel, [])
        return pixel
    }

    func audioChunk(at start: Int, frames: Int) -> CMSampleBuffer? {
        guard let audioFormat else { return nil }
        let byteCount = frames * 2
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: byteCount,
                                                 blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
                                                 dataLength: byteCount, flags: 0, blockBufferOut: &block) == noErr, let block else { return nil }
        let samples = (0..<frames).map { i in Int16(sin(2 * Double.pi * 440 * Double(start + i) / sampleRate) * 12_000) }
        _ = samples.withUnsafeBytes { raw in
            CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: byteCount)
        }
        var sample: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: audioFormat, sampleCount: frames,
            presentationTimeStamp: CMTime(value: CMTimeValue(start), timescale: CMTimeScale(sampleRate)),
            packetDescriptions: nil, sampleBufferOut: &sample)
        return sample
    }

    // Interleave: AVAssetWriter stalls one input until the other catches up, so feed whichever is behind.
    let frameCount = Int(seconds * fps)
    let totalAudio = Int(seconds * sampleRate)
    var frame = 0, audioDone = 0
    var videoFinished = false, audioFinished = audioInput == nil
    let deadline = Date().addingTimeInterval(30)
    while !(videoFinished && audioFinished) {
        if writer.status == .failed { throw ConvertError.failed("writer failed: \(String(describing: writer.error))") }
        if Date() > deadline { throw ConvertError.failed("fixture writer stalled v\(frame) a\(audioDone) ready \(videoInput.isReadyForMoreMediaData) \(audioInput?.isReadyForMoreMediaData ?? false)") }
        var progressed = false


        if !videoFinished, videoInput.isReadyForMoreMediaData {
            if frame < frameCount, let pixel = videoFrame(frame) {
                adaptor.append(pixel, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps)))
                frame += 1
            } else {
                videoInput.markAsFinished(); videoFinished = true
            }
            progressed = true
        }
        if !audioFinished, let audioInput, audioInput.isReadyForMoreMediaData {
            if audioDone < totalAudio, let chunk = audioChunk(at: audioDone, frames: min(1024, totalAudio - audioDone)) {
                audioInput.append(chunk)
                audioDone += min(1024, totalAudio - audioDone)
            } else {
                audioInput.markAsFinished(); audioFinished = true
            }
            progressed = true
        }
        if !progressed { try await Task.sleep(nanoseconds: 1_000_000) }
    }

    await writer.finishWriting()
    guard writer.status == .completed else { throw ConvertError.failed("writer: \(String(describing: writer.error))") }
    return url
}

private func makeWAV(seconds: Double = 1, in folder: URL) throws -> URL {
    let url = folder.appendingPathComponent("tone-\(UUID().uuidString).wav")
    var format = AudioStreamBasicDescription(
        mSampleRate: 44_100,
        mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
        mBytesPerPacket: 2,
        mFramesPerPacket: 1,
        mBytesPerFrame: 2,
        mChannelsPerFrame: 1,
        mBitsPerChannel: 16,
        mReserved: 0
    )
    var ref: ExtAudioFileRef?
    let status = ExtAudioFileCreateWithURL(url as CFURL, kAudioFileWAVEType, &format, nil, AudioFileFlags.eraseFile.rawValue, &ref)
    guard status == noErr, let ref else { throw ConvertError.failed("Audio error \(status).") }
    defer { ExtAudioFileDispose(ref) }
    let total = Int(seconds * 44_100)
    var samples = [Int16](repeating: 0, count: total)
    for i in 0..<total {
        let t = Double(i) / 44_100
        samples[i] = Int16(sin(2 * Double.pi * 440 * t) * 12_000)
    }
    var buffer = AudioBufferList(
        mNumberBuffers: 1,
        mBuffers: AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(total * 2), mData: &samples)
    )
    let writeStatus = ExtAudioFileWrite(ref, UInt32(total), &buffer)
    guard writeStatus == noErr else { throw ConvertError.failed("Audio error \(writeStatus).") }
    return url
}

private func makeJPEG(in folder: URL) throws -> URL {
    let url = folder.appendingPathComponent("x.jpg")
    let width = 40, height = 40
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.3, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let image = context.makeImage()!
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    CGImageDestinationFinalize(destination)
    try (data as Data).write(to: url)
    return url
}

private func durationOf(_ url: URL) async throws -> Double {
    let asset = AVURLAsset(url: url)
    let d = try await asset.load(.duration)
    return d.seconds
}

// One at a time: each of these writes a clip and then drives AVFoundation exports.
@Suite(.serialized) struct VideoTests {
    @Test func videoInfoReportsDurationSizeAndAudio() async throws {
        let folder = try tempFolder()
        let video = try await makeVideo(in: folder)
        let info = try await VideoConverter().info(video)
        #expect(abs(info.duration - 2) < 0.15)
        #expect(info.size == CGSize(width: 320, height: 240))
        #expect(info.hasAudio)
    }

    @Test func movToMp4IsPlayable() async throws {
        let folder = try tempFolder()
        let video = try await makeVideo(in: folder)
        let output = folder.appendingPathComponent("out.mp4")
        try await VideoConverter().convert(video, to: .mp4, output: output)
        #expect(FileManager.default.fileExists(atPath: output.path))
        let d = try await durationOf(output)
        #expect(abs(d - 2) < 0.3)
    }

    @Test func compressMakesValidMp4() async throws {
        let folder = try tempFolder()
        let video = try await makeVideo(in: folder)
        let output = folder.appendingPathComponent("small.mp4")
        try await VideoConverter().compress(video, output: output)
        #expect(FileManager.default.fileExists(atPath: output.path))
        let d = try await durationOf(output)
        #expect(abs(d - 2) < 0.3)
    }

    @Test func trimGivesAboutOneSecond() async throws {
        let folder = try tempFolder()
        let video = try await makeVideo(in: folder)
        let output = folder.appendingPathComponent("trim.mp4")
        try await VideoConverter().trim(video, start: 0.5, end: 1.5, output: output)
        let d = try await durationOf(output)
        #expect(abs(d - 1) < 0.2)
    }

    @Test func trimNeverGrowsTheFile() async throws {
        let folder = try tempFolder()
        let video = try await makeVideo(in: folder)
        let output = folder.appendingPathComponent("trim.mov")
        try await VideoConverter().trim(video, start: 0.2, end: 1.6, output: output)
        let size = { (u: URL) in (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? Int) ?? 0 }
        #expect(size(output) > 0)
        #expect(size(output) <= size(video))
    }

    @Test func speedTwoHalvesDuration() async throws {
        let folder = try tempFolder()
        let video = try await makeVideo(in: folder)
        let output = folder.appendingPathComponent("fast.mp4")
        try await VideoConverter().changeSpeed(video, speed: 2, output: output)
        let d = try await durationOf(output)
        #expect(abs(d - 1) < 0.2)
    }

    @Test func speedHalfDoublesDuration() async throws {
        let folder = try tempFolder()
        let video = try await makeVideo(in: folder)
        let output = folder.appendingPathComponent("slow.mp4")
        try await VideoConverter().changeSpeed(video, speed: 0.5, output: output)
        let d = try await durationOf(output)
        #expect(abs(d - 4) < 0.3)
    }

    @Test(arguments: [0.25, 4.0])
    func speedOutsideHalfToTwoKeepsSound(speed: Double) async throws {
        let folder = try tempFolder()
        let video = try await makeVideo(in: folder)
        let output = folder.appendingPathComponent("speed.mp4")
        try await VideoConverter().changeSpeed(video, speed: speed, output: output)
        let audio = try await AVURLAsset(url: output).loadTracks(withMediaType: .audio)
        #expect(audio.count == 1)
        let d = try await durationOf(output)
        #expect(abs(d - 2 / speed) < 0.3)
    }

    @Test func removingMetadataFromAVideoDropsTheLocation() async throws {
        let folder = try tempFolder()
        let plain = try await makeVideo(in: folder)

        let place = "+51.5000-000.1200/"
        let located = folder.appendingPathComponent("located.mov")
        let session = try #require(AVAssetExportSession(asset: AVURLAsset(url: plain), presetName: AVAssetExportPresetPassthrough))
        session.metadata = [AVMetadataIdentifier.quickTimeMetadataLocationISO6709, .quickTimeUserDataLocationISO6709].map { identifier in
            let item = AVMutableMetadataItem()
            item.identifier = identifier
            item.value = place as NSString
            item.dataType = kCMMetadataBaseDataType_UTF8 as String
            return item
        }
        try await session.export(to: located, as: .mov)
        #expect(try Data(contentsOf: located).range(of: Data(place.utf8)) != nil)

        let result = try await Convert.run(.tool(.stripMetadata, ToolSettings()), inputs: [located], into: folder)

        #expect(result.outputs.map(\.lastPathComponent) == ["located clean.mov"])
        let output = try #require(result.outputs.first)
        #expect(try Data(contentsOf: output).range(of: Data(place.utf8)) == nil)
        let asset = AVURLAsset(url: output)
        var items = try await asset.load(.metadata)
        for format in try await asset.load(.availableMetadataFormats) {
            items += try await asset.loadMetadata(for: format)
        }
        for track in try await asset.load(.tracks) {
            items += try await track.load(.metadata)
        }
        #expect(!items.contains { ($0.identifier?.rawValue ?? "").lowercased().contains("location") || $0.identifier == .quickTimeUserDataLocationISO6709 })

        // The frames and sound were copied, not encoded again.
        for type in [AVMediaType.video, .audio] {
            let before = try await AVURLAsset(url: located).loadTracks(withMediaType: type)
            let after = try await asset.loadTracks(withMediaType: type)
            let source = try #require(before.first)
            let copy = try #require(after.first)
            let sourceBytes = try await source.load(.totalSampleDataLength)
            let copyBytes = try await copy.load(.totalSampleDataLength)
            #expect(sourceBytes == copyBytes)
        }
    }

    @Test func removeAudioLeavesNoAudioTrack() async throws {
        let folder = try tempFolder()
        let video = try await makeVideo(in: folder)
        let output = folder.appendingPathComponent("silent.mp4")
        try await VideoConverter().removeAudio(video, output: output)
        let asset = AVURLAsset(url: output)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        #expect(tracks.isEmpty)
    }

    @Test func frameHasRightSize() async throws {
        let folder = try tempFolder()
        let video = try await makeVideo(in: folder)
        let image = try await VideoConverter().frame(video, at: 1.0)
        #expect(image.width == 320)
        #expect(image.height == 240)
    }

    @Test func videoToM4aExtractsAudio() async throws {
        let folder = try tempFolder()
        let video = try await makeVideo(in: folder)
        let output = folder.appendingPathComponent("audio.m4a")
        try await AudioConverter().convert(video, to: .m4a, output: output)
        let d = try await AudioConverter().duration(output)
        #expect(abs(d - 2) < 0.3)
    }
}

@Test func wavConvertsToAllAudioFormats() async throws {
    let folder = try tempFolder()
    let wav = try makeWAV(in: folder)
    let converter = AudioConverter()
    for format in [Format.m4a, .alac, .aiff, .caf, .flac] {
        let output = folder.appendingPathComponent("out-\(format.rawValue).\(format.fileExtension)")
        do { try await converter.convert(wav, to: format, output: output) }
        catch { Issue.record("\(format.rawValue): \(error)"); continue }
        #expect(FileManager.default.fileExists(atPath: output.path))
        let d = try await converter.duration(output)
        #expect(abs(d - 1) < 0.2)
    }
}

@Test func mp3OutputThrowsUnsupported() async throws {
    let folder = try tempFolder()
    let wav = try makeWAV(in: folder)
    let output = folder.appendingPathComponent("out.mp3")
    await #expect(throws: ConvertError.unsupported("This phone can't make MP3 files. M4A plays everywhere MP3 does.")) {
        try await AudioConverter().convert(wav, to: .mp3, output: output)
    }
}

@Test func audioTrimLengthIsRight() async throws {
    let folder = try tempFolder()
    let wav = try makeWAV(seconds: 2, in: folder)
    let output = folder.appendingPathComponent("trim.wav")
    try await AudioConverter().trim(wav, start: 0.5, end: 1.5, output: output)
    let d = try await AudioConverter().duration(output)
    #expect(abs(d - 1) < 0.2)
}

@Test func srtToVttRoundTrips() throws {
    let folder = try tempFolder()
    let srt = folder.appendingPathComponent("a.srt")
    let text = "1\n00:00:01,000 --> 00:00:02,000\nHello\n\n2\n00:00:03,000 --> 00:00:04,000\nWorld\n"
    try text.write(to: srt, atomically: true, encoding: .utf8)
    let vtt = folder.appendingPathComponent("a.vtt")
    try SubtitleConverter().convert(srt, to: .vtt, output: vtt)
    let back = folder.appendingPathComponent("b.srt")
    try SubtitleConverter().convert(vtt, to: .srt, output: back)
    let original = try Subtitles.parseSRT(text)
    let round = try Subtitles.parseSRT(String(contentsOf: back, encoding: .utf8))
    #expect(original.count == round.count)
    #expect(original.map { $0.text } == round.map { $0.text })
    #expect(original.map { $0.start } == round.map { $0.start })
}

@Test func shiftDropsEarlyCues() throws {
    let folder = try tempFolder()
    let srt = folder.appendingPathComponent("a.srt")
    let text = "1\n00:00:00,500 --> 00:00:01,000\nEarly\n\n2\n00:00:03,000 --> 00:00:04,000\nLate\n"
    try text.write(to: srt, atomically: true, encoding: .utf8)
    let output = folder.appendingPathComponent("b.srt")
    try SubtitleConverter().shift(srt, by: -1, output: output)
    let cues = try Subtitles.parseSRT(String(contentsOf: output, encoding: .utf8))
    #expect(cues.count == 1)
    #expect(cues.first?.text == "Late")
}

@Test func zipStartsWithPK() throws {
    let folder = try tempFolder()
    var files: [URL] = []
    for name in ["one.txt", "two.txt", "three.txt"] {
        let url = folder.appendingPathComponent(name)
        try "hello".write(to: url, atomically: true, encoding: .utf8)
        files.append(url)
    }
    let output = folder.appendingPathComponent("bundle.zip")
    try Zipper().zip(files, output: output)
    let data = try Data(contentsOf: output)
    #expect(data.count > 2)
    #expect(data.prefix(2) == Data([0x50, 0x4B]))
}

@Test func convertWritesPngAndAvoidsOverwrite() async throws {
    let folder = try tempFolder()
    let jpeg = try makeJPEG(in: folder)
    let first = try await Convert.run(.convert(to: .png), inputs: [jpeg], into: folder)
    #expect(first.outputs.first?.lastPathComponent == "x.png")
    #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("x.png").path))
    let second = try await Convert.run(.convert(to: .png), inputs: [jpeg], into: folder)
    #expect(second.outputs.first?.lastPathComponent == "x 2.png")
    #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("x 2.png").path))
}
