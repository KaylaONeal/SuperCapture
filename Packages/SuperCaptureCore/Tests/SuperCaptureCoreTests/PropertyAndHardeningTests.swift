import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Testing
@testable import SuperCaptureCore

private struct SeededRNG: RandomNumberGenerator {
    var state: UInt64

    init(seed: UInt64) {
        self.state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed
    }

    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state
    }
}

@Suite("Property-Based & Hardening Invariants")
struct PropertyAndHardeningTests {
    @Test("3-peer CRDT converges identically across 120 randomized out-of-order deliveries and resists UInt64.max DoS")
    func crdtThreePeerConvergenceAndDosResistance() throws {
        var rng = SeededRNG(seed: 0xC0DE_2026)
        let actorA = UUID()
        let actorB = UUID()
        let actorC = UUID()
        let actors = [actorA, actorB, actorC]
        let baseMeta = CaptureSourceMetadata(captureKind: .whiteboard, sourceRect: PointRect(x: 0, y: 0, width: 640, height: 480))
        let seedDoc = AnnotationDocument(logicalSize: DisplaySize(width: 640, height: 480), sourceMetadata: baseMeta)

        let nodePool: [UUID] = (0..<12).map { _ in UUID() }

        for _ in 0..<40 {
            var ops: [CollaborativeWhiteboardOperation] = []
            var clocks: [UUID: UInt64] = [actorA: 1, actorB: 1, actorC: 1]
            for _ in 0..<18 {
                let actor = actors[Int(rng.next() % 3)]
                let nextClock = (clocks[actor] ?? 1) + 1 + (rng.next() % 3)
                clocks[actor] = nextClock
                let ts = LamportTimestamp(clock: nextClock, actorID: actor)
                let nodeID = nodePool[Int(rng.next() % UInt64(nodePool.count))]
                let opKind = rng.next() % 5
                if opKind == 0 {
                    ops.append(.deleteNode(nodeID: nodeID, timestamp: ts))
                } else if opKind == 1 {
                    let pres = CanvasPresentation(cornerRadius: Double(rng.next() % 24), grayscale: (rng.next() % 2) == 0)
                    ops.append(.updatePresentation(presentation: pres, timestamp: ts))
                } else {
                    let rect = PointRect(
                        x: Double(rng.next() % 400),
                        y: Double(rng.next() % 300),
                        width: 40 + Double(rng.next() % 80),
                        height: 30 + Double(rng.next() % 60)
                    )
                    let node = AnnotationNode(
                        id: nodeID,
                        zIndex: Int(rng.next() % 20),
                        geometry: .rectangle(
                            rect: rect,
                            cornerRadius: 4,
                            style: StrokeStyleSpec(color: .studioCobalt, sizeIndex: 2),
                            fillColor: nil
                        )
                    )
                    ops.append(.upsertNode(node: node, timestamp: ts))
                }
            }

            var peerA = CollaborativeWhiteboardState(document: seedDoc, actorID: actorA)
            var peerB = CollaborativeWhiteboardState(document: seedDoc, actorID: actorB)
            var peerC = CollaborativeWhiteboardState(document: seedDoc, actorID: actorC)

            for op in ops { peerA.apply(op) }
            for op in ops.reversed() { peerB.apply(op) }
            var shuffled = ops
            for i in stride(from: shuffled.count - 1, through: 1, by: -1) {
                let j = Int(rng.next() % UInt64(i + 1))
                shuffled.swapAt(i, j)
            }
            for op in shuffled { peerC.apply(op) }
            for op in ops {
                #expect(peerA.apply(op) == false)
            }

            let docA = peerA.materializeDocument(baseMetadata: baseMeta)
            let docB = peerB.materializeDocument(baseMetadata: baseMeta)
            let docC = peerC.materializeDocument(baseMetadata: baseMeta)
            #expect(docA == docB)
            #expect(docB == docC)
        }

        var guarded = CollaborativeWhiteboardState(document: seedDoc, actorID: actorA)
        let maliciousOp = CollaborativeWhiteboardOperation.deleteNode(
            nodeID: nodePool[0],
            timestamp: LamportTimestamp(clock: UInt64.max, actorID: actorB)
        )
        #expect(guarded.apply(maliciousOp) == false)
        let nextTS = guarded.nextTimestamp(actorID: actorA)
        #expect(nextTS.clock == 2)

        let foreignDoc = AnnotationDocument(logicalSize: DisplaySize(width: 640, height: 480), sourceMetadata: baseMeta)
        let foreignState = CollaborativeWhiteboardState(document: foreignDoc, actorID: actorB)
        #expect(guarded.merge(snapshot: foreignState.snapshot) == false)
    }

    @Test("WhiteboardPINGate global lockout stops spoofed-peer brute-force and rejects oversized strings")
    func pinGateGlobalBruteForceProtection() throws {
        let pin = try #require(WhiteboardSessionPIN(rawValue: "4829"))
        #expect(WhiteboardSessionPIN(rawValue: String(repeating: " ", count: 100) + "4829") == nil)

        var gate = WhiteboardPINGate(activePIN: pin, maxFailedAttempts: 5, lockoutDuration: 60, maxGlobalFailedAttempts: 12)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        for i in 0..<11 {
            let res = gate.verify(pin: "0000", fromPeerKey: "spoof-\(i)", now: t0)
            #expect(res == .invalidPIN(remainingAttempts: 4))
        }
        let twelfth = gate.verify(pin: "0000", fromPeerKey: "spoof-11", now: t0)
        #expect(twelfth == .lockedOut(retryAfterSeconds: 60))

        let blockedReal = gate.verify(pin: "4829", fromPeerKey: "innocent-new", now: t0.addingTimeInterval(10))
        #expect(blockedReal == .lockedOut(retryAfterSeconds: 50))

        let recovered = gate.verify(pin: "4829", fromPeerKey: "innocent-new", now: t0.addingTimeInterval(61))
        #expect(recovered == .accepted)
    }

    @Test("DisplayCoordinateSpace pixelAligned and toPixelRect preserve exact sizes at 1x, 2x, and 3x without ULP drift")
    func coordinateSpaceRetina3xNoULPDrift() throws {
        var rng = SeededRNG(seed: 0x3F00_1234)
        let scales = [try ScaleFactor(1.0), try ScaleFactor(2.0), try ScaleFactor(3.0)]

        for scale in scales {
            for _ in 0..<100 {
                let x = Double(Int(rng.next() % 3000) - 1000)
                let y = Double(Int(rng.next() % 2000) - 500)
                let w = Double(10 + Int(rng.next() % 1200))
                let h = Double(10 + Int(rng.next() % 900))
                let rect = PointRect(x: x, y: y, width: w, height: h)
                let aligned = DisplayCoordinateSpace.pixelAligned(rect, scale: scale)
                let px = DisplayCoordinateSpace.toPixelRect(aligned, scale: scale)
                let expectedW = Int((w * scale.rawValue).rounded())
                let expectedH = Int((h * scale.rawValue).rounded())
                #expect(px.size.width == expectedW)
                #expect(px.size.height == expectedH)
            }
        }

        let sample = PointRect(x: 0, y: 0, width: 640, height: 360)
        let pxText = DisplayCoordinateSpace.formattedDimensions(for: sample, unit: .pixels, scale: .retina2x)
        let parsedPx = try DisplayCoordinateSpace.parseRegionSize(pxText, unit: .points, scale: .retina2x)
        #expect(abs(parsedPx.width - 640) < 0.01)
        #expect(abs(parsedPx.height - 360) < 0.01)
    }

    @Test("PinWorkspaceReducer stateful fuzzing preserves Solo invariants and never permanently ghosts pins")
    func pinWorkspaceSoloFuzzingInvariants() {
        var rng = SeededRNG(seed: 0x5010_F022)
        var state = PinWorkspaceState()
        PinWorkspaceReducer.reduce(&state, action: .createGroup(name: "Review", accentHex: "#F59E0B"))
        let extraGroupID = state.groups.last!.id

        func makePin(groupID: UUID) -> PinItem {
            PinItem(
                groupID: groupID,
                content: .colorCard(color: .studioCobalt, label: "C"),
                frame: PointRect(x: 10, y: 10, width: 200, height: 100)
            )
        }

        for _ in 0..<5 {
            PinWorkspaceReducer.reduce(&state, action: .addPin(makePin(groupID: state.defaultGroupID)))
        }

        for _ in 0..<250 {
            let op = rng.next() % 8
            switch op {
            case 0:
                let gid = (rng.next() % 2 == 0) ? state.defaultGroupID : extraGroupID
                PinWorkspaceReducer.reduce(&state, action: .addPin(makePin(groupID: gid)))
            case 1 where !state.pins.isEmpty:
                let p = state.pins[Int(rng.next() % UInt64(state.pins.count))]
                PinWorkspaceReducer.reduce(&state, action: .toggleSolo(pinID: p.id))
            case 2 where state.pins.count > 2:
                let p = state.pins[Int(rng.next() % UInt64(state.pins.count))]
                PinWorkspaceReducer.reduce(&state, action: .removePins([p.id]))
            case 3 where !state.pins.isEmpty:
                let p = state.pins[Int(rng.next() % UInt64(state.pins.count))]
                let gid = (rng.next() % 2 == 0) ? state.defaultGroupID : extraGroupID
                PinWorkspaceReducer.reduce(&state, action: .movePins(ids: [p.id], toGroup: gid))
            case 4:
                let gid = (rng.next() % 2 == 0) ? state.defaultGroupID : extraGroupID
                PinWorkspaceReducer.reduce(&state, action: .toggleGroupVisibility(id: gid))
            case 5 where !state.pins.isEmpty:
                let p = state.pins[Int(rng.next() % UInt64(state.pins.count))]
                PinWorkspaceReducer.reduce(&state, action: .rotate90(ids: [p.id], clockwise: true))
            case 6 where !state.pins.isEmpty:
                let p = state.pins[Int(rng.next() % UInt64(state.pins.count))]
                PinWorkspaceReducer.reduce(&state, action: .adjustOpacity(ids: [p.id], delta: .nan))
                #expect(state.pin(id: p.id)?.opacity.isFinite == true)
            default:
                PinWorkspaceReducer.reduce(&state, action: .setAllVisible(true))
            }

            if let soloID = state.activeSoloPinID {
                #expect(state.isEffectivelyVisible(pinID: soloID) == true)
                for p in state.pins where p.id != soloID {
                    #expect(p.isVisible == false)
                }
            }
        }

        var reg = PinWorkspaceState()
        let pA = makePin(groupID: reg.defaultGroupID)
        let pB = makePin(groupID: reg.defaultGroupID)
        let pC = makePin(groupID: reg.defaultGroupID)
        PinWorkspaceReducer.reduce(&reg, action: .addPin(pA))
        PinWorkspaceReducer.reduce(&reg, action: .addPin(pB))
        PinWorkspaceReducer.reduce(&reg, action: .toggleSolo(pinID: pA.id))
        PinWorkspaceReducer.reduce(&reg, action: .addPin(pC))
        PinWorkspaceReducer.reduce(&reg, action: .toggleSolo(pinID: pB.id))
        PinWorkspaceReducer.reduce(&reg, action: .toggleSolo(pinID: pB.id))
        #expect(reg.activeSoloPinID == nil)
        #expect(reg.isEffectivelyVisible(pinID: pC.id) == true)

        var rotated = makePin(groupID: reg.defaultGroupID)
        #expect(rotated.effectiveDisplaySize == DisplaySize(width: 200, height: 100))
        rotated.rotationQuarterTurns = 1
        #expect(rotated.effectiveDisplaySize == DisplaySize(width: 100, height: 200))
    }

    @Test("FilenameTemplateRenderer never emits dotfiles, path traversal, or >255 UTF-8 byte filenames")
    func filenameTemplateFuzzing() {
        let adversarial = [
            "test.-",
            "-.hidden",
            "....",
            "../../etc/passwd",
            String(repeating: "中文窗口标题", count: 60),
            "Shot {yyyy-MM-dd HH-mm-ss} {title}",
            "a\u{0000}b/c\\d:e..f"
        ]
        for raw in adversarial {
            let out = FilenameTemplateRenderer.render(
                template: raw,
                date: Date(timeIntervalSince1970: 1_766_900_000),
                width: 1280,
                height: 720,
                windowTitle: String(repeating: "截图", count: 80),
                format: .png,
                timeZone: TimeZone(secondsFromGMT: 0)!
            )
            #expect(!out.isEmpty)
            #expect(!out.hasPrefix("."))
            #expect(!out.contains("/"))
            #expect(!out.contains("\\"))
            #expect(!out.contains(".."))
            #expect(out.utf8.count <= 255)
            #expect(out.hasSuffix(".png"))
        }
    }

    @Test("DocumentEditor preserves local undo after remote edits, rebases origin/crop, and hollow shapes allow inner hit-test")
    func documentEditorHardening() {
        let meta = CaptureSourceMetadata(captureKind: .region, sourceRect: PointRect(x: 400, y: 200, width: 300, height: 200))
        var doc = AnnotationDocument(logicalSize: DisplaySize(width: 300, height: 200), sourceMetadata: meta)
        doc.presentation.cropRect = PixelRect(x: 20, y: 20, width: 200, height: 160)
        var editor = DocumentEditor(document: doc)

        let outerRect = AnnotationNode(
            geometry: .rectangle(
                rect: PointRect(x: 10, y: 10, width: 200, height: 150),
                cornerRadius: 0,
                style: StrokeStyleSpec(color: .studioCobalt, sizeIndex: 2),
                fillColor: nil
            )
        )
        let innerCounter = AnnotationNode(
            geometry: .counter(
                center: DisplayPoint(x: 110, y: 85),
                number: 1,
                radius: 14,
                fillColor: .studioAmber,
                textColor: .studioObsidian
            )
        )
        editor.addNode(innerCounter)
        editor.addNode(outerRect)

        #expect(editor.hitTest(point: DisplayPoint(x: 110, y: 85)) == innerCounter.id)
        #expect(editor.hitTest(point: DisplayPoint(x: 10, y: 85)) == outerRect.id)

        editor.rebase(originDeltaX: 60, originDeltaY: 50, newLogicalSize: DisplaySize(width: 360, height: 250))
        #expect(editor.document.sourceMetadata.sourceRect.origin == DisplayPoint(x: 340, y: 150))
        #expect(editor.document.sourceMetadata.sourceRect.size == DisplaySize(width: 360, height: 250))
        #expect(editor.document.presentation.cropRect?.origin == PixelPoint(x: 140, y: 120))

        var remoteDoc = editor.document
        remoteDoc.nodes[1].opacity = 0.5
        #expect(editor.applyRemoteDocument(remoteDoc) == true)
        #expect(editor.snapshot(atStep: 0).nodes.contains(where: { $0.id == outerRect.id }) == false)
    }

    @Test("CaptureSession custom drag prevents hover privacy bypass, clamps aspect ratio proportionally, and repeats whiteboard")
    func captureSessionHardening() throws {
        let display = DisplayDescriptor(
            id: 1,
            logicalFrame: PointRect(x: 0, y: 0, width: 1440, height: 900),
            scaleFactor: .retina2x
        )
        let onePassword = DetectedTarget(
            id: "win-10",
            kind: .window,
            title: "1Password",
            ownerBundleID: "com.1password.1password",
            windowID: 10,
            frame: PointRect(x: 100, y: 100, width: 400, height: 400)
        )
        let safari = DetectedTarget(
            id: "win-20",
            kind: .window,
            title: "Safari",
            ownerBundleID: "com.apple.Safari",
            windowID: 20,
            frame: PointRect(x: 600, y: 100, width: 600, height: 500)
        )
        var state = CaptureSessionState(display: display, detectedTargets: [onePassword, safari])
        _ = try CaptureSessionReducer.reduce(&state, action: .start(CaptureConfig(mode: .region)))
        _ = try CaptureSessionReducer.reduce(&state, action: .beginDrag(DisplayPoint(x: 120, y: 120)))
        _ = try CaptureSessionReducer.reduce(&state, action: .updateDrag(DisplayPoint(x: 320, y: 320)))
        _ = try CaptureSessionReducer.reduce(&state, action: .endDrag)
        _ = try CaptureSessionReducer.reduce(&state, action: .hover(DisplayPoint(x: 700, y: 200)))
        let effect = try CaptureSessionReducer.reduce(&state, action: .confirmSelection())
        guard case let .requestScreenCapture(meta) = effect else {
            Issue.record("Expected requestScreenCapture")
            return
        }
        #expect(meta.captureKind == CaptureKind.region)
        #expect(meta.ownerBundleID == nil)

        _ = try CaptureSessionReducer.reduce(&state, action: .start(CaptureConfig(mode: .region, aspectRatio: .widescreen16x9)))
        _ = try CaptureSessionReducer.reduce(&state, action: .beginDrag(DisplayPoint(x: 1300, y: 800)))
        _ = try CaptureSessionReducer.reduce(&state, action: .updateDrag(DisplayPoint(x: 1440, y: 900)))
        if case let .selecting(sel) = state.phase {
            let ratio = sel.rect.size.width / max(1, sel.rect.size.height)
            #expect(abs(ratio - (16.0 / 9.0)) < 0.05)
        } else {
            Issue.record("Expected selecting phase")
        }

        _ = try CaptureSessionReducer.reduce(&state, action: .launchWhiteboard(transparent: true, size: DisplaySize(width: 800, height: 500)))
        let repeatEffect = try CaptureSessionReducer.reduce(&state, action: .repeatLastCapture())
        if case let .openedWhiteboard(wbDoc) = repeatEffect {
            #expect(wbDoc.presentation.whiteboardMode == WhiteboardMode.transparent)
        } else {
            Issue.record("Expected openedWhiteboard on repeat after whiteboard")
        }
    }

    @Test("CaptureHistoryStore self-heals corrupted index.json, blocks path traversal, and purges cleanly")
    func historyStoreSelfHealingAndSecurity() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sc-hist-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = CaptureHistoryStore(rootDirectory: dir)
        let saved = try await store.saveCapture(
            imageData: Data([0x89, 0x50, 0x4E, 0x47]),
            logicalSize: DisplaySize(width: 200, height: 100),
            scaleFactor: .retina2x,
            colorGamut: .displayP3
        )
        guard case let .saved(summary) = saved else {
            Issue.record("Expected saved result")
            return
        }

        try Data("{corrupted-json".utf8).write(to: dir.appendingPathComponent("index.json"))

        let reopened = CaptureHistoryStore(rootDirectory: dir)
        let recovered = try await reopened.listEntries()
        #expect(recovered.count == 1)
        #expect(recovered[0].id == summary.id)

        let tampered = [HistoryEntrySummary(
            id: UUID(),
            createdAt: Date(),
            logicalSize: DisplaySize(width: 100, height: 100),
            scaleFactor: .retina2x,
            colorGamut: .displayP3,
            ownerBundleID: nil,
            windowTitle: nil,
            annotationCount: 0,
            imageFilename: "../etc/passwd",
            documentFilename: "../etc/passwd"
        )]
        try JSONEncoder().encode(tampered).write(to: dir.appendingPathComponent("index.json"))
        let sanitizedStore = CaptureHistoryStore(rootDirectory: dir)
        #expect(try await sanitizedStore.listEntries().isEmpty)

        try Data("not-json".utf8).write(to: dir.appendingPathComponent("index.json"))
        let purgeStore = CaptureHistoryStore(rootDirectory: dir)
        try await purgeStore.purgeAll()
        #expect(try await purgeStore.listEntries().isEmpty)
    }

    @Test("CanvasRenderer writes Retina DPI metadata, ROI-filters mosaic/blur, renders spotlight & backdrop, and handles Grayscale JPEG")
    func rendererDpiRoiSpotlightBackdropAndGrayscale() throws {
        let renderer = CanvasRenderer()
        let size = DisplaySize(width: 240, height: 160)
        var doc = AnnotationDocument(
            logicalSize: size,
            scaleFactor: .retina2x,
            colorGamut: .displayP3,
            sourceMetadata: CaptureSourceMetadata(captureKind: .whiteboard, sourceRect: PointRect(origin: .zero, size: size)),
            presentation: CanvasPresentation(
                cornerRadius: 12,
                backdrop: BackdropSpec(isEnabled: true, preset: .cobaltDusk, padding: 24, showWindowChrome: true),
                whiteboardMode: .opaque(.studioAlabaster)
            )
        )
        doc.nodes.append(AnnotationNode(geometry: .rectangle(
            rect: PointRect(x: 20, y: 20, width: 80, height: 60),
            cornerRadius: 0,
            style: StrokeStyleSpec(color: .studioCrimson, sizeIndex: 3),
            fillColor: .studioCobalt
        )))
        doc.nodes.append(AnnotationNode(geometry: .mosaic(
            region: .rectangle(PointRect(x: 30, y: 30, width: 60, height: 40)),
            blockSize: 8
        )))
        doc.nodes.append(AnnotationNode(geometry: .spotlight(
            region: .rectangle(PointRect(x: 120, y: 40, width: 90, height: 80)),
            dimOpacity: 0.6
        )))

        let rendered = try renderer.render(baseImage: nil, document: doc, forExport: true)
        #expect(rendered.width == 480 + 96)
        #expect(rendered.height == 320 + 56 + 96)

        let pngData = try renderer.encode(rendered, format: .png, scaleFactor: .retina2x)
        let src = try #require(CGImageSourceCreateWithData(pngData as CFData, nil))
        let props = try #require(CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any])
        let dpiW = (props[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 0
        #expect(abs(dpiW - 144.0) < 1.0)

        let graySpace = CGColorSpaceCreateDeviceGray()
        let grayCtx = try #require(CGContext(
            data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 32,
            space: graySpace, bitmapInfo: CGImageAlphaInfo.none.rawValue
        ))
        grayCtx.setFillColor(gray: 0.5, alpha: 1.0)
        grayCtx.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        let grayImg = try #require(grayCtx.makeImage())
        let jpegData = try renderer.encode(grayImg, format: .jpeg, scaleFactor: .retina2x)
        #expect(!jpegData.isEmpty)
    }

    @Test("SmartRedactor detects PII/secrets with Luhn validation and converts Vision OCR matches to redaction nodes")
    func smartRedactorDetectionAndVisionE2E() async throws {
        let sample = """
        Contact: alice@example.com or +1 (415) 555-0199
        API_TOKEN = sk-proj-supersecretkey1234567890
        Server IP: 192.168.50.12 (ignore 127.0.0.1)
        JWT: eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTYifQ.SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c
        Card: 4532 0151 1283 0366 (fake: 4532 0151 1283 0367)
        Normal text: Build 1.0.0 passed 54 tests in 0.25 seconds.
        """
        let matches = SmartRedactor.detectMatches(in: sample)
        let kinds = Set(matches.map(\.kind))
        #expect(kinds.contains(.email))
        #expect(kinds.contains(.apiKeyOrSecret))
        #expect(kinds.contains(.ipv4Address))
        #expect(kinds.contains(.jwtToken))
        #expect(kinds.contains(.creditCard))
        #expect(kinds.contains(.phoneNumber))
        #expect(!matches.contains(where: { $0.matchedText.contains("127.0.0.1") }))
        #expect(!matches.contains(where: { $0.matchedText.contains("0367") }))
        #expect(!matches.contains(where: { $0.matchedText.contains("1.0.0") }))

        let w = 960, h = 180
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = try #require(CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(CGColor(gray: 1.0, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let font = CTFontCreateWithName("Menlo-Bold" as CFString, 28, nil)
        let attrs: [CFString: Any] = [kCTFontAttributeName: font, kCTForegroundColorFromContextAttributeName: kCFBooleanTrue as Any]
        let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, "Email: security@acme.org" as CFString, attrs as CFDictionary)!)
        ctx.setFillColor(CGColor(gray: 0.0, alpha: 1.0))
        ctx.setTextDrawingMode(.fill)
        ctx.textPosition = CGPoint(x: 40, y: 80)
        CTLineDraw(line, ctx)
        let img = try #require(ctx.makeImage())

        let analyzer = VisionAnalyzer(isolatedWarmup: true)
        let ocrMatches = try await analyzer.detectSensitiveRegions(in: img, recognitionLanguages: ["en-US"])
        #expect(!ocrMatches.isEmpty)
        let nodes = SmartRedactor.makeRedactionNodes(from: ocrMatches, canvasLogicalSize: DisplaySize(width: 480, height: 90))
        #expect(!nodes.isEmpty)
    }

    @Test("Codable rejects ScaleFactor(0), CLI honors --flag=false and --auto-redact, WebImageParser rejects plain URLs, and Entitlement resists clock rollback")
    func platformAndMonetizationHardening() throws {
        #expect(throws: Error.self) {
            _ = try JSONDecoder().decode(ScaleFactor.self, from: Data("{\"rawValue\":0}".utf8))
        }

        let partialPrefs = try JSONDecoder().decode(AppPreferences.self, from: Data("{\"delaySeconds\":7}".utf8))
        #expect(partialPrefs.delaySeconds == 7)
        #expect(partialPrefs.autoSave.filenameTemplate == "SuperCapture-{yyyyMMdd-HHmmss}")

        let parsed = try CLICommandParser.parse(["capture", "--cursor=false", "--auto-redact=true", "--pin=false"])
        guard case let .capture(opts) = parsed else {
            Issue.record("Expected capture command")
            return
        }
        #expect(opts.includeCursor == false)
        #expect(opts.autoRedact == true)
        #expect(opts.pinResult == false)

        #expect(WebImageParser.extract(html: nil, plainText: "https://github.com/apple/swift") == nil)
        #expect(WebImageParser.extract(html: nil, plainText: "http://127.0.0.1:8080/secret.png") == nil)
        #expect(WebImageParser.extract(html: nil, plainText: "https://cdn.example.com/photo.png") != nil)

        let install = Date(timeIntervalSince1970: 1_700_000_000)
        let day20 = install.addingTimeInterval(20 * 86_400)
        let rolledBack = install.addingTimeInterval(2 * 86_400)
        let snap = EntitlementSnapshot(originalPurchaseDate: install, lastObservedDate: day20)
        let state = EntitlementEvaluator.evaluate(snapshot: snap, now: rolledBack)
        if case .trialExpired = state {
        } else {
            Issue.record("Clock rollback resurrected expired trial: \(state)")
        }
    }
}
