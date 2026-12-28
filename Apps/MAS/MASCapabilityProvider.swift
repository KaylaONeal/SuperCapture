import Foundation
import SuperCaptureCore

@MainActor
public final class MASCapabilityProvider: DistributionCapabilityProvider {
    public let channel: DistributionChannel = .macAppStore
    public var isAccessibilityGranted: Bool { false }

    public init() {}

    public func requestAccessibilityPrompt() {}

    public func detectElementHierarchy(at screenPoint: DisplayPoint) -> [DetectedElementBounds] {
        []
    }

    public func startHotCornerMonitoring(
        bindings: [HotCornerPosition: HotCornerAction],
        onTrigger: @escaping @MainActor (HotCornerAction) -> Void
    ) {}

    public func stopHotCornerMonitoring() {}

    public func startCLIAutomationServer(onCommand: @escaping @MainActor (IncomingCLICommand) async -> String) {}

    public func stopCLIAutomationServer() {}
}

@MainActor
public enum PlatformProviderFactory {
    public static func makeProvider() -> any DistributionCapabilityProvider {
        MASCapabilityProvider()
    }
}
