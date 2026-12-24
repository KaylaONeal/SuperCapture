import AppKit
import SuperCaptureCore
import SwiftUI

public struct PermissionsGuideView: View {
    public let channel: DistributionChannel
    public let onDismiss: () -> Void

    public init(channel: DistributionChannel, onDismiss: @escaping () -> Void) {
        self.channel = channel
        self.onDismiss = onDismiss
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "viewfinder.circle.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(StudioTheme.cobalt)
                VStack(alignment: .leading, spacing: 2) {
                    Text("System Permissions")
                        .font(.system(size: 18, weight: .semibold))
                    Text(channel.displayName)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                permissionRow(
                    icon: "rectangle.dashed.badge.record",
                    title: "Screen & System Audio Recording",
                    detail: "Required by ScreenCaptureKit to capture regions, windows, shadows, and Display P3 colors. macOS periodically asks you to reconfirm access.",
                    buttonLabel: "Open Privacy Settings"
                ) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                        NSWorkspace.shared.open(url)
                    }
                }

                if DistributionPolicy.isSupported(.accessibilityElementHierarchy, in: channel) {
                    permissionRow(
                        icon: "square.stack.3d.up",
                        title: "Accessibility (Direct Full Edition)",
                        detail: "Optional. Enables sub-control hierarchy element detection (buttons, fields, toolbars) and global Hot Corners.",
                        buttonLabel: "Open Accessibility"
                    ) {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                } else {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "checkmark.shield.fill")
                            .foregroundStyle(StudioTheme.emerald)
                        Text("Global hotkeys and per-app hotkey ignore work inside the Mac App Store sandbox with zero Accessibility permissions.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                }
            }

            HStack {
                Spacer()
                Button("Done", action: onDismiss)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 460)
    }

    private func permissionRow(
        icon: String,
        title: String,
        detail: String,
        buttonLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 18))
                .foregroundStyle(StudioTheme.cobalt)
                .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button(buttonLabel, action: action)
                .controlSize(.small)
        }
        .padding(12)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
    }
}
