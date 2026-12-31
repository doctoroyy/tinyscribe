import Foundation
import Observation
import StoreKit

public enum ProFeature: String, CaseIterable, Sendable {
    case unlimitedCorrections
    case customVocabulary
    case customPrompts
    case proExports
    case batchImport

    public var titleZH: String {
        switch self {
        case .unlimitedCorrections: return "无限次本地 AI 修正与摘要"
        case .customVocabulary: return "自定义词库与专有名词替换"
        case .customPrompts: return "自定义 AI 修正提示词"
        case .proExports: return "SRT 字幕与 JSON 专业导出"
        case .batchImport: return "多文件批量导入转录"
        }
    }
}

public final class DailyQuotaTracker {
    public let dailyLimit: Int
    private let defaults: UserDefaults
    private let dateKey: String
    private let countKey: String
    private let dateProvider: () -> Date

    public init(
        dailyLimit: Int = 3,
        defaults: UserDefaults = .standard,
        keyPrefix: String = "tinyscribe.quota.llm",
        dateProvider: @escaping () -> Date = Date.init
    ) {
        self.dailyLimit = max(1, dailyLimit)
        self.defaults = defaults
        self.dateKey = "\(keyPrefix).date"
        self.countKey = "\(keyPrefix).count"
        self.dateProvider = dateProvider
    }

    public var usedToday: Int {
        resetIfNewDay()
        return defaults.integer(forKey: countKey)
    }

    public var remainingToday: Int {
        max(0, dailyLimit - usedToday)
    }

    public var canUseFreeCorrection: Bool {
        remainingToday > 0
    }

    @discardableResult
    public func recordUsage() -> Int {
        resetIfNewDay()
        let next = defaults.integer(forKey: countKey) + 1
        defaults.set(next, forKey: countKey)
        return next
    }

    private func resetIfNewDay() {
        let today = dayStamp(for: dateProvider())
        if defaults.string(forKey: dateKey) != today {
            defaults.set(today, forKey: dateKey)
            defaults.set(0, forKey: countKey)
        }
    }

    private func dayStamp(for date: Date) -> String {
        let cal = Calendar(identifier: .gregorian)
        let comps = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
    }
}

@MainActor
@Observable
public final class EntitlementManager {
    public static let lifetimeProductID = "com.doctoroyy.tinyscribe.pro.lifetime"
    public static let annualProductID = "com.doctoroyy.tinyscribe.pro.annual"
    public static let allProductIDs = [lifetimeProductID, annualProductID]

    public private(set) var products: [Product] = []
    public private(set) var purchasedProductIDs: Set<String> = []
    public private(set) var hasAttemptedProductLoad = false
    public private(set) var isLoadingProducts = false
    public private(set) var isPurchasing = false
    public var lastErrorMessage: String?

    /// Internal-testing toggle for Ad Hoc / pre-ASC builds.
    /// Hard-gated: NEVER takes effect when live StoreKit products are loaded.
    public var internalTestingProOverride: Bool {
        didSet {
            defaults.set(internalTestingProOverride, forKey: internalOverrideKey)
        }
    }

    public let quotaTracker: DailyQuotaTracker
    public private(set) var quotaVersion: Int = 0

    private let defaults: UserDefaults
    private let internalOverrideKey: String
    private var simulatedLiveProductCount: Int?
    nonisolated(unsafe) private var transactionUpdatesTask: Task<Void, Never>?

    public init(
        defaults: UserDefaults = .standard,
        quotaTracker: DailyQuotaTracker? = nil,
        autoStartStoreKit: Bool = true
    ) {
        self.defaults = defaults
        self.internalOverrideKey = "tinyscribe.internalTestingProOverride.v1"
        self.quotaTracker = quotaTracker ?? DailyQuotaTracker(dailyLimit: 3, defaults: defaults)
        self.internalTestingProOverride = defaults.bool(forKey: self.internalOverrideKey)

        if autoStartStoreKit {
            startTransactionListener()
            Task { [weak self] in
                await self?.loadProductsAndEntitlements()
            }
        }
    }

    deinit {
        transactionUpdatesTask?.cancel()
    }

    private var hasLiveStoreProducts: Bool {
        if let simulated = simulatedLiveProductCount {
            return simulated > 0
        }
        return !products.isEmpty
    }

    /// Only shown when StoreKit returned 0 live products (e.g. Ad Hoc build prior to ASC IAP setup).
    public var canShowInternalTestingUnlock: Bool {
        !hasLiveStoreProducts
    }

    public var isPro: Bool {
        if !purchasedProductIDs.isEmpty {
            return true
        }
        if !hasLiveStoreProducts && internalTestingProOverride {
            return true
        }
        return false
    }

    public var isLifetimePro: Bool {
        purchasedProductIDs.contains(Self.lifetimeProductID)
    }

    public var lifetimeProduct: Product? {
        products.first { $0.id == Self.lifetimeProductID }
    }

    public var annualProduct: Product? {
        products.first { $0.id == Self.annualProductID }
    }

    public var remainingFreeCorrectionsToday: Int {
        _ = quotaVersion
        return quotaTracker.remainingToday
    }

    public func hasAccess(to feature: ProFeature) -> Bool {
        switch feature {
        case .unlimitedCorrections:
            return isPro || quotaTracker.canUseFreeCorrection
        case .customVocabulary, .customPrompts, .proExports, .batchImport:
            return isPro
        }
    }

    public func consumeCorrectionQuotaIfNeeded() {
        guard !isPro else { return }
        quotaTracker.recordUsage()
        quotaVersion &+= 1
    }

    // MARK: - Testing helpers

    public func setTestState(purchasedIDs: Set<String>, simulatedLiveProductCount: Int? = nil) {
        self.purchasedProductIDs = purchasedIDs
        self.simulatedLiveProductCount = simulatedLiveProductCount
    }

    // MARK: - StoreKit 2

    public func loadProductsAndEntitlements() async {
        isLoadingProducts = true
        defer {
            isLoadingProducts = false
            hasAttemptedProductLoad = true
        }

        do {
            let fetched = try await Product.products(for: Self.allProductIDs)
            products = fetched.sorted { lhs, _ in lhs.id == Self.lifetimeProductID }
        } catch {
            // Keep products empty so fallback copy and internal testing toggle remain available in Ad Hoc builds.
            products = []
        }

        await refreshEntitlements()
    }

    public func refreshEntitlements() async {
        var active: Set<String> = []
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               transaction.revocationDate == nil,
               Self.allProductIDs.contains(transaction.productID) {
                active.insert(transaction.productID)
            }
        }
        purchasedProductIDs = active
    }

    public func purchase(_ product: Product) async -> Bool {
        isPurchasing = true
        lastErrorMessage = nil
        defer { isPurchasing = false }

        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                switch verification {
                case .verified(let transaction):
                    purchasedProductIDs.insert(transaction.productID)
                    await transaction.finish()
                    return true
                case .unverified(_, let error):
                    lastErrorMessage = "交易验证失败：\(error.localizedDescription)"
                    return false
                }
            case .userCancelled:
                return false
            case .pending:
                lastErrorMessage = "购买正在等待系统批准（如家长控制），完成后会自动解锁。"
                return false
            @unknown default:
                return false
            }
        } catch {
            lastErrorMessage = "购买失败：\(error.localizedDescription)"
            return false
        }
    }

    public func restorePurchases() async {
        isPurchasing = true
        lastErrorMessage = nil
        defer { isPurchasing = false }

        do {
            try await AppStore.sync()
            await refreshEntitlements()
            if !isPro {
                lastErrorMessage = "未在当前 Apple ID 下找到可恢复的 Pro 购买记录。"
            }
        } catch {
            lastErrorMessage = "恢复购买失败：\(error.localizedDescription)"
        }
    }

    private func startTransactionListener() {
        transactionUpdatesTask?.cancel()
        transactionUpdatesTask = Task { [weak self] in
            for await result in Transaction.updates {
                guard let self else { return }
                if case .verified(let transaction) = result {
                    await self.refreshEntitlements()
                    await transaction.finish()
                }
            }
        }
    }
}
