import Foundation

public enum SensitiveEntityKind: String, Codable, Hashable, Sendable, CaseIterable {
    case email
    case phoneNumber
    case creditCard
    case ipv4Address
    case apiKeyOrSecret
    case jwtToken
    case bearerOrAssignment
}

public struct SensitiveTextMatch: Hashable, Sendable {
    public let kind: SensitiveEntityKind
    public let range: Range<String.Index>
    public let matchedText: String

    public init(kind: SensitiveEntityKind, range: Range<String.Index>, matchedText: String) {
        self.kind = kind
        self.range = range
        self.matchedText = matchedText
    }
}

public enum RedactionStyle: String, Codable, Hashable, Sendable {
    case mosaic
    case blur
}

public enum SmartRedactor {
    private static let emailRegex = try! NSRegularExpression(
        pattern: #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#
    )
    private static let jwtRegex = try! NSRegularExpression(
        pattern: #"eyJ[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{6,}"#
    )
    private static let apiKeyRegex = try! NSRegularExpression(
        pattern: #"\b(?:sk-(?:proj-|live-|test-)?[A-Za-z0-9_\-]{16,}|pk_(?:live|test)_[A-Za-z0-9]{16,}|gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{24,}|AKIA[0-9A-Z]{16}|AIza[0-9A-Za-z_\-]{35}|xox[baprs]-[0-9A-Za-z\-]{10,})\b"#
    )
    private static let assignmentRegex = try! NSRegularExpression(
        pattern: #"(?i)(?:api[_\- ]?key|api[_\- ]?token|access[_\- ]?token|secret[_\- ]?key|auth[_\- ]?token|password|passwd|bearer)\s*(?:=|:|\s)\s*([^\s,;\"'<>]{6,})"#
    )
    private static let ipv4Regex = try! NSRegularExpression(
        pattern: #"\b(?:(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\.){3}(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\b"#
    )
    private static let cardCandidateRegex = try! NSRegularExpression(
        pattern: #"\b(?:\d[ \-]?){13,19}\b"#
    )
    private static let phoneRegex = try! NSRegularExpression(
        pattern: #"(?:\+?\d{1,3}[\s\-.])?(?:\(\d{2,4}\)[\s\-.]?|\d{3,4}[\s\-.])\d{3,4}[\s\-.]\d{4}\b"#
    )

    public static func detectMatches(in text: String) -> [SensitiveTextMatch] {
        guard !text.isEmpty else { return [] }
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        var rawMatches: [SensitiveTextMatch] = []

        func collect(regex: NSRegularExpression, kind: SensitiveEntityKind, captureGroup: Int = 0, filter: ((String) -> Bool)? = nil) {
            for result in regex.matches(in: text, range: fullRange) {
                let nsRange = result.range(at: captureGroup)
                guard nsRange.location != NSNotFound,
                      let swiftRange = Range(nsRange, in: text) else { continue }
                let sub = String(text[swiftRange])
                if let filter, !filter(sub) { continue }
                rawMatches.append(SensitiveTextMatch(kind: kind, range: swiftRange, matchedText: sub))
            }
        }

        collect(regex: jwtRegex, kind: .jwtToken)
        collect(regex: apiKeyRegex, kind: .apiKeyOrSecret)
        collect(regex: assignmentRegex, kind: .bearerOrAssignment, captureGroup: 1) { val in
            let lowered = val.lowercased()
            return lowered != "true" && lowered != "false" && lowered != "null" && lowered != "none" && lowered != "placeholder"
        }
        collect(regex: emailRegex, kind: .email)
        collect(regex: cardCandidateRegex, kind: .creditCard) { candidate in
            let digits = candidate.filter(\.isNumber)
            guard (13...19).contains(digits.count) else { return false }
            return passesLuhn(digits)
        }
        collect(regex: ipv4Regex, kind: .ipv4Address) { ip in
            ip != "0.0.0.0" && ip != "127.0.0.1"
        }
        collect(regex: phoneRegex, kind: .phoneNumber) { candidate in
            let digits = candidate.filter(\.isNumber)
            return (10...15).contains(digits.count) && !passesLuhn(digits)
        }

        let sorted = rawMatches.sorted { lhs, rhs in
            if lhs.range.lowerBound != rhs.range.lowerBound {
                return lhs.range.lowerBound < rhs.range.lowerBound
            }
            return lhs.matchedText.count > rhs.matchedText.count
        }

        var merged: [SensitiveTextMatch] = []
        for match in sorted {
            if let last = merged.last, match.range.lowerBound < last.range.upperBound {
                continue
            }
            merged.append(match)
        }
        return merged
    }

    public static func makeRedactionNodes(
        from matches: [OCRMatchedSubstring],
        canvasLogicalSize: DisplaySize,
        style: RedactionStyle = .mosaic,
        padding: Double = 3.0,
        mosaicBlockSize: Double = 10.0,
        blurRadius: Double = 12.0
    ) -> [AnnotationNode] {
        guard canvasLogicalSize.width > 0, canvasLogicalSize.height > 0 else { return [] }
        return matches.compactMap { match in
            let norm = match.normalizedBoundingBox
            guard !norm.isEmpty else { return nil }
            let x = max(0, norm.minX * canvasLogicalSize.width - padding)
            let y = max(0, norm.minY * canvasLogicalSize.height - padding)
            let maxX = min(canvasLogicalSize.width, norm.maxX * canvasLogicalSize.width + padding)
            let maxY = min(canvasLogicalSize.height, norm.maxY * canvasLogicalSize.height + padding)
            let rect = PointRect(x: x, y: y, width: max(8, maxX - x), height: max(8, maxY - y))
            let region = MaskedRegionGeometry.rectangle(rect)
            let geometry: AnnotationGeometry = switch style {
            case .mosaic:
                .mosaic(region: region, blockSize: mosaicBlockSize)
            case .blur:
                .blur(region: region, radius: blurRadius)
            }
            return AnnotationNode(geometry: geometry)
        }
    }

    public static func passesLuhn(_ digitsOnly: String) -> Bool {
        let nums = digitsOnly.compactMap { Int(String($0)) }
        guard nums.count == digitsOnly.count, nums.count >= 13 else { return false }
        var sum = 0
        let parity = nums.count % 2
        for (idx, digit) in nums.enumerated() {
            var val = digit
            if idx % 2 == parity {
                val *= 2
                if val > 9 { val -= 9 }
            }
            sum += val
        }
        return sum % 10 == 0
    }
}
