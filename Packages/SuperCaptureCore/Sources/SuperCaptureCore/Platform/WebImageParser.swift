import Foundation

public enum WebImageSource: Equatable, Hashable, Sendable {
    case inlineData(Data, mimeType: String)
    case remoteURL(URL)
}

public enum WebImageParser {
    private static let allowedDataMimeTypes: Set<String> = [
        "image/png",
        "image/jpeg",
        "image/webp",
        "image/gif"
    ]

    public static func extract(html: String?, plainText: String?) -> WebImageSource? {
        if let html, let source = extractFromHTML(html) {
            return source
        }
        if let plainText, let source = parseCandidate(plainText) {
            return source
        }
        return nil
    }

    private static func extractFromHTML(_ html: String) -> WebImageSource? {
        guard let tagRegex = try? NSRegularExpression(pattern: "<img\\b[^>]*>", options: [.caseInsensitive]),
              let srcRegex = try? NSRegularExpression(
                  pattern: "(?:^|\\s)src\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s\"'=<>`]+))",
                  options: [.caseInsensitive]
              ) else {
            return nil
        }

        let nsHTML = html as NSString
        let fullRange = NSRange(location: 0, length: nsHTML.length)
        let tagMatches = tagRegex.matches(in: html, range: fullRange)

        for tagMatch in tagMatches {
            let tag = nsHTML.substring(with: tagMatch.range)
            let nsTag = tag as NSString
            let tagRange = NSRange(location: 0, length: nsTag.length)
            guard let srcMatch = srcRegex.firstMatch(in: tag, range: tagRange) else {
                continue
            }

            var rawSrc: String?
            for group in 1...3 {
                let capture = srcMatch.range(at: group)
                if capture.location != NSNotFound {
                    rawSrc = nsTag.substring(with: capture)
                    break
                }
            }

            guard let rawSrc else { continue }
            let decoded = decodeBasicHTMLEntities(rawSrc)
            if let source = parseCandidate(decoded) {
                return source
            }
        }
        return nil
    }

    private static func parseCandidate(_ raw: String) -> WebImageSource? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.lowercased().hasPrefix("data:") {
            return parseDataURI(trimmed)
        }
        return parseRemoteURL(trimmed)
    }

    private static func parseDataURI(_ raw: String) -> WebImageSource? {
        guard let commaIndex = raw.firstIndex(of: ",") else { return nil }
        let prefixStart = raw.index(raw.startIndex, offsetBy: 5)
        let metadata = raw[prefixStart..<commaIndex].lowercased()
        let parts = metadata.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2,
              allowedDataMimeTypes.contains(parts[0]),
              parts[1] == "base64" else {
            return nil
        }

        let payload = raw[raw.index(after: commaIndex)...]
        let compactBase64 = String(payload.filter { !($0 == " " || $0 == "\n" || $0 == "\r" || $0 == "\t") })
        guard !compactBase64.isEmpty,
              let decoded = Data(base64Encoded: compactBase64),
              !decoded.isEmpty else {
            return nil
        }

        return .inlineData(decoded, mimeType: parts[0])
    }

    private static func parseRemoteURL(_ raw: String) -> WebImageSource? {
        if raw.unicodeScalars.contains(where: { CharacterSet.controlCharacters.union(.newlines).contains($0) }) {
            return nil
        }
        guard let components = URLComponents(string: raw),
              let scheme = components.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = components.host,
              !host.isEmpty,
              let url = components.url else {
            return nil
        }
        return .remoteURL(url)
    }

    private static func decodeBasicHTMLEntities(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&#38;", with: "&")
            .replacingOccurrences(of: "&#x26;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
    }
}
