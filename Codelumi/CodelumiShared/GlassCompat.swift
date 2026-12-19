import SwiftUI

// MARK: ============================================================================
// 液态玻璃兼容层（2026-11-07）
//
// 背景：`.glassEffect`（Liquid Glass）是 iOS 26 新增 API。
// Codelumi要同时兼容 iOS 18 / 26 / 27，所以统一走这一层：
//
//   · 系统 < 26 / 关闭开关 → `.regularMaterial` 毛玻璃 + 细描边
//   · 系统 >= 26 且开关开 → 真·液态玻璃
//   · 锁屏卡片等显式要求毛玻璃的调用 → `.ultraThinMaterial` + 细描边
//
// 🔴 `ultraThinMaterial` 叠在浅灰页底或同色深色面板上几乎看不见，
//    所以普通内容回退到更实一档的 `.regularMaterial`；锁屏卡片保留原来的分支。
// ============================================================================

enum GlassSettings {
    /// App Group 键：是否使用液态玻璃（外观设置项）
    static let key = "codelumi.usesLiquidGlass"

    /// 🔴 2026-11-23：必须用全 App 唯一的那个实例 ——
    ///    `UserDefaults(suiteName:)` 每调一次是新对象，写入不会通知绑在别处的
    ///    `@AppStorage`（"拨了开关界面不动"的老病根）。
    private static var defaults: UserDefaults { PickupStorage.groupStore }

    /// 当前系统是否支持液态玻璃（iOS 26+）
    static var isSupported: Bool {
        if #available(iOS 26.0, *) { return true } else { return false }
    }

    /// 用户偏好（默认开，读取的是**已保存**的值，可能还没重启生效）
    static var savedPreference: Bool {
        defaults.object(forKey: key) as? Bool ?? true
    }

    /// 写入偏好。**当场生效** —— 各视图通过 `@AppStorage` 观察同一个键。
    static func setEnabled(_ value: Bool) {
        defaults.set(value, forKey: key)
    }

    /// 实际是否走液态玻璃。
    ///
    /// 🔴 2026-12-10 老大：**改回实时生效**。
    ///
    ///    2026-11-24 曾改成「重启后生效」，理由是怕全 App 的玻璃一起重算会卡。
    ///    但码上取这类 App 都能当场切换 —— 说明这个顾虑不成立：
    ///    玻璃外壳只是换一个材质分支，`glassEffect` 的绘制由系统负责，
    ///    重算成本远低于自己画一层模糊 + 遮罩。
    ///
    ///    现在读实时偏好，配合 `@AppStorage` 做到「拨开关当场变」。
    static var isActive: Bool { isSupported && savedPreference }
}

/// 真正的材质外壳。
///
/// 材质分支收在这里，调用方（`appGlass`）保持简单。
///
/// 2026-12-10：**观察 `codelumi.usesLiquidGlass`，拨开关当场生效**
///（`@AppStorage` 绑定同一个键；2026-11-24 那版「重启生效」的快照已删除）。
private struct GlassShell<S: Shape, Content: View>: View {
    // 🔴 2026-11-24：原来这里是 `@AppStorage`，键一变全 App 的玻璃当场重画（实时生效）。
    //    改回「重启生效」后就不该再观察这个键 —— 读启动快照一次，运行期恒定。
    /// 观察同一个键：拨开关时 SwiftUI 会重建这个外壳，材质当场切换。
    @AppStorage(GlassSettings.key, store: PickupStorage.groupStore)
    private var enabled: Bool = true
    @Environment(\.colorScheme) private var colorScheme

    let shape: S
    let tint: Color?
    let interactive: Bool
    /// 强制走毛玻璃（连 iOS 26 也不用`.glassEffect`）。
    /// 只有「锁屏卡片样式 = 默认」这一处需要 —— 那是用户显式选的观感，不是系统能力判断。
    let forceMaterial: Bool
    /// 是否受「外观 › 液态玻璃」总开关影响。实时活动有自己的锁屏卡片样式，
    /// 必须传 `false`：否则总开关关闭时，用户选的「液态玻璃」会悄悄变成毛玻璃，
    /// 样式名称和实际观感对不上。
    let respectsGlobalSetting: Bool
    /// 玻璃档位：`Glass.regular`（系统默认，有一层乳白底）还是 `Glass.clear`（真正透明，
    /// 只留折射与高光）。锁屏卡的「液态玻璃」要后者 —— 老大要的是能看见壁纸的那种透明。
    let clearGlass: Bool
    let content: Content

    init(shape: S, tint: Color?, interactive: Bool, forceMaterial: Bool = false,
         respectsGlobalSetting: Bool = true,
         clearGlass: Bool = false,
         @ViewBuilder content: () -> Content) {
        self.shape = shape
        self.tint = tint
        self.interactive = interactive
        self.forceMaterial = forceMaterial
        self.respectsGlobalSetting = respectsGlobalSetting
        self.clearGlass = clearGlass
        self.content = content()
    }

    var body: some View {
        if #available(iOS 26.0, *), !forceMaterial,
           (!respectsGlobalSetting || enabled) {
            let base = clearGlass ? Glass.clear : Glass.regular
            let tinted = tint.map { base.tint($0) } ?? base
            let final = interactive ? tinted.interactive() : tinted
            content.glassEffect(final, in: shape)
        } else if forceMaterial {
            // 🔴 2026-11-08 iOS 18 实测：tint 必须画在**内容下方**。
            //    早先写成 `.overlay { shape.fill(tint) }`，会把按钮文字盖住
            //    （详情页「标记为已取」的字直接看不见）。
            //    tint 自带 alpha（调用点传 0.65），叠两层把有效不透明度抬到 ~0.88，
            //    观感才贴近液态玻璃的实心感，白字对比也够。
            content
                .background {
                    ZStack {
                        shape.fill(.ultraThinMaterial)
                        if let tint {
                            shape.fill(tint)
                            shape.fill(tint)
                        }
                    }
                }
                .overlay {
                    // 毛玻璃没有液态玻璃的镜面高光，用一圈极淡描边找边界
                    shape.stroke(.white.opacity(0.16), lineWidth: 0.5)
                }
        } else {
            // 🔴 2026-12-17 老大：关闭液态玻璃后按钮要保留毛玻璃观感。
            //    `ultraThinMaterial` 在浅色页底 / 深色同色面板上几乎看不见，
            //    改用更实一档的 `.regularMaterial`：浅色下是白雾，深色下是灰雾，
            //    两种模式都和页面底拉开层次；品牌色仍叠在材质上。
            //    锁屏卡片走的是 `forceMaterial` 分支，不受这里影响。
            content
                .background {
                    ZStack {
                        shape.fill(.regularMaterial)
                        if colorScheme == .dark {
                            // 深色面板和按钮底常常是同一个灰阶；补一层极淡白雾，
                            // 让普通按钮（分享页「完成」/底部三个圆形按钮）浮得起来。
                            shape.fill(.white.opacity(0.06))
                        }
                        if let tint {
                            shape.fill(tint)
                            shape.fill(tint)
                        }
                    }
                }
                .overlay {
                    shape.stroke(
                        colorScheme == .dark ? Color.white.opacity(0.18)
                                             : Color.primary.opacity(0.12),
                        lineWidth: 0.5
                    )
                }
        }
    }
}

extension View {
    /// 统一玻璃外壳：支持则液态玻璃，否则 `.regularMaterial` 毛玻璃回退。
    /// - Parameters:
    ///   - shape: 玻璃形状（`.rect(cornerRadius:)` / `.capsule` / `.circle`）
    ///   - tint: 可选染色（液态玻璃下生效；毛玻璃下用同色极淡叠层近似）
    ///   - interactive: 是否要按下形变（仅液态玻璃支持）
    func appGlass<S: Shape>(_ shape: S,
                            tint: Color? = nil,
                            interactive: Bool = false) -> some View {
        GlassShell(shape: shape, tint: tint, interactive: interactive) { self }
    }
}

// MARK: - 锁屏卡片材质（2026-12-12）

/// 锁屏卡片的两种观感，用户在「设置 › 实时活动 › 锁屏卡片」里选。
///
/// 🔴 2026-12-12 老大：「在点击到锁屏卡片时，在页面的下方区域显示两个切换按钮：
///    默认、液态玻璃，用于切换锁屏卡片的显示样式，没有液态玻璃的 iOS 系统使用毛玻璃材质即可」。
///    两档都只是**换一层材质**，内容、内边距、品牌色 tint 全都不动 ——
///    所以它不能走 `GlassSettings`（那是全 App 的外观总开关），必须自己一个键。
enum LiveActivityCardStyle: String, CaseIterable, Identifiable {
    /// 系统毛玻璃：iOS 26 上也用它（用户主动选的"朴素款"）
    case standard
    /// 液态玻璃：iOS 26+ 才是真玻璃，更早的系统自动退回毛玻璃
    case glass
    /// 黑色玻璃（2026-12-13 老大要求）：深底透出壁纸，深色壁纸上更好看
    case black
    /// 白色玻璃：浅底透出壁纸，浅色壁纸上更干净
    case white

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: return "默认"
        case .glass:    return "液态玻璃"
        case .black:    return "深色"
        case .white:    return "浅色"
        }
    }

    /// App Group 键 —— 锁屏卡由**小组件进程**渲染，读不到 App 自己的 standard 域
    static let key = "codelumi.liveActivity.cardStyle"

    private static var defaults: UserDefaults { PickupStorage.groupStore }

    /// 2026-12-14 老大最终口径：四种卡片样式**全部免费**，不再有权益判断。
    var requiresPro: Bool { false }

    /// 当前权益下**实际生效**的样式：非 Pro 一律回落「默认」。
    /// 用户订阅后再选，`current` 里存的那一档会自动重新生效，不用重选。
    static var effective: Self { current }

    /// 没选过时：一律「默认」（系统毛玻璃）—— 2026-12-14 晚口径。
    static var current: Self {
        if let raw = defaults.string(forKey: key), let style = Self(rawValue: raw) {
            return style
        }
        return .standard
    }

    static func set(_ style: Self) {
        defaults.set(style.rawValue, forKey: key)
    }

    /// 这一档在当前系统上实际会画成什么（给分段控件的副标题/无障碍用）
    var effectiveOnThisSystem: Self {
        (isGlass && !GlassSettings.isSupported) ? .standard : self
    }

    /// 黑色 / 白色玻璃：在玻璃板上再盖一层 50% 的纯色。
    ///
    /// `Glass.tint` 只是很轻的染色，压不出用户要的 50% 黑 / 白；这里单独作为
    /// 色层叠在玻璃之上、内容之下，确保观感就是「50% 黑玻璃 / 50% 白玻璃」。
    var glassWash: Color? {
        switch self {
        case .black: return Color.black.opacity(0.5)
        case .white: return Color.white.opacity(0.5)
        default:     return nil
        }
    }

    /// 这一档要用"真玻璃"（iOS 26+ 有 `Glass`，否则退毛玻璃）
    var isGlass: Bool { self != .standard }

    /// 卡片上的文字该用深墨还是浅墨 —— 白色玻璃必须翻成黑字，否则读不出来
    var prefersDarkInk: Bool { self == .white }
}

extension View {
    /// 锁屏卡片的底层材质。`.glass` 在 iOS 26+ 是真液态玻璃，其余情况一律毛玻璃。
    /// 与 `appGlass` 的区别只有一条：这里**不看**全 App 的液态玻璃总开关 ——
    /// 锁屏卡的样式是单独一项设置，不该被「外观 › 液态玻璃」连坐。
    func liveActivityCardSurface<S: Shape>(_ shape: S,
                                           style: LiveActivityCardStyle,
                                           tint: Color? = nil) -> some View {
        GlassShell(shape: shape,
                   tint: tint,
                   interactive: false,
                   forceMaterial: !style.isGlass,
                   respectsGlobalSetting: false,
                   clearGlass: style.isGlass) { self }
    }
}

// MARK: - `widgetAccentedRenderingMode` 兼容（2026-11-11 支持 iOS 17）

// `.widgetAccentedRenderingMode(.fullColor)` 是 iOS 18 才有的 API：灵动岛折叠态 /
// 小组件里不声明的话，方形品牌图会被 accented 渲染管线涂成单色灰块。
// 部署目标降到 iOS 17 后这行编不过；iOS 17 还没有「着色小组件」管线，本来也不会被重涂，
// 低版本直接返回原图即可。
extension Image {
    @ViewBuilder
    func widgetAccentedFullColor() -> some View {
        if #available(iOS 18.0, *) {
            self.widgetAccentedRenderingMode(.fullColor)
        } else {
            self
        }
    }
}
