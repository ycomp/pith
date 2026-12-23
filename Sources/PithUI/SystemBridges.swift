import SwiftUI
import PithCore
import PithEngine

#if os(iOS)
import Photos
import UIKit
#endif

// MARK: - Save to Photos

#if os(iOS)
/// Adds the given image/video files to the Photos library. Returns true on success.
@MainActor
public func saveToPhotos(_ urls: [URL]) async -> Bool {
    guard !urls.isEmpty else { return false }
    let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
    guard status == .authorized || status == .limited else { return false }
    do {
        // Photos runs this block on its own serial queue. Do not inherit MainActor.
        try await PHPhotoLibrary.shared().performChanges { @Sendable in
            for url in urls {
                let options = PHAssetResourceCreationOptions()
                options.shouldMoveFile = false
                let isVideo = Format.detect(fileExtension: url.pathExtension)?.kind == .video
                PHAssetCreationRequest.forAsset().addResource(with: isVideo ? .video : .photo, fileURL: url, options: options)
            }
        }
        return true
    } catch {
        return false
    }
}
#else
@MainActor
public func saveToPhotos(_ urls: [URL]) async -> Bool {
    false
}
#endif

// MARK: - Document exporter

#if os(iOS)
/// Wraps `UIDocumentPickerViewController(forExporting:asCopy:)` so SwiftUI can present it.
public struct DocumentExporter: UIViewControllerRepresentable {
    public let urls: [URL]
    public var onFinish: (() -> Void)?

    public init(urls: [URL], onFinish: (() -> Void)? = nil) {
        self.urls = urls
        self.onFinish = onFinish
    }

    public func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    public func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: urls, asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }

    public func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    public final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onFinish: (() -> Void)?
        init(onFinish: (() -> Void)?) { self.onFinish = onFinish }

        public func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onFinish?()
        }

        public func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onFinish?()
        }
    }
}
#else
/// macOS stub: no document picker bridge in this target.
public struct DocumentExporter: View {
    public let urls: [URL]
    public var onFinish: (() -> Void)?

    public init(urls: [URL], onFinish: (() -> Void)? = nil) {
        self.urls = urls
        self.onFinish = onFinish
    }

    public var body: some View { EmptyView() }
}
#endif
