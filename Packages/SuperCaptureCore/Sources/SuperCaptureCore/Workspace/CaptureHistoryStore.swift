import Foundation

public struct HistoryEntrySummary: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public let createdAt: Date
    public let logicalSize: DisplaySize
    public let scaleFactor: ScaleFactor
    public let colorGamut: ColorGamut
    public let ownerBundleID: String?
    public let windowTitle: String?
    public var annotationCount: Int
    public let imageFilename: String
    public let documentFilename: String

    public init(
        id: UUID,
        createdAt: Date,
        logicalSize: DisplaySize,
        scaleFactor: ScaleFactor,
        colorGamut: ColorGamut,
        ownerBundleID: String?,
        windowTitle: String?,
        annotationCount: Int,
        imageFilename: String,
        documentFilename: String
    ) {
        self.id = id
        self.createdAt = createdAt
        self.logicalSize = logicalSize
        self.scaleFactor = scaleFactor
        self.colorGamut = colorGamut
        self.ownerBundleID = ownerBundleID
        self.windowTitle = windowTitle
        self.annotationCount = annotationCount
        self.imageFilename = imageFilename
        self.documentFilename = documentFilename
    }
}

public struct CaptureHistorySidecar: Codable, Hashable, Sendable {
    public let id: UUID
    public let createdAt: Date
    public let logicalSize: DisplaySize
    public let scaleFactor: ScaleFactor
    public let colorGamut: ColorGamut
    public let ownerBundleID: String?
    public let windowTitle: String?
    public var nodes: [AnnotationNode]
    public var presentation: CanvasPresentation

    public init(
        id: UUID,
        createdAt: Date,
        logicalSize: DisplaySize,
        scaleFactor: ScaleFactor,
        colorGamut: ColorGamut,
        ownerBundleID: String?,
        windowTitle: String?,
        nodes: [AnnotationNode],
        presentation: CanvasPresentation
    ) {
        self.id = id
        self.createdAt = createdAt
        self.logicalSize = logicalSize
        self.scaleFactor = scaleFactor
        self.colorGamut = colorGamut
        self.ownerBundleID = ownerBundleID
        self.windowTitle = windowTitle
        self.nodes = nodes
        self.presentation = presentation
    }
}

public enum CaptureHistorySaveResult: Equatable, Hashable, Sendable {
    case saved(HistoryEntrySummary)
    case skippedForPrivacy(bundleID: String)
}

public enum CaptureHistoryError: Error, Equatable, Sendable {
    case emptyImageData
    case entryNotFound(UUID)
}

public actor CaptureHistoryStore {
    public let rootDirectory: URL
    private var config: AutoSaveConfig
    private var entries: [HistoryEntrySummary]?

    private static let indexFilename = "index.json"

    public init(rootDirectory: URL, config: AutoSaveConfig = AutoSaveConfig()) {
        self.rootDirectory = rootDirectory
        self.config = config
    }

    public func currentConfig() -> AutoSaveConfig {
        config
    }

    public func updateConfig(_ newConfig: AutoSaveConfig) {
        config = newConfig
    }

    public func saveCapture(
        id: UUID = UUID(),
        imageData: Data,
        logicalSize: DisplaySize,
        scaleFactor: ScaleFactor,
        colorGamut: ColorGamut,
        ownerBundleID: String? = nil,
        windowTitle: String? = nil,
        nodes: [AnnotationNode] = [],
        presentation: CanvasPresentation = CanvasPresentation(),
        createdAt: Date = Date(),
        referenceDate: Date? = nil
    ) throws -> CaptureHistorySaveResult {
        if let ownerBundleID, isPrivacyExcluded(ownerBundleID) {
            return .skippedForPrivacy(bundleID: ownerBundleID)
        }
        guard !imageData.isEmpty else {
            throw CaptureHistoryError.emptyImageData
        }

        try ensureRootDirectory()

        var current = try loadEntriesIfNeeded()

        let imageFilename = "\(id.uuidString).png"
        let documentFilename = "\(id.uuidString).json"
        let imageURL = rootDirectory.appendingPathComponent(imageFilename)
        let sidecarURL = rootDirectory.appendingPathComponent(documentFilename)

        let sidecar = CaptureHistorySidecar(
            id: id,
            createdAt: createdAt,
            logicalSize: logicalSize,
            scaleFactor: scaleFactor,
            colorGamut: colorGamut,
            ownerBundleID: ownerBundleID,
            windowTitle: windowTitle,
            nodes: nodes,
            presentation: presentation
        )

        try imageData.write(to: imageURL, options: .atomic)
        let sidecarData = try makeEncoder().encode(sidecar)
        try sidecarData.write(to: sidecarURL, options: .atomic)

        let summary = HistoryEntrySummary(
            id: id,
            createdAt: createdAt,
            logicalSize: logicalSize,
            scaleFactor: scaleFactor,
            colorGamut: colorGamut,
            ownerBundleID: ownerBundleID,
            windowTitle: windowTitle,
            annotationCount: nodes.count,
            imageFilename: imageFilename,
            documentFilename: documentFilename
        )

        current.removeAll { $0.id == id }
        current.append(summary)
        current.sort(by: Self.newestFirst)
        entries = current

        _ = try pruneEntries(asOf: referenceDate ?? createdAt)
        try persistIndex()

        return .saved(summary)
    }

    public func listEntries() throws -> [HistoryEntrySummary] {
        try loadEntriesIfNeeded()
    }

    public func loadOriginalImage(id: UUID) throws -> Data {
        guard let summary = try loadEntriesIfNeeded().first(where: { $0.id == id }),
              let imageURL = safeChildURL(filename: summary.imageFilename),
              FileManager.default.fileExists(atPath: imageURL.path) else {
            throw CaptureHistoryError.entryNotFound(id)
        }
        return try Data(contentsOf: imageURL)
    }

    public func loadSidecar(id: UUID) throws -> CaptureHistorySidecar {
        guard let summary = try loadEntriesIfNeeded().first(where: { $0.id == id }),
              let sidecarURL = safeChildURL(filename: summary.documentFilename),
              FileManager.default.fileExists(atPath: sidecarURL.path) else {
            throw CaptureHistoryError.entryNotFound(id)
        }
        let data = try Data(contentsOf: sidecarURL)
        return try makeDecoder().decode(CaptureHistorySidecar.self, from: data)
    }

    @discardableResult
    public func updateSidecar(
        id: UUID,
        nodes: [AnnotationNode],
        presentation: CanvasPresentation
    ) throws -> HistoryEntrySummary {
        var current = try loadEntriesIfNeeded()
        guard let index = current.firstIndex(where: { $0.id == id }),
              let sidecarURL = safeChildURL(filename: current[index].documentFilename) else {
            throw CaptureHistoryError.entryNotFound(id)
        }

        var sidecar = try loadSidecar(id: id)
        sidecar.nodes = nodes
        sidecar.presentation = presentation

        let sidecarData = try makeEncoder().encode(sidecar)
        try sidecarData.write(to: sidecarURL, options: .atomic)

        current[index].annotationCount = nodes.count
        entries = current
        try persistIndex()
        return current[index]
    }

    @discardableResult
    public func deleteEntry(id: UUID) throws -> Bool {
        var current = try loadEntriesIfNeeded()
        guard let index = current.firstIndex(where: { $0.id == id }) else {
            return false
        }
        let removed = current.remove(at: index)
        removeFiles(for: removed)
        entries = current
        try persistIndex()
        return true
    }

    @discardableResult
    public func prune(asOf referenceDate: Date = Date()) throws -> [UUID] {
        let pruned = try pruneEntries(asOf: referenceDate)
        if !pruned.isEmpty {
            try persistIndex()
        }
        return pruned
    }

    public func purgeAll() throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: rootDirectory.path) {
            if let contents = try? fm.contentsOfDirectory(at: rootDirectory, includingPropertiesForKeys: nil) {
                for url in contents where url.lastPathComponent != Self.indexFilename {
                    try? fm.removeItem(at: url)
                }
            }
            entries = []
            try persistIndex()
        } else {
            entries = []
        }
    }

    private func pruneEntries(asOf referenceDate: Date) throws -> [UUID] {
        var current = try loadEntriesIfNeeded()
        current.sort(by: Self.newestFirst)

        let cutoff = referenceDate.addingTimeInterval(-Double(config.historyRetentionDays) * 86_400)
        var kept: [HistoryEntrySummary] = []
        var removed: [HistoryEntrySummary] = []

        for entry in current {
            if entry.createdAt < cutoff {
                removed.append(entry)
            } else if kept.count < config.historyMaxEntries {
                kept.append(entry)
            } else {
                removed.append(entry)
            }
        }

        for entry in removed {
            removeFiles(for: entry)
        }

        entries = kept
        return removed.map(\.id)
    }

    private func isPrivacyExcluded(_ bundleID: String) -> Bool {
        let normalized = bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return false }
        return config.privacyExcludedBundleIDs.contains {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normalized
        }
    }

    private func loadEntriesIfNeeded() throws -> [HistoryEntrySummary] {
        if let entries {
            return entries
        }
        let indexURL = rootDirectory.appendingPathComponent(Self.indexFilename)
        guard FileManager.default.fileExists(atPath: indexURL.path) else {
            let rebuilt = rebuildIndexFromSidecars()
            entries = rebuilt
            return rebuilt
        }
        do {
            let data = try Data(contentsOf: indexURL)
            var decoded = try makeDecoder().decode([HistoryEntrySummary].self, from: data)
                .filter { safeChildURL(filename: $0.imageFilename) != nil && safeChildURL(filename: $0.documentFilename) != nil }
            decoded.sort(by: Self.newestFirst)
            entries = decoded
            return decoded
        } catch {
            let rebuilt = rebuildIndexFromSidecars()
            entries = rebuilt
            try? persistIndex()
            return rebuilt
        }
    }

    private func rebuildIndexFromSidecars() -> [HistoryEntrySummary] {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(at: rootDirectory, includingPropertiesForKeys: nil) else {
            return []
        }
        let decoder = makeDecoder()
        var recovered: [HistoryEntrySummary] = []
        for url in urls where url.pathExtension.lowercased() == "json" && url.lastPathComponent != Self.indexFilename {
            guard let data = try? Data(contentsOf: url),
                  let sidecar = try? decoder.decode(CaptureHistorySidecar.self, from: data) else {
                continue
            }
            let imageFilename = "\(sidecar.id.uuidString).png"
            let documentFilename = url.lastPathComponent
            let imageURL = rootDirectory.appendingPathComponent(imageFilename)
            guard fm.fileExists(atPath: imageURL.path) else { continue }
            recovered.append(
                HistoryEntrySummary(
                    id: sidecar.id,
                    createdAt: sidecar.createdAt,
                    logicalSize: sidecar.logicalSize,
                    scaleFactor: sidecar.scaleFactor,
                    colorGamut: sidecar.colorGamut,
                    ownerBundleID: sidecar.ownerBundleID,
                    windowTitle: sidecar.windowTitle,
                    annotationCount: sidecar.nodes.count,
                    imageFilename: imageFilename,
                    documentFilename: documentFilename
                )
            )
        }
        recovered.sort(by: Self.newestFirst)
        return recovered
    }

    private func safeChildURL(filename: String) -> URL? {
        guard !filename.isEmpty,
              !filename.contains("/"),
              !filename.contains("\\"),
              !filename.contains(".."),
              filename != ".",
              filename != Self.indexFilename else {
            return nil
        }
        let candidate = rootDirectory.appendingPathComponent(filename).standardizedFileURL
        let rootPath = rootDirectory.standardizedFileURL.path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard candidate.path.hasPrefix(prefix) else { return nil }
        return candidate
    }

    private func persistIndex() throws {
        try ensureRootDirectory()
        let indexURL = rootDirectory.appendingPathComponent(Self.indexFilename)
        let data = try makeEncoder().encode(entries ?? [])
        try data.write(to: indexURL, options: .atomic)
    }

    private func ensureRootDirectory() throws {
        if !FileManager.default.fileExists(atPath: rootDirectory.path) {
            try FileManager.default.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
        }
    }

    private func removeFiles(for summary: HistoryEntrySummary) {
        let fileManager = FileManager.default
        if let imageURL = safeChildURL(filename: summary.imageFilename) {
            try? fileManager.removeItem(at: imageURL)
        }
        if let sidecarURL = safeChildURL(filename: summary.documentFilename) {
            try? fileManager.removeItem(at: sidecarURL)
        }
    }

    private func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    private func makeDecoder() -> JSONDecoder {
        JSONDecoder()
    }

    private static func newestFirst(_ lhs: HistoryEntrySummary, _ rhs: HistoryEntrySummary) -> Bool {
        if lhs.createdAt != rhs.createdAt {
            return lhs.createdAt > rhs.createdAt
        }
        return lhs.id.uuidString > rhs.id.uuidString
    }
}
