import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit
import SuperCaptureCore

public enum CaptureEngineError: Error, LocalizedError, Sendable {
    case permissionDenied
    case displayNotFound
    case windowNotFound
    case captureFailed(String)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Screen Recording permission is required. Open System Settings > Privacy & Security > Screen & System Audio Recording to grant SuperCapture access."
        case .displayNotFound:
            return "No active display was found to capture."
        case .windowNotFound:
            return "The target window is no longer available."
        case let .captureFailed(reason):
            return "Capture failed: \(reason)"
        }
    }
}

public struct CapturedFrame: @unchecked Sendable {
    public let image: CGImage
    public let logicalRect: PointRect
    public let scaleFactor: ScaleFactor
    public let colorGamut: ColorGamut
    public let windowID: UInt32?
    public let windowTitle: String?
    public let ownerBundleID: String?

    public init(
        image: CGImage,
        logicalRect: PointRect,
        scaleFactor: ScaleFactor,
        colorGamut: ColorGamut,
        windowID: UInt32? = nil,
        windowTitle: String? = nil,
        ownerBundleID: String? = nil
    ) {
        self.image = image
        self.logicalRect = logicalRect
        self.scaleFactor = scaleFactor
        self.colorGamut = colorGamut
        self.windowID = windowID
        self.windowTitle = windowTitle
        self.ownerBundleID = ownerBundleID
    }
}

public final class ScreenCaptureEngine: Sendable {
    public init() {}

    @MainActor
    public func currentDisplays() -> [DisplayDescriptor] {
        NSScreen.screens.enumerated().compactMap { index, screen in
            guard let idNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                return nil
            }
            let scale = (try? ScaleFactor(Double(screen.backingScaleFactor))) ?? .standard
            let colorName = screen.colorSpace?.localizedName ?? "Display P3"
            return DisplayDescriptor(
                id: idNumber.uint32Value,
                logicalFrame: PointRect(screen.frame),
                scaleFactor: scale,
                colorSpaceName: colorName,
                isPrimary: index == 0
            )
        }
    }

    @MainActor
    public func cursorDisplayID() -> CGDirectDisplayID? {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main ?? NSScreen.screens.first
        return (screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    public func availableWindows(excludingOwnPID: pid_t = ProcessInfo.processInfo.processIdentifier) async throws -> [DetectedElementBounds] {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw CaptureEngineError.permissionDenied
        }

        return content.windows.compactMap { window in
            guard window.owningApplication?.processID != excludingOwnPID,
                  window.isOnScreen,
                  window.windowLayer == 0,
                  window.frame.width >= 24,
                  window.frame.height >= 24 else {
                return nil
            }
            return DetectedElementBounds(
                frame: PointRect(window.frame),
                role: "Window",
                title: window.title,
                windowID: window.windowID,
                ownerBundleID: window.owningApplication?.bundleIdentifier
            )
        }
    }

    public func captureDisplay(
        displayID: CGDirectDisplayID? = nil,
        includeCursor: Bool = false,
        excludingWindowIDs: Set<UInt32> = [],
        excludingOwnProcess: Bool = true
    ) async throws -> CapturedFrame {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw CaptureEngineError.permissionDenied
        }

        let resolvedDisplayID: CGDirectDisplayID?
        if let displayID {
            resolvedDisplayID = displayID
        } else {
            resolvedDisplayID = await cursorDisplayID()
        }

        let targetDisplay: SCDisplay?
        if let resolvedDisplayID {
            targetDisplay = content.displays.first(where: { $0.displayID == resolvedDisplayID }) ?? content.displays.first
        } else {
            targetDisplay = content.displays.first
        }
        guard let display = targetDisplay else {
            throw CaptureEngineError.displayNotFound
        }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        let excluded = content.windows.filter { window in
            excludingWindowIDs.contains(window.windowID)
                || (excludingOwnProcess && window.owningApplication?.processID == ownPID)
        }
        let filter = SCContentFilter(display: display, excludingWindows: excluded)
        let capturedDisplayID = display.displayID
        let scale = await MainActor.run {
            NSScreen.screens.first(where: {
                ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == capturedDisplayID
            })?.backingScaleFactor ?? 2.0
        }
        let scaleFactor = (try? ScaleFactor(Double(scale))) ?? .retina2x

        let config = SCStreamConfiguration()
        config.width = Int(Double(display.width) * scaleFactor.rawValue)
        config.height = Int(Double(display.height) * scaleFactor.rawValue)
        config.showsCursor = includeCursor
        config.colorSpaceName = CGColorSpace.displayP3
        config.scalesToFit = false

        let image: CGImage
        do {
            image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        } catch {
            throw CaptureEngineError.captureFailed(error.localizedDescription)
        }

        return CapturedFrame(
            image: image,
            logicalRect: PointRect(x: Double(display.frame.origin.x), y: Double(display.frame.origin.y), width: Double(display.width), height: Double(display.height)),
            scaleFactor: scaleFactor,
            colorGamut: .displayP3
        )
    }

    public func captureWindow(
        windowID: UInt32? = nil,
        includeCursor: Bool = false,
        includeShadow: Bool = true
    ) async throws -> CapturedFrame {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw CaptureEngineError.permissionDenied
        }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        let targetWindow: SCWindow?
        if let windowID {
            targetWindow = content.windows.first(where: { $0.windowID == windowID })
        } else {
            let frontPID = await MainActor.run { NSWorkspace.shared.frontmostApplication?.processIdentifier }
            targetWindow = content.windows.first(where: {
                $0.owningApplication?.processID == frontPID && $0.isOnScreen && $0.windowLayer == 0 && $0.frame.width > 40 && $0.frame.height > 40
            }) ?? content.windows.first(where: {
                $0.owningApplication?.processID != ownPID && $0.isOnScreen && $0.windowLayer == 0 && $0.frame.width > 40 && $0.frame.height > 40
            })
        }

        guard let window = targetWindow else {
            throw CaptureEngineError.windowNotFound
        }

        let filter = SCContentFilter(desktopIndependentWindow: window)
        let scaleFactor = (try? ScaleFactor(Double(filter.pointPixelScale))) ?? .retina2x
        let config = SCStreamConfiguration()
        config.width = Int(Double(window.frame.width) * scaleFactor.rawValue)
        config.height = Int(Double(window.frame.height) * scaleFactor.rawValue)
        config.showsCursor = includeCursor
        config.ignoreShadowsSingleWindow = !includeShadow
        config.colorSpaceName = CGColorSpace.displayP3

        let image: CGImage
        do {
            image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        } catch {
            throw CaptureEngineError.captureFailed(error.localizedDescription)
        }

        return CapturedFrame(
            image: image,
            logicalRect: PointRect(window.frame),
            scaleFactor: scaleFactor,
            colorGamut: .displayP3,
            windowID: window.windowID,
            windowTitle: window.title,
            ownerBundleID: window.owningApplication?.bundleIdentifier
        )
    }
}
