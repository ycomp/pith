import Foundation
import PithCore

public struct Zipper: Sendable {
    public init() {}

    public func zip(_ files: [URL], output: URL) throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("pith-zip-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }

        var used = Set<String>()
        for file in files {
            try checkNotCancelled()
            var name = file.lastPathComponent
            if name.isEmpty { name = "file" }
            var candidate = name
            var counter = 2
            while used.contains(candidate) {
                let base = (name as NSString).deletingPathExtension
                let ext = (name as NSString).pathExtension
                candidate = ext.isEmpty ? "\(base) \(counter)" : "\(base) \(counter).\(ext)"
                counter += 1
            }
            used.insert(candidate)
            let destination = folder.appendingPathComponent(candidate)
            do {
                try fm.copyItem(at: file, to: destination)
            } catch {
                throw ConvertError.unreadable("Could not read \(file.lastPathComponent).")
            }
        }

        // The coordinator's zip only exists inside the block, so copy it there.
        try writeUnlessCancelled(to: output) { temp in
            var copied = false
            var coordError: NSError?
            NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &coordError) { url in
                copied = (try? fm.copyItem(at: url, to: temp)) != nil
            }
            if let coordError {
                throw ConvertError.failed("Could not make the zip: \(coordError.localizedDescription)")
            }
            guard copied else {
                throw ConvertError.failed("Could not save the zip.")
            }
        }
    }
}
