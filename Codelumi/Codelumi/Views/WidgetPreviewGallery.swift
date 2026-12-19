import SwiftUI
import WidgetKit

// MARK: - 小组件预览组件（原 WidgetPreviewGallery.swift）
//
// ⚠️ 2026-11-24：文件里的 `WidgetPreviewGallery` / `WidgetGalleryContent` 已删除 ——
//    它们是只给 `SCREEN=widgets` 截图脚手架用的旧预览图库，App 内**没有任何入口**
//    （真入口是设置 › 小组件 = `WidgetSettingsView`），留着会让人以为有两个小组件页。
//    本文件保留的是仍被复用的组件：`WidgetCanvas` / `WidgetCanvasMetrics` /
//    `WidgetPresetContent` / `WidgetPresetPreview`。

// MARK: - 款式 → 预览画布

extension WidgetPreset {
    /// 详情页里用来渲染等比预览的画布规格。
    ///
    /// 🔴 iPhone 上要把 iPad 横版超大（690×354）换成正版超大（338×690）：
    ///    前者比手机屏还宽，渲染出来只能横向滚动着看，等于看不懂这一款。
    ///    两款是同一内容口径，换画布不影响「这一款长什么样」的结论。
    var canvasStyle: WidgetCanvas.Style { canvasStyle(for: family) }

    /// 指定尺寸的画布规格（配置页的尺寸切换要用）。
    func canvasStyle(for target: WidgetFamily) -> WidgetCanvas.Style {
        let family = target
        if family == .systemExtraLarge, UIDevice.current.userInterfaceIdiom != .pad {
            return .extraLargePortrait
        }
        switch family {
        case .systemSmall: return .small
        case .systemMedium: return .medium
        case .systemLarge: return .large
        case .systemExtraLargePortrait: return .extraLargePortrait
        default: return .extraLarge
        }
    }
}

enum WidgetCanvasMetrics {
    /// 小组件圆角。
    ///
    /// 🔴 2026-12-09：**按当前机型屏宽等比缩放**。
    ///    24pt 是 iPhone 标准宽（390pt）机型的圆角；Pro Max（430pt）上真机圆角更大，
    ///    写死 24 预览会比真机"方"一点。
    static var cornerRadius: CGFloat {
        let scale = min(1.15, max(0.90, UIScreen.main.bounds.width / 390))
        return (24 * scale).rounded()
    }

    /// 缩略图在给定容器里的等比缩放比。
    ///
    /// 🔴 与 `WidgetPresetThumbnail` 必须是**同一个算法**：那边拿它做 `scaleEffect`，
    ///    这边拿它反算「圆角缩放后到底还剩多少 pt」。两处各算一遍迟早对不上。
    static func thumbnailScale(base: CGSize, box: CGFloat, height: CGFloat) -> CGFloat {
        guard base.width > 0, base.height > 0, box > 0, height > 0 else { return 1 }
        return min(box / base.width, height / base.height)
    }

    /// 缩略图**在屏幕上呈现出来的**圆角半径。
    ///
    /// 🔴 2026-11-22 开发者第二次指出「底色卡片的圆角还是没和里面小组件一致」——
    ///    根因是「数值相同」不等于「观感相同」：
    ///    小组件真实 158pt 宽配 24pt 圆角，缩进 88pt 的卡片后整体被缩到 0.56 倍，
    ///    屏上的弧只剩 13.4pt；而底色卡片还是按 24pt 画，于是外层比内层更圆。
    ///    所以卡片圆角取**缩放后的视觉半径**，两层弧才是同一条曲率。
    static func visualCornerRadius(base: CGSize, box: CGFloat, height: CGFloat) -> CGFloat {
        cornerRadius * thumbnailScale(base: base, box: box, height: height)
    }
}

/// 把共享视图装进一个「长得像小组件」的框里。
///
/// 尺寸取 iOS 常见取值 —— 真实值随机型与主屏缩放略有出入，这里只求版式比例正确。
/// 内边距 16pt 对应 WidgetKit 默认给内容的 margin。
///
/// 预览**不响应点击**：勾选框与翻页控件在真实小组件里由 AppIntent 直接写数据，
/// 而在 App 内预览时点击既不会更新界面、又会让内存副本与文件不一致，
/// 因此整块 `allowsHitTesting(false)`，只作视觉对照。
struct WidgetCanvas: View {
    enum Style: String, CaseIterable {
        case small
        case medium
        case large
        case extraLarge
        case extraLargePortrait

        /// 🔴 2026-11-08 开发者：预览必须和桌面上真实大小一致。
        ///
        /// 原来写死 158 / 338 / 354 —— 那是 **390pt 屏**（iPhone 12/13/14 标准版）的数值。
        /// 系统小组件是按屏宽等比缩放的，402pt（16 Pro）、430pt（Pro Max）上会更大，
        /// 于是预览永远比真机小一圈。
        ///
        /// 基准值 158 / 338 / 354 是 iPhone 15·16 Pro（**393pt**）实测，按屏宽等比缩放。
        /// 预览尺寸（2026-11-08 回滚到「之前看着合适」的那组固定值）。
        ///
        /// 教训：我按屏宽比例缩放 + 读实测值，把这一页改坏了两版。
        /// 固定 158 / 338 / 354 是当年在真机上对过、开发者认可的观感，
        /// 在没拿到可靠真机数据之前不要动它。
        /// 画布尺寸。
        ///
        /// 🔴 2026-12-09：**按当前机型的屏宽等比缩放**，不再写死 338×158。
        ///
        ///    写死的 338×158 是 iPhone 标准宽（390pt）机型的中尺寸。Pro Max 是 430pt，
        ///    真机上的小组件实际约 372×174 —— 预览却还是 338×158，小一圈。
        ///    用户在预览里调好的密度，加到桌面就变松了。
        ///
        ///    以 390 为基准、按屏宽等比推，误差在 ±2pt 内，足够预览用。
        ///    （WidgetKit 不提供"当前机型小组件真实尺寸"的 API，只能这样推。）
        var size: CGSize {
            let scale = min(1.15, max(0.90, UIScreen.main.bounds.width / 390))
            let base: CGSize
            switch self {
            case .small:  base = CGSize(width: 158, height: 158)
            case .medium: base = CGSize(width: 338, height: 158)
            case .large:  base = CGSize(width: 338, height: 354)
            case .extraLarge: base = CGSize(width: 690, height: 354)
            case .extraLargePortrait: base = CGSize(width: 338, height: 690)
            }
            return CGSize(width: (base.width * scale).rounded(),
                          height: (base.height * scale).rounded())
        }

        var title: String {
            switch self {
            case .small: "小尺寸"
            case .medium: "中尺寸"
            case .large: "大尺寸"
            case .extraLarge: "iPad 超大"
            case .extraLargePortrait: "超大"
            }
        }

        /// 与 `WidgetPageSize.key(_:)` 同一口径 —— 预览里的翻页控件要读到真的那一页
        var pageKey: String {
            switch self {
            case .small: "s"
            case .medium: "m"
            case .large: "l"
            case .extraLarge: "xl"
            case .extraLargePortrait: "xlp"
            }
        }

        /// 宽于手机屏的尺寸（iPad 超大）需要横向滚动才看得到右半部分
        var overflowsPhoneWidth: Bool { size.width > 360 }
    }

    let style: Style
    let content: AnyView

    /// `expandsToFill`：宽度吃满父视图（高度仍按 `style.size.height`）。
    /// 用于只有一块预览、需要撑满版面的场合；
    /// 多块并排时（款式库）必须保持真实宽度，所以默认仍是固定宽。
    var expandsToFill: Bool = false

    /// 是否画投影。
    ///
    /// 🔴 款式库的缩略图传 **false**（2026-11-22 开发者量的是「小组件的物理边缘到
    ///    底色卡片的边缘」= 24pt）：投影向外扩 3~4pt，白卡里那圈 24pt 边距
    ///    会被吃掉三分之一，看着只剩 20pt。白卡本身就是容器，不需要再浮一层。
    ///    详情页 / 命令行截图仍用 true —— 那里没有白卡，要靠投影从页面背景上浮起来。
    var showsShadow: Bool = true

    @Environment(\.colorScheme) private var colorScheme

    // 🔴 2026-11-22 老大：「这两个开关要起到真实的作用啊，不是打开了而没有反应」——
    //    根因就是**这块画布压根不读设置**：背景写死 `secondarySystemBackground`，
    //    下面「设置 › 小组件」里怎么开都一个样，用户当然以为开关是假的。
    //    这里用 `@AppStorage` 直接绑 App Group 的两个键，改开关 → 预览立刻重绘。
    @AppStorage(WidgetBackgroundSetting.clearKey,
                store: WidgetCanvas.groupDefaults) private var clearBackground = false

    // 🔴 2026-12-09 老大：选了图要**在这块预览里实时看到**，不是另外摆一张。
    //    两个键都绑上 AppStorage —— 换图（present 变化）和换显示方式（mode 变化）
    //    都会立刻重绘这块画布，和桌面上的小组件同一套 `WidgetCustomBackground`。

    /// 🔴 2026-12-09：详情页把"当前选中的图 + 显示方式 + 模糊档位"**直接传进来**。
    ///
    /// 之前画布读 `@AppStorage`，而 Picker 绑的是本地 `@State` —— 中间要经过
    /// UserDefaults 异步通知，点一下界面变了、画布还没收到，看起来就是"不跟手"
    /// 甚至"点适应显示成填充"。改成值直传，一帧内必定一致。
    /// 正在画哪一款 —— 决定读哪一份背景图与墨色。
    var presetID: String = ""

    private static let groupDefaults =
        PickupStorage.groupStore

    private var background: WidgetBackground {
        .resolve(clear: clearBackground, glass: false)
    }

    init<Content: View>(_ style: Style,
                        padding: CGFloat = 16,
                        expandsToFill: Bool = false,
                        showsShadow: Bool = true,
                        presetID: String = "",
                        @ViewBuilder content: () -> Content) {
        self.style = style
        self.expandsToFill = expandsToFill
        self.showsShadow = showsShadow
        self.presetID = presetID
        self.content = AnyView(content().padding(padding))
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: WidgetCanvasMetrics.cornerRadius, style: .continuous)
    }

    var body: some View {
        content
            .frame(maxWidth: expandsToFill ? .infinity : nil, alignment: .topLeading)
            .frame(width: expandsToFill ? nil : style.size.width,
                   height: style.size.height,
                   alignment: .topLeading)
            // 与真实 WidgetKit 小组件同一套外观，四种背景态与 `WidgetSurface` 一一对应
            .background { backgroundLayer }
            .clipShape(shape)
            // 🔴 2026-11-08 开发者：预览和页面背景分不清 —— 给一张**软阴影 + 发丝描边**，
            //    这是 iOS 系统里「浮起卡片」的标准做法（比加深底色更像真机）。
            .shadow(color: showsShadow
                        ? .black.opacity(colorScheme == .dark ? 0.45 : 0.10)
                        : .clear,
                    radius: 12, y: 6)
            .overlay {
                shape.stroke(.primary.opacity(colorScheme == .dark ? 0.10 : 0.06),
                             lineWidth: 0.5)
            }
            .environment(\.widgetPresetID, presetID)
            // 首次出现 / 换了一款 / 背景有变 → 重新读图


            // 🔴 描边 + 阴影（2026-10-27 开发者：「下面都融在一起看不见底了」）：
            // `secondarySystemBackground` 与设置页的 `systemGroupedBackground`
            // 在浅色下几乎是同一个浅灰白，没有分离手段时小组件下边缘直接消失。
            .overlay {
                shape.strokeBorder(Color(.separator).opacity(colorScheme == .dark ? 0.55 : 0.35),
                                   lineWidth: 0.5)
            }
            .shadow(color: showsShadow
                        ? .black.opacity(colorScheme == .dark ? 0.50 : 0.12)
                        : .clear,
                    radius: 12, y: 5)
            .allowsHitTesting(false)
    }

    // MARK: 背景四态（与 `WidgetSurface` 同一套语义）

    @ViewBuilder
    private var backgroundLayer: some View {
        // 🔴 2026-12-10 老大：自定义背景整体下线，预览恒画内置卡。
        standardBackgroundLayer
    }

    @ViewBuilder
    private var standardBackgroundLayer: some View {
        // 🔴 2026-12-10：跟着「自定义背景」选择走，`.id` 保证换了样式整层重建。
        WidgetPresetBackgroundView(style: WidgetPresetBackground.current(for: presetID))
            .id(WidgetPresetBackground.current(for: presetID).rawValue)
    }

    private var solidSurface: some View {
        AppTheme.cardSurface
            .overlay(alignment: .top) {
                LinearGradient(colors: [AppTheme.accent.opacity(0.10), .clear],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 88)
            }
    }

    private var glassSurface: some View {
        Rectangle()
            .fill(.ultraThinMaterial)
            .overlay(alignment: .top) {
                LinearGradient(colors: [.white.opacity(0.22), .clear],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 72)
            }
    }
}

// MARK: - 款式渲染（详情页与目录页共用同一份分发逻辑）

/// 按款式渲染一块小组件内容。
///
/// 与 `PickupWidgetEntryView` 的分发逻辑**必须一致**（尺寸判断、空态、免费占位）——
/// 这里唯一的差别是不读真实数据，只吃传进来的快照。
///
/// 🔴 抽成独立视图而不是两处各写一遍：预览与桌面一旦漂移，
///    就会出现「设置页看着好好的、桌面却不一样」的假象，那正是这个页面存在的意义所在。
struct WidgetPresetContent: View {
    let preset: WidgetPreset
    let snapshot: WidgetSnapshot
    var displayState = WidgetDisplaySetting.state

    /// 🔴 2026-12-10 老大：「改完要实时更新」。
    ///
    ///    上一版只在下面挂了 `.id(...)` —— 但 `id` 的值**只有 body 被求值时
    ///    才会拿来比较**。这棵树里没有任何 `@State` / `@ObservedObject`，
    ///    设置变了没人叫它重算，`.id` 永远停在初始值，等于没写。
    ///
    ///    这里补一个计数器：收到"背景样式变了"就 +1，
    ///    body 必然重算 → `.id` 求出新值 → 预览整块重建。
    ///    详情页预览和款式库缩略图都走这个组件，一处补全部生效。
    @State private var bgRevision = 0

    var body: some View {
        // 🔴 2026-12-09 重写：预览与桌面**共用同一套视图**（`WidgetV2Views.swift`）。
        //
        //    原来预览走 `WidgetCanvas` + `WidgetLayoutContent`、桌面走 `PickupWidgetEntryView`，
        //    两套代码画同一个东西 —— 用户按预览调好的观感，加到桌面又是另一个样子。
        //    现在只有一套，预览看到什么，桌面就是什么。
        Group {
            if let kind = WidgetV2Kind(rawValue: preset.id) {
                WidgetV2Preview(kind: kind,
                                snapshot: snapshot,
                                family: preset.family,
                                displayState: displayState,
                                cornerRadius: WidgetCanvasMetrics.cornerRadius,
                                canvasSize: preset.canvasStyle.size,
                                // 取件码固定色（「取件码管理」里选的）也要照进预览，
                                // 否则预览还是品牌色、桌面已经是用户挑的色。
                                codeColorOverride: CodeAppearanceStyle.current.fixedColor)
            } else {
                // 兜底：理论上不会走到（`WidgetPreset.all` 只剩 4 款新 kind）。
                Text("未知款式")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
        // 样式 + 计数器一起进 id：换样式或收到通知都会让这棵树重建。
        .id("\(WidgetPresetBackground.current(for: preset.id).rawValue)-\(bgRevision)")
        .onReceive(
            NotificationCenter.default.publisher(for: .widgetPresetBackgroundChanged)
        ) { _ in
            bgRevision &+= 1
        }
        // 取件码自定义颜色改了，预览也要跟着重画（同一个计数器，两种通知）。
        .onReceive(
            NotificationCenter.default.publisher(for: .codeAppearanceChanged)
        ) { _ in
            bgRevision &+= 1
        }
        .onReceive(
            NotificationCenter.default.publisher(for: .widgetCodeFontSizeChanged)
        ) { _ in
            bgRevision &+= 1
        }
        .onReceive(
            NotificationCenter.default.publisher(for: .widgetToggleBehaviorChanged)
        ) { _ in
            bgRevision &+= 1
        }
        .onReceive(
            NotificationCenter.default.publisher(for: .liveActivitySettingChanged)
        ) { _ in
            bgRevision &+= 1
        }
    }
}

/// 等比实际尺寸的预览画布（含超宽尺寸的横向滚动兜底）。
struct WidgetPresetPreview: View {
    let preset: WidgetPreset
    var snapshot: WidgetSnapshot = .preview()
    var displayState = WidgetDisplaySetting.state
    /// 配置页的尺寸切换：非 nil 时按它渲染（覆盖款式的默认展示尺寸）。
    var familyOverride: WidgetFamily? = nil
    /// 卡片缩略图传 false —— 白卡就是容器，再叠投影会吃掉那圈 24pt 边距。
    var showsShadow: Bool = true

    /// 🔴 2026-12-11：**背景变了的观察者放在这里**。
    ///
    ///    放在这一层而不是设置页：详情页的大预览和款式库的缩略图**都走这个组件**，
    ///    一处补上，两边一起生效。之前设置页里那个 `bgPicker.token` 只喂给了
    ///    入口行右侧的名称（`.id`），预览这条链上一个人都没有观察者 ——
    ///    换样式后 body 不会重算，`WidgetV2Preview` 里的 `.id` 永远停在旧值。
    ///
    ///    令牌必须**传进** `WidgetV2Preview`：`.id` 只有在 body 被求值时才比较，
    ///    没人重算就等于没写（交接文档 §7.1 的原话）。
    @State private var bgRevision = 0

    var body: some View {
        content
            .onReceive(
                NotificationCenter.default.publisher(for: .widgetPresetBackgroundChanged)
            ) { _ in
                bgRevision &+= 1
            }
            // 取件码自定义颜色变化同样要重画预览（详见 `WidgetPresetContent` 的注释）。
            .onReceive(
                NotificationCenter.default.publisher(for: .codeAppearanceChanged)
            ) { _ in
                bgRevision &+= 1
            }
            .onReceive(
                NotificationCenter.default.publisher(for: .widgetCodeFontSizeChanged)
            ) { _ in
                bgRevision &+= 1
            }
            .onReceive(
                NotificationCenter.default.publisher(for: .widgetToggleBehaviorChanged)
            ) { _ in
                bgRevision &+= 1
            }
            .onReceive(
                NotificationCenter.default.publisher(for: .liveActivitySettingChanged)
            ) { _ in
                bgRevision &+= 1
            }
    }

    @ViewBuilder
    private var content: some View {
        // 🔴 V2 款式自带背景与尺寸（`WidgetV2Preview`），不再套 `WidgetCanvas`。
        //    套两层时内容区宽 340 却按 372 的 canvas 缩放，视觉上缩在左上角。
        if let kind = WidgetV2Kind(rawValue: preset.id) {
            // 🔴 四个参数缺一不可：
            //    · family       —— 配置页的尺寸切换靠它生效
            //    · displayState —— 四个显示开关靠它实时生效
            //    · cornerRadius —— 圆角跟随机型
            //    · revision     —— 换了背景样式要整块重画
            let targetFamily = familyOverride ?? preset.family
            WidgetV2Preview(kind: kind,
                            snapshot: snapshot,
                            family: targetFamily,
                            displayState: displayState,
                            cornerRadius: WidgetCanvasMetrics.cornerRadius,
                            canvasSize: preset.canvasStyle(for: targetFamily).size,
                            revision: bgRevision,
                            codeColorOverride: CodeAppearanceStyle.current.fixedColor)
        } else {
            // 所有当前款式都属于 WidgetV2Kind；旧画布分支已移除，避免预览与桌面分叉。
            Text("未知款式")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }
}
