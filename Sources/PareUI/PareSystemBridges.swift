import SwiftUI
import PithCore
import PithEngine

#if os(iOS)
import Photos
import PhotosUI
import UIKit
import UniformTypeIdentifiers
#endif

// MARK: - Save to Photos

#if os(iOS)
/// Adds the given image/video files to the Photos library. Returns true on success.
@MainActor
public func pareSaveToPhotos(_ urls: [URL]) async -> Bool {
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
public func pareSaveToPhotos(_ urls: [URL]) async -> Bool { false }
#endif

// MARK: - Share sheet

#if os(iOS)
/// Wraps `UIActivityViewController` so a screen can present the system share
/// sheet for a file it already has on disk.
public struct PareShareSheet: UIViewControllerRepresentable {
    public let items: [Any]

    public init(items: [Any]) {
        self.items = items
    }

    public func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    public func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
#else
public struct PareShareSheet: View {
    public let items: [Any]

    public init(items: [Any]) {
        self.items = items
    }

    public var body: some View { EmptyView() }
}
#endif

// MARK: - Limited Photos

#if os(iOS)
/// Presents the system picker for which photos a limited-access app may see.
/// The completion runs after the user finishes choosing.
@MainActor
public func parePresentLimitedLibraryPicker(completion: @escaping @MainActor () -> Void) {
    guard let scene = UIApplication.shared.connectedScenes
        .compactMap({ $0 as? UIWindowScene })
        .first(where: { $0.activationState == .foregroundActive }),
        let root = scene.windows.first(where: \.isKeyWindow)?.rootViewController
    else { return }
    var top = root
    while let presented = top.presentedViewController { top = presented }
    PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: top) { _ in
        Task { @MainActor in completion() }
    }
}
#endif

// MARK: - Downloads folder picker

#if os(iOS)
/// Opens the Files picker on a folder and returns the security-scoped URL.
public struct PareFolderPicker: UIViewControllerRepresentable {
    public var onPick: (URL) -> Void
    public var onCancel: () -> Void

    public init(onPick: @escaping (URL) -> Void, onCancel: @escaping () -> Void) {
        self.onPick = onPick
        self.onCancel = onCancel
    }

    public func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick, onCancel: onCancel) }

    public func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }

    public func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    public final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        let onCancel: () -> Void

        init(onPick: @escaping (URL) -> Void, onCancel: @escaping () -> Void) {
            self.onPick = onPick
            self.onCancel = onCancel
        }

        public func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard let url = urls.first else { onCancel(); return }
            onPick(url)
        }

        public func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onCancel()
        }
    }
}
#else
public struct PareFolderPicker: View {
    public var onPick: (URL) -> Void
    public var onCancel: () -> Void

    public init(onPick: @escaping (URL) -> Void, onCancel: @escaping () -> Void) {
        self.onPick = onPick
        self.onCancel = onCancel
    }

    public var body: some View { EmptyView() }
}
#endif

// MARK: - Save to Files

#if os(iOS)
public struct PareDocumentExporter: UIViewControllerRepresentable {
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
public struct PareDocumentExporter: View {
    public let urls: [URL]
    public var onFinish: (() -> Void)?

    public init(urls: [URL], onFinish: (() -> Void)? = nil) {
        self.urls = urls
        self.onFinish = onFinish
    }

    public var body: some View { EmptyView() }
}
#endif
