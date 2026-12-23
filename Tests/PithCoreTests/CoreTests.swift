import Testing
import Foundation
import UniformTypeIdentifiers
@testable import PithCore

// MARK: - Naming

@Test func namingBasicConversion() {
    #expect(Naming.outputName(for: "IMG_0042.HEIC", format: .jpeg, existing: []) == "IMG_0042.jpg")
}

@Test func namingAvoidsExisting() {
    #expect(Naming.outputName(for: "a.png", format: .jpeg, existing: ["a.jpg"]) == "a 2.jpg")
}

@Test func namingAvoidsTwoExisting() {
    #expect(Naming.outputName(for: "a.png", format: .jpeg, existing: ["a.jpg", "a 2.jpg"]) == "a 3.jpg")
}

@Test func namingNoExtension() {
    #expect(Naming.outputName(for: "noext", format: .png, existing: []) == "noext.png")
}

@Test func namingHiddenFile() {
    #expect(Naming.outputName(for: ".hidden", format: .png, existing: []) == ".hidden.png")
}

@Test func namingMultipleDots() {
    #expect(Naming.outputName(for: "my.file.name.mov", format: .mp4, existing: []) == "my.file.name.mp4")
}

@Test func namingWithSuffix() {
    #expect(Naming.outputName(for: "a.jpg", format: .jpeg, suffix: "compressed", existing: []) == "a compressed.jpg")
}

// MARK: - ByteSize

@Test func byteSizeZero() {
    #expect(ByteSize.string(0) == "0 bytes")
}

@Test func byteSizeOne() {
    #expect(ByteSize.string(1) == "1 byte")
}

@Test func byteSize999() {
    #expect(ByteSize.string(999) == "999 bytes")
}

@Test func byteSize1000() {
    #expect(ByteSize.string(1000) == "1 KB")
}

@Test func byteSize1500() {
    #expect(ByteSize.string(1500) == "1.5 KB")
}

@Test func byteSize610000() {
    #expect(ByteSize.string(610_000) == "610 KB")
}

@Test func byteSize2400000() {
    #expect(ByteSize.string(2_400_000) == "2.4 MB")
}

@Test func byteSize1GB() {
    #expect(ByteSize.string(1_000_000_000) == "1 GB")
}

@Test func byteSizeChangeSmaller() {
    #expect(ByteSize.change(from: 2_400_000, to: 610_000) == "75% smaller")
}

@Test func byteSizeChangeBiggerRatio() {
    #expect(ByteSize.change(from: 1_000_000, to: 2_300_000) == "2.3× bigger")
}

@Test func byteSizeChangeBiggerPercent() {
    #expect(ByteSize.change(from: 1_000_000, to: 1_400_000) == "40% bigger")
}

@Test func byteSizeChangeSame() {
    #expect(ByteSize.change(from: 1_000_000, to: 1_005_000) == "Same size")
}

// MARK: - Format.detect

@Test func detectJPGExtensions() {
    #expect(Format.detect(fileExtension: "jpg") == .jpeg)
    #expect(Format.detect(fileExtension: "jpeg") == .jpeg)
    #expect(Format.detect(fileExtension: "jpe") == .jpeg)
    #expect(Format.detect(fileExtension: "JPG") == .jpeg)
    #expect(Format.detect(fileExtension: "JPEG") == .jpeg)
}

@Test func detectTIFF() {
    #expect(Format.detect(fileExtension: "tif") == .tiff)
    #expect(Format.detect(fileExtension: "tiff") == .tiff)
    #expect(Format.detect(fileExtension: "TIF") == .tiff)
}

@Test func detectHEIC() {
    #expect(Format.detect(fileExtension: "heic") == .heic)
    #expect(Format.detect(fileExtension: "heif") == .heic)
    #expect(Format.detect(fileExtension: "heics") == .heic)
    #expect(Format.detect(fileExtension: "HEIC") == .heic)
}

@Test func detectAIFF() {
    #expect(Format.detect(fileExtension: "aif") == .aiff)
    #expect(Format.detect(fileExtension: "aiff") == .aiff)
    #expect(Format.detect(fileExtension: "AIF") == .aiff)
}

@Test func detectAAC() {
    #expect(Format.detect(fileExtension: "aac") == .m4a)
    #expect(Format.detect(fileExtension: "AAC") == .m4a)
}

@Test func detectQT() {
    #expect(Format.detect(fileExtension: "qt") == .mov)
    #expect(Format.detect(fileExtension: "QT") == .mov)
}

@Test func detectRAWExtensions() {
    for ext in ["dng", "cr2", "cr3", "nef", "arw", "raf", "orf", "rw2", "srw", "pef"] {
        #expect(Format.detect(fileExtension: ext) == .raw)
        #expect(Format.detect(fileExtension: ext.uppercased()) == .raw)
    }
}

@Test func detectUnknown() {
    #expect(Format.detect(fileExtension: "xyz") == nil)
    #expect(Format.detect(fileExtension: "") == nil)
}

// MARK: - Catalog order rules

@Test func catalogHEIC() {
    let outputs = Catalog.outputs(for: .heic)
    #expect(outputs.first == .jpeg)
    #expect(!outputs.contains(.heic))
}

@Test func catalogPNG() {
    let outputs = Catalog.outputs(for: .png, caps: Capabilities(writable: Capabilities.standard.writable.union([.webp])))
    #expect(outputs.first == .jpeg)
    #expect(outputs.dropFirst().first == .webp)
    #expect(!outputs.contains(.png))
}

@Test func catalogJPEG() {
    let outputs = Catalog.outputs(for: .jpeg)
    #expect(outputs.first == .png)
    #expect(outputs.dropFirst().first == .heic)
    #expect(!outputs.contains(.jpeg))
}

@Test func catalogRAW() {
    let outputs = Catalog.outputs(for: .raw)
    #expect(outputs.first == .jpeg)
    #expect(!outputs.contains(.raw))
}

@Test func catalogMOV() {
    let outputs = Catalog.outputs(for: .mov)
    #expect(outputs == [.mp4, .m4v, .m4a, .wav])
}

@Test func catalogM4A() {
    let outputs = Catalog.outputs(for: .m4a)
    #expect(outputs == [.wav, .flac, .aiff, .alac, .caf])
}

@Test func catalogALAC() {
    let outputs = Catalog.outputs(for: .alac)
    #expect(outputs == [.m4a, .wav, .flac, .aiff, .caf])
}

@Test func catalogPDF() {
    #expect(Catalog.outputs(for: .pdf) == [.png, .jpeg, .txt])
}

@Test func catalogSRT() {
    #expect(Catalog.outputs(for: .srt) == [.vtt])
}

@Test func catalogVTT() {
    #expect(Catalog.outputs(for: .vtt) == [.srt])
}

@Test func catalogTXTAndZIPEmpty() {
    #expect(Catalog.outputs(for: .txt) == [])
    #expect(Catalog.outputs(for: .zip) == [])
}

// MARK: - Capabilities filtering

@Test func capabilitiesWithoutWebP() {
    var writable = Set(Format.allCases)
    writable.remove(.webp)
    writable.remove(.mp3)
    writable.remove(.raw)
    let caps = Capabilities(writable: writable)
    let outputs = Catalog.outputs(for: .png, caps: caps)
    #expect(!outputs.contains(.webp))
}

@Test func capabilitiesStandardExcludesWebP() {
    let outputs = Catalog.outputs(for: .png)
    #expect(!outputs.contains(.webp))
}

// MARK: - Selection intersection

@Test func selectionEmpty() {
    #expect(Catalog.outputs(forSelection: []) == [])
}

@Test func selectionMixed() {
    #expect(Catalog.outputs(forSelection: [.png, .pdf]) == [])
}

@Test func selectionTwoImages() {
    let outputs = Catalog.outputs(forSelection: [.png, .jpeg])
    #expect(outputs.contains(.pdf))
    #expect(!outputs.contains(.png))
    #expect(!outputs.contains(.jpeg))
}

// MARK: - Multi-selection tools

@Test func toolsTwoPDFsHaveMerge() {
    let tools = Catalog.tools(forSelection: [.pdf, .pdf])
    #expect(tools.contains(.merge))
}

@Test func toolsTwoImagesHaveImagesToPDF() {
    let tools = Catalog.tools(forSelection: [.png, .jpeg])
    #expect(tools.contains(.imagesToPDF))
}

@Test func toolsOneImageNoImagesToPDF() {
    let tools = Catalog.tools(forSelection: [.png])
    #expect(!tools.contains(.imagesToPDF))
}

@Test func toolsMakeZipAlwaysPresent() {
    #expect(Catalog.tools(forSelection: [.png]).contains(.makeZip))
    #expect(Catalog.tools(forSelection: [.pdf, .pdf]).contains(.makeZip))
}

// MARK: - SRT parsing

@Test func srtRoundTripWithCRLFAndBOM() throws {
    let input = "\u{FEFF}1\r\n00:00:01,000 --> 00:00:02,500\r\nHello\r\n\r\n2\r\n00:00:03,000 --> 00:00:04,000\r\nWorld\r\n"
    let cues = try Subtitles.parseSRT(input)
    #expect(cues.count == 2)
    #expect(cues[0].start == 1.0)
    #expect(cues[0].end == 2.5)
    #expect(cues[0].text == "Hello")
    #expect(cues[1].text == "World")
    let output = Subtitles.srt(cues)
    #expect(output == "1\n00:00:01,000 --> 00:00:02,500\nHello\n\n2\n00:00:03,000 --> 00:00:04,000\nWorld\n")
}

@Test func srtUnreadableLineNumber() {
    let input = "1\n00:00:01,000 --> 00:00:02,500\nHello\n\n2\nnot a time line\nWorld\n"
    do {
        _ = try Subtitles.parseSRT(input)
        Issue.record("Expected throw")
    } catch let error as SubtitleError {
        #expect(error == .unreadable(line: 6))
    } catch {
        Issue.record("Wrong error")
    }
}

// MARK: - VTT parsing

@Test func vttWithNoteAndSettings() throws {
    let input = "WEBVTT\n\nNOTE This is a comment\n\n00:00:01.000 --> 00:00:02.500 align:start\nHello\n\n00:00:03.000 --> 00:00:04.000\nWorld\n"
    let cues = try Subtitles.parseVTT(input)
    #expect(cues.count == 2)
    #expect(cues[0].start == 1.0)
    #expect(cues[0].end == 2.5)
    #expect(cues[0].text == "Hello")
    #expect(cues[1].text == "World")
}

@Test func vttMMSSFormat() throws {
    let input = "WEBVTT\n\n01:30.500 --> 02:00.000\nShort\n"
    let cues = try Subtitles.parseVTT(input)
    #expect(cues.count == 1)
    #expect(cues[0].start == 90.5)
    #expect(cues[0].end == 120.0)
}

// MARK: - Shift

@Test func shiftClampsAtZero() {
    let cues = [Cue(start: 1.0, end: 2.0, text: "A")]
    let shifted = Subtitles.shifted(cues, by: -1.5)
    #expect(shifted.count == 1)
    #expect(shifted[0].start == 0)
    #expect(shifted[0].end == 0.5)
}

@Test func shiftDropsCuesEndingBeforeZero() {
    let cues = [Cue(start: 1.0, end: 2.0, text: "A")]
    let shifted = Subtitles.shifted(cues, by: -3.0)
    #expect(shifted.isEmpty)
}


@Test func suffixGetsExactlyOneSpace() {
    #expect(Naming.outputName(for: "Skate clip.mov", format: .mov, suffix: " trimmed", existing: []) == "Skate clip trimmed.mov")
    #expect(Naming.outputName(for: "Skate clip.mov", format: .mov, suffix: "trimmed", existing: []) == "Skate clip trimmed.mov")
}
