import SwiftUI
import UIKit

// MARK: - 身份码平台
//
// 🔴 合规边界（2026-12-10 老大明确，App Store 审核的生死线）：
//
//    只做**跳转唤起**。
//    · 不抓取、不解析、不渲染平台的身份码 / 订单数据
//    · 不做抓包、不做登录同步、不注入 WebView
//    · 点了就是交给对方 App 自己的页面，剩下的一律不碰
//
//    所以这里**只有 scheme 和 App Store 链接**，没有任何 API 调用。
//    任何"顺便读一下身份码内容"的想法都是审核红线，别加。

/// 四家可跳转的平台。
enum IdentityCodePlatform: String, CaseIterable, Identifiable, Hashable {
    case taobao
    case cainiao
    case pinduoduo

    var id: String { rawValue }

    var title: String {
        switch self {
        case .taobao:    return "淘宝身份码"
        case .cainiao:   return "菜鸟出库码"
        case .pinduoduo: return "拼多多身份码"
        }
    }

    /// 跳转链接。
    ///
    /// · 菜鸟  `cainiao://desktop/station_code` —— 官方深链，直达出库码
    /// · 淘宝  走 tbopen 桥接，`h5Url` 指向身份码页 `authCode.html`
    /// · 拼多多 / 抖音  没有身份码页的官方深链，只能拉起 App 首页
    ///
    /// 四个都保留可点（老大 2026-12-10：能用与否是一回事，入口要齐），
    /// 是否直达由 `directToCode` 标注，菜单和设置页据此提示用户。
    /// 哪天官方放出深链，改这里一行即可，不用动 UI。
    var url: URL? {
        switch self {
        case .cainiao:
            return URL(string: "cainiao://desktop/station_code")
        case .taobao:
            let page = "https://market.m.taobao.com/app/cn-yz/multi-activity/authCode.html"
            var components = URLComponents(string: "taobao://m.taobao.com/tbopen/index.html")
            components?.queryItems = [URLQueryItem(name: "h5Url", value: page)]
            return components?.url
        case .pinduoduo:
            // 🔴 2026-12-10 老大定：**用 UID** —— 走活动落地页，能落到自己
            //    的「取快递」页面。代价是要过一道 Safari（系统会问
            //    「在拼多多中打开此页」），这一步换来的是**直达本人账号**，
            //    比开首页再自己找入口省事。
            //
            //    没装拼多多时不打开浏览器 —— 见 `installProbeURL`。
            var link = "https://yangkeduo.com/mdkd/dp/naruto/mdkd300?campaign=mdkd&template_id=mdkd300"
            let uid = IdentityCodeSettings.pinduoduoUID
            if !uid.isEmpty { link += "&uid=\(uid)" }
            return URL(string: link)
        }
    }

    /// 判断「App 是否已安装」用的 scheme。
    ///
    /// 🔴 为什么不能用 `url` 判断：拼多多走的是 https 落地页，
    ///    `canOpenURL(https)` 永远是 true —— 没装 App 也会打开浏览器。
    ///    探测必须用 App 自己的 scheme。
    var installProbeURL: URL? {
        switch self {
        case .taobao:    return URL(string: "taobao://")
        case .cainiao:   return URL(string: "cainiao://")
        case .pinduoduo: return URL(string: "pinduoduo://")
        }
    }

    /// 是否**直达**身份码 / 出库码页面。
    ///
    /// false 表示只能打开 App 首页，用户还需自己进到身份码页面 ——
    /// 拼多多、抖音属于这一类（没有公开的深链）。
    var directToCode: Bool {
        switch self {
        case .taobao, .cainiao: return true
        case .pinduoduo: return false
        }
    }

    /// 菜单里的一行说明（只在非直达时用）。
    var routeNote: String? {
        directToCode ? nil : "仅打开 App，需手动进入身份码"
    }

    /// 对应 App 的 App Store 地址（未安装时引导下载用）。
    var appStoreURL: URL? {
        switch self {
        case .taobao:    return URL(string: "https://apps.apple.com/cn/app/id387682726")
        case .cainiao:   return URL(string: "https://apps.apple.com/cn/app/id514675673")
        case .pinduoduo: return URL(string: "https://apps.apple.com/cn/app/id1044283059")
        }
    }

    /// 品牌图标资源（复用 `CourierBrand` 那套资产，不另做一套）。
    var asset: String? {
        switch self {
        case .taobao:    return "brand-taobao"
        case .cainiao:   return "brand-cainiao"
        case .pinduoduo: return "brand-pinduoduo"
        }
    }

    /// 资产缺失时的兜底符号。
    var symbol: String {
        switch self {
        case .taobao:    return "bag.fill"
        case .cainiao:   return "truck.box.fill"
        case .pinduoduo: return "cart.fill"
        }
    }
}

// MARK: - 位置

/// 身份码入口的三种摆放。**互斥**，只能选一个。
///
/// 🔴 2026-12-10 老大：「要么顶部按钮要么悬浮按钮，怎么能两者都显示呢」——
///    原来做成两个独立开关、还能同时开，逻辑上说不通（同一件事给两个入口）。
///    收成单选后，「都不显示」也改成「隐藏不显示」，语义是**隐藏按钮**而不是
///    "两个都关"。
enum IdentityCodePlacement: String, CaseIterable, Identifiable {
    case top
    case floating
    case hidden

    var id: String { rawValue }

    var title: String {
        switch self {
        case .top:      return "顶部按钮"
        case .floating: return "悬浮按钮"
        case .hidden:   return "隐藏不显示"
        }
    }

    var showsTop: Bool { self == .top }
    var showsFloating: Bool { self == .floating }
}

// MARK: - 设置

/// 身份码的两个位置开关 + 每平台开关。
///
/// 存在 App Group 的 UserDefaults：设置页写，主界面读。
/// 不在小组件里用，但走同一个域省得再造一套存储。
enum IdentityCodeSettings {
    private static var store: UserDefaults { PickupStorage.sharedDefaults }

    private static let placementKey = "codelumi.identityCode.placement"
    private static let platformKey = "codelumi.identityCode.platforms"
    // 旧版（两个独立开关）留下的键，只为读一次做迁移
    private static let legacyTopKey = "codelumi.identityCode.topButton"
    private static let legacyFloatingKey = "codelumi.identityCode.floatingButton"

    /// 入口位置。默认「顶部按钮」。
    ///
    /// 没写过分两种：全新用户直接给 `.top`；
    /// 装过旧版（两个布尔）的，按旧值迁移一次 —— 顶部开→顶部、只开悬浮→悬浮、
    /// 都关→隐藏。
    static var placement: IdentityCodePlacement {
        if let raw = store.string(forKey: placementKey),
           let value = IdentityCodePlacement(rawValue: raw) {
            return value
        }
        let legacyTop = store.object(forKey: legacyTopKey) as? Bool
        let legacyFloating = store.object(forKey: legacyFloatingKey) as? Bool
        if legacyTop == nil, legacyFloating == nil { return .top }
        if legacyFloating == true, legacyTop != true { return .floating }
        if legacyTop == false, legacyFloating == false { return .hidden }
        return .top
    }

    static func setPlacement(_ value: IdentityCodePlacement) {
        store.set(value.rawValue, forKey: placementKey)
        // 🔴 2026-12-10：**必须发通知**。
        //    位置存在 UserDefaults 里，而设置页的当前值、首页的顶栏/悬浮按钮
        //    都是普通 `@State` / computed —— SwiftUI 不知道 UserDefaults 变了。
        //    不通知就出现「选了悬浮按钮，返回后显示位置还写着顶部按钮、桌面上
        //    按钮也没换位置」（老大真机截图确认）。
        NotificationCenter.default.post(name: .identityCodeSettingsChanged, object: nil)
    }

    /// 顶部按钮是否显示（主界面用，从 placement 派生）。
    static var showsTopButton: Bool { placement.showsTop }

    /// 悬浮按钮是否显示（同上）。
    static var showsFloatingButton: Bool { placement.showsFloating }

    /// 用户勾选的平台。没有存过就全选。
    static var enabledPlatforms: Set<IdentityCodePlatform> {
        guard let raw = store.array(forKey: platformKey) as? [String] else {
            return Set(IdentityCodePlatform.allCases)
        }
        return Set(raw.compactMap(IdentityCodePlatform.init(rawValue:)))
    }

    /// 菜单里要显示的平台：用户启用的全部（含只能打开首页的拼多多 / 抖音）。
    static var menuPlatforms: [IdentityCodePlatform] {
        let enabled = enabledPlatforms
        return IdentityCodePlatform.allCases.filter { enabled.contains($0) }
    }

    /// 是否有任何可用的身份码入口（顶部或悬浮至少开一个，且至少一个平台可跳）。
    static var hasVisibleEntry: Bool {
        (showsTopButton || showsFloatingButton) && !menuPlatforms.isEmpty
    }

    static func setPlatform(_ platform: IdentityCodePlatform, _ on: Bool) {
        var set = enabledPlatforms
        if on { set.insert(platform) } else { set.remove(platform) }
        store.set(set.map(\.rawValue), forKey: platformKey)
        NotificationCenter.default.post(name: .identityCodeSettingsChanged, object: nil)
    }

    // MARK: 拼多多多多号

    /// 拼多多的**多多号**（「我的 › 我的资料 › 多多号」，如 `227623385416`）。
    ///
    /// 🔴 2026-12-10 老大：「码上取」跳拼多多时带 `uid`，落地页才知道是谁。
    ///    我们的这个值只能由用户自己填 —— 多多号是公开的账号标识，
    ///    填了之后落地页能直接定位到本人；留空就不带这个参数。
    static var pinduoduoUID: String {
        get { (store.string(forKey: pinduoduoUIDKey) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines) }
        set {
            store.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines),
                      forKey: pinduoduoUIDKey)
            NotificationCenter.default.post(name: .identityCodeSettingsChanged, object: nil)
        }
    }

    /// 🔴 键名对外可见：设置页用 `@AppStorage` 直接绑它，
    ///    输入即落盘 —— 之前用 `@State` 记账本，退出页面一重建就丢。
    static let pinduoduoUIDKey = "codelumi.identityCode.pinduoduoUID"
}

// MARK: - 跳转

enum IdentityCodeLaunchResult {
    case opened
    case notInstalled
    case failed
    /// 没有稳定深链（理论上不会走到 —— 菜单只列有 url 的平台）
    case unavailable
}

/// 跳转执行者。**只做 `openURL`，不碰任何内容**。
enum IdentityCodeLauncher {
    static func open(_ platform: IdentityCodePlatform) -> IdentityCodeLaunchResult {
        guard let url = platform.url else { return .failed }
        // 安装与否看 scheme，不看最终 url —— 拼多多是 https 落地页，
        // 没装 App 时 `canOpenURL(https)` 依然为 true，会一头钻进浏览器。
        if let probe = platform.installProbeURL,
           !UIApplication.shared.canOpenURL(probe) {
            return .notInstalled
        }
        UIApplication.shared.open(url, options: [:]) { success in
            if !success {
                NotificationCenter.default.post(name: .identityCodeOpenFailed,
                                                object: nil,
                                                userInfo: ["platform": platform.title])
            }
        }
        return .opened
    }
}

extension Notification.Name {
    static let identityCodeOpenFailed = Notification.Name("codelumi.identityCode.openFailed")
    /// 位置 / 平台开关变化。设置页与首页都监听它来刷新。
    static let identityCodeSettingsChanged = Notification.Name("codelumi.identityCode.settingsChanged")
}
