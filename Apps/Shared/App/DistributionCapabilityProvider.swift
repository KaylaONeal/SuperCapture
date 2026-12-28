import Foundation
import SuperCaptureCore

public struct DetectedElementBounds: Hashable, Sendable {
    public let frame: PointRect
    public let role: String
    public let title: String?
    public let windowID: UInt32?
    public let ownerBundleID: String?

    public init(
        frame: PointRect,
        role: String,
        title: String? = nil,
        windowID: UInt32? = nil,
        ownerBundleID: String? = nil
    ) {
        self.frame = frame
        self.role = role
        self.title = title
        self.windowID = windowID
        self.ownerBundleID = ownerBundleID
    }
}

public struct IncomingCLICommand: Codable, Sendable {
    public let arguments: [String]

    public init(arguments: [String]) {
        self.arguments = arguments
    }
}

@MainActor
public protocol DistributionCapabilityProvider: AnyObject {
    var channel: DistributionChannel { get }
    var isAccessibilityGranted: Bool { get }

    func requestAccessibilityPrompt()
    func detectElementHierarchy(at screenPoint: DisplayPoint) -> [DetectedElementBounds]
    func startHotCornerMonitoring(
        bindings: [HotCornerPosition: HotCornerAction],
        onTrigger: @escaping @MainActor (HotCornerAction) -> Void
    )
    func stopHotCornerMonitoring()
    func startCLIAutomationServer(onCommand: @escaping @MainActor (IncomingCLICommand) async -> String)
    func stopCLIAutomationServer()
}
