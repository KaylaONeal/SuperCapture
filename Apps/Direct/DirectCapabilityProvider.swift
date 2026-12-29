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
    private var cliCommandHandlerBox: CLICommandHandlerBox?
    private var ownsCLISocket = false
    private let socketPath: String

    public static var cliSocketPath: String {
        "/tmp/supercapture-\(getuid()).sock"
    }

    public init(cliSocketPath: String = DirectCapabilityProvider.cliSocketPath) {
        self.socketPath = cliSocketPath
    }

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

    public func startCLIAutomationServer(onCommand: @escaping @MainActor (IncomingCLICommand) async -> String) {
        if cliServerSocket >= 0, let box = cliCommandHandlerBox {
            box.handler = onCommand
            return
        }
        stopCLIAutomationServer()
        let path = socketPath
        unlink(path)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }

        var noSigPipe: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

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
        guard bindResult == 0 else {
            close(fd)
            return
        }
        ownsCLISocket = true

        guard chmod(path, 0o600) == 0, listen(fd, 8) == 0 else {
            close(fd)
            unlink(path)
            ownsCLISocket = false
            return
        }

        let handlerBox = CLICommandHandlerBox(handler: onCommand)
        cliCommandHandlerBox = handlerBox
        cliServerSocket = fd
        cliAcceptSource = Self.makeAcceptSource(fd: fd, handlerBox: handlerBox)
    }

    private nonisolated static func writeAllAndClose(fd: Int32, text: String) {
        let reply = text.hasSuffix("\n") ? text : text + "\n"
        let bytes = Array(reply.utf8)
        bytes.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            var sent = 0
            while sent < bytes.count {
                let n = write(fd, base.advanced(by: sent), bytes.count - sent)
                if n <= 0 { break }
                sent += n
            }
        }
        close(fd)
    }

    private nonisolated static func makeAcceptSource(
        fd: Int32,
        handlerBox: CLICommandHandlerBox
    ) -> DispatchSourceRead {
        let queue = DispatchQueue.global(qos: .userInitiated)
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setCancelHandler {
            close(fd)
        }
        source.setEventHandler {
            var clientAddr = sockaddr()
            var clientLen = socklen_t(MemoryLayout<sockaddr>.size)
            let clientFD = accept(fd, &clientAddr, &clientLen)
            guard clientFD >= 0 else { return }

            queue.async {
                var noSigPipe: Int32 = 1
                _ = setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
                var timeout = timeval(tv_sec: 5, tv_usec: 0)
                _ = setsockopt(clientFD, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
                _ = setsockopt(clientFD, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

                var peerUID: uid_t = 0
                var peerGID: gid_t = 0
                guard getpeereid(clientFD, &peerUID, &peerGID) == 0, peerUID == getuid() else {
                    Self.writeAllAndClose(fd: clientFD, text: "ERROR: unauthorized peer")
                    return
                }

                var payload = Data()
                var buffer = [UInt8](repeating: 0, count: 4096)
                while payload.count < 16_384 {
                    let bytesRead = read(clientFD, &buffer, buffer.count)
                    if bytesRead > 0 {
                        payload.append(contentsOf: buffer.prefix(bytesRead))
                    } else {
                        break
                    }
                }
                guard !payload.isEmpty,
                      let incoming = try? JSONDecoder().decode(IncomingCLICommand.self, from: payload) else {
                    Self.writeAllAndClose(fd: clientFD, text: "ERROR: invalid CLI payload")
                    return
                }

                Task {
                    let response = await MainActor.run { handlerBox.handler }(incoming)
                    queue.async {
                        Self.writeAllAndClose(fd: clientFD, text: response)
                    }
                }
            }
        }
        source.resume()
        return source
    }

    public func stopCLIAutomationServer() {
        cliCommandHandlerBox = nil
        if let source = cliAcceptSource {
            cliAcceptSource = nil
            cliServerSocket = -1
            source.cancel()
        } else if cliServerSocket >= 0 {
            close(cliServerSocket)
            cliServerSocket = -1
        }
        if ownsCLISocket {
            unlink(socketPath)
            ownsCLISocket = false
        }
    }
}

@MainActor
private final class CLICommandHandlerBox {
    var handler: @MainActor (IncomingCLICommand) async -> String

    init(handler: @escaping @MainActor (IncomingCLICommand) async -> String) {
        self.handler = handler
    }
}

@MainActor
public enum PlatformProviderFactory {
    public static func makeProvider() -> any DistributionCapabilityProvider {
        DirectCapabilityProvider()
    }
}
