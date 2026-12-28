import Foundation
import Testing
@testable import SuperCaptureCore

@Suite("Whiteboard Live Collaboration")
struct WhiteboardCollaborationTests {
    private func makeBaseMetadata() -> CaptureSourceMetadata {
        CaptureSourceMetadata(
            captureKind: .whiteboard,
            windowTitle: "Studio Whiteboard",
            sourceRect: PointRect(x: 0, y: 0, width: 1280, height: 800),
            capturedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
    }

    private func makeWhiteboardDocument(
        id: UUID = UUID(),
        nodes: [AnnotationNode] = [],
        presentation: CanvasPresentation = CanvasPresentation(whiteboardMode: .opaque(.studioAlabaster))
    ) -> AnnotationDocument {
        AnnotationDocument(
            id: id,
            logicalSize: DisplaySize(width: 1280, height: 800),
            scaleFactor: .retina2x,
            colorGamut: .displayP3,
            sourceMetadata: makeBaseMetadata(),
            nodes: nodes,
            presentation: presentation
        )
    }

    private func makeRectNode(
        id: UUID = UUID(),
        x: Double,
        y: Double,
        width: Double = 140,
        height: Double = 80,
        zIndex: Int = 0,
        color: ManagedColor = .studioCobalt
    ) -> AnnotationNode {
        AnnotationNode(
            id: id,
            zIndex: zIndex,
            geometry: .rectangle(
                rect: PointRect(x: x, y: y, width: width, height: height),
                cornerRadius: 8,
                style: StrokeStyleSpec(color: color, sizeIndex: 2),
                fillColor: nil
            )
        )
    }

    // MARK: - 4-Digit PIN Validation & Generation

    @Test("WhiteboardSessionPIN validates 4 ASCII digits, trims whitespace/dashes, and rejects malformed inputs")
    func sessionPINValidation() throws {
        let plain = try #require(WhiteboardSessionPIN(rawValue: "0482"))
        #expect(plain.digits == "0482")
        #expect(plain.spacedDisplay == "0 4 8 2")
        #expect(plain.description == "0482")

        let spacedAndDashed = try #require(WhiteboardSessionPIN(rawValue: " 4-8 2-9 \n"))
        #expect(spacedAndDashed.digits == "4829")
        #expect(spacedAndDashed.spacedDisplay == "4 8 2 9")

        #expect(WhiteboardSessionPIN(rawValue: "") == nil)
        #expect(WhiteboardSessionPIN(rawValue: "123") == nil)
        #expect(WhiteboardSessionPIN(rawValue: "12345") == nil)
        #expect(WhiteboardSessionPIN(rawValue: "12a4") == nil)
        #expect(WhiteboardSessionPIN(rawValue: "12.4") == nil)
        #expect(WhiteboardSessionPIN(rawValue: "٠١٢٣") == nil)

        for _ in 0..<50 {
            let generated = WhiteboardSessionPIN.random()
            #expect(generated.digits.count == 4)
            #expect(WhiteboardSessionPIN(rawValue: generated.digits) == generated)
        }

        let invalidJSON = Data(#"{"digits":"99x1"}"#.utf8)
        #expect(throws: DecodingError.self) {
            _ = try JSONDecoder().decode(WhiteboardSessionPIN.self, from: invalidJSON)
        }
    }

    // MARK: - PIN Verification & Brute-Force Rate Limit Gate

    @Test("WhiteboardPINGate accepts valid PIN, locks out after 5 wrong attempts, unlocks after cooldown, and resets on PIN rotation")
    func pinGateLockoutAndRotation() throws {
        let initialPIN = try #require(WhiteboardSessionPIN(rawValue: "4829"))
        let rotatedPIN = try #require(WhiteboardSessionPIN(rawValue: "9104"))
        var gate = WhiteboardPINGate(activePIN: initialPIN, maxFailedAttempts: 5, lockoutDuration: 60)

        let t0 = Date(timeIntervalSince1970: 10_000)

        #expect(gate.verify(pin: "4 8 2 9", fromPeerKey: "peer-good", now: t0) == .accepted)

        #expect(gate.verify(pin: "0001", fromPeerKey: "peer-attacker", now: t0) == .invalidPIN(remainingAttempts: 4))
        #expect(gate.verify(pin: "0002", fromPeerKey: "peer-attacker", now: t0.addingTimeInterval(1)) == .invalidPIN(remainingAttempts: 3))
        #expect(gate.verify(pin: "0003", fromPeerKey: "peer-attacker", now: t0.addingTimeInterval(2)) == .invalidPIN(remainingAttempts: 2))
        #expect(gate.verify(pin: "0004", fromPeerKey: "peer-attacker", now: t0.addingTimeInterval(3)) == .invalidPIN(remainingAttempts: 1))
        #expect(gate.verify(pin: "0005", fromPeerKey: "peer-attacker", now: t0.addingTimeInterval(4)) == .lockedOut(retryAfterSeconds: 60))

        // 6th attempt with the CORRECT PIN during lockout must still be rejected
        #expect(gate.verify(pin: "4829", fromPeerKey: "peer-attacker", now: t0.addingTimeInterval(24)) == .lockedOut(retryAfterSeconds: 40))

        // Other peers are unaffected by peer-attacker's lockout
        #expect(gate.verify(pin: "4829", fromPeerKey: "peer-bystander", now: t0.addingTimeInterval(24)) == .accepted)

        // After the 60-second lockout expires (at t0 + 4 + 60 = t0 + 64), valid PIN succeeds
        #expect(gate.verify(pin: "4829", fromPeerKey: "peer-attacker", now: t0.addingTimeInterval(64)) == .accepted)

        // Lock out peer-attacker again, then rotate PIN
        for attempt in 0..<5 {
            _ = gate.verify(pin: "1111", fromPeerKey: "peer-attacker", now: t0.addingTimeInterval(100 + Double(attempt)))
        }
        #expect(gate.verify(pin: "4829", fromPeerKey: "peer-attacker", now: t0.addingTimeInterval(110)) == .lockedOut(retryAfterSeconds: 54))

        gate.rotatePIN(to: rotatedPIN)

        // Old PIN is rejected (with fresh full attempt budget, not locked out)
        #expect(gate.verify(pin: "4829", fromPeerKey: "peer-attacker", now: t0.addingTimeInterval(111)) == .invalidPIN(remainingAttempts: 4))
        // New PIN is accepted immediately
        #expect(gate.verify(pin: "9104", fromPeerKey: "peer-attacker", now: t0.addingTimeInterval(112)) == .accepted)
    }

    // MARK: - Discovery Metadata Boundary Security

    @Test("WhiteboardDiscoveryMetadata round-trips cleanly and never exposes any PIN key")
    func discoveryMetadataRoundTripAndSecurityInvariant() throws {
        let metadata = WhiteboardDiscoveryMetadata(
            roomID: "room-42",
            roomTitle: "Design Critique",
            hostName: "Maya's MacBook Pro",
            protocolVersion: WhiteboardProtocolConstants.protocolVersion
        )
        let info = metadata.toDiscoveryInfo()

        for key in info.keys {
            #expect(!key.lowercased().contains("pin"))
        }
        #expect(info["pin"] == nil)

        let decoded = try #require(WhiteboardDiscoveryMetadata(discoveryInfo: info))
        #expect(decoded == metadata)

        #expect(WhiteboardDiscoveryMetadata(discoveryInfo: nil) == nil)
        #expect(WhiteboardDiscoveryMetadata(discoveryInfo: ["rid": "r1", "title": "Board"]) == nil)
        #expect(WhiteboardDiscoveryMetadata(discoveryInfo: ["rid": "r1", "title": "Board", "host": "Host", "ver": "0"]) == nil)
    }

    // MARK: - CRDT Multi-Peer Convergence

    @Test("Two peers concurrently adding different nodes converge identically under opposite delivery order")
    func concurrentAddsConvergeRegardlessOfOrder() {
        let actorA = UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!
        let actorB = UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!
        let baseDoc = makeWhiteboardDocument()
        let metadata = makeBaseMetadata()

        var stateA = CollaborativeWhiteboardState(document: baseDoc, actorID: actorA)
        var stateB = CollaborativeWhiteboardState(snapshot: stateA.snapshot)

        let nodeFromA = makeRectNode(x: 40, y: 50, zIndex: 1, color: .studioCobalt)
        let nodeFromB = makeRectNode(x: 320, y: 180, zIndex: 1, color: .studioEmerald)

        let opA = CollaborativeWhiteboardOperation.upsertNode(node: nodeFromA, timestamp: stateA.nextTimestamp(actorID: actorA))
        let opB = CollaborativeWhiteboardOperation.upsertNode(node: nodeFromB, timestamp: stateB.nextTimestamp(actorID: actorB))

        // Peer A applies A then B; Peer B applies B then A
        let aAppliedA = stateA.apply(opA)
        let aAppliedB = stateA.apply(opB)
        #expect(aAppliedA)
        #expect(aAppliedB)

        let bAppliedB = stateB.apply(opB)
        let bAppliedA = stateB.apply(opA)
        #expect(bAppliedB)
        #expect(bAppliedA)

        let docA = stateA.materializeDocument(baseMetadata: metadata)
        let docB = stateB.materializeDocument(baseMetadata: metadata)

        #expect(docA == docB)
        #expect(docA.nodes.count == 2)
        #expect(Set(docA.nodes.map(\.id)) == Set([nodeFromA.id, nodeFromB.id]))
    }

    @Test("Two peers concurrently editing the same node converge deterministically with higher (clock, actorID) winning")
    func concurrentEditsToSameNodeConvergeDeterministically() {
        let lowActor = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let highActor = UUID(uuidString: "FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF")!
        let sharedNodeID = UUID()
        let initialNode = makeRectNode(id: sharedNodeID, x: 100, y: 100, color: .studioSlate)
        let baseDoc = makeWhiteboardDocument(nodes: [initialNode])
        let metadata = makeBaseMetadata()

        var peerLow = CollaborativeWhiteboardState(document: baseDoc, actorID: lowActor)
        var peerHigh = CollaborativeWhiteboardState(snapshot: peerLow.snapshot)

        let editedByLow = makeRectNode(id: sharedNodeID, x: 200, y: 120, color: .studioAmber)
        let editedByHigh = makeRectNode(id: sharedNodeID, x: 450, y: 310, color: .studioCrimson)

        // Both advance clock from 1 -> 2, creating a tie on clock broken by actorID.uuidString
        let opLow = CollaborativeWhiteboardOperation.upsertNode(node: editedByLow, timestamp: peerLow.nextTimestamp(actorID: lowActor))
        let opHigh = CollaborativeWhiteboardOperation.upsertNode(node: editedByHigh, timestamp: peerHigh.nextTimestamp(actorID: highActor))

        #expect(opLow.timestamp < opHigh.timestamp)

        // Delivery order 1: low then high
        let lowAppliedLow = peerLow.apply(opLow)
        let lowAppliedHigh = peerLow.apply(opHigh)
        #expect(lowAppliedLow)
        #expect(lowAppliedHigh)

        // Delivery order 2: high then low (low must be ignored)
        let highAppliedHigh = peerHigh.apply(opHigh)
        let highAppliedLow = peerHigh.apply(opLow)
        #expect(highAppliedHigh)
        #expect(!highAppliedLow)

        let docLow = peerLow.materializeDocument(baseMetadata: metadata)
        let docHigh = peerHigh.materializeDocument(baseMetadata: metadata)

        #expect(docLow == docHigh)
        #expect(docLow.nodes == [editedByHigh])
    }

    @Test("Delete beats stale update, and a newer upsert restores a tombstoned node cleanly")
    func deleteTombstoneVersusStaleUpdateAndUndoRestore() {
        let actorA = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        let actorB = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
        let nodeID = UUID()
        let original = makeRectNode(id: nodeID, x: 20, y: 20)
        let metadata = makeBaseMetadata()

        var state = CollaborativeWhiteboardState(document: makeWhiteboardDocument(nodes: [original]), actorID: actorA)

        let deleteOp = CollaborativeWhiteboardOperation.deleteNode(
            nodeID: nodeID,
            timestamp: LamportTimestamp(clock: 5, actorID: actorB)
        )
        let staleUpdate = CollaborativeWhiteboardOperation.upsertNode(
            node: makeRectNode(id: nodeID, x: 99, y: 99),
            timestamp: LamportTimestamp(clock: 3, actorID: actorA)
        )

        let deleteApplied = state.apply(deleteOp)
        let staleApplied = state.apply(staleUpdate)
        #expect(deleteApplied)
        #expect(!staleApplied)
        #expect(state.materializeDocument(baseMetadata: metadata).nodes.isEmpty)

        // Newer upsert (such as Undo restoring the deleted node) beats the tombstone
        let restoredNode = makeRectNode(id: nodeID, x: 20, y: 20, color: .studioEmerald)
        let undoRestoreOp = CollaborativeWhiteboardOperation.upsertNode(
            node: restoredNode,
            timestamp: state.nextTimestamp(actorID: actorA)
        )
        #expect(undoRestoreOp.timestamp.clock == 6)
        let restoreApplied = state.apply(undoRestoreOp)
        #expect(restoreApplied)
        #expect(state.materializeDocument(baseMetadata: metadata).nodes == [restoredNode])
    }

    @Test("reconcileLocalDocumentChange keeps Peer B synchronized across add, update, delete, presentation change, undo, and redo")
    func reconcileLocalDocumentChangeSyncsPeersIncludingUndoRedo() {
        let actorA = UUID()
        let actorB = UUID()
        let metadata = makeBaseMetadata()
        let initialDoc = makeWhiteboardDocument()

        var editorA = DocumentEditor(document: initialDoc)
        var stateA = CollaborativeWhiteboardState(document: initialDoc, actorID: actorA)
        var stateB = CollaborativeWhiteboardState(snapshot: stateA.snapshot)

        func syncEdit(_ edit: (inout DocumentEditor) -> Void) {
            let before = editorA.document
            edit(&editorA)
            let after = editorA.document
            let ops = stateA.reconcileLocalDocumentChange(previous: before, updated: after, actorID: actorA)
            for op in ops {
                stateB.apply(op)
            }
            #expect(stateA.materializeDocument(baseMetadata: metadata) == stateB.materializeDocument(baseMetadata: metadata))
        }

        // 1. Add node
        let addedNode = makeRectNode(x: 60, y: 80, color: .studioCobalt)
        syncEdit { $0.addNode(addedNode) }
        #expect(stateB.materializeDocument(baseMetadata: metadata).nodes.count == 1)

        // 2. Move / update node
        syncEdit { $0.moveNodes(ids: [addedNode.id], dx: 50, dy: 25) }
        #expect(stateB.materializeDocument(baseMetadata: metadata).nodes.first?.geometry.boundingRect.origin == DisplayPoint(x: 110, y: 105))

        // 3. Presentation change
        syncEdit {
            $0.updatePresentation { presentation in
                presentation.whiteboardMode = .transparent
                presentation.cornerRadius = 16
            }
        }
        #expect(stateB.materializeDocument(baseMetadata: metadata).presentation.whiteboardMode == .transparent)
        #expect(stateB.materializeDocument(baseMetadata: metadata).presentation.cornerRadius == 16)

        // 4. Delete node
        syncEdit { $0.removeNodes(ids: [addedNode.id]) }
        #expect(stateB.materializeDocument(baseMetadata: metadata).nodes.isEmpty)

        // 5. Undo deletion -> restores node on Peer B
        syncEdit { $0.undo() }
        #expect(stateB.materializeDocument(baseMetadata: metadata).nodes.count == 1)
        #expect(stateB.materializeDocument(baseMetadata: metadata).nodes.first?.id == addedNode.id)

        // 6. Redo deletion -> deletes node again on Peer B
        syncEdit { $0.redo() }
        #expect(stateB.materializeDocument(baseMetadata: metadata).nodes.isEmpty)

        // 7. Peer B adds a new node and syncs back to Peer A
        let peerBDocBefore = stateB.materializeDocument(baseMetadata: metadata)
        var editorB = DocumentEditor(document: peerBDocBefore)
        let peerBNode = makeRectNode(x: 300, y: 240, color: .studioEmerald)
        editorB.addNode(peerBNode)
        let peerBOps = stateB.reconcileLocalDocumentChange(previous: peerBDocBefore, updated: editorB.document, actorID: actorB)
        #expect(peerBOps.count == 1)
        for op in peerBOps {
            stateA.apply(op)
        }
        #expect(stateA.materializeDocument(baseMetadata: metadata) == stateB.materializeDocument(baseMetadata: metadata))
        #expect(stateA.materializeDocument(baseMetadata: metadata).nodes.map(\.id) == [peerBNode.id])
    }

    @Test("Late joiner merge(snapshot:) converges identically including tombstones and is idempotent")
    func lateJoinerSnapshotMergeConvergesWithTombstones() {
        let hostID = UUID()
        let guestID = UUID()
        let metadata = makeBaseMetadata()

        let keepNode = makeRectNode(x: 10, y: 10, zIndex: 1, color: .studioCobalt)
        let deletedNode = makeRectNode(x: 200, y: 200, zIndex: 2, color: .studioCrimson)
        let initialDoc = makeWhiteboardDocument(nodes: [keepNode, deletedNode])

        var host = CollaborativeWhiteboardState(document: initialDoc, actorID: hostID)
        var lateGuest = CollaborativeWhiteboardState(document: initialDoc, actorID: guestID)

        // Host deletes deletedNode and updates presentation while guest was disconnected
        let hostDelete = CollaborativeWhiteboardOperation.deleteNode(
            nodeID: deletedNode.id,
            timestamp: host.nextTimestamp(actorID: hostID)
        )
        let hostPresentation = CollaborativeWhiteboardOperation.updatePresentation(
            presentation: CanvasPresentation(cornerRadius: 12, whiteboardMode: .opaque(.studioObsidian)),
            timestamp: host.nextTimestamp(actorID: hostID)
        )
        host.apply(hostDelete)
        host.apply(hostPresentation)

        let firstMergeChanged = lateGuest.merge(snapshot: host.snapshot)
        #expect(firstMergeChanged)
        #expect(lateGuest.materializeDocument(baseMetadata: metadata) == host.materializeDocument(baseMetadata: metadata))
        #expect(lateGuest.materializeDocument(baseMetadata: metadata).nodes == [keepNode])
        #expect(lateGuest.registers[deletedNode.id]?.node == nil)

        // Re-merging identical snapshot is a strict no-op (idempotent)
        let secondMergeChanged = lateGuest.merge(snapshot: host.snapshot)
        #expect(!secondMergeChanged)
    }

    @Test("CollaborativeWhiteboardEnvelope JSON encodes and decodes every message variant losslessly")
    func envelopeJSONRoundTripAllVariants() throws {
        let sender = UUID()
        let node = makeRectNode(x: 30, y: 40, zIndex: 3, color: .studioAmber)
        let doc = makeWhiteboardDocument(nodes: [node])
        let state = CollaborativeWhiteboardState(document: doc, actorID: sender)
        let ts = LamportTimestamp(clock: 7, actorID: sender)

        let envelopes: [CollaborativeWhiteboardEnvelope] = [
            CollaborativeWhiteboardEnvelope(senderID: sender, message: .snapshot(state.snapshot)),
            CollaborativeWhiteboardEnvelope(
                senderID: sender,
                message: .operations([
                    .upsertNode(node: node, timestamp: ts),
                    .deleteNode(nodeID: UUID(), timestamp: LamportTimestamp(clock: 8, actorID: sender)),
                    .updatePresentation(
                        presentation: CanvasPresentation(cornerRadius: 10, whiteboardMode: .transparent),
                        timestamp: LamportTimestamp(clock: 9, actorID: sender)
                    )
                ])
            ),
            CollaborativeWhiteboardEnvelope(
                senderID: sender,
                message: .presence(
                    CollaborativeCursorPresence(
                        peerID: sender,
                        displayName: "Maya",
                        accentHex: "#2E7CF6",
                        point: DisplayPoint(x: 420.5, y: 188.25),
                        activeTool: .pencil,
                        isDrawing: true
                    )
                )
            ),
            CollaborativeWhiteboardEnvelope(
                senderID: sender,
                message: .peerList([
                    CollaborativePeer(id: sender, displayName: "Maya", accentHex: "#2E7CF6", role: .host),
                    CollaborativePeer(id: UUID(), displayName: "Alex", accentHex: "#10B981", role: .guest)
                ])
            ),
            CollaborativeWhiteboardEnvelope(
                senderID: sender,
                message: .sessionEnded(reason: "Host ended session")
            )
        ]

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        for envelope in envelopes {
            let data = try encoder.encode(envelope)
            let restored = try decoder.decode(CollaborativeWhiteboardEnvelope.self, from: data)
            #expect(restored == envelope)
        }
    }

    @Test("Local Undo after remote peer stroke reverts only local stroke and preserves remote peer work")
    func localUndoPreservesRemotePeerStrokes() {
        let actorA = UUID()
        let actorB = UUID()
        let metadata = makeBaseMetadata()
        let initialDoc = makeWhiteboardDocument()

        var stateA = CollaborativeWhiteboardState(document: initialDoc, actorID: actorA)
        var stateB = CollaborativeWhiteboardState(document: initialDoc, actorID: actorB)
        var editorA = DocumentEditor(document: initialDoc)

        let localNodeA = makeRectNode(x: 40, y: 40, color: .studioCobalt)
        let docBeforeA = editorA.document
        editorA.addNode(localNodeA)
        for op in stateA.reconcileLocalDocumentChange(previous: docBeforeA, updated: editorA.document, actorID: actorA) {
            stateB.apply(op)
        }

        let remoteNodeB = makeRectNode(x: 240, y: 180, color: .studioEmerald)
        let docBeforeB = stateB.materializeDocument(baseMetadata: metadata)
        var editorB = DocumentEditor(document: docBeforeB)
        editorB.addNode(remoteNodeB)
        for op in stateB.reconcileLocalDocumentChange(previous: docBeforeB, updated: editorB.document, actorID: actorB) {
            stateA.apply(op)
        }

        let mergedOnA = stateA.materializeDocument(baseMetadata: metadata)
        let appliedRemote = editorA.applyRemoteDocument(mergedOnA)
        #expect(appliedRemote)
        #expect(Set(editorA.document.nodes.map(\.id)) == Set([localNodeA.id, remoteNodeB.id]))

        let docBeforeUndo = editorA.document
        let didUndo = editorA.undo()
        #expect(didUndo)
        let undoOps = stateA.reconcileLocalDocumentChange(previous: docBeforeUndo, updated: editorA.document, actorID: actorA)
        for op in undoOps {
            stateB.apply(op)
        }

        #expect(editorA.document.nodes.map(\.id) == [remoteNodeB.id])
        #expect(stateB.materializeDocument(baseMetadata: metadata).nodes.map(\.id) == [remoteNodeB.id])
    }
}
