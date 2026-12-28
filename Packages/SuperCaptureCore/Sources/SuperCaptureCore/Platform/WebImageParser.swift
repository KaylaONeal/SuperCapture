import Foundation

public enum WebImageSource: Equatable, Hashable, Sendable {
    case inlineData(Data, mimeType: String)
    case remoteURL(URL)
}

public enum WebImageParser {
    public static let maxInlineDecodedBytes = 25 * 1024 * 1024

    private static let allowedDataMimeTypes: Set<String> = [
        "image/png",
        "image/jpeg",
        "image/jpg",
        "image/webp",
        "image/gif",
        "image/avif",
        "image/heic"
    ]

    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "gif", "avif", "heic", "heif", "bmp", "tif", "tiff"
    ]

    private static let tagRegex = try? NSRegularExpression(
        pattern: "<img\\b(?:\"[^\"]*\"|'[^']*'|[^\"'>])*>",
        options: [.caseInsensitive]
    )

    private static let srcRegex = try? NSRegularExpression(
        pattern: "(?:^|\\s)src\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s\"'=<>`]+))",
        options: [.caseInsensitive]
    )

    public static func extract(html: String?, plainText: String?) -> WebImageSource? {
        if let html, let source = extractFromHTML(html) {
            return source
        }
        if let plainText, let source = parseCandidate(plainText, requireImageHintForURL: true) {
            return source
        }
        return nil
    }

    private static func extractFromHTML(_ html: String) -> WebImageSource? {
        guard let tagRegex, let srcRegex else {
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
            if let source = parseCandidate(decoded, requireImageHintForURL: false) {
                return source
            }
        }
        return nil
    }

    private static func parseCandidate(_ raw: String, requireImageHintForURL: Bool) -> WebImageSource? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.lowercased().hasPrefix("data:") {
            return parseDataURI(trimmed)
        }
        return parseRemoteURL(trimmed, requireImageHint: requireImageHintForURL)
    }

    private static func parseDataURI(_ raw: String) -> WebImageSource? {
        guard let commaIndex = raw.firstIndex(of: ",") else { return nil }
        let prefixStart = raw.index(raw.startIndex, offsetBy: 5)
        let metadata = raw[prefixStart..<commaIndex].lowercased()
        let parts = metadata.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count >= 2,
              let mime = parts.first,
              allowedDataMimeTypes.contains(mime),
              parts.last == "base64" else {
            return nil
        }

        let payload = raw[raw.index(after: commaIndex)...]
        let maxEncodedLen = (maxInlineDecodedBytes / 3 + 2) * 4 + 1024
        guard payload.utf8.count <= maxEncodedLen else { return nil }

        let compactBase64 = String(payload.filter { !($0 == " " || $0 == "\n" || $0 == "\r" || $0 == "\t") })
        guard !compactBase64.isEmpty,
              let decoded = Data(base64Encoded: compactBase64),
              !decoded.isEmpty,
              decoded.count <= maxInlineDecodedBytes else {
            return nil
        }

        let normalizedMime = mime == "image/jpg" ? "image/jpeg" : mime
        return .inlineData(decoded, mimeType: normalizedMime)
    }

    private static func parseRemoteURL(_ raw: String, requireImageHint: Bool) -> WebImageSource? {
        if raw.unicodeScalars.contains(where: { CharacterSet.controlCharacters.union(.newlines).contains($0) }) {
            return nil
        }
        guard let components = URLComponents(string: raw),
              let scheme = components.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = components.host?.lowercased(),
              !host.isEmpty,
              !isLoopbackOrPrivateHost(host),
              let url = components.url else {
            return nil
        }
        if requireImageHint && !looksLikeImageURL(components) {
            return nil
        }
        return .remoteURL(url)
    }

    private static func looksLikeImageURL(_ components: URLComponents) -> Bool {
        let ext = (components.path as NSString).pathExtension.lowercased()
        if imageExtensions.contains(ext) {
            return true
        }
        if let items = components.queryItems {
            for item in items {
                let name = item.name.lowercased()
                let value = (item.value ?? "").lowercased()
                if (name == "format" || name == "fm" || name == "ext" || name == "type"),
                   imageExtensions.contains(value) {
                    return true
                }
            }
        }
        return false
    }

    private static func isLoopbackOrPrivateHost(_ host: String) -> Bool {
        if host == "localhost" || host.hasSuffix(".local") || host == "::1" || host == "[::1]" {
            return true
        }
        let octets = host.split(separator: ".").compactMap { Int($0) }
        guard octets.count == 4 else { return false }
        if octets[0] == 127 || octets[0] == 10 || octets[0] == 0 { return true }
        if octets[0] == 169 && octets[1] == 254 { return true }
        if octets[0] == 192 && octets[1] == 168 { return true }
        if octets[0] == 172 && (16...31).contains(octets[1]) { return true }
        return false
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
