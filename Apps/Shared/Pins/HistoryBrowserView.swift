import AppKit
import SuperCaptureCore
import SwiftUI

public struct HistoryBrowserView: View {
    public let entries: [HistoryEntrySummary]
    public let loadThumbnail: @MainActor (UUID) async -> NSImage?
    public let onReEdit: @MainActor (HistoryEntrySummary) -> Void
    public let onPin: @MainActor (HistoryEntrySummary) -> Void
    public let onCopy: @MainActor (HistoryEntrySummary) -> Void
    public let onOCR: @MainActor (HistoryEntrySummary) -> Void
    public let onDelete: @MainActor (UUID) -> Void
    public let onPurgeAll: @MainActor () -> Void
    public let onCaptureNew: (@MainActor () -> Void)?
    public let captureShortcutLabel: String?

    @MainActor private static var appNameCache: [String: String] = [:]

    @Environment(\.controlActiveState) private var controlActiveState
    @State private var activeFilter: SidebarFilter? = .all
    @State private var searchQuery = ""
    @State private var layoutMode: LayoutMode = .grid
    @State private var thumbnails: [UUID: NSImage] = [:]
    @State private var selectedEntryID: UUID?
    @State private var hoveredEntryID: UUID?
    @State private var copiedEntryID: UUID?
    @State private var showPurgeConfirm = false

    private enum SidebarFilter: String, CaseIterable, Identifiable {
        case all = "All Captures"
        case today = "Today"
        case annotated = "Annotated"
        case displayP3 = "Display P3"

        var id: String { rawValue }

        var symbol: String {
            switch self {
            case .all: "photo.on.rectangle.angled"
            case .today: "clock"
            case .annotated: "pencil.and.outline"
            case .displayP3: "paintpalette"
            }
        }
    }

    private enum LayoutMode: String, CaseIterable {
        case grid
        case list
    }

    private let gridColumns = [
        GridItem(.adaptive(minimum: 208, maximum: 264), spacing: 12, alignment: .top)
    ]

    public init(
        entries: [HistoryEntrySummary],
        loadThumbnail: @escaping @MainActor (UUID) async -> NSImage?,
        onReEdit: @escaping @MainActor (HistoryEntrySummary) -> Void,
        onPin: @escaping @MainActor (HistoryEntrySummary) -> Void,
        onCopy: @escaping @MainActor (HistoryEntrySummary) -> Void,
        onOCR: @escaping @MainActor (HistoryEntrySummary) -> Void,
        onDelete: @escaping @MainActor (UUID) -> Void,
        onPurgeAll: @escaping @MainActor () -> Void,
        onCaptureNew: (@MainActor () -> Void)? = nil,
        captureShortcutLabel: String? = nil
    ) {
        self.entries = entries
        self.loadThumbnail = loadThumbnail
        self.onReEdit = onReEdit
        self.onPin = onPin
        self.onCopy = onCopy
        self.onOCR = onOCR
        self.onDelete = onDelete
        self.onPurgeAll = onPurgeAll
        self.onCaptureNew = onCaptureNew
        self.captureShortcutLabel = captureShortcutLabel
    }

    private func entriesMatching(filter: SidebarFilter) -> [HistoryEntrySummary] {
        switch filter {
        case .all:
            return entries
        case .today:
            let startOfToday = Calendar.current.startOfDay(for: Date())
            return entries.filter { $0.createdAt >= startOfToday }
        case .annotated:
            return entries.filter { $0.annotationCount > 0 }
        case .displayP3:
            return entries.filter { $0.colorGamut == .displayP3 }
        }
    }

    private var filteredEntries: [HistoryEntrySummary] {
        let base = entriesMatching(filter: activeFilter ?? .all)
        let needle = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return base }
        return base.filter { entry in
            let titleMatch = entry.windowTitle?.lowercased().contains(needle) ?? false
            let bundleMatch = entry.ownerBundleID?.lowercased().contains(needle) ?? false
            let appMatch = friendlyAppName(for: entry.ownerBundleID)?.lowercased().contains(needle) ?? false
            return titleMatch || bundleMatch || appMatch
        }
    }

    private var selectedEntry: HistoryEntrySummary? {
        guard let id = selectedEntryID else { return nil }
        return filteredEntries.first(where: { $0.id == id })
    }

    public var body: some View {
        NavigationSplitView {
            List(SidebarFilter.allCases, selection: $activeFilter) { filter in
                HStack(spacing: 8) {
                    Label(filter.rawValue, systemImage: filter.symbol)
                        .font(.system(size: 13))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("\(entriesMatching(filter: filter).count)")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .tag(filter)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 170, ideal: 188, max: 220)
        } detail: {
            VStack(spacing: 0) {
                if entries.isEmpty {
                    emptyCatalogState
                } else if filteredEntries.isEmpty {
                    emptyFilterState
                } else {
                    ScrollView {
                        if layoutMode == .grid {
                            LazyVGrid(columns: gridColumns, spacing: 12) {
                                ForEach(filteredEntries) { entry in
                                    historyGridCard(entry)
                                }
                            }
                            .padding(14)
                        } else {
                            LazyVStack(spacing: 0) {
                                ForEach(Array(filteredEntries.enumerated()), id: \.element.id) { index, entry in
                                    historyListRow(entry)
                                    if index < filteredEntries.count - 1 {
                                        Divider()
                                            .padding(.leading, 118)
                                    }
                                }
                            }
                            .padding(.vertical, 6)
                        }
                    }
                }

                if let selected = selectedEntry {
                    Divider()
                    selectedActionFooter(selected)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(StudioTheme.windowCanvas)
            .navigationTitle((activeFilter ?? .all).rawValue)
            .navigationSubtitle(subtitleText)
            .searchable(text: $searchQuery, placement: .toolbar, prompt: "Filter captures…")
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Picker("Layout", selection: $layoutMode) {
                        Image(systemName: "square.grid.2x2")
                            .help("Grid View")
                            .tag(LayoutMode.grid)
                        Image(systemName: "list.bullet")
                            .help("List View")
                            .tag(LayoutMode.list)
                    }
                    .pickerStyle(.segmented)
                    .help("Switch Grid or List Layout")

                    Button {
                        showPurgeConfirm = true
                    } label: {
                        Label("Purge All", systemImage: "trash")
                    }
                    .disabled(entries.isEmpty)
                    .help("Purge All Capture History…")
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 680, minHeight: 440)
        .onChange(of: entries) { _, next in
            let validIDs = Set(next.map(\.id))
            thumbnails = thumbnails.filter { validIDs.contains($0.key) }
            if let selectedID = selectedEntryID, !validIDs.contains(selectedID) {
                selectedEntryID = nil
            }
        }
        .onKeyPress(.return) {
            guard let selected = selectedEntry else { return .ignored }
            onReEdit(selected)
            return .handled
        }
        .onKeyPress(.delete) {
            guard let selected = selectedEntry else { return .ignored }
            thumbnails.removeValue(forKey: selected.id)
            selectedEntryID = nil
            onDelete(selected.id)
            return .handled
        }
        .confirmationDialog(
            "Purge All Capture History?",
            isPresented: $showPurgeConfirm,
            titleVisibility: .visible
        ) {
            Button("Purge \(entries.count) Captures", role: .destructive) {
                thumbnails.removeAll()
                selectedEntryID = nil
                onPurgeAll()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently removes all stored capture images and annotation sidecars from disk.")
        }
    }

    private var subtitleText: String {
        if searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "\(filteredEntries.count) capture\(filteredEntries.count == 1 ? "" : "s")"
        }
        return "\(filteredEntries.count) of \(entries.count) matching"
    }

    private func historyGridCard(_ entry: HistoryEntrySummary) -> some View {
        let isHovered = hoveredEntryID == entry.id
        let isSelected = selectedEntryID == entry.id

        return VStack(alignment: .leading, spacing: 0) {
            // Concentric card geometry: outer 12pt = 4pt inset + 8pt inner thumbnail corner radius
            ZStack(alignment: .bottom) {
                thumbnailSurface(for: entry, height: 136, cornerRadius: 8)
                    .padding(4)

                if isHovered {
                    quickActionBar(for: entry, compact: true)
                        .padding(10)
                        .transition(.opacity)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(displayTitle(for: entry))
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if entry.annotationCount > 0 {
                        StudioStatusPill("\(entry.annotationCount)", icon: "pencil.and.outline", tint: StudioTheme.amber)
                    }
                }
                .frame(height: 20)

                HStack(spacing: 6) {
                    Text("\(formattedDimensions(entry.logicalSize)) · \(scaleLabel(entry.scaleFactor))")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .layoutPriority(1)
                    Spacer(minLength: 4)
                    Text(formattedTimestamp(entry.createdAt))
                        .font(.system(size: 10.5))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .help(entry.createdAt.formatted(date: .complete, time: .standard))
                }

                HStack(spacing: 5) {
                    Text(friendlyAppName(for: entry.ownerBundleID) ?? "Screen Capture")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .help(entry.ownerBundleID ?? "Screen Capture")
                    Spacer(minLength: 4)
                    if entry.colorGamut == .displayP3 {
                        Text("P3")
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(StudioTheme.cobalt)
                    }
                }
                .frame(height: 14)
            }
            .padding(10)
        }
        .background(StudioTheme.controlSurface, in: RoundedRectangle(cornerRadius: StudioTheme.cardCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: StudioTheme.cardCornerRadius, style: .continuous)
                .strokeBorder(
                    isSelected
                        ? StudioTheme.selectionStroke(StudioTheme.cobalt, for: controlActiveState)
                        : (isHovered ? Color.primary.opacity(0.20) : StudioTheme.hairline),
                    lineWidth: isSelected ? 1.5 : 0.75
                )
        )
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                hoveredEntryID = hovering ? entry.id : (hoveredEntryID == entry.id ? nil : hoveredEntryID)
            }
        }
        .onTapGesture(count: 2) {
            selectedEntryID = entry.id
            onReEdit(entry)
        }
        .onTapGesture(count: 1) {
            selectedEntryID = entry.id
        }
        .contextMenu {
            entryContextMenu(entry)
        }
        .task(id: entry.id) {
            await loadThumbnailIfNeeded(for: entry.id)
        }
    }

    private func historyListRow(_ entry: HistoryEntrySummary) -> some View {
        let isHovered = hoveredEntryID == entry.id
        let isSelected = selectedEntryID == entry.id

        return HStack(spacing: 12) {
            thumbnailSurface(for: entry, height: 54, cornerRadius: 6)
                .frame(width: 92, height: 54)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(displayTitle(for: entry))
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)

                    if entry.annotationCount > 0 {
                        let unit = entry.annotationCount == 1 ? "edit" : "edits"
                        StudioStatusPill("\(entry.annotationCount) \(unit)", icon: "pencil.and.outline", tint: StudioTheme.amber)
                    }

                    if entry.colorGamut == .displayP3 {
                        Text("P3")
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(StudioTheme.cobalt)
                    }
                }

                HStack(spacing: 8) {
                    Text("\(formattedDimensions(entry.logicalSize)) · \(scaleLabel(entry.scaleFactor))")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)

                    if let appName = friendlyAppName(for: entry.ownerBundleID) {
                        Text("· \(appName)")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .help(entry.ownerBundleID ?? appName)
                    }
                }
            }

            Spacer(minLength: 8)

            if isHovered || isSelected {
                quickActionBar(for: entry, compact: false)
                    .transition(.opacity)
            } else {
                Text(formattedTimestamp(entry.createdAt))
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .help(entry.createdAt.formatted(date: .complete, time: .standard))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(
            isSelected
                ? StudioTheme.selectionFill(StudioTheme.cobalt, for: controlActiveState)
                : (isHovered ? Color.primary.opacity(0.035) : Color.clear)
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                hoveredEntryID = hovering ? entry.id : (hoveredEntryID == entry.id ? nil : hoveredEntryID)
            }
        }
        .onTapGesture(count: 2) {
            selectedEntryID = entry.id
            onReEdit(entry)
        }
        .onTapGesture(count: 1) {
            selectedEntryID = entry.id
        }
        .contextMenu {
            entryContextMenu(entry)
        }
        .task(id: entry.id) {
            await loadThumbnailIfNeeded(for: entry.id)
        }
    }

    private func selectedActionFooter(_ entry: HistoryEntrySummary) -> some View {
        let isCopied = copiedEntryID == entry.id
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(displayTitle(for: entry))
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Text("\(formattedDimensions(entry.logicalSize)) · \(scaleLabel(entry.scaleFactor)) · \(gamutLabel(entry.colorGamut)) · \(formattedTimestamp(entry.createdAt))")
                    .font(.system(size: 10.5, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Button {
                triggerCopy(for: entry)
            } label: {
                Label(isCopied ? "Copied" : "Copy", systemImage: isCopied ? "checkmark" : "doc.on.doc")
            }
            .controlSize(.small)
            .fixedSize(horizontal: true, vertical: false)
            .keyboardShortcut("c", modifiers: .command)

            Button {
                onPin(entry)
            } label: {
                Label("Pin", systemImage: "pin")
            }
            .controlSize(.small)
            .fixedSize(horizontal: true, vertical: false)

            Button {
                onReEdit(entry)
            } label: {
                Label("Re-edit", systemImage: "pencil.tip.crop.circle")
            }
            .buttonStyle(.borderedProminent)
            .tint(StudioTheme.cobalt)
            .controlSize(.small)
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(StudioTheme.controlSurface)
    }

    @ViewBuilder
    private func thumbnailSurface(for entry: HistoryEntrySummary, height: CGFloat, cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            StudioTheme.underPageCanvas

            if let image = thumbnails[entry.id] {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: "photo")
                    .font(.system(size: height > 80 ? 20 : 14))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
        )
    }

    private func quickActionBar(for entry: HistoryEntrySummary, compact: Bool) -> some View {
        let isCopied = copiedEntryID == entry.id
        return HStack(spacing: 3) {
            actionButton(title: "Re-edit", icon: "pencil.tip.crop.circle", tint: StudioTheme.cobalt, compact: compact) {
                onReEdit(entry)
            }
            actionButton(title: "Pin", icon: "pin", tint: .primary, compact: compact) {
                onPin(entry)
            }
            actionButton(
                title: isCopied ? "Copied" : "Copy",
                icon: isCopied ? "checkmark" : "doc.on.doc",
                tint: isCopied ? StudioTheme.emerald : .primary,
                compact: compact
            ) {
                triggerCopy(for: entry)
            }
            actionButton(title: "OCR", icon: "text.viewfinder", tint: .primary, compact: compact) {
                onOCR(entry)
            }
            actionButton(title: "Delete", icon: "trash", tint: StudioTheme.crimson, compact: compact) {
                thumbnails.removeValue(forKey: entry.id)
                if selectedEntryID == entry.id { selectedEntryID = nil }
                onDelete(entry.id)
            }
        }
        .padding(4)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(compact ? StudioTheme.windowCanvas.opacity(0.92) : StudioTheme.controlSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(StudioTheme.hairline, lineWidth: 0.75)
        )
        .shadow(color: compact ? Color.black.opacity(0.18) : .clear, radius: 6, y: 2)
    }

    private func actionButton(
        title: String,
        icon: String,
        tint: Color,
        compact: Bool,
        action: @escaping @MainActor () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                if !compact {
                    Text(title)
                        .font(.system(size: 11, weight: .medium))
                }
            }
            .foregroundStyle(tint)
            .padding(.horizontal, compact ? 6 : 7)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(title)
    }

    @ViewBuilder
    private func entryContextMenu(_ entry: HistoryEntrySummary) -> some View {
        Button("Re-edit Annotations") { onReEdit(entry) }
        Button("Pin Floating Window") { onPin(entry) }
        Button("Copy Image") { triggerCopy(for: entry) }
        Button("Extract Text (OCR)") { onOCR(entry) }
        Divider()
        Button("Delete Capture", role: .destructive) {
            thumbnails.removeValue(forKey: entry.id)
            if selectedEntryID == entry.id { selectedEntryID = nil }
            onDelete(entry.id)
        }
    }

    private var emptyCatalogState: some View {
        VStack(spacing: 10) {
            Image(systemName: "viewfinder")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.secondary)
            Text("No Captures Yet")
                .font(.system(size: 15, weight: .semibold))
            Text("Screenshots and editable vector annotations appear here automatically for quick replay and re-editing.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)

            if let onCaptureNew {
                Button {
                    onCaptureNew()
                } label: {
                    HStack(spacing: 6) {
                        Label("Capture Region", systemImage: "viewfinder")
                        if let shortcut = captureShortcutLabel, !shortcut.isEmpty {
                            Text(shortcut)
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                .opacity(0.82)
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(StudioTheme.cobalt)
                .controlSize(.regular)
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }

    private var emptyFilterState: some View {
        VStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(.secondary)
            Text("No Matching Captures")
                .font(.system(size: 14, weight: .semibold))
            Text(searchQuery.isEmpty
                 ? "No captures match the \"\((activeFilter ?? .all).rawValue)\" filter."
                 : "No captures match \"\(searchQuery)\" by window title or app name.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
            HStack(spacing: 8) {
                if !searchQuery.isEmpty {
                    Button("Clear Search") { searchQuery = "" }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                if activeFilter != .all {
                    Button("Show All Captures") { activeFilter = .all }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }

    private func triggerCopy(for entry: HistoryEntrySummary) {
        onCopy(entry)
        copiedEntryID = entry.id
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1100))
            if copiedEntryID == entry.id {
                copiedEntryID = nil
            }
        }
    }

    private func friendlyAppName(for bundleID: String?) -> String? {
        guard let bundleID = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !bundleID.isEmpty else {
            return nil
        }
        if let cached = Self.appNameCache[bundleID] {
            return cached
        }
        let resolved: String
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let raw = FileManager.default.displayName(atPath: appURL.path)
            resolved = raw.hasSuffix(".app") ? String(raw.dropLast(4)) : raw
        } else {
            let segments = bundleID.split(separator: ".").map(String.init)
            if let last = segments.last {
                if last.caseInsensitiveCompare("Desktop") == .orderedSame, segments.count >= 2 {
                    resolved = segments[segments.count - 2].capitalized
                } else {
                    resolved = last
                }
            } else {
                resolved = bundleID
            }
        }
        Self.appNameCache[bundleID] = resolved
        return resolved
    }

    private func displayTitle(for entry: HistoryEntrySummary) -> String {
        if let title = entry.windowTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            return title
        }
        if let appName = friendlyAppName(for: entry.ownerBundleID) {
            return appName
        }
        return "Region Capture"
    }

    private func formattedDimensions(_ size: DisplaySize) -> String {
        "\(Int(size.width.rounded())) × \(Int(size.height.rounded()))"
    }

    private func scaleLabel(_ scale: ScaleFactor) -> String {
        let value = scale.rawValue
        if abs(value.rounded() - value) < 0.01 {
            return "\(Int(value.rounded()))×"
        }
        return String(format: "%.1f×", value)
    }

    private func gamutLabel(_ gamut: ColorGamut) -> String {
        switch gamut {
        case .displayP3: "Display P3"
        case .sRGB: "sRGB"
        }
    }

    private func formattedTimestamp(_ date: Date) -> String {
        let elapsed = Date().timeIntervalSince(date)
        if elapsed >= 0 && elapsed < 86_400 {
            return date.formatted(date: .omitted, time: .shortened)
        }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    private func loadThumbnailIfNeeded(for id: UUID) async {
        guard thumbnails[id] == nil else { return }
        if let image = await loadThumbnail(id) {
            thumbnails[id] = image
        }
    }
}
