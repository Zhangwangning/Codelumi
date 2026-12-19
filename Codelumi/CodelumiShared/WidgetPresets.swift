import SwiftUI
import WidgetKit

/// 刷新小组件时间线的薄封装。
///
/// 原来定义在 `WidgetBackgroundImage.swift` 里 —— 那个文件随自定义背景一起删了，
/// 但别处还在用它（改了显示内容、换图标这类设置要立刻刷桌面）。
enum WidgetCenterBridge {
    static func reload(_ presetID: String) {
        WidgetCenter.shared.reloadTimelines(ofKind: presetID)
    }

    static func reloadAll() {
        WidgetCenter.shared.reloadAllTimelines()
    }
}
import WidgetKit

// MARK: ============================================================================
// 桌面小组件「款式」清单（2026-11-22 重构）
//
// 开发者原话：「桌面小组件中上面的显示内容的几个开关就不要了，我们直接可以内置多个
// 不同尺寸的小组件，当前显示不同内容的小组件我们根据尺寸做好，用户直接选择对应的
// 添加就行」。
//
// 也就是把 **「一个组件 + 六个显示开关」** 换成 **「多个组件，每个固定一种版式」**。
//
// 🔴 2026-11-22 晚定稿（开发者：「中尺寸待取清单的详情页面中的显示开关应该有 4 个…
//    这三个尺寸的小组件名称统一为待取清单，这个三个小组件的尺寸可以小中大切换」）：
//    · **清单款三条**（精简 / 中 / 大），都叫「待取清单」，都声明 小+中+大 三种尺寸 ——
//      图库里各占一条，拖到桌面后长按即可换尺寸；
//    · 三个开关组：中/大/超大 = 取件地址 + 快递公司 + 快递驿站 + 完整信息；
//      精简款（小）只有 快递驿站 + 快递公司；
//    · 其余 7 个版式**按尺寸各占一条**（如「最近一件」小/中/大三条互不通用）。
//
// 🔴 为什么每个款式必须是独立的 `kind`（而不是同一个 kind 加参数）：
//    WidgetKit 的条目按 `kind` 注册，系统「小组件库」里**一个 kind 就是一条卡片**，
//    各自有名字、简介、尺寸。想让用户在图库里直接挑到「只有取件码的小尺寸」和
//    「带驿站的 3 条清单」，就只能拆成两个 kind —— 一个 kind 无论怎么配置都只占一条。
//
// 🔴 为什么每个 kind 只声明**一个**尺寸：
//    声明多个尺寸时图库里只有一条，用户拖到桌面后再长按能切成别的尺寸，
//    切过去就变成另一种行数（「取件码 · 极简」切到大尺寸会突然铺 8 行），
//    与这条款式的名字对不上。一个 kind 一个尺寸，名字才诚实。
//    唯一例外是 `.all`：iPad 横版超大与 iPhone 竖版超大是两块完全不同的画布，
//    但内容口径相同，合并成一条才不会在图库里出现两个同名条目。
//
// ⚠️ 与 App 侧的分工：`WidgetSettingsView` 用**同一份清单**渲染「款式库」与详情页的
//    等比预览 —— 桌面小组件无法在 App 内真正添加（系统不允许），
//    唯一能给用户看的真实形态，就是在 App 里用同一份视图代码按真实尺寸渲染一次。
// ============================================================================

// MARK: - 每行显示到哪一层（用户可调）

/// 清单款每一行**能**显示哪些字段 —— 也就是详情页里那排开关。
///
/// 开发者 2026-11-22 晚定稿：
///   · 中 / 大（还有超大）四个开关：**取件地址 / 快递公司 / 快递驿站 / 完整信息**；
///   · 小尺寸两个开关：**快递驿站 / 快递公司** —— 158pt 里一行副标题都勉强，
///     地址与「完整信息」放进去只会变成「馨月湖小区南门…」这种半截字。
///
/// 取件码与柜位不在其中：码是这款组件存在的唯一理由，柜位跟码同一行、不占第二行宽度。
enum WidgetDisplayField: String, CaseIterable, Identifiable {
    case address
    case company
    case station
    /// 一把全开的总开关 —— 不想逐项点时直接开它
    case complete

    var id: String { rawValue }

    var title: String {
        switch self {
        case .address:  return "取件地址"
        case .company:  return "快递公司"
        case .station:  return "快递驿站"
        case .complete: return "完整信息"
        }
    }
}

/// 四个开关的真值（App Group）。
///
/// 🔴 一行**能不能**显示某字段由款式决定（`WidgetPreset.fields`），
///    这一行**要不要**显示由用户决定 —— 两层不能混：
///    小尺寸款式根本没有「地址」这一项，用户在详情页也就看不到它。
enum WidgetDisplaySetting {
    static let addressKey = "codelumi.widget.showAddress"
    static let companyKey = "codelumi.widget.showCompany"
    static let stationKey = "codelumi.widget.showStation"
    static let completeKey = "codelumi.widget.showComplete"

    /// 四个开关的当前状态（`complete` 是一把总开关，不改其余三个的值）。
    struct State {
        var address: Bool
        var company: Bool
        var station: Bool
        var complete: Bool
    }

    private static var store: UserDefaults {
        UserDefaults(suiteName: PickupStorage.appGroupID) ?? .standard
    }

    /// 默认：驿站 + 地址开、公司关、完整信息关 —— 与改造前大尺寸的默认观感一致。
    /// 判据是「这个键从没被写过」，写过就照写的来（`store.bool` 读不到时返回 false，
    /// 直接用会把默认值吃掉，所以统一走 `flag(_:default:)`）。
    static var state: State {
        State(address: flag(addressKey, default: true),
              company: flag(companyKey, default: false),
              station: flag(stationKey, default: true),
              complete: flag(completeKey, default: false))
    }

    private static func flag(_ key: String, default def: Bool) -> Bool {
        store.object(forKey: key) == nil ? def : store.bool(forKey: key)
    }

    /// 只落盘，不重画 —— 调用方负责 `WidgetCenter.shared.reloadAllTimelines()`。
    static func setAddress(_ on: Bool) { store.set(on, forKey: addressKey) }
    static func setCompany(_ on: Bool) { store.set(on, forKey: companyKey) }
    static func setStation(_ on: Bool) { store.set(on, forKey: stationKey) }
    static func setComplete(_ on: Bool) { store.set(on, forKey: completeKey) }

    static func set(_ field: WidgetDisplayField, _ on: Bool) {
        switch field {
        case .address:  setAddress(on)
        case .company:  setCompany(on)
        case .station:  setStation(on)
        case .complete: setComplete(on)
        }
    }
}

// MARK: - 版式（画面怎么组织）

/// 小尺寸的**版式**。与 `WidgetContent` 是两件事：
/// `content` 决定「列表里每条显示到哪一层」，`layout` 决定「这块画布长什么样」。
///
/// 🔴 2026-11-22 开发者：「你多几个小尺寸的小组件，不全是取件列表啊，还可以是
///    今日待取数量单独做一个，发散思维」。列表是「逐条读码」的形态，
///    但桌面上经常只想知道**一个数**（几件没取）、或者**一个码**（最近那件），
///    这些用列表画出来是浪费 —— 所以小尺寸另开四条非列表版式。
enum WidgetLayout: String {
    /// 取件码列表（现有全部款式都是这一种）
    case list
    /// 取件进度：**今日到件数 + 取件进度**（2026-11-22 合并原来两款）
    case todayProgress
    /// 单码聚焦：只放一件，取件码放到最大
    case focusCode
    /// 驿站分布：哪个驿站还压着几件
    case stationBars
    /// 最久未取：压了几天 + 那一件的取件码
    case oldestPending
    /// 取件码卡片：一件一件看（右侧竖排切换）+ 右上角一键拷贝
    case codeCard
}
/// 小组件点击行为（2026-11-25）。
///
/// 取件进度这类展示款，有人只摆在桌面看数字，不想一点就进 App。
/// 🔴 实现关键（来自 Widgy 的做法）：把点击绑到 **AppIntent**，而不是 URL。
///    `AppIntent` 在小组件扩展进程里执行，**不会启动宿主 App**。
///    `.widgetURL(无效 scheme)` 那套没用 —— 系统会回退到默认的"打开 App"。
enum WidgetTapSetting {
    private static let prefix = "codelumi.widget.tapJump."

    static func key(for layout: WidgetLayout) -> String {
        prefix + String(describing: layout)
    }

    /// 默认允许跳转（与升级前一致）。
    static func isEnabled(_ layout: WidgetLayout) -> Bool {
        let defaults = PickupStorage.sharedDefaults
        guard defaults.object(forKey: key(for: layout)) != nil else { return true }
        return defaults.bool(forKey: key(for: layout))
    }

    static func set(_ enabled: Bool, for layout: WidgetLayout) {
        PickupStorage.sharedDefaults.set(enabled, forKey: key(for: layout))
    }
}

/// 待取清单小组件的取件码字号。四个尺寸共用同一个偏好。
enum WidgetCodeFontSize: String, CaseIterable, Identifiable {
    case standard
    case clear
    case prominent

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard:  return "标准"
        case .clear:     return "清晰"
        case .prominent: return "醒目"
        }
    }

    var pointSize: CGFloat {
        switch self {
        case .standard:  return 13
        case .clear:     return 14
        case .prominent: return 15
        }
    }

    private static let key = "codelumi.widget.codeFontSize"

    static var current: WidgetCodeFontSize {
        guard let raw = PickupStorage.groupStore.string(forKey: key),
              let value = WidgetCodeFontSize(rawValue: raw) else {
            return .standard
        }
        return value
    }

    static func set(_ value: WidgetCodeFontSize) {
        PickupStorage.groupStore.set(value.rawValue, forKey: key)
        WidgetCenterBridge.reloadAll()
        NotificationCenter.default.post(name: .widgetCodeFontSizeChanged, object: nil)
    }
}

extension Notification.Name {
    static let widgetCodeFontSizeChanged = Notification.Name("codelumi.widget.codeFontSize.changed")
}

/// 小组件勾选后的更新方式。
///
/// `immediate`：小组件立即移除条目，不做淡出；实时活动只做尽力而为的更新。
/// `nativeAnimation`：保留系统勾选反馈和约 1.1 秒的条目停留。
/// `syncLiveActivity`：使用 `LiveActivityIntent`，实时活动先更新；小组件刷新的实际延迟更高，条目约 4 秒后收起。
enum WidgetToggleBehavior: String, CaseIterable, Identifiable {
    case immediate
    case nativeAnimation
    case syncLiveActivity

    var id: String { rawValue }

    var title: String {
        switch self {
        case .immediate:        return "立即更新"
        case .nativeAnimation:  return "原生动画"
        case .syncLiveActivity: return "同步实时活动"
        }
    }

    private static let key = "codelumi.widget.toggleBehavior"

    /// 实时活动未启用（或非 Pro）时，不显示「同步实时活动」这一档。
    static var available: [WidgetToggleBehavior] {
        allCases.filter { $0 != .syncLiveActivity || LiveActivitySetting.isEnabled }
    }

    static var stored: WidgetToggleBehavior {
        guard let raw = PickupStorage.groupStore.string(forKey: key),
              let value = WidgetToggleBehavior(rawValue: raw) else {
            return .nativeAnimation
        }
        return value
    }

    /// 读取时也做一次兜底：即使之前选了同步，实时活动关闭后按原生动画执行。
    static var current: WidgetToggleBehavior {
        if stored == .syncLiveActivity && !LiveActivitySetting.isEnabled {
            return .nativeAnimation
        }
        return stored
    }

    static func set(_ value: WidgetToggleBehavior) {
        guard value != .syncLiveActivity || LiveActivitySetting.isEnabled else { return }
        PickupStorage.groupStore.set(value.rawValue, forKey: key)
        WidgetCenterBridge.reloadAll()
        NotificationCenter.default.post(name: .widgetToggleBehaviorChanged, object: nil)
    }
}

extension Notification.Name {
    static let widgetToggleBehaviorChanged = Notification.Name("codelumi.widget.toggleBehavior.changed")
}


// MARK: - 款式

struct WidgetPreset: Identifiable, Hashable {
    /// 同时是 WidgetKit 的 `kind`。系统按它认条目。
    ///
    /// 🔴 **发出去之后不可改**：改了等于换了一个组件 —— 老用户桌面上那个实例
    ///    会变成「无法载入」的空框。追加新款只能新增 id，不能改现有的。
    let id: String
    /// 系统小组件库里的标题（同时也是 App 款式库里的名字）。
    let name: String
    /// 系统小组件库里的简介。一句话说清「显示什么 + 几条」。
    let summary: String
    /// 支持的尺寸。99% 的款式只有一个；见文件头 `.all` 的例外说明。
    let families: [WidgetFamily]
    /// 版式。默认列表。
    var layout: WidgetLayout = .list
    /// 这一款在详情页里露哪几个开关（`WidgetDisplayField` 的顺序即显示顺序）。
    ///
    /// 🔴 小尺寸清单款只有驿站与公司两项；中 / 大 / 超大四个都有。
    ///    这是**款式能力**，不是用户偏好 —— 用户偏好存在 `WidgetDisplaySetting`。
    var fields: [WidgetDisplayField] = WidgetDisplayField.allCases

    /// 库里展示用的尺寸（仅 App 款式库用）。
    ///
    /// 🔴 2026-11-23 老大：「待取清单在设置里把中尺寸和大尺寸也做一份，不然我以为它没有其他尺寸」——
    ///    一款支持三档尺寸时，系统图库只算**一条**，但 App 里的款式库如果也只画一张，
    ///    用户会以为"它只有小尺寸"。所以库里按 `libraryVariants` 展开成三张卡，
    ///    只改**预览画多大**，kind 与系统注册完全不变。
    var displayFamily: WidgetFamily? = nil

    /// 主尺寸（预览、尺寸标签都以它为准）。
    var family: WidgetFamily { displayFamily ?? families[0] }

    /// App 款式库里的展示条目。
    ///
    /// 🔴 2026-12-09 重写：**一款就是一条**，不再按尺寸展开。
    ///
    ///    原来多尺寸款会展开成「待取清单（小）」「待取清单（中）」… 各一条，
    ///    18 款展开后图库里几十张卡，用户根本分不清点哪张、背景又设在谁身上。
    ///    现在 4 款就是 4 张卡，卡上标明支持哪些尺寸。
    var libraryVariants: [WidgetPreset] { [self] }  

    /// 尺寸档位标识（图库去重 / 分组用）。
    private static func tierKey(_ family: WidgetFamily) -> String {
        switch family {
        case .systemSmall: "small"
        case .systemMedium: "medium"
        case .systemLarge: "large"
        default: "extraLarge"
        }
    }

    /// 库里的列表身份：同一款的三个尺寸必须互不相同，否则 `ForEach` 会认成同一条。
    var libraryID: String { id + "-" + String(describing: family) }

    /// 免费版只能用**小 / 中**（`WidgetPageSize.freeFamilies`），大尺寸以上要 Pro。
    ///
    /// 🔴 判定看「这条款式的主尺寸」而不是全部 families：`.all` 是超大档，
    ///    两个 family 都超出免费档，用主尺寸判一次就够。
    var needsPro: Bool { !WidgetPageSize.isFreeFamily(family) }

    /// 尺寸标签（列表右侧）。
    var sizeName: String {
        switch family {
        case .systemSmall: "小"
        case .systemMedium: "中"
        case .systemLarge: "大"
        default: "超大"
        }
    }

    /// 这款要不要在详情页露出「显示内容」开关。
    ///
    /// 只有清单款露：非清单版式（取件进度 / 单码 / 驿站分布…）画什么由版式本身决定，
    /// 摆一排开关在那儿却不起作用，比没有更糟。
    var isCustomizable: Bool { layout == .list }

    /// 这一款生效的显示选项。
    ///
    /// 「完整信息」是一把总开关：开了就三项全显示（只显示本款**具备**的字段，
    /// 小尺寸款就算开了它也不会凭空长出地址行）。
    var options: WidgetDisplayOptions {
        let state = WidgetDisplaySetting.state
        let complete = fields.contains(.complete) && state.complete
        return WidgetDisplayOptions(
            showsCompany: fields.contains(.company) && (complete || state.company),
            showsStation: fields.contains(.station) && (complete || state.station),
            showsAddress: fields.contains(.address) && (complete || state.address),
            showsLocker: true)
    }
}

// ⚠️ 「款式 → 预览画布」的映射（`WidgetCanvas.Style`）不放在这里：
//    `WidgetCanvas` 是 App target 的视图（`WidgetPreviewGallery.swift`），
//    本文件要同时被小组件扩展编译，引用它会链接失败。映射写在 App 侧。

extension WidgetPreset {
    /// 系统小组件库里出现的全部款式，**顺序即图库顺序**（也是 App 里款式库的顺序）。
    ///
    /// 排列逻辑：先按尺寸从小到大，同尺寸内「清单款在前，非清单版式在后」——
    /// 用户在系统图库里横向滑动时看到的是一条由「逐条读码」到「一眼看结论」的连续序列。
    ///
    /// 🔴 2026-11-22 晚第二次改版（开发者：「中尺寸的小组件你把待取清单继续合并为一个吧…
    ///    然后中尺寸的小组件你在按照小尺寸的小组件的内容做对应的中尺寸的小组件，
    ///    然后大尺寸的小组件亦是如此」）：
    ///    · 中 / 大各**一条清单款** + 七个非清单版式，与上一版「8 款清单穷举」相比
    ///      少了 14 条重复条目，图库不再被「待取清单 · 快递地址」这类同质卡塞满；
    ///    · 小尺寸保持 10 条（3 清单变体 + 5 总览 + 2 动作），语音添加随语音功能一起删除。
    /// 全部款式。
    ///
    /// 🔴 2026-12-09 重写：**只剩 4 款**，与 `CodelumiWidgetBundle` 里注册的 kind 一一对应。
    ///
    ///    原来这里是 18 款：三款同名「待取清单」（小/中/大各一个）+「待取清单 · 超大」
    ///    + 5 版式 × 3 尺寸 + 取件码卡 ×2 + 进度/最久未取/驿站分布。
    ///    同名不同 kind 是"设了背景不生效"的根源 —— 用户在 A 款设了图，
    ///    桌面上加的却是 B 款。现在一款覆盖全部尺寸，一个 kind。
    static var all: [WidgetPreset] {
        WidgetV2Kind.allCases.map { kind in
            WidgetPreset(id: kind.rawValue,
                         name: kind.title,
                         summary: kind.summary,
                         families: kind.families,
                         displayFamily: kind.displayFamily)
        }
    }

    /// 按 kind 反查。小组件扩展里 provider 拿到的是 kind 字符串，要还原成款式。
    static func preset(id: String) -> WidgetPreset? {
        all.first { $0.id == id }
    }

    /// App 款式库用的全量条目（多尺寸款已按尺寸展开）。
    ///
    /// 与 `all` 的关系：`all` 是**注册给系统的款式**（kind 列表，18 个 kind 不能变），
    /// 这里是**给用户看的卡片**（同一款可以出现三张，分别在 小 / 中 / 大 分组里）。
    static var libraryAll: [WidgetPreset] { all.flatMap(\.libraryVariants) }

    /// 免费版可用的款式（小 / 中）。
    static var freeOnes: [WidgetPreset] { all.filter { !$0.needsPro } }
}

// MARK: - 背景效果（真正透明 / Liquid Glass）

/// 小组件背景 —— **两层可以叠加**的设置（2026-11-22 开发者纠正口径）。
///
/// 开发者原话：「使用 Liquid Glass 打开的话是小组件有了液态玻璃的材质效果，
/// 不是变成了透明；两个都打开才是全透明的液态玻璃的材质」。
///
/// 所以这是两个**正交**的开关，不是一个三选一枚举：
///   · 透明开不开 → 底色画不画（不画 = 透出壁纸）
///   · 玻璃开不开 → 上面盖不盖一层玻璃材质
/// 四种组合各自成立，这个枚举只是四种组合的**渲染态**：
///   `solid` 都不开 / `clear` 只透明 / `glass` 只玻璃（仍有默认底）/ `clearGlass` 都开。
///
/// ⚠️ 早先写成三者互斥、只存一个值，是把两层当成了一个东西 —— 已改。
/// 小组件背景态。
///
/// 🔴 2026-12-09：**透明与液态玻璃两个能力整体删除**（老大明确要求）。
///
///    iOS 17 之后 WidgetKit 只接受通过 `containerBackground(for: .widget)` 提供的背景，
///    而"默认外观下透出桌面壁纸"这条路系统关掉了 —— 私有 API 入口在 iOS 27 被换掉，
///    公开 API 也不给。之前硬做，观感不稳定（白底/黑底兜底），设置页那两个开关已隐藏。
///
///    残留键还引发过一个真 bug：老用户 `clear = true` 会让小组件走透明分支，
///    系统补白色兜底 + 深色模式白字 → 主屏一片白，查了很久。
///
///    现在只剩 `.solid`。真正的"换背景"由自定义图片背景承担。
enum WidgetBackground: String, CaseIterable {
    /// 系统默认底色（AppTheme.cardSurface，跟随明暗外观）。
    case solid

    /// 由两个开关算出渲染态。
    /// 背景态解析。
    ///
    /// 🔴🔴 2026-12-09 定论：**一律返回 `.solid`**。
    ///
    ///    透明与玻璃这两个能力在 iOS 27 上做不出来（私有 API 入口被系统换掉，
    ///    公开 API 不给"默认外观下透出壁纸"），12-08 已经把设置页的两个开关隐藏。
    ///    但**已经存进 App Group 的值没有清** —— 11 月测试过的人（包括老大自己）
    ///    键里留着 `clear = true`，于是主屏上所有小组件一直在走透明分支：
    ///    系统给一层白色兜底 + 深色模式下文字是白的 → 白底白字，看起来像"没了"。
    ///
    ///    这就是「不管有没有自定义背景，主屏都是白板白字」的真正原因 ——
    ///    跟自定义背景一点关系都没有。
    ///
    ///    参数保留只是为了不改调用点；将来若 Apple 放开，把这里恢复成 switch 即可。
    static func resolve(clear: Bool, glass: Bool) -> WidgetBackground {
        _ = (clear, glass)
        return .solid
    }
}

enum WidgetBackgroundSetting {
    /// 每个小组件（按 kind）自己的背景能力开关。
    struct Options: Equatable {
        var usesTrueTransparency = false
        var usesSiriAIBackground = false
    }

    enum Component {
        case trueTransparency
        case siriAIBackground
    }

    /// App Group 容器里的共享文件。背景开关由 App 写入、小组件扩展读取；
    /// 不依赖各进程各自的 `UserDefaults` 缓存/容器，切换后下一帧就能读到同一份值。
    private struct OptionsFile: Codable {
        var clear: [String: Bool] = [:]
        var siriAI: [String: Bool] = [:]
    }

    /// 旧的单值键（`solid|clear|glass`）。**只读不写**，用于把老用户的选择迁移到两个新开关。
    private static let legacyKey = "codelumi.widget.background"
    /// 旧版全局键：只留给历史预览画布与迁移读取，设置页不再暴露。
    static let clearKey = "codelumi.widget.clear"
    static let glassKey = "codelumi.widget.glass"

    private static var store: UserDefaults {
        UserDefaults(suiteName: PickupStorage.appGroupID) ?? .standard
    }

    private static var optionsFileURL: URL {
        PickupStorage.directory.appendingPathComponent("widget-background-options.json")
    }

    private static func readOptionsFile() -> OptionsFile {
        guard let data = try? Data(contentsOf: optionsFileURL),
              let decoded = try? JSONDecoder().decode(OptionsFile.self, from: data) else {
            return OptionsFile()
        }
        return decoded
    }

    private static func writeOptionsFile(_ value: OptionsFile) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? FileManager.default.createDirectory(at: PickupStorage.directory,
                                                withIntermediateDirectories: true)
        try? data.write(to: optionsFileURL, options: .atomic)
    }

    private static func clearKeyForPreset(_ presetID: String) -> String {
        "codelumi.widget.clear.\(presetID)"
    }

    private static func siriAIKeyForPreset(_ presetID: String) -> String {
        "codelumi.widget.siriAI.\(presetID)"
    }

    private static func backgroundKeyForPreset(_ presetID: String) -> String {
        "codelumi.widget.background.\(presetID)"
    }

    /// 真正透明依赖扩展进程里的私有描述符补丁；低版本 WidgetKit 不提供这层能力。
    static var isTrueTransparencySupported: Bool {
        if #available(iOS 26.0, *) { return true }
        return false
    }

    /// 某个小组件自己的两项背景开关。旧版全局值只在第一次读取时迁移过来。
    static func options(for presetID: String) -> Options {
        migrateLegacyIfNeeded(for: presetID)
        var file = readOptionsFile()
        var changed = false
        let clear: Bool
        if let value = file.clear[presetID] {
            clear = value
        } else {
            clear = store.bool(forKey: clearKeyForPreset(presetID))
            file.clear[presetID] = clear
            changed = true
        }
        let siriAI: Bool
        if let value = file.siriAI[presetID] {
            siriAI = value
        } else {
            siriAI = store.bool(forKey: siriAIKeyForPreset(presetID))
            file.siriAI[presetID] = siriAI
            changed = true
        }
        if changed { writeOptionsFile(file) }
        return Options(usesTrueTransparency: clear,
                       usesSiriAIBackground: clear && siriAI)
    }

    static func set(_ component: Component, _ on: Bool, for presetID: String) {
        migrateLegacyIfNeeded(for: presetID)
        // Siri AI 风格依赖真透明背景；透明关闭时自动收起，不能再打开。
        if component == .siriAIBackground && on {
            let clear = store.bool(forKey: clearKeyForPreset(presetID))
            guard clear else { return }
        }
        let key: String
        switch component {
        case .trueTransparency: key = clearKeyForPreset(presetID)
        case .siriAIBackground: key = siriAIKeyForPreset(presetID)
        }
        store.set(on, forKey: key)
        var file = readOptionsFile()
        switch component {
        case .trueTransparency: file.clear[presetID] = on
        case .siriAIBackground: file.siriAI[presetID] = on
        }
        if component == .trueTransparency && !on {
            store.set(false, forKey: siriAIKeyForPreset(presetID))
            file.siriAI[presetID] = false
        }
        writeOptionsFile(file)
    }

    /// 把旧版的全局透明 / 玻璃开关与「流光」样式迁移到这款组件自己的键上。
    /// 迁移只发生一次（对应键已经写过就不再动）。
    private static func migrateLegacyIfNeeded(for presetID: String) {
        let clear = clearKeyForPreset(presetID)
        let siri = siriAIKeyForPreset(presetID)
        let background = backgroundKeyForPreset(presetID)

        if store.object(forKey: clear) == nil {
            store.set(store.bool(forKey: clearKey), forKey: clear)
        }
        if store.object(forKey: siri) == nil {
            let wasRibbon = store.string(forKey: background) == WidgetPresetBackground.ribbon.rawValue
            store.set(wasRibbon, forKey: siri)
            if wasRibbon {
                store.set(WidgetPresetBackground.builtin.rawValue, forKey: background)
            }
        }
    }

    static var isClear: Bool {
        migrateLegacyIfNeeded()
        return store.bool(forKey: clearKey)
    }

    static var isGlass: Bool {
        migrateLegacyIfNeeded()
        return store.bool(forKey: glassKey)
    }

    /// 当前生效的组合态（小组件扩展只读这一个）。
    static var current: WidgetBackground {
        .resolve(clear: isClear, glass: isGlass)
    }

    /// 玻璃层不再有系统版本门槛。
    ///
    /// 🔴 2026-11-22：小组件里不能用 `glassEffect`（系统不采纳，见 `WidgetSurface` 注释），
    ///    改用 `Material` 后 iOS 17+ 全都支持，所以原来「需要 iOS 26」的限制撤销。
    static var isGlassSupported: Bool { true }

    /// 只落盘，不重画 —— 调用方负责 `WidgetCenter.shared.reloadAllTimelines()`。
    /// 一次性清掉遗留的透明/玻璃开关值（2026-12-09）。
    /// 幂等：已经是 false 时什么也不做。
    static func purgeLegacy() {
        guard store.bool(forKey: clearKey) || store.bool(forKey: glassKey) else { return }
        store.set(false, forKey: clearKey)
        store.set(false, forKey: glassKey)
        WidgetCenterBridge.reloadAll()
    }

    static func setClear(_ on: Bool) { store.set(on, forKey: clearKey) }
    static func setGlass(_ on: Bool) { store.set(on, forKey: glassKey) }

    /// 从旧单值键迁移一次：旧的 `clear` → 开透明，旧的 `glass` → 开玻璃。
    ///
    /// 判据是「两个新键都还没写过」。写完就再也不会跑，旧键留着不删
    /// （回滚安装旧版本时还能读到原来的选择）。
    private static func migrateLegacyIfNeeded() {
        guard store.object(forKey: clearKey) == nil,
              store.object(forKey: glassKey) == nil else { return }
        guard store.string(forKey: legacyKey) != nil else { return }
        // 透明 / 玻璃已整体删除（2026-12-09），两种能力都不存在了，直接落 false。
        store.set(false, forKey: clearKey)
        store.set(false, forKey: glassKey)
    }
}



// MARK: - 小组件动作桥（拷贝反馈）

/// 小组件上「轻点就发生」的动作，要在扩展进程与主 App 之间传话，靠 App Group 当信箱。
///
/// 为什么用 App Group 而不是 URL Scheme：本工程**没有注册 `CFBundleURLTypes`**
/// （`Info.plist` 里一条都没有），`Link(destination:)` 打不开未注册的 scheme；
/// 而 `AppIntent` 的 `openAppWhenRun` 是系统给小组件拉起宿主 App 的正路 ——
/// 代价是意图本身没有「打开后要做什么」的通道，只能先写一个字条，App 前台再读。
enum WidgetActionBridge {
    private static var store: UserDefaults {
        UserDefaults(suiteName: PickupStorage.appGroupID) ?? .standard
    }

    private static let copiedAtKey = "codelumi.widget.copiedAt"
    private static let copiedCodeKey = "codelumi.widget.copiedCode"

    /// 拷贝反馈窗口：3 秒内同一张卡片画「已复制」。
    /// 短一点更合适 —— 小组件下一次重画可能已是十几分钟后，挂太久会一直显示已复制。
    private static let copiedWindow: TimeInterval = 3

    static func markCopied(_ code: String) {
        store.set(Date().timeIntervalSince1970, forKey: copiedAtKey)
        store.set(code, forKey: copiedCodeKey)
    }

    static func justCopied(_ code: String) -> Bool {
        guard store.string(forKey: copiedCodeKey) == code,
              let stamp = store.object(forKey: copiedAtKey) as? Double else { return false }
        return Date().timeIntervalSince1970 - stamp < copiedWindow
    }

}
