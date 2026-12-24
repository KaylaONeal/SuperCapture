import AppKit
import SuperCaptureCore
import SwiftUI

public struct SettingsView: View {
    @ObservedObject public var store: PreferencesStore
    public let channel: DistributionChannel
    public let entitlementState: EntitlementState
    public let onSelectAutoSaveFolder: () -> Void
    public let onExportPalette: () -> Void
    public let onImportPalette: () -> Void
    public let onOpenPermissions: () -> Void
    public let onOpenPaywall: () -> Void
    public let onPurgeHistory: () -> Void

    @State private var newIgnoredBundleID = ""
    @State private var newPrivacyBundleID = ""

    public init(
        store: PreferencesStore,
        channel: DistributionChannel,
        entitlementState: EntitlementState,
        onSelectAutoSaveFolder: @escaping () -> Void,
        onExportPalette: @escaping () -> Void,
        onImportPalette: @escaping () -> Void,
        onOpenPermissions: @escaping () -> Void,
        onOpenPaywall: @escaping () -> Void,
        onPurgeHistory: @escaping () -> Void
    ) {
        self.store = store
        self.channel = channel
        self.entitlementState = entitlementState
        self.onSelectAutoSaveFolder = onSelectAutoSaveFolder
        self.onExportPalette = onExportPalette
        self.onImportPalette = onImportPalette
        self.onOpenPermissions = onOpenPermissions
        self.onOpenPaywall = onOpenPaywall
        self.onPurgeHistory = onPurgeHistory
    }

    public var body: some View {
        TabView {
            generalTab
                .tabItem { Label("General", systemImage: "slider.horizontal.3") }
            captureTab
                .tabItem { Label("Capture & Loupe", systemImage: "viewfinder") }
            hotkeysTab
                .tabItem { Label("Hotkeys", systemImage: "keyboard") }
            outputTab
                .tabItem { Label("Output & Privacy", systemImage: "externaldrive") }
            paletteTab
                .tabItem { Label("Palette", systemImage: "paintpalette") }
            editionTab
                .tabItem { Label("Edition & Pro", systemImage: "sparkles") }
        }
        .padding(16)
        .frame(width: 600, height: 470)
    }

    private var generalTab: some View {
        Form {
            Picker("Appearance", selection: $store.preferences.appearance) {
                Text("Follow System").tag(AppearanceMode.system)
                Text("Light").tag(AppearanceMode.light)
                Text("Dark").tag(AppearanceMode.dark)
            }
            .onChange(of: store.preferences.appearance) { _, newValue in
                StudioTheme.applyAppearance(newValue)
            }

            Section("Menu Bar Icon Mouse Actions") {
                trayActionPicker("Left Click", selection: $store.preferences.trayMouseBindings.leftClick)
                trayActionPicker("Right Click", selection: $store.preferences.trayMouseBindings.rightClick)
                trayActionPicker("Middle Click", selection: $store.preferences.trayMouseBindings.middleClick)
                trayActionPicker("Option + Click", selection: $store.preferences.trayMouseBindings.optionLeftClick)
            }

            Section("Permissions") {
                HStack {
                    Text("Review Screen Recording and edition permissions")
                    Spacer()
                    Button("Open Permissions Guide", action: onOpenPermissions)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var captureTab: some View {
        Form {
            Picker("Default Region Size Unit", selection: $store.preferences.preferredUnit) {
                Text("Physical Pixels (px)").tag(SizeUnit.pixels)
                Text("Logical Points (dip)").tag(SizeUnit.points)
            }

            Stepper("Delayed Capture: \(store.preferences.delaySeconds)s", value: $store.preferences.delaySeconds, in: 1...30)
            Toggle("Include cursor by default", isOn: $store.preferences.autoSave.defaultIncludeCursor)
            Toggle("Include window shadow by default", isOn: $store.preferences.autoSave.defaultIncludeShadow)
            HStack {
                Text("Default Corner Radius")
                Slider(value: $store.preferences.autoSave.defaultCornerRadius, in: 0...28, step: 2)
                Text("\(Int(store.preferences.autoSave.defaultCornerRadius)) pt")
                    .monospacedDigit()
                    .frame(width: 44, alignment: .trailing)
            }

            Section("Magnifier Loupe") {
                Toggle("Hide magnifier during capture", isOn: $store.preferences.magnifier.isHidden)
                Picker("Loupe Shape", selection: $store.preferences.magnifier.shape) {
                    Text("Rounded Square").tag(MagnifierShape.roundedSquare)
                    Text("Circle").tag(MagnifierShape.circle)
                }
                Picker("Zoom", selection: $store.preferences.magnifier.zoomFactor) {
                    Text("4×").tag(4)
                    Text("8×").tag(8)
                    Text("12×").tag(12)
                }
                Picker("Color Readout", selection: $store.preferences.magnifier.colorFormat) {
                    Text("HEX").tag(ColorReadoutFormat.hex)
                    Text("RGB").tag(ColorReadoutFormat.rgb)
                    Text("HSL").tag(ColorReadoutFormat.hsl)
                }
                Toggle("Show crosshair", isOn: $store.preferences.magnifier.showCrosshair)
                Toggle("Show pixel coordinates", isOn: $store.preferences.magnifier.showCoordinates)
            }
        }
        .formStyle(.grouped)
    }

    private var hotkeysTab: some View {
        Form {
            Section("Global Shortcuts (Sandbox-Safe Carbon Registration)") {
                ForEach(HotkeyAction.allCases, id: \.self) { action in
                    HStack {
                        Text(hotkeyLabel(action))
                        Spacer()
                        Text(store.preferences.hotkeys[action]?.displayLabel ?? "Unassigned")
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }

            Section("Ignore Global Hotkeys In Applications") {
                HStack {
                    TextField("Bundle ID (e.g. com.apple.Terminal)", text: $newIgnoredBundleID)
                    Button("Add") {
                        let cleaned = newIgnoredBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !cleaned.isEmpty else { return }
                        store.preferences.ignoredHotkeyBundleIDs.insert(cleaned)
                        newIgnoredBundleID = ""
                    }
                }
                ForEach(Array(store.preferences.ignoredHotkeyBundleIDs).sorted(), id: \.self) { bundleID in
                    HStack {
                        Text(bundleID)
                            .font(.system(size: 12, design: .monospaced))
                        Spacer()
                        Button(role: .destructive) {
                            store.preferences.ignoredHotkeyBundleIDs.remove(bundleID)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if DistributionPolicy.isSupported(.eventTapHotCorners, in: channel) {
                Section("Hot Corners (Direct Full Edition)") {
                    ForEach(HotCornerPosition.allCases, id: \.self) { corner in
                        Picker(corner.rawValue, selection: Binding(
                            get: { store.preferences.hotCorners[corner] ?? HotCornerAction.none },
                            set: { store.preferences.hotCorners[corner] = $0 }
                        )) {
                            ForEach(HotCornerAction.allCases, id: \.self) { action in
                                Text(action.rawValue).tag(action)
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
            Section("Auto Save & Quick Save") {
                Toggle("Automatically save every capture", isOn: $store.preferences.autoSave.autoSaveEnabled)
                Toggle("Quick save when copying to clipboard", isOn: $store.preferences.quickSaveOnCopy)
                HStack {
                    Text("Folder")
                    Spacer()
                    Text(store.preferences.autoSave.fallbackDirectoryPath ?? "Not selected")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Button("Choose…", action: onSelectAutoSaveFolder)
                }
                TextField("Filename Template", text: $store.preferences.autoSave.filenameTemplate)
                Picker("Export Format", selection: $store.preferences.autoSave.format) {
                    Text("PNG (Lossless, ICC Preserved)").tag(ExportImageFormat.png)
                    Text("JPEG").tag(ExportImageFormat.jpeg)
                    Text("HEIC").tag(ExportImageFormat.heic)
                }
            }

            Section("Capture History & Privacy") {
                Stepper("Keep history for \(store.preferences.autoSave.historyRetentionDays) days", value: $store.preferences.autoSave.historyRetentionDays, in: 1...365)
                Stepper("Maximum entries: \(store.preferences.autoSave.historyMaxEntries)", value: $store.preferences.autoSave.historyMaxEntries, in: 10...1000, step: 10)

                HStack {
                    TextField("Exclude app bundle ID from history", text: $newPrivacyBundleID)
                    Button("Add") {
                        let cleaned = newPrivacyBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !cleaned.isEmpty else { return }
                        store.preferences.autoSave.privacyExcludedBundleIDs.insert(cleaned)
                        newPrivacyBundleID = ""
                    }
                }
                HStack {
                    Text("Excluded apps: \(store.preferences.autoSave.privacyExcludedBundleIDs.count)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Purge Local History Now", role: .destructive, action: onPurgeHistory)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var paletteTab: some View {
        Form {
            Section("Customizable & Sharable Palette") {
                Text("Drag swatches to reorder. Scroll over any swatch to adjust its opacity.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                DraggableColorSwatchStrip(
                    palette: $store.preferences.palette,
                    activeTool: .rectangle,
                    onSelectColor: { _ in }
                )
                .padding(.vertical, 6)
                HStack {
                    Button("Export Palette JSON…", action: onExportPalette)
                    Button("Import Palette JSON…", action: onImportPalette)
                    Spacer()
                    Button("Reset Palette") {
                        store.preferences.palette = ColorPalette()
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var editionTab: some View {
        Form {
            Section("Distribution Channel") {
                LabeledContent("Build", value: channel.displayName)
                LabeledContent("App Sandbox", value: channel == .macAppStore ? "Enabled (MAS)" : "Disabled (Direct Full)")
                LabeledContent("Hierarchy UI Element Detection", value: DistributionPolicy.isSupported(.accessibilityElementHierarchy, in: channel) ? "Available" : "Direct Edition Only")
                LabeledContent("Global Hot Corners", value: DistributionPolicy.isSupported(.eventTapHotCorners, in: channel) ? "Available" : "Direct Edition Only")
                LabeledContent("CLI Automation (`supercapture`)", value: DistributionPolicy.isSupported(.cliAutomation, in: channel) ? "Embedded" : "Direct Edition Only")
            }

            Section("SuperCapture Pro") {
                HStack {
                    Text(entitlementSummary)
                    Spacer()
                    Button("Manage Plan…", action: onOpenPaywall)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var entitlementSummary: String {
        switch entitlementState {
        case let .trialActive(days, _): "14-Day Trial (\(days) days remaining)"
        case .trialExpired: "Trial Expired (Core Free Active)"
        case .proYearly: "Pro Yearly ($3.99/yr)"
        case .proLifetime: "Pro Lifetime ($9.99)"
        }
    }

    private func trayActionPicker(_ label: String, selection: Binding<TrayClickAction>) -> some View {
        Picker(label, selection: selection) {
            ForEach(TrayClickAction.allCases, id: \.self) { action in
                Text(action.rawValue).tag(action)
            }
        }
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
