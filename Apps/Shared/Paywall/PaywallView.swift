import AppKit
import StoreKit
import SuperCaptureCore
import SwiftUI

public struct PaywallView: View {
    public let channel: DistributionChannel
    public let state: EntitlementState
    public let onPurchaseYearly: () async -> Void
    public let onPurchaseLifetime: () async -> Void
    public let onRestorePurchases: () async -> Void
    public let onActivateDirectLicense: ((String) -> Bool)?
    public let onDismiss: () -> Void

    @Environment(\.controlActiveState) private var controlActiveState
    @State private var selectedPlan: PlanOption = .lifetime
    @State private var hoveredPlan: PlanOption?
    @State private var isPurchasing = false
    @State private var showDirectLicenseInput = false
    @State private var directLicenseKey = ""
    @State private var licenseFeedback: (ok: Bool, message: String)?

    private enum PlanOption: Hashable {
        case yearly
        case lifetime
    }

    private struct FeatureTile: Identifiable {
        let id = UUID()
        let icon: String
        let title: String
        let subtitle: String
    }

    private let features: [FeatureTile] = [
        FeatureTile(
            icon: "pin.fill",
            title: "Unlimited Pins & Solo",
            subtitle: "Group floating references, click-through, and focus one pin."
        ),
        FeatureTile(
            icon: "clock.arrow.circlepath",
            title: "Retained Re-Editing",
            subtitle: "Reopen any history capture with editable vector annotations."
        ),
        FeatureTile(
            icon: "text.viewfinder",
            title: "On-Device OCR & QR",
            subtitle: "Instant Vision text extraction and barcode decoding offline."
        ),
        FeatureTile(
            icon: "wand.and.stars",
            title: "Pro Export & Palettes",
            subtitle: "Auto-save templates, shadows, rounded frames, JSON palettes."
        )
    ]

    public init(
        channel: DistributionChannel,
        state: EntitlementState,
        onPurchaseYearly: @escaping () async -> Void,
        onPurchaseLifetime: @escaping () async -> Void,
        onRestorePurchases: @escaping () async -> Void,
        onActivateDirectLicense: ((String) -> Bool)? = nil,
        onDismiss: @escaping () -> Void
    ) {
        self.channel = channel
        self.state = state
        self.onPurchaseYearly = onPurchaseYearly
        self.onPurchaseLifetime = onPurchaseLifetime
        self.onRestorePurchases = onRestorePurchases
        self.onActivateDirectLicense = onActivateDirectLicense
        self.onDismiss = onDismiss
    }

    private var adaptiveAccent: Color {
        StudioTheme.activeTint(StudioTheme.cobalt, for: controlActiveState)
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerSection

            Divider()

            VStack(alignment: .leading, spacing: 15) {
                statusBanner

                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                    alignment: .leading,
                    spacing: 11
                ) {
                    ForEach(features) { feature in
                        featureCell(feature)
                    }
                }

                HStack(spacing: 10) {
                    planOptionCard(
                        option: .yearly,
                        title: "Pro Yearly",
                        price: "$3.99",
                        cadence: "/ year",
                        note: "Includes 14-day free trial",
                        badge: nil
                    )
                    planOptionCard(
                        option: .lifetime,
                        title: "Pro Lifetime",
                        price: "$9.99",
                        cadence: "one-time",
                        note: "Pay once, own forever",
                        badge: "Best Value"
                    )
                }

                if channel == .direct, let onActivateDirectLicense {
                    directLicenseSection(activate: onActivateDirectLicense)
                }

                VStack(alignment: .leading, spacing: 10) {
                    Button {
                        isPurchasing = true
                        Task {
                            if selectedPlan == .yearly {
                                await onPurchaseYearly()
                            } else {
                                await onPurchaseLifetime()
                            }
                            isPurchasing = false
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if isPurchasing {
                                ProgressView()
                                    .controlSize(.small)
                            }
                            Text(primaryButtonTitle)
                                .font(.system(size: 13, weight: .semibold))
                                .monospacedDigit()
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .tint(StudioTheme.cobalt)
                    .disabled(isPurchasing)
                    .keyboardShortcut(.defaultAction)

                    HStack(spacing: 12) {
                        if channel == .macAppStore {
                            Button("Restore Purchases") {
                                Task { await onRestorePurchases() }
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)

                            Text("·")
                                .foregroundStyle(.tertiary)

                            Button("Manage Subscriptions") {
                                if let url = URL(string: "https://apps.apple.com/account/subscriptions") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        } else {
                            Text("Direct Full Edition · Offline License")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Button("Not Now", action: onDismiss)
                            .buttonStyle(.plain)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }

                    Text(legalFootnote)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(20)
        }
        .frame(minWidth: 512, maxWidth: 512, maxHeight: .infinity, alignment: .top)
        .background(StudioTheme.windowCanvas.ignoresSafeArea())
        .onExitCommand(perform: onDismiss)
    }

    private var legalFootnote: String {
        if channel == .macAppStore {
            return "14-day free trial included. Yearly subscriptions auto-renew at $3.99/year unless canceled at least 24 hours before renewal in System Settings."
        }
        return "Includes a 14-day full-featured trial. Choose Yearly or Lifetime Pro, or activate an existing Direct Edition license key offline."
    }

    private var headerSection: some View {
        HStack(spacing: 13) {
            Image(nsImage: StudioTheme.appIconImage())
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 50, height: 50)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text("SuperCapture Pro")
                        .font(.system(size: 18.5, weight: .bold))
                    StudioStatusPill(
                        channel == .macAppStore ? "Mac App Store" : "Direct Edition",
                        tint: adaptiveAccent
                    )
                }
                Text("Precision desktop capture, retained-mode vector annotation, and floating reference workspace.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, 26)
        .padding(.bottom, 15)
        .background(StudioTheme.controlSurface.opacity(0.60).ignoresSafeArea(edges: .top))
    }

    @ViewBuilder
    private var statusBanner: some View {
        switch state {
        case let .trialActive(daysRemaining, _):
            bannerBox(
                icon: "clock.badge.checkmark",
                tint: adaptiveAccent,
                text: "\(daysRemaining) days remaining in your 14-day full-featured free trial."
            )
        case .trialExpired:
            bannerBox(
                icon: "lock.circle",
                tint: StudioTheme.amber,
                text: "Your 14-day trial has ended. Core capture remains free; unlock Pro for unlimited pins, OCR, and history re-editing."
            )
        case let .proYearly(_, isInIntroTrial):
            bannerBox(
                icon: "checkmark.seal.fill",
                tint: StudioTheme.emerald,
                text: isInIntroTrial ? "Pro Yearly introductory trial is active." : "SuperCapture Pro Yearly is active."
            )
        case let .proLifetime(hasRedundantActiveSubscription):
            if hasRedundantActiveSubscription {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(StudioTheme.amber)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Lifetime is active, and your previous yearly subscription is still renewing.")
                            .font(.system(size: 12, weight: .semibold))
                        Button("Cancel Yearly Subscription in Apple Account") {
                            if let url = URL(string: "https://apps.apple.com/account/subscriptions") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .controlSize(.small)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(StudioTheme.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(StudioTheme.amber.opacity(0.28), lineWidth: 0.75)
                )
            } else {
                bannerBox(
                    icon: "checkmark.seal.fill",
                    tint: StudioTheme.emerald,
                    text: "SuperCapture Pro Lifetime is unlocked permanently."
                )
            }
        }
    }

    private func bannerBox(icon: String, tint: Color, text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 11.5))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(tint.opacity(0.24), lineWidth: 0.75)
        )
    }

    private func featureCell(_ feature: FeatureTile) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: feature.icon)
                .font(.system(size: 13, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(adaptiveAccent)
                .frame(width: 20, height: 20)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 2) {
                Text(feature.title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Text(feature.subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func planOptionCard(
        option: PlanOption,
        title: String,
        price: String,
        cadence: String,
        note: String,
        badge: String?
    ) -> some View {
        let isSelected = selectedPlan == option
        let isHovered = hoveredPlan == option
        let isActive = controlActiveState != .inactive

        return Button {
            selectedPlan = option
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)

                    if let badge {
                        Text(badge)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(isActive ? Color.white : Color.primary.opacity(0.8))
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 2)
                            .background(
                                isActive ? StudioTheme.cobalt : Color.primary.opacity(0.14),
                                in: Capsule()
                            )
                    }

                    Spacer(minLength: 4)

                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 14))
                        .foregroundStyle(isSelected ? adaptiveAccent : Color(nsColor: .tertiaryLabelColor))
                }

                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(price)
                        .font(.system(size: 22, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(cadence)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Text(note)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: StudioTheme.cardCornerRadius, style: .continuous)
                    .fill(isSelected ? StudioTheme.selectionFill(StudioTheme.cobalt, for: controlActiveState) : StudioTheme.controlSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: StudioTheme.cardCornerRadius, style: .continuous)
                    .strokeBorder(
                        isSelected
                            ? StudioTheme.selectionStroke(StudioTheme.cobalt, for: controlActiveState)
                            : (isHovered ? Color.primary.opacity(0.22) : StudioTheme.hairline),
                        lineWidth: isSelected ? 1.5 : 0.75
                    )
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.10)) {
                hoveredPlan = hovering ? option : (hoveredPlan == option ? nil : hoveredPlan)
            }
        }
    }

    private func directLicenseSection(activate: @escaping (String) -> Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeOut(duration: 0.14)) {
                    showDirectLicenseInput.toggle()
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: showDirectLicenseInput ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                    Text("Have a Direct Edition license key?")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)

            if showDirectLicenseInput {
                HStack(spacing: 8) {
                    TextField("SC-PRO-XXXX-XXXX", text: $directLicenseKey)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .onSubmit { submitLicense(activate) }
                    Button("Activate") {
                        submitLicense(activate)
                    }
                    .controlSize(.regular)
                    .disabled(directLicenseKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if let licenseFeedback {
                    Text(licenseFeedback.message)
                        .font(.system(size: 11))
                        .foregroundStyle(licenseFeedback.ok ? StudioTheme.emerald : StudioTheme.crimson)
                }
            }
        }
    }

    private func submitLicense(_ activate: (String) -> Bool) {
        let ok = activate(directLicenseKey)
        licenseFeedback = (ok, ok ? "License activated for Direct Edition." : "Invalid key format (expected SC-PRO-…).")
    }

    private var primaryButtonTitle: String {
        switch selectedPlan {
        case .yearly:
            return "Start 14-Day Free Trial — $3.99/yr"
        case .lifetime:
            return "Unlock Lifetime Pro — $9.99"
        }
    }
}
