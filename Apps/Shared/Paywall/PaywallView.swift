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

    @State private var selectedPlan: PlanOption = .lifetime
    @State private var isPurchasing = false
    @State private var directLicenseKey = ""
    @State private var licenseFeedback: String?

    private enum PlanOption {
        case yearly
        case lifetime
    }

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

    public var body: some View {
        VStack(spacing: 0) {
            headerSection

            VStack(alignment: .leading, spacing: 16) {
                statusBanner

                HStack(spacing: 12) {
                    planOptionCard(
                        option: .yearly,
                        title: "Pro Yearly",
                        price: "$3.99",
                        cadence: "/ year",
                        note: "Includes 14-day free trial"
                    )
                    planOptionCard(
                        option: .lifetime,
                        title: "Pro Lifetime",
                        price: "$9.99",
                        cadence: "one-time",
                        note: "Pay once, own forever"
                    )
                }

                featureSummary

                if channel == .direct, let onActivateDirectLicense {
                    HStack(spacing: 8) {
                        TextField("Direct license key (SC-PRO-...)", text: $directLicenseKey)
                            .textFieldStyle(.roundedBorder)
                        Button("Activate") {
                            let ok = onActivateDirectLicense(directLicenseKey)
                            licenseFeedback = ok ? "License activated." : "Invalid license key format."
                        }
                    }
                    if let licenseFeedback {
                        Text(licenseFeedback)
                            .font(.system(size: 11))
                            .foregroundStyle(licenseFeedback.contains("activated") ? StudioTheme.emerald : StudioTheme.crimson)
                    }
                }

                VStack(spacing: 10) {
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
                        HStack {
                            if isPurchasing {
                                ProgressView().controlSize(.small)
                            }
                            Text(primaryButtonTitle)
                                .font(.system(size: 14, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(StudioTheme.cobalt)
                    .disabled(isPurchasing)

                    HStack(spacing: 16) {
                        Button("Restore Purchases") {
                            Task { await onRestorePurchases() }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)

                        Button("Manage Subscriptions") {
                            if let url = URL(string: "https://apps.apple.com/account/subscriptions") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)

                        Spacer()

                        Button("Not Now", action: onDismiss)
                            .buttonStyle(.plain)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }

                    Text("14-day free trial included. Yearly subscriptions auto-renew at $3.99/year unless canceled at least 24 hours before renewal in System Settings.")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(22)
        }
        .frame(width: 500)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var headerSection: some View {
        ZStack(alignment: .bottomLeading) {
            headerBackdrop
                .frame(height: 118)

            VStack(alignment: .leading, spacing: 4) {
                Text("SuperCapture Pro")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(.white)
                Text("Unlimited floating references, retained-mode re-editing, Vision OCR, and history replay.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white.opacity(0.82))
            }
            .padding(22)
        }
    }

    @ViewBuilder
    private var headerBackdrop: some View {
        if #available(macOS 15.0, *) {
            MeshGradient(
                width: 3,
                height: 2,
                points: [
                    [0.0, 0.0], [0.5, 0.0], [1.0, 0.0],
                    [0.0, 1.0], [0.5, 1.0], [1.0, 1.0]
                ],
                colors: [
                    Color(red: 0.07, green: 0.09, blue: 0.14),
                    Color(red: 0.12, green: 0.25, blue: 0.48),
                    Color(red: 0.08, green: 0.11, blue: 0.17),
                    Color(red: 0.05, green: 0.06, blue: 0.09),
                    Color(red: 0.09, green: 0.16, blue: 0.29),
                    Color(red: 0.06, green: 0.08, blue: 0.12)
                ]
            )
        } else {
            LinearGradient(
                colors: [StudioTheme.obsidianSurface, StudioTheme.cobalt.opacity(0.42)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    @ViewBuilder
    private var statusBanner: some View {
        switch state {
        case let .trialActive(daysRemaining, _):
            bannerBox(
                icon: "clock.badge.checkmark",
                tint: StudioTheme.cobalt,
                text: "\(daysRemaining) days left in your 14-day full-featured free trial."
            )
        case .trialExpired:
            bannerBox(
                icon: "lock.circle",
                tint: StudioTheme.amber,
                text: "Your 14-day free trial has ended. Core capture remains free; unlock Pro to restore unlimited pins, groups, OCR, and history re-editing."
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
                    VStack(alignment: .leading, spacing: 4) {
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
                .background(StudioTheme.amber.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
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
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.primary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
    }

    private func planOptionCard(
        option: PlanOption,
        title: String,
        price: String,
        cadence: String,
        note: String
    ) -> some View {
        let isSelected = selectedPlan == option
        return Button {
            selectedPlan = option
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isSelected ? StudioTheme.cobalt : .secondary)
                }
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(price)
                        .font(.system(size: 22, weight: .bold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(cadence)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text(note)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected ? StudioTheme.cobalt.opacity(0.10) : Color.primary.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isSelected ? StudioTheme.cobalt : Color.primary.opacity(0.12), lineWidth: isSelected ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var featureSummary: some View {
        VStack(alignment: .leading, spacing: 6) {
            featureLine("Unlimited pinned floating windows, groups, and Solo Mode")
            featureLine("Retained-mode re-editing, history replay, and sharable palettes")
            featureLine("On-device Vision OCR text extraction and QR/barcode decoding")
            featureLine("Auto-save rules, custom filename templates, shadows, and rounded export")
        }
        .font(.system(size: 12))
    }

    private func featureLine(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(StudioTheme.cobalt)
            Text(text)
                .foregroundStyle(.secondary)
        }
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
