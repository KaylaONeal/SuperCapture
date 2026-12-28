import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import SuperCaptureCore

@MainActor
public final class DirectCapabilityProvider: DistributionCapabilityProvider {
    public let channel: DistributionChannel = .direct
    public var isAccessibilityGranted: Bool { AXIsProcessTrusted() }

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var activeBindings: [HotCornerPosition: HotCornerAction] = [:]
    private var hotCornerHandler: (@MainActor (HotCornerAction) -> Void)?
    private var lastTriggeredCorner: HotCornerPosition?
    private var lastTriggerTime: Date = .distantPast
    private var cliServerSocket: Int32 = -1
    private var cliAcceptSource: DispatchSourceRead?

    public static var cliSocketPath: String {
        "/tmp/supercapture-\(getuid()).sock"
    }

    public init() {}

    public func requestAccessibilityPrompt() {
        let promptKey = "AXTrustedCheckOptionPrompt" as CFString
        let options = [promptKey: kCFBooleanTrue as Any] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    public func detectElementHierarchy(at screenPoint: DisplayPoint) -> [DetectedElementBounds] {
        guard AXIsProcessTrusted() else { return [] }
        let systemWide = AXUIElementCreateSystemWide()
        var hitRef: AXUIElement?
        let status = AXUIElementCopyElementAtPosition(
            systemWide,
            Float(screenPoint.x),
            Float(screenPoint.y),
            &hitRef
        )
        guard status == .success, var current = hitRef else { return [] }

        var results: [DetectedElementBounds] = []
        var visitedCount = 0
        while visitedCount < 10 {
            visitedCount += 1
            if let bounds = Self.readBounds(from: current) {
                if !results.contains(where: { $0.frame == bounds.frame }) {
                    results.append(bounds)
                }
            }
            var parentValue: CFTypeRef?
            let parentErr = AXUIElementCopyAttributeValue(current, kAXParentAttribute as CFString, &parentValue)
            guard parentErr == .success,
                  let nextRef = parentValue,
                  CFGetTypeID(nextRef) == AXUIElementGetTypeID() else {
                break
            }
            current = (nextRef as! AXUIElement)
        }
        return results
    }

    private static func readBounds(from element: AXUIElement) -> DetectedElementBounds? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posVal = posRef, CFGetTypeID(posVal) == AXValueGetTypeID(),
              let sizeVal = sizeRef, CFGetTypeID(sizeVal) == AXValueGetTypeID() else {
            return nil
        }

        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posVal as! AXValue, .cgPoint, &point),
              AXValueGetValue(sizeVal as! AXValue, .cgSize, &size),
              size.width >= 6, size.height >= 6 else {
            return nil
        }

        var roleRef: CFTypeRef?
        let role: String
        if AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef) == .success,
           let r = roleRef as? String {
            role = r
        } else {
            role = "AXElement"
        }

        var titleRef: CFTypeRef?
        let title: String?
        if AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &titleRef) == .success {
            title = titleRef as? String
        } else {
            title = nil
        }

        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        let bundleID = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier

        return DetectedElementBounds(
            frame: PointRect(x: point.x, y: point.y, width: size.width, height: size.height),
            role: role,
            title: title,
            ownerBundleID: bundleID
        )
    }

    public func startHotCornerMonitoring(
        bindings: [HotCornerPosition: HotCornerAction],
        onTrigger: @escaping @MainActor (HotCornerAction) -> Void
    ) {
        stopHotCornerMonitoring()
        activeBindings = bindings.filter { $0.value != .none }
        hotCornerHandler = onTrigger
        guard !activeBindings.isEmpty, AXIsProcessTrusted() else { return }

        let mask = CGEventMask(1 << CGEventType.mouseMoved.rawValue)
        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: { _, type, event, refcon -> Unmanaged<CGEvent>? in
                if let refcon {
                    let provider = Unmanaged<DirectCapabilityProvider>.fromOpaque(refcon).takeUnretainedValue()
                    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                        Task { @MainActor in
                            provider.reEnableEventTapIfNeeded()
                        }
                    } else if type == .mouseMoved {
                        let loc = event.location
                        Task { @MainActor in
                            provider.handleMouseMoved(to: loc)
                        }
                    }
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: userInfo
        ) else {
            return
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.eventTap = tap
        self.runLoopSource = source
    }

    public func stopHotCornerMonitoring() {
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            eventTap = nil
        }
        hotCornerHandler = nil
    }

    private func reEnableEventTapIfNeeded() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: true)
        }
    }

    private func handleMouseMoved(to cgLocation: CGPoint) {
        guard let screen = NSScreen.screens.first(where: { screen in
            let quartzFrame = Self.quartzFrame(for: screen)
            return quartzFrame.contains(cgLocation)
        }) else {
            lastTriggeredCorner = nil
            return
        }

        let frame = Self.quartzFrame(for: screen)
        let threshold: CGFloat = 6
        let corner: HotCornerPosition?
        if cgLocation.x <= frame.minX + threshold && cgLocation.y <= frame.minY + threshold {
            corner = .topLeft
        } else if cgLocation.x >= frame.maxX - threshold && cgLocation.y <= frame.minY + threshold {
            corner = .topRight
        } else if cgLocation.x <= frame.minX + threshold && cgLocation.y >= frame.maxY - threshold {
            corner = .bottomLeft
        } else if cgLocation.x >= frame.maxX - threshold && cgLocation.y >= frame.maxY - threshold {
            corner = .bottomRight
        } else {
            corner = nil
        }

        guard let activeCorner = corner else {
            lastTriggeredCorner = nil
            return
        }

        let now = Date()
        guard activeCorner != lastTriggeredCorner || now.timeIntervalSince(lastTriggerTime) > 1.5,
              let action = activeBindings[activeCorner],
              action != .none else {
            return
        }
        lastTriggeredCorner = activeCorner
        lastTriggerTime = now
        hotCornerHandler?(action)
    }

    private static func quartzFrame(for screen: NSScreen) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let f = screen.frame
        return CGRect(x: f.minX, y: primaryHeight - f.maxY, width: f.width, height: f.height)
    }

    public func startCLIAutomationServer(onCommand: @escaping @MainActor (IncomingCLICommand) -> String) {
        stopCLIAutomationServer()
        let path = Self.cliSocketPath
        unlink(path)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        _ = path.withCString { cstr in
            strncpy(&addr.sun_path.0, cstr, maxLen - 1)
        }

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindResult == 0, chmod(path, 0o600) == 0, listen(fd, 8) == 0 else {
            close(fd)
            unlink(path)
            return
        }

        cliServerSocket = fd
        cliAcceptSource = Self.makeAcceptSource(fd: fd, onCommand: onCommand)
    }

    private nonisolated static func makeAcceptSource(
        fd: Int32,
        onCommand: @escaping @MainActor (IncomingCLICommand) -> String
    ) -> DispatchSourceRead {
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .global(qos: .userInitiated))
        source.setEventHandler {
            var clientAddr = sockaddr()
            var clientLen = socklen_t(MemoryLayout<sockaddr>.size)
            let clientFD = accept(fd, &clientAddr, &clientLen)
            guard clientFD >= 0 else { return }

            var peerUID: uid_t = 0
            var peerGID: gid_t = 0
            guard getpeereid(clientFD, &peerUID, &peerGID) == 0, peerUID == getuid() else {
                let err = "ERROR: unauthorized peer\n"
                _ = err.withCString { write(clientFD, $0, strlen($0)) }
                close(clientFD)
                return
            }

            var buffer = [UInt8](repeating: 0, count: 16_384)
            let bytesRead = read(clientFD, &buffer, buffer.count)
            guard bytesRead > 0 else {
                close(clientFD)
                return
            }
            let payload = Data(buffer.prefix(bytesRead))
            guard let incoming = try? JSONDecoder().decode(IncomingCLICommand.self, from: payload) else {
                let err = "ERROR: invalid CLI payload\n"
                _ = err.withCString { write(clientFD, $0, strlen($0)) }
                close(clientFD)
                return
            }

            Task { @MainActor in
                let response = onCommand(incoming)
                let reply = response.hasSuffix("\n") ? response : response + "\n"
                _ = reply.withCString { write(clientFD, $0, strlen($0)) }
                close(clientFD)
            }
        }
        source.resume()
        return source
    }

    public func stopCLIAutomationServer() {
        cliAcceptSource?.cancel()
        cliAcceptSource = nil
        guard cliServerSocket >= 0 else { return }
        close(cliServerSocket)
        cliServerSocket = -1
        unlink(Self.cliSocketPath)
    }
}

@MainActor
public enum PlatformProviderFactory {
    public static func makeProvider() -> any DistributionCapabilityProvider {
        DirectCapabilityProvider()
    }
}
