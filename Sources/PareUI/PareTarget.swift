import Foundation
import PithCore

/// Where a file has to fit. The last one is
/// remembered between launches.
public struct PareTarget: Equatable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case discord, email, whatsapp, imessage, slack, half, custom
    }

    public var kind: Kind
    /// Only meaningful for `.custom`.
    public var customMB: Double

    public init(kind: Kind = .discord, customMB: Double = 25) {
        self.kind = kind
        self.customMB = max(0.1, customMB)
    }

    /// The picker’s order.
    public static let kinds: [Kind] = [.discord, .email, .whatsapp, .imessage, .slack, .half, .custom]

    public var name: String {
        switch kind {
        case .discord: return "Discord"
        case .email: return "Email"
        case .whatsapp: return "WhatsApp"
        case .imessage: return "iMessage"
        case .slack: return "Slack"
        case .half: return "Half size"
        case .custom: return "Custom"
        }
    }

    /// The fixed byte limit for a named destination, in decimal bytes.
    public func byteLimit(kind fileKind: FileKind?) -> Int64? {
        switch kind {
        case .discord: return 10_000_000
        case .email: return 25_000_000
        case .whatsapp:
            // WhatsApp compresses photos to its own standard instead of a byte cap.
            return fileKind == .image ? nil : 16_000_000
        case .imessage: return 100_000_000
        case .slack: return 1_000_000_000
        case .half: return nil
        case .custom: return Int64((customMB * 1_000_000).rounded())
        }
    }

    /// Photos chosen for WhatsApp are re-encoded to this long edge and quality.
    public func isPhotoQuality(for fileKind: FileKind?) -> Bool {
        kind == .whatsapp && fileKind == .image
    }

    public var isHalfSize: Bool { kind == .half }

    /// The little line after a picker row: "10 MB", "photo quality", "50%", "25 MB".
    public func limitText(for fileKind: FileKind?) -> String {
        switch kind {
        case .discord: return "10 MB"
        case .email: return "25 MB"
        case .whatsapp: return fileKind == .image ? "photo quality" : "16 MB"
        case .imessage: return "100 MB"
        case .slack: return "1 GB"
        case .half: return "50%"
        case .custom: return "\(Self.megabytes(customMB)) MB"
        }
    }

    /// The hint’s target phrase: "under 10 MB", "half size", "photo quality".
    public func goalText(for fileKind: FileKind?) -> String {
        if isPhotoQuality(for: fileKind) { return "photo quality" }
        if isHalfSize { return "half size" }
        return "under \(limitText(for: fileKind))"
    }

    /// The byte goal for this file, when there is one.
    public func goalBytes(for bytes: Int64, fileKind: FileKind?) -> Int64? {
        if isHalfSize { return max(1, bytes / 2) }
        if let limit = byteLimit(kind: fileKind) { return limit }
        return nil
    }

    /// "Already fits Discord", or the custom form "Already fits 25 MB".
    public func alreadyFitsText(for fileKind: FileKind?) -> String {
        if kind == .custom { return "Already fits \(limitText(for: fileKind))" }
        return "Already fits \(name)"
    }

    static func megabytes(_ value: Double) -> String {
        if value == value.rounded() { return String(Int(value)) }
        return String(format: "%.1f", value)
    }
}
