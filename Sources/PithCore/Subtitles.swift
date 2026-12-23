import Foundation

public struct Cue: Sendable, Equatable {
    public var start: TimeInterval
    public var end: TimeInterval
    public var text: String

    public init(start: TimeInterval, end: TimeInterval, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }
}

public enum SubtitleError: Error, Equatable {
    case unreadable(line: Int)
}

public enum Subtitles {
    /// Parses SRT.
    public static func parseSRT(_ text: String) throws -> [Cue] {
        let lines = splitLines(text)
        var cues: [Cue] = []
        var index = 0
        while index < lines.count {
            // Skip blank lines between blocks.
            if lines[index].trimmingCharacters(in: .whitespaces).isEmpty {
                index += 1
                continue
            }
            // Optional index line.
            var timeLineIndex = index
            if !lines[timeLineIndex].contains("-->") {
                timeLineIndex += 1
            }
            guard timeLineIndex < lines.count, lines[timeLineIndex].contains("-->") else {
                throw SubtitleError.unreadable(line: timeLineIndex + 1)
            }
            let (start, end) = try parseTimeLine(lines[timeLineIndex], lineNumber: timeLineIndex + 1, separator: ",")
            var textLines: [String] = []
            var cursor = timeLineIndex + 1
            while cursor < lines.count, !lines[cursor].trimmingCharacters(in: .whitespaces).isEmpty {
                textLines.append(lines[cursor])
                cursor += 1
            }
            cues.append(Cue(start: start, end: end, text: textLines.joined(separator: "\n")))
            index = cursor
        }
        return cues
    }

    /// Parses WebVTT.
    public static func parseVTT(_ text: String) throws -> [Cue] {
        let lines = splitLines(text)
        var cues: [Cue] = []
        var index = 0
        // Skip the WEBVTT header line.
        if index < lines.count, lines[index].hasPrefix("WEBVTT") {
            index += 1
        }
        while index < lines.count {
            if lines[index].trimmingCharacters(in: .whitespaces).isEmpty {
                index += 1
                continue
            }
            let first = lines[index]
            if first.hasPrefix("NOTE") || first.hasPrefix("STYLE") || first.hasPrefix("REGION") {
                // Skip until blank line.
                while index < lines.count, !lines[index].trimmingCharacters(in: .whitespaces).isEmpty {
                    index += 1
                }
                continue
            }
            var timeLineIndex = index
            if !lines[timeLineIndex].contains("-->") {
                timeLineIndex += 1
            }
            guard timeLineIndex < lines.count, lines[timeLineIndex].contains("-->") else {
                throw SubtitleError.unreadable(line: timeLineIndex + 1)
            }
            let (start, end) = try parseTimeLine(lines[timeLineIndex], lineNumber: timeLineIndex + 1, separator: ".")
            var textLines: [String] = []
            var cursor = timeLineIndex + 1
            while cursor < lines.count, !lines[cursor].trimmingCharacters(in: .whitespaces).isEmpty {
                textLines.append(lines[cursor])
                cursor += 1
            }
            cues.append(Cue(start: start, end: end, text: textLines.joined(separator: "\n")))
            index = cursor
        }
        return cues
    }

    /// SRT out.
    public static func srt(_ cues: [Cue]) -> String {
        var blocks: [String] = []
        for (offset, cue) in cues.enumerated() {
            let start = formatTime(cue.start, separator: ",")
            let end = formatTime(cue.end, separator: ",")
            blocks.append("\(offset + 1)\n\(start) --> \(end)\n\(cue.text)")
        }
        if blocks.isEmpty { return "" }
        return blocks.joined(separator: "\n\n") + "\n"
    }

    /// VTT out.
    public static func vtt(_ cues: [Cue]) -> String {
        var blocks: [String] = []
        for cue in cues {
            let start = formatTime(cue.start, separator: ".")
            let end = formatTime(cue.end, separator: ".")
            blocks.append("\(start) --> \(end)\n\(cue.text)")
        }
        let body = blocks.joined(separator: "\n\n")
        if body.isEmpty { return "WEBVTT\n" }
        return "WEBVTT\n\n" + body + "\n"
    }

    /// Shift every cue by seconds; clamp at 0; drop cues whose end becomes <= 0.
    public static func shifted(_ cues: [Cue], by seconds: TimeInterval) -> [Cue] {
        guard seconds.isFinite else { return cues }
        var result: [Cue] = []
        for cue in cues {
            let newStart = max(0, cue.start + seconds)
            let newEnd = max(0, cue.end + seconds)
            if newEnd <= 0 { continue }
            result.append(Cue(start: newStart, end: newEnd, text: cue.text))
        }
        return result
    }

    // MARK: - Helpers

    private static func splitLines(_ text: String) -> [String] {
        var cleaned = text
        if cleaned.hasPrefix("\u{FEFF}") {
            cleaned.removeFirst()
        }
        cleaned = cleaned.replacingOccurrences(of: "\r\n", with: "\n")
        cleaned = cleaned.replacingOccurrences(of: "\r", with: "\n")
        return cleaned.components(separatedBy: "\n")
    }

    private static func parseTimeLine(_ line: String, lineNumber: Int, separator: String) throws -> (TimeInterval, TimeInterval) {
        let parts = line.components(separatedBy: "-->")
        guard parts.count >= 2 else {
            throw SubtitleError.unreadable(line: lineNumber)
        }
        let startPart = parts[0].trimmingCharacters(in: .whitespaces)
        // End part may have cue settings after the time.
        let endRaw = parts[1].trimmingCharacters(in: .whitespaces)
        let endPart = endRaw.components(separatedBy: " ").first ?? endRaw
        guard let start = parseTime(startPart, separator: separator),
              let end = parseTime(endPart, separator: separator) else {
            throw SubtitleError.unreadable(line: lineNumber)
        }
        return (start, end)
    }

    private static func parseTime(_ value: String, separator: String) -> TimeInterval? {
        let normalized = value.replacingOccurrences(of: ",", with: ".")
        let components = normalized.components(separatedBy: ":")
        guard components.count == 2 || components.count == 3 else { return nil }
        var hours = 0.0
        var minutes = 0.0
        var seconds = 0.0
        if components.count == 3 {
            guard let h = Double(components[0]) else { return nil }
            hours = h
            guard let m = Double(components[1]) else { return nil }
            minutes = m
            guard let s = Double(components[2]) else { return nil }
            seconds = s
        } else {
            guard let m = Double(components[0]) else { return nil }
            minutes = m
            guard let s = Double(components[1]) else { return nil }
            seconds = s
        }
        let total = hours * 3600 + minutes * 60 + seconds
        guard total.isFinite else { return nil }
        return total
    }

    private static func formatTime(_ time: TimeInterval, separator: String) -> String {
        let safe = time.isFinite ? max(0, time) : 0
        let totalMs = Int((safe * 1000).rounded())
        let ms = totalMs % 1000
        let totalSeconds = totalMs / 1000
        let seconds = totalSeconds % 60
        let totalMinutes = totalSeconds / 60
        let minutes = totalMinutes % 60
        let hours = totalMinutes / 60
        return String(format: "%02d:%02d:%02d%@%03d", hours, minutes, seconds, separator, ms)
    }
}
