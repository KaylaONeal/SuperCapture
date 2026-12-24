import AppKit
import Foundation
import SuperCaptureCore

public enum SaveServiceError: Error, LocalizedError, Sendable {
    case noDirectoryAuthorized
    case bookmarkResolutionFailed
    case writeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .noDirectoryAuthorized:
            return "Choose a folder in Settings to enable Auto Save or Quick Save."
        case .bookmarkResolutionFailed:
            return "Saved folder permission expired. Please select the folder again."
        case let .writeFailed(reason):
            return "Failed to save image: \(reason)"
        }
    }
}

@MainActor
public final class SecurityScopedSaveService {
    public init() {}

    public func chooseAutoSaveDirectory() -> (url: URL, bookmark: Data)? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Select Save Folder"
        guard panel.runModal() == .OK, let url = panel.url else {
            return nil
        }
        let bookmark = try? url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        return (url, bookmark ?? Data())
    }

    public func saveInteractive(data: Data, suggestedFilename: String) -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedFilename
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else {
            return nil
        }
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    public func saveToAuthorizedDirectory(
        data: Data,
        filename: String,
        config: AutoSaveConfig
    ) throws -> URL {
        if let bookmark = config.directoryBookmark, !bookmark.isEmpty {
            var isStale = false
            guard let url = try? URL(
                resolvingBookmarkData: bookmark,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ) else {
                throw SaveServiceError.bookmarkResolutionFailed
            }
            let started = url.startAccessingSecurityScopedResource()
            defer {
                if started { url.stopAccessingSecurityScopedResource() }
            }
            let target = url.appendingPathComponent(filename)
            do {
                try data.write(to: target, options: .atomic)
                return target
            } catch {
                throw SaveServiceError.writeFailed(error.localizedDescription)
            }
        }

        if let fallback = config.fallbackDirectoryPath, !fallback.isEmpty {
            let dir = URL(fileURLWithPath: fallback, isDirectory: true)
            let target = dir.appendingPathComponent(filename)
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try data.write(to: target, options: .atomic)
                return target
            } catch {
                throw SaveServiceError.writeFailed(error.localizedDescription)
            }
        }

        throw SaveServiceError.noDirectoryAuthorized
    }
}
