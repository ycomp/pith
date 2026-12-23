import Foundation

public enum Naming {
    /// Output file name: the original base name plus the new extension. Never overwrites.
    public static func outputName(for original: String, format: Format, suffix: String? = nil, existing: Set<String>) -> String {
        let ext = format.fileExtension
        let base = baseName(of: original)
        let stem: String
        // Callers pass " trimmed" or "trimmed"; either way there's exactly one space.
        let cleanSuffix = suffix?.trimmingCharacters(in: .whitespaces) ?? ""
        if !cleanSuffix.isEmpty {
            stem = "\(base) \(cleanSuffix)"
        } else {
            stem = base
        }
        var candidate = "\(stem).\(ext)"
        var counter = 2
        while existing.contains(candidate) {
            candidate = "\(stem) \(counter).\(ext)"
            counter += 1
        }
        return candidate
    }

    /// The original name without its final extension. A leading dot is part of the base, not an extension.
    private static func baseName(of original: String) -> String {
        guard let dotIndex = original.lastIndex(of: ".") else { return original }
        if dotIndex == original.startIndex { return original }
        return String(original[original.startIndex..<dotIndex])
    }
}
