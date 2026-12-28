import AppKit
import StoreKit
import SuperCaptureCore
import SwiftUI

public struct PaywallView: View {
    public let channel: DistributionChannel
    public let state: EntitlementState
    public let onPurchaseYearly: () async -> (ok: Bool, message: String?)
    public let onPurchaseLifetime: () async -> (ok: Bool, message: String?)
    public let onRestorePurchases: () async -> (ok: Bool, message: String?)
    public let onRefreshEntitlements: () async -> Void
    public let onHandleRedeemedTransaction: ((VerificationResult<StoreKit.Transaction>) async -> Bool)?
    public let onActivateDirectLicense: ((String) -> Bool)?
    public let onDismiss: () -> Void

    @Environment(\.controlActiveState) private var controlActiveState
    @State private var selectedPlan: PlanOption = .lifetime
    @State private var hoveredPlan: PlanOption?
    @State private var isPurchasing = false
    @State private var isShowingOfferCodeRedemption = false
    @State private var offerCodeFeedback: (ok: Bool, message: String)?
    @State private var yearlyDisplayPrice: String = "$3.99"
    @State private var lifetimeDisplayPrice: String = "$9.99"
    @State private var eligibleForIntroOffer: Bool = true
    #if !DISTRIBUTION_MAS
    @State private var showDirectLicenseInput = true
    @State private var directLicenseKey = ""
    @State private var licenseFeedback: (ok: Bool, message: String)?
    #endif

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
        onPurchaseYearly: @escaping () async -> (ok: Bool, message: String?),
        onPurchaseLifetime: @escaping () async -> (ok: Bool, message: String?),
        onRestorePurchases: @escaping () async -> (ok: Bool, message: String?),
        onRefreshEntitlements: @escaping () async -> Void = {},
        onHandleRedeemedTransaction: ((VerificationResult<StoreKit.Transaction>) async -> Bool)? = nil,
        onActivateDirectLicense: ((String) -> Bool)? = nil,
        onDismiss: @escaping () -> Void
    ) {
        self.channel = channel
        self.state = state
        self.onPurchaseYearly = onPurchaseYearly
        self.onPurchaseLifetime = onPurchaseLifetime
        self.onRestorePurchases = onRestorePurchases
        self.onRefreshEntitlements = onRefreshEntitlements
        self.onHandleRedeemedTransaction = onHandleRedeemedTransaction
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

                if channel == .macAppStore {
                    HStack(spacing: 10) {
                        planOptionCard(
                            option: .yearly,
                            title: "Pro Yearly",
                            price: yearlyDisplayPrice,
                            cadence: "/ year",
                            note: eligibleForIntroOffer ? "Includes 14-day free trial" : "Billed annually",
                            badge: nil
                        )
                        planOptionCard(
                            option: .lifetime,
                            title: "Pro Lifetime",
                            price: lifetimeDisplayPrice,
                            cadence: "one-time",
                            note: "Pay once, own forever",
                            badge: "Best Value"
                        )
                    }
                }

                #if !DISTRIBUTION_MAS
                if channel == .direct, let onActivateDirectLicense {
                    directLicenseSection(activate: onActivateDirectLicense)
                }
                #endif

                VStack(alignment: .leading, spacing: 10) {
                    if channel == .macAppStore {
                        Button {
                            offerCodeFeedback = nil
                            isPurchasing = true
                            Task {
                                let result = selectedPlan == .yearly
                                    ? await onPurchaseYearly()
                                    : await onPurchaseLifetime()
                                isPurchasing = false
                                if let message = result.message {
                                    offerCodeFeedback = (result.ok, message)
                                }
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
                    } else {
                        Button {
                            if let url = URL(string: "https://kaylaoneal.github.io/SuperCapture/") {
                                NSWorkspace.shared.open(url)
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.up.right.square")
                                    .font(.system(size: 12, weight: .semibold))
                                Text("Get Direct Edition License Key…")
                                    .font(.system(size: 13, weight: .semibold))
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .tint(StudioTheme.cobalt)
                    }

                    HStack(spacing: 8) {
                        if channel == .macAppStore {
                            HStack(spacing: 7) {
                                Button("Restore Purchases") {
                                    offerCodeFeedback = nil
                                    Task {
                                        let result = await onRestorePurchases()
                                        if let message = result.message {
                                            offerCodeFeedback = (result.ok, message)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)

                                Text("·")
                                    .foregroundStyle(.tertiary)

                                Button("Redeem Offer Code") {
                                    redeemOfferCode()
                                }
                                .buttonStyle(.plain)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)

                                Text("·")
                                    .foregroundStyle(.tertiary)

                                Button("Manage Subscriptions") {
                                    if let url = URL(string: "https://apps.apple.com/account/subscriptions") {
                                        NSWorkspace.shared.open(url)
                                    }
                                }
                                .buttonStyle(.plain)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                            }
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        } else {
                            Text("Direct Full Edition · Offline License")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }

                        Spacer(minLength: 8)

                        Button("Not Now", action: onDismiss)
                            .buttonStyle(.plain)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    if let offerCodeFeedback {
                        Text(offerCodeFeedback.message)
                            .font(.system(size: 11))
                            .foregroundStyle(offerCodeFeedback.ok ? StudioTheme.emerald : StudioTheme.crimson)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(legalFootnote)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)

                        HStack(spacing: 8) {
                            Button("Privacy Policy") {
                                if let url = URL(string: "https://kaylaoneal.github.io/SuperCapture/privacy.html") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            .buttonStyle(.plain)

                            Text("·")
                                .foregroundStyle(.tertiary)

                            Button("Terms of Use (EULA)") {
                                if let url = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                        .font(.system(size: 10.5))
                        .foregroundStyle(adaptiveAccent)
                    }
                }
            }
            .padding(20)
        }
        .frame(minWidth: 512, maxWidth: 512, maxHeight: .infinity, alignment: .top)
        .background(StudioTheme.windowCanvas.ignoresSafeArea())
        .task {
            await loadLocalizedStoreKitMetadata()
        }
        .modifier(
            OfferCodeRedemptionSheetModifier(
                isEnabled: channel == .macAppStore,
                isPresented: $isShowingOfferCodeRedemption,
                onRefreshEntitlements: onRefreshEntitlements,
                onHandleRedeemedTransaction: onHandleRedeemedTransaction,
                onFeedback: { offerCodeFeedback = $0 }
            )
        )
        .onExitCommand(perform: onDismiss)
    }

    private func loadLocalizedStoreKitMetadata() async {
        guard channel == .macAppStore else { return }
        guard let products = try? await Product.products(for: [
            SubscriptionProductID.yearly.rawValue,
            SubscriptionProductID.lifetime.rawValue
        ]) else {
            return
        }
        for product in products {
            if product.id == SubscriptionProductID.yearly.rawValue {
                yearlyDisplayPrice = product.displayPrice
                if let sub = product.subscription {
                    eligibleForIntroOffer = await sub.isEligibleForIntroOffer
                }
            } else if product.id == SubscriptionProductID.lifetime.rawValue {
                lifetimeDisplayPrice = product.displayPrice
            }
        }
    }

    private func redeemOfferCode() {
        offerCodeFeedback = nil
        if #available(macOS 15.0, *) {
            isShowingOfferCodeRedemption = true
        } else {
            NSWorkspace.shared.open(AppStoreRedemptionLink.offerCodeURL())
        }
    }

    private var legalFootnote: String {
        if channel == .macAppStore {
            if eligibleForIntroOffer {
                return "14-day free trial included. Yearly subscriptions auto-renew at \(yearlyDisplayPrice)/year unless canceled at least 24 hours before renewal in System Settings."
            }
            return "Yearly subscriptions auto-renew at \(yearlyDisplayPrice)/year unless canceled at least 24 hours before renewal in System Settings."
        }
        return "Includes a 14-day full-featured trial. Activate a Direct Edition license key offline anytime."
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

    #if !DISTRIBUTION_MAS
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
    #endif

    private var primaryButtonTitle: String {
        switch selectedPlan {
        case .yearly:
            return eligibleForIntroOffer
                ? "Start 14-Day Free Trial — \(yearlyDisplayPrice)/yr"
                : "Subscribe Yearly — \(yearlyDisplayPrice)/yr"
        case .lifetime:
            return "Unlock Lifetime Pro — \(lifetimeDisplayPrice)"
        }
    }
}

private struct OfferCodeRedemptionSheetModifier: ViewModifier {
    let isEnabled: Bool
    @Binding var isPresented: Bool
    let onRefreshEntitlements: () async -> Void
    let onHandleRedeemedTransaction: ((VerificationResult<StoreKit.Transaction>) async -> Bool)?
    let onFeedback: ((ok: Bool, message: String)?) -> Void

    func body(content: Content) -> some View {
        if !isEnabled {
            content
        } else if #available(macOS 27.0, *) {
            content.offerCodeRedemption(options: [], isPresented: $isPresented) { result in
                switch result {
                case let .success(verification):
                    Task {
                        if let onHandleRedeemedTransaction {
                            let verified = await onHandleRedeemedTransaction(verification)
                            if verified {
                                onFeedback((true, "Offer code redeemed. Pro is unlocked."))
                            } else {
                                onFeedback((false, "Offer code transaction could not be verified."))
                            }
                        } else {
                            await onRefreshEntitlements()
                            onFeedback((true, "Offer code redeemed."))
                        }
                    }
                case let .failure(error):
                    handleError(error)
                }
            }
        } else if #available(macOS 15.0, *) {
            content.offerCodeRedemption(isPresented: $isPresented) { result in
                switch result {
                case .success:
                    Task {
                        await onRefreshEntitlements()
                        onFeedback((true, "Offer code redeemed. Entitlements refreshed."))
                    }
                case let .failure(error):
                    handleError(error)
                }
            }
        } else {
            content
        }
    }

    private func handleError(_ error: any Error) {
        if case StoreKitError.userCancelled = error {
            return
        }
        if error is CancellationError {
            return
        }
        let message = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        onFeedback((false, message.isEmpty ? "Could not redeem offer code." : message))
    }
}
