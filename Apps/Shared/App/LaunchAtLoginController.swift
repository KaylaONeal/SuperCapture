import AppKit
import Combine
import Foundation
import ServiceManagement
import SuperCaptureCore

@MainActor
public protocol LaunchAtLoginBackend: AnyObject {
    var currentStatus: LaunchAtLoginStatus { get }
    func register() throws
    func unregister() throws
    func openSystemSettingsLoginItems()
}

@MainActor
public final class SMAppServiceLaunchAtLoginBackend: LaunchAtLoginBackend {
    public init() {}

    public var currentStatus: LaunchAtLoginStatus {
        switch SMAppService.mainApp.status {
        case .enabled:
            .enabled
        case .requiresApproval:
            .requiresApproval
        case .notRegistered, .notFound:
            .disabled
        @unknown default:
            .disabled
        }
    }

    public func register() throws {
        try SMAppService.mainApp.register()
    }

    public func unregister() throws {
        try SMAppService.mainApp.unregister()
    }

    public func openSystemSettingsLoginItems() {
        SMAppService.openSystemSettingsLoginItems()
    }
}

@MainActor
public final class LaunchAtLoginController: ObservableObject {
    @Published public private(set) var status: LaunchAtLoginStatus
    @Published public private(set) var lastErrorMessage: String?

    private let backend: any LaunchAtLoginBackend
    private var activeObserver: NSObjectProtocol?

    public init(backend: any LaunchAtLoginBackend = SMAppServiceLaunchAtLoginBackend()) {
        self.backend = backend
        self.status = backend.currentStatus
        self.activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
    }

    public func refresh() {
        let latest = backend.currentStatus
        guard latest != status else { return }
        status = latest
        if latest == .enabled || latest == .disabled {
            lastErrorMessage = nil
        }
    }

    public func setEnabled(_ enabled: Bool) {
        lastErrorMessage = nil
        let current = backend.currentStatus
        if enabled && current == .enabled {
            status = current
            return
        }
        if !enabled && current == .disabled {
            status = current
            return
        }
        do {
            if enabled {
                try backend.register()
            } else {
                try backend.unregister()
            }
            status = backend.currentStatus
        } catch {
            let refreshed = backend.currentStatus
            status = refreshed
            if enabled && refreshed == .enabled {
                return
            }
            if !enabled && refreshed == .disabled {
                return
            }
            if refreshed == .requiresApproval {
                return
            }
            lastErrorMessage = Self.friendlyErrorMessage(for: error)
        }
    }

    private static func friendlyErrorMessage(for error: any Error) -> String {
        let nsError = error as NSError
        var smDomains: Set<String> = [
            "SMAppServiceErrorDomain",
            "kSMErrorDomainFramework",
            "kSMErrorDomainIPC",
            "kSMErrorDomainLaunchd"
        ]
        if #available(macOS 15.0, *) {
            smDomains.insert(SMAppServiceErrorDomain)
        }
        if smDomains.contains(nsError.domain) && nsError.code == Int(kSMErrorInvalidSignature) {
            return "Launch at Login requires a code-signed app bundle."
        }
        return error.localizedDescription
    }

    public func openSystemSettingsLoginItems() {
        backend.openSystemSettingsLoginItems()
    }

    public func teardown() {
        if let observer = activeObserver {
            NotificationCenter.default.removeObserver(observer)
            activeObserver = nil
        }
    }
}
