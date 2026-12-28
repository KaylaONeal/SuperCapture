import Foundation
#if canImport(StoreKit)
import StoreKit
#endif

public enum SubscriptionProductID: String, CaseIterable, Codable, Hashable, Sendable {
    case yearly = "io.github.kaylaoneal.SuperCapture.yearly"
    case lifetime = "io.github.kaylaoneal.SuperCapture.lifetime"

    public static var allIDs: [String] {
        allCases.map(\.rawValue)
    }

    public var isSubscription: Bool {
        self == .yearly
    }
}

public enum AppStoreRedemptionLink {
    public static let appStoreID = "6851541943"

    public static func offerCodeURL(code: String? = nil) -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "apps.apple.com"
        components.path = "/redeem"
        var items = [
            URLQueryItem(name: "ctx", value: "offercodes"),
            URLQueryItem(name: "id", value: appStoreID)
        ]
        if let trimmed = code?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
            items.append(URLQueryItem(name: "code", value: trimmed.uppercased()))
        }
        components.queryItems = items
        return components.url!
    }
}

public struct EntitlementSnapshot: Codable, Hashable, Sendable {
    public var originalPurchaseDate: Date
    public var hasLifetimePurchase: Bool
    public var yearlySubscriptionExpiresAt: Date?
    public var isYearlyInIntroTrial: Bool
    public var directLicenseKeyValid: Bool
    public var lastObservedDate: Date?

    public init(
        originalPurchaseDate: Date,
        hasLifetimePurchase: Bool = false,
        yearlySubscriptionExpiresAt: Date? = nil,
        isYearlyInIntroTrial: Bool = false,
        directLicenseKeyValid: Bool = false,
        lastObservedDate: Date? = nil
    ) {
        self.originalPurchaseDate = originalPurchaseDate
        self.hasLifetimePurchase = hasLifetimePurchase
        self.yearlySubscriptionExpiresAt = yearlySubscriptionExpiresAt
        self.isYearlyInIntroTrial = isYearlyInIntroTrial
        self.directLicenseKeyValid = directLicenseKeyValid
        self.lastObservedDate = lastObservedDate
    }
}

public enum EntitlementState: Equatable, Hashable, Sendable {
    case trialActive(daysRemaining: Int, expiresAt: Date)
    case trialExpired(expiredAt: Date)
    case proYearly(expiresAt: Date?, isInIntroTrial: Bool)
    case proLifetime(hasRedundantActiveSubscription: Bool)

    public var isProUnlocked: Bool {
        switch self {
        case .trialActive, .proYearly, .proLifetime:
            true
        case .trialExpired:
            false
        }
    }

    public var isPaidPro: Bool {
        switch self {
        case .proYearly, .proLifetime:
            true
        case .trialActive, .trialExpired:
            false
        }
    }
}

public enum ProFeature: String, CaseIterable, Codable, Hashable, Sendable {
    case coreCaptureAndCopy
    case basicAnnotations
    case singlePinWindow
    case unlimitedPins
    case pinGroupsAndSolo
    case reEditHistory
    case customPalettes
    case ocrAndQR
    case autoSaveAndTemplates
    case advancedCanvasEffects
    case cliAndHotCorners
}

public enum ProFeatureGate {
    public static func isUnlocked(_ feature: ProFeature, state: EntitlementState) -> Bool {
        switch feature {
        case .coreCaptureAndCopy, .basicAnnotations, .singlePinWindow:
            return true
        case .unlimitedPins,
             .pinGroupsAndSolo,
             .reEditHistory,
             .customPalettes,
             .ocrAndQR,
             .autoSaveAndTemplates,
             .advancedCanvasEffects,
             .cliAndHotCorners:
            return state.isProUnlocked
        }
    }

    public static func maxPinCount(for state: EntitlementState) -> Int? {
        state.isProUnlocked ? nil : 1
    }

    public static func canAddPin(currentPinCount: Int, state: EntitlementState) -> Bool {
        guard let limit = maxPinCount(for: state) else {
            return true
        }
        return currentPinCount < limit
    }
}

public enum EntitlementEvaluator {
    public static let defaultTrialDays = 14
    private static let secondsPerDay: TimeInterval = 86_400

    public static func evaluate(
        snapshot: EntitlementSnapshot,
        now: Date = Date(),
        trialDays: Int = defaultTrialDays
    ) -> EntitlementState {
        let effectiveNow = snapshot.lastObservedDate.map { max(now, $0) } ?? now
        let hasActiveYearly = snapshot.yearlySubscriptionExpiresAt.map { $0 > effectiveNow } ?? false

        if snapshot.hasLifetimePurchase || snapshot.directLicenseKeyValid {
            return .proLifetime(hasRedundantActiveSubscription: hasActiveYearly)
        }

        if let yearlyExpiresAt = snapshot.yearlySubscriptionExpiresAt, yearlyExpiresAt > effectiveNow {
            return .proYearly(expiresAt: yearlyExpiresAt, isInIntroTrial: snapshot.isYearlyInIntroTrial)
        }

        let clampedDays = max(1, trialDays)
        let trialExpiresAt = snapshot.originalPurchaseDate.addingTimeInterval(Double(clampedDays) * secondsPerDay)
        let remainingSeconds = trialExpiresAt.timeIntervalSince(effectiveNow)
        if remainingSeconds > 0 {
            let daysRemaining = min(clampedDays, max(1, Int(ceil(remainingSeconds / secondsPerDay))))
            return .trialActive(daysRemaining: daysRemaining, expiresAt: trialExpiresAt)
        }

        return .trialExpired(expiredAt: trialExpiresAt)
    }
}

#if canImport(StoreKit)
public enum StoreKitPurchaseOutcome: Equatable, Sendable {
    case purchased(EntitlementState)
    case pending
    case userCancelled
    case unverified
    case productNotFound
}

@MainActor
public final class StoreKit2EntitlementService {
    public private(set) var products: [Product] = []
    public private(set) var snapshot: EntitlementSnapshot
    public private(set) var state: EntitlementState
    public let trialDays: Int
    public var onStateChanged: (@MainActor (EntitlementState) -> Void)?

    private let fallbackInstallDate: Date
    private var updatesTask: Task<Void, Never>?

    deinit {
        updatesTask?.cancel()
    }

    public init(fallbackInstallDate: Date = Date(), trialDays: Int = EntitlementEvaluator.defaultTrialDays) {
        self.fallbackInstallDate = fallbackInstallDate
        self.trialDays = trialDays
        let initialSnapshot = EntitlementSnapshot(originalPurchaseDate: fallbackInstallDate)
        self.snapshot = initialSnapshot
        self.state = EntitlementEvaluator.evaluate(snapshot: initialSnapshot, now: fallbackInstallDate, trialDays: trialDays)
    }

    @discardableResult
    public func loadProducts() async throws -> [Product] {
        let fetched = try await Product.products(for: SubscriptionProductID.allIDs)
        products = fetched
        return fetched
    }

    @discardableResult
    public func refreshEntitlements(now: Date = Date()) async -> EntitlementState {
        var originalDate = fallbackInstallDate
        if let appTransactionResult = try? await AppTransaction.shared,
           case let .verified(appTransaction) = appTransactionResult {
            originalDate = appTransaction.originalPurchaseDate
        }

        var hasLifetime = false
        var latestYearlyExpiration: Date?
        var isYearlyIntroTrial = false

        for await entitlementResult in Transaction.currentEntitlements {
            guard case let .verified(transaction) = entitlementResult,
                  transaction.revocationDate == nil else {
                continue
            }

            if transaction.productID == SubscriptionProductID.lifetime.rawValue {
                hasLifetime = true
            } else if transaction.productID == SubscriptionProductID.yearly.rawValue {
                if let expiration = transaction.expirationDate {
                    if latestYearlyExpiration.map({ expiration > $0 }) ?? true {
                        latestYearlyExpiration = expiration
                        isYearlyIntroTrial = isIntroductoryOffer(transaction)
                    }
                }
            }
        }

        let updatedSnapshot = EntitlementSnapshot(
            originalPurchaseDate: originalDate,
            hasLifetimePurchase: hasLifetime,
            yearlySubscriptionExpiresAt: latestYearlyExpiration,
            isYearlyInIntroTrial: isYearlyIntroTrial,
            directLicenseKeyValid: false
        )
        snapshot = updatedSnapshot
        state = EntitlementEvaluator.evaluate(snapshot: updatedSnapshot, now: now, trialDays: trialDays)
        onStateChanged?(state)
        return state
    }

    @discardableResult
    public func finishAndRefresh(verification: VerificationResult<Transaction>) async -> EntitlementState? {
        guard case let .verified(transaction) = verification else {
            return nil
        }
        await transaction.finish()
        return await refreshEntitlements()
    }

    public func startListening() {
        guard updatesTask == nil else { return }
        updatesTask = Task { [weak self] in
            for await updateResult in Transaction.updates {
                guard let self else { break }
                await self.finishAndRefresh(verification: updateResult)
            }
        }
    }

    public func stopListening() {
        updatesTask?.cancel()
        updatesTask = nil
    }

    public func purchase(_ productID: SubscriptionProductID) async throws -> StoreKitPurchaseOutcome {
        if products.isEmpty {
            _ = try await loadProducts()
        }
        guard let product = products.first(where: { $0.id == productID.rawValue }) else {
            return .productNotFound
        }

        let result = try await product.purchase()
        switch result {
        case let .success(verification):
            if let refreshed = await finishAndRefresh(verification: verification) {
                return .purchased(refreshed)
            }
            return .unverified
        case .userCancelled:
            return .userCancelled
        case .pending:
            return .pending
        @unknown default:
            return .pending
        }
    }

    @discardableResult
    public func restorePurchases() async throws -> EntitlementState {
        try await AppStore.sync()
        return await refreshEntitlements()
    }

    private func isIntroductoryOffer(_ transaction: Transaction) -> Bool {
        if #available(macOS 14.2, *) {
            return transaction.offer?.type == .introductory
        }
        return false
    }
}
#endif
