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

    public static let defaultHotkeys: [HotkeyAction: KeyCombo] = [
        .captureRegion: KeyCombo(keyCode: 18, modifiers: 0x0100 | 0x0200, displayLabel: "⌘⇧1"),
        .captureActiveWindow: KeyCombo(keyCode: 19, modifiers: 0x0100 | 0x0200, displayLabel: "⌘⇧2"),
        .pinClipboard: KeyCombo(keyCode: 20, modifiers: 0x0100 | 0x0200, displayLabel: "⌘⇧3"),
        .ocrCapture: KeyCombo(keyCode: 31, modifiers: 0x0100 | 0x0200, displayLabel: "⌘⇧O"),
        .repeatLastCapture: KeyCombo(keyCode: 15, modifiers: 0x0100 | 0x0200, displayLabel: "⌘⇧R"),
        .openWhiteboard: KeyCombo(keyCode: 13, modifiers: 0x0100 | 0x0200, displayLabel: "⌘⇧W"),
        .openHistory: KeyCombo(keyCode: 4, modifiers: 0x0100 | 0x0200, displayLabel: "⌘⇧H")
    ]
}
