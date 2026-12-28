import AppKit
import SuperCaptureCore
import SwiftUI

public struct WhiteboardSharePopoverView: View {
    public enum Tab: String, CaseIterable, Identifiable {
        case share = "Share"
        case join = "Join Nearby"

        public var id: String { rawValue }
    }

    @ObservedObject public var session: WhiteboardCollaborationSession
    public let currentDocumentProvider: () -> AnnotationDocument
    public let defaultRoomTitle: String
    public let onDismiss: (() -> Void)?

    @State private var selectedTab: Tab
    @State private var roomTitle: String
    @State private var copiedPINFeedback: Bool = false
    @State private var copyFeedbackTask: Task<Void, Never>?

    public init(
        session: WhiteboardCollaborationSession,
        currentDocumentProvider: @escaping () -> AnnotationDocument,
        defaultRoomTitle: String = "Studio Whiteboard",
        initialTab: Tab? = nil,
        onDismiss: (() -> Void)? = nil
    ) {
        self.session = session
        self.currentDocumentProvider = currentDocumentProvider
        self.defaultRoomTitle = defaultRoomTitle
        self.onDismiss = onDismiss

        let resolvedTab: Tab
        if let initialTab {
            resolvedTab = initialTab
        } else {
            switch session.mode {
            case .browsing, .joining:
                resolvedTab = .join
            case .idle, .hosting, .connected:
                resolvedTab = .share
            }
        }
        _selectedTab = State(initialValue: resolvedTab)
        _roomTitle = State(initialValue: defaultRoomTitle)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerRow

            if case let .connected(connectedTitle, hostName) = session.mode {
                connectedGuestContent(roomTitle: connectedTitle, hostName: hostName)
            } else if session.mode.isHosting {
                shareTabContent
            } else {
                Picker("Collaboration Mode", selection: $selectedTab) {
                    ForEach(Tab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                switch selectedTab {
                case .share:
                    shareTabContent
                case .join:
                    JoinNearbyWhiteboardContent(session: session)
                }
            }
        }
        .padding(16)
        .frame(width: 340, alignment: .topLeading)
        .background(StudioTheme.windowCanvas)
        .onChange(of: selectedTab) { _, newTab in
            if newTab == .share {
                session.stopDiscoveryIfNeeded()
            }
        }
        .onChange(of: session.mode) { _, newMode in
            if case .hosting = newMode {
                selectedTab = .share
            }
        }
        .onDisappear {
            copyFeedbackTask?.cancel()
            session.stopDiscoveryIfNeeded()
        }
    }

    private var headerRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "person.2.wave.2")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(StudioTheme.cobalt)

            Text("Live Whiteboard")
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(1)

            Spacer(minLength: 6)

            statusPill
        }
    }

    @ViewBuilder
    private var statusPill: some View {
        switch session.mode {
        case .idle:
            StudioStatusPill("Offline", icon: "circle", tint: .secondary)
        case .hosting:
            StudioStatusPill("Sharing", icon: "dot.radiowaves.left.and.right", tint: StudioTheme.emerald)
        case .browsing:
            StudioStatusPill("Searching", icon: "wifi", tint: StudioTheme.cobalt)
        case .joining:
            StudioStatusPill("Joining…", icon: "lock.shield", tint: StudioTheme.amber)
        case .connected:
            StudioStatusPill("Connected", icon: "checkmark", tint: StudioTheme.cobalt)
        }
    }

    @ViewBuilder
    private var shareTabContent: some View {
        if case let .hosting(activeTitle, pin) = session.mode {
            hostingContent(roomTitle: activeTitle, pin: pin)
        } else {
            idleShareContent
        }
    }

    private var idleShareContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Edit this whiteboard in real time with nearby Macs over LAN Wi-Fi or Peer-to-Peer Wi-Fi (AWDL), protected by a 4-digit PIN.")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            TransportCapabilityBadge()

            VStack(alignment: .leading, spacing: 5) {
                Text("Room Title")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)

                TextField("Studio Whiteboard", text: $roomTitle)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12.5))
            }

            if let error = session.lastError {
                CollaborationErrorBanner(message: error)
            }

            Button {
                session.startHosting(
                    document: currentDocumentProvider(),
                    roomTitle: roomTitle
                )
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Start Sharing")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 2)
            }
            .buttonStyle(.borderedProminent)
            .tint(StudioTheme.cobalt)
            .controlSize(.large)
        }
    }

    private func hostingContent(roomTitle: String, pin: WhiteboardSessionPIN) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(roomTitle)
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)
                        Text("4-Digit Session PIN")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(StudioTheme.emerald)
                }

                PINKeycapRow(digits: pin.digits)

                HStack(spacing: 8) {
                    Button {
                        copyPINToPasteboard(pin)
                    } label: {
                        Label(
                            copiedPINFeedback ? "Copied" : "Copy PIN",
                            systemImage: copiedPINFeedback ? "checkmark" : "doc.on.doc"
                        )
                        .font(.system(size: 11.5, weight: .medium))
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        session.regeneratePIN()
                    } label: {
                        Label("New PIN", systemImage: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .medium))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(12)
            .background(
                StudioTheme.controlSurface,
                in: RoundedRectangle(cornerRadius: StudioTheme.cardCornerRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: StudioTheme.cardCornerRadius, style: .continuous)
                    .strokeBorder(StudioTheme.hairline, lineWidth: 0.75)
            )

            TransportCapabilityBadge()

            if let notice = session.statusNotice {
                CollaborationNoticeBanner(message: notice)
            }

            PeerListCard(
                peers: session.connectedPeers,
                localPeerID: session.localPeerID,
                emptyHint: "Share this 4-digit PIN with nearby Macs to join."
            )

            SubtleDestructiveButton(title: "Stop Sharing", symbol: "stop.circle") {
                session.stopSession()
            }
        }
    }

    private func connectedGuestContent(roomTitle: String, hostName: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: "rectangle.and.pencil.and.ellipsis")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(StudioTheme.cobalt)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(roomTitle)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        Text("Hosted by \(hostName)")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                }
                TransportCapabilityBadge()
            }
            .padding(12)
            .background(
                StudioTheme.controlSurface,
                in: RoundedRectangle(cornerRadius: StudioTheme.cardCornerRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: StudioTheme.cardCornerRadius, style: .continuous)
                    .strokeBorder(StudioTheme.hairline, lineWidth: 0.75)
            )

            PeerListCard(
                peers: session.connectedPeers,
                localPeerID: session.localPeerID,
                emptyHint: "Connected to host session."
            )

            SubtleDestructiveButton(title: "Leave Session", symbol: "rectangle.portrait.and.arrow.right") {
                session.stopSession()
                onDismiss?()
            }
        }
    }

    private func copyPINToPasteboard(_ pin: WhiteboardSessionPIN) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(pin.digits, forType: .string)

        copyFeedbackTask?.cancel()
        withAnimation(.easeOut(duration: 0.14)) {
            copiedPINFeedback = true
        }
        copyFeedbackTask = Task {
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.16)) {
                copiedPINFeedback = false
            }
        }
    }
}

public struct JoinWhiteboardSheetView: View {
    @ObservedObject public var session: WhiteboardCollaborationSession
    public let onDismiss: () -> Void

    public init(
        session: WhiteboardCollaborationSession,
        onDismiss: @escaping () -> Void
    ) {
        self.session = session
        self.onDismiss = onDismiss
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(nsImage: StudioTheme.appIconImage())
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 40, height: 40)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Join Nearby Whiteboard")
                        .font(.system(size: 15.5, weight: .semibold))
                    Text("Real-time collaborative editing over LAN & Peer-to-Peer Wi-Fi")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 4)
            }

            if case let .connected(roomTitle, hostName) = session.mode {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        StudioStatusPill("Connected", icon: "checkmark", tint: StudioTheme.emerald)
                        Text(roomTitle)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                    }
                    Text("Editing live with \(hostName).")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    StudioTheme.controlSurface,
                    in: RoundedRectangle(cornerRadius: StudioTheme.cardCornerRadius, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: StudioTheme.cardCornerRadius, style: .continuous)
                        .strokeBorder(StudioTheme.hairline, lineWidth: 0.75)
                )
            } else if case let .hosting(roomTitle, pin) = session.mode {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        StudioStatusPill("Hosting", icon: "dot.radiowaves.left.and.right", tint: StudioTheme.emerald)
                        Text(roomTitle)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                    }
                    Text("You are currently hosting PIN \(pin.spacedDisplay). Stop hosting before joining another nearby whiteboard.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    SubtleDestructiveButton(title: "Stop Hosting & Search Nearby", symbol: "stop.circle") {
                        session.stopSession()
                        session.startBrowsing()
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    StudioTheme.controlSurface,
                    in: RoundedRectangle(cornerRadius: StudioTheme.cardCornerRadius, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: StudioTheme.cardCornerRadius, style: .continuous)
                        .strokeBorder(StudioTheme.hairline, lineWidth: 0.75)
                )
            } else {
                JoinNearbyWhiteboardContent(session: session)
            }

            HStack {
                Spacer()
                Button(session.mode.isConnected ? "Done" : "Cancel") {
                    session.stopDiscoveryIfNeeded()
                    onDismiss()
                }
                .buttonStyle(.bordered)
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(18)
        .frame(width: 376, alignment: .topLeading)
        .background(StudioTheme.windowCanvas)
        .onExitCommand {
            session.stopDiscoveryIfNeeded()
            onDismiss()
        }
    }
}

private struct JoinNearbyWhiteboardContent: View {
    @ObservedObject var session: WhiteboardCollaborationSession

    @State private var selectedRoomID: String?
    @State private var pinInput: String = ""
    @State private var isPINFocused: Bool = false

    private var selectedRoom: DiscoveredWhiteboardRoom? {
        guard let selectedRoomID else { return nil }
        return session.discoveredRooms.first { $0.id == selectedRoomID }
    }

    private var validatedPIN: WhiteboardSessionPIN? {
        WhiteboardSessionPIN(rawValue: pinInput)
    }

    private var isJoining: Bool {
        if case .joining = session.mode { return true }
        return false
    }

    private var canJoin: Bool {
        selectedRoom != nil && validatedPIN != nil && !isJoining
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Nearby Whiteboards")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !session.discoveredRooms.isEmpty {
                        Text("\(session.discoveredRooms.count) found")
                            .font(.system(size: 10.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }

                if session.discoveredRooms.isEmpty {
                    emptyDiscoveryCard
                } else {
                    discoveredRoomsList
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("4-Digit PIN")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !pinInput.isEmpty {
                        Button("Clear") {
                            pinInput = ""
                            session.lastError = nil
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(StudioTheme.cobalt)
                    }
                }

                FourDigitPINInputView(
                    digits: $pinInput,
                    isFocused: $isPINFocused,
                    onSubmit: attemptJoin
                )
            }

            if let error = session.lastError {
                CollaborationErrorBanner(message: error)
            }

            TransportCapabilityBadge()

            Button(action: attemptJoin) {
                HStack(spacing: 6) {
                    if isJoining {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.8)
                        Text("Joining Whiteboard…")
                            .font(.system(size: 12.5, weight: .semibold))
                    } else {
                        Image(systemName: "arrow.right.circle.fill")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text("Join Whiteboard")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 2)
            }
            .buttonStyle(.borderedProminent)
            .tint(StudioTheme.cobalt)
            .controlSize(.large)
            .disabled(!canJoin)
        }
        .onAppear {
            if !session.mode.isActiveSession {
                session.startBrowsing()
            }
            syncDefaultRoomSelection(with: session.discoveredRooms)
        }
        .onChange(of: session.discoveredRooms) { _, updatedRooms in
            syncDefaultRoomSelection(with: updatedRooms)
        }
        .onChange(of: pinInput) { _, _ in
            if session.lastError != nil {
                session.lastError = nil
            }
        }
        .onChange(of: session.mode) { oldMode, newMode in
            if case .joining = oldMode, case .browsing = newMode, session.lastError != nil {
                pinInput = ""
                isPINFocused = true
            }
        }
    }

    private var emptyDiscoveryCard: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle()
                    .fill(StudioTheme.cobalt.opacity(0.10))
                    .frame(width: 36, height: 36)
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(StudioTheme.cobalt)
            }

            Text("Searching nearby Macs over LAN & Peer-to-Peer Wi-Fi…")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            ProgressView()
                .controlSize(.small)
                .scaleEffect(0.8)
        }
        .padding(.vertical, 18)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
        .background(
            StudioTheme.controlSurface,
            in: RoundedRectangle(cornerRadius: StudioTheme.cardCornerRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: StudioTheme.cardCornerRadius, style: .continuous)
                .strokeBorder(StudioTheme.hairline, lineWidth: 0.75)
        )
    }

    private var discoveredRoomsList: some View {
        ScrollView {
            VStack(spacing: 4) {
                ForEach(session.discoveredRooms) { room in
                    let isSelected = room.id == selectedRoomID
                    Button {
                        selectedRoomID = room.id
                        session.lastError = nil
                        isPINFocused = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "rectangle.and.pencil.and.ellipsis")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(isSelected ? StudioTheme.cobalt : .secondary)
                                .frame(width: 20)

                            VStack(alignment: .leading, spacing: 1.5) {
                                Text(room.roomTitle)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text("Hosted by \(room.hostName)")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 6)

                            Image(systemName: isSelected ? "checkmark.circle.fill" : "wifi")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(isSelected ? StudioTheme.cobalt : .secondary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: StudioTheme.controlCornerRadius, style: .continuous)
                                .fill(isSelected ? StudioTheme.cobalt.opacity(0.12) : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: StudioTheme.controlCornerRadius, style: .continuous)
                                .strokeBorder(isSelected ? StudioTheme.cobalt.opacity(0.65) : Color.clear, lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(6)
        }
        .frame(maxHeight: 136)
        .background(
            StudioTheme.controlSurface,
            in: RoundedRectangle(cornerRadius: StudioTheme.cardCornerRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: StudioTheme.cardCornerRadius, style: .continuous)
                .strokeBorder(StudioTheme.hairline, lineWidth: 0.75)
        )
    }

    private func syncDefaultRoomSelection(with rooms: [DiscoveredWhiteboardRoom]) {
        if let currentID = selectedRoomID, rooms.contains(where: { $0.id == currentID }) {
            return
        }
        selectedRoomID = rooms.first?.id
    }

    private func attemptJoin() {
        guard let room = selectedRoom, let pin = validatedPIN, !isJoining else { return }
        session.joinRoom(room, pin: pin)
    }
}

private struct PINKeycapRow: View {
    let digits: String

    private var characters: [String] {
        let chars = digits.map(String.init)
        return (0..<4).map { index in
            index < chars.count ? chars[index] : "•"
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            ForEach(0..<4, id: \.self) { index in
                Text(characters[index])
                    .font(.system(size: 28, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 56)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(StudioTheme.windowCanvas)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(StudioTheme.hairline, lineWidth: 1)
                    )
                    .shadow(color: Color.black.opacity(0.06), radius: 1, y: 1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Session PIN \(characters.joined(separator: " "))")
    }
}

private struct FourDigitPINInputView: View {
    @Binding var digits: String
    @Binding var isFocused: Bool
    let onSubmit: () -> Void

    private var slotCharacters: [String] {
        let chars = digits.map(String.init)
        return (0..<4).map { index in
            index < chars.count ? chars[index] : ""
        }
    }

    private var activeSlotIndex: Int {
        min(digits.count, 3)
    }

    var body: some View {
        ZStack {
            HStack(spacing: 10) {
                ForEach(0..<4, id: \.self) { index in
                    let char = slotCharacters[index]
                    let isHighlighted = isFocused && index == activeSlotIndex
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(StudioTheme.controlSurface)
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(
                                isHighlighted ? StudioTheme.cobalt : StudioTheme.hairline,
                                lineWidth: isHighlighted ? 1.5 : 1
                            )
                        if char.isEmpty {
                            Circle()
                                .fill(Color.secondary.opacity(0.26))
                                .frame(width: 7, height: 7)
                        } else {
                            Text(char)
                                .font(.system(size: 24, weight: .bold, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(.primary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                }
            }

            PINKeyCaptureRepresentable(
                digits: $digits,
                isFocused: $isFocused,
                onSubmit: onSubmit
            )
            .frame(maxWidth: .infinity)
            .frame(height: 50)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Enter 4-digit session PIN")
        .accessibilityValue(digits.isEmpty ? "Empty" : digits.map(String.init).joined(separator: " "))
    }

    fileprivate static func filterDigits(_ raw: String) -> String {
        var result: [Unicode.Scalar] = []
        result.reserveCapacity(4)
        for scalar in raw.unicodeScalars where scalar.value >= 0x30 && scalar.value <= 0x39 {
            result.append(scalar)
            if result.count == 4 { break }
        }
        var view = String.UnicodeScalarView()
        view.append(contentsOf: result)
        return String(view)
    }
}

private struct PINKeyCaptureRepresentable: NSViewRepresentable {
    @Binding var digits: String
    @Binding var isFocused: Bool
    let onSubmit: () -> Void

    func makeNSView(context: Context) -> PINKeyCaptureNSView {
        let view = PINKeyCaptureNSView()
        view.onDigitsChanged = { updated in
            digits = updated
        }
        view.onFocusChanged = { focused in
            if isFocused != focused {
                isFocused = focused
            }
        }
        view.onSubmit = onSubmit
        view.currentDigits = digits
        return view
    }

    func updateNSView(_ nsView: PINKeyCaptureNSView, context: Context) {
        nsView.currentDigits = digits
        nsView.onDigitsChanged = { updated in
            digits = updated
        }
        nsView.onFocusChanged = { focused in
            if isFocused != focused {
                isFocused = focused
            }
        }
        nsView.onSubmit = onSubmit
        if isFocused, let window = nsView.window, window.firstResponder !== nsView {
            DispatchQueue.main.async { [weak window, weak nsView] in
                guard let window, let nsView, window.firstResponder !== nsView else { return }
                window.makeFirstResponder(nsView)
            }
        }
    }
}

private final class PINKeyCaptureNSView: NSView {
    var currentDigits: String = ""
    var onDigitsChanged: ((String) -> Void)?
    var onFocusChanged: ((Bool) -> Void)?
    var onSubmit: (() -> Void)?

    override var acceptsFirstResponder: Bool { true }

    @objc func paste(_ sender: Any?) {
        if let pasted = NSPasteboard.general.string(forType: .string) {
            let filtered = FourDigitPINInputView.filterDigits(pasted)
            currentDigits = filtered
            onDigitsChanged?(filtered)
        }
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            onFocusChanged?(true)
        }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            onFocusChanged?(false)
        }
        return resigned
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
    }

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command),
           event.charactersIgnoringModifiers?.lowercased() == "v" {
            if let pasted = NSPasteboard.general.string(forType: .string) {
                let filtered = FourDigitPINInputView.filterDigits(pasted)
                currentDigits = filtered
                onDigitsChanged?(filtered)
            }
            return
        }

        switch event.keyCode {
        case 51, 117:
            if !currentDigits.isEmpty {
                currentDigits.removeLast()
                onDigitsChanged?(currentDigits)
            }
        case 36, 76:
            onSubmit?()
        default:
            guard !event.modifierFlags.contains(.command),
                  !event.modifierFlags.contains(.control),
                  let chars = event.characters,
                  !chars.isEmpty,
                  chars.unicodeScalars.allSatisfy({ $0.value >= 0x30 && $0.value <= 0x39 }) else {
                super.keyDown(with: event)
                return
            }
            let appended = FourDigitPINInputView.filterDigits(currentDigits + chars)
            if appended != currentDigits {
                currentDigits = appended
                onDigitsChanged?(appended)
            }
        }
    }
}

private struct TransportCapabilityBadge: View {
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "wifi")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(StudioTheme.cobalt)
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(StudioTheme.emerald)
            Text("Local Network & Peer-to-Peer Wi-Fi")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            StudioTheme.controlSurface.opacity(0.75),
            in: RoundedRectangle(cornerRadius: StudioTheme.controlCornerRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: StudioTheme.controlCornerRadius, style: .continuous)
                .strokeBorder(StudioTheme.hairline, lineWidth: 0.5)
        )
    }
}

private struct PeerListCard: View {
    let peers: [CollaborativePeer]
    let localPeerID: UUID
    let emptyHint: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Connected Peers (\(peers.count))")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 6) {
                ForEach(peers) { peer in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(peerColor(hex: peer.accentHex))
                            .frame(width: 8.5, height: 8.5)
                            .overlay(
                                Circle()
                                    .strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5)
                            )

                        Text(peerLabel(peer))
                            .font(.system(size: 12, weight: peer.id == localPeerID ? .semibold : .regular))
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        if peer.role == .host {
                            Text("Host")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Color.primary.opacity(0.06), in: Capsule())
                        }
                    }
                }

                if peers.count <= 1 {
                    Text(emptyHint)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                StudioTheme.controlSurface,
                in: RoundedRectangle(cornerRadius: StudioTheme.cardCornerRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: StudioTheme.cardCornerRadius, style: .continuous)
                    .strokeBorder(StudioTheme.hairline, lineWidth: 0.75)
            )
        }
    }

    private func peerLabel(_ peer: CollaborativePeer) -> String {
        if peer.id == localPeerID {
            return peer.role == .host ? "You (Host)" : "You"
        }
        return peer.displayName
    }

    private func peerColor(hex: String) -> Color {
        if let managed = ManagedColor(hex: hex) {
            return StudioTheme.color(from: managed)
        }
        return StudioTheme.cobalt
    }
}

private struct CollaborationErrorBanner: View {
    let message: String
    @Environment(\.colorScheme) private var colorScheme

    private var foreground: Color {
        colorScheme == .light
            ? Color(red: 0.725, green: 0.110, blue: 0.110)
            : StudioTheme.crimson
    }

    var body: some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(foreground)
                .padding(.top, 1)

            Text(message)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(foreground)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            StudioTheme.crimson.opacity(colorScheme == .light ? 0.11 : 0.16),
            in: RoundedRectangle(cornerRadius: StudioTheme.controlCornerRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: StudioTheme.controlCornerRadius, style: .continuous)
                .strokeBorder(StudioTheme.crimson.opacity(0.32), lineWidth: 0.75)
        )
    }
}

private struct CollaborationNoticeBanner: View {
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(StudioTheme.amber)
                .padding(.top, 1)

            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            StudioTheme.amber.opacity(0.11),
            in: RoundedRectangle(cornerRadius: StudioTheme.controlCornerRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: StudioTheme.controlCornerRadius, style: .continuous)
                .strokeBorder(StudioTheme.amber.opacity(0.28), lineWidth: 0.75)
        )
    }
}

private struct SubtleDestructiveButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    private var ink: Color {
        colorScheme == .light
            ? Color(red: 0.725, green: 0.110, blue: 0.110)
            : StudioTheme.crimson
    }

    var body: some View {
        Button(role: .destructive, action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: StudioTheme.controlCornerRadius, style: .continuous)
                    .fill(StudioTheme.crimson.opacity(isHovered ? 0.16 : 0.10))
            )
            .overlay(
                RoundedRectangle(cornerRadius: StudioTheme.controlCornerRadius, style: .continuous)
                    .strokeBorder(StudioTheme.crimson.opacity(isHovered ? 0.42 : 0.25), lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
    }
}
