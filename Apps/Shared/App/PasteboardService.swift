import AppKit
import CoreGraphics
import Foundation
import ImageIO
import SuperCaptureCore
import UniformTypeIdentifiers

public enum ClipboardReadResult: @unchecked Sendable {
    case image(CGImage)
    case text(String)
    case remoteImageURL(URL)
    case empty
}

private final class LazyImagePasteboardProvider: NSObject, NSPasteboardItemDataProvider {
    private let image: CGImage
    private let format: ExportImageFormat
    private let quality: Double

    init(image: CGImage, format: ExportImageFormat, quality: Double) {
        self.image = image
        self.format = format
        self.quality = quality
    }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        let utType: UTType
        switch type {
        case .png:
            utType = .png
        case .tiff:
            utType = .tiff
        default:
            utType = UTType(format.utiIdentifier) ?? .png
        }
        guard let data = Self.encode(image: image, type: utType, quality: quality) else { return }
        item.setData(data, forType: type)
    }

    static func encode(image: CGImage, type: UTType, quality: Double) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data as CFMutableData, type.identifier as CFString, 1, nil) else {
            return nil
        }
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImage(dest, image, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }
}

public final class ImageFilePromiseDelegate: NSObject, NSFilePromiseProviderDelegate {
    private let image: CGImage
    private let filename: String
    private let format: ExportImageFormat
    private let quality: Double

    public init(image: CGImage, filename: String, format: ExportImageFormat = .png, quality: Double = 0.92) {
        self.image = image
        self.filename = filename
        self.format = format
        self.quality = quality
    }

    public func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        filename
    }

    public func filePromiseProvider(
        _ filePromiseProvider: NSFilePromiseProvider,
        writePromiseTo url: URL,
        completionHandler: @escaping ((any Error)?) -> Void
    ) {
        let utType = UTType(format.utiIdentifier) ?? .png
        if let data = LazyImagePasteboardProvider.encode(image: image, type: utType, quality: quality) {
            do {
                try data.write(to: url, options: .atomic)
                completionHandler(nil)
            } catch {
                completionHandler(error)
            }
        } else {
            completionHandler(NSError(domain: "SuperCapture.Pasteboard", code: 1))
        }
    }
}

@MainActor
public final class PasteboardService {
    private var retainedProviders: [LazyImagePasteboardProvider] = []
    private let tempExportDirectory: URL

    public init() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("SuperCaptureClipboard", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.tempExportDirectory = dir
    }

    public func copyImage(_ image: CGImage, format: ExportImageFormat = .png, quality: Double = 0.92) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        let provider = LazyImagePasteboardProvider(image: image, format: format, quality: quality)
        retainedProviders = [provider]

        let item = NSPasteboardItem()
        item.setDataProvider(provider, forTypes: [.png, .tiff])
        pasteboard.writeObjects([item])
    }

    @discardableResult
    public func copyImageAsFile(
        _ image: CGImage,
        filename: String,
        format: ExportImageFormat = .png,
        quality: Double = 0.92
    ) -> URL? {
        let utType = UTType(format.utiIdentifier) ?? .png
        guard let data = LazyImagePasteboardProvider.encode(image: image, type: utType, quality: quality) else {
            return nil
        }
        let targetURL = tempExportDirectory.appendingPathComponent(filename)
        do {
            try data.write(to: targetURL, options: .atomic)
        } catch {
            return nil
        }

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        let provider = LazyImagePasteboardProvider(image: image, format: format, quality: quality)
        retainedProviders = [provider]

        let item = NSPasteboardItem()
        item.setString(targetURL.absoluteString, forType: .fileURL)
        item.setDataProvider(provider, forTypes: [.png, .tiff])
        pasteboard.writeObjects([item])
        return targetURL
    }

    public func makeFilePromiseProvider(
        for image: CGImage,
        filename: String,
        format: ExportImageFormat = .png
    ) -> (NSFilePromiseProvider, ImageFilePromiseDelegate) {
        let delegate = ImageFilePromiseDelegate(image: image, filename: filename, format: format)
        let provider = NSFilePromiseProvider(fileType: format.utiIdentifier, delegate: delegate)
        return (provider, delegate)
    }

    public func share(image: CGImage, from view: NSView) {
        let nsImage = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        let picker = NSSharingServicePicker(items: [nsImage])
        picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
    }

    public func sendToApplication(image: CGImage, bundleID: String, filename: String) {
        guard let fileURL = copyImageAsFile(image, filename: filename, format: .png),
              let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.open([fileURL], withApplicationAt: appURL, configuration: config)
    }

    public func readClipboard(parseWebImage: (String?, String?) -> (Data?, URL?)) -> ClipboardReadResult {
        let pb = NSPasteboard.general
        if let nsImage = NSImage(pasteboard: pb),
           let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return .image(cgImage)
        }

        let html = pb.string(forType: .html)
        let plain = pb.string(forType: .string)
        let (inlineData, remoteURL) = parseWebImage(html, plain)
        if let inlineData,
           let nsImg = NSImage(data: inlineData),
           let cgImg = nsImg.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return .image(cgImg)
        }
        if let remoteURL {
            return .remoteImageURL(remoteURL)
        }
        if let plain, !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .text(plain)
        }
        return .empty
    }
}
