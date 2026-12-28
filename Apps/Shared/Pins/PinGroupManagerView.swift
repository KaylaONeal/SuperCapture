import AppKit
import SuperCaptureCore
import SwiftUI

public struct PinGroupManagerView: View {
    public let state: PinWorkspaceState
    public let onDispatch: @MainActor (PinWorkspaceAction) -> Void
    public let onOpenNewColorCard: @MainActor () -> Void

    @Environment(\.controlActiveState) private var controlActiveState
    @State private var sidebarSelection: SidebarScope? = .allPins
    @State private var showNewGroupPopover = false
    @State private var newGroupName = ""
    @State private var newGroupAccentHex = "#2E7CF6"
    @State private var renamingGroupID: UUID?
    @State private var renameDraft = ""
    @State private var pendingDeleteGroup: PinGroup?
    @State private var hoveredPinID: UUID?
    @State private var batchOpacity: Double = 1.0

    private enum SidebarScope: Hashable {
        case allPins
        case group(UUID)
    }

    private let accentChoices: [(name: String, hex: String)] = [
        ("Cobalt", "#2E7CF6"),
        ("Emerald", "#10B981"),
        ("Amber", "#F59E0B"),
        ("Crimson", "#EF4444"),
        ("Coral", "#F97316"),
        ("Slate", "#64748B")
    ]

    public init(
        state: PinWorkspaceState,
        onDispatch: @escaping @MainActor (PinWorkspaceAction) -> Void,
        onOpenNewColorCard: @escaping @MainActor () -> Void
    ) {
        self.state = state
        self.onDispatch = onDispatch
        self.onOpenNewColorCard = onOpenNewColorCard
    }

    private var selectedGroup: PinGroup? {
        guard case let .group(id) = sidebarSelection else { return nil }
        return state.group(id: id)
    }

    private var displayedPins: [PinItem] {
        switch sidebarSelection ?? .allPins {
        case .allPins:
            return state.pins
        case let .group(groupID):
            return state.pins(inGroup: groupID)
        }
    }

    private var detailSubtitle: String {
        "\(displayedPins.count) active pin\(displayedPins.count == 1 ? "" : "s")"
    }

    public var body: some View {
        NavigationSplitView {
            sidebarView
                .navigationSplitViewColumnWidth(min: 185, ideal: 206, max: 240)
        } detail: {
            VStack(spacing: 0) {
                if let soloPinID = state.activeSoloPinID {
                    soloBanner(soloPinID: soloPinID)
                    Divider()
                }

                if displayedPins.isEmpty {
                    emptyPinListState
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(displayedPins.enumerated()), id: \.element.id) { index, pin in
                                pinRow(pin, showDivider: index < displayedPins.count - 1)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                if !state.selectedPinIDs.isEmpty {
                    Divider()
                    selectionBatchFooter
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(StudioTheme.windowCanvas)
            .navigationTitle(selectedGroup?.name ?? "All Pins")
            .navigationSubtitle(detailSubtitle)
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    if !displayedPins.isEmpty {
                        Button {
                            let ids = Set(displayedPins.map(\.id))
                            if ids.isSubset(of: state.selectedPinIDs) {
                                onDispatch(.clearSelection)
                            } else {
                                onDispatch(.selectPins(ids))
                            }
                        } label: {
                            Text(Set(displayedPins.map(\.id)).isSubset(of: state.selectedPinIDs) ? "Deselect All" : "Select All")
                        }
                    }

                    if let group = selectedGroup {
                        Button {
                            onDispatch(.toggleGroupVisibility(id: group.id))
                        } label: {
                            Label(
                                group.isVisible ? "Hide Group" : "Show Group",
                                systemImage: group.isVisible ? "eye" : "eye.slash"
                            )
                        }
                        .help(group.isVisible ? "Hide Group Pins" : "Show Group Pins")
                    }

                    Button {
                        onOpenNewColorCard()
                    } label: {
                        Label("Color Card", systemImage: "swatchpalette")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(StudioTheme.cobalt)
                    .help("New Editable Display P3 Color Card")
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 580, minHeight: 420)
        .onChange(of: state.selectedPinIDs) { _, selected in
            syncBatchOpacity(for: selected)
        }
        .onAppear {
            syncBatchOpacity(for: state.selectedPinIDs)
        }
        .confirmationDialog(
            "Delete Group",
            isPresented: Binding(
                get: { pendingDeleteGroup != nil },
                set: { if !$0 { pendingDeleteGroup = nil } }
            ),
            presenting: pendingDeleteGroup
        ) { group in
            Button("Move Pins to Default & Delete") {
                onDispatch(.deleteGroup(id: group.id, movePinsToDefault: true))
                if sidebarSelection == .group(group.id) {
                    sidebarSelection = .allPins
                }
                pendingDeleteGroup = nil
            }
            Button("Delete Group & Its Pins", role: .destructive) {
                onDispatch(.deleteGroup(id: group.id, movePinsToDefault: false))
                if sidebarSelection == .group(group.id) {
                    sidebarSelection = .allPins
                }
                pendingDeleteGroup = nil
            }
            Button("Cancel", role: .cancel) {
                pendingDeleteGroup = nil
            }
        } message: { group in
            let count = state.pins(inGroup: group.id).count
            Text("\"\(group.name)\" contains \(count) pinned item\(count == 1 ? "" : "s"). Choose how to handle them.")
        }
    }

    private var sidebarView: some View {
        VStack(spacing: 0) {
            List(selection: $sidebarSelection) {
                Section("Workspace") {
                    HStack(spacing: 8) {
                        Label("All Pins", systemImage: "pin")
                            .font(.system(size: 13))
                        Spacer()
                        Text("\(state.pins.count)")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .tag(SidebarScope.allPins)
                }

                Section("Groups") {
                    ForEach(state.groups) { group in
                        groupSidebarRow(group)
                            .tag(SidebarScope.group(group.id))
                    }
                }
            }
            .listStyle(.sidebar)

            Divider()

            HStack {
                Button {
                    showNewGroupPopover.toggle()
                } label: {
                    Label("New Group", systemImage: "plus")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .popover(isPresented: $showNewGroupPopover, arrowEdge: .top) {
                    newGroupPopoverContent
                }
                Spacer()
            }
            .padding(.horizontal, 12)
            .frame(height: 38)
        }
    }

    private func groupSidebarRow(_ group: PinGroup) -> some View {
        let count = state.pins(inGroup: group.id).count
        let isDefault = group.id == state.defaultGroupID
        let isRenaming = renamingGroupID == group.id

        return HStack(spacing: 7) {
            Circle()
                .fill(accentColor(from: group.accentHex))
                .frame(width: 8, height: 8)
                .opacity(group.isVisible ? 1 : 0.4)

            if isRenaming {
                TextField("Group name", text: $renameDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .onSubmit { commitRename(groupID: group.id) }
            } else {
                Text(group.name)
                    .font(.system(size: 13))
                    .foregroundStyle(group.isVisible ? .primary : .secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button {
                onDispatch(.toggleGroupVisibility(id: group.id))
            } label: {
                Image(systemName: group.isVisible ? "eye" : "eye.slash")
                    .font(.system(size: 10.5))
                    .foregroundStyle(group.isVisible ? .secondary : StudioTheme.amber)
            }
            .buttonStyle(.plain)
            .help(group.isVisible ? "Hide Group" : "Show Group")

            Text("\(count)")
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .contextMenu {
            Button(group.isVisible ? "Hide Group" : "Show Group") {
                onDispatch(.toggleGroupVisibility(id: group.id))
            }
            if count > 0 {
                Button("Select All Pins in Group") {
                    onDispatch(.selectPins(Set(state.pins(inGroup: group.id).map(\.id))))
                }
            }
            Button("Rename Group…") {
                renamingGroupID = group.id
                renameDraft = group.name
            }
            if !isDefault {
                Divider()
                Button("Delete Group…", role: .destructive) {
                    if count == 0 {
                        onDispatch(.deleteGroup(id: group.id, movePinsToDefault: true))
                        if sidebarSelection == .group(group.id) {
                            sidebarSelection = .allPins
                        }
                    } else {
                        pendingDeleteGroup = group
                    }
                }
            }
        }
    }

    private var newGroupPopoverContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("New Pin Group")
                .font(.system(size: 13, weight: .semibold))

            TextField("Group name (e.g. Design Review)", text: $newGroupName)
                .textFieldStyle(.roundedBorder)
                .frame(width: 220)
                .onSubmit { createGroup() }

            HStack(spacing: 8) {
                Text("Accent")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                ForEach(accentChoices, id: \.hex) { choice in
                    let isChosen = newGroupAccentHex.caseInsensitiveCompare(choice.hex) == .orderedSame
                    Button {
                        newGroupAccentHex = choice.hex
                    } label: {
                        Circle()
                            .fill(accentColor(from: choice.hex))
                            .frame(width: 15, height: 15)
                            .overlay(
                                Circle()
                                    .strokeBorder(isChosen ? Color.primary : Color.clear, lineWidth: 1.5)
                                    .padding(-2.5)
                            )
                    }
                    .buttonStyle(.plain)
                    .help(choice.name)
                }
            }

            HStack {
                Button("Cancel") {
                    showNewGroupPopover = false
                }
                .controlSize(.small)
                Spacer()
                Button("Create") {
                    createGroup()
                }
                .buttonStyle(.borderedProminent)
                .tint(StudioTheme.cobalt)
                .controlSize(.small)
                .disabled(newGroupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(14)
    }

    private func soloBanner(soloPinID: UUID) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "scope")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(StudioTheme.amber)
            Text("Solo Mode Active — all other pins are temporarily hidden.")
                .font(.system(size: 12, weight: .medium))
            Spacer()
            Button("Exit Solo") {
                onDispatch(.toggleSolo(pinID: soloPinID))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(StudioTheme.amber.opacity(0.10))
    }

    private func pinRow(_ pin: PinItem, showDivider: Bool) -> some View {
        let isSelected = state.selectedPinIDs.contains(pin.id)
        let isSolo = state.activeSoloPinID == pin.id
        let isHovered = hoveredPinID == pin.id
        let group = state.group(id: pin.groupID)

        return HStack(spacing: 10) {
            Button {
                onDispatch(.togglePinSelection(pin.id))
            } label: {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13.5))
                    .foregroundStyle(
                        isSelected
                            ? StudioTheme.activeTint(StudioTheme.cobalt, for: controlActiveState)
                            : Color(nsColor: .tertiaryLabelColor)
                    )
            }
            .buttonStyle(.plain)
            .frame(width: 20)
            .help(isSelected ? "Deselect Pin" : "Select Pin")

            pinLeadingGlyph(pin)

            VStack(alignment: .leading, spacing: 2) {
                Text(pinTitle(pin))
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)

                HStack(spacing: 5) {
                    if sidebarSelection == .allPins, let group {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(accentColor(from: group.accentHex))
                                .frame(width: 6, height: 6)
                            Text(group.name)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Text("·")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }

                    Text("\(Int((pin.opacity * 100).rounded()))% opacity")
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)

                    if pin.isTopmost {
                        Text("· Topmost")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer(minLength: 8)

            if pin.isClickThrough {
                Button {
                    onDispatch(.toggleClickThrough(ids: [pin.id]))
                } label: {
                    StudioStatusPill("Pass-through", tint: StudioTheme.amber)
                }
                .buttonStyle(.plain)
                .help("Disable Click-Through")
            }

            if isSolo {
                StudioStatusPill("Solo", icon: "scope", tint: StudioTheme.amber)
            }

            if isHovered || isSolo {
                HStack(spacing: 6) {
                    Button {
                        onDispatch(.toggleSolo(pinID: pin.id))
                    } label: {
                        Image(systemName: isSolo ? "scope" : "smallcircle.filled.circle")
                            .font(.system(size: 12))
                            .foregroundStyle(isSolo ? StudioTheme.amber : .secondary)
                    }
                    .buttonStyle(.plain)
                    .help(isSolo ? "Exit Solo Mode" : "Solo This Pin")

                    Button {
                        onDispatch(.removePins([pin.id]))
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Close Pin")
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(
            isSelected
                ? StudioTheme.selectionFill(StudioTheme.cobalt, for: controlActiveState)
                : (isHovered ? Color.primary.opacity(0.035) : Color.clear)
        )
        .overlay(alignment: .bottom) {
            if showDivider {
                Divider()
                    .padding(.leading, 68)
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.10)) {
                hoveredPinID = hovering ? pin.id : (hoveredPinID == pin.id ? nil : hoveredPinID)
            }
        }
        .onTapGesture {
            onDispatch(.togglePinSelection(pin.id))
        }
        .contextMenu {
            Button(isSolo ? "Exit Solo Mode" : "Solo This Pin") {
                onDispatch(.toggleSolo(pinID: pin.id))
            }
            Button(pin.isTopmost ? "Disable Always on Top" : "Always on Top") {
                onDispatch(.toggleTopmost(ids: [pin.id]))
            }
            Button(pin.isClickThrough ? "Disable Click-Through" : "Enable Click-Through") {
                onDispatch(.toggleClickThrough(ids: [pin.id]))
            }
            Menu("Move to Group") {
                ForEach(state.groups) { group in
                    Button(group.name) {
                        onDispatch(.movePins(ids: [pin.id], toGroup: group.id))
                    }
                }
            }
            Divider()
            Button("Close Pin", role: .destructive) {
                onDispatch(.removePins([pin.id]))
            }
        }
    }

    private var selectionBatchFooter: some View {
        let selectedIDs = state.selectedPinIDs
        return HStack(spacing: 8) {
            Text("\(selectedIDs.count) selected")
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
                .fixedSize(horizontal: true, vertical: false)

            Divider()
                .frame(height: 14)

            Image(systemName: "circle.lefthalf.filled")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .help("Batch Opacity")

            Slider(
                value: Binding(
                    get: { batchOpacity },
                    set: { newValue in
                        batchOpacity = newValue
                        for id in selectedIDs {
                            onDispatch(.setOpacity(id: id, opacity: newValue))
                        }
                    }
                ),
                in: PinItem.minOpacity...PinItem.maxOpacity
            )
            .controlSize(.small)
            .frame(width: 84)
            .help("Adjust Opacity for Selected Pins")

            Text("\(Int((batchOpacity * 100).rounded()))%")
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 34, alignment: .trailing)

            Spacer(minLength: 4)

            Menu {
                ForEach(state.groups) { group in
                    Button(group.name) {
                        onDispatch(.movePins(ids: selectedIDs, toGroup: group.id))
                    }
                }
            } label: {
                Label("Move", systemImage: "folder")
            }
            .controlSize(.small)
            .fixedSize(horizontal: true, vertical: false)

            Button {
                onDispatch(.toggleTopmost(ids: selectedIDs))
            } label: {
                Label("Topmost", systemImage: "pin")
            }
            .controlSize(.small)
            .fixedSize(horizontal: true, vertical: false)

            Button(role: .destructive) {
                onDispatch(.removePins(selectedIDs))
            } label: {
                Image(systemName: "trash")
            }
            .controlSize(.small)
            .fixedSize(horizontal: true, vertical: false)
            .help("Close \(selectedIDs.count) Selected Pins")
        }
        .padding(.horizontal, 14)
        .frame(height: 38)
        .background(StudioTheme.controlSurface)
    }

    private var emptyPinListState: some View {
        VStack(spacing: 10) {
            Image(systemName: "pin.slash")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(.secondary)
            Text(selectedGroup == nil ? "No Floating Pins" : "No Pins in \(selectedGroup?.name ?? "Group")")
                .font(.system(size: 14.5, weight: .semibold))
            Text("Pin a screenshot from the Annotation Studio, press ⌘3 to pin your clipboard, or create an editable P3 color card.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
            Button {
                onOpenNewColorCard()
            } label: {
                Label("New Editable Color Card", systemImage: "swatchpalette")
            }
            .buttonStyle(.borderedProminent)
            .tint(StudioTheme.cobalt)
            .controlSize(.regular)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(28)
    }

    @ViewBuilder
    private func pinLeadingGlyph(_ pin: PinItem) -> some View {
        switch pin.content {
        case .image:
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(StudioTheme.underPageCanvas)
                    .frame(width: 24, height: 24)
                Image(systemName: "photo")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        case let .colorCard(color, _):
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(StudioTheme.color(from: color))
                .frame(width: 24, height: 24)
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.75)
                )
        case .textCard:
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(StudioTheme.underPageCanvas)
                    .frame(width: 24, height: 24)
                Image(systemName: "doc.text")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func pinTitle(_ pin: PinItem) -> String {
        switch pin.content {
        case let .image(_, logicalSize, _, _, nodes, _):
            let dims = "\(Int(logicalSize.width.rounded())) × \(Int(logicalSize.height.rounded()))"
            if nodes.isEmpty { return "Image \(dims)" }
            let unit = nodes.count == 1 ? "edit" : "edits"
            return "Image \(dims) · \(nodes.count) \(unit)"
        case let .colorCard(color, label):
            let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? color.hexString : "\(trimmed) (\(color.hexString))"
        case let .textCard(text, _):
            let firstLine = text.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? ""
            let trimmed = firstLine.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "Text Note" : trimmed
        }
    }

    private func createGroup() {
        let trimmed = newGroupName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onDispatch(.createGroup(name: trimmed, accentHex: newGroupAccentHex))
        newGroupName = ""
        showNewGroupPopover = false
    }

    private func commitRename(groupID: UUID) {
        let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            onDispatch(.renameGroup(id: groupID, name: trimmed))
        }
        renamingGroupID = nil
    }

    private func syncBatchOpacity(for selectedIDs: Set<UUID>) {
        guard !selectedIDs.isEmpty else { return }
        let values = state.pins.filter { selectedIDs.contains($0.id) }.map(\.opacity)
        guard !values.isEmpty else { return }
        batchOpacity = values.reduce(0, +) / Double(values.count)
    }

    private func accentColor(from hex: String) -> Color {
        if let managed = ManagedColor(hex: hex, gamut: .displayP3) {
            return StudioTheme.color(from: managed)
        }
        return StudioTheme.cobalt
    }
}
