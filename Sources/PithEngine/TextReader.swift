import Foundation
import PithCore
import Vision
import CoreGraphics
import ImageIO

public struct TextReader: Sendable {
    public init() {}

    public func text(in image: CGImage) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true
            try Self.run(request, on: image)
            let observations = request.results ?? []
            let sorted = observations.sorted { $0.boundingBox.midY > $1.boundingBox.midY }
            let lines = sorted.compactMap { $0.topCandidates(1).first?.string }
            return lines.joined(separator: "\n")
        }.value
    }

    public func text(inImageAt url: URL) async throws -> String {
        guard let image = OrientedImage.load(url) else {
            throw ConvertError.unreadable(url.lastPathComponent)
        }
        return try await text(in: image)
    }

    public func codes(inImageAt url: URL) async throws -> [String] {
        guard let image = OrientedImage.load(url) else {
            throw ConvertError.unreadable(url.lastPathComponent)
        }
        return try await Task.detached(priority: .userInitiated) {
            let request = VNDetectBarcodesRequest()
            try Self.run(request, on: image)
            let observations = request.results ?? []
            let sorted = observations.sorted { $0.boundingBox.midY > $1.boundingBox.midY }
            var seen = Set<String>()
            var payloads: [String] = []
            for obs in sorted {
                if let value = obs.payloadStringValue, !seen.contains(value) {
                    seen.insert(value)
                    payloads.append(value)
                }
            }
            return payloads
        }.value
    }

    /// `perform` reports a failure by throwing (and also to a request's completion handler, so none is used:
    /// resuming a continuation from both places crashed the app).
    private static func run(_ request: VNRequest, on image: CGImage) throws {
        do {
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        } catch {
            throw ConvertError.failed(error.localizedDescription)
        }
    }
}
