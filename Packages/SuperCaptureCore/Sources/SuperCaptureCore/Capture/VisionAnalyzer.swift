import CoreGraphics
import CoreText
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

actor VisionWarmupCoordinator {
    static let shared = VisionWarmupCoordinator()

    private enum WarmupState {
        case warming(Task<Void, Never>)
        case warmed
    }

    private let performWarmup: @Sendable ([String]) async -> Bool
    private var states: [[String]: WarmupState] = [:]

    init(
        performWarmup: @escaping @Sendable ([String]) async -> Bool = { languages in
            await VisionWarmupCoordinator.runSyntheticWarmup(recognitionLanguages: languages)
        }
    ) {
        self.performWarmup = performWarmup
    }

    func isWarmed(for recognitionLanguages: [String]) -> Bool {
        if case .warmed = states[normalizedKey(recognitionLanguages)] {
            return true
        }
        return false
    }

    func prewarm(recognitionLanguages: [String]) async {
        let key = normalizedKey(recognitionLanguages)
        switch states[key] {
        case .warmed:
            return
        case let .warming(existing):
            await existing.value
            return
        case nil:
            let work = performWarmup
            let task = Task(priority: .utility) { [weak self] in
                let succeeded = await work(recognitionLanguages)
                await self?.finishWarmup(for: key, succeeded: succeeded)
            }
            states[key] = .warming(task)
            await task.value
        }
    }

    func awaitInFlightIfNeeded(for recognitionLanguages: [String]) async {
        if case let .warming(task) = states[normalizedKey(recognitionLanguages)] {
            await task.value
        }
    }

    func markWarmed(for recognitionLanguages: [String]) {
        states[normalizedKey(recognitionLanguages)] = .warmed
    }

    private func normalizedKey(_ languages: [String]) -> [String] {
        Array(Set(languages)).sorted()
    }

    private func finishWarmup(for key: [String], succeeded: Bool) {
        if succeeded {
            states[key] = .warmed
        } else if case .warming = states[key] {
            states.removeValue(forKey: key)
        }
    }

    private static func runSyntheticWarmup(recognitionLanguages: [String]) async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                guard let image = makeWarmupImage() else {
                    continuation.resume(returning: false)
                    return
                }
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                request.recognitionLanguages = recognitionLanguages

                let handler = VNImageRequestHandler(cgImage: image, options: [:])
                do {
                    try handler.perform([request])
                    continuation.resume(returning: true)
                } catch {
                    continuation.resume(returning: false)
                }
            }
        }
    }

    private static func makeWarmupImage() -> CGImage? {
        let width = 128
        let height = 48
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: width * 4,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }

        context.setFillColor(CGColor(gray: 1.0, alpha: 1.0))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let font = CTFontCreateUIFontForLanguage(.system, 24, nil)
            ?? CTFontCreateWithName("HelveticaNeue" as CFString, 24, nil)
        let attributes: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorFromContextAttributeName: kCFBooleanTrue as Any
        ]
        guard let attributed = CFAttributedStringCreate(nil, "测试A" as CFString, attributes as CFDictionary) else {
            return nil
        }
        let line = CTLineCreateWithAttributedString(attributed)
        context.setFillColor(CGColor(gray: 0.0, alpha: 1.0))
        context.setTextDrawingMode(.fill)
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: 12, y: 14)
        CTLineDraw(line, context)
        return context.makeImage()
    }
}

public struct OCRMatchedSubstring: Codable, Hashable, Sendable {
    public let text: String
    public let kind: SensitiveEntityKind
    public let normalizedBoundingBox: PointRect

    public init(text: String, kind: SensitiveEntityKind, normalizedBoundingBox: PointRect) {
        self.text = text
        self.kind = kind
        self.normalizedBoundingBox = normalizedBoundingBox
    }
}

public struct VisionAnalyzer: Sendable {
    public static let defaultRecognitionLanguages = ["zh-Hans", "zh-Hant", "en-US", "ja-JP", "ko-KR"]

    private let warmupCoordinator: VisionWarmupCoordinator

    public init(isolatedWarmup: Bool = false) {
        self.warmupCoordinator = isolatedWarmup ? VisionWarmupCoordinator() : .shared
    }

    public func prewarm(
        recognitionLanguages: [String] = VisionAnalyzer.defaultRecognitionLanguages
    ) async {
        await warmupCoordinator.prewarm(recognitionLanguages: recognitionLanguages)
    }

    public func isWarmed(
        for recognitionLanguages: [String] = VisionAnalyzer.defaultRecognitionLanguages
    ) async -> Bool {
        await warmupCoordinator.isWarmed(for: recognitionLanguages)
    }

    public func extractText(
        from image: CGImage,
        recognitionLanguages: [String] = VisionAnalyzer.defaultRecognitionLanguages
    ) async throws -> OCRResult {
        try Task.checkCancellation()
        await warmupCoordinator.awaitInFlightIfNeeded(for: recognitionLanguages)
        try Task.checkCancellation()

        let result: OCRResult = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                request.recognitionLanguages = recognitionLanguages

                let handler = VNImageRequestHandler(cgImage: image, options: [:])
                do {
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

                    blocks.sort { lhs, rhs in
                        let lineTolerance = max(0.012, min(lhs.normalizedBoundingBox.size.height, rhs.normalizedBoundingBox.size.height) * 0.5)
                        if abs(lhs.normalizedBoundingBox.minY - rhs.normalizedBoundingBox.minY) > lineTolerance {
                            return lhs.normalizedBoundingBox.minY < rhs.normalizedBoundingBox.minY
                        }
                        return lhs.normalizedBoundingBox.minX < rhs.normalizedBoundingBox.minX
                    }

                    let fullText = blocks.map(\.text).joined(separator: "\n")
                    continuation.resume(returning: OCRResult(fullText: fullText, blocks: blocks))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }

        await warmupCoordinator.markWarmed(for: recognitionLanguages)
        return result
    }

    public func detectSensitiveRegions(
        in image: CGImage,
        recognitionLanguages: [String] = VisionAnalyzer.defaultRecognitionLanguages
    ) async throws -> [OCRMatchedSubstring] {
        try Task.checkCancellation()
        await warmupCoordinator.awaitInFlightIfNeeded(for: recognitionLanguages)
        try Task.checkCancellation()

        let matches: [OCRMatchedSubstring] = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = false
                request.recognitionLanguages = recognitionLanguages

                let handler = VNImageRequestHandler(cgImage: image, options: [:])
                do {
                    try handler.perform([request])
                    let observations = request.results ?? []
                    var found: [OCRMatchedSubstring] = []

                    for observation in observations {
                        guard let candidate = observation.topCandidates(1).first else { continue }
                        let detected = SmartRedactor.detectMatches(in: candidate.string)
                        for match in detected {
                            let rect: CGRect
                            if let box = try? candidate.boundingBox(for: match.range) {
                                rect = box.boundingBox
                            } else {
                                rect = observation.boundingBox
                            }
                            found.append(
                                OCRMatchedSubstring(
                                    text: match.matchedText,
                                    kind: match.kind,
                                    normalizedBoundingBox: Self.topLeftNormalizedRect(from: rect)
                                )
                            )
                        }
                    }

                    continuation.resume(returning: found)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }

        await warmupCoordinator.markWarmed(for: recognitionLanguages)
        return matches
    }

    public func decodeBarcodes(from image: CGImage) async throws -> [DecodedBarcode] {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNDetectBarcodesRequest()
                let handler = VNImageRequestHandler(cgImage: image, options: [:])
                do {
                    try handler.perform([request])
                    let observations = request.results ?? []
                    let decoded = observations.compactMap { observation -> DecodedBarcode? in
                        guard let payload = observation.payloadStringValue else { return nil }
                        return DecodedBarcode(
                            payload: payload,
                            symbology: observation.symbology.rawValue,
                            normalizedBoundingBox: Self.topLeftNormalizedRect(from: observation.boundingBox)
                        )
                    }
                    continuation.resume(returning: decoded)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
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
