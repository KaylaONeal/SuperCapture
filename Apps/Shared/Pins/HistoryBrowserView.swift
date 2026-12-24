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

    @State private var searchQuery = ""
    @State private var layoutMode: LayoutMode = .grid
    @State private var thumbnails: [UUID: NSImage] = [:]
    @State private var hoveredEntryID: UUID?
    @State private var copiedEntryID: UUID?
    @State private var showPurgeConfirm = false

    private enum LayoutMode: String, CaseIterable {
        case grid
        case list
    }

    private let gridColumns = [
        GridItem(.adaptive(minimum: 224, maximum: 280), spacing: 14, alignment: .top)
    ]

    public init(
        entries: [HistoryEntrySummary],
        loadThumbnail: @escaping @MainActor (UUID) async -> NSImage?,
        onReEdit: @escaping @MainActor (HistoryEntrySummary) -> Void,
        onPin: @escaping @MainActor (HistoryEntrySummary) -> Void,
        onCopy: @escaping @MainActor (HistoryEntrySummary) -> Void,
        onOCR: @escaping @MainActor (HistoryEntrySummary) -> Void,
        onDelete: @escaping @MainActor (UUID) -> Void,
        onPurgeAll: @escaping @MainActor () -> Void
    ) {
        self.entries = entries
        self.loadThumbnail = loadThumbnail
        self.onReEdit = onReEdit
        self.onPin = onPin
        self.onCopy = onCopy
        self.onOCR = onOCR
        self.onDelete = onDelete
        self.onPurgeAll = onPurgeAll
    }

    private var filteredEntries: [HistoryEntrySummary] {
        let needle = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return entries }
        return entries.filter { entry in
            let titleMatch = entry.windowTitle?.lowercased().contains(needle) ?? false
            let bundleMatch = entry.ownerBundleID?.lowercased().contains(needle) ?? false
            return titleMatch || bundleMatch
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            toolbarHeader

            Divider()

            if entries.isEmpty {
                emptyCatalogState
            } else if filteredEntries.isEmpty {
                emptySearchState
            } else {
                ScrollView {
                    if layoutMode == .grid {
                        LazyVGrid(columns: gridColumns, spacing: 14) {
                            ForEach(filteredEntries) { entry in
                                historyGridCard(entry)
                            }
                        }
                        .padding(16)
                    } else {
                        LazyVStack(spacing: 8) {
                            ForEach(filteredEntries) { entry in
                                historyListRow(entry)
                            }
                        }
                        .padding(16)
                    }
                }
            }
        }
        .frame(minWidth: 680, minHeight: 460)
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: entries) { _, next in
            let validIDs = Set(next.map(\.id))
            thumbnails = thumbnails.filter { validIDs.contains($0.key) }
        }
        .confirmationDialog(
            "Purge All Capture History?",
            isPresented: $showPurgeConfirm,
            titleVisibility: .visible
        ) {
            Button("Purge \(entries.count) Captures", role: .destructive) {
                thumbnails.removeAll()
                onPurgeAll()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes all stored capture images and annotation sidecars from disk.")
        }
    }

    private var toolbarHeader: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Capture History")
                    .font(.system(size: 16, weight: .semibold))
                Text(subtitleText)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Spacer()

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                TextField("Filter by window or bundle ID…", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .frame(width: 240)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
            )

            Picker("Layout", selection: $layoutMode) {
                Image(systemName: "square.grid.2x2").tag(LayoutMode.grid)
                Image(systemName: "list.bullet").tag(LayoutMode.list)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 72)

            Button(role: .destructive) {
                showPurgeConfirm = true
            } label: {
                Label("Purge All", systemImage: "trash")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.bordered)
            .disabled(entries.isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var subtitleText: String {
        if searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "\(entries.count) capture\(entries.count == 1 ? "" : "s")"
        }
        return "\(filteredEntries.count) of \(entries.count) captures"
    }

    private func historyGridCard(_ entry: HistoryEntrySummary) -> some View {
        let isHovered = hoveredEntryID == entry.id

        return VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottom) {
                thumbnailSurface(for: entry, height: 146)

                if isHovered {
                    quickActionBar(for: entry, compact: true)
                        .padding(8)
                        .transition(.opacity)
                }
            }
            .clipped()

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text(displayTitle(for: entry))
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Text(formattedDimensions(entry.logicalSize))
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(formattedTimestamp(entry.createdAt))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .help(entry.createdAt.formatted(date: .complete, time: .standard))
                }

                HStack(spacing: 5) {
                    metadataBadge(scaleLabel(entry.scaleFactor), tint: Color.primary.opacity(0.08), foreground: .primary)
                    metadataBadge(
                        gamutLabel(entry.colorGamut),
                        tint: entry.colorGamut == .displayP3 ? StudioTheme.cobalt.opacity(0.14) : Color.primary.opacity(0.08),
                        foreground: entry.colorGamut == .displayP3 ? StudioTheme.cobalt : .secondary
                    )
                    annotationBadge(entry.annotationCount)
                    Spacer(minLength: 0)
                }

                if let bundleID = entry.ownerBundleID, !bundleID.isEmpty {
                    Text(bundleID)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            .padding(10)
        }
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(isHovered ? StudioTheme.cobalt.opacity(0.55) : Color.primary.opacity(0.09), lineWidth: isHovered ? 1.25 : 1)
        )
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                hoveredEntryID = hovering ? entry.id : (hoveredEntryID == entry.id ? nil : hoveredEntryID)
            }
        }
        .onTapGesture(count: 2) {
            onReEdit(entry)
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

        return HStack(spacing: 12) {
            thumbnailSurface(for: entry, height: 60)
                .frame(width: 96, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.75)
                )

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(displayTitle(for: entry))
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)

                    if let bundleID = entry.ownerBundleID, !bundleID.isEmpty {
                        Text(bundleID)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }

                HStack(spacing: 6) {
                    Text(formattedDimensions(entry.logicalSize))
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                    metadataBadge(scaleLabel(entry.scaleFactor), tint: Color.primary.opacity(0.08), foreground: .primary)
                    metadataBadge(
                        gamutLabel(entry.colorGamut),
                        tint: entry.colorGamut == .displayP3 ? StudioTheme.cobalt.opacity(0.14) : Color.primary.opacity(0.08),
                        foreground: entry.colorGamut == .displayP3 ? StudioTheme.cobalt : .secondary
                    )
                    annotationBadge(entry.annotationCount)
                    Text(formattedTimestamp(entry.createdAt))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .help(entry.createdAt.formatted(date: .complete, time: .standard))
                }
            }

            Spacer(minLength: 8)

            if isHovered {
                quickActionBar(for: entry, compact: false)
                    .transition(.opacity)
            }
        }
        .padding(10)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isHovered ? StudioTheme.cobalt.opacity(0.55) : Color.primary.opacity(0.08), lineWidth: isHovered ? 1.25 : 1)
        )
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                hoveredEntryID = hovering ? entry.id : (hoveredEntryID == entry.id ? nil : hoveredEntryID)
            }
        }
        .onTapGesture(count: 2) {
            onReEdit(entry)
        }
        .contextMenu {
            entryContextMenu(entry)
        }
        .task(id: entry.id) {
            await loadThumbnailIfNeeded(for: entry.id)
        }
    }

    @ViewBuilder
    private func thumbnailSurface(for entry: HistoryEntrySummary, height: CGFloat) -> some View {
        ZStack {
            Rectangle()
                .fill(StudioTheme.obsidianSurface.opacity(0.08))

            if let image = thumbnails[entry.id] {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .padding(6)
            } else {
                Image(systemName: "photo")
                    .font(.system(size: height > 80 ? 22 : 16))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
    }

    private func quickActionBar(for entry: HistoryEntrySummary, compact: Bool) -> some View {
        let isCopied = copiedEntryID == entry.id
        return HStack(spacing: 4) {
            actionButton(
                title: "Re-edit",
                icon: "pencil.tip.crop.circle",
                tint: StudioTheme.cobalt,
                compact: compact
            ) {
                onReEdit(entry)
            }
            actionButton(
                title: "Pin",
                icon: "pin",
                tint: .primary,
                compact: compact
            ) {
                onPin(entry)
            }
            actionButton(
                title: isCopied ? "Copied" : "Copy",
                icon: isCopied ? "checkmark" : "doc.on.doc",
                tint: isCopied ? StudioTheme.emerald : .primary,
                compact: compact
            ) {
                onCopy(entry)
                copiedEntryID = entry.id
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(1100))
                    if copiedEntryID == entry.id {
                        copiedEntryID = nil
                    }
                }
            }
            actionButton(
                title: "OCR",
                icon: "text.viewfinder",
                tint: .primary,
                compact: compact
            ) {
                onOCR(entry)
            }
            actionButton(
                title: "Delete",
                icon: "trash",
                tint: StudioTheme.crimson,
                compact: compact
            ) {
                thumbnails.removeValue(forKey: entry.id)
                onDelete(entry.id)
            }
        }
        .padding(5)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75)
        )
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
        Button("Copy Image") { onCopy(entry) }
        Button("Extract Text (OCR)") { onOCR(entry) }
        Divider()
        Button("Delete Capture", role: .destructive) {
            thumbnails.removeValue(forKey: entry.id)
            onDelete(entry.id)
        }
    }

    private var emptyCatalogState: some View {
        VStack(spacing: 10) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.secondary)
            Text("No Captures Yet")
                .font(.system(size: 15, weight: .semibold))
            Text("Captures and editable annotation documents appear here automatically for instant replay.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }

    private var emptySearchState: some View {
        VStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(.secondary)
            Text("No Matching Captures")
                .font(.system(size: 15, weight: .semibold))
            Text("No captures match \"\(searchQuery)\" by window title or bundle identifier.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Clear Search") {
                searchQuery = ""
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }

    private func metadataBadge(_ text: String, tint: Color, foreground: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .foregroundStyle(foreground)
            .padding(.horizontal, 5.5)
            .padding(.vertical, 2)
            .background(tint, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }

    private func annotationBadge(_ count: Int) -> some View {
        HStack(spacing: 3) {
            Image(systemName: "pencil.and.outline")
                .font(.system(size: 9, weight: .semibold))
            Text("\(count)")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
        }
        .foregroundStyle(count > 0 ? StudioTheme.amber : .secondary)
        .padding(.horizontal, 5.5)
        .padding(.vertical, 2)
        .background(
            count > 0 ? StudioTheme.amber.opacity(0.14) : Color.primary.opacity(0.06),
            in: RoundedRectangle(cornerRadius: 4, style: .continuous)
        )
    }

    private func displayTitle(for entry: HistoryEntrySummary) -> String {
        if let title = entry.windowTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            return title
        }
        if let bundle = entry.ownerBundleID?.split(separator: ".").last, !bundle.isEmpty {
            return String(bundle)
        }
        return "Region Capture"
    }

    private func formattedDimensions(_ size: DisplaySize) -> String {
        "\(Int(size.width.rounded())) × \(Int(size.height.rounded()))"
    }

    private func scaleLabel(_ scale: ScaleFactor) -> String {
        let value = scale.rawValue
        if abs(value.rounded() - value) < 0.01 {
            return "\(Int(value.rounded()))x"
        }
        return String(format: "%.1fx", value)
    }

    private func gamutLabel(_ gamut: ColorGamut) -> String {
        switch gamut {
        case .displayP3: "P3"
        case .sRGB: "sRGB"
        }
    }

    private func formattedTimestamp(_ date: Date) -> String {
        let elapsed = Date().timeIntervalSince(date)
        if elapsed >= 0 && elapsed < 86_400 {
            return date.formatted(date: .omitted, time: .shortened)
        }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    private func loadThumbnailIfNeeded(for id: UUID) async {
        guard thumbnails[id] == nil else { return }
        if let image = await loadThumbnail(id) {
            thumbnails[id] = image
        }
    }
}
