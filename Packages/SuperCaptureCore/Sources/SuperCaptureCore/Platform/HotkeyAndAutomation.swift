import Foundation

public enum LaunchAtLoginStatus: Equatable, Hashable, Sendable {
    case disabled
    case enabled
    case requiresApproval

    public var isEffectivelyEnabled: Bool {
        switch self {
        case .enabled, .requiresApproval:
            true
        case .disabled:
            false
        }
    }
}

public struct CarbonModifierFlags: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public static let command = CarbonModifierFlags(rawValue: 0x0100)
    public static let shift = CarbonModifierFlags(rawValue: 0x0200)
    public static let option = CarbonModifierFlags(rawValue: 0x0800)
    public static let control = CarbonModifierFlags(rawValue: 0x1000)
    public static let supportedMask: CarbonModifierFlags = [.command, .shift, .option, .control]

    public var hasNonShiftModifier: Bool {
        contains(.command) || contains(.option) || contains(.control)
    }

    public var canonicalSymbolString: String {
        var symbols = ""
        if contains(.control) { symbols.append("⌃") }
        if contains(.option) { symbols.append("⌥") }
        if contains(.shift) { symbols.append("⇧") }
        if contains(.command) { symbols.append("⌘") }
        return symbols
    }
}

public enum HotkeyValidationError: Error, Equatable, Sendable {
    case missingRequiredModifier
    case reservedSystemShortcut
    case unsupportedKeyCode(UInt32)
}

public enum HotkeyCatalog {
    private struct KeySpec: Sendable {
        let label: String
        let menuKeyEquivalent: String?
        let isFunctionKey: Bool

        init(_ label: String, menuKeyEquivalent: String? = nil, isFunctionKey: Bool = false) {
            self.label = label
            self.menuKeyEquivalent = menuKeyEquivalent
            self.isFunctionKey = isFunctionKey
        }
    }

    private static let keySpecs: [UInt32: KeySpec] = [
        0: KeySpec("A", menuKeyEquivalent: "a"),
        1: KeySpec("S", menuKeyEquivalent: "s"),
        2: KeySpec("D", menuKeyEquivalent: "d"),
        3: KeySpec("F", menuKeyEquivalent: "f"),
        4: KeySpec("H", menuKeyEquivalent: "h"),
        5: KeySpec("G", menuKeyEquivalent: "g"),
        6: KeySpec("Z", menuKeyEquivalent: "z"),
        7: KeySpec("X", menuKeyEquivalent: "x"),
        8: KeySpec("C", menuKeyEquivalent: "c"),
        9: KeySpec("V", menuKeyEquivalent: "v"),
        11: KeySpec("B", menuKeyEquivalent: "b"),
        12: KeySpec("Q", menuKeyEquivalent: "q"),
        13: KeySpec("W", menuKeyEquivalent: "w"),
        14: KeySpec("E", menuKeyEquivalent: "e"),
        15: KeySpec("R", menuKeyEquivalent: "r"),
        16: KeySpec("Y", menuKeyEquivalent: "y"),
        17: KeySpec("T", menuKeyEquivalent: "t"),
        18: KeySpec("1", menuKeyEquivalent: "1"),
        19: KeySpec("2", menuKeyEquivalent: "2"),
        20: KeySpec("3", menuKeyEquivalent: "3"),
        21: KeySpec("4", menuKeyEquivalent: "4"),
        22: KeySpec("6", menuKeyEquivalent: "6"),
        23: KeySpec("5", menuKeyEquivalent: "5"),
        24: KeySpec("=", menuKeyEquivalent: "="),
        25: KeySpec("9", menuKeyEquivalent: "9"),
        26: KeySpec("7", menuKeyEquivalent: "7"),
        27: KeySpec("-", menuKeyEquivalent: "-"),
        28: KeySpec("8", menuKeyEquivalent: "8"),
        29: KeySpec("0", menuKeyEquivalent: "0"),
        30: KeySpec("]", menuKeyEquivalent: "]"),
        31: KeySpec("O", menuKeyEquivalent: "o"),
        32: KeySpec("U", menuKeyEquivalent: "u"),
        33: KeySpec("[", menuKeyEquivalent: "["),
        34: KeySpec("I", menuKeyEquivalent: "i"),
        35: KeySpec("P", menuKeyEquivalent: "p"),
        36: KeySpec("↩"),
        37: KeySpec("L", menuKeyEquivalent: "l"),
        38: KeySpec("J", menuKeyEquivalent: "j"),
        39: KeySpec("'", menuKeyEquivalent: "'"),
        40: KeySpec("K", menuKeyEquivalent: "k"),
        41: KeySpec(";", menuKeyEquivalent: ";"),
        42: KeySpec("\\", menuKeyEquivalent: "\\"),
        43: KeySpec(",", menuKeyEquivalent: ","),
        44: KeySpec("/", menuKeyEquivalent: "/"),
        45: KeySpec("N", menuKeyEquivalent: "n"),
        46: KeySpec("M", menuKeyEquivalent: "m"),
        47: KeySpec(".", menuKeyEquivalent: "."),
        48: KeySpec("⇥"),
        49: KeySpec("Space", menuKeyEquivalent: " "),
        50: KeySpec("`", menuKeyEquivalent: "`"),
        64: KeySpec("F17", isFunctionKey: true),
        79: KeySpec("F18", isFunctionKey: true),
        80: KeySpec("F19", isFunctionKey: true),
        82: KeySpec("Num 0"),
        83: KeySpec("Num 1"),
        84: KeySpec("Num 2"),
        85: KeySpec("Num 3"),
        86: KeySpec("Num 4"),
        87: KeySpec("Num 5"),
        88: KeySpec("Num 6"),
        89: KeySpec("Num 7"),
        90: KeySpec("F20", isFunctionKey: true),
        91: KeySpec("Num 8"),
        92: KeySpec("Num 9"),
        96: KeySpec("F5", isFunctionKey: true),
        97: KeySpec("F6", isFunctionKey: true),
        98: KeySpec("F7", isFunctionKey: true),
        99: KeySpec("F3", isFunctionKey: true),
        100: KeySpec("F8", isFunctionKey: true),
        101: KeySpec("F9", isFunctionKey: true),
        103: KeySpec("F11", isFunctionKey: true),
        105: KeySpec("F13", isFunctionKey: true),
        106: KeySpec("F16", isFunctionKey: true),
        107: KeySpec("F14", isFunctionKey: true),
        109: KeySpec("F10", isFunctionKey: true),
        111: KeySpec("F12", isFunctionKey: true),
        113: KeySpec("F15", isFunctionKey: true),
        118: KeySpec("F4", isFunctionKey: true),
        120: KeySpec("F2", isFunctionKey: true),
        122: KeySpec("F1", isFunctionKey: true),
        123: KeySpec("←"),
        124: KeySpec("→"),
        125: KeySpec("↓"),
        126: KeySpec("↑")
    ]

    private static let reservedCommandKeyCodes: Set<UInt32> = [12, 13, 4, 48, 49]

    public static func isFunctionKey(_ keyCode: UInt32) -> Bool {
        keySpecs[keyCode]?.isFunctionKey ?? false
    }

    public static func keyLabel(for keyCode: UInt32) -> String? {
        keySpecs[keyCode]?.label
    }

    public static func menuKeyEquivalent(for keyCode: UInt32) -> String? {
        keySpecs[keyCode]?.menuKeyEquivalent
    }

    public static func makeKeyCombo(
        keyCode: UInt32,
        carbonModifiers: UInt32
    ) -> Result<KeyCombo, HotkeyValidationError> {
        guard let label = keyLabel(for: keyCode) else {
            return .failure(.unsupportedKeyCode(keyCode))
        }
        let modifiers = CarbonModifierFlags(rawValue: carbonModifiers).intersection(.supportedMask)
        if !isFunctionKey(keyCode) && !modifiers.hasNonShiftModifier {
            return .failure(.missingRequiredModifier)
        }
        if modifiers == .command && reservedCommandKeyCodes.contains(keyCode) {
            return .failure(.reservedSystemShortcut)
        }
        return .success(
            KeyCombo(
                keyCode: keyCode,
                modifiers: modifiers.rawValue,
                displayLabel: "\(modifiers.canonicalSymbolString)\(label)"
            )
        )
    }
}

public struct HotkeyAssignmentOutcome: Equatable, Sendable {
    public let updatedHotkeys: [HotkeyAction: KeyCombo]
    public let displacedAction: HotkeyAction?

    public init(updatedHotkeys: [HotkeyAction: KeyCombo], displacedAction: HotkeyAction?) {
        self.updatedHotkeys = updatedHotkeys
        self.displacedAction = displacedAction
    }
}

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

    public static func assign(
        _ combo: KeyCombo,
        to action: HotkeyAction,
        in hotkeys: [HotkeyAction: KeyCombo]
    ) -> HotkeyAssignmentOutcome {
        var updated = hotkeys
        let targetModifiers = CarbonModifierFlags(rawValue: combo.modifiers).intersection(.supportedMask)
        var displacedAction: HotkeyAction?

        for candidate in HotkeyAction.allCases where candidate != action {
            guard let existing = updated[candidate] else { continue }
            let existingModifiers = CarbonModifierFlags(rawValue: existing.modifiers).intersection(.supportedMask)
            if existing.keyCode == combo.keyCode && existingModifiers == targetModifiers {
                updated.removeValue(forKey: candidate)
                if displacedAction == nil {
                    displacedAction = candidate
                }
            }
        }

        updated[action] = combo
        return HotkeyAssignmentOutcome(updatedHotkeys: updated, displacedAction: displacedAction)
    }

    public static func clear(
        _ action: HotkeyAction,
        in hotkeys: [HotkeyAction: KeyCombo]
    ) -> [HotkeyAction: KeyCombo] {
        var updated = hotkeys
        updated.removeValue(forKey: action)
        return updated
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
        let allowedChars = CharacterSet(charactersIn: "yMdHmsSa-_. ")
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
        while cleaned.contains("--") {
            cleaned = cleaned.replacingOccurrences(of: "--", with: "-")
        }

        let trimSet = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".-"))
        cleaned = cleaned.trimmingCharacters(in: trimSet)

        if cleaned.utf8.count > 200 {
            var truncated = ""
            var byteCount = 0
            for ch in cleaned {
                let chBytes = ch.utf8.count
                if byteCount + chBytes > 200 { break }
                truncated.append(ch)
                byteCount += chBytes
            }
            cleaned = truncated.trimmingCharacters(in: trimSet)
        }

        while cleaned.contains("..") {
            cleaned = cleaned.replacingOccurrences(of: "..", with: "-")
        }
        cleaned = cleaned.trimmingCharacters(in: trimSet)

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
    public var autoRedact: Bool
    public var outputPath: String?

    public init(
        target: CLICaptureTarget = .interactive,
        delaySeconds: Int = 0,
        includeCursor: Bool = false,
        pinResult: Bool = false,
        runOCR: Bool = false,
        scanQR: Bool = false,
        autoRedact: Bool = false,
        outputPath: String? = nil
    ) {
        self.target = target
        self.delaySeconds = delaySeconds
        self.includeCursor = includeCursor
        self.pinResult = pinResult
        self.runOCR = runOCR
        self.scanQR = scanQR
        self.autoRedact = autoRedact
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
    case invalidFlagValue(flag: String, value: String)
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
            case "--help", "-h":
                try rejectInlineValue(flag: flag, inlineValue: inlineValue)
                try setMode(&mode, to: .help, flag: "--help")
                index += 1

            case "--version", "-v":
                try rejectInlineValue(flag: flag, inlineValue: inlineValue)
                try setMode(&mode, to: .version, flag: "--version")
                index += 1

            case "--repeat":
                try rejectInlineValue(flag: flag, inlineValue: inlineValue)
                try setMode(&mode, to: .repeatLast, flag: "--repeat")
                index += 1

            case "--history":
                try rejectInlineValue(flag: flag, inlineValue: inlineValue)
                try setMode(&mode, to: .history, flag: "--history")
                index += 1

            case "--whiteboard":
                try rejectInlineValue(flag: flag, inlineValue: inlineValue)
                try setMode(&mode, to: .whiteboard, flag: "--whiteboard")
                index += 1

            case "--transparent":
                let enabled = try parseBooleanFlag(flag: "--transparent", inlineValue: inlineValue)
                if mode != .none && mode != .whiteboard {
                    throw CLIParseError.conflictingFlags(mode.flagName, "--transparent")
                }
                transparentWhiteboard = enabled
                index += 1

            case "--region":
                if transparentWhiteboard {
                    throw CLIParseError.conflictingFlags("--transparent", "--region")
                }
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
                try rejectInlineValue(flag: "--window", inlineValue: inlineValue)
                if transparentWhiteboard {
                    throw CLIParseError.conflictingFlags("--transparent", "--window")
                }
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
                captureOptions.includeCursor = try parseBooleanFlag(flag: "--cursor", inlineValue: inlineValue)
                index += 1

            case "--pin":
                try requireCaptureMode(&mode, flag: "--pin")
                captureOptions.pinResult = try parseBooleanFlag(flag: "--pin", inlineValue: inlineValue)
                index += 1

            case "--ocr":
                try requireCaptureMode(&mode, flag: "--ocr")
                captureOptions.runOCR = try parseBooleanFlag(flag: "--ocr", inlineValue: inlineValue)
                index += 1

            case "--qr":
                try requireCaptureMode(&mode, flag: "--qr")
                captureOptions.scanQR = try parseBooleanFlag(flag: "--qr", inlineValue: inlineValue)
                index += 1

            case "--auto-redact":
                try requireCaptureMode(&mode, flag: "--auto-redact")
                captureOptions.autoRedact = try parseBooleanFlag(flag: "--auto-redact", inlineValue: inlineValue)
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

    private static func rejectInlineValue(flag: String, inlineValue: String?) throws {
        if let inlineValue {
            throw CLIParseError.invalidFlagValue(flag: flag, value: inlineValue)
        }
    }

    private static func parseBooleanFlag(flag: String, inlineValue: String?) throws -> Bool {
        guard let inlineValue else { return true }
        switch inlineValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "1", "true", "yes", "on":
            return true
        case "0", "false", "no", "off":
            return false
        default:
            throw CLIParseError.invalidFlagValue(flag: flag, value: inlineValue)
        }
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
              abs(x) <= 1_000_000, abs(y) <= 1_000_000,
              w > 0, h > 0, w <= 32_768, h <= 32_768 else {
            throw CLIParseError.invalidRegion(raw)
        }
        return PointRect(x: x, y: y, width: w, height: h)
    }
}
