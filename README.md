# Pith

Pith is a Swift and SwiftUI project with two iPhone apps that convert and shrink files on the device: **Kiln** (converter and small file tools) and **Pare** (shrink a file to fit a size limit), built on a shared engine that uses Apple's own frameworks.

![Kiln: home screen, video formats, and the light theme](docs/kiln.png)

Simulator screenshots with sample data. The sizes and percentages in them are demo values, not measurements.

It is a young project with real bugs, listed under [Known problems](#known-problems). Read that list before you trust it with a file you care about. Keep your originals.

## What Kiln converts

| You have | You can get |
|---|---|
| JPEG, PNG, HEIC, TIFF, BMP, GIF, WebP, RAW (DNG, CR2, CR3, NEF, ARW, RAF, ORF, RW2, SRW, PEF) | JPEG, PNG, HEIC, TIFF, BMP, GIF, PDF, and WebP only if the system can write it |
| MP4, MOV, M4V | MP4, MOV, M4V, M4A, WAV |
| M4A, AAC, WAV, AIFF, CAF, FLAC, ALAC, MP3 | M4A, WAV, FLAC, AIFF, ALAC, CAF |
| PDF | PNG, JPEG, plain text |
| SRT, VTT | VTT, SRT |

Tools: compress (JPEG and HEIC) and resize pictures, remove location and camera info from pictures and video, copy text from a picture (OCR), read QR codes and barcodes, pictures to PDF; compress, trim, mute and change the speed of video (0.5x to 4x on screen, 0.25x to 4x in the engine, sound kept); extract and trim audio (a trimmed MP3 comes out as M4A); compress, merge, split and remove PDF pages; shift subtitle timing; and make a ZIP.

The size targets for JPEG and HEIC (1 MB, 500 KB, and so on) lower the quality, and shrink the picture if that is not enough. Compressing a PDF turns its pages into pictures, so text stops being selectable. Removing location from a video copies only the picture and sound into the new file: the sound is kept, and subtitle and other extra tracks are left behind. Videos with more than one sound track have not been tested. Compress PDF and pages to images draw notes, signatures and filled form fields into the page, and follow the page rotation. PDFs that need a password to open are refused.

## What it does not do

Pith uses Apple's frameworks only, with no FFmpeg, so:

- No MP3 output (MP3 is read only). No OGG or WMA in or out.
- No MKV, WebM or AVI input.
- No SVG output. No RAR. ZIP is created, never opened.
- No RAW output.
- WebP output depends on what the system's ImageIO can write. On iPhone this is usually not offered.
- No Compress for PNG and other pictures that are not JPEG or HEIC in Kiln. Use Resize.

## What Pare does

Pick a photo, video or PDF, pick a target, and Pare makes a smaller copy. Targets (decimal megabytes, hard coded, and services may change their real limits; values from `Sources/PareUI/PareTarget.swift`): Discord 10 MB, email 25 MB, WhatsApp 16 MB (photos use a 1600 px long edge instead of a byte target, from `Sources/PareUI/PareCompressor.swift`), iMessage 100 MB, Slack 1 GB, half size, or a custom size.

It does not always reach the target:

- Photos come out as JPEG with metadata removed. Very small targets can fail.
- Video gets one retry at the smallest preset. Long videos may still be too big.
- PDFs get a single fixed pass, whatever the target. Pages are turned into images, so text stops being selectable and links and forms are lost. The result can be bigger than the original.

Pare can suggest recent large files if you give it Photos access: items over 5 MB from the last 14 days, at most 5 (`Sources/PareUI/PareSuggestions.swift`).

## Privacy

There is no networking code in this repo: no accounts, analytics or uploads. The system photo picker may download an item from iCloud when you pick it, and anything you share goes wherever you send it.

## Known problems

Found by reading the code. None were tried on a phone.

- **Resize and Remove info** can't save RAW, or WebP where the system can't write it, so they show an error.
- **Cancel** does not stop sound conversion or sound trimming, which can still finish and write their file. Later files in the same job are not started.
- **One bad file fails the whole job.** If you convert several files and one can't be read, the finished ones are removed too, and you have to run the rest again.
- **Mute** may encode the picture again instead of copying it.
- **Video compress size estimates** are rough guesses from a fixed bitrate and can be far off, especially for 4K.
- Pictures to PDF puts every picture on a US Letter page (`Sources/PithEngine/Convert.swift`).
- Kiln forgets your picture settings and last format on relaunch. Pare can lose its recent list after an update.
- Copies of imported files are not cleaned up, so app storage grows.
- Animated GIFs stay animated only from GIF to GIF without resizing. Multi-page TIFFs keep the first page. HDR, depth and Live Photo data are lost.
- The ASCII loading animation in Pare has not been watched on a real, slow file load.
- Save to Photos (pictures and video) and Paste have not been tried by hand in the running app.
- Screen changes that compile but have not been tried by hand: Delete and Undo in Kiln, the compress size dial and PDF compress panel, the video compress labels, the tool row on narrow iPhones, the reworded tool descriptions, the error messages on tool screens, and the locked PDF notice in Pare.

## More screens

More simulator screenshots from an earlier build, with demo values.

Kiln tools:

![Kiln tool screens: resize, trim, speed, remove pages](docs/kiln-tools.png)

Pare:

![Pare: empty, file picked, target picker, done, already fits, large text](docs/pare.png)

## Build and run

You need a Mac with Xcode (built with Xcode 27.3 here; the package needs Swift 6, per `Package.swift`) and iOS 18 or newer. A free Apple ID is enough for your own phone.

1. Open `Host/PithHost.xcodeproj` in Xcode.
2. Signing is switched off in the project. For each target (`PithHost` is Kiln, `PareHost` is Pare), in Build Settings set **Code Signing Allowed** to Yes. Then under Signing & Capabilities, pick your personal team.
3. If Xcode says the bundle identifier is taken, change it to one of your own.
4. Choose your phone or a simulator and press Run.
5. On a phone you may need to turn on Developer Mode and trust your developer certificate in Settings.

With a free Apple ID the app stops opening after a short time until you run it again from Xcode, and Apple limits how many such apps a device can hold.

The project file is generated from `Host/project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen). Run `xcodegen generate` in `Host` after changing it.

Run the tests with:

```sh
swift test
```

To compile both apps without signing, which is how they were checked here:

```sh
cd Host
xcodebuild -project PithHost.xcodeproj -scheme PithHost -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
xcodebuild -project PithHost.xcodeproj -scheme PareHost -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

The signing steps above were not tried on a phone from this copy.

## Use the engine as a package

The root `Package.swift` defines `PithCore` (formats and rules), `PithEngine` (conversion), `PithUI` (Kiln's screens) and `PareUI` (Pare's screens), for iOS 18 and macOS 15. The API is not stable.

```swift
import PithEngine

let result = try await Convert.run(.convert(to: .jpeg), inputs: [photoURL], into: outputFolder)
print(result.outputs)
```

The engine has some of the problems above, so check its output. The apps do not run on macOS: there is no Mac host app, and sharing, saving and paste are stubs there.

## Related projects

- [FFmpegKit](https://github.com/arthenica/ffmpeg-kit) wraps FFmpeg for iOS and others and handles far more formats than this does. It is retired and archived; its author continues it as [FFmpegKitNext](https://github.com/arthenica/ffmpeg-kit-next), distributed as source. It is LGPL 3.0, or GPL with some options. If you need MKV, OGG or MP3 output, look there.
- [ios-video-converter](https://github.com/IgorShadurin/ios-video-converter) and [ios-video-to-audio](https://github.com/IgorShadurin/ios-video-to-audio): SwiftUI and AVFoundation converters for video and audio.
- [ios-swiftui-ffmpeg-video-converter](https://github.com/timsonner/ios-swiftui-ffmpeg-video-converter): movie format conversion in SwiftUI.
- [VideoCompressor-iOS](https://github.com/zh152-del/VideoCompressor-iOS): batch video compression on the device (MIT).
- [neon-video-compressor-ios](https://github.com/shaforostoff/neon-video-compressor-ios): an x265 and FFmpeg video compressor (GPL 2.0).
- [mac-file-converter](https://github.com/np235/mac-file-converter): a native on-device converter for macOS.

No code from these is used here. Some have no license file, so check before reusing theirs.

## Credits and license

The loading animation in `Sources/AsciiRevealKit` is adapted from [ascii-reveal](https://github.com/quanhoangindex/ascii-reveal) by Quan Hoang (MIT). See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Pith is released under the [MIT + No Capture License, version 1.1 (MITNC-1.1)](LICENSE). It is source-available, not open source as the Open Source Initiative defines it. You may use, change, share and sell this work, unless the license excludes you: section 2 shuts out AI companies that do what it describes. The adapted loading animation keeps its own MIT notice.

The first published version (commit f5b547f) came out under the MIT license. Copies of that version stay under MIT.
