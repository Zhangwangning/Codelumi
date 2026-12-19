import Foundation
import StoreKit

// MARK: ============================================================================
// 内购（StoreKit 2）· 免费下载 + 订阅解锁
//
// 2026-10-31 定（按 Apple 订阅页惯例）：App 免费下载，三档可选
//   · 每年  自动续期订阅
//   · 终身  非消耗型，一次买断（主推）
//   ⚠️ 价格一律取 Product.displayPrice，代码与文档里不要写死金额（月度已下架）
//
// 三档解锁的是同一件事，所以权益判定 = **任意一档有效即算完整版**。
//
// 🔴 订阅会过期，权益**必须带到期时间**写进快照：
//    小组件进程不联网、也不该去问 StoreKit，它只读 `entitlement.json`。
//    没有 `expiresAt` 的话，订阅过期后小组件会一直按完整版渲染，
//    直到用户恰好打开一次主 App —— 那是"过期了还在用"的口子。
//
// ⚠️ 调试：本地用 `Codelumi.storekit` 配置（Scheme → Run 已挂上），
//    只能在 Xcode 里跑通，`simctl launch` 不会注入该配置。
// ============================================================================

@MainActor
final class PurchaseStore: ObservableObject {

    // MARK: 商品

    /// 三档商品。`rawValue` 拼进 product ID —— 改名字等于换商品，已购用户会丢权益。
    enum Plan: String, CaseIterable, Identifiable {
        // 顺序即界面顺序：**买断排第一**（主推），订阅在后
        case lifetime, yearly, monthly

        var id: String { rawValue }

        /// 必须与 App Store Connect 里建的 ID 完全一致。
        ///
        /// 🔴 年订阅不叫 `...pro.yearly`：2026-11-11 在 ASC 里误把年费建成了
        ///    「非消耗型项目」，删除后该 product ID **被苹果永久占用、不能复用**
        ///    （官方文档：product ID 一旦分配给某个内购项目，即使删除原项目也不能
        ///    在同一 App 内再次使用）。所以年订阅改用 `...pro.annual`。
        ///    `rawValue` 保持 `yearly` 不变（权益快照/旧数据靠它解码）。
        var productID: String {
            switch self {
            // 🔴 2026-11-24 换成新建的 18 元款。旧的 `…pro.lifetime` 与
            //    促销款 `…pro.lifetime.99` 都是**用 v1（legacy）接口建的**，
            //    v2 端点一律 404，价格与销售地区都无法再用 API 修改，
            //    只能在网页上删。它们是 9.9 一直显示在 TestFlight 的根源。
            case .lifetime: "com.jikezhang.codelumi.pro.lifetime18"
            case .yearly:   "com.jikezhang.codelumi.pro.annual"
            case .monthly:  "com.jikezhang.codelumi.pro.monthly"
            }
        }

        var title: String {
            switch self {
            case .monthly: "每月"
            case .yearly: "每年"
            case .lifetime: "终身"
            }
        }

        /// 周期说明（买断没有周期）
        var period: String {
            switch self {
            case .monthly: "按月自动续期"
            case .yearly: "按年自动续期"
            case .lifetime: "一次付费，永久使用，不续期"
            }
        }

        /// 横排卡片第三行的极短说明（一行放得下）
        var shortPeriod: String {
            switch self {
            case .monthly: "按月"
            case .yearly: "按年"
            case .lifetime: "永久"
            }
        }

        /// 界面上的推荐位。2026-10-31 开发者定：**主推买断** ——
        /// 一次付清、永久使用，用户不用记着取消订阅，售后也少。
        var isRecommended: Bool { self == .lifetime }
    }

    static let shared = PurchaseStore()

    /// 本机是否存在 App Store 收据。
    ///
    /// 模拟器直装 / Xcode 调试包没有收据；如果冷启动就向 StoreKit 查商品、
    /// 续订收据，系统会在未登录 App Store 账号时直接弹出「通过 Apple ID 登录」。
    /// Codelumi 的权益快照本来就可以离线使用，所以没有收据时先不主动查询商店，
    /// 等用户进购买页或点恢复购买再启动 StoreKit。
    static var hasAppStoreReceipt: Bool {
        guard let url = Bundle.main.appStoreReceiptURL else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    /// 🔴 2026-11-08 开发者：**只卖两档** —— 终身（主推）与每年。
    /// `monthly` 这个 case 留着只为兼容旧数据解码（App Store 里也已下架），
    /// 界面与商品请求都不再出现它。
    static var displayedPlans: [Plan] { [.lifetime, .yearly] }

    /// 已退役的永久款商品 ID —— ASC 里还留着（legacy 接口建的，API 删不掉），
    /// 但**不再请求、也不再展示**。留在这里只为识别极少数老交易。
    ///
    /// 🔴 2026-11-24 教训：`…pro.lifetime.99` 是限时促销款，代码里曾让它在售时
    ///    顶替 `lifetime` 显示价格。结果在 ASC 删掉正式款价格后，StoreKit 仍返回
    ///    促销款，购买页继续显示 9.9 —— 看着像"价格没删掉"，其实是**另一个商品**。
    ///    促销/换价一律靠 ASC 改，不要再用「优先取另一个商品」的写法。
    static let retiredLifetimeProductIDs: [String] = [
        "com.jikezhang.codelumi.pro.lifetime",
        "com.jikezhang.codelumi.pro.lifetime.99",
    ]

    /// 已下架的历史订阅商品：不再请求、不再展示，但 StoreKit 仍可能返回有效的旧交易。
    /// 只用于权益识别，不放进 `allProductIDs`。
    static let legacySubscriptionProductIDs: [String] = [
        "com.jikezhang.codelumi.pro.monthly",
        "com.jikezhang.codelumi.pro.yearly",
    ]

    /// 向 StoreKit 请求的商品列表（只含在售档位）。
    static var allProductIDs: [String] { displayedPlans.map(\.productID) }

    /// 判定权益时认的全部商品 ID —— 含已退役买断款与历史订阅款，否则老买家会掉回免费版。
    static var entitledProductIDs: Set<String> {
        Set(allProductIDs + retiredLifetimeProductIDs + legacySubscriptionProductIDs)
    }

    // MARK: 状态

    /// 已取到的商品（按 product ID 索引）。取不到时为空，界面据此禁用购买键。
    @Published private(set) var products: [String: Product] = [:]
    /// 当前是否已解锁（来自 `Transaction.currentEntitlements`，已验签）
    @Published private(set) var isOwned = false
    @Published private(set) var isLoading = false
    @Published private(set) var purchasingPlan: Plan?
    /// 给界面看的一句话提示（取商品失败 / 购买成功等）
    @Published private(set) var message: String?

    private var updatesTask: Task<Void, Never>?
    /// 监听商店地区变化（2026-11-16）。
    ///
    /// 🔴 `Product.displayPrice` 是 StoreKit **按当前 Storefront 格式化好的字符串**，
    ///    App 这边一个字符都没拼。TestFlight 刚装好时系统还没把沙盒账号的
    ///    中国区 storefront 同步过来，StoreKit 会先回落到内购创建时的美元基准价
    ///    （`$0.99`）；等地区就绪才变人民币。以前商品一旦取到就不再重拉，
    ///    用户只能干等系统自己切，所以这里监听 `Storefront.updates` 主动刷新。
    private var storefrontTask: Task<Void, Never>?
    private var started = false

    private init() {
        // 🔴 2026-12-12：**冷启动先把已确认的权益读出来**。
        //    以前 `isOwned` 初值是 false，要等 `refreshEntitlement()` 拿到
        //    StoreKit 结果才变 —— 在拿到结果之前，订阅页按 `isOwned == false`
        //    渲染，出现「设置页说你是会员、订阅页却让你再买一次」的错位。
        //    这里只读快照（`licensedPro` 已含环境校验与到期判定），不发网络请求。
        isOwned = EntitlementSnapshot.licensedPro
    }

    /// 某档的商店价格；取不到就是 nil，界面显示「—」并禁用按钮。
    /// **不要写死价格**：定价在 App Store Connect 改，代码里写死就对不上。
    func price(for plan: Plan) -> String? {
        products[resolvedProductID(for: plan)]?.displayPrice
    }

    /// 这一档实际生效的商品 ID。
    ///
    /// 现在就是档位自己的 ID —— 2026-11-24 起**不再有任何"另一个商品顶替"**。
    /// 换价只在 ASC 改价格，商品 ID 不动。
    func resolvedProductID(for plan: Plan) -> String {
        plan.productID
    }

    var canPurchase: Bool { !products.isEmpty }

    // MARK: 启动

    func start() {
        guard !started else { return }
        started = true

        // 交易更新要一直听着：续期、Ask to Buy 批准、跨设备购买、退款都从这里来
        updatesTask = Task { [weak self] in
            for await update in Transaction.updates {
                guard let self else { return }
                if case .verified(let transaction) = update {
                    await transaction.finish()
                }
                await self.refreshEntitlement()
            }
        }

        // 商店地区一变就重拉商品：这是「先显示 $0.99、过一会儿变 ¥」能立刻
        // 收敛的关键。只在 `start()` 里挂一次，页面开关不会重复注册。
        storefrontTask = Task { [weak self] in
            for await _ in Storefront.updates {
                guard let self else { return }
                await self.loadProducts()
            }
        }

        Task {
            await refreshEntitlement()
            await loadProducts()
        }
    }

    /// 回前台时刷新权益：只有 StoreKit 已经由冷启动（有收据）或购买页启动过才查询。
    /// 调试包 / 模拟器无收据时只按本地快照重算，不触发 Apple ID 登录弹窗。
    func refreshInForeground() async {
        guard started else {
            isOwned = EntitlementSnapshot.licensedPro
            return
        }
        await refreshEntitlement()
    }

    /// 购买页需要知道是否已经拉起了 StoreKit（用于避免重复 loadProducts / 重复 start）。
    var isStarted: Bool { started }

    func loadProducts() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let list = try await Product.products(for: Self.allProductIDs)
            products = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
            #if DEBUG
            // 排查「价格显示成美元」时，一条日志就能分清是 storefront 没就绪、
            // 商品没生效，还是代码格式化错了（答案是前两者，App 只显示原串）。
            // ⚠️ `Storefront.current` 是 async 属性，必须单独 await 后再取值。
            let front = await Storefront.current
            print("[codelumi-iap] storefront=\(front?.countryCode ?? "nil") "
                  + (list.isEmpty
                     ? "products=(empty)"
                     : list.map { "\($0.id)=\($0.displayPrice)" }.joined(separator: " ")))
            #endif
            if products.isEmpty {
                message = "暂时取不到商品信息，请稍后再试"
            } else {
                message = nil
            }
        } catch {
            message = "取商品失败：\(error.localizedDescription)"
        }
    }

    // MARK: 购买 / 恢复

    func purchase(_ plan: Plan) async {
        guard let product = products[resolvedProductID(for: plan)] else {
            message = "商品还没加载好，请稍后重试"
            return
        }
        purchasingPlan = plan
        message = nil
        defer { purchasingPlan = nil }

        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                switch verification {
                case .verified(let transaction):
                    await transaction.finish()
                    await refreshEntitlement()
                    message = "已解锁 Codelumi Pro"
                case .unverified:
                    message = "购买凭据校验失败，请稍后重试"
                }
            case .userCancelled:
                break                       // 用户自己取消，不弹错误
            case .pending:
                message = "购买待确认，完成后会自动生效"
            @unknown default:
                break
            }
        } catch {
            message = "购买失败：\(error.localizedDescription)"
        }
    }

    func restore() async {
        isLoading = true
        message = nil
        defer { isLoading = false }
        do {
            try await AppStore.sync()       // 会要求输入 Apple ID 密码
            // 同步之后仍为空 = 这个 Apple ID 确实没有有效权益，此时降级是可信的
            await refreshEntitlement(allowDowngrade: true)
            if !isOwned {
                // 🔴 2026-12-12：商店没给出交易、但本地权益成立时，别再报"没找到"。
                //    典型是 TestFlight / 内测渠道（按渠道整体放行）以及离线启动 ——
                //    这时候回一句"没有找到购买"只会让人以为订阅丢了。
                message = EntitlementSnapshot.licensedPro
                    ? "当前已是完整版，无需恢复购买"
                    : "这个 Apple ID 下没有找到有效订阅或购买记录"
            }
        } catch {
            message = "恢复失败：\(error.localizedDescription)"
        }
    }

    // MARK: 权益

    /// 扫一遍已购列表，算出「是否解锁」与「最晚到期时间」。
    ///
    /// `currentEntitlements` 对订阅只返回**仍然有效**的那些，所以到期自然消失；
    /// 非消耗型则一直返回。两者混在一起取 max：有终身就是 nil（永不过期）。
    ///
    /// 🔴 `allowDowngrade` 默认 **false**：这个集合读的是本机收据，
    ///    刚重装 / 离线 / 商店暂时不可用时会返回空 —— 但用户明明买过。
    ///    无条件照空集合降级 = 换机断网就掉权益，而且没有报错。
    ///    只有用户主动「恢复购买」（`AppStore.sync()` 之后）才承认"确实没有"。
    /// 当前 App 的环境标识（`production` / `sandbox` / `xcode`）。
    ///
    /// 🔴 2026-12-08：用来隔离 TestFlight（沙盒）买的权益，别让它跟着快照
    /// 进正式版。`AppTransaction.shared` 是唯一能可靠拿到它的入口。
    static func currentEnvironment() async -> String {
        if let transaction = try? await AppTransaction.shared,
           case .verified(let appTransaction) = transaction {
            return environmentString(appTransaction.environment)
        }
        return "unknown"
    }

    private static func environmentString(_ environment: AppStore.Environment) -> String {
        switch environment {
        case .production: return "production"
        case .sandbox: return "sandbox"
        case .xcode: return "xcode"
        default: return "unknown"
        }
    }

    func refreshEntitlement(allowDowngrade: Bool = false) async {
        var owned = false
        var latestExpiry: Date?
        var latestProductID: String?
        var latestPurchaseEnv: String?
        let env = await Self.currentEnvironment()
        EntitlementSnapshot.markRuntimeEnvironment(env)

        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result else { continue }
            guard Self.entitledProductIDs.contains(transaction.productID) else { continue }
            guard transaction.revocationDate == nil else { continue }
            guard let expiry = transaction.expirationDate else {
                // 非消耗型：没有到期时间 = 永久
                owned = true
                latestExpiry = nil
                latestProductID = transaction.productID
                latestPurchaseEnv = Self.environmentString(transaction.environment)
                break
            }
            guard expiry > Date() else { continue }
            owned = true
            if expiry > (latestExpiry ?? .distantPast) {
                latestExpiry = expiry
                latestProductID = transaction.productID
                latestPurchaseEnv = Self.environmentString(transaction.environment)
            }
        }

        if owned {
            // 交易自身带的环境比 AppTransaction 更可靠：AppTransaction 偶尔会因
            // 网络或收据尚未就绪而返回 unknown，但已验证的交易仍然带着真实环境。
            EntitlementSnapshot.markStoreOwned(true, expiresAt: latestExpiry,
                                              purchaseEnv: latestPurchaseEnv ?? env,
                                              productID: latestProductID)
            // 🔴 2026-12-12：**以最终口径为准**，不要在这里先乐观置 true。
            //    `licensedPro` 会否决「环境对不上 / 来自 Xcode 直装包」的购买，
            //    如果这里仍置 true，页面就会显示已购、功能却又跳订阅页。
            isOwned = EntitlementSnapshot.licensedPro
        } else if allowDowngrade {
            isOwned = false
            EntitlementSnapshot.markStoreOwned(false, expiresAt: nil, productID: nil)
        } else {
            // 商店没给出结论：沿用快照（快照自己会按 expiresAt 判过期）
            isOwned = EntitlementSnapshot.licensedPro
        }
        PickupStore.shared.refreshEntitlement()
    }
}
