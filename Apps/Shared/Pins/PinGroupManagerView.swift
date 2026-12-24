import AppKit
import SuperCaptureCore
import SwiftUI

public struct PinGroupManagerView: View {
    public let state: PinWorkspaceState
    public let onDispatch: @MainActor (PinWorkspaceAction) -> Void
    public let onOpenNewColorCard: @MainActor () -> Void

    @State private var newGroupName = ""
    @State private var newGroupAccentHex = "#2E7CF6"
    @State private var renamingGroupID: UUID?
    @State private var renameDraft = ""
    @State private var pendingDeleteGroup: PinGroup?
    @State private var batchOpacity: Double = 1.0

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

    public var body: some View {
        VStack(spacing: 0) {
            headerBar

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let soloPinID = state.activeSoloPinID {
                        soloBanner(soloPinID: soloPinID)
                    }

                    if !state.selectedPinIDs.isEmpty {
                        selectionBatchBar
                    }

                    createGroupCard

                    VStack(spacing: 10) {
                        ForEach(state.groups) { group in
                            groupCard(group)
                        }
                    }
                }
                .padding(16)
            }
        }
        .frame(minWidth: 420, minHeight: 460)
        .background(Color(nsColor: .windowBackgroundColor))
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
                pendingDeleteGroup = nil
            }
            Button("Delete Group & Its Pins", role: .destructive) {
                onDispatch(.deleteGroup(id: group.id, movePinsToDefault: false))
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

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Pin Groups & Workspace")
                    .font(.system(size: 16, weight: .semibold))
                Text("\(state.pins.count) active pin\(state.pins.count == 1 ? "" : "s") across \(state.groups.count) group\(state.groups.count == 1 ? "" : "s")")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Spacer()

            Button {
                onOpenNewColorCard()
            } label: {
                Label("New Color Card", systemImage: "swatchpalette")
                    .font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(StudioTheme.cobalt)
            .controlSize(.regular)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func soloBanner(soloPinID: UUID) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "scope")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(StudioTheme.amber)
            VStack(alignment: .leading, spacing: 1) {
                Text("Solo Mode Active")
                    .font(.system(size: 12.5, weight: .semibold))
                Text("All other pins are temporarily hidden until you exit Solo Mode.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Exit Solo") {
                onDispatch(.toggleSolo(pinID: soloPinID))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(11)
        .background(StudioTheme.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(StudioTheme.amber.opacity(0.32), lineWidth: 1)
        )
    }

    private var selectionBatchBar: some View {
        let selectedIDs = state.selectedPinIDs
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(StudioTheme.cobalt)
                Text("\(selectedIDs.count) pin\(selectedIDs.count == 1 ? "" : "s") selected")
                    .font(.system(size: 12.5, weight: .semibold))
                    .monospacedDigit()
                Spacer()
                Button("Clear Selection") {
                    onDispatch(.clearSelection)
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                Text("Opacity")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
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
                Text("\(Int((batchOpacity * 100).rounded()))%")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .frame(width: 38, alignment: .trailing)
            }

            HStack(spacing: 8) {
                Menu {
                    ForEach(state.groups) { group in
                        Button(group.name) {
                            onDispatch(.movePins(ids: selectedIDs, toGroup: group.id))
                        }
                    }
                } label: {
                    Label("Move to Group", systemImage: "folder")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .menuStyle(.borderlessButton)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))

                Button {
                    onDispatch(.toggleTopmost(ids: selectedIDs))
                } label: {
                    Label("Topmost", systemImage: "pin")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Button(role: .destructive) {
                    onDispatch(.removePins(selectedIDs))
                } label: {
                    Label("Close Selected", systemImage: "xmark.circle")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .tint(StudioTheme.crimson)
                .controlSize(.small)
            }
        }
        .padding(12)
        .background(StudioTheme.cobalt.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(StudioTheme.cobalt.opacity(0.32), lineWidth: 1)
        )
    }

    private var createGroupCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("New image group name…", text: $newGroupName)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { createGroup() }

                Button("Create Group") {
                    createGroup()
                }
                .buttonStyle(.bordered)
                .disabled(newGroupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            HStack(spacing: 7) {
                Text("Accent")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                ForEach(accentChoices, id: \.hex) { choice in
                    let color = accentColor(from: choice.hex)
                    let isChosen = newGroupAccentHex.caseInsensitiveCompare(choice.hex) == .orderedSame
                    Button {
                        newGroupAccentHex = choice.hex
                    } label: {
                        Circle()
                            .fill(color)
                            .frame(width: 14, height: 14)
                            .overlay(
                                Circle()
                                    .strokeBorder(isChosen ? Color.primary : Color.clear, lineWidth: 1.5)
                                    .padding(-2)
                            )
                    }
                    .buttonStyle(.plain)
                    .help(choice.name)
                }
                Spacer()
            }
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private func groupCard(_ group: PinGroup) -> some View {
        let pins = state.pins(inGroup: group.id)
        let isDefault = group.id == state.defaultGroupID
        let isRenaming = renamingGroupID == group.id

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle()
                    .fill(accentColor(from: group.accentHex))
                    .frame(width: 9, height: 9)

                if isRenaming {
                    TextField("Group name", text: $renameDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5, weight: .semibold))
                        .onSubmit { commitRename(groupID: group.id) }

                    Button("Save") {
                        commitRename(groupID: group.id)
                    }
                    .controlSize(.small)

                    Button("Cancel") {
                        renamingGroupID = nil
                    }
                    .controlSize(.small)
                } else {
                    Text(group.name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)

                    if isDefault {
                        Text("Default")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                    }

                    Text("\(pins.count)")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Color.primary.opacity(0.06), in: Capsule())

                    Spacer()

                    if !pins.isEmpty {
                        Button {
                            onDispatch(.selectPins(Set(pins.map(\.id))))
                        } label: {
                            Image(systemName: "checklist")
                                .font(.system(size: 12))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Select all pins in \(group.name)")
                    }

                    Button {
                        onDispatch(.toggleGroupVisibility(id: group.id))
                    } label: {
                        Image(systemName: group.isVisible ? "eye" : "eye.slash")
                            .font(.system(size: 12))
                            .foregroundStyle(group.isVisible ? StudioTheme.cobalt : .secondary)
                    }
                    .buttonStyle(.plain)
                    .help(group.isVisible ? "Hide Group" : "Show Group")

                    Button {
                        renamingGroupID = group.id
                        renameDraft = group.name
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Rename Group")

                    if !isDefault {
                        Button {
                            if pins.isEmpty {
                                onDispatch(.deleteGroup(id: group.id, movePinsToDefault: true))
                            } else {
                                pendingDeleteGroup = group
                            }
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 11.5))
                                .foregroundStyle(StudioTheme.crimson)
                        }
                        .buttonStyle(.plain)
                        .help("Delete Group")
                    }
                }
            }

            if !pins.isEmpty {
                Divider()
                VStack(spacing: 4) {
                    ForEach(pins) { pin in
                        pinRow(pin)
                    }
                }
            }
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(group.isVisible ? Color.primary.opacity(0.08) : Color.primary.opacity(0.04), lineWidth: 1)
        )
        .opacity(group.isVisible ? 1.0 : 0.72)
    }

    private func pinRow(_ pin: PinItem) -> some View {
        let isSelected = state.selectedPinIDs.contains(pin.id)
        let isSolo = state.activeSoloPinID == pin.id

        return HStack(spacing: 8) {
            Button {
                onDispatch(.togglePinSelection(pin.id))
            } label: {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 12.5))
                    .foregroundStyle(isSelected ? StudioTheme.cobalt : .secondary)
            }
            .buttonStyle(.plain)

            pinLeadingGlyph(pin)

            Text(pinTitle(pin))
                .font(.system(size: 12))
                .lineLimit(1)

            Spacer()

            Text("\(Int((pin.opacity * 100).rounded()))%")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)

            if pin.isClickThrough {
                Button {
                    onDispatch(.toggleClickThrough(ids: [pin.id]))
                } label: {
                    Text("Pass-through")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(StudioTheme.amber)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(StudioTheme.amber.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Disable Click-Through")
            }

            Button {
                onDispatch(.toggleSolo(pinID: pin.id))
            } label: {
                Image(systemName: isSolo ? "scope" : "smallcircle.filled.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(isSolo ? StudioTheme.amber : .secondary)
            }
            .buttonStyle(.plain)
            .help(isSolo ? "Exit Solo" : "Solo This Pin")

            Button {
                onDispatch(.removePins([pin.id]))
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Close Pin")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            isSelected ? StudioTheme.cobalt.opacity(0.10) : Color.primary.opacity(0.03),
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
    }

    @ViewBuilder
    private func pinLeadingGlyph(_ pin: PinItem) -> some View {
        switch pin.content {
        case .image:
            Image(systemName: "photo")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        case let .colorCard(color, _):
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(StudioTheme.color(from: color))
                .frame(width: 13, height: 13)
                .overlay(
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.2), lineWidth: 0.5)
                )
        case .textCard:
            Image(systemName: "doc.text")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    private func pinTitle(_ pin: PinItem) -> String {
        switch pin.content {
        case let .image(_, logicalSize, _, _, nodes, _):
            let dims = "\(Int(logicalSize.width.rounded())) × \(Int(logicalSize.height.rounded()))"
            return nodes.isEmpty ? "Image \(dims)" : "Image \(dims) · \(nodes.count) edits"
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
