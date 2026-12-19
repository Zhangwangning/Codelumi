import Foundation
#if canImport(Combine)
import Combine
#endif

// MARK: ============================================================================
// App Store 链接与「有新版本」检测（2026-12-11 晚 老大）
//
// 两个用途，只有这两处会用：
//   1. 关于页顶部的评分卡 → 直接打开 App Store 的**写评价**页；
//   2. 关于页「版本」这一行 → App Store 上有更新时显示「有新版本 + 下载图标」，
//      点它直接跳 App Store 的 Codelumi 页面。
//
// 🔴 评分星级**不能预填**：`?action=write-review` 只能把用户送到写评价页，
//    星级必须由用户自己点（Apple 没有提供预置星级的参数，硬做等于伪造评价）。
//    所以卡面上画五星是「表达希望」，不是替用户打分。
//
// 🔴 网络说明：`UpdateChecker` 会向 Apple 发**一次** GET（`itunes.apple.com/lookup`），
//    只带 bundle id，不带任何用户数据、不带记录内容；结果缓存 12 小时，
//    失败就静默当作「没有更新」——界面不会因此转圈或报错。
// ============================================================================

enum AppStoreLinks {
    /// App Store 上的数字 ID（Codelumi）
    static let appID = "6838407012"

    /// 打开写评价页（星级仍由用户点）
    static var writeReview: URL {
        URL(string: "itms-apps://itunes.apple.com/app/id\(appID)?action=write-review")
            ?? URL(string: "https://apps.apple.com/app/id\(appID)")!
    }

    /// App 的商店页面（更新提示点了走这里）
    static var appPage: URL {
        URL(string: "itms-apps://itunes.apple.com/app/id\(appID)")
            ?? URL(string: "https://apps.apple.com/app/id\(appID)")!
    }
}

/// 「App Store 上有没有新版本」。
///
/// 只在关于页出现时问一次；结果与时间戳一起存 UserDefaults，12 小时内不再问。
@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()

    /// App Store 上的最新版本号（拿不到就是 nil）
    @Published private(set) var latestVersion: String?
    /// 正在查（界面上不做转圈，只用来避免重复发请求）
    @Published private(set) var isChecking = false

    private static let cacheKey = "codelumi.appStore.latestVersion"
    private static let stampKey = "codelumi.appStore.checkedAt"
    private static let ttl: TimeInterval = 12 * 60 * 60

    private init() {
        latestVersion = UserDefaults.standard.string(forKey: Self.cacheKey)
        // 截图脚手架：`FAKE_UPDATE=1.2.1` 假装商店上有这个版本，
        // 用来验「版本」行的「有新版本 + 下载图标」排版与点击跳转。
        if BuildFlags.scaffoldsEnabled, let fake = ProcessInfo.processInfo.environment["FAKE_UPDATE"] {
            latestVersion = fake
        }
    }

    /// 有更新时返回商店版本号。
    var availableVersion: String? {
        guard let latest = latestVersion else { return nil }
        return isNewer(latest, than: AppVersion.display) ? latest : nil
    }

    var hasUpdate: Bool { availableVersion != nil }

    /// 进页面时调用；12 小时内不重复请求。
    func refreshIfNeeded() {
        let stamp = UserDefaults.standard.double(forKey: Self.stampKey)
        guard Date().timeIntervalSince1970 - stamp > Self.ttl else { return }
        Task { await refresh() }
    }

    func refresh() async {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }

        var components = URLComponents(string: "https://itunes.apple.com/lookup")
        components?.queryItems = [URLQueryItem(name: "bundleId", value: Bundle.main.bundleIdentifier)]
        guard let url = components?.url else { return }

        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 8
            let (data, _) = try await URLSession.shared.data(for: request)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let results = json["results"] as? [[String: Any]],
                  !results.isEmpty,
                  let version = results.first?["version"] as? String else { return }
            latestVersion = version
            UserDefaults.standard.set(version, forKey: Self.cacheKey)
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.stampKey)
        } catch {
            // 没网 / 被墙 / 返回格式变了：当作「不知道」，界面保持显示当前版本
        }
    }

    /// 语义化比较：1.2.10 > 1.2.9（逐段比数字，非数字段按字符串比）
    private func isNewer(_ lhs: String, than rhs: String) -> Bool {
        let a = lhs.split(separator: ".").map(String.init)
        let b = rhs.split(separator: ".").map(String.init)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : "0"
            let y = i < b.count ? b[i] : "0"
            if let xn = Int(x), let yn = Int(y) {
                if xn != yn { return xn > yn }
            } else if x != y {
                return x > y
            }
        }
        return false
    }
}
