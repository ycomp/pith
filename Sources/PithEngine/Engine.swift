import Foundation
import PithCore
import ImageIO
import UniformTypeIdentifiers

/// Progress callback: 0...1, called on any thread; may be called often.
public typealias ProgressHandler = @Sendable (Double) -> Void

public enum ConvertError: Error, Equatable, LocalizedError {
    case unreadable(String)
    case unsupported(String)
    case failed(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .unreadable(let name):
            return "Couldn't open \(name)."
        case .unsupported(let reason):
            return reason
        case .failed(let reason):
            return "The conversion stopped: \(reason)."
        case .cancelled:
            return "Cancelled."
        }
    }
}

/// Options that apply to image output.
public struct ImageOptions: Sendable, Equatable, Codable {
    public var quality: Double
    public var maxPixelSize: Int?
    public var keepMetadata: Bool
    /// For JPEG and HEIC: the file size to aim for. `quality` is then the highest quality tried,
    /// and the picture is scaled down if low quality alone can't get there.
    public var targetBytes: Int?

    public init(quality: Double = 0.85, maxPixelSize: Int? = nil, keepMetadata: Bool = false, targetBytes: Int? = nil) {
        self.quality = quality
        self.maxPixelSize = maxPixelSize
        self.keepMetadata = keepMetadata
        self.targetBytes = targetBytes
    }
}

/// Runs work off the caller's thread. Canceling the caller cancels the work too.
func offThread<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
    let task = Task.detached(priority: .userInitiated) { try await work() }
    return try await withTaskCancellationHandler {
        try await task.value
    } onCancel: {
        task.cancel()
    }
}

func checkNotCancelled() throws {
    if Task.isCancelled { throw ConvertError.cancelled }
}

/// Lets `write` fill a temporary file and moves it to `output` only if the job wasn't canceled,
/// so a canceled job leaves nothing behind and never replaces a newer result.
func writeUnlessCancelled(to output: URL, _ write: (URL) throws -> Void) throws {
    try checkNotCancelled()
    let temp = output.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).\(output.pathExtension)")
    defer { try? FileManager.default.removeItem(at: temp) }
    try write(temp)
    try checkNotCancelled()
    do {
        try? FileManager.default.removeItem(at: output)
        try FileManager.default.moveItem(at: temp, to: output)
    } catch {
        throw ConvertError.failed("couldn't save \(output.lastPathComponent)")
    }
}

public enum Engine {
    /// Which formats this device can write, checked once.
    public static let capabilities: Capabilities = {
        let imageTypes = Set(CGImageDestinationCopyTypeIdentifiers() as? [String] ?? [])
        var writable = Set<Format>()
        for format in Format.allCases {
            switch format.kind {
            case .image:
                if format == .webp {
                    if imageTypes.contains("org.webmproject.webp") { writable.insert(format) }
                } else if imageTypes.contains(format.utType.identifier) {
                    writable.insert(format)
                }
            default:
                if format != .mp3 && format != .raw && format != .webp {
                    writable.insert(format)
                }
            }
        }
        return Capabilities(writable: writable)
    }()
}
