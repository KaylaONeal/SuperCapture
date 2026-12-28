import Combine
import Foundation
import MultipeerConnectivity
import SuperCaptureCore

public enum WhiteboardCollaborationMode: Equatable, Sendable {
    case idle
    case hosting(roomTitle: String, pin: WhiteboardSessionPIN)
    case browsing
    case joining(roomTitle: String, hostName: String)
    case connected(roomTitle: String, hostName: String)

    public var isHosting: Bool {
        if case .hosting = self { return true }
        return false
    }

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    public var isActiveSession: Bool {
        switch self {
        case .hosting, .connected:
            return true
        case .idle, .browsing, .joining:
            return false
        }
    }

    public var activeRoomTitle: String? {
        switch self {
        case let .hosting(roomTitle, _),
             let .joining(roomTitle, _),
             let .connected(roomTitle, _):
            return roomTitle
        case .idle, .browsing:
            return nil
        }
    }
}

public struct DiscoveredWhiteboardRoom: Identifiable, Hashable, Sendable {
    public let id: String
    public let roomTitle: String
    public let hostName: String
    public let peerDisplayName: String

    public init(
        id: String,
        roomTitle: String,
        hostName: String,
        peerDisplayName: String
    ) {
        self.id = id
        self.roomTitle = roomTitle
        self.hostName = hostName
        self.peerDisplayName = peerDisplayName
    }
}

@MainActor
public final class WhiteboardCollaborationSession: ObservableObject {
    @Published public private(set) var mode: WhiteboardCollaborationMode = .idle
    @Published public private(set) var remoteCursors: [UUID: CollaborativeCursorPresence] = [:]
    @Published public private(set) var connectedPeers: [CollaborativePeer] = []
    @Published public private(set) var discoveredRooms: [DiscoveredWhiteboardRoom] = []
    @Published public var lastError: String?
    @Published public private(set) var statusNotice: String?

    public let localPeerID: UUID
    public let localDisplayName: String
    public let localAccentHex: String

    public var onRemoteDocumentUpdated: ((AnnotationDocument) -> Void)?
    public var onJoinedInitialDocument: ((AnnotationDocument, String) -> Void)?
    public var onSessionEnded: ((String) -> Void)?

    private var remoteDocumentHandlerOwnerID: UUID?
    private var mcPeerID: MCPeerID?
    private var hostMCPeer: MCPeerID?
    private var session: MCSession?
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private var delegateBridge: MultipeerDelegateBridge?

    private var crdtState: CollaborativeWhiteboardState?
    private var baseMetadata: CaptureSourceMetadata = CaptureSourceMetadata(captureKind: .whiteboard)
    private var pinGate: WhiteboardPINGate?
    private var currentRoomID: String?
    private var discoveredPeerIDs: [String: MCPeerID] = [:]
    private var discoveredMetadataByRoomID: [String: WhiteboardDiscoveryMetadata] = [:]
    private var pendingGuestsByMCPeer: [MCPeerID: CollaborativePeer] = [:]
    private var remotePeerUUIDs: [MCPeerID: UUID] = [:]
    private var joinedInitialDocumentDelivered: Bool = false
    private var joinTimeoutTask: Task<Void, Never>?
    private var lastPresenceSentAt: Date = .distantPast
    #if DEBUG
    private var isAuditPreview: Bool = false
    #endif

    private let presenceThrottleInterval: TimeInterval = 1.0 / 30.0
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(
        localPeerID: UUID = UUID(),
        localDisplayName: String? = nil,
        localAccentHex: String? = nil
    ) {
        self.localPeerID = localPeerID
        self.localDisplayName = Self.resolvedDisplayName(localDisplayName)
        self.localAccentHex = localAccentHex ?? Self.defaultAccentHex(for: localPeerID)
    }

    public func startHosting(
        document: AnnotationDocument,
        roomTitle: String = "Studio Whiteboard"
    ) {
        tearDownTransport(notifyGuestsOfHostEnd: false)

        let cleanTitle = Self.sanitizedRoomTitle(roomTitle)
        let pin = WhiteboardSessionPIN.random()
        let roomID = UUID().uuidString

        baseMetadata = document.sourceMetadata
        crdtState = CollaborativeWhiteboardState(document: document, actorID: localPeerID)
        pinGate = WhiteboardPINGate(activePIN: pin)
        currentRoomID = roomID
        lastError = nil
        statusNotice = nil
        remoteCursors = [:]
        discoveredRooms = []
        connectedPeers = [
            CollaborativePeer(
                id: localPeerID,
                displayName: localDisplayName,
                accentHex: localAccentHex,
                role: .host
            )
        ]

        let peer = MCPeerID(displayName: Self.sanitizedMCPeerDisplayName(localDisplayName))
        let bridge = MultipeerDelegateBridge(owner: self)
        let mcSession = MCSession(peer: peer, securityIdentity: nil, encryptionPreference: .required)
        mcSession.delegate = bridge

        let discoveryMetadata = WhiteboardDiscoveryMetadata(
            roomID: roomID,
            roomTitle: Self.utf8Capped(cleanTitle, maxBytes: 32, fallback: "Whiteboard"),
            hostName: Self.utf8Capped(localDisplayName, maxBytes: 32, fallback: "Mac"),
            protocolVersion: WhiteboardProtocolConstants.protocolVersion
        )
        let mcAdvertiser = MCNearbyServiceAdvertiser(
            peer: peer,
            discoveryInfo: discoveryMetadata.toDiscoveryInfo(),
            serviceType: WhiteboardProtocolConstants.bonjourServiceType
        )
        mcAdvertiser.delegate = bridge

        self.mcPeerID = peer
        self.delegateBridge = bridge
        self.session = mcSession
        self.advertiser = mcAdvertiser
        self.mode = .hosting(roomTitle: cleanTitle, pin: pin)

        mcAdvertiser.startAdvertisingPeer()
    }

    public func regeneratePIN() {
        guard case let .hosting(roomTitle, currentPIN) = mode else { return }

        var nextPIN = WhiteboardSessionPIN.random()
        if nextPIN == currentPIN {
            nextPIN = WhiteboardSessionPIN.random()
        }

        if pinGate != nil {
            pinGate?.rotatePIN(to: nextPIN)
        } else {
            pinGate = WhiteboardPINGate(activePIN: nextPIN)
        }

        mode = .hosting(roomTitle: roomTitle, pin: nextPIN)
        statusNotice = "Generated a new 4-digit PIN."
    }

    public func startBrowsing() {
        #if DEBUG
        guard !isAuditPreview else { return }
        #endif
        if case .browsing = mode, browser != nil {
            return
        }
        guard !mode.isActiveSession else { return }

        if case .joining = mode {
            return
        }

        tearDownTransport(notifyGuestsOfHostEnd: false)

        let peer = MCPeerID(displayName: Self.sanitizedMCPeerDisplayName(localDisplayName))
        let bridge = MultipeerDelegateBridge(owner: self)
        let mcBrowser = MCNearbyServiceBrowser(
            peer: peer,
            serviceType: WhiteboardProtocolConstants.bonjourServiceType
        )
        mcBrowser.delegate = bridge

        self.mcPeerID = peer
        self.delegateBridge = bridge
        self.browser = mcBrowser
        self.lastError = nil
        self.statusNotice = nil
        self.mode = .browsing

        mcBrowser.startBrowsingForPeers()
    }

    public func setRemoteDocumentHandler(ownerID: UUID, handler: @escaping (AnnotationDocument) -> Void) {
        remoteDocumentHandlerOwnerID = ownerID
        onRemoteDocumentUpdated = handler
    }

    public func clearRemoteDocumentHandler(ownerID: UUID) {
        guard remoteDocumentHandlerOwnerID == ownerID else { return }
        remoteDocumentHandlerOwnerID = nil
        onRemoteDocumentUpdated = nil
    }

    public func stopDiscoveryIfNeeded() {
        switch mode {
        case .browsing, .joining:
            stopSession()
        case .idle, .hosting, .connected:
            break
        }
    }

    public func joinRoom(_ room: DiscoveredWhiteboardRoom, pin: WhiteboardSessionPIN) {
        #if DEBUG
        guard !isAuditPreview else { return }
        #endif
        guard let targetPeer = discoveredPeerIDs[room.id],
              let browser,
              let mcPeerID,
              let bridge = delegateBridge else {
            lastError = "Selected whiteboard is no longer available nearby."
            return
        }

        joinTimeoutTask?.cancel()
        session?.delegate = nil
        session?.disconnect()

        let guestSession = MCSession(peer: mcPeerID, securityIdentity: nil, encryptionPreference: .required)
        guestSession.delegate = bridge
        self.session = guestSession
        self.hostMCPeer = targetPeer

        let request = WhiteboardJoinRequest(
            pin: pin,
            peerID: localPeerID,
            displayName: localDisplayName,
            accentHex: localAccentHex,
            protocolVersion: WhiteboardProtocolConstants.protocolVersion
        )

        guard let contextData = try? encoder.encode(request) else {
            lastError = "Unable to encode join request."
            return
        }

        joinedInitialDocumentDelivered = false
        crdtState = nil
        baseMetadata = CaptureSourceMetadata(captureKind: .whiteboard, windowTitle: room.roomTitle)
        lastError = nil
        statusNotice = nil
        mode = .joining(roomTitle: room.roomTitle, hostName: room.hostName)

        browser.invitePeer(targetPeer, to: guestSession, withContext: contextData, timeout: 15)

        joinTimeoutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(16))
            guard !Task.isCancelled, let self else { return }
            if case .joining = self.mode {
                self.session?.delegate = nil
                self.session?.disconnect()
                self.session = nil
                self.hostMCPeer = nil
                self.lastError = "Connection timed out. Verify the 4-digit PIN and ensure both Macs are nearby."
                self.mode = .browsing
            }
        }
    }

    public func publishLocalChange(previous: AnnotationDocument, updated: AnnotationDocument) {
        guard mode.isActiveSession else { return }

        if crdtState == nil {
            crdtState = CollaborativeWhiteboardState(document: previous, actorID: localPeerID)
            baseMetadata = previous.sourceMetadata
        }

        guard let ops = crdtState?.reconcileLocalDocumentChange(
            previous: previous,
            updated: updated,
            actorID: localPeerID
        ), !ops.isEmpty else {
            return
        }

        sendMessage(.operations(ops), mode: .reliable)
    }

    public func publishCursorPresence(
        point: DisplayPoint?,
        tool: AnnotationToolKind,
        isDrawing: Bool
    ) {
        guard mode.isActiveSession,
              let session,
              !session.connectedPeers.isEmpty else {
            return
        }

        if point != nil {
            let now = Date()
            guard now.timeIntervalSince(lastPresenceSentAt) >= presenceThrottleInterval else {
                return
            }
            lastPresenceSentAt = now
        }

        let presence = CollaborativeCursorPresence(
            peerID: localPeerID,
            displayName: localDisplayName,
            accentHex: localAccentHex,
            point: point,
            activeTool: tool,
            isDrawing: isDrawing
        )
        sendMessage(.presence(presence), mode: .unreliable)
    }

    public func stopSession() {
        let shouldNotifyGuests = mode.isHosting
        let activeSession = session
        if shouldNotifyGuests, let activeSession, !activeSession.connectedPeers.isEmpty {
            sendMessage(
                .sessionEnded(reason: "Host ended the shared whiteboard."),
                mode: .reliable
            )
            advertiser?.stopAdvertisingPeer()
            advertiser?.delegate = nil
            advertiser = nil
            session?.delegate = nil
            session = nil
            tearDownTransport(notifyGuestsOfHostEnd: false)
            lastError = nil
            statusNotice = nil
            mode = .idle
            Task {
                try? await Task.sleep(for: .milliseconds(80))
                activeSession.disconnect()
            }
            return
        }
        tearDownTransport(notifyGuestsOfHostEnd: false)
        lastError = nil
        statusNotice = nil
        mode = .idle
    }

    private func tearDownTransport(notifyGuestsOfHostEnd: Bool) {
        joinTimeoutTask?.cancel()
        joinTimeoutTask = nil

        if notifyGuestsOfHostEnd {
            sendMessage(
                .sessionEnded(reason: "Host ended the shared whiteboard."),
                mode: .reliable
            )
        }

        advertiser?.stopAdvertisingPeer()
        advertiser?.delegate = nil
        advertiser = nil

        browser?.stopBrowsingForPeers()
        browser?.delegate = nil
        browser = nil

        session?.delegate = nil
        session?.disconnect()
        session = nil

        delegateBridge = nil
        mcPeerID = nil
        hostMCPeer = nil

        crdtState = nil
        pinGate = nil
        currentRoomID = nil
        discoveredPeerIDs.removeAll()
        discoveredMetadataByRoomID.removeAll()
        pendingGuestsByMCPeer.removeAll()
        remotePeerUUIDs.removeAll()
        remoteCursors.removeAll()
        connectedPeers.removeAll()
        discoveredRooms.removeAll()
        joinedInitialDocumentDelivered = false
    }

    private func sendMessage(
        _ message: CollaborativeWhiteboardMessage,
        to peers: [MCPeerID]? = nil,
        mode sendMode: MCSessionSendDataMode
    ) {
        guard let session else { return }
        let recipients: [MCPeerID]
        if let peers {
            recipients = peers
        } else if mode.isHosting {
            recipients = session.connectedPeers
        } else if let hostMCPeer, session.connectedPeers.contains(hostMCPeer) {
            recipients = [hostMCPeer]
        } else {
            recipients = []
        }
        guard !recipients.isEmpty else { return }

        let envelope = CollaborativeWhiteboardEnvelope(
            schemaVersion: WhiteboardProtocolConstants.protocolVersion,
            senderID: localPeerID,
            message: message
        )
        guard let data = try? encoder.encode(envelope) else { return }
        try? session.send(data, toPeers: recipients, with: sendMode)
    }

    private func relayEnvelope(
        _ envelope: CollaborativeWhiteboardEnvelope,
        excluding senderPeer: MCPeerID,
        mode sendMode: MCSessionSendDataMode
    ) {
        guard mode.isHosting, let session else { return }
        let otherPeers = session.connectedPeers.filter { $0 != senderPeer }
        guard !otherPeers.isEmpty else { return }
        guard let data = try? encoder.encode(envelope) else { return }
        try? session.send(data, toPeers: otherPeers, with: sendMode)
    }

    fileprivate func handleIncomingInvitation(
        from peer: MCPeerID,
        context: Data?,
        in incomingAdvertiser: MCNearbyServiceAdvertiser,
        invitationHandler: (Bool, MCSession?) -> Void
    ) {
        guard incomingAdvertiser === self.advertiser,
              case .hosting = mode,
              let session,
              var gate = pinGate else {
            invitationHandler(false, nil)
            return
        }

        guard let context,
              let request = try? decoder.decode(WhiteboardJoinRequest.self, from: context),
              request.protocolVersion == WhiteboardProtocolConstants.protocolVersion else {
            statusNotice = "Rejected incompatible join request."
            invitationHandler(false, nil)
            return
        }

        let peerKey = peer.displayName
        let verification = gate.verify(pin: request.pin, fromPeerKey: peerKey)
        pinGate = gate

        switch verification {
        case .accepted:
            let guestName = Self.resolvedDisplayName(request.displayName)
            let guestPeer = CollaborativePeer(
                id: request.peerID,
                displayName: guestName,
                accentHex: request.accentHex,
                role: .guest
            )
            pendingGuestsByMCPeer[peer] = guestPeer
            remotePeerUUIDs[peer] = request.peerID
            statusNotice = nil
            invitationHandler(true, session)

        case .invalidPIN:
            statusNotice = "Rejected invalid PIN attempt."
            invitationHandler(false, nil)

        case let .lockedOut(retryAfterSeconds):
            statusNotice = "Blocked repeated PIN attempts (\(retryAfterSeconds)s cooldown)."
            invitationHandler(false, nil)
        }
    }

    fileprivate func handlePeerStateChange(_ peer: MCPeerID, state: MCSessionState, in incomingSession: MCSession) {
        guard incomingSession === self.session else { return }
        switch mode {
        case .hosting:
            handleHostPeerStateChange(peer, state: state)

        case let .joining(roomTitle, hostName):
            guard hostMCPeer == nil || peer == hostMCPeer else { return }
            switch state {
            case .connected:
                hostMCPeer = peer
                joinTimeoutTask?.cancel()
                joinTimeoutTask = nil
                browser?.stopBrowsingForPeers()
                mode = .connected(roomTitle: roomTitle, hostName: hostName)
                lastError = nil

            case .notConnected:
                joinTimeoutTask?.cancel()
                joinTimeoutTask = nil
                session?.delegate = nil
                session?.disconnect()
                session = nil
                hostMCPeer = nil
                lastError = "Incorrect 4-digit PIN or host declined the request."
                mode = .browsing

            case .connecting:
                break

            @unknown default:
                break
            }

        case .connected:
            if state == .notConnected {
                if peer == hostMCPeer {
                    let reason = "Disconnected from host whiteboard."
                    tearDownTransport(notifyGuestsOfHostEnd: false)
                    lastError = reason
                    mode = .idle
                    onSessionEnded?(reason)
                } else if let removedID = remotePeerUUIDs.removeValue(forKey: peer) {
                    connectedPeers.removeAll { $0.id == removedID }
                    remoteCursors.removeValue(forKey: removedID)
                }
            }

        case .idle, .browsing:
            break
        }
    }

    private func handleHostPeerStateChange(_ peer: MCPeerID, state: MCSessionState) {
        switch state {
        case .connected:
            let guest = pendingGuestsByMCPeer.removeValue(forKey: peer)
                ?? CollaborativePeer(
                    id: remotePeerUUIDs[peer] ?? UUID(),
                    displayName: peer.displayName,
                    accentHex: Self.defaultAccentHex(for: remotePeerUUIDs[peer] ?? UUID()),
                    role: .guest
                )
            remotePeerUUIDs[peer] = guest.id
            if !connectedPeers.contains(where: { $0.id == guest.id }) {
                connectedPeers.append(guest)
            }
            if let snapshot = crdtState?.snapshot {
                sendMessage(.snapshot(snapshot), to: [peer], mode: .reliable)
            }
            sendMessage(.peerList(connectedPeers), mode: .reliable)

        case .notConnected:
            pendingGuestsByMCPeer.removeValue(forKey: peer)
            if let removedID = remotePeerUUIDs.removeValue(forKey: peer) {
                connectedPeers.removeAll { $0.id == removedID }
                remoteCursors.removeValue(forKey: removedID)
                sendMessage(.peerList(connectedPeers), mode: .reliable)
            }

        case .connecting:
            break

        @unknown default:
            break
        }
    }

    fileprivate func handleReceivedData(_ data: Data, from peer: MCPeerID, in incomingSession: MCSession) {
        guard incomingSession === self.session else { return }
        guard let envelope = try? decoder.decode(CollaborativeWhiteboardEnvelope.self, from: data),
              envelope.schemaVersion == WhiteboardProtocolConstants.protocolVersion,
              envelope.senderID != localPeerID else {
            return
        }

        if mode.isHosting {
            if let expectedID = remotePeerUUIDs[peer], expectedID != envelope.senderID {
                return
            }
        } else if let hostMCPeer, peer != hostMCPeer {
            return
        }

        switch envelope.message {
        case let .snapshot(snapshot):
            guard !mode.isHosting else { return }
            if crdtState == nil {
                crdtState = CollaborativeWhiteboardState(snapshot: snapshot)
            } else {
                crdtState?.merge(snapshot: snapshot)
            }
            guard let materialized = crdtState?.materializeDocument(baseMetadata: baseMetadata) else {
                return
            }
            if case let .connected(roomTitle, _) = mode, !joinedInitialDocumentDelivered {
                joinedInitialDocumentDelivered = true
                onJoinedInitialDocument?(materialized, roomTitle)
            } else {
                onRemoteDocumentUpdated?(materialized)
            }

        case let .operations(operations):
            guard crdtState != nil, !operations.isEmpty else { return }
            var changed = false
            for operation in operations {
                if crdtState?.apply(operation) == true {
                    changed = true
                }
            }
            if changed, let materialized = crdtState?.materializeDocument(baseMetadata: baseMetadata) {
                onRemoteDocumentUpdated?(materialized)
            }
            relayEnvelope(envelope, excluding: peer, mode: .reliable)

        case let .presence(cursor):
            if mode.isHosting, cursor.peerID != envelope.senderID {
                return
            }
            if cursor.point == nil {
                remoteCursors.removeValue(forKey: cursor.peerID)
            } else {
                remoteCursors[cursor.peerID] = cursor
            }
            relayEnvelope(envelope, excluding: peer, mode: .unreliable)

        case let .peerList(peers):
            if !mode.isHosting {
                connectedPeers = peers
                let activeIDs = Set(peers.map(\.id))
                remoteCursors = remoteCursors.filter { activeIDs.contains($0.key) }
            }

        case let .sessionEnded(reason):
            if !mode.isHosting {
                tearDownTransport(notifyGuestsOfHostEnd: false)
                statusNotice = reason
                mode = .idle
                onSessionEnded?(reason)
            }
        }
    }

    fileprivate func handleFoundPeer(_ peer: MCPeerID, discoveryInfo: [String: String]?, in incomingBrowser: MCNearbyServiceBrowser) {
        guard incomingBrowser === self.browser, peer != mcPeerID else { return }
        guard let metadata = WhiteboardDiscoveryMetadata(discoveryInfo: discoveryInfo),
              metadata.protocolVersion == WhiteboardProtocolConstants.protocolVersion else {
            return
        }

        discoveredPeerIDs[metadata.roomID] = peer
        discoveredMetadataByRoomID[metadata.roomID] = metadata
        rebuildDiscoveredRooms()
    }

    fileprivate func handleLostPeer(_ peer: MCPeerID, in incomingBrowser: MCNearbyServiceBrowser) {
        guard incomingBrowser === self.browser else { return }
        let staleRoomIDs = discoveredPeerIDs.compactMap { roomID, storedPeer in
            storedPeer == peer ? roomID : nil
        }
        guard !staleRoomIDs.isEmpty else { return }

        for roomID in staleRoomIDs {
            discoveredPeerIDs.removeValue(forKey: roomID)
            discoveredMetadataByRoomID.removeValue(forKey: roomID)
        }
        rebuildDiscoveredRooms()
    }

    fileprivate func handleAdvertisingError(_ error: any Error, in incomingAdvertiser: MCNearbyServiceAdvertiser) {
        guard incomingAdvertiser === self.advertiser else { return }
        tearDownTransport(notifyGuestsOfHostEnd: false)
        lastError = "Unable to start whiteboard sharing: \(error.localizedDescription)"
        mode = .idle
    }

    fileprivate func handleBrowsingError(_ error: any Error, in incomingBrowser: MCNearbyServiceBrowser) {
        guard incomingBrowser === self.browser else { return }
        lastError = "Unable to discover nearby whiteboards: \(error.localizedDescription)"
    }

    private func rebuildDiscoveredRooms() {
        discoveredRooms = discoveredMetadataByRoomID.values
            .compactMap { meta in
                guard let peer = discoveredPeerIDs[meta.roomID] else { return nil }
                return DiscoveredWhiteboardRoom(
                    id: meta.roomID,
                    roomTitle: meta.roomTitle,
                    hostName: meta.hostName,
                    peerDisplayName: peer.displayName
                )
            }
            .sorted { lhs, rhs in
                if lhs.roomTitle != rhs.roomTitle {
                    return lhs.roomTitle.localizedCaseInsensitiveCompare(rhs.roomTitle) == .orderedAscending
                }
                if lhs.hostName != rhs.hostName {
                    return lhs.hostName.localizedCaseInsensitiveCompare(rhs.hostName) == .orderedAscending
                }
                return lhs.id < rhs.id
            }
    }

    private static func resolvedDisplayName(_ override: String?) -> String {
        if let override {
            let trimmed = override.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        if gethostname(&buffer, buffer.count) == 0 {
            let rawHost = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                .replacingOccurrences(of: ".local", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !rawHost.isEmpty {
                return rawHost
            }
        }
        let fullUser = NSFullUserName().trimmingCharacters(in: .whitespacesAndNewlines)
        return fullUser.isEmpty ? "Mac Studio" : fullUser
    }

    private static func sanitizedRoomTitle(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Studio Whiteboard" : String(trimmed.prefix(64))
    }

    private static func sanitizedMCPeerDisplayName(_ raw: String) -> String {
        utf8Capped(raw, maxBytes: 63, fallback: "SuperCapture")
    }

    private static func utf8Capped(_ raw: String, maxBytes: Int, fallback: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate = trimmed.isEmpty ? fallback : trimmed
        if candidate.utf8.count <= maxBytes {
            return candidate
        }
        var result = ""
        for char in candidate {
            let next = result + String(char)
            if next.utf8.count > maxBytes {
                break
            }
            result = next
        }
        return result.isEmpty ? fallback : result
    }

    private static func defaultAccentHex(for peerID: UUID) -> String {
        let palette = [
            "#2E7CF6",
            "#10B981",
            "#F59E0B",
            "#EF4444",
            "#8B5CF6",
            "#EC4899",
            "#06B6D4",
            "#F97316"
        ]
        let hashByte = Int(peerID.uuid.0) ^ Int(peerID.uuid.15)
        return palette[abs(hashByte) % palette.count]
    }
}

private struct MultipeerInvitationReply: @unchecked Sendable {
    let respond: (Bool, MCSession?) -> Void
}

private final class MultipeerDelegateBridge: NSObject,
    MCSessionDelegate,
    MCNearbyServiceAdvertiserDelegate,
    MCNearbyServiceBrowserDelegate
{
    private weak var owner: WhiteboardCollaborationSession?

    init(owner: WhiteboardCollaborationSession) {
        self.owner = owner
        super.init()
    }

    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        nonisolated(unsafe) let capturedSession = session
        nonisolated(unsafe) let peer = peerID
        let rawState = state.rawValue
        DispatchQueue.main.async { [weak owner] in
            MainActor.assumeIsolated {
                guard let owner, let parsedState = MCSessionState(rawValue: rawState) else { return }
                owner.handlePeerStateChange(peer, state: parsedState, in: capturedSession)
            }
        }
    }

    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        nonisolated(unsafe) let capturedSession = session
        nonisolated(unsafe) let peer = peerID
        DispatchQueue.main.async { [weak owner] in
            MainActor.assumeIsolated {
                owner?.handleReceivedData(data, from: peer, in: capturedSession)
            }
        }
    }

    func session(
        _ session: MCSession,
        didReceive stream: InputStream,
        withName streamName: String,
        fromPeer peerID: MCPeerID
    ) {}

    func session(
        _ session: MCSession,
        didStartReceivingResourceWithName resourceName: String,
        fromPeer peerID: MCPeerID,
        with progress: Progress
    ) {}

    func session(
        _ session: MCSession,
        didFinishReceivingResourceWithName resourceName: String,
        fromPeer peerID: MCPeerID,
        at localURL: URL?,
        withError error: (any Error)?
    ) {}

    func advertiser(
        _ advertiser: MCNearbyServiceAdvertiser,
        didReceiveInvitationFromPeer peerID: MCPeerID,
        withContext context: Data?,
        invitationHandler: @escaping (Bool, MCSession?) -> Void
    ) {
        nonisolated(unsafe) let capturedAdvertiser = advertiser
        nonisolated(unsafe) let peer = peerID
        let reply = MultipeerInvitationReply(respond: invitationHandler)
        DispatchQueue.main.async { [weak owner] in
            MainActor.assumeIsolated {
                guard let owner else {
                    reply.respond(false, nil)
                    return
                }
                owner.handleIncomingInvitation(
                    from: peer,
                    context: context,
                    in: capturedAdvertiser,
                    invitationHandler: reply.respond
                )
            }
        }
    }

    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: any Error) {
        nonisolated(unsafe) let capturedAdvertiser = advertiser
        DispatchQueue.main.async { [weak owner] in
            MainActor.assumeIsolated {
                owner?.handleAdvertisingError(error, in: capturedAdvertiser)
            }
        }
    }

    func browser(
        _ browser: MCNearbyServiceBrowser,
        foundPeer peerID: MCPeerID,
        withDiscoveryInfo info: [String: String]?
    ) {
        nonisolated(unsafe) let capturedBrowser = browser
        nonisolated(unsafe) let peer = peerID
        DispatchQueue.main.async { [weak owner] in
            MainActor.assumeIsolated {
                owner?.handleFoundPeer(peer, discoveryInfo: info, in: capturedBrowser)
            }
        }
    }

    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        nonisolated(unsafe) let capturedBrowser = browser
        nonisolated(unsafe) let peer = peerID
        DispatchQueue.main.async { [weak owner] in
            MainActor.assumeIsolated {
                owner?.handleLostPeer(peer, in: capturedBrowser)
            }
        }
    }

    func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: any Error) {
        nonisolated(unsafe) let capturedBrowser = browser
        DispatchQueue.main.async { [weak owner] in
            MainActor.assumeIsolated {
                owner?.handleBrowsingError(error, in: capturedBrowser)
            }
        }
    }
}

#if DEBUG
public extension WhiteboardCollaborationSession {
    static func makeAuditPreviewHostingSession(
        document: AnnotationDocument,
        pin: WhiteboardSessionPIN = WhiteboardSessionPIN(rawValue: "4829")!
    ) -> WhiteboardCollaborationSession {
        let hostID = UUID(uuidString: "10000000-0000-0000-0000-000000000001")!
        let guestOneID = UUID(uuidString: "20000000-0000-0000-0000-000000000002")!
        let guestTwoID = UUID(uuidString: "30000000-0000-0000-0000-000000000003")!

        let preview = WhiteboardCollaborationSession(
            localPeerID: hostID,
            localDisplayName: "Studio MacBook Pro",
            localAccentHex: "#2E7CF6"
        )
        preview.isAuditPreview = true
        preview.baseMetadata = document.sourceMetadata
        preview.crdtState = CollaborativeWhiteboardState(document: document, actorID: hostID)
        preview.pinGate = WhiteboardPINGate(activePIN: pin)
        preview.mode = .hosting(roomTitle: "Design Review Whiteboard", pin: pin)
        preview.connectedPeers = [
            CollaborativePeer(id: hostID, displayName: "Studio MacBook Pro", accentHex: "#2E7CF6", role: .host),
            CollaborativePeer(id: guestOneID, displayName: "Maya's MacBook Air", accentHex: "#10B981", role: .guest),
            CollaborativePeer(id: guestTwoID, displayName: "Alex's Mac Studio", accentHex: "#F59E0B", role: .guest)
        ]
        preview.remoteCursors = [
            guestOneID: CollaborativeCursorPresence(
                peerID: guestOneID,
                displayName: "Maya",
                accentHex: "#10B981",
                point: DisplayPoint(x: 420, y: 260),
                activeTool: .arrow,
                isDrawing: true
            ),
            guestTwoID: CollaborativeCursorPresence(
                peerID: guestTwoID,
                displayName: "Alex",
                accentHex: "#F59E0B",
                point: DisplayPoint(x: 540, y: 330),
                activeTool: .text,
                isDrawing: false
            )
        ]
        return preview
    }

    static func makeAuditPreviewBrowsingSession() -> WhiteboardCollaborationSession {
        let preview = WhiteboardCollaborationSession(
            localPeerID: UUID(uuidString: "40000000-0000-0000-0000-000000000004")!,
            localDisplayName: "Studio Mac mini",
            localAccentHex: "#10B981"
        )
        preview.isAuditPreview = true
        preview.mode = .browsing
        preview.discoveredRooms = [
            DiscoveredWhiteboardRoom(
                id: "audit-room-1",
                roomTitle: "Design Review Whiteboard",
                hostName: "Maya's MacBook Pro",
                peerDisplayName: "Maya's MacBook Pro"
            ),
            DiscoveredWhiteboardRoom(
                id: "audit-room-2",
                roomTitle: "Architecture Sprint",
                hostName: "Alex's Mac Studio",
                peerDisplayName: "Alex's Mac Studio"
            )
        ]
        return preview
    }
}
#endif
