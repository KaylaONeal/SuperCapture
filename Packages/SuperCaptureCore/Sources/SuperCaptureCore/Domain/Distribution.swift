import Foundation

public enum DistributionChannel: String, Codable, Hashable, Sendable {
    case macAppStore
    case direct

    public var displayName: String {
        switch self {
        case .macAppStore: "Mac App Store"
        case .direct: "Direct Full Edition"
        }
    }
}

public enum CapabilityFeature: String, Codable, Hashable, Sendable, CaseIterable {
    case screenCaptureKitWindows
    case accessibilityElementHierarchy
    case carbonGlobalHotkeys
    case perAppHotkeyIgnore
    case eventTapHotCorners
    case cliAutomation
    case securityScopedAutoSave
    case storeKit2Monetization
    case directTrialAndLicense
}

public enum DistributionPolicy {
    public static func isSupported(_ feature: CapabilityFeature, in channel: DistributionChannel) -> Bool {
        switch (feature, channel) {
        case (.screenCaptureKitWindows, _),
             (.carbonGlobalHotkeys, _),
             (.perAppHotkeyIgnore, _),
             (.securityScopedAutoSave, _):
            return true
        case (.storeKit2Monetization, .macAppStore):
            return true
        case (.storeKit2Monetization, .direct):
            return false
        case (.directTrialAndLicense, .direct):
            return true
        case (.directTrialAndLicense, .macAppStore):
            return false
        case (.accessibilityElementHierarchy, .direct),
             (.eventTapHotCorners, .direct),
             (.cliAutomation, .direct):
            return true
        case (.accessibilityElementHierarchy, .macAppStore),
             (.eventTapHotCorners, .macAppStore),
             (.cliAutomation, .macAppStore):
            return false
        }
    }

    public static func unsupportedReason(for feature: CapabilityFeature, in channel: DistributionChannel) -> String? {
        guard !isSupported(feature, in: channel) else { return nil }
        switch (feature, channel) {
        case (.accessibilityElementHierarchy, .macAppStore):
            return "Hierarchy UI element inspection requires Accessibility APIs restricted by the Mac App Store sandbox. Window detection remains active, and full hierarchy inspection is available in the Direct Full Edition."
        case (.eventTapHotCorners, .macAppStore):
            return "Global hot-corner cursor dwell detection requires Event Tap permissions restricted by the Mac App Store sandbox. Available in the Direct Full Edition."
        case (.cliAutomation, .macAppStore):
            return "Command-line IPC automation is available in the Direct Full Edition."
        case (.storeKit2Monetization, .direct):
            return "Direct Full Edition uses direct licensing instead of App Store StoreKit billing."
        case (.directTrialAndLicense, .macAppStore):
            return "Mac App Store Edition uses StoreKit 2 entitlements."
        default:
            return nil
        }
    }
}
