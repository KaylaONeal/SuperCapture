import AppKit
import Carbon
import Combine
import Foundation
import SuperCaptureCore

@MainActor
public final class CarbonHotkeyManager: ObservableObject {
    @Published public private(set) var failedRegistrations: Set<HotkeyAction> = []

    private var router = HotkeyRouter()
    private var registeredRefs: [HotkeyAction: (id: UInt32, ref: EventHotKeyRef)] = [:]
    private var idToAction: [UInt32: HotkeyAction] = [:]
    private var nextHotKeyID: UInt32 = 1
    private var eventHandlerRef: EventHandlerRef?
    private var workspaceObserver: NSObjectProtocol?

    private var configuredHotkeys: [HotkeyAction: KeyCombo] = [:]
    private var ignoredBundleIDs: Set<String> = []
    private var frontmostBundleID: String?
    private var onTrigger: (@MainActor (HotkeyAction) -> Void)?
    private var isSuspendedForFrontmostApp = false
    private var isSuspendedForRecording = false

    public var activeConfiguredHotkeys: [HotkeyAction: KeyCombo] { configuredHotkeys }
    public var registeredHotkeys: [HotkeyAction: KeyCombo] { router.registeredHotkeys }

    private static let signature: OSType = 0x5343_4150

    public init() {
        frontmostBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        installEventHandler()
        observeFrontmostApp()
    }

    public func teardown() {
        unregisterAll()
        if let observer = workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            workspaceObserver = nil
        }
        if let ref = eventHandlerRef {
            RemoveEventHandler(ref)
            eventHandlerRef = nil
        }
    }

    public func configure(
        hotkeys: [HotkeyAction: KeyCombo],
        ignoredBundleIDs: Set<String>,
        onTrigger: @escaping @MainActor (HotkeyAction) -> Void
    ) {
        self.configuredHotkeys = hotkeys
        self.ignoredBundleIDs = ignoredBundleIDs
        self.onTrigger = onTrigger
        self.frontmostBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        reconcileRegistrations()
    }

    public func setRecordingSuspended(_ suspended: Bool) {
        guard isSuspendedForRecording != suspended else { return }
        isSuspendedForRecording = suspended
        reconcileRegistrations()
    }

    public func unregisterAll() {
        for (_, entry) in registeredRefs {
            UnregisterEventHotKey(entry.ref)
        }
        registeredRefs.removeAll()
        idToAction.removeAll()
        router = HotkeyRouter()
        if !failedRegistrations.isEmpty {
            failedRegistrations.removeAll()
        }
    }

    private func reconcileRegistrations() {
        let desiredHotkeys = isSuspendedForRecording ? [:] : configuredHotkeys
        let plan = router.reconcile(
            configuredHotkeys: desiredHotkeys,
            ignoredBundleIDs: ignoredBundleIDs,
            frontmostBundleID: frontmostBundleID
        )
        isSuspendedForFrontmostApp = plan.isSuspended

        var updatedFailures = failedRegistrations

        for action in plan.toUnregister {
            if let entry = registeredRefs.removeValue(forKey: action) {
                UnregisterEventHotKey(entry.ref)
                idToAction.removeValue(forKey: entry.id)
            }
            updatedFailures.remove(action)
        }

        if isSuspendedForRecording || plan.isSuspended {
            updatedFailures.removeAll()
        }

        for action in HotkeyAction.allCases {
            guard let combo = plan.toRegister[action]
                ?? (!isSuspendedForRecording && !plan.isSuspended && failedRegistrations.contains(action) ? desiredHotkeys[action] : nil) else {
                continue
            }
            if registeredRefs[action] != nil {
                continue
            }
            let id = allocateHotKeyID()
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
            let safeModifiers = CarbonModifierFlags(rawValue: combo.modifiers).intersection(.supportedMask).rawValue
            let status = RegisterEventHotKey(
                combo.keyCode,
                safeModifiers,
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if status == noErr, let ref {
                registeredRefs[action] = (id: id, ref: ref)
                idToAction[id] = action
                updatedFailures.remove(action)
            } else {
                updatedFailures.insert(action)
            }
        }

        if updatedFailures != failedRegistrations {
            failedRegistrations = updatedFailures
        }
    }

    private func allocateHotKeyID() -> UInt32 {
        while nextHotKeyID == 0 || idToAction[nextHotKeyID] != nil {
            nextHotKeyID &+= 1
        }
        let allocated = nextHotKeyID
        nextHotKeyID &+= 1
        return allocated
    }

    private func observeFrontmostApp() {
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let bundleID = app?.bundleIdentifier
            Task { @MainActor [weak self] in
                self?.frontmostBundleID = bundleID
                self?.reconcileRegistrations()
            }
        }
    }

    private func installEventHandler() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let userData = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let event, let userData else { return noErr }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr, hotKeyID.signature == CarbonHotkeyManager.signature else {
                    return noErr
                }
                let manager = Unmanaged<CarbonHotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                let id = hotKeyID.id
                Task { @MainActor in
                    manager.dispatchHotKey(id: id)
                }
                return noErr
            },
            1,
            &eventType,
            userData,
            &eventHandlerRef
        )
    }

    private func dispatchHotKey(id: UInt32) {
        guard !isSuspendedForFrontmostApp, !isSuspendedForRecording, let action = idToAction[id] else {
            return
        }
        onTrigger?(action)
    }
}
