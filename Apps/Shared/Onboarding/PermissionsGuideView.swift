import AppKit
import CoreGraphics
import SuperCaptureCore
import SwiftUI

public enum GuidedPermissionKind: String, CaseIterable, Identifiable, Sendable {
    case screenRecording
    case accessibility

    public var id: String { rawValue }

    var title: String {
        switch self {
        case .screenRecording: "Screen Recording"
        case .accessibility: "Accessibility"
        }
    }

    var settingsPaneTitle: String {
        switch self {
        case .screenRecording: "Screen Recording"
        case .accessibility: "Accessibility"
        }
    }

    var iconName: String {
        switch self {
        case .screenRecording: "rectangle.dashed.badge.record"
        case .accessibility: "square.stack.3d.up"
        }
    }

    var settingsURL: URL? {
        switch self {
        case .screenRecording:
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        case .accessibility:
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        }
    }
}

private struct PermissionsGuideState: Equatable {
    var screenCaptureGranted: Bool
    var accessibilityGranted: Bool
    var activeGuide: GuidedPermissionKind?
    var isSidecarActive: Bool
    var screenRecordingGrantedDuringSession: Bool

    init(
        screenCaptureGranted: Bool,
        accessibilityGranted: Bool,
        previewForcedGuide: GuidedPermissionKind?
    ) {
        self.screenCaptureGranted = screenCaptureGranted
        self.accessibilityGranted = accessibilityGranted
        if let previewForcedGuide {
            self.activeGuide = previewForcedGuide
            self.isSidecarActive = true
        } else if !screenCaptureGranted {
            self.activeGuide = .screenRecording
            self.isSidecarActive = false
        } else {
            self.activeGuide = nil
            self.isSidecarActive = false
        }
        self.screenRecordingGrantedDuringSession = false
    }

    func isGranted(_ kind: GuidedPermissionKind) -> Bool {
        switch kind {
        case .screenRecording: screenCaptureGranted
        case .accessibility: accessibilityGranted
        }
    }

    mutating func applyObservedStatus(
        screenCapture: Bool,
        accessibility: Bool,
        supportsAccessibility: Bool,
        lockActiveGuide: Bool
    ) -> Bool? {
        let previousScreenCapture = screenCaptureGranted
        screenCaptureGranted = screenCapture
        accessibilityGranted = supportsAccessibility ? accessibility : false

        if !previousScreenCapture && screenCaptureGranted {
            screenRecordingGrantedDuringSession = true
        }

        if !lockActiveGuide, let activeGuide, isGranted(activeGuide) {
            self.activeGuide = nil
            return setSidecar(false)
        }

        return nil
    }

    mutating func activateGuide(_ kind: GuidedPermissionKind, enableSidecar: Bool) -> Bool? {
        activeGuide = kind
        if enableSidecar {
            return setSidecar(true)
        }
        return nil
    }

    mutating func dismissGuide() -> Bool? {
        activeGuide = nil
        return setSidecar(false)
    }

    mutating func setSidecar(_ active: Bool) -> Bool? {
        guard isSidecarActive != active else { return nil }
        isSidecarActive = active
        return active
    }
}

public struct PermissionsGuideView: View {
    public let channel: DistributionChannel
    public let screenCaptureStatusProvider: @MainActor () -> Bool
    public let accessibilityStatusProvider: @MainActor () -> Bool
    public let onRequestAccessibilityPrompt: (@MainActor () -> Void)?
    public let onSidecarModeChanged: (@MainActor (Bool) -> Void)?
    public let onRelaunchRequested: (@MainActor () -> Void)?
    public let onDismiss: () -> Void

    private let forcedGuide: GuidedPermissionKind?
    private let enableLivePolling: Bool

    @State private var state: PermissionsGuideState

    @Environment(\.controlActiveState) private var controlActiveState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    public init(
        channel: DistributionChannel,
        screenCaptureStatusProvider: @escaping @MainActor () -> Bool = { CGPreflightScreenCaptureAccess() },
        accessibilityStatusProvider: @escaping @MainActor () -> Bool = { false },
        onRequestAccessibilityPrompt: (@MainActor () -> Void)? = nil,
        onSidecarModeChanged: (@MainActor (Bool) -> Void)? = nil,
        onRelaunchRequested: (@MainActor () -> Void)? = nil,
        onDismiss: @escaping () -> Void
    ) {
        self.channel = channel
        self.screenCaptureStatusProvider = screenCaptureStatusProvider
        self.accessibilityStatusProvider = accessibilityStatusProvider
        self.onRequestAccessibilityPrompt = onRequestAccessibilityPrompt
        self.onSidecarModeChanged = onSidecarModeChanged
        self.onRelaunchRequested = onRelaunchRequested
        self.forcedGuide = nil
        self.enableLivePolling = true
        self.onDismiss = onDismiss

        let supportsA11y = DistributionPolicy.isSupported(.accessibilityElementHierarchy, in: channel)
        let initialScreenCapture = screenCaptureStatusProvider()
        let initialAccessibility = supportsA11y ? accessibilityStatusProvider() : false
        _state = State(initialValue: PermissionsGuideState(
            screenCaptureGranted: initialScreenCapture,
            accessibilityGranted: initialAccessibility,
            previewForcedGuide: nil
        ))
    }

    #if DEBUG
    internal init(
        channel: DistributionChannel,
        screenCaptureStatusProvider: @escaping @MainActor () -> Bool,
        accessibilityStatusProvider: @escaping @MainActor () -> Bool,
        forcedGuide: GuidedPermissionKind?,
        enableLivePolling: Bool,
        onDismiss: @escaping () -> Void
    ) {
        self.channel = channel
        self.screenCaptureStatusProvider = screenCaptureStatusProvider
        self.accessibilityStatusProvider = accessibilityStatusProvider
        self.onRequestAccessibilityPrompt = nil
        self.onSidecarModeChanged = nil
        self.onRelaunchRequested = nil
        self.forcedGuide = forcedGuide
        self.enableLivePolling = enableLivePolling
        self.onDismiss = onDismiss

        let supportsA11y = DistributionPolicy.isSupported(.accessibilityElementHierarchy, in: channel)
        let initialScreenCapture = screenCaptureStatusProvider()
        let initialAccessibility = supportsA11y ? accessibilityStatusProvider() : false
        _state = State(initialValue: PermissionsGuideState(
            screenCaptureGranted: initialScreenCapture,
            accessibilityGranted: initialAccessibility,
            previewForcedGuide: forcedGuide
        ))
    }
    #endif

    private var supportsAccessibility: Bool {
        DistributionPolicy.isSupported(.accessibilityElementHierarchy, in: channel)
    }

    private var isPreviewMode: Bool {
        !enableLivePolling || forcedGuide != nil
    }

    private var shouldPollLiveStatus: Bool {
        enableLivePolling && forcedGuide == nil
    }

    private var visibleGuide: GuidedPermissionKind? {
        guard let active = state.activeGuide else { return nil }
        if forcedGuide == active { return active }
        return state.isGranted(active) ? nil : active
    }

    private var isWatching: Bool {
        visibleGuide != nil || !state.screenCaptureGranted
    }

    private var appDisplayName: String {
        if let displayName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String,
           !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return displayName
        }
        return "SuperCapture"
    }

    private var accessibleEmerald: Color {
        colorScheme == .light
            ? Color(red: 0.016, green: 0.471, blue: 0.341)
            : StudioTheme.emerald
    }

    private var accessibleCobalt: Color {
        colorScheme == .light
            ? Color(red: 0.114, green: 0.306, blue: 0.847)
            : StudioTheme.cobalt
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerSection
            permissionsGroup

            if let guide = visibleGuide {
                dropGuidePanel(for: guide)
                    .transition(.opacity.combined(with: .scale(scale: 0.985, anchor: .top)))
            }

            if state.screenRecordingGrantedDuringSession {
                relaunchConfirmationBanner
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            footerSection
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 20)
        .padding(.top, 26)
        .padding(.bottom, 22)
        .frame(width: 488, alignment: .top)
        .background(StudioTheme.windowCanvas.ignoresSafeArea())
        .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: visibleGuide)
        .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: state.screenRecordingGrantedDuringSession)
        .onAppear {
            if !isPreviewMode {
                refreshStatus()
                if !state.screenCaptureGranted && state.activeGuide == nil {
                    applySidecarChange(state.activateGuide(.screenRecording, enableSidecar: false))
                }
            }
        }
        .onDisappear {
            applySidecarChange(state.setSidecar(false))
        }
        .task(id: shouldPollLiveStatus) {
            guard shouldPollLiveStatus else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(800))
                guard !Task.isCancelled else { break }
                refreshStatus()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if !isPreviewMode {
                refreshStatus()
            }
        }
        .onExitCommand(perform: handleDismiss)
    }

    private var headerSection: some View {
        HStack(spacing: 12) {
            Image(nsImage: StudioTheme.appIconImage())
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 44, height: 44)

            VStack(alignment: .leading, spacing: 2) {
                Text("System Permissions")
                    .font(.system(size: 16.5, weight: .semibold))
                Text(channel.displayName)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            if isWatching {
                WatchingIndicatorPill(
                    tint: state.isSidecarActive ? StudioTheme.emerald : StudioTheme.cobalt,
                    isStatic: reduceMotion || isPreviewMode
                )
            }

            Button {
                refreshStatus()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .keyboardShortcut("r", modifiers: .command)
            .help("Re-check macOS Permission Status (⌘R)")
            .accessibilityLabel("Re-check macOS Permission Status")
        }
    }

    private var permissionsGroup: some View {
        VStack(spacing: 0) {
            permissionRow(
                kind: .screenRecording,
                detail: "Required by ScreenCaptureKit to capture regions, windows, shadows, and Display P3 color profiles.",
                isGranted: state.screenCaptureGranted,
                isRequired: true,
                buttonLabel: state.screenCaptureGranted ? "Settings…" : "Grant Access…",
                isPrimaryAction: !state.screenCaptureGranted && visibleGuide == nil
            ) {
                triggerPermissionAction(for: .screenRecording)
            }

            Divider()
                .padding(.leading, 50)
                .padding(.trailing, 14)

            if supportsAccessibility {
                permissionRow(
                    kind: .accessibility,
                    detail: "Optional for Direct Edition. Enables sub-control hierarchy snapping and global Hot Corners.",
                    isGranted: state.accessibilityGranted,
                    isRequired: false,
                    buttonLabel: state.accessibilityGranted ? "Settings…" : "Enable…",
                    isPrimaryAction: false
                ) {
                    triggerPermissionAction(for: .accessibility)
                }
            } else {
                sandboxShortcutsRow
            }
        }
        .background(StudioTheme.controlSurface, in: RoundedRectangle(cornerRadius: StudioTheme.cardCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: StudioTheme.cardCornerRadius, style: .continuous)
                .strokeBorder(StudioTheme.hairline, lineWidth: 0.75)
        )
    }

    private var sandboxShortcutsRow: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "checkmark.shield.fill")
                .font(.system(size: 16))
                .foregroundStyle(accessibleEmerald)
                .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("Sandbox-Safe Shortcuts")
                        .font(.system(size: 13, weight: .semibold))
                    StudioStatusPill("No Extra Access", tint: StudioTheme.emerald)
                }
                Text("Global hotkeys and per-app exclusions run natively inside the Mac App Store sandbox without Accessibility access.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
    }

    private func permissionRow(
        kind: GuidedPermissionKind,
        detail: String,
        isGranted: Bool,
        isRequired: Bool,
        buttonLabel: String,
        isPrimaryAction: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let isGuidedRow = visibleGuide == kind && !isGranted

        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: kind.iconName)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(isGranted ? accessibleEmerald : StudioTheme.activeTint(StudioTheme.cobalt, for: controlActiveState))
                .frame(width: 24, height: 24)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(kind.title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)

                    if isGranted {
                        StudioStatusPill("Granted", icon: "checkmark", tint: StudioTheme.emerald)
                    } else {
                        StudioStatusPill(
                            isRequired ? "Action Needed" : "Optional",
                            icon: isRequired ? "exclamationmark" : nil,
                            tint: isRequired ? StudioTheme.amber : .secondary
                        )
                    }

                    Spacer(minLength: 6)

                    if isPrimaryAction {
                        Button(buttonLabel, action: action)
                            .buttonStyle(.borderedProminent)
                            .tint(StudioTheme.cobalt)
                            .controlSize(.small)
                            .fixedSize(horizontal: true, vertical: false)
                    } else {
                        Button(buttonLabel, action: action)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }

                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .background(
            isGuidedRow
                ? StudioTheme.selectionFill(StudioTheme.cobalt, for: controlActiveState).opacity(0.45)
                : Color.clear
        )
    }

    private func dropGuidePanel(for guide: GuidedPermissionKind) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("Drag SuperCapture into System Settings")
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)

                Spacer(minLength: 6)

                if state.isSidecarActive {
                    sidecarFloatingPill
                }

                Button {
                    applySidecarChange(state.dismissGuide())
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                        .background(Color.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
                .help("Hide Drop Guide")
                .accessibilityLabel("Hide Drop Guide")
            }

            GhostDragStage(
                guide: guide,
                appDisplayName: appDisplayName,
                bundleURL: Bundle.main.bundleURL,
                isStaticPreview: isPreviewMode
            )

            VStack(alignment: .leading, spacing: 6) {
                guideStepRow(
                    number: 1,
                    text: "Open **Privacy & Security › \(guide.settingsPaneTitle)** in System Settings."
                )
                guideStepRow(
                    number: 2,
                    text: "Drag the icon above into the list — or click **+** below the list and drop it into the sheet."
                )
            }

            HStack(spacing: 8) {
                Button("Open Settings") {
                    openSettingsForGuide(guide)
                }
                .buttonStyle(.borderedProminent)
                .tint(StudioTheme.cobalt)
                .controlSize(.small)

                Button("Reveal App in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer(minLength: 6)

                Button("Hide Guide") {
                    applySidecarChange(state.dismissGuide())
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(StudioTheme.controlSurface, in: RoundedRectangle(cornerRadius: StudioTheme.cardCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: StudioTheme.cardCornerRadius, style: .continuous)
                .strokeBorder(
                    StudioTheme.selectionStroke(StudioTheme.cobalt, for: controlActiveState).opacity(0.45),
                    lineWidth: 0.75
                )
        )
    }

    @ViewBuilder
    private var sidecarFloatingPill: some View {
        let pill = StudioStatusPill("Keep Floating", icon: "pin.fill", tint: StudioTheme.cobalt)
        if onSidecarModeChanged != nil {
            Button {
                applySidecarChange(state.setSidecar(!state.isSidecarActive))
            } label: {
                pill
            }
            .buttonStyle(.plain)
            .help("Window stays floating beside System Settings. Click to release.")
            .accessibilityLabel("Keep Floating active")
        } else {
            pill
                .help("Window stays floating beside System Settings while granting access")
        }
    }

    private func guideStepRow(number: Int, text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("\(number)")
                .font(.system(size: 10, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(accessibleCobalt)
                .frame(width: 16, height: 16)
                .background(StudioTheme.cobalt.opacity(colorScheme == .light ? 0.14 : 0.18), in: Circle())
                .padding(.top, 1)

            Text(LocalizedStringKey(text))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var relaunchConfirmationBanner: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 16))
                .foregroundStyle(accessibleEmerald)

            VStack(alignment: .leading, spacing: 2) {
                Text("Screen Recording Granted")
                    .font(.system(size: 12, weight: .semibold))
                Text(
                    onRelaunchRequested != nil
                        ? "Relaunch SuperCapture so macOS applies screen capture access right away."
                        : "Quit and reopen SuperCapture if captures appear blank."
                )
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            if let onRelaunchRequested {
                Button("Relaunch Now") {
                    applySidecarChange(state.setSidecar(false))
                    onRelaunchRequested()
                }
                .buttonStyle(.borderedProminent)
                .tint(StudioTheme.emerald)
                .controlSize(.small)
                .fixedSize(horizontal: true, vertical: false)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            StudioTheme.emerald.opacity(colorScheme == .light ? 0.10 : 0.14),
            in: RoundedRectangle(cornerRadius: StudioTheme.controlCornerRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: StudioTheme.controlCornerRadius, style: .continuous)
                .strokeBorder(StudioTheme.emerald.opacity(colorScheme == .light ? 0.30 : 0.28), lineWidth: 0.75)
        )
    }

    private var footerSection: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(footerCaption)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 12)

            if visibleGuide == nil {
                Button("Done", action: handleDismiss)
                    .buttonStyle(.borderedProminent)
                    .tint(StudioTheme.cobalt)
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Done", action: handleDismiss)
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private var footerCaption: String {
        if state.screenRecordingGrantedDuringSession {
            return "Permissions update live when granted in System Settings."
        }
        if !state.screenCaptureGranted {
            return "Watching macOS permissions live while this window is open."
        }
        return "macOS may ask you to restart SuperCapture after changing Screen Recording."
    }

    private func refreshStatus() {
        let screenCapture = screenCaptureStatusProvider()
        let accessibility = supportsAccessibility ? accessibilityStatusProvider() : false
        let sidecarChange = state.applyObservedStatus(
            screenCapture: screenCapture,
            accessibility: accessibility,
            supportsAccessibility: supportsAccessibility,
            lockActiveGuide: forcedGuide != nil
        )
        applySidecarChange(sidecarChange)
    }

    private func triggerPermissionAction(for kind: GuidedPermissionKind) {
        if state.isGranted(kind) {
            openSettingsURL(for: kind)
            return
        }
        openSettingsForGuide(kind)
    }

    private func openSettingsForGuide(_ kind: GuidedPermissionKind) {
        applySidecarChange(state.activateGuide(kind, enableSidecar: true))
        switch kind {
        case .screenRecording:
            _ = CGRequestScreenCaptureAccess()
        case .accessibility:
            onRequestAccessibilityPrompt?()
        }
        openSettingsURL(for: kind)
    }

    private func openSettingsURL(for kind: GuidedPermissionKind) {
        if let url = kind.settingsURL {
            NSWorkspace.shared.open(url)
        }
    }

    private func applySidecarChange(_ changedValue: Bool?) {
        guard let changedValue else { return }
        onSidecarModeChanged?(changedValue)
    }

    private func handleDismiss() {
        applySidecarChange(state.setSidecar(false))
        onDismiss()
    }
}

private struct WatchingIndicatorPill: View {
    let tint: Color
    let isStatic: Bool

    @State private var isPulsing = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 5) {
            ZStack {
                if !isStatic {
                    Circle()
                        .fill(tint.opacity(0.32))
                        .frame(width: 10, height: 10)
                        .scaleEffect(isPulsing ? 1.35 : 0.72)
                        .opacity(isPulsing ? 0.0 : 0.85)
                }
                Circle()
                    .fill(tint)
                    .frame(width: 6, height: 6)
            }
            .frame(width: 10, height: 10)

            Text("Watching")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(
            StudioTheme.controlSurface,
            in: Capsule()
        )
        .overlay(
            Capsule()
                .strokeBorder(StudioTheme.hairline.opacity(colorScheme == .light ? 0.9 : 0.75), lineWidth: 0.75)
        )
        .help("Automatically polling macOS permission status")
        .task(id: isStatic) {
            isPulsing = false
            guard !isStatic else { return }
            withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) {
                isPulsing = true
            }
        }
    }
}

private struct GhostDragStage: View {
    let guide: GuidedPermissionKind
    let appDisplayName: String
    let bundleURL: URL
    let isStaticPreview: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private var shouldPauseAnimation: Bool {
        reduceMotion || isStaticPreview
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: shouldPauseAnimation)) { context in
            let frame = GhostDragFrame.sample(
                date: context.date,
                isStatic: shouldPauseAnimation
            )

            HStack(spacing: 0) {
                DraggableAppBundleIcon(
                    appDisplayName: appDisplayName,
                    bundleURL: bundleURL
                )
                .frame(width: 128, height: 94)

                GhostDragTrajectoryView(frame: frame)
                    .frame(maxWidth: .infinity)
                    .frame(height: 94)

                SystemSettingsTargetPreview(
                    paneTitle: guide.settingsPaneTitle,
                    appDisplayName: appDisplayName,
                    isTargetHighlighted: frame.isTargetHighlighted
                )
                .frame(width: 162, height: 94)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                StudioTheme.underPageCanvas,
                in: RoundedRectangle(cornerRadius: StudioTheme.controlCornerRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: StudioTheme.controlCornerRadius, style: .continuous)
                    .strokeBorder(
                        StudioTheme.hairline.opacity(colorScheme == .light ? 0.85 : 0.70),
                        lineWidth: 0.75
                    )
            )
        }
    }
}

private struct GhostDragFrame {
    let progress: Double
    let opacity: Double
    let scale: CGFloat
    let isTargetHighlighted: Bool

    static func sample(date: Date, isStatic: Bool) -> GhostDragFrame {
        if isStatic {
            return GhostDragFrame(
                progress: 0.50,
                opacity: 1.0,
                scale: 1.0,
                isTargetHighlighted: false
            )
        }

        let cycle: Double = 2.6
        let phase = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: cycle) / cycle

        if phase < 0.14 {
            let t = phase / 0.14
            return GhostDragFrame(
                progress: 0.0,
                opacity: t,
                scale: 0.90 + 0.10 * t,
                isTargetHighlighted: false
            )
        } else if phase < 0.68 {
            let linear = (phase - 0.14) / 0.54
            let eased = linear < 0.5
                ? 4 * linear * linear * linear
                : 1 - pow(-2 * linear + 2, 3) / 2
            return GhostDragFrame(
                progress: eased,
                opacity: 1.0,
                scale: 1.0,
                isTargetHighlighted: eased > 0.88
            )
        } else if phase < 0.88 {
            return GhostDragFrame(
                progress: 1.0,
                opacity: 1.0,
                scale: 0.95,
                isTargetHighlighted: true
            )
        } else {
            let t = (phase - 0.88) / 0.12
            return GhostDragFrame(
                progress: 1.0,
                opacity: max(0.0, 1.0 - t),
                scale: 0.95,
                isTargetHighlighted: t < 0.45
            )
        }
    }
}

private struct DraggableAppBundleIcon: View {
    let appDisplayName: String
    let bundleURL: URL

    @State private var isHovering = false
    @State private var isPushingCursor = false

    @Environment(\.controlActiveState) private var controlActiveState
    @Environment(\.colorScheme) private var colorScheme

    private var accentColor: Color {
        StudioTheme.activeTint(StudioTheme.cobalt, for: controlActiveState)
    }

    var body: some View {
        let icon = StudioTheme.appIconImage()

        VStack(spacing: 4) {
            Image(nsImage: icon)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 52, height: 52)
                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.32 : 0.16), radius: isHovering ? 5 : 3, y: isHovering ? 3 : 1.5)
                .scaleEffect(isHovering ? 1.05 : 1.0)
                .offset(y: isHovering ? -1.5 : 0)

            Text(appDisplayName)
                .font(.system(size: 10.5, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.84)
                .padding(.horizontal, 5)

            Text("Drag icon")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(isHovering ? accentColor : .secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(StudioTheme.controlSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(
                    isHovering ? accentColor.opacity(0.85) : accentColor.opacity(0.42),
                    style: StrokeStyle(lineWidth: 1.25, dash: [4, 3])
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .animation(.easeOut(duration: 0.14), value: isHovering)
        .onHover { hovering in
            isHovering = hovering
            updateHandCursor(hovering: hovering)
        }
        .onDisappear {
            updateHandCursor(hovering: false)
        }
        .onDrag {
            NSItemProvider(object: bundleURL as NSURL)
        } preview: {
            HStack(spacing: 7) {
                Image(nsImage: icon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 28, height: 28)
                Text(appDisplayName)
                    .font(.system(size: 12, weight: .semibold))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                StudioTheme.controlSurface,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(StudioTheme.hairline, lineWidth: 0.75)
            )
        }
        .help("Drag \(appDisplayName) into System Settings Privacy & Security")
        .accessibilityLabel("Draggable \(appDisplayName) application icon")
    }

    private func updateHandCursor(hovering: Bool) {
        if hovering && !isPushingCursor {
            NSCursor.openHand.push()
            isPushingCursor = true
        } else if !hovering && isPushingCursor {
            NSCursor.pop()
            isPushingCursor = false
        }
    }
}

private struct GhostDragTrajectoryView: View {
    let frame: GhostDragFrame

    @Environment(\.controlActiveState) private var controlActiveState
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let accent = StudioTheme.activeTint(StudioTheme.cobalt, for: controlActiveState)

        GeometryReader { geo in
            let start = CGPoint(x: 10, y: geo.size.height * 0.56)
            let end = CGPoint(x: max(20, geo.size.width - 10), y: geo.size.height * 0.56)
            let control = CGPoint(x: geo.size.width * 0.5, y: geo.size.height * 0.16)
            let point = quadraticBezierPoint(t: frame.progress, start: start, control: control, end: end)

            ZStack {
                Path { path in
                    path.move(to: start)
                    path.addQuadCurve(to: end, control: control)
                }
                .stroke(
                    accent.opacity(colorScheme == .light ? 0.42 : 0.52),
                    style: StrokeStyle(lineWidth: 1.4, lineCap: .round, dash: [3.5, 3.5])
                )

                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(accent.opacity(0.70))
                    .position(x: end.x - 1, y: end.y)

                ZStack(alignment: .bottomTrailing) {
                    Image(nsImage: StudioTheme.appIconImage())
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 22, height: 22)
                        .shadow(color: Color.black.opacity(0.18), radius: 2.5, y: 1.5)

                    Image(systemName: "cursorarrow")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(colorScheme == .dark ? Color.white : Color.black)
                        .shadow(color: (colorScheme == .dark ? Color.black : Color.white).opacity(0.85), radius: 1, y: 0.5)
                        .offset(x: 5, y: 5)
                }
                .scaleEffect(frame.scale)
                .opacity(frame.opacity * 0.92)
                .position(point)
            }
        }
        .accessibilityHidden(true)
    }

    private func quadraticBezierPoint(t: Double, start: CGPoint, control: CGPoint, end: CGPoint) -> CGPoint {
        let inv = 1.0 - t
        let x = inv * inv * start.x + 2 * inv * t * control.x + t * t * end.x
        let y = inv * inv * start.y + 2 * inv * t * control.y + t * t * end.y
        return CGPoint(x: x, y: y)
    }
}

private struct SystemSettingsTargetPreview: View {
    let paneTitle: String
    let appDisplayName: String
    let isTargetHighlighted: Bool

    @Environment(\.controlActiveState) private var controlActiveState
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let accent = StudioTheme.activeTint(StudioTheme.cobalt, for: controlActiveState)

        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(paneTitle)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }

            VStack(spacing: 4) {
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .fill(Color.primary.opacity(0.14))
                        .frame(width: 11, height: 11)
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(Color.primary.opacity(0.14))
                        .frame(width: 48, height: 5)
                    Spacer(minLength: 0)
                    miniSwitch(isOn: false, accent: accent)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3.5)

                HStack(spacing: 5) {
                    Image(nsImage: StudioTheme.appIconImage())
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 12, height: 12)
                    Text(appDisplayName)
                        .font(.system(size: 9, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                    miniSwitch(isOn: isTargetHighlighted, accent: StudioTheme.emerald)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3.5)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(accent.opacity(isTargetHighlighted ? 0.18 : 0.09))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(
                            accent.opacity(isTargetHighlighted ? 0.85 : 0.45),
                            style: StrokeStyle(lineWidth: 0.9, dash: isTargetHighlighted ? [] : [3, 2])
                        )
                )
            }
            .padding(4)
            .background(
                StudioTheme.controlSurface,
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(StudioTheme.hairline.opacity(0.85), lineWidth: 0.65)
            )

            HStack(spacing: 0) {
                Image(systemName: "plus")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(accent)
                    .frame(width: 18, height: 14)

                Rectangle()
                    .fill(StudioTheme.hairline)
                    .frame(width: 0.65, height: 9)

                Image(systemName: "minus")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 14)
            }
            .background(
                StudioTheme.controlSurface,
                in: RoundedRectangle(cornerRadius: 4, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(StudioTheme.hairline.opacity(0.9), lineWidth: 0.65)
            )
        }
        .animation(.easeOut(duration: 0.16), value: isTargetHighlighted)
        .accessibilityHidden(true)
    }

    private func miniSwitch(isOn: Bool, accent: Color) -> some View {
        ZStack(alignment: isOn ? .trailing : .leading) {
            Capsule()
                .fill(isOn ? accent : Color.primary.opacity(colorScheme == .dark ? 0.18 : 0.14))
                .frame(width: 18, height: 10)
            Circle()
                .fill(Color.white)
                .frame(width: 8, height: 8)
                .padding(1)
                .shadow(color: Color.black.opacity(0.18), radius: 0.5, y: 0.5)
        }
    }
}
