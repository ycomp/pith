import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import PithCore

#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// The small "pick another file" sheet: Photos, Files or Paste.
@MainActor
struct PareFilePickerSheet: View {
    @Bindable var model: PareModel
    @Environment(\.dismiss) private var dismiss

    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showFiles = false
    @State private var pasteGate = PasteGate()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Shrink a file")
                .font(.title2.weight(.bold))
                .foregroundStyle(PareTheme.Color.ink)
                .padding(.top, 26)

            PhotosPicker(
                selection: $photoItems,
                maxSelectionCount: 1,
                matching: .any(of: [.images, .videos])
            ) {
                ParePickerOption(title: "Photos", symbol: "photo.on.rectangle", detail: "Pictures and videos")
            }
            .buttonStyle(.plain)

            Button {
                showFiles = true
            } label: {
                ParePickerOption(title: "Files", symbol: "folder", detail: "Anything in Files")
            }
            .buttonStyle(.plain)

            Button {
                paste()
            } label: {
                ParePickerOption(title: "Paste", symbol: "doc.on.clipboard", detail: "From the clipboard")
            }
            .buttonStyle(.plain)

            Spacer(minLength: 0)

            Button("Cancel") { close() }
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(PareTheme.Color.ink2)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 12)
        }
        .padding(.horizontal, 24)
        .background(PareTheme.Color.bg.ignoresSafeArea())
        #if os(iOS)
        .presentationDetents([.height(400)])
        #endif
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.image, .movie, .pdf],
                      allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            Task {
                await model.importFiles([url])
                close()
            }
        }
        .onChange(of: photoItems) { _, items in
            guard !items.isEmpty else { return }
            Task { await loadPhotos(items) }
        }
        .onDisappear { pasteGate.cancel() }
    }

    private func close() {
        pasteGate.cancel()
        model.filePickerOpen = false
        dismiss()
    }

    private func loadPhotos(_ items: [PhotosPickerItem]) async {
        guard let item = items.first else { return }
        guard let data = try? await item.loadTransferable(type: Data.self) else { return }
        let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
        let type = item.supportedContentTypes.first
        let kind: FileKind? = {
            guard let type else { return Format.detect(fileExtension: ext)?.kind }
            let format = Format.detect(utType: type)
            return format?.kind
        }()
        await model.importData(data, suggestedName: "Photo.\(ext)", kind: kind)
        close()
    }

    private func paste() {
        #if os(iOS)
        // Reading the clipboard can block for seconds (another device, the paste prompt), so it stays off the main thread.
        // A paste that arrives after the sheet closed is dropped, so it can't replace the file being shrunk.
        pasteGate.paste(read: { () -> (Data?, [URL]) in
            let board = UIPasteboard.general
            if let data = board.image?.pngData() { return (data, []) }
            return (nil, board.urls ?? [])
        }) { data, urls in
            if let data {
                await model.importData(data, suggestedName: "Pasted photo.png", kind: .image)
            } else if !urls.isEmpty {
                await model.importFiles(urls)
            } else {
                model.showNotice("Nothing to paste.")
                return
            }
            close()
        }
        #else
        let board = NSPasteboard.general
        if let data = board.data(forType: .png) ?? board.data(forType: .tiff) {
            Task {
                await model.importData(data, suggestedName: "Pasted photo.png", kind: .image)
                close()
            }
            return
        }
        if let urls = board.readObjects(forClasses: [NSURL.self]) as? [URL], !urls.isEmpty {
            Task {
                await model.importFiles(urls)
                close()
            }
            return
        }
        model.showNotice("Nothing to paste.")
        #endif
    }
}

private struct ParePickerOption: View {
    let title: String
    let symbol: String
    let detail: String

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(PareTheme.Color.accent)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(PareTheme.Color.ink)
                Text(detail)
                    .font(.system(size: 14))
                    .foregroundStyle(PareTheme.Color.ink2)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(PareTheme.Color.ink3)
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PareTheme.Color.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(PareTheme.Color.hairline, lineWidth: 0.5)
        }
        .contentShape(Rectangle())
    }
}
