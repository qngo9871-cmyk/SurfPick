import Foundation
import Combine
import StoreKit

@MainActor
final class StoreKitManager: ObservableObject {
    static let proProductID = "com.quyenngo.surfpick.pro"
    private static let devUnlockKey = "surfpick.devUnlock"

    @Published private(set) var isPro: Bool = false
    @Published private(set) var product: Product?
    @Published private(set) var purchaseError: String?
    @Published var trialActive = true

    private let firstLaunchKey = "firstLaunchDate"
    private let trialDuration: TimeInterval = 7 * 24 * 60 * 60

    /// Days left in the 7-day free trial (0 once expired). Once it elapses, the
    /// full ranked list locks -- there is no permanently free rank any more,
    /// including the old always-free #3 spot.
    var trialDaysRemaining: Int {
        let defaults = UserDefaults.standard
        guard let firstLaunch = defaults.object(forKey: firstLaunchKey) as? Date else { return 7 }
        let remaining = trialDuration - Date().timeIntervalSince(firstLaunch)
        return max(0, Int(ceil(remaining / (24 * 60 * 60))))
    }

    var displayPrice: String { product?.displayPrice ?? "$4.99" }
    // Dev-only test unlock. Hard-wired to false in Release so no customer build can
    // be flagged as Pro through it, regardless of any persisted UserDefaults value.
    #if DEBUG
    var isDevUnlocked: Bool { UserDefaults.standard.bool(forKey: Self.devUnlockKey) }
    #else
    var isDevUnlocked: Bool { false }
    #endif

    private var transactionListener: Task<Void, Never>?

    init() {
        transactionListener = Task { [weak self] in
            for await result in Transaction.updates {
                await self?.handle(verification: result)
            }
        }
        evaluateTrialStatus()
        if isDevUnlocked {
            isPro = true
        }
        #if DEBUG
        // Dev-only: bypass paywall on builds run from Xcode so the developer's
        // personal device behaves as if Pro is unlocked. Stripped from Release.
        isPro = true
        #else
        Task { await refreshState() }
        #endif
    }

    /// Reads (or sets, on first-ever launch) the trial start date and updates
    /// `trialActive`. Existing installs upgrading from a pre-trial build have no
    /// stored date yet, so this starts their 7-day clock rather than locking them
    /// out immediately.
    func evaluateTrialStatus() {
        let defaults = UserDefaults.standard
        let now = Date()
        let firstLaunch: Date
        if let stored = defaults.object(forKey: firstLaunchKey) as? Date {
            firstLaunch = stored
        } else {
            firstLaunch = now
            defaults.set(now, forKey: firstLaunchKey)
        }
        trialActive = Date().timeIntervalSince(firstLaunch) < trialDuration
    }

    deinit {
        transactionListener?.cancel()
    }

    func refreshState() async {
        async let productLoad: Void = loadProduct()
        async let entitlement: Bool = checkEntitlement()
        let (_, hasPro) = await (productLoad, entitlement)
        if isPro != hasPro { isPro = hasPro }
    }

    private func checkEntitlement() async -> Bool {
        if isDevUnlocked { return true }
        for await verification in Transaction.currentEntitlements {
            if case .verified(let tx) = verification,
               tx.productID == Self.proProductID,
               tx.revocationDate == nil {
                return true
            }
        }
        return false
    }

    /// Toggles the hidden developer-unlock flag (set by tapping the Settings
    /// "About" footer 7 times). Persists across launches. Returns the new state.
    func toggleDevUnlock() -> Bool {
        #if DEBUG
        let newValue = !isDevUnlocked
        UserDefaults.standard.set(newValue, forKey: Self.devUnlockKey)
        if newValue {
            isPro = true
        } else {
            Task { await refreshState() }
        }
        return newValue
        #else
        // No-op in Release: the dev unlock cannot be engaged in customer builds.
        return false
        #endif
    }

    func loadProduct() async {
        do {
            let products = try await Product.products(for: [Self.proProductID])
            product = products.first
        } catch {
            // Silent — UI shows fallback price; we'll retry when user taps Unlock.
        }
    }

    func purchase() async {
        if product == nil { await loadProduct() }
        guard let product else {
            purchaseError = "Couldn't load Pro product. Check your connection."
            return
        }

        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                if case .verified(let tx) = verification {
                    isPro = true
                    await tx.finish()
                    purchaseError = nil
                } else {
                    purchaseError = "Purchase couldn't be verified."
                }
            case .userCancelled:
                break
            case .pending:
                purchaseError = "Purchase is pending approval."
            @unknown default:
                break
            }
        } catch {
            purchaseError = "Purchase failed. \(error.localizedDescription)"
        }
    }

    func restore() async -> RestoreResult {
        do {
            try await AppStore.sync()
            let wasPro = isPro
            await refreshState()
            if isPro { return wasPro ? .alreadyActive : .restored }
            return .nothingToRestore
        } catch {
            purchaseError = "Restore failed. \(error.localizedDescription)"
            return .failed
        }
    }

    private func handle(verification: VerificationResult<Transaction>) async {
        if case .verified(let tx) = verification,
           tx.productID == Self.proProductID,
           tx.revocationDate == nil {
            isPro = true
            await tx.finish()
        }
    }
}

enum RestoreResult {
    case restored
    case alreadyActive
    case nothingToRestore
    case failed
}
