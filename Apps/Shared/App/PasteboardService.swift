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
    let image: CGImage
    let format: ExportImageFormat
    let quality: Double
    let scaleFactor: ScaleFactor
    var onFinished: ((LazyImagePasteboardProvider) -> Void)?

    init(image: CGImage, format: ExportImageFormat, quality: Double, scaleFactor: ScaleFactor) {
        self.image = image
        self.format = format
        self.quality = quality
        self.scaleFactor = scaleFactor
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
        guard let data = Self.encode(image: image, type: utType, quality: quality, scaleFactor: scaleFactor) else { return }
        item.setData(data, forType: type)
    }

    func pasteboardFinishedWithDataProvider(_ pasteboard: NSPasteboard) {
        onFinished?(self)
    }

    static func encode(image: CGImage, type: UTType, quality: Double, scaleFactor: ScaleFactor = .retina2x) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data as CFMutableData, type.identifier as CFString, 1, nil) else {
            return nil
        }
        let dpi = 72.0 * scaleFactor.rawValue
        var options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality,
            kCGImagePropertyDPIWidth: dpi,
            kCGImagePropertyDPIHeight: dpi
        ]
        if type == .png {
            let ppm = Int((dpi / 0.0254).rounded())
            options[kCGImagePropertyPNGDictionary] = [
                kCGImagePropertyPNGXPixelsPerMeter: ppm,
                kCGImagePropertyPNGYPixelsPerMeter: ppm
            ]
        }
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
    private let scaleFactor: ScaleFactor

    public init(
        image: CGImage,
        filename: String,
        format: ExportImageFormat = .png,
        quality: Double = 0.92,
        scaleFactor: ScaleFactor = .retina2x
    ) {
        self.image = image
        self.filename = filename
        self.format = format
        self.quality = quality
        self.scaleFactor = scaleFactor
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
        if let data = LazyImagePasteboardProvider.encode(image: image, type: utType, quality: quality, scaleFactor: scaleFactor) {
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
        pruneOldTempExports()
    }

    public func copyImage(
        _ image: CGImage,
        format: ExportImageFormat = .png,
        quality: Double = 0.92,
        scaleFactor: ScaleFactor = .retina2x
    ) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        let provider = makeProvider(image: image, format: format, quality: quality, scaleFactor: scaleFactor)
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
        quality: Double = 0.92,
        scaleFactor: ScaleFactor = .retina2x
    ) -> URL? {
        guard let targetURL = writeTempImageFile(
            image,
            filename: filename,
            format: format,
            quality: quality,
            scaleFactor: scaleFactor
        ) else {
            return nil
        }

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        let provider = makeProvider(image: image, format: format, quality: quality, scaleFactor: scaleFactor)
        retainedProviders = [provider]

        let item = NSPasteboardItem()
        item.setString(targetURL.absoluteString, forType: .fileURL)
        item.setDataProvider(provider, forTypes: [.png, .tiff])
        pasteboard.writeObjects([item])
        return targetURL
    }

    public func flushPendingProviders() {
        guard let active = retainedProviders.last else { return }
        retainedProviders.removeAll()
        let pb = NSPasteboard.general
        guard let png = LazyImagePasteboardProvider.encode(
            image: active.image,
            type: .png,
            quality: active.quality,
            scaleFactor: active.scaleFactor
        ) else {
            return
        }
        let existingFileURL = pb.string(forType: .fileURL)
        pb.clearContents()
        let item = NSPasteboardItem()
        if let existingFileURL {
            item.setString(existingFileURL, forType: .fileURL)
        }
        item.setData(png, forType: .png)
        pb.writeObjects([item])
    }

    public func makeFilePromiseProvider(
        for image: CGImage,
        filename: String,
        format: ExportImageFormat = .png,
        scaleFactor: ScaleFactor = .retina2x
    ) -> (NSFilePromiseProvider, ImageFilePromiseDelegate) {
        let delegate = ImageFilePromiseDelegate(image: image, filename: filename, format: format, scaleFactor: scaleFactor)
        let provider = NSFilePromiseProvider(fileType: format.utiIdentifier, delegate: delegate)
        return (provider, delegate)
    }

    public func share(image: CGImage, from view: NSView) {
        let nsImage = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        let picker = NSSharingServicePicker(items: [nsImage])
        picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
    }

    public func sendToApplication(
        image: CGImage,
        bundleID: String,
        filename: String,
        scaleFactor: ScaleFactor = .retina2x
    ) {
        guard let fileURL = writeTempImageFile(image, filename: filename, format: .png, quality: 1.0, scaleFactor: scaleFactor),
              let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.open([fileURL], withApplicationAt: appURL, configuration: config)
    }

    private func makeProvider(
        image: CGImage,
        format: ExportImageFormat,
        quality: Double,
        scaleFactor: ScaleFactor
    ) -> LazyImagePasteboardProvider {
        let provider = LazyImagePasteboardProvider(image: image, format: format, quality: quality, scaleFactor: scaleFactor)
        provider.onFinished = { [weak self] finished in
            Task { @MainActor [weak self] in
                self?.retainedProviders.removeAll { $0 === finished }
            }
        }
        return provider
    }

    private func writeTempImageFile(
        _ image: CGImage,
        filename: String,
        format: ExportImageFormat,
        quality: Double,
        scaleFactor: ScaleFactor
    ) -> URL? {
        let utType = UTType(format.utiIdentifier) ?? .png
        guard let data = LazyImagePasteboardProvider.encode(image: image, type: utType, quality: quality, scaleFactor: scaleFactor) else {
            return nil
        }
        pruneOldTempExports()
        let safeName = URL(fileURLWithPath: filename).lastPathComponent
        let targetURL = uniqueFileURL(in: tempExportDirectory, filename: safeName.isEmpty ? "SuperCapture.png" : safeName)
        do {
            try data.write(to: targetURL, options: .atomic)
            return targetURL
        } catch {
            return nil
        }
    }

    private func uniqueFileURL(in directory: URL, filename: String) -> URL {
        let fm = FileManager.default
        let baseURL = directory.appendingPathComponent(filename)
        if !fm.fileExists(atPath: baseURL.path) {
            return baseURL
        }
        let stem = baseURL.deletingPathExtension().lastPathComponent
        let ext = baseURL.pathExtension
        for index in 2...999 {
            let candidateName = ext.isEmpty ? "\(stem)-\(index)" : "\(stem)-\(index).\(ext)"
            let candidate = directory.appendingPathComponent(candidateName)
            if !fm.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return directory.appendingPathComponent("\(UUID().uuidString)-\(filename)")
    }

    private func pruneOldTempExports() {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: tempExportDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        let cutoff = Date().addingTimeInterval(-86_400)
        for url in items {
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if modified < cutoff {
                try? fm.removeItem(at: url)
            }
        }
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
