import Foundation

public enum ByteSize {
    /// Human size, base 1000 like Finder/Files.
    public static func string(_ bytes: Int64) -> String {
        if bytes < 0 { return "0 bytes" }
        if bytes == 0 { return "0 bytes" }
        if bytes == 1 { return "1 byte" }
        if bytes < 1000 { return "\(bytes) bytes" }

        let units = ["KB", "MB", "GB", "TB", "PB"]
        var value = Double(bytes) / 1000.0
        var unitIndex = 0
        while value >= 1000.0 && unitIndex < units.count - 1 {
            value /= 1000.0
            unitIndex += 1
        }
        let unit = units[unitIndex]
        if value < 10.0 {
            let rounded = (value * 10).rounded() / 10
            if rounded == rounded.rounded() {
                return "\(Int(rounded)) \(unit)"
            }
            return String(format: "%.1f", rounded) + " \(unit)"
        } else {
            let rounded = value.rounded()
            return "\(Int(rounded)) \(unit)"
        }
    }

    /// "2.4 MB → 610 KB" style change description.
    public static func change(from: Int64, to: Int64) -> String {
        guard from > 0, to >= 0 else { return "Same size" }
        let ratio = Double(to) / Double(from)
        if abs(ratio - 1.0) <= 0.01 {
            return "Same size"
        }
        if ratio < 1.0 {
            let percent = Int(((1.0 - ratio) * 100).rounded())
            return "\(percent)% smaller"
        }
        if ratio >= 2.0 {
            let factor = (ratio * 10).rounded() / 10
            if factor == factor.rounded() {
                return "\(Int(factor))× bigger"
            }
            return String(format: "%.1f", factor) + "× bigger"
        }
        let percent = Int(((ratio - 1.0) * 100).rounded())
        return "\(percent)% bigger"
    }
}
