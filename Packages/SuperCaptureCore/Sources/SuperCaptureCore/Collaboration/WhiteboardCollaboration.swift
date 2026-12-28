import Foundation

public struct WhiteboardSessionPIN: Codable, Hashable, Sendable, CustomStringConvertible {
    public let digits: String

    public init?(rawValue: String) {
        guard rawValue.utf8.count <= 32 else { return nil }
        var filteredScalars: [Unicode.Scalar] = []
        filteredScalars.reserveCapacity(4)

        for scalar in rawValue.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) || scalar == "-" {
                continue
            }
            guard scalar.value >= 0x30 && scalar.value <= 0x39 else {
                return nil
            }
            filteredScalars.append(scalar)
        }

        guard filteredScalars.count == 4 else {
            return nil
        }

        var view = String.UnicodeScalarView()
        view.append(contentsOf: filteredScalars)
        self.digits = String(view)
    }

    private enum CodingKeys: String, CodingKey {
        case digits
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let raw = try container.decode(String.self, forKey: .digits)
        guard let validated = WhiteboardSessionPIN(rawValue: raw) else {
            throw DecodingError.dataCorruptedError(
                forKey: .digits,
                in: container,
                debugDescription: "WhiteboardSessionPIN must contain exactly 4 ASCII digits."
            )
        }
        self = validated
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(digits, forKey: .digits)
    }

    public static func random() -> WhiteboardSessionPIN {
        var rng = SystemRandomNumberGenerator()
        return random(using: &rng)
    }

    public static func random<G: RandomNumberGenerator>(using generator: inout G) -> WhiteboardSessionPIN {
        let value = Int.random(in: 0...9999, using: &generator)
        let formatted = String(format: "%04d", value)
        return WhiteboardSessionPIN(uncheckedFourDigits: formatted)
    }

    private init(uncheckedFourDigits: String) {
        self.digits = uncheckedFourDigits
    }

    public var spacedDisplay: String {
        digits.map(String.init).joined(separator: " ")
    }

    public var description: String {
        digits
    }

    internal func constantTimeMatches(_ other: WhiteboardSessionPIN) -> Bool {
        let lhs = Array(digits.utf8)
        let rhs = Array(other.digits.utf8)
        guard lhs.count == rhs.count else { return false }
        var diff: UInt8 = 0
        for index in lhs.indices {
            diff |= lhs[index] ^ rhs[index]
        }
        return diff == 0
    }
}

public enum PINVerificationResult: Equatable, Sendable {
    case accepted
    case invalidPIN(remainingAttempts: Int)
    case lockedOut(retryAfterSeconds: Int)
}

public struct WhiteboardPINGate: Sendable {
    private struct PeerAttemptState: Sendable {
        var failedAttempts: Int = 0
        var lockedUntil: Date? = nil
    }

    public private(set) var activePIN: WhiteboardSessionPIN
    public let maxFailedAttempts: Int
    public let maxGlobalFailedAttempts: Int
    public let lockoutDuration: TimeInterval
    private var attemptsByPeer: [String: PeerAttemptState] = [:]
    private var globalFailedAttempts: Int = 0
    private var globalLockedUntil: Date? = nil
    private static let maxTrackedPeers = 256

    public init(
        activePIN: WhiteboardSessionPIN,
        maxFailedAttempts: Int = 5,
        lockoutDuration: TimeInterval = 60,
        maxGlobalFailedAttempts: Int = 15
    ) {
        self.activePIN = activePIN
        self.maxFailedAttempts = max(1, maxFailedAttempts)
        self.lockoutDuration = max(1, lockoutDuration)
        self.maxGlobalFailedAttempts = max(self.maxFailedAttempts, maxGlobalFailedAttempts)
    }

    public mutating func verify(
        pin rawPIN: String,
        fromPeerKey peerKey: String,
        now: Date = Date()
    ) -> PINVerificationResult {
        if let globalUntil = globalLockedUntil {
            if now < globalUntil {
                let retryAfter = max(1, Int(ceil(globalUntil.timeIntervalSince(now))))
                return .lockedOut(retryAfterSeconds: retryAfter)
            }
            globalLockedUntil = nil
            globalFailedAttempts = 0
        }

        pruneExpiredPeers(now: now)
        var state = attemptsByPeer[peerKey] ?? PeerAttemptState()

        if let lockedUntil = state.lockedUntil {
            if now < lockedUntil {
                let retryAfter = max(1, Int(ceil(lockedUntil.timeIntervalSince(now))))
                return .lockedOut(retryAfterSeconds: retryAfter)
            }
            state = PeerAttemptState()
        }

        if let candidate = WhiteboardSessionPIN(rawValue: rawPIN),
           activePIN.constantTimeMatches(candidate) {
            attemptsByPeer.removeValue(forKey: peerKey)
            return .accepted
        }

        state.failedAttempts += 1
        globalFailedAttempts += 1
        if globalFailedAttempts >= maxGlobalFailedAttempts {
            globalLockedUntil = now.addingTimeInterval(lockoutDuration)
            state.lockedUntil = globalLockedUntil
            attemptsByPeer[peerKey] = state
            let retryAfter = max(1, Int(ceil(lockoutDuration)))
            return .lockedOut(retryAfterSeconds: retryAfter)
        }
        if state.failedAttempts >= maxFailedAttempts {
            state.lockedUntil = now.addingTimeInterval(lockoutDuration)
            attemptsByPeer[peerKey] = state
            let retryAfter = max(1, Int(ceil(lockoutDuration)))
            return .lockedOut(retryAfterSeconds: retryAfter)
        }

        attemptsByPeer[peerKey] = state
        return .invalidPIN(remainingAttempts: maxFailedAttempts - state.failedAttempts)
    }

    public mutating func rotatePIN(to newPIN: WhiteboardSessionPIN) {
        activePIN = newPIN
        attemptsByPeer.removeAll()
        globalFailedAttempts = 0
        globalLockedUntil = nil
    }

    private mutating func pruneExpiredPeers(now: Date) {
        guard attemptsByPeer.count >= Self.maxTrackedPeers else { return }
        attemptsByPeer = attemptsByPeer.filter { _, value in
            if let until = value.lockedUntil {
                return now < until
            }
            return true
        }
        while attemptsByPeer.count >= Self.maxTrackedPeers, let key = attemptsByPeer.keys.first {
            attemptsByPeer.removeValue(forKey: key)
        }
    }
}

public enum WhiteboardProtocolConstants {
    public static let bonjourServiceType = "scboard"
    public static let protocolVersion = 1
}

public struct WhiteboardDiscoveryMetadata: Codable, Hashable, Sendable {
    public let roomID: String
    public let roomTitle: String
    public let hostName: String
    public let protocolVersion: Int

    public init(
        roomID: String,
        roomTitle: String,
        hostName: String,
        protocolVersion: Int = WhiteboardProtocolConstants.protocolVersion
    ) {
        self.roomID = roomID
        self.roomTitle = roomTitle
        self.hostName = hostName
        self.protocolVersion = protocolVersion
    }

    public func toDiscoveryInfo() -> [String: String] {
        [
            "rid": roomID,
            "title": roomTitle,
            "host": hostName,
            "ver": String(protocolVersion)
        ]
    }

    public init?(discoveryInfo: [String: String]?) {
        guard let info = discoveryInfo,
              let roomID = info["rid"], !roomID.isEmpty,
              let roomTitle = info["title"], !roomTitle.isEmpty,
              let hostName = info["host"], !hostName.isEmpty,
              let rawVersion = info["ver"],
              let protocolVersion = Int(rawVersion),
              protocolVersion > 0 else {
            return nil
        }

        self.roomID = roomID
        self.roomTitle = roomTitle
        self.hostName = hostName
        self.protocolVersion = protocolVersion
    }
}

public struct WhiteboardJoinRequest: Codable, Hashable, Sendable {
    public let pin: String
    public let peerID: UUID
    public let displayName: String
    public let accentHex: String
    public let protocolVersion: Int

    public init(
        pin: String,
        peerID: UUID,
        displayName: String,
        accentHex: String,
        protocolVersion: Int = WhiteboardProtocolConstants.protocolVersion
    ) {
        self.pin = pin
        self.peerID = peerID
        self.displayName = displayName
        self.accentHex = accentHex
        self.protocolVersion = protocolVersion
    }

    public init(
        pin: WhiteboardSessionPIN,
        peerID: UUID,
        displayName: String,
        accentHex: String,
        protocolVersion: Int = WhiteboardProtocolConstants.protocolVersion
    ) {
        self.init(
            pin: pin.digits,
            peerID: peerID,
            displayName: displayName,
            accentHex: accentHex,
            protocolVersion: protocolVersion
        )
    }
}

public struct LamportTimestamp: Codable, Hashable, Comparable, Sendable {
    public let clock: UInt64
    public let actorID: UUID

    public init(clock: UInt64, actorID: UUID) {
        self.clock = clock
        self.actorID = actorID
    }

    public static func < (lhs: LamportTimestamp, rhs: LamportTimestamp) -> Bool {
        if lhs.clock != rhs.clock {
            return lhs.clock < rhs.clock
        }
        return lhs.actorID.uuidString < rhs.actorID.uuidString
    }
}

public enum CollaborativePeerRole: String, Codable, Hashable, Sendable {
    case host
    case guest
}

public struct CollaborativePeer: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public var displayName: String
    public var accentHex: String
    public var role: CollaborativePeerRole

    public init(
        id: UUID,
        displayName: String,
        accentHex: String,
        role: CollaborativePeerRole
    ) {
        self.id = id
        self.displayName = displayName
        self.accentHex = accentHex
        self.role = role
    }
}

public struct CollaborativeCursorPresence: Codable, Hashable, Sendable {
    public let peerID: UUID
    public let displayName: String
    public let accentHex: String
    public let point: DisplayPoint?
    public let activeTool: AnnotationToolKind
    public let isDrawing: Bool

    public init(
        peerID: UUID,
        displayName: String,
        accentHex: String,
        point: DisplayPoint?,
        activeTool: AnnotationToolKind,
        isDrawing: Bool
    ) {
        self.peerID = peerID
        self.displayName = displayName
        self.accentHex = accentHex
        self.point = point
        self.activeTool = activeTool
        self.isDrawing = isDrawing
    }
}

public enum CollaborativeWhiteboardOperation: Codable, Hashable, Sendable {
    case upsertNode(node: AnnotationNode, timestamp: LamportTimestamp)
    case deleteNode(nodeID: UUID, timestamp: LamportTimestamp)
    case updatePresentation(presentation: CanvasPresentation, timestamp: LamportTimestamp)

    public var timestamp: LamportTimestamp {
        switch self {
        case let .upsertNode(_, timestamp),
             let .deleteNode(_, timestamp),
             let .updatePresentation(_, timestamp):
            return timestamp
        }
    }
}

public struct CollaborativeNodeRegister: Codable, Hashable, Sendable {
    public var node: AnnotationNode?
    public var timestamp: LamportTimestamp

    public init(node: AnnotationNode?, timestamp: LamportTimestamp) {
        self.node = node
        self.timestamp = timestamp
    }
}

public struct CollaborativeWhiteboardSnapshot: Codable, Hashable, Sendable {
    public let documentID: UUID
    public let logicalSize: DisplaySize
    public let scaleFactor: ScaleFactor
    public let colorGamut: ColorGamut
    public let presentation: CanvasPresentation
    public let presentationTimestamp: LamportTimestamp
    public let registers: [UUID: CollaborativeNodeRegister]
    public let clock: UInt64

    public init(
        documentID: UUID,
        logicalSize: DisplaySize,
        scaleFactor: ScaleFactor,
        colorGamut: ColorGamut,
        presentation: CanvasPresentation,
        presentationTimestamp: LamportTimestamp,
        registers: [UUID: CollaborativeNodeRegister],
        clock: UInt64
    ) {
        self.documentID = documentID
        self.logicalSize = logicalSize
        self.scaleFactor = scaleFactor
        self.colorGamut = colorGamut
        self.presentation = presentation
        self.presentationTimestamp = presentationTimestamp
        self.registers = registers
        self.clock = clock
    }
}

public enum CollaborativeWhiteboardMessage: Codable, Hashable, Sendable {
    case snapshot(CollaborativeWhiteboardSnapshot)
    case operations([CollaborativeWhiteboardOperation])
    case presence(CollaborativeCursorPresence)
    case peerList([CollaborativePeer])
    case sessionEnded(reason: String)
}

public struct CollaborativeWhiteboardEnvelope: Codable, Hashable, Sendable {
    public let schemaVersion: Int
    public let senderID: UUID
    public let message: CollaborativeWhiteboardMessage

    public init(
        schemaVersion: Int = WhiteboardProtocolConstants.protocolVersion,
        senderID: UUID,
        message: CollaborativeWhiteboardMessage
    ) {
        self.schemaVersion = schemaVersion
        self.senderID = senderID
        self.message = message
    }
}

public struct CollaborativeWhiteboardState: Codable, Hashable, Sendable {
    public static let maxAcceptedClock: UInt64 = UInt64.max - 1_000_000

    public let documentID: UUID
    public var logicalSize: DisplaySize
    public var scaleFactor: ScaleFactor
    public var colorGamut: ColorGamut
    public private(set) var presentation: CanvasPresentation
    public private(set) var presentationTimestamp: LamportTimestamp
    public private(set) var registers: [UUID: CollaborativeNodeRegister]
    public private(set) var clock: UInt64

    public init(document: AnnotationDocument, actorID: UUID) {
        let initialTimestamp = LamportTimestamp(clock: 1, actorID: actorID)
        self.documentID = document.id
        self.logicalSize = document.logicalSize
        self.scaleFactor = document.scaleFactor
        self.colorGamut = document.colorGamut
        self.presentation = document.presentation
        self.presentationTimestamp = initialTimestamp
        var initialRegisters: [UUID: CollaborativeNodeRegister] = [:]
        initialRegisters.reserveCapacity(document.nodes.count)
        for node in document.nodes {
            initialRegisters[node.id] = CollaborativeNodeRegister(node: node, timestamp: initialTimestamp)
        }
        self.registers = initialRegisters
        self.clock = 1
    }

    public init(snapshot: CollaborativeWhiteboardSnapshot) {
        self.documentID = snapshot.documentID
        self.logicalSize = snapshot.logicalSize
        self.scaleFactor = snapshot.scaleFactor
        self.colorGamut = snapshot.colorGamut
        self.presentation = snapshot.presentation
        let safePresClock = min(snapshot.presentationTimestamp.clock, Self.maxAcceptedClock)
        self.presentationTimestamp = LamportTimestamp(clock: safePresClock, actorID: snapshot.presentationTimestamp.actorID)
        var sanitizedRegisters: [UUID: CollaborativeNodeRegister] = [:]
        sanitizedRegisters.reserveCapacity(snapshot.registers.count)
        var maxClock = min(max(snapshot.clock, safePresClock), Self.maxAcceptedClock)
        for (id, register) in snapshot.registers {
            guard register.timestamp.clock <= Self.maxAcceptedClock else { continue }
            sanitizedRegisters[id] = register
            maxClock = max(maxClock, register.timestamp.clock)
        }
        self.registers = sanitizedRegisters
        self.clock = maxClock
    }

    public var snapshot: CollaborativeWhiteboardSnapshot {
        CollaborativeWhiteboardSnapshot(
            documentID: documentID,
            logicalSize: logicalSize,
            scaleFactor: scaleFactor,
            colorGamut: colorGamut,
            presentation: presentation,
            presentationTimestamp: presentationTimestamp,
            registers: registers,
            clock: clock
        )
    }

    public mutating func nextTimestamp(actorID: UUID) -> LamportTimestamp {
        if clock < UInt64.max {
            clock += 1
        }
        return LamportTimestamp(clock: clock, actorID: actorID)
    }

    @discardableResult
    public mutating func apply(_ operation: CollaborativeWhiteboardOperation) -> Bool {
        guard operation.timestamp.clock <= Self.maxAcceptedClock else {
            return false
        }
        clock = max(clock, operation.timestamp.clock)

        switch operation {
        case let .upsertNode(node, timestamp):
            if let existing = registers[node.id], existing.timestamp >= timestamp {
                return false
            }
            registers[node.id] = CollaborativeNodeRegister(node: node, timestamp: timestamp)
            return true

        case let .deleteNode(nodeID, timestamp):
            if let existing = registers[nodeID], existing.timestamp >= timestamp {
                return false
            }
            registers[nodeID] = CollaborativeNodeRegister(node: nil, timestamp: timestamp)
            return true

        case let .updatePresentation(newPresentation, timestamp):
            if presentationTimestamp >= timestamp {
                return false
            }
            presentation = newPresentation
            presentationTimestamp = timestamp
            return true
        }
    }

    @discardableResult
    public mutating func merge(snapshot: CollaborativeWhiteboardSnapshot) -> Bool {
        guard snapshot.documentID == documentID else {
            return false
        }
        var changed = false
        if snapshot.clock <= Self.maxAcceptedClock {
            clock = max(clock, snapshot.clock)
        }

        if snapshot.presentationTimestamp.clock <= Self.maxAcceptedClock {
            clock = max(clock, snapshot.presentationTimestamp.clock)
            if snapshot.presentationTimestamp > presentationTimestamp {
                presentation = snapshot.presentation
                presentationTimestamp = snapshot.presentationTimestamp
                changed = true
            }
        }

        for (nodeID, incoming) in snapshot.registers {
            guard incoming.timestamp.clock <= Self.maxAcceptedClock else { continue }
            clock = max(clock, incoming.timestamp.clock)
            if let existing = registers[nodeID], existing.timestamp >= incoming.timestamp {
                continue
            }
            registers[nodeID] = incoming
            changed = true
        }

        return changed
    }

    public mutating func reconcileLocalDocumentChange(
        previous: AnnotationDocument,
        updated: AnnotationDocument,
        actorID: UUID
    ) -> [CollaborativeWhiteboardOperation] {
        var operations: [CollaborativeWhiteboardOperation] = []

        let previousByID = Dictionary(
            previous.nodes.map { ($0.id, $0) },
            uniquingKeysWith: { _, latest in latest }
        )
        let updatedByID = Dictionary(
            updated.nodes.map { ($0.id, $0) },
            uniquingKeysWith: { _, latest in latest }
        )

        var seenUpserts: Set<UUID> = []
        for node in updated.nodes {
            guard seenUpserts.insert(node.id).inserted else { continue }
            if previousByID[node.id] != node {
                let operation = CollaborativeWhiteboardOperation.upsertNode(
                    node: node,
                    timestamp: nextTimestamp(actorID: actorID)
                )
                apply(operation)
                operations.append(operation)
            }
        }

        var seenDeletes: Set<UUID> = []
        for prevNode in previous.nodes {
            guard seenDeletes.insert(prevNode.id).inserted else { continue }
            if updatedByID[prevNode.id] == nil {
                let operation = CollaborativeWhiteboardOperation.deleteNode(
                    nodeID: prevNode.id,
                    timestamp: nextTimestamp(actorID: actorID)
                )
                apply(operation)
                operations.append(operation)
            }
        }

        if previous.presentation != updated.presentation {
            let operation = CollaborativeWhiteboardOperation.updatePresentation(
                presentation: updated.presentation,
                timestamp: nextTimestamp(actorID: actorID)
            )
            apply(operation)
            operations.append(operation)
        }

        return operations
    }

    public func materializeDocument(baseMetadata: CaptureSourceMetadata) -> AnnotationDocument {
        let liveNodes = registers.values
            .compactMap(\.node)
            .sorted { lhs, rhs in
                if lhs.zIndex != rhs.zIndex {
                    return lhs.zIndex < rhs.zIndex
                }
                return lhs.id.uuidString < rhs.id.uuidString
            }

        return AnnotationDocument(
            id: documentID,
            logicalSize: logicalSize,
            scaleFactor: scaleFactor,
            colorGamut: colorGamut,
            sourceMetadata: baseMetadata,
            nodes: liveNodes,
            presentation: presentation
        )
    }
}
