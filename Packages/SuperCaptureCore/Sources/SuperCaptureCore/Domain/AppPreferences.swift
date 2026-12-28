import Foundation

public enum AppearanceMode: String, Codable, Hashable, Sendable, CaseIterable {
    case system
    case light
    case dark
}

public enum MagnifierShape: String, Codable, Hashable, Sendable, CaseIterable {
    case roundedSquare
    case circle
}

public enum ColorReadoutFormat: String, Codable, Hashable, Sendable, CaseIterable {
    case hex
    case rgb
    case hsl
}

public struct MagnifierConfig: Codable, Hashable, Sendable {
    public var isHidden: Bool
    public var shape: MagnifierShape
    public var zoomFactor: Int
    public var colorFormat: ColorReadoutFormat
    public var showCrosshair: Bool
    public var showCoordinates: Bool

    public init(
        isHidden: Bool = false,
        shape: MagnifierShape = .roundedSquare,
        zoomFactor: Int = 8,
        colorFormat: ColorReadoutFormat = .hex,
        showCrosshair: Bool = true,
        showCoordinates: Bool = true
    ) {
        self.isHidden = isHidden
        self.shape = shape
        self.zoomFactor = [4, 8, 12].contains(zoomFactor) ? zoomFactor : 8
        self.colorFormat = colorFormat
        self.showCrosshair = showCrosshair
        self.showCoordinates = showCoordinates
    }

    private enum CodingKeys: String, CodingKey {
        case isHidden, shape, zoomFactor, colorFormat, showCrosshair, showCoordinates
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            isHidden: try c.decodeIfPresent(Bool.self, forKey: .isHidden) ?? false,
            shape: try c.decodeIfPresent(MagnifierShape.self, forKey: .shape) ?? .roundedSquare,
            zoomFactor: try c.decodeIfPresent(Int.self, forKey: .zoomFactor) ?? 8,
            colorFormat: try c.decodeIfPresent(ColorReadoutFormat.self, forKey: .colorFormat) ?? .hex,
            showCrosshair: try c.decodeIfPresent(Bool.self, forKey: .showCrosshair) ?? true,
            showCoordinates: try c.decodeIfPresent(Bool.self, forKey: .showCoordinates) ?? true
        )
    }
}

public enum TrayClickAction: String, Codable, Hashable, Sendable, CaseIterable {
    case openMenu
    case captureRegion
    case captureActiveWindow
    case repeatLastCapture
    case pinClipboard
    case openWhiteboard
    case openTransparentWhiteboard
    case openHistory
    case toggleSoloPins

    public var displayName: String {
        switch self {
        case .openMenu: "Open Menu"
        case .captureRegion: "Capture Region"
        case .captureActiveWindow: "Capture Active Window"
        case .repeatLastCapture: "Repeat Last Capture"
        case .pinClipboard: "Pin Clipboard"
        case .openWhiteboard: "Whiteboard Mode"
        case .openTransparentWhiteboard: "Transparent Whiteboard"
        case .openHistory: "Open Capture History"
        case .toggleSoloPins: "Toggle Solo Pin"
        }
    }
}

public struct TrayMouseBindings: Codable, Hashable, Sendable {
    public var leftClick: TrayClickAction
    public var rightClick: TrayClickAction
    public var middleClick: TrayClickAction
    public var optionLeftClick: TrayClickAction

    public init(
        leftClick: TrayClickAction = .openMenu,
        rightClick: TrayClickAction = .captureRegion,
        middleClick: TrayClickAction = .pinClipboard,
        optionLeftClick: TrayClickAction = .repeatLastCapture
    ) {
        self.leftClick = leftClick
        self.rightClick = rightClick
        self.middleClick = middleClick
        self.optionLeftClick = optionLeftClick
    }

    public var hasMenuAccess: Bool {
        leftClick == .openMenu
            || rightClick == .openMenu
            || middleClick == .openMenu
            || optionLeftClick == .openMenu
    }

    public var ensuringMenuReachable: TrayMouseBindings {
        if hasMenuAccess { return self }
        var copy = self
        copy.rightClick = .openMenu
        return copy
    }

    private enum CodingKeys: String, CodingKey {
        case leftClick, rightClick, middleClick, optionLeftClick
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            leftClick: try c.decodeIfPresent(TrayClickAction.self, forKey: .leftClick) ?? .openMenu,
            rightClick: try c.decodeIfPresent(TrayClickAction.self, forKey: .rightClick) ?? .captureRegion,
            middleClick: try c.decodeIfPresent(TrayClickAction.self, forKey: .middleClick) ?? .pinClipboard,
            optionLeftClick: try c.decodeIfPresent(TrayClickAction.self, forKey: .optionLeftClick) ?? .repeatLastCapture
        )
    }
}

public enum ExportImageFormat: String, Codable, Hashable, Sendable, CaseIterable {
    case png
    case jpeg
    case heic

    public var fileExtension: String { rawValue }
    public var utiIdentifier: String {
        switch self {
        case .png: "public.png"
        case .jpeg: "public.jpeg"
        case .heic: "public.heic"
        }
    }
}

public enum HotCornerPosition: String, Codable, Hashable, Sendable, CaseIterable {
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight

    public var displayName: String {
        switch self {
        case .topLeft: "Top Left"
        case .topRight: "Top Right"
        case .bottomLeft: "Bottom Left"
        case .bottomRight: "Bottom Right"
        }
    }
}

public enum HotCornerAction: String, Codable, Hashable, Sendable, CaseIterable {
    case none
    case captureRegion
    case captureActiveWindow
    case pinClipboard
    case openWhiteboard

    public var displayName: String {
        switch self {
        case .none: "Off"
        case .captureRegion: "Capture Region"
        case .captureActiveWindow: "Capture Active Window"
        case .pinClipboard: "Pin Clipboard"
        case .openWhiteboard: "Whiteboard Mode"
        }
    }
}

public struct AutoSaveConfig: Codable, Hashable, Sendable {
    public var autoSaveEnabled: Bool
    public var directoryBookmark: Data?
    public var fallbackDirectoryPath: String?
    public var filenameTemplate: String
    public var format: ExportImageFormat
    public var jpegQuality: Double
    public var defaultIncludeShadow: Bool
    public var defaultCornerRadius: Double
    public var defaultIncludeCursor: Bool
    public var historyRetentionDays: Int
    public var historyMaxEntries: Int
    public var privacyExcludedBundleIDs: Set<String>

    public init(
        autoSaveEnabled: Bool = false,
        directoryBookmark: Data? = nil,
        fallbackDirectoryPath: String? = nil,
        filenameTemplate: String = "SuperCapture-{yyyyMMdd-HHmmss}",
        format: ExportImageFormat = .png,
        jpegQuality: Double = 0.92,
        defaultIncludeShadow: Bool = false,
        defaultCornerRadius: Double = 0,
        defaultIncludeCursor: Bool = false,
        historyRetentionDays: Int = 30,
        historyMaxEntries: Int = 200,
        privacyExcludedBundleIDs: Set<String> = [
            "com.1password.1password",
            "com.agilebits.onepassword7",
            "com.apple.keychainaccess",
            "com.bitwarden.desktop"
        ]
    ) {
        self.autoSaveEnabled = autoSaveEnabled
        self.directoryBookmark = directoryBookmark
        self.fallbackDirectoryPath = fallbackDirectoryPath
        self.filenameTemplate = filenameTemplate
        self.format = format
        self.jpegQuality = min(max(jpegQuality, 0.1), 1.0)
        self.defaultIncludeShadow = defaultIncludeShadow
        self.defaultCornerRadius = max(0, defaultCornerRadius)
        self.defaultIncludeCursor = defaultIncludeCursor
        self.historyRetentionDays = max(1, historyRetentionDays)
        self.historyMaxEntries = max(10, historyMaxEntries)
        self.privacyExcludedBundleIDs = privacyExcludedBundleIDs
    }

    private enum CodingKeys: String, CodingKey {
        case autoSaveEnabled, directoryBookmark, fallbackDirectoryPath, filenameTemplate, format,
             jpegQuality, defaultIncludeShadow, defaultCornerRadius, defaultIncludeCursor,
             historyRetentionDays, historyMaxEntries, privacyExcludedBundleIDs
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AutoSaveConfig()
        self.init(
            autoSaveEnabled: try c.decodeIfPresent(Bool.self, forKey: .autoSaveEnabled) ?? defaults.autoSaveEnabled,
            directoryBookmark: try c.decodeIfPresent(Data.self, forKey: .directoryBookmark),
            fallbackDirectoryPath: try c.decodeIfPresent(String.self, forKey: .fallbackDirectoryPath),
            filenameTemplate: try c.decodeIfPresent(String.self, forKey: .filenameTemplate) ?? defaults.filenameTemplate,
            format: try c.decodeIfPresent(ExportImageFormat.self, forKey: .format) ?? defaults.format,
            jpegQuality: try c.decodeIfPresent(Double.self, forKey: .jpegQuality) ?? defaults.jpegQuality,
            defaultIncludeShadow: try c.decodeIfPresent(Bool.self, forKey: .defaultIncludeShadow) ?? defaults.defaultIncludeShadow,
            defaultCornerRadius: try c.decodeIfPresent(Double.self, forKey: .defaultCornerRadius) ?? defaults.defaultCornerRadius,
            defaultIncludeCursor: try c.decodeIfPresent(Bool.self, forKey: .defaultIncludeCursor) ?? defaults.defaultIncludeCursor,
            historyRetentionDays: try c.decodeIfPresent(Int.self, forKey: .historyRetentionDays) ?? defaults.historyRetentionDays,
            historyMaxEntries: try c.decodeIfPresent(Int.self, forKey: .historyMaxEntries) ?? defaults.historyMaxEntries,
            privacyExcludedBundleIDs: try c.decodeIfPresent(Set<String>.self, forKey: .privacyExcludedBundleIDs) ?? defaults.privacyExcludedBundleIDs
        )
    }
}

public enum HotkeyAction: String, Codable, Hashable, Sendable, CaseIterable {
    case captureRegion
    case captureActiveWindow
    case delayedCapture
    case repeatLastCapture
    case pinClipboard
    case openWhiteboard
    case openTransparentWhiteboard
    case superSnip
    case ocrCapture
    case qrCapture
    case togglePinsVisibility
    case toggleSoloMode
    case openHistory
}

public struct KeyCombo: Codable, Hashable, Sendable {
    public var keyCode: UInt32
    public var modifiers: UInt32
    public var displayLabel: String

    public init(keyCode: UInt32, modifiers: UInt32, displayLabel: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.displayLabel = displayLabel
    }
}

public struct AppPreferences: Codable, Hashable, Sendable {
    public var appearance: AppearanceMode
    public var preferredUnit: SizeUnit
    public var magnifier: MagnifierConfig
    public var trayMouseBindings: TrayMouseBindings
    public var autoSave: AutoSaveConfig
    public var palette: ColorPalette
    public var hotkeys: [HotkeyAction: KeyCombo]
    public var ignoredHotkeyBundleIDs: Set<String>
    public var hotCorners: [HotCornerPosition: HotCornerAction]
    public var delaySeconds: Int
    public var quickSaveOnCopy: Bool
    public var sendToAppBundleIDs: [String]

    public init(
        appearance: AppearanceMode = .system,
        preferredUnit: SizeUnit = .pixels,
        magnifier: MagnifierConfig = MagnifierConfig(),
        trayMouseBindings: TrayMouseBindings = TrayMouseBindings(),
        autoSave: AutoSaveConfig = AutoSaveConfig(),
        palette: ColorPalette = ColorPalette(),
        hotkeys: [HotkeyAction: KeyCombo] = AppPreferences.defaultHotkeys,
        ignoredHotkeyBundleIDs: Set<String> = [],
        hotCorners: [HotCornerPosition: HotCornerAction] = [:],
        delaySeconds: Int = 3,
        quickSaveOnCopy: Bool = false,
        sendToAppBundleIDs: [String] = [
            "com.apple.Preview",
            "com.figma.Desktop",
            "com.tinyspeck.slackmacgap",
            "com.tencent.xinWeChat"
        ]
    ) {
        self.appearance = appearance
        self.preferredUnit = preferredUnit
        self.magnifier = magnifier
        self.trayMouseBindings = trayMouseBindings
        self.autoSave = autoSave
        self.palette = palette
        self.hotkeys = hotkeys
        self.ignoredHotkeyBundleIDs = ignoredHotkeyBundleIDs
        self.hotCorners = hotCorners
        self.delaySeconds = max(1, min(delaySeconds, 30))
        self.quickSaveOnCopy = quickSaveOnCopy
        self.sendToAppBundleIDs = sendToAppBundleIDs
    }

    private enum CodingKeys: String, CodingKey {
        case appearance, preferredUnit, magnifier, trayMouseBindings, autoSave, palette,
             hotkeys, ignoredHotkeyBundleIDs, hotCorners, delaySeconds, quickSaveOnCopy, sendToAppBundleIDs
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppPreferences()
        self.init(
            appearance: try c.decodeIfPresent(AppearanceMode.self, forKey: .appearance) ?? defaults.appearance,
            preferredUnit: try c.decodeIfPresent(SizeUnit.self, forKey: .preferredUnit) ?? defaults.preferredUnit,
            magnifier: try c.decodeIfPresent(MagnifierConfig.self, forKey: .magnifier) ?? defaults.magnifier,
            trayMouseBindings: try c.decodeIfPresent(TrayMouseBindings.self, forKey: .trayMouseBindings) ?? defaults.trayMouseBindings,
            autoSave: try c.decodeIfPresent(AutoSaveConfig.self, forKey: .autoSave) ?? defaults.autoSave,
            palette: try c.decodeIfPresent(ColorPalette.self, forKey: .palette) ?? defaults.palette,
            hotkeys: try c.decodeIfPresent([HotkeyAction: KeyCombo].self, forKey: .hotkeys) ?? defaults.hotkeys,
            ignoredHotkeyBundleIDs: try c.decodeIfPresent(Set<String>.self, forKey: .ignoredHotkeyBundleIDs) ?? defaults.ignoredHotkeyBundleIDs,
            hotCorners: try c.decodeIfPresent([HotCornerPosition: HotCornerAction].self, forKey: .hotCorners) ?? defaults.hotCorners,
            delaySeconds: try c.decodeIfPresent(Int.self, forKey: .delaySeconds) ?? defaults.delaySeconds,
            quickSaveOnCopy: try c.decodeIfPresent(Bool.self, forKey: .quickSaveOnCopy) ?? defaults.quickSaveOnCopy,
            sendToAppBundleIDs: try c.decodeIfPresent([String].self, forKey: .sendToAppBundleIDs) ?? defaults.sendToAppBundleIDs
        )
    }

    public static let defaultHotkeys: [HotkeyAction: KeyCombo] = [
        .captureRegion: KeyCombo(keyCode: 18, modifiers: 0x0100 | 0x0200, displayLabel: "⇧⌘1"),
        .captureActiveWindow: KeyCombo(keyCode: 19, modifiers: 0x0100 | 0x0200, displayLabel: "⇧⌘2"),
        .pinClipboard: KeyCombo(keyCode: 20, modifiers: 0x0100 | 0x0200, displayLabel: "⇧⌘3"),
        .ocrCapture: KeyCombo(keyCode: 31, modifiers: 0x0100 | 0x0200, displayLabel: "⇧⌘O"),
        .repeatLastCapture: KeyCombo(keyCode: 15, modifiers: 0x0100 | 0x0200, displayLabel: "⇧⌘R"),
        .openWhiteboard: KeyCombo(keyCode: 13, modifiers: 0x0100 | 0x0200, displayLabel: "⇧⌘W"),
        .openHistory: KeyCombo(keyCode: 4, modifiers: 0x0100 | 0x0200, displayLabel: "⇧⌘H")
    ]
}
