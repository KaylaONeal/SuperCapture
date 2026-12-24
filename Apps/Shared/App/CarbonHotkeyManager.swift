import AppKit
import Carbon
import Foundation
import SuperCaptureCore

@MainActor
public final class CarbonHotkeyManager {
    private var registeredRefs: [UInt32: EventHotKeyRef] = [:]
    private var idToAction: [UInt32: HotkeyAction] = [:]
    private var eventHandlerRef: EventHandlerRef?
    private var workspaceObserver: NSObjectProtocol?

    private var configuredHotkeys: [HotkeyAction: KeyCombo] = [:]
    private var ignoredBundleIDs: Set<String> = []
    private var onTrigger: (@MainActor (HotkeyAction) -> Void)?
    private var isSuspendedForFrontmostApp = false

    private static let signature: OSType = 0x5343_4150

    public init() {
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
        evaluateFrontmostApp(bundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
    }

    public func unregisterAll() {
        for (_, ref) in registeredRefs {
            UnregisterEventHotKey(ref)
        }
        registeredRefs.removeAll()
        idToAction.removeAll()
    }

    private func evaluateFrontmostApp(bundleID: String?) {
        let shouldSuspend = bundleID.map { ignoredBundleIDs.contains($0) } ?? false
        isSuspendedForFrontmostApp = shouldSuspend
        if shouldSuspend {
            unregisterAll()
        } else {
            registerConfiguredHotkeys()
        }
    }

    private func registerConfiguredHotkeys() {
        unregisterAll()
        var nextID: UInt32 = 1
        for action in HotkeyAction.allCases {
            guard let combo = configuredHotkeys[action] else { continue }
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: Self.signature, id: nextID)
            let status = RegisterEventHotKey(
                combo.keyCode,
                combo.modifiers,
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if status == noErr, let ref {
                registeredRefs[nextID] = ref
                idToAction[nextID] = action
                nextID += 1
            }
        }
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
                self?.evaluateFrontmostApp(bundleID: bundleID)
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
        guard !isSuspendedForFrontmostApp, let action = idToAction[id] else { return }
        onTrigger?(action)
    }
}
