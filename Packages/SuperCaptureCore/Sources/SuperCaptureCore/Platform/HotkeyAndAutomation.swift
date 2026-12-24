import Foundation

public struct HotkeyRegistrationPlan: Equatable, Hashable, Sendable {
    public let isSuspended: Bool
    public let suspendedByBundleID: String?
    public let activeHotkeys: [HotkeyAction: KeyCombo]
    public let toRegister: [HotkeyAction: KeyCombo]
    public let toUnregister: Set<HotkeyAction>

    public init(
        isSuspended: Bool,
        suspendedByBundleID: String?,
        activeHotkeys: [HotkeyAction: KeyCombo],
        toRegister: [HotkeyAction: KeyCombo],
        toUnregister: Set<HotkeyAction>
    ) {
        self.isSuspended = isSuspended
        self.suspendedByBundleID = suspendedByBundleID
        self.activeHotkeys = activeHotkeys
        self.toRegister = toRegister
        self.toUnregister = toUnregister
    }
}

public struct HotkeyRouter: Hashable, Sendable {
    public private(set) var registeredHotkeys: [HotkeyAction: KeyCombo]

    public init(registeredHotkeys: [HotkeyAction: KeyCombo] = [:]) {
        self.registeredHotkeys = registeredHotkeys
    }

    public mutating func reconcile(
        configuredHotkeys: [HotkeyAction: KeyCombo],
        ignoredBundleIDs: Set<String>,
        frontmostBundleID: String?
    ) -> HotkeyRegistrationPlan {
        let plan = Self.computePlan(
            configuredHotkeys: configuredHotkeys,
            ignoredBundleIDs: ignoredBundleIDs,
            frontmostBundleID: frontmostBundleID,
            currentlyRegistered: registeredHotkeys
        )
        registeredHotkeys = plan.activeHotkeys
        return plan
    }

    public static func computePlan(
        configuredHotkeys: [HotkeyAction: KeyCombo],
        ignoredBundleIDs: Set<String>,
        frontmostBundleID: String?,
        currentlyRegistered: [HotkeyAction: KeyCombo] = [:]
    ) -> HotkeyRegistrationPlan {
        let normalizedIgnored = Set(ignoredBundleIDs.map(normalizeBundleID).filter { !$0.isEmpty })
        let normalizedFrontmost = frontmostBundleID.map(normalizeBundleID)
        let isSuspended = normalizedFrontmost.map { !$0.isEmpty && normalizedIgnored.contains($0) } ?? false

        let desiredHotkeys = isSuspended ? [:] : configuredHotkeys
        var toUnregister: Set<HotkeyAction> = []
        var toRegister: [HotkeyAction: KeyCombo] = [:]

        for (action, existingCombo) in currentlyRegistered {
            guard let desiredCombo = desiredHotkeys[action] else {
                toUnregister.insert(action)
                continue
            }
            if desiredCombo != existingCombo {
                toUnregister.insert(action)
                toRegister[action] = desiredCombo
            }
        }

        for (action, desiredCombo) in desiredHotkeys where currentlyRegistered[action] == nil {
            toRegister[action] = desiredCombo
        }

        return HotkeyRegistrationPlan(
            isSuspended: isSuspended,
            suspendedByBundleID: isSuspended ? frontmostBundleID : nil,
            activeHotkeys: desiredHotkeys,
            toRegister: toRegister,
            toUnregister: toUnregister
        )
    }

    private static func normalizeBundleID(_ bundleID: String) -> String {
        bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

public enum FilenameTemplateRenderer {
    public static func render(
        template: String,
        date: Date = Date(),
        width: Int,
        height: Int,
        scaleFactor: ScaleFactor = .retina2x,
        appName: String? = nil,
        windowTitle: String? = nil,
        format: ExportImageFormat? = nil,
        timeZone: TimeZone = .current
    ) -> String {
        let safeWidth = max(0, width)
        let safeHeight = max(0, height)
        let scaleLabel = formatScale(scaleFactor)
        let resolvedApp = appName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedTitle = windowTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let rendered = replaceTokens(in: template) { token in
            switch token {
            case "w", "width":
                return "\(safeWidth)"
            case "h", "height":
                return "\(safeHeight)"
            case "scale":
                return scaleLabel
            case "app":
                return resolvedApp.isEmpty ? "Screen" : resolvedApp
            case "title":
                return resolvedTitle
            case "ext":
                return format?.fileExtension ?? ""
            default:
                return formatDateToken(token, date: date, timeZone: timeZone)
            }
        }

        let sanitized = sanitizeFilenameComponent(rendered)
        guard let format else {
            return sanitized
        }
        let suffix = ".\(format.fileExtension)"
        if sanitized.lowercased().hasSuffix(suffix) {
            return sanitized
        }
        return "\(sanitized)\(suffix)"
    }

    private static func replaceTokens(in template: String, resolver: (String) -> String) -> String {
        var result = ""
        var index = template.startIndex
        while index < template.endIndex {
            if template[index] == "{",
               let close = template[template.index(after: index)...].firstIndex(of: "}") {
                let tokenStart = template.index(after: index)
                let token = String(template[tokenStart..<close])
                result.append(resolver(token))
                index = template.index(after: close)
            } else {
                result.append(template[index])
                index = template.index(after: index)
            }
        }
        return result
    }

    private static func formatDateToken(_ token: String, date: Date, timeZone: TimeZone) -> String {
        let allowedChars = CharacterSet(charactersIn: "yMdHmsS-_.")
        let tokenChars = CharacterSet(charactersIn: token)
        let hasDateLetter = token.contains { "yMdHms".contains($0) }
        guard !token.isEmpty, hasDateLetter, allowedChars.isSuperset(of: tokenChars) else {
            return ""
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = token
        return formatter.string(from: date)
    }

    private static func formatScale(_ scaleFactor: ScaleFactor) -> String {
        let value = scaleFactor.rawValue
        if value.rounded() == value {
            return "\(Int(value))x"
        }
        return String(format: "%.1fx", value)
    }

    private static func sanitizeFilenameComponent(_ raw: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:\0")
            .union(.controlCharacters)
            .union(.newlines)

        var cleaned = String(raw.unicodeScalars.map { scalar -> Character in
            forbidden.contains(scalar) ? "-" : Character(scalar)
        })

        while cleaned.contains("..") {
            cleaned = cleaned.replacingOccurrences(of: "..", with: "-")
        }

        cleaned = cleaned.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))

        while cleaned.contains("--") {
            cleaned = cleaned.replacingOccurrences(of: "--", with: "-")
        }

        cleaned = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "- "))

        if cleaned.count > 200 {
            cleaned = String(cleaned.prefix(200)).trimmingCharacters(in: CharacterSet(charactersIn: "- ."))
        }

        return cleaned.isEmpty ? "SuperCapture" : cleaned
    }
}

public enum CLICaptureTarget: Equatable, Hashable, Sendable {
    case interactive
    case region(PointRect)
    case activeWindow
}

public struct CLICaptureOptions: Equatable, Hashable, Sendable {
    public var target: CLICaptureTarget
    public var delaySeconds: Int
    public var includeCursor: Bool
    public var pinResult: Bool
    public var runOCR: Bool
    public var scanQR: Bool
    public var outputPath: String?

    public init(
        target: CLICaptureTarget = .interactive,
        delaySeconds: Int = 0,
        includeCursor: Bool = false,
        pinResult: Bool = false,
        runOCR: Bool = false,
        scanQR: Bool = false,
        outputPath: String? = nil
    ) {
        self.target = target
        self.delaySeconds = delaySeconds
        self.includeCursor = includeCursor
        self.pinResult = pinResult
        self.runOCR = runOCR
        self.scanQR = scanQR
        self.outputPath = outputPath
    }
}

public enum CLICommand: Equatable, Hashable, Sendable {
    case capture(CLICaptureOptions)
    case whiteboard(transparent: Bool)
    case repeatLastCapture
    case openHistory
    case version
    case help
}

public enum CLIParseError: Error, Equatable, Sendable {
    case emptyArguments
    case unknownFlag(String)
    case missingValue(flag: String)
    case invalidRegion(String)
    case invalidDelay(String)
    case conflictingFlags(String, String)
    case unexpectedArgument(String)
}

public enum CLICommandParser {
    private enum Mode {
        case none
        case capture
        case whiteboard
        case repeatLast
        case history
        case version
        case help

        var flagName: String {
            switch self {
            case .none: ""
            case .capture: "capture"
            case .whiteboard: "--whiteboard"
            case .repeatLast: "--repeat"
            case .history: "--history"
            case .version: "--version"
            case .help: "--help"
            }
        }
    }

    public static func parse(_ args: [String]) throws -> CLICommand {
        guard !args.isEmpty else {
            throw CLIParseError.emptyArguments
        }

        var mode: Mode = .none
        var captureOptions = CLICaptureOptions()
        var hasExplicitTarget = false
        var explicitTargetFlag = ""
        var transparentWhiteboard = false
        var index = 0

        if args[0] == "capture" {
            mode = .capture
            index = 1
        }

        while index < args.count {
            let token = args[index]
            let (flag, inlineValue) = splitFlag(token)

            switch flag {
            case "--help":
                try setMode(&mode, to: .help, flag: "--help")
                index += 1

            case "--version":
                try setMode(&mode, to: .version, flag: "--version")
                index += 1

            case "--repeat":
                try setMode(&mode, to: .repeatLast, flag: "--repeat")
                index += 1

            case "--history":
                try setMode(&mode, to: .history, flag: "--history")
                index += 1

            case "--whiteboard":
                try setMode(&mode, to: .whiteboard, flag: "--whiteboard")
                index += 1

            case "--transparent":
                if mode != .none && mode != .whiteboard {
                    throw CLIParseError.conflictingFlags(mode.flagName, "--transparent")
                }
                transparentWhiteboard = true
                index += 1

            case "--region":
                try requireCaptureMode(&mode, flag: "--region")
                if hasExplicitTarget {
                    throw CLIParseError.conflictingFlags(explicitTargetFlag, "--region")
                }
                let rawValue = try consumeValue(flag: "--region", inlineValue: inlineValue, args: args, index: &index)
                let rect = try parseRegion(rawValue)
                captureOptions.target = .region(rect)
                hasExplicitTarget = true
                explicitTargetFlag = "--region"

            case "--window":
                try requireCaptureMode(&mode, flag: "--window")
                if hasExplicitTarget {
                    throw CLIParseError.conflictingFlags(explicitTargetFlag, "--window")
                }
                captureOptions.target = .activeWindow
                hasExplicitTarget = true
                explicitTargetFlag = "--window"
                index += 1

            case "--delay":
                try requireCaptureMode(&mode, flag: "--delay")
                let rawValue = try consumeValue(flag: "--delay", inlineValue: inlineValue, args: args, index: &index)
                guard let seconds = Int(rawValue), (0...30).contains(seconds) else {
                    throw CLIParseError.invalidDelay(rawValue)
                }
                captureOptions.delaySeconds = seconds

            case "--cursor":
                try requireCaptureMode(&mode, flag: "--cursor")
                captureOptions.includeCursor = true
                index += 1

            case "--pin":
                try requireCaptureMode(&mode, flag: "--pin")
                captureOptions.pinResult = true
                index += 1

            case "--ocr":
                try requireCaptureMode(&mode, flag: "--ocr")
                captureOptions.runOCR = true
                index += 1

            case "--qr":
                try requireCaptureMode(&mode, flag: "--qr")
                captureOptions.scanQR = true
                index += 1

            case "--output":
                try requireCaptureMode(&mode, flag: "--output")
                let rawValue = try consumeValue(flag: "--output", inlineValue: inlineValue, args: args, index: &index)
                let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    throw CLIParseError.missingValue(flag: "--output")
                }
                captureOptions.outputPath = trimmed

            default:
                if token.hasPrefix("-") {
                    throw CLIParseError.unknownFlag(token)
                }
                throw CLIParseError.unexpectedArgument(token)
            }
        }

        if transparentWhiteboard && mode != .whiteboard {
            throw CLIParseError.conflictingFlags("--transparent", "--whiteboard")
        }

        switch mode {
        case .capture:
            return .capture(captureOptions)
        case .whiteboard:
            return .whiteboard(transparent: transparentWhiteboard)
        case .repeatLast:
            return .repeatLastCapture
        case .history:
            return .openHistory
        case .version:
            return .version
        case .help:
            return .help
        case .none:
            throw CLIParseError.emptyArguments
        }
    }

    private static func splitFlag(_ token: String) -> (String, String?) {
        guard token.hasPrefix("--"), let eq = token.firstIndex(of: "=") else {
            return (token, nil)
        }
        let flag = String(token[..<eq])
        let value = String(token[token.index(after: eq)...])
        return (flag, value)
    }

    private static func setMode(_ mode: inout Mode, to target: Mode, flag: String) throws {
        if mode == .none || mode == target {
            mode = target
            return
        }
        throw CLIParseError.conflictingFlags(mode.flagName, flag)
    }

    private static func requireCaptureMode(_ mode: inout Mode, flag: String) throws {
        if mode == .none || mode == .capture {
            mode = .capture
            return
        }
        throw CLIParseError.conflictingFlags(mode.flagName, flag)
    }

    private static func consumeValue(
        flag: String,
        inlineValue: String?,
        args: [String],
        index: inout Int
    ) throws -> String {
        if let inlineValue {
            guard !inlineValue.isEmpty else {
                throw CLIParseError.missingValue(flag: flag)
            }
            index += 1
            return inlineValue
        }
        let nextIndex = index + 1
        guard nextIndex < args.count else {
            throw CLIParseError.missingValue(flag: flag)
        }
        let value = args[nextIndex]
        if value.hasPrefix("--") {
            throw CLIParseError.missingValue(flag: flag)
        }
        index += 2
        return value
    }

    private static func parseRegion(_ raw: String) throws -> PointRect {
        let parts = raw.split(separator: ",", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard parts.count == 4,
              let x = Double(parts[0]),
              let y = Double(parts[1]),
              let w = Double(parts[2]),
              let h = Double(parts[3]),
              x.isFinite, y.isFinite, w.isFinite, h.isFinite,
              w > 0, h > 0 else {
            throw CLIParseError.invalidRegion(raw)
        }
        return PointRect(x: x, y: y, width: w, height: h)
    }
}
