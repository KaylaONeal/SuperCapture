import AppKit
import SuperCaptureCore
import SwiftUI

public struct SettingsView: View {
    @ObservedObject public var store: PreferencesStore
    public let channel: DistributionChannel
    public let entitlementState: EntitlementState
    public let failedHotkeyActions: Set<HotkeyAction>
    public let launchAtLoginStatus: LaunchAtLoginStatus
    public let launchAtLoginError: String?
    public let onSelectAutoSaveFolder: () -> Void
    public let onExportPalette: () -> Void
    public let onImportPalette: () -> Void
    public let onOpenPermissions: () -> Void
    public let onOpenPaywall: () -> Void
    public let onPurgeHistory: () -> Void
    public let onHotkeyRecordingChanged: (Bool) -> Void
    public let onToggleLaunchAtLogin: (Bool) -> Void
    public let onOpenLoginItemsSettings: () -> Void
    public let onRefreshLaunchAtLogin: () -> Void

    @State private var selectedSection: SettingsSection?
    @State private var newIgnoredBundleID = ""
    @State private var newPrivacyBundleID = ""
    @State private var showPurgeConfirm = false
    @State private var recordingAction: HotkeyAction?
    @State private var hotkeyStatusNotice: String?
    @State private var hotkeyStatusIsError = false

    public enum SettingsSection: String, CaseIterable, Identifiable, Sendable {
        case general = "General"
        case capture = "Capture & Loupe"
        case hotkeys = "Hotkeys"
        case output = "Output & Privacy"
        case palette = "Palette"
        case edition = "Edition & Pro"

        public var id: String { rawValue }

        var symbol: String {
            switch self {
            case .general: "slider.horizontal.3"
            case .capture: "viewfinder"
            case .hotkeys: "keyboard"
            case .output: "externaldrive"
            case .palette: "paintpalette"
            case .edition: "sparkles"
            }
        }

        var iconTint: Color {
            switch self {
            case .general: Color(nsColor: .systemGray)
            case .capture: StudioTheme.cobalt
            case .hotkeys: Color.indigo
            case .output: StudioTheme.emerald
            case .palette: StudioTheme.amber
            case .edition: StudioTheme.cobalt
            }
        }
    }

    public init(
        store: PreferencesStore,
        channel: DistributionChannel,
        entitlementState: EntitlementState,
        initialSection: SettingsSection = .general,
        failedHotkeyActions: Set<HotkeyAction> = [],
        launchAtLoginStatus: LaunchAtLoginStatus = .disabled,
        launchAtLoginError: String? = nil,
        onSelectAutoSaveFolder: @escaping () -> Void,
        onExportPalette: @escaping () -> Void,
        onImportPalette: @escaping () -> Void,
        onOpenPermissions: @escaping () -> Void,
        onOpenPaywall: @escaping () -> Void,
        onPurgeHistory: @escaping () -> Void,
        onHotkeyRecordingChanged: @escaping (Bool) -> Void = { _ in },
        onToggleLaunchAtLogin: @escaping (Bool) -> Void = { _ in },
        onOpenLoginItemsSettings: @escaping () -> Void = {},
        onRefreshLaunchAtLogin: @escaping () -> Void = {}
    ) {
        self.store = store
        self.channel = channel
        self.entitlementState = entitlementState
        self._selectedSection = State(initialValue: initialSection)
        self.failedHotkeyActions = failedHotkeyActions
        self.launchAtLoginStatus = launchAtLoginStatus
        self.launchAtLoginError = launchAtLoginError
        self.onSelectAutoSaveFolder = onSelectAutoSaveFolder
        self.onExportPalette = onExportPalette
        self.onImportPalette = onImportPalette
        self.onOpenPermissions = onOpenPermissions
        self.onOpenPaywall = onOpenPaywall
        self.onPurgeHistory = onPurgeHistory
        self.onHotkeyRecordingChanged = onHotkeyRecordingChanged
        self.onToggleLaunchAtLogin = onToggleLaunchAtLogin
        self.onOpenLoginItemsSettings = onOpenLoginItemsSettings
        self.onRefreshLaunchAtLogin = onRefreshLaunchAtLogin
    }

    public var body: some View {
        NavigationSplitView {
            List(SettingsSection.allCases, selection: $selectedSection) { section in
                HStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(section.iconTint.gradient)
                            .frame(width: 22, height: 22)
                        Image(systemName: section.symbol)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    Text(section.rawValue)
                        .font(.system(size: 13))
                        .lineLimit(1)
                }
                .padding(.vertical, 2)
                .tag(section)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 175, ideal: 190, max: 215)
        } detail: {
            detailContent(for: selectedSection ?? .general)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle((selectedSection ?? .general).rawValue)
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 620, minHeight: 440)
        .onChange(of: recordingAction) { _, newValue in
            onHotkeyRecordingChanged(newValue != nil)
        }
        .onChange(of: selectedSection) { _, newSection in
            if newSection != .hotkeys {
                stopHotkeyRecording()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { notification in
            if let window = notification.object as? NSWindow,
               window.title == "SuperCapture Settings" || window.isKeyWindow {
                stopHotkeyRecording()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)) { _ in
            stopHotkeyRecording()
        }
        .onAppear {
            onRefreshLaunchAtLogin()
        }
        .onDisappear {
            if recordingAction != nil {
                recordingAction = nil
                onHotkeyRecordingChanged(false)
            }
        }
        .confirmationDialog(
            "Purge All Local History?",
            isPresented: $showPurgeConfirm,
            titleVisibility: .visible
        ) {
            Button("Purge History", role: .destructive, action: onPurgeHistory)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("All stored capture images and annotation sidecars will be permanently removed from disk.")
        }
    }

    @ViewBuilder
    private func detailContent(for section: SettingsSection) -> some View {
        switch section {
        case .general: generalTab
        case .capture: captureTab
        case .hotkeys: hotkeysTab
        case .output: outputTab
        case .palette: paletteTab
        case .edition: editionTab
        }
    }

    private var generalTab: some View {
        Form {
            Section("Startup") {
                Toggle(
                    "Launch SuperCapture at login",
                    isOn: Binding(
                        get: { launchAtLoginStatus.isEffectivelyEnabled },
                        set: { onToggleLaunchAtLogin($0) }
                    )
                )
                .disabled(!launchAtLoginStatus.canToggle)

                if launchAtLoginStatus == .requiresApproval {
                    HStack(spacing: 8) {
                        StudioStatusPill(
                            "Approval Needed",
                            icon: "exclamationmark.triangle",
                            tint: StudioTheme.amber
                        )
                        Spacer()
                        Button("Open Login Items…", action: onOpenLoginItemsSettings)
                    }
                }

                if case let .unavailable(reason) = launchAtLoginStatus {
                    Text(reason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let errorMessage = launchAtLoginError {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(StudioTheme.crimson)
                }
            }

            Section {
                Picker("Theme", selection: $store.preferences.appearance) {
                    Text("Follow System").tag(AppearanceMode.system)
                    Text("Light").tag(AppearanceMode.light)
                    Text("Dark").tag(AppearanceMode.dark)
                }
                .pickerStyle(.segmented)
                .onChange(of: store.preferences.appearance) { _, newValue in
                    StudioTheme.applyAppearance(newValue)
                }
            } header: {
                Text("Appearance")
            } footer: {
                Text("Utility windows adapt to system appearance. The Annotation Studio keeps a neutral darkroom canvas for accurate Display P3 color review.")
            }

            Section("Menu Bar Mouse Actions") {
                trayActionPicker("Left Click", selection: $store.preferences.trayMouseBindings.leftClick)
                trayActionPicker("Right Click", selection: $store.preferences.trayMouseBindings.rightClick)
                trayActionPicker("Middle Click", selection: $store.preferences.trayMouseBindings.middleClick)
                trayActionPicker("Option + Click", selection: $store.preferences.trayMouseBindings.optionLeftClick)
            }

            Section("System Access") {
                LabeledContent {
                    Button("Open Guide…", action: onOpenPermissions)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Permissions & Privacy")
                        Text("Verify Screen Recording and edition-specific access")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var captureTab: some View {
        Form {
            Section("Capture Defaults") {
                Picker("Dimension Unit", selection: $store.preferences.preferredUnit) {
                    Text("Physical Pixels (px)").tag(SizeUnit.pixels)
                    Text("Logical Points (dip)").tag(SizeUnit.points)
                }

                Stepper(value: $store.preferences.delaySeconds, in: 1...30) {
                    HStack {
                        Text("Delayed Capture")
                        Spacer()
                        Text("\(store.preferences.delaySeconds) s")
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle("Include cursor in capture", isOn: $store.preferences.autoSave.defaultIncludeCursor)
                Toggle("Include macOS window shadow", isOn: $store.preferences.autoSave.defaultIncludeShadow)

                HStack(spacing: 12) {
                    Text("Export Corner Radius")
                    Slider(value: $store.preferences.autoSave.defaultCornerRadius, in: 0...28, step: 2)
                    Text("\(Int(store.preferences.autoSave.defaultCornerRadius)) pt")
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }
            }

            Section("Magnifier Loupe") {
                Toggle("Hide magnifier during capture", isOn: $store.preferences.magnifier.isHidden)

                Picker("Loupe Shape", selection: $store.preferences.magnifier.shape) {
                    Text("Rounded Square").tag(MagnifierShape.roundedSquare)
                    Text("Circle").tag(MagnifierShape.circle)
                }
                .disabled(store.preferences.magnifier.isHidden)

                Picker("Magnification", selection: $store.preferences.magnifier.zoomFactor) {
                    Text("4×").tag(4)
                    Text("8×").tag(8)
                    Text("12×").tag(12)
                }
                .pickerStyle(.segmented)
                .disabled(store.preferences.magnifier.isHidden)

                Picker("Color Readout", selection: $store.preferences.magnifier.colorFormat) {
                    Text("HEX").tag(ColorReadoutFormat.hex)
                    Text("RGB").tag(ColorReadoutFormat.rgb)
                    Text("HSL").tag(ColorReadoutFormat.hsl)
                }
                .pickerStyle(.segmented)
                .disabled(store.preferences.magnifier.isHidden)

                Toggle("Show pixel crosshair", isOn: $store.preferences.magnifier.showCrosshair)
                    .disabled(store.preferences.magnifier.isHidden)
                Toggle("Show pixel coordinates", isOn: $store.preferences.magnifier.showCoordinates)
                    .disabled(store.preferences.magnifier.isHidden)
            }
        }
        .formStyle(.grouped)
    }

    private var hotkeysTab: some View {
        Form {
            Section {
                ForEach(HotkeyAction.allCases, id: \.self) { action in
                    HStack(spacing: 8) {
                        Text(hotkeyLabel(action))
                        Spacer()
                        if failedHotkeyActions.contains(action) {
                            StudioStatusPill(
                                "System Conflict",
                                icon: "exclamationmark.triangle",
                                tint: StudioTheme.amber
                            )
                            .help("Another application or macOS shortcut is already using this combination")
                        }
                        HotkeyRecorderControl(
                            binding: store.preferences.hotkeys[action],
                            isRecording: recordingAction == action,
                            actionLabel: hotkeyLabel(action),
                            onToggleRecording: { toggleHotkeyRecording(for: action) },
                            onCancelRecording: { cancelHotkeyRecording(for: action) },
                            onAssign: { combo in assignHotkey(combo, to: action) },
                            onClear: { clearHotkey(action) },
                            onValidationError: { message in
                                hotkeyStatusIsError = true
                                hotkeyStatusNotice = "\(hotkeyLabel(action)): \(message)"
                            }
                        )
                    }
                }

                if let notice = hotkeyStatusNotice {
                    HStack(spacing: 6) {
                        Image(systemName: hotkeyStatusIsError ? "exclamationmark.circle.fill" : "info.circle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(hotkeyStatusIsError ? StudioTheme.crimson : StudioTheme.amber)
                        Text(notice)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            hotkeyStatusNotice = nil
                            hotkeyStatusIsError = false
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                        .help("Dismiss notice")
                    }
                }

                HStack {
                    Text("Click any shortcut to record. Press Delete to clear or Esc to cancel.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Reset Defaults") {
                        resetDefaultHotkeys()
                    }
                    .disabled(store.preferences.hotkeys == AppPreferences.defaultHotkeys)
                }
            } header: {
                Text("Global Shortcuts")
            } footer: {
                Text("Registered via sandbox-safe Carbon global hotkeys. Works across apps without Accessibility access.")
            }

            Section {
                HStack(spacing: 8) {
                    TextField("Bundle ID (e.g. com.apple.Terminal)", text: $newIgnoredBundleID)
                        .onSubmit { addIgnoredBundleID() }
                    Button("Add", action: addIgnoredBundleID)
                        .disabled(newIgnoredBundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if store.preferences.ignoredHotkeyBundleIDs.isEmpty {
                    Text("No ignored applications. Global shortcuts stay active everywhere.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(store.preferences.ignoredHotkeyBundleIDs).sorted(), id: \.self) { bundleID in
                        HStack {
                            Text(bundleID)
                                .font(.system(size: 12, design: .monospaced))
                            Spacer()
                            Button(role: .destructive) {
                                store.preferences.ignoredHotkeyBundleIDs.remove(bundleID)
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Remove \(bundleID)")
                        }
                    }
                }
            } header: {
                Text("Ignore Global Hotkeys In Applications")
            }

            if DistributionPolicy.isSupported(.eventTapHotCorners, in: channel) {
                Section("Hot Corners (Direct Edition)") {
                    ForEach(HotCornerPosition.allCases, id: \.self) { corner in
                        Picker(corner.displayName, selection: Binding(
                            get: { store.preferences.hotCorners[corner] ?? HotCornerAction.none },
                            set: { store.preferences.hotCorners[corner] = $0 }
                        )) {
                            ForEach(HotCornerAction.allCases, id: \.self) { action in
                                Text(action.displayName).tag(action)
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var outputTab: some View {
        Form {
            Section("Auto Save & Export") {
                Toggle("Automatically save every capture", isOn: $store.preferences.autoSave.autoSaveEnabled)
                Toggle("Also quick-save when copying to clipboard", isOn: $store.preferences.quickSaveOnCopy)

                LabeledContent("Destination Folder") {
                    HStack(spacing: 8) {
                        Text(displayFolderPath)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: 210, alignment: .trailing)
                            .help(store.preferences.autoSave.fallbackDirectoryPath ?? "No auto-save folder selected")
                        Button("Choose…", action: onSelectAutoSaveFolder)
                    }
                }

                TextField("Filename Template", text: $store.preferences.autoSave.filenameTemplate)
                    .font(.system(size: 12, design: .monospaced))

                Picker("Export Format", selection: $store.preferences.autoSave.format) {
                    Text("PNG (Lossless, ICC Preserved)").tag(ExportImageFormat.png)
                    Text("JPEG").tag(ExportImageFormat.jpeg)
                    Text("HEIC").tag(ExportImageFormat.heic)
                }
            }

            Section("Capture History & Privacy") {
                Stepper(value: $store.preferences.autoSave.historyRetentionDays, in: 1...365) {
                    HStack {
                        Text("Retention Period")
                        Spacer()
                        Text("\(store.preferences.autoSave.historyRetentionDays) days")
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }

                Stepper(value: $store.preferences.autoSave.historyMaxEntries, in: 10...1000, step: 10) {
                    HStack {
                        Text("Maximum Entries")
                        Spacer()
                        Text("\(store.preferences.autoSave.historyMaxEntries)")
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 8) {
                    TextField("Exclude app bundle ID from history", text: $newPrivacyBundleID)
                        .onSubmit { addPrivacyBundleID() }
                    Button("Add", action: addPrivacyBundleID)
                        .disabled(newPrivacyBundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if !store.preferences.autoSave.privacyExcludedBundleIDs.isEmpty {
                    ForEach(Array(store.preferences.autoSave.privacyExcludedBundleIDs).sorted(), id: \.self) { bundleID in
                        HStack {
                            Text(bundleID)
                                .font(.system(size: 12, design: .monospaced))
                            Spacer()
                            Button(role: .destructive) {
                                store.preferences.autoSave.privacyExcludedBundleIDs.remove(bundleID)
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Remove \(bundleID)")
                        }
                    }
                }

                HStack {
                    Text("Excluded apps: \(store.preferences.autoSave.privacyExcludedBundleIDs.count)")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Purge Local History…", role: .destructive) {
                        showPurgeConfirm = true
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var paletteTab: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    DraggableColorSwatchStrip(
                        palette: $store.preferences.palette,
                        activeTool: .rectangle,
                        onDarkSurface: false,
                        onSelectColor: { _ in }
                    )
                    .padding(.vertical, 4)

                    Text("Drag swatches to reorder. Scroll vertically over any swatch to fine-tune its opacity.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 8) {
                    Button("Export JSON…", action: onExportPalette)
                    Button("Import JSON…", action: onImportPalette)
                    Spacer()
                    Button("Reset Defaults") {
                        store.preferences.palette = ColorPalette()
                    }
                }
            } header: {
                Text("Studio Annotation Palette")
            } footer: {
                Text("Colors are stored in Display P3 and shared across all annotation tools.")
            }
        }
        .formStyle(.grouped)
    }

    private var editionTab: some View {
        Form {
            Section("SuperCapture Pro") {
                HStack(spacing: 12) {
                    Image(nsImage: StudioTheme.appIconImage())
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 36, height: 36)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                    VStack(alignment: .leading, spacing: 2) {
                        Text(entitlementSummary)
                            .font(.system(size: 13, weight: .semibold))
                        Text(channel.displayName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button("Manage Plan…", action: onOpenPaywall)
                        .buttonStyle(.borderedProminent)
                        .tint(StudioTheme.cobalt)
                }
                .padding(.vertical, 2)
            }

            Section("Edition Capabilities") {
                capabilityRow("App Sandbox", value: channel == .macAppStore ? "Enabled (MAS)" : "Disabled (Direct)", available: true)
                capabilityRow(
                    "Sub-Control UI Element Snapping",
                    value: DistributionPolicy.isSupported(.accessibilityElementHierarchy, in: channel) ? "Available" : "Direct Only",
                    available: DistributionPolicy.isSupported(.accessibilityElementHierarchy, in: channel)
                )
                capabilityRow(
                    "Global Hot Corners",
                    value: DistributionPolicy.isSupported(.eventTapHotCorners, in: channel) ? "Available" : "Direct Only",
                    available: DistributionPolicy.isSupported(.eventTapHotCorners, in: channel)
                )
                capabilityRow(
                    "Embedded CLI (supercapture)",
                    value: DistributionPolicy.isSupported(.cliAutomation, in: channel) ? "Embedded" : "Direct Only",
                    available: DistributionPolicy.isSupported(.cliAutomation, in: channel)
                )
            }
        }
        .formStyle(.grouped)
    }

    private func capabilityRow(_ title: String, value: String, available: Bool) -> some View {
        LabeledContent(title) {
            StudioStatusPill(
                value,
                icon: available ? "checkmark" : "lock",
                tint: available ? StudioTheme.emerald : .secondary
            )
        }
    }

    private var displayFolderPath: String {
        guard let raw = store.preferences.autoSave.fallbackDirectoryPath, !raw.isEmpty else {
            return "Not selected"
        }
        return (raw as NSString).abbreviatingWithTildeInPath
    }

    private var entitlementSummary: String {
        switch entitlementState {
        case let .trialActive(days, _): "14-Day Trial (\(days)d remaining)"
        case .trialExpired: "Core Free Active (Trial Ended)"
        case .proYearly: "Pro Yearly ($3.99/yr)"
        case .proLifetime: "Pro Lifetime ($9.99)"
        }
    }

    private func addIgnoredBundleID() {
        let cleaned = newIgnoredBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        store.preferences.ignoredHotkeyBundleIDs.insert(cleaned)
        newIgnoredBundleID = ""
    }

    private func addPrivacyBundleID() {
        let cleaned = newPrivacyBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        store.preferences.autoSave.privacyExcludedBundleIDs.insert(cleaned)
        newPrivacyBundleID = ""
    }

    private func trayActionPicker(_ label: String, selection: Binding<TrayClickAction>) -> some View {
        Picker(label, selection: selection) {
            ForEach(TrayClickAction.allCases, id: \.self) { action in
                Text(action.displayName).tag(action)
            }
        }
    }

    private func toggleHotkeyRecording(for action: HotkeyAction) {
        if recordingAction == action {
            recordingAction = nil
        } else {
            hotkeyStatusNotice = nil
            hotkeyStatusIsError = false
            recordingAction = action
        }
    }

    private func cancelHotkeyRecording(for action: HotkeyAction) {
        if recordingAction == action {
            recordingAction = nil
        }
    }

    private func stopHotkeyRecording() {
        if recordingAction != nil {
            recordingAction = nil
        }
    }

    private func assignHotkey(_ combo: KeyCombo, to action: HotkeyAction) {
        let outcome = HotkeyRouter.assign(combo, to: action, in: store.preferences.hotkeys)
        store.preferences.hotkeys = outcome.updatedHotkeys
        recordingAction = nil
        if let displaced = outcome.displacedAction {
            hotkeyStatusIsError = false
            hotkeyStatusNotice = "Moved \(combo.displayLabel) from \(hotkeyLabel(displaced)) to \(hotkeyLabel(action))."
        } else {
            hotkeyStatusNotice = nil
            hotkeyStatusIsError = false
        }
    }

    private func clearHotkey(_ action: HotkeyAction) {
        store.preferences.hotkeys = HotkeyRouter.clear(action, in: store.preferences.hotkeys)
        if recordingAction == action {
            recordingAction = nil
        }
        hotkeyStatusNotice = nil
        hotkeyStatusIsError = false
    }

    private func resetDefaultHotkeys() {
        store.preferences.hotkeys = AppPreferences.defaultHotkeys
        recordingAction = nil
        hotkeyStatusNotice = nil
        hotkeyStatusIsError = false
    }

    private func hotkeyLabel(_ action: HotkeyAction) -> String {
        switch action {
        case .captureRegion: "Region Capture"
        case .captureActiveWindow: "Active Window Capture"
        case .delayedCapture: "Delayed Capture"
        case .repeatLastCapture: "Repeat Last Capture"
        case .pinClipboard: "Pin Clipboard"
        case .openWhiteboard: "Whiteboard Mode"
        case .openTransparentWhiteboard: "Transparent Whiteboard"
        case .superSnip: "Super-Snip"
        case .ocrCapture: "Extract Text (OCR)"
        case .qrCapture: "Decode Barcode / QR"
        case .togglePinsVisibility: "Hide / Show All Pins"
        case .toggleSoloMode: "Toggle Solo Pin"
        case .openHistory: "Open Capture History"
        }
    }
}
