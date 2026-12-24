import CoreGraphics
import Foundation
import Vision

public struct OCRTextBlock: Codable, Hashable, Sendable {
    public let text: String
    public let confidence: Double
    public let normalizedBoundingBox: PointRect

    public init(text: String, confidence: Double, normalizedBoundingBox: PointRect) {
        self.text = text
        self.confidence = confidence
        self.normalizedBoundingBox = normalizedBoundingBox
    }
}

public struct OCRResult: Codable, Hashable, Sendable {
    public let fullText: String
    public let blocks: [OCRTextBlock]

    public init(fullText: String, blocks: [OCRTextBlock]) {
        self.fullText = fullText
        self.blocks = blocks
    }
}

public struct DecodedBarcode: Codable, Hashable, Sendable {
    public let payload: String
    public let symbology: String
    public let normalizedBoundingBox: PointRect

    public init(payload: String, symbology: String, normalizedBoundingBox: PointRect) {
        self.payload = payload
        self.symbology = symbology
        self.normalizedBoundingBox = normalizedBoundingBox
    }
}

public struct VisionAnalyzer: Sendable {
    public init() {}

    public func extractText(
        from image: CGImage,
        recognitionLanguages: [String] = ["zh-Hans", "en-US", "ja-JP"]
    ) async throws -> OCRResult {
        try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = recognitionLanguages

            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            try handler.perform([request])

            let observations = request.results ?? []
            var blocks: [OCRTextBlock] = []
            blocks.reserveCapacity(observations.count)

            for observation in observations {
                guard let candidate = observation.topCandidates(1).first else { continue }
                let box = Self.topLeftNormalizedRect(from: observation.boundingBox)
                blocks.append(
                    OCRTextBlock(
                        text: candidate.string,
                        confidence: Double(candidate.confidence),
                        normalizedBoundingBox: box
                    )
                )
            }

            let fullText = blocks.map(\.text).joined(separator: "\n")
            return OCRResult(fullText: fullText, blocks: blocks)
        }.value
    }

    public func decodeBarcodes(from image: CGImage) async throws -> [DecodedBarcode] {
        try await Task.detached(priority: .userInitiated) {
            let request = VNDetectBarcodesRequest()
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            try handler.perform([request])

            let observations = request.results ?? []
            return observations.compactMap { observation in
                guard let payload = observation.payloadStringValue else { return nil }
                return DecodedBarcode(
                    payload: payload,
                    symbology: observation.symbology.rawValue,
                    normalizedBoundingBox: Self.topLeftNormalizedRect(from: observation.boundingBox)
                )
            }
        }.value
    }

    private static func topLeftNormalizedRect(from visionRect: CGRect) -> PointRect {
        PointRect(
            x: Double(visionRect.origin.x),
            y: Double(1.0 - visionRect.origin.y - visionRect.size.height),
            width: Double(visionRect.size.width),
            height: Double(visionRect.size.height)
        )
    }
}
