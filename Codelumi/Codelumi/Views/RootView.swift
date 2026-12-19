import SwiftUI
import UIKit

/// 布局开关（2026-11-14 开发者）：「iPad 全部页面用原生组件，别只在统计页用」。
/// 结论：宽屏不再走 `NavigationSplitView`（顶部浮动标签栏下侧栏会被折叠、按钮丢失，
/// 且分栏 detail 里的 push 不落地），三个标签页统一走「单栈 + 系统导航栏」。
enum PadLayout {
    /// iPad（仅 iOS 26+）用系统分栏：HIG 明确 iPadOS 的标签栏在顶部、
    /// 可与侧栏共存；分栏是 iPad 上的原生信息结构，单列只是退路。
    /// iPad + iOS 26 起才算「iPad 原生形态」；iPhone / Duo 外屏不受影响。
    static var isPad: Bool {
        UIDevice.current.userInterfaceIdiom == .pad && {
            if #available(iOS 26.0, *) { return true }
            return false
        }()
    }

    /// 当前窗口尺寸。iOS 17+ 不再用 `UIScreen.main`：多窗口 / 投屏时它会取错，
    /// 而 Duo 折叠展开恰好就是要跟着窗口变。
    ///
    /// 🔴 2026-11-17 加缓存：这个方法会被**每一行卡片**间接触发
    ///    （`row(for:)` 里判断 `PadLayout.usesSplit`），50 行就是 50 次
    ///    `connectedScenes → windows → first(isKeyWindow)` 遍历。
    ///    100ms 的窗口足够覆盖「一次 body + 它的整轮行构建」，又短到
    ///    Duo 折叠后下一帧就会重新取值。
    private static var sizeCache: (size: CGSize, at: CFAbsoluteTime)?

    private static var windowSize: CGSize {
        let now = CFAbsoluteTimeGetCurrent()
        if let cache = sizeCache, now - cache.at < 0.1 { return cache.size }

        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first { $0.isKeyWindow } ?? scenes.first?.windows.first
        let size = window?.bounds.size ?? .zero
        sizeCache = (size, now)
        return size
    }

    /// iPhone Duo **展开态（内屏）且横屏**。
    ///
    /// 🔴 实测（2026-11-15，Duo 模拟器内屏）：
    /// ```
    ///   window.bounds = 951 × 669   ← 内屏横向，宽高按方向颠倒
    ///   UIScreen.main = 466 × 678   ← 报的是外屏，别用！
    /// ```
    /// 所以判据用**最短边**，与方向无关：
    /// ```
    ///   Duo 内屏   951 × 669  → 最短边 669 > 600 ✅
    ///   Duo 外屏   678 × 466  → 466 ✗
    ///   直板机     874 × 402  → 402 ✗（横屏也是 402）
    /// ```
    /// 没有公开的「是否折叠」API，Apple 只用尺寸与 size class 表达（2026-11-01 结论）。
    ///
    /// 🔴 2026-11-16 开发者：「Duo 竖屏的时候单列显示，不要分列」。所以额外要求**横屏**才分栏：
    ///    竖屏内屏是 669 × 951（宽 < 高），分两栏每栏只剩 330pt，卡片挤成一团。
    static var isExpandedFoldable: Bool {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return false }
        // 截图/验真脚手架：本机没有 Simulator GUI（`open -a Simulator` 找不到、
        // System Events 被拒 -10004），命令行**无法旋转**设备，所以横屏分栏
        // 只能靠强制走分栏在竖屏内屏上取证（宽度 762 足够触发 splitMinWidth）。
        // ⚠️ 只用于取证「左列 UI 是否正常」，不能替代真实横屏：
        //    762×1080 下 NavigationSplitView 会自己把左列折叠成 detailOnly。
        #if DEBUG
        if ProcessInfo.processInfo.environment["FORCE_SPLIT"] == "1" { return true }
        #endif
        let size = windowSize
        guard size != .zero else { return false }
        return min(size.width, size.height) > 600 && size.width > size.height
    }

    /// 是否**允许**分栏（设备级门槛）：iPad 与 Duo 内屏都算。
    /// 真正是否分栏还要再看 `splitMinWidth` 与可用宽度 —— 见各页的 `paneWidth` 判断。
    static var usesSplit: Bool {
        if UIDevice.current.userInterfaceIdiom == .pad {
            if #available(iOS 26.0, *) { return true }
            return false
        }
        // 🔴 2026-11-15 开发者：Duo 内屏要分栏（左列表 / 右详情、设置左标题右页面）。
        //    之前这里写死 `idiom == .pad`，Duo 展开态被当成直板机走单列。
        return isExpandedFoldable
    }

    /// 分栏所需的最小可用宽度。
    /// · iPad mini 竖屏 744pt 不分栏 —— 两栏硬塞会把详情挤到屏幕外（2026-11-14 结论）；
    /// · Duo 内屏展开后内容区约 585pt（右侧竖排标签栏吃掉 84pt），阈值必须低于它。
    static var splitMinWidth: CGFloat {
        UIDevice.current.userInterfaceIdiom == .pad ? 900 : 520
    }

    /// 分栏左列宽度。
    /// · iPad 维持 440；
    /// · 🔴 iPhone Duo 内屏用 **466pt** —— 开发者 2026-11-15：「左侧卡片区域宽度做成和外屏一样」。
    ///   Duo 外屏实测就是 466pt，这样左列的卡片尺寸与折叠状态下完全一致，切换姿势不会跳。
    static var splitColumnIdeal: CGFloat {
        isPad ? 440 : 466
    }
}

/// 应用根视图：**系统原生 `TabView` + 原生 Liquid Glass 标签栏**。
///
/// 🔴 **2026-10-14 信息架构定稿（开发者）**：删除票夹功能，四个标签 =
///   **待取**（待取件列表）/ **已取**（取件回执库）/ **统计**（取件数据分析）/ **设置**。
/// 原「我的」面板重构进「设置」（见 ProfileView.swift 的 `SettingsView`），
/// 顶栏头像入口退役；VIP/会员体系整体退役，全功能开放。
///
/// 标签栏显隐沿用 `TabBarCloak`（原生 tabBar 视图本体 + 自驱动弹簧动画）：
/// 设置分支的二级页出现收起、转场开始即滑回，计数制保证嵌套 push/pop 不闪。
struct RootView: View {
    @StateObject private var model = RootTabModel()

    /// 分享面板的全局呈现状态（2026-10-25）：面板放在 TabView **外层**的 ZStack 里，
    /// 而不是页面级 cover —— 否则 Duo 右侧 84pt 标签栏、底部 34pt 安全区会被重新引入，
    /// 面板宽度和按钮位置都控不住（详见 `SharePresenter` 的注释）。
    @StateObject private var share = SharePresenter.shared

    /// 通知点击带来的记录 id（2026-10-25）：只负责**切到正确的标签**，
    /// 具体 push 详情由列表页自己消费（见 `NotificationRouter`）。
    @StateObject private var notificationRouter = NotificationRouter.shared

    /// 🔴 2026-11-12 开发者：iPad 底部标签栏要**系统原生的液态玻璃**，不要自绘材质。
    /// 实测 iPadOS 18…27 的原生 `TabView` 标签栏都在**顶部**，`defaultTabBarPlacement(.tabBar)`
    /// （iOS 27）也挪不到底部 —— 系统没给这个能力。所以 iPad 走「内容 + `appGlass` 栏」：
    /// 玻璃由系统 `glassEffect`（iOS 26+）或系统 `.ultraThinMaterial`（低版本）绘制，
    /// 我们只排按钮。iPhone / Duo 外屏继续用原生 `TabView`。
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    private var usesPadTabBar: Bool { horizontalSizeClass == .regular }

    /// 底部菜单栏是否显示「统计」（外观与个性化里可关）。
    @AppStorage(TabBarPrefs.showsStatsKey,
                store: PickupStorage.groupStore)
    private var showsStatsPreference = true

    /// 生效值；Debug 下可用 `ALLUDE_TAB_SHOWS_STATS=0` 强制关掉，方便截图验收。
    ///
    /// 🔴 2026-11-15：这项已是 **Codelumi Pro** 功能，非 Pro 一律显示统计页。
    ///    否则「Pro 期间关掉统计 → 订阅过期」会留下一个**没有任何入口**的统计页，
    ///    而设置里那个开关在非 Pro 下恒显示为"开" —— 两边自相矛盾。
    private var showsStats: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.environment["ALLUDE_TAB_SHOWS_STATS"] == "0" { return false }
        #endif
        guard EntitlementSnapshot.licensedPro else { return true }
        return showsStatsPreference
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            tabLayout

            // iPad 底部标签栏：浮在内容之上，材质交给系统玻璃（下面有内容才看得出折射）
            if PadLayout.isPad {
                // 真液态玻璃：放进 GlassEffectContainer，让系统参与取样与合成
                PadBottomBarGlassHost(selection: $model.selection, showsStats: showsStats)
                    .padding(.bottom, 18)
                    .ignoresSafeArea(edges: .bottom)
            }
        }
        .environment(\.suppressTabBarCloak, PadLayout.isPad)
        // 2026-12-14（讨论文档 §二 / §五-③）：分享面板改系统原生 fullScreenCover 上滑转场，
        // 不再用 ZStack + 自写 .opacity 过渡直切。
        .fullScreenCover(isPresented: Binding(
            get: { share.records != nil },
            set: { if !$0 { SharePresenter.shared.dismiss() } }
        )) {
            if let records = share.records {
                SharePreviewSheet(records: records)
                    .ignoresSafeArea()
            }
        }
        // 🔴 **Pro 到期是一条纯时间事件**（2026-11-15 开发者：到期后自动恢复非 Pro）。
        //    没有任何通知、没有任何数据变化会触发重算 —— 用户开着 App 跨过到期时间，
        //    界面就会一直显示「已开通」。这里每分钟对一次表：只在档位**真的变了**时
        //    才刷新并收敛实时活动，平时只是一次静态比较，代价可忽略。
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                let store = PickupStore.shared
                guard store.isPro != EntitlementSnapshot.licensedPro else { continue }
                store.refreshEntitlement()
                // 降级后这张卡必须当场收掉（第 2 道门用的是 licensedPro）
                PickupActivityController.sync(pending: store.pending)
                // iCloud 同步 2026-11-15 起也是 Pro 功能：到期后自动关掉，
                // 记录留在各设备本机，不会继续往 iCloud 写。
                ICloudSyncController.shared.disableIfNotPro()
            }
        }
        // 通知点击 → 切到这条记录所在的标签（待取 / 已取），
        // 具体打开详情由列表页消费同一个 `pendingRecordID`（2026-10-25）
        // 没有具体记录的通知（每日提醒等）被点击 → 至少切回待取
        // 关掉「统计」时如果正停在统计页，回到待取（否则会停在一个没有入口的页）
        .onChange(of: showsStatsPreference) { _, on in
            if !on, model.selection == .stats { model.selection = .pending }
        }
        .onChange(of: notificationRouter.shouldShowPendingTab) { _, show in
            guard show else { return }
            model.selection = .pending
        }
        .onChange(of: notificationRouter.pendingRecordID) { _, id in
            guard let id,
                  let record = PickupStore.shared.records.first(where: { $0.id == id })
            else { return }
            model.selection = record.isPickedUp ? .picked : .pending
        }
        .onAppear {
            // 🔴 2026-11-24：原本在 `PickupStore.init` 里跑的四步数据修正搬到这里。
            //    UI 真的出现才修 —— 桌面小组件的勾选意图也在 App 进程执行，
            //    那条路径不渲染 UI，因此不会被这几步拖慢。
            PickupStore.shared.runStartupMaintenance()
            // 定位 / 围栏在 UI 真正出现时才挂（原在 App 启动路径上，见 CodelumiApp 注释）
            StationLocationService.shared.bootstrap()
            #if DEBUG
            // 截图脚手架：`SIMCTL_CHILD_TAB=pending|picked|stats|settings`
            if let raw = ProcessInfo.processInfo.environment["TAB"] {
                switch raw {
                case "pending": model.selection = .pending
                case "picked": model.selection = .picked
                case "stats": model.selection = .stats
                case "settings": model.selection = .settings
                default: break
                }
            }
            // 性能取样：`AUTO_TAB=1` 每 1.2 秒循环切一次标签，配合 xctrace
            // 采样「切标签卡顿」的热点。只在 DEBUG 生效，正式包没有这段。
            if ProcessInfo.processInfo.environment["AUTO_TAB"] == "1" {
                Task { @MainActor in
                    let order: [RootTab] = [.pending, .picked, .stats, .settings]
                    var index = 0
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: 1_200_000_000)
                        index = (index + 1) % order.count
                        FrameMonitor.currentTag = order[index].rawValue
                        model.selection = order[index]
                        print("[perf] tab=\(order[index].rawValue)")
                    }
                }
            }
            #endif
            // 记录"当前是不是 Duo 折叠态外屏"给小组件进程用（灵动岛由它渲染）
            if let window = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .flatMap(\.windows).first(where: \.isKeyWindow) {
                DuoOuterDisplay.refresh(windowHeight: window.bounds.height)
            }

            // 冷启动场景：delegate 在视图起来之前就写好了 id，这里补切一次
            if let id = notificationRouter.pendingRecordID,
               let record = PickupStore.shared.records.first(where: { $0.id == id }) {
                model.selection = record.isPickedUp ? .picked : .pending
            }
        }
        // 首次启动的两级全屏：**先法律同意，再安装引导**。
        //
        // 🔴 2026-11-21 修（开发者实测「点同意并继续没进下一级」）：
        //    原来是**两个** `fullScreenCover` 分别盯 `showConsent` / `showOnboarding`，
        //    `acceptConsent()` 在同一个更新周期里关前者、开后者 —— 两个呈现槽互相抢，
        //    结果是日志里 `[consent] accepted` 一直写、页面却退不出去。改成
        //    `onDismiss` 接力也不行：待取页 `.onAppear` 会弹系统通知授权，
        //    那个弹窗又把引导页的呈现顶掉。
        //    现在收成**一条呈现通道 + 阶段状态**（`launchStage`）：同意页和引导页
        //    共用同一个 cover，同意时只切阶段、不关不重开，彻底没有抢占位这回事。
        .fullScreenCover(isPresented: $model.showLaunchGate) {
            LaunchGateView(model: model)
        }
        // 首启流程刚走完、待取页真正露出来的这一刻才问通知授权。
        // （待取页 `.onAppear` 里那条请求在首启门开着时会被 `isLaunchGateActive` 拦下。）
        .onChange(of: model.launchStage) { _, stage in
            guard stage == nil else { return }
            guard ProcessInfo.processInfo.environment["SKIP_PERM"] == nil else { return }
            // 等 cover 收起动画走完再弹，否则系统弹窗会顶掉收起动作
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                PickupNotifier.requestAuthorizationIfNeeded()
            }
        }
    }

    /// 全平台同一个原生 `TabView`：
    /// · iPhone / Duo 外屏（compact）：原生底部标签栏，与以前完全一致；
    /// · iPad（regular）：走 iOS 18 的 `sidebarAdaptable` —— 系统自己决定
    ///   「侧边栏 / 顶部栏」形态（2026-11-13 开发者定：放顶部，用系统方案，不自绘）。
    private var tabLayout: some View {
        TabView(selection: $model.selection) {
            PickupListView()
                .modifier(PadTabChrome(enabled: PadLayout.isPad))
                .tabItem { Label("待取", systemImage: "tray.fill") }
                .tag(RootTab.pending)

            PickedUpView()
                .modifier(PadTabChrome(enabled: PadLayout.isPad))
                .tabItem { Label("已取", systemImage: "checkmark.circle.fill") }
                .tag(RootTab.picked)

            if showsStats {
                StatsTabView()
                .modifier(PadTabChrome(enabled: PadLayout.isPad))
                    .tabItem { Label("统计", systemImage: "chart.bar.xaxis") }
                    .tag(RootTab.stats)
            }

            SettingsTabRoot(path: $model.settingsPath)
                .modifier(PadTabChrome(enabled: PadLayout.isPad))
                .tabItem { Label("设置", systemImage: "gearshape.fill") }
                .tag(RootTab.settings)
        }
        // 标签栏**随滚动收缩**（2026-11-26 开发者：「做成可以收缩的，Apple 原生的」）。
        // 2026-10-27 曾要求常驻（`.never`），现按新要求改回 `.onScrollDown`：
        // 内容往下滚时标签栏缩成一条细条，上滑或点它再展开 —— 这是 iOS 26 的系统行为。
        // 注意这与下方 `TabBarCloak`（进设置二级页时**故意**收起）是两件事：
        // 那条是有意的导航语义，不受这里影响。
        // `.tabBarMinimizeBehavior` 是 iOS 26 新增；低版本没有这个行为，直接跳过。
        .modifier(TabBarMinimizeOnScroll())
        // 🔴 2026-11-23（老大：「关掉显示统计，得退出 App 再进来标签才消失」）：
        //    `TabView` 里用 `if showsStats { ... }` 增删标签页，系统**不会**重建标签栏 ——
        //    它把首次装配时的那组 tabItem 记住了。改值只让内容变，底部那排不动。
        //    用 `.id(showsStats)` 把整棵子树换掉，才是"立刻就少一个标签"。
        //    代价：切换时各页滚动位置重置 —— 相比"必须重启 App"这点代价可以接受。
        .id(showsStats)
        .tint(AppTheme.accent)
        // 装配后接管系统 tabBar 引用（见 `TabBarCloak`），供显隐动画驱动。
        .background(NativeTabBarBridge())
        // 🔴 2026-11-15：整个窗口铺浅灰。iOS 26 的导航栏是玻璃材质，**取样背后的内容**；
        //    窗口默认是白，所以分栏左列顶部总有一条白。铺灰之后取样到灰，白块消失。
        .background(AppTheme.pageBackground.ignoresSafeArea())
        // 🔴 2026-11-14 开发者定：iPad 要**底部标签栏**，
        // 不要系统顶部栏、也不要侧边栏。iPad 上把系统标签栏藏掉，自己画一条；
        // iPhone / Duo 外屏仍然用系统原生标签栏。

        // iPad 交给系统自适应（宽屏 = 侧边/顶部栏）；iPhone 保持原生底部栏。
        .modifier(AdaptiveTabBarStyle(enabled: false))
    }
}

// MARK: - 自适应标签栏样式

/// iPad（宽屏）用 iOS 18 起的 `sidebarAdaptable`：系统按宽度给侧边栏或顶部标签栏。
/// iPhone / 紧凑宽度不加这个修饰，保持原生底部标签栏（含最小化行为）。
/// iPad：藏掉系统标签栏（我们要底部自绘那条）。
/// `.toolbar(.hidden, for: .tabBar)` 是 iOS 16 起的 API，低版本无副作用。
private struct PadTabChrome: ViewModifier {
    var enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            // 藏系统标签栏 + 给自绘那条留出高度（否则列表/详情滚到底会钻到栏下面）
            content
                .toolbar(.hidden, for: .tabBar)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    Color.clear.frame(height: 76)
                }
        } else {
            content
        }
    }
}

/// iPad 底部标签栏：一枚胶囊 + 四项，选中态是浅色胶囊底。
private struct PadBottomBar: View {
    @Binding var selection: RootTab
    var showsStats: Bool

    private var items: [RootTab] {
        showsStats ? [.pending, .picked, .stats, .settings] : [.pending, .picked, .settings]
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(items, id: \.self) { tab in
                Button {
                    selection = tab
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: icon(tab))
                            .font(.system(size: 17, weight: .semibold))
                        Text(title(tab))
                            .font(AppTheme.TypeScale.badge)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background {
                        if selection == tab {
                            Capsule().fill(AppTheme.accent.opacity(0.14))
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(selection == tab ? AppTheme.accent : Color.secondary)
                .accessibilityLabel(Text(title(tab)))
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .frame(maxWidth: 520, maxHeight: .infinity, alignment: .center)
        .fixedSize(horizontal: false, vertical: true)
        .appGlass(.capsule, interactive: true)
        .frame(maxWidth: .infinity)
    }

    private func title(_ tab: RootTab) -> String {
        switch tab {
        case .pending: return "待取"
        case .picked: return "已取"
        case .stats: return "统计"
        case .settings: return "设置"
        }
    }

    private func icon(_ tab: RootTab) -> String {
        switch tab {
        case .pending: return "tray.fill"
        case .picked: return "checkmark.circle.fill"
        case .stats: return "chart.bar.xaxis"
        case .settings: return "gearshape.fill"
        }
    }
}

private struct AdaptiveTabBarStyle: ViewModifier {
    var enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            if #available(iOS 18.0, *) {
                content.tabViewStyle(.sidebarAdaptable)
            } else {
                content
            }
        } else {
            content
        }
    }
}

// MARK: - 底部菜单栏偏好

/// 底部菜单栏里「统计」是否显示。放 App Group，设置页与主界面共用一份。
enum TabBarPrefs {
    static let showsStatsKey = "codelumi.tabBar.showsStats"
    /// 「底栏自动收起」：滚动时标签栏是否自动收缩（Codelumi Pro）。
    static let autoMinimizeKey = "codelumi.tabBar.autoMinimize"
}

// MARK: - 当前标签

enum RootTab: String, Hashable {
    case pending    // 待取
    case picked     // 已取
    case stats      // 统计
    case settings   // 设置
}

final class RootTabModel: ObservableObject {
    @Published var selection: RootTab

    /// 设置 tab 的导航路径。
    ///
    /// 🔴 2026-12-10 老大：`.id(showsStats)` 换整棵 TabView 子树时，
    ///    各页的 `NavigationStack` 内部状态会一起丢掉 —— 关「显示统计」
    ///    会被从「外观与个性化」弹回设置首页。
    ///    路径提到这一层（`.id` 之外），重建后按它恢复，页面不再跳。
    @Published var settingsPath = NavigationPath()

    /// 首启流程走到哪一步。`nil` = 已经走完，正常进 App。
    ///
    /// 2026-11-21 起把原来的 `showConsent` / `showOnboarding` 两个布尔合成这一个 ——
    /// 两个 `fullScreenCover` 抢同一个呈现槽会把引导页丢掉（见 body 里的注释）。
    enum LaunchStage {
        case consent
        case onboarding
    }

    /// 首启两级全屏是否还盖在最上面。
    ///
    /// 🔴 2026-11-21：待取页一出现就会问通知授权，而系统授权弹窗会**盖住引导页**
    ///    （用户在首启流程里第一眼看到的是权限弹窗，不是欢迎页）。
    ///    所以首启门还开着时先不问，等门关了再由 RootView 统一问一次。
    static var isLaunchGateActive = false

    @Published var launchStage: LaunchStage?

    /// 首启门是否还在（供 `.fullScreenCover(isPresented:)` 用）。
    var showLaunchGate: Bool {
        get { launchStage != nil }
        set {
            guard !newValue else { return }
            launchStage = nil
            RootTabModel.isLaunchGateActive = false
        }
    }

    private static let onboardingKey = "onboarding.completed.v1"
    private static let consentKey = "legal.consent.v1"

    init() {
        // ① 先把没有默认值的存储属性（selection）定下来 —— 否则后面读 launchStage
        //    会报 "'self' used before all stored properties are initialized"。
        //
        // 截图脚手架：`SIMCTL_CHILD_TAB=pending|picked|stats|settings` 直接落到目标页
        // （simctl 没有触摸注入通道，点不了底部标签栏）。旧值兼容映射：
        // ticket→picked（票夹已删，2026-10-14）、browse→stats。
        let raw = ProcessInfo.processInfo.environment["TAB"] ?? ""
        switch raw {
        case "picked", "ticket": selection = .picked
        case "stats", "browse":  selection = .stats
        case "settings":         selection = .settings
        default:                 selection = .pending
        }

        // ② 首启门控：截图脚手架统一跳过（SKIP_ONBOARDING=1）
        let skipping = ProcessInfo.processInfo.environment["SKIP_ONBOARDING"] != nil

        // 顺序很重要：**先同意条款，再看引导**。
        let consented = UserDefaults.standard.bool(forKey: Self.consentKey)
        let onboarded = UserDefaults.standard.bool(forKey: Self.onboardingKey)
        if skipping {
            launchStage = nil
        } else if !consented {
            launchStage = .consent
        } else if !onboarded {
            launchStage = .onboarding
        } else {
            launchStage = nil
        }

        DiagnosticsLog.record("gate", "init skipping=\(skipping) consented=\(consented) onboarded=\(onboarded) stage=\(String(describing: launchStage))")
        RootTabModel.isLaunchGateActive = launchStage != nil
    }

    /// 同意条款：写标记，然后把同一个 cover 的内容换成引导页。
    ///
    /// 🔴 **不要再拆回两个 `fullScreenCover`**，也不要在外面用 `onDismiss` 接力 ——
    ///    两条路都踩过（页面退不出去 / 引导页被系统通知授权弹窗顶掉）。
    func acceptConsent() {
        UserDefaults.standard.set(true, forKey: Self.consentKey)
        let onboarded = UserDefaults.standard.bool(forKey: Self.onboardingKey)
        DiagnosticsLog.record("gate", "acceptConsent onboarded=\(onboarded)")
        launchStage = onboarded ? nil : .onboarding
        RootTabModel.isLaunchGateActive = launchStage != nil
    }

    /// 引导完成：写标记 + 收起。
    func completeOnboarding() {
        DiagnosticsLog.record("gate", "completeOnboarding")
        UserDefaults.standard.set(true, forKey: Self.onboardingKey)
        launchStage = nil
        RootTabModel.isLaunchGateActive = false
    }
}

// MARK: - 首次启动的两级全屏（同意 → 引导）

/// 首启流程的**唯一呈现者**。
///
/// 同意页与引导页必须共用同一个 `fullScreenCover`：分两个 cover 时，
/// 「关一个、开另一个」会在同一个更新周期里抢呈现槽 —— 表现是点「同意并继续」
/// 页面退不出去（2026-11-21 开发者实测）。用 `onDismiss` 接力也不行，
/// 主界面 `.onAppear` 的系统通知授权弹窗会把后一个 cover 顶掉。
/// 这里只切内容、不关不重开，两页之间也顺带做到无闪烁。
private struct LaunchGateView: View {
    @ObservedObject var model: RootTabModel

    var body: some View {
        switch model.launchStage {
        case .consent:
            LegalConsentView { model.acceptConsent() }
        case .onboarding:
            OnboardingView { model.completeOnboarding() }
        case nil:
            // 走到这里说明刚刚收起，SwiftUI 会在下一帧把 cover 关掉。
            Color.clear
        }
    }
}

// MARK: - 首次安装引导（三页，放本文件避免增删工程文件引用）
//
/// 三页横滑引导：① 欢迎（这是什么）② 自动化（怎么自动收码）③ 完成。
/// 「设置 › 使用教程」是合并后的完整教程页（见 UsageGuideView.swift），
/// 本引导只做首启三页速览，不再提供回放入口。
struct OnboardingView: View {
    /// 完成回调（首启模式必传）。
    var onFinish: (() -> Void)? = nil

    // 宏规避：页码收进 ObservableObject（与全工程口径一致）
    @StateObject private var state = OnboardingPageState()

    var body: some View {
        // 保留 NavigationStack：引导住在 fullScreenCover 里（独立表现上下文），
        // 分享面板与后续可能的二级页仍依赖这层栈，去掉会多一次回归风险。
        NavigationStack {
            VStack(spacing: 0) {
                TabView(selection: $state.page) {
                    welcomePage.tag(0)
                    automationPage.tag(1)
                    finishPage.tag(2)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))

                // 2026-11-24：页码改自绘。系统圆点（indexDisplayMode: .always）
                // 会压在内容与主按钮之间、且只有一种形态；自绘「当前页长条 + 其余圆点」
                // 与 iOS 相册、Apple 自家欢迎页一致，间距也能自己控。
                pageDots
                    .padding(.bottom, 14)

                bottomBar
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .background(AppTheme.pageBackground)
        .onAppear {
            // 截图脚手架：ONBOARDING_PAGE=0/1/2 直接落到某一页
            if let raw = ProcessInfo.processInfo.environment["ONBOARDING_PAGE"],
               let page = Int(raw), (0...2).contains(page) {
                state.page = page
            }
            // 截图脚手架：AUTO_FINISH_ONBOARDING=1 自动点「开始使用」，
            // 用来把「首启 → 待取页 → 通知授权」这条链路一次跑完（simctl 点不了屏幕）。
            if BuildFlags.scaffoldsEnabled,
               ProcessInfo.processInfo.environment["AUTO_FINISH_ONBOARDING"] == "1" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { onFinish?() }
            }
        }
    }

    // MARK: ① 欢迎

    private var welcomePage: some View {
        // 2026-11-24 重写：这一页讲**主线**，不是功能清单。
        // 原来三行是三个并列卖点（自动收码 / 小组件 / 只在本机），读起来像参数表；
        // 现在按用户真实动作排成三步 —— 短信到了 → 桌面/锁屏看码 → 轻点勾掉，
        // 全程可以不进 App。副标题原来写「到驿站打开就能报码」，跟"不打开"自相矛盾，已改。
        OnboardingScaffold(
            symbol: "rectangle.grid.2x2.fill",
            tint: AppTheme.violet,
            title: "不用打开 App",
            subtitle: "短信一到，取件码自动出现在桌面小组件和锁屏上"
        ) {
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    OnboardingRow(symbol: "bubble.left.and.text.bubble.right.fill",
                                  tint: AppTheme.accent,
                                  title: "短信自动变成卡片",
                                  detail: "配合快捷指令，后台收好，不打断你")
                    SettingsDivider()
                    OnboardingRow(symbol: "rectangle.on.rectangle",
                                  tint: AppTheme.violet,
                                  title: "桌面和锁屏直接看码",
                                  detail: "小组件实时更新，灵动岛与锁屏卡片常驻")
                    SettingsDivider()
                    OnboardingRow(symbol: "checkmark.circle.fill",
                                  tint: AppTheme.doneTint,
                                  title: "轻点一下就取完",
                                  detail: "在小组件里勾掉，不用回到 App")
                }
                .settingsCard()

                // 离线是底色，不是第四行卖点：压成一行徽标，不占卡位
                HStack(spacing: 5) {
                    Image(systemName: "wifi.slash")
                        .font(.system(size: 11, weight: .semibold))
                    Text("全程离线 · 不需要账号")
                        .font(AppTheme.TypeScale.badge)
                }
                .foregroundStyle(AppTheme.accent)
                .padding(.top, 18)
            }
        }
    }

    // MARK: ② 自动化

    private var automationPage: some View {
        OnboardingScaffold(
            symbol: "bolt.badge.automatic.fill",
            tint: AppTheme.amber,
            title: quickImportAvailable ? "开启快捷指令自动化" : "手动配置快捷指令自动化",
            subtitle: quickImportAvailable
                ? "配好这一步，以后收码都不用你管"
                : "照着图示建一条，以后收码自动收录"
        ) {
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    OnboardingStep(index: 1, tint: AppTheme.amber,
                                   title: quickImportAvailable ? "导入自动化" : "打开快捷指令",
                                   detail: quickImportAvailable
                                       ? "点下面的按钮，把「收到短信 → 添加到Codelumi」导进系统"
                                       : "到「设置 › 快捷指令 › 自动化」，按图示一步步新建一条")
                    SettingsDivider()
                    OnboardingStep(index: 2, tint: AppTheme.amber,
                                   title: quickImportAvailable ? "打开开关" : "设置触发条件",
                                   detail: quickImportAvailable
                                       ? "快捷指令 › 自动化 里找到它，把开关打开（导入后默认关）"
                                       : "触发器选「信息」，条件填「包含」+ 快递关键词（如「取件码」）")
                    SettingsDivider()
                    OnboardingStep(index: 3, tint: AppTheme.amber,
                                   title: "完成",
                                   detail: "之后收到取件短信，列表自动出现新记录")
                }
                .settingsCard()

                // 2026-11-24：一键导入从**底栏**移到卡片正下方，做成次级按钮
                //（淡琥珀底 + 琥珀文字）。原来它和主 CTA 都是满色胶囊、上下紧挨，
                // 同屏两个「主按钮」，用户不知道先点哪个。
                automationFooter
            }
        }
    }

    @ViewBuilder
    private var automationFooter: some View {
        if quickImportAvailable {
            Button {
                // 🔴 2026-11-11 内测反馈修复：分享面板直接挂到最上层控制器，
                //    不再塞进 SwiftUI 的 .sheet（那样在 fullScreenCover 里是空白面板）。
                // 引导页只引导「短信解析」那条，截屏解析不进引导（2026-11-27 开发者）
                let preset = ShortcutAutomation.messagePreset
                guard let url = ShortcutAutomation.preparedImportURL(for: preset) else { return }
                ShortcutAutomation.markImported(preset.keyword)
                ShareSheetPresenter.present([url])
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "square.and.arrow.down.fill")
                        .font(.system(size: 13, weight: .semibold))
                    Text("导入「短信解析」自动化")
                        .font(AppTheme.TypeScale.body.weight(.semibold))
                }
                .foregroundStyle(AppTheme.amber)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(AppTheme.amber.opacity(0.12), in: .capsule)
            }
            .buttonStyle(.plain)
            .padding(.top, 14)
        } else {
            // 2026-11-27 开发者：视频教程已删（改成 10 张实拍图），这里不能再提 35 秒视频。
            Text("想先看完整流程？打开「设置 › 快捷指令」，那里有 10 张分步实拍图，照着做就行。")
                .font(AppTheme.TypeScale.note)
                .foregroundStyle(.secondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 14)
                .padding(.horizontal, 4)
        }
    }

    // MARK: ③ 完成

    private var finishPage: some View {
        OnboardingScaffold(
            symbol: "checkmark.circle.fill",
            tint: AppTheme.accent,
            title: "一切就绪",
            subtitle: "所有功能已开放，数据只在本机。\n到驿站抬头看一眼桌面或锁屏，报码就走。"
        ) {
            // 2026-11-24：原来这一页只有一枚大对勾和一个标题，与前面两页的
            //「hero + 一张卡」结构不一致（翻到第三页会觉得"少了一块"）。
            // 这里补一张「接下来可以做什么」，三页骨架就完全同构。
            VStack(spacing: 0) {
                OnboardingRow(symbol: "rectangle.grid.2x2.fill",
                              tint: AppTheme.violet,
                              title: "桌面小组件",
                              detail: "待取码钉在桌面，长按空白处就能添加")
                SettingsDivider()
                OnboardingRow(symbol: "lock.fill",
                              tint: AppTheme.doneTint,
                              title: "锁屏与灵动岛",
                              detail: "不解锁也能看到今天还有几件没取")
                SettingsDivider()
                OnboardingRow(symbol: "paintpalette.fill",
                              tint: AppTheme.amber,
                              title: "外观随手换",
                              detail: "浅色 / 深色、七档字号、十五套图标")
            }
            .settingsCard()
        }
    }

    /// 一键导入自动化（分享 .shortcut → 快捷指令）只在 iOS 27 及以上可用。
    /// iOS 26 及更早的系统不支持把带触发器/App Intent 的自动化直接导入，
    /// 只能让用户照教程手动新建一条（2026-11-11 开发者定）。
    private var quickImportAvailable: Bool {
        // 截图/验收脚手架：本机只有 iOS 27 运行时，用 FORCE_MANUAL_SHORTCUT=1
        // 模拟 iOS 26 及更早（Release 不含脚手架）。
        #if DEBUG
        if ProcessInfo.processInfo.environment["FORCE_MANUAL_SHORTCUT"] != nil { return false }
        #endif
        if #available(iOS 27.0, *) { return true } else { return false }
    }

    // MARK: 页码

    private var pageDots: some View {
        HStack(spacing: 6) {
            ForEach(0..<3, id: \.self) { index in
                Capsule()
                    .fill(index == state.page
                          ? AppTheme.accent
                          : Color(.tertiaryLabel).opacity(0.45))
                    .frame(width: index == state.page ? 18 : 6, height: 6)
            }
        }
        .animation(.snappy(duration: 0.25), value: state.page)
        .accessibilityHidden(true)
    }

    // MARK: 底栏

    private var bottomBar: some View {
        VStack(spacing: 8) {
            Button {
                if state.page < 2 {
                    withAnimation(.snappy) { state.page += 1 }
                } else {
                    onFinish?()
                }
            } label: {
                Text(state.page < 2 ? "下一步" : "开始使用")
                    .font(.system(.body, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .background(AppTheme.accent, in: .capsule)
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)

            // 跳过只在第一页给：后两页正事没做完，跳过去等于白看。
            // 位置固定在按钮下方，翻页时不再上下跳。
            Button {
                onFinish?()
            } label: {
                Text("跳过")
                    .font(AppTheme.TypeScale.note)
                    .foregroundStyle(state.page == 0 ? Color.secondary : Color.clear)
                    .frame(minHeight: 28)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(state.page != 0)
        }
        .padding(.horizontal, AppTheme.hInset)
        .padding(.bottom, 8)
    }
}

// MARK: - 引导页骨架（三页统一：hero + 一张卡）

/// 2026-11-24：三页原先是三套骨架 —— 第 1/3 页各点一张独立卡、第 2 页一张合卡、
/// 第 3 页只有插画没有卡，翻页时版式在跳。这里收成一个骨架，三页只换内容。
private struct OnboardingScaffold<Content: View>: View {
    let symbol: String
    let tint: Color
    let title: String
    let subtitle: String
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    hero
                        .padding(.bottom, 26)

                    content
                }
                .padding(.horizontal, AppTheme.hInset)
                .padding(.vertical, 20)
                .frame(maxWidth: AppTheme.contentMaxWidth)
                // 内容不满一屏时整体垂直居中：三页内容高度接近，原来自上而排
                // 会在中间留下 350pt 空白，翻页观感像"页面没做完"。
                .frame(maxWidth: .infinity, minHeight: proxy.size.height, alignment: .center)
            }
        }
    }

    private var hero: some View {
        VStack(spacing: 0) {
            ZStack {
                Circle()
                    .fill(tint.opacity(0.12))
                    .frame(width: 92, height: 92)
                Image(systemName: symbol)
                    .font(.system(size: 40, weight: .medium))
                    .foregroundStyle(tint)
            }
            .padding(.bottom, 18)

            Text(title.L)
                .font(.system(.title, design: .rounded).weight(.bold))
                .multilineTextAlignment(.center)
                .padding(.bottom, 6)

            Text(subtitle.L)
                .font(AppTheme.TypeScale.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }
}

/// 引导步骤行：数字徽标 + 标题 + 说明（放在同一张卡里，用分隔线分开）。
private struct OnboardingStep: View {
    let index: Int
    let tint: Color
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            // 与 IconBadge 同一视觉语言：圆底 + 同色相内容，只是内容换成序号
            ZStack {
                Circle().fill(tint.opacity(0.15))
                Text("\(index)")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(tint)
            }
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 3) {
                Text(title.L)
                    .font(AppTheme.TypeScale.rowTitleMedium)
                Text(detail.L)
                    .font(AppTheme.TypeScale.note)
                    .foregroundStyle(.secondary)
                    .lineSpacing(1.5)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .accessibilityElement(children: .combine)
    }
}

/// 引导要点行：彩色圆底图标 + 标题 + 说明（卡内行，不再各自成卡）。
private struct OnboardingRow: View {
    let symbol: String
    let tint: Color
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            IconBadge(symbol: symbol, tint: tint, size: 30)

            VStack(alignment: .leading, spacing: 3) {
                Text(title.L)
                    .font(AppTheme.TypeScale.rowTitleMedium)
                Text(detail.L)
                    .font(AppTheme.TypeScale.note)
                    .foregroundStyle(.secondary)
                    .lineSpacing(1.5)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .accessibilityElement(children: .combine)
    }
}

/// 引导页码状态（宏规避口径，与全工程一致）。
final class OnboardingPageState: ObservableObject {
    @Published var page = 0
}

// MARK: - 原生标签栏显隐（TabBarCloak）

/// 「设置」分支二级页显隐的**唯一真值 + 动画驱动器**，作用对象是系统 tabBar 视图本体。
///
/// 为什么显隐还是我们自己驱动：三条系统路线全部实测被否 ——
///   ① `.toolbar(.hidden, for: .tabBar)`：pop 恢复由 UIKit 托管在转场之外，
///      转场结束才蹦出来（僵硬，否）；
///   ② `hidesBottomBarWhenPushed` 桥接：SwiftUI NavigationStack 不理会（无效，否）；
///   ③ 不收起（"原生语义"）：开发者明确要求二级页必须收起（否）。
/// 剩下的自由度只有"对原生 tabBar 视图自己做动画" —— 组件原生、动画顺滑。
///
/// 计数制（嵌套 push 安全）：
///   · **cover()** = 二级页 onAppear（设置分支），计数 +1；
///   · **popSecondary()** = 二级页 onDisappear（async 下一跳），计数 −1 ——
///     pop 转场一开始就触发滑回动画，与转场并行，不再等转场结束；
///   · **reveal()** = 标签根页 onAppear，计数归零（兜底防泄漏）。
final class TabBarCloak: ObservableObject {
    static let shared = TabBarCloak()

    private var coverCount = 0
    private var isHidden = false

    /// 系统 tabBar 视图本体（原生 Liquid Glass 组件，只动 transform/alpha）。
    private(set) weak var tabBar: UITabBar?

    /// 标签栏**未被隐藏时**的真实 frame（屏幕坐标）。
    /// 🔴 2026-11-27：这个页面 push 后 tabBar 会被 transform 移出屏幕，
    ///    那时 `frame` / `convert()` 全部失真，拿它算间距必然错。
    ///    所以在 App 启动、tabBar 刚装配好、尚未 cover 的那一刻缓存一次。
    private(set) var restingFrame: CGRect = .zero

    /// 装配完成时调用一次，记下静止态。
    func captureRestingFrame() {
        guard let tabBar, let window = tabBar.window, coverCount == 0 else { return }
        let frame = tabBar.convert(tabBar.bounds, to: window)
        guard frame.height > 1 else { return }
        restingFrame = frame
    }

    /// 二级页出现：收起（计数 +1，嵌套安全）。
    func cover() {
        coverCount += 1
        sync()
    }

    /// 二级页消失：解除一层（计数 −1，下限 0）。
    /// 🔴 调用方必须 `DispatchQueue.main.async` 包一层：push 更深页时
    ///    新页 onAppear 与旧页 onDisappear 顺序不定，下一跳执行让
    ///    cover 先落账，计数才不会瞬间归零造成闪烁。
    func popSecondary() {
        coverCount = max(0, coverCount - 1)
        sync()
    }

    /// 回到标签根页：露出（计数归零，兜底防泄漏）。
    func reveal() {
        coverCount = 0
        sync()
        // 兜底归位（2026-11-11 内测反馈「底部菜单栏漂移」）：
        // 动画被打断 / iOS 27 浮动标签栏被系统重新布局时，transform 可能停在
        // 半路（表现为标签栏浮在列表中间）。根页出现时无条件把位置与透明度钉回。
        guard let bar = tabBar, !isHidden else { return }
        bar.transform = .identity
        bar.alpha = 1
        bar.isUserInteractionEnabled = true
    }

    /// 从装配好的视图层级里接管 tabBar 引用（幂等，可重复调用）。
    func locate(from vc: UIViewController) {
        guard tabBar == nil else { return }
        guard let root = vc.view.window?.rootViewController else { return }
        // 先沿 VC 树找 UITabBarController（SwiftUI 内部 addChild 托管），
        // 找不到再暴力遍历视图树找 UITabBar 实例兜底。
        tabBar = Self.findTabBarController(root)?.tabBar ?? Self.findBar(in: root.view)
    }

    private static func findTabBarController(_ root: UIViewController) -> UITabBarController? {
        if let tab = root as? UITabBarController { return tab }
        for child in root.children {
            if let found = findTabBarController(child) { return found }
        }
        return nil
    }

    private static func findBar(in view: UIView) -> UITabBar? {
        if let bar = view as? UITabBar { return bar }
        for sub in view.subviews {
            if let found = findBar(in: sub) { return found }
        }
        return nil
    }

    private func sync() {
        let hidden = coverCount > 0
        guard hidden != isHidden else { return }
        isHidden = hidden
        apply(hidden)
    }

    /// 滑出 / 滑回动画。弹簧参数对齐开发者认可的顺滑手感：
    /// response 0.38 / damping 0.86 ≈ UIKit spring(duration:damping:0.38/0.86)。
    private func apply(_ hide: Bool) {
        // iOS 27 的浮动标签栏会在换页 / 滚动时被系统重新布局，旧引用可能已被摘掉：
        // 拿不到视图就先重新定位一次，否则动画落在旧对象上（表现为「没反应」）。
        if tabBar == nil || tabBar?.window == nil {
            if let root = keyWindowRootViewController() {
                tabBar = nil
                locate(from: root)
            }
        }
        guard let bar = tabBar else { return }
        bar.layer.removeAllAnimations()

        // 🔴 2026-11-27 iOS 17 实测：传统标签栏的背景层与内容层是两个兄弟视图，
        //    施加 transform 后图标会浮到背景上方（截图可见，图标被上沿切掉一半）。
        //    老系统改用纯 alpha 淡出 —— 语义相同（二级页隐藏标签栏），但不动位置，
        //    不会有错位。iOS 26 的浮动标签栏结构不同，仍走位移动画。
        if #unavailable(iOS 26.0) {
            UIView.animate(withDuration: hide ? 0.22 : 0.28,
                           delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                bar.alpha = hide ? 0 : 1
            } completion: { _ in
                bar.alpha = hide ? 0 : 1
                bar.transform = .identity
                bar.isUserInteractionEnabled = !hide
            }
            return
        }

        // 出屏位移：直接按窗口高度算，不依赖 superview 的坐标系 ——
        // iOS 27 浮动标签栏的容器尺寸不可靠，旧的 `superview.height - minY`
        // 会算出离谱甚至负数的位移（这是「漂移」的来源之一）。
        let distance = (bar.window?.bounds.height ?? 900) + 40

        if hide {
            UIView.animate(withDuration: 0.38,
                           delay: 0,
                           usingSpringWithDamping: 0.86,
                           initialSpringVelocity: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                bar.transform = CGAffineTransform(translationX: 0, y: distance)
                bar.alpha = 0
            } completion: { _ in
                guard self.isHidden else { return }
                // 🔴 收敛终值：动画被打断 / 系统重新布局后，残留位移会把标签栏
                //    停在屏幕中间。隐藏完成后清掉 transform，只留 alpha 与不可交互。
                bar.transform = .identity
                bar.alpha = 0
                bar.isUserInteractionEnabled = false
            }
        } else {
            // 先归位再淡入，避免任何历史位移把标签栏带偏。
            bar.transform = .identity
            bar.isUserInteractionEnabled = true
            UIView.animate(withDuration: 0.38,
                           delay: 0,
                           usingSpringWithDamping: 0.86,
                           initialSpringVelocity: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                bar.alpha = 1
            } completion: { _ in
                guard !self.isHidden else { return }
                bar.transform = .identity
                bar.alpha = 1
            }
        }
    }

    /// 当前 key window 的根控制器（重新定位 tabBar 用）。
    private func keyWindowRootViewController() -> UIViewController? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?
            .rootViewController
    }
}

/// 嵌在 `RootView` 里的装配钩子：TabView 建好系统层级后把 tabBar 引用
/// 交给 `TabBarCloak`。只做接管，不做任何显示干预。
private struct NativeTabBarBridge: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Bridge { Bridge() }
    func updateUIViewController(_ vc: Bridge, context: Context) {}

    final class Bridge: UIViewController {
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            // SwiftUI 装配可能晚一拍：本帧没拿到就下一帧再找。
            if TabBarCloak.shared.tabBar == nil {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    TabBarCloak.shared.locate(from: self)
                    TabBarCloak.shared.captureRestingFrame()
                    // 深层兜底：再不行等 0.5s 补一次（App 冷启动慢机型）。
                    if TabBarCloak.shared.tabBar == nil {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            TabBarCloak.shared.locate(from: self)
                            TabBarCloak.shared.captureRestingFrame()
                    TabBarCloak.shared.captureRestingFrame()
                        }
                    }
                }
            }
        }

    }
}

/// 量「当前页面可用宽度」用：拿宽度但不能影响布局（GeometryReader 会吃掉安全区，
/// 2026-11-14 把 iPad 分栏包进 GeometryReader 后，标签栏直接压到详情列标题上）。
/// Pro 订阅 sheet 的尺寸（2026-11-16 开发者）。
///
/// Duo 内屏（regular 宽度）上 sheet 默认铺得很宽、内容拉成一条，底部按钮还被切掉。
/// 用 `.form` 收成 iPad 那种居中的表单宽度，整页（方案卡 + 解锁清单 + 购买按钮）才看得全。
/// iOS 18 以下没有 `presentationSizing`，退回系统默认。
struct PaywallSheetSizing: ViewModifier {
    /// 🔴 必须判宽度：iPhone 直板机只有 402pt，套上 500 的 minWidth 会溢出。
    @Environment(\.horizontalSizeClass) private var sizeClass

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), sizeClass == .regular {
            // 先给内容一个明确宽度区间，再让 sheet 按它收紧 ——
            // 单用 `.fitted` 会缩成一条 120pt 的窄条、单用 `.form` 在 Duo 上不生效（都实测过）;
            // `minHeight` 也不能省，否则 ScrollView 的 ideal 高度会把 sheet 压成一条横条。
            // 🔴 2026-11-16 开发者：「再窄一些」+「弹出的订阅页面也要完全显示」。
            //
            // 踩坑记录（都在 Duo 内屏竖屏实测）：
            //   · `.form` 在这台设备上完全无效，`.page` 会铺满整屏 —— 两者都收不窄；
            //   · `.fitted` 才是收窄的唯一手段，但它的高度上限被系统 form sheet 卡在 890pt，
            //     `minHeight` 写 1000 得 890、写 1120 还是 900，底部「恢复购买」永远差最后一条；
            //   · `fitted(horizontal:vertical:)` 是实例方法，链式能编译但高度算成 0（弹层不可见）。
            // 所以最终方案：`.fitted` 收窄到 500 + 把订阅页正文的间距/字号小幅收紧，
            // 让内容高度压进 890 上限 —— 一屏装完全部，不需要滚动。
            // ⚠️ 高度必须给 `minHeight`：只写 `.frame(width:)` 时 `.fitted` 会算成
            //    一条小横条（实测只剩标题），因为 ScrollView 没有高度约束时 ideal = 极小值。
            content
                .frame(minWidth: 420, idealWidth: 450, maxWidth: 470, minHeight: 1000)
                .presentationDetents([.large])
                .presentationSizing(.fitted)
        } else {
            content
        }
    }
}

struct CodelumiPaneWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

extension View {
    /// 设置分支内**任意层级**的二级页都挂这一个修饰符：
    /// 出现时收起标签栏、离开时恢复（转场一开始就滑回，不蹦出）。
    ///
    /// 🔴 **设置分支的每个二级页（含深层）都必须挂** ——
    ///    深层页不挂的话，push 进去时上一页的 `onDisappear` 会把计数
    ///    扣回零，标签栏就滑回来了（2026-09-23 开发者实测抓到）。
    ///    计数制保证「设置 → 小组件 → …」这类嵌套 push/pop 不闪。
    ///
    /// ⚠️ 宽屏分栏例外（2026-10-25 审查修）：iPad 式设置页把这些页面当成
    /// **常驻 pane** 渲染，不再是「push 进来的二级页」。那时若照常 cover，
    /// 一进设置标签栏就被滑走、用户换不了标签。分栏侧通过环境值
    /// `suppressTabBarCloak` 关掉这套显隐。
    func cloaksTabBar() -> some View {
        modifier(TabBarCloakModifier())
    }
}

/// 环境值：true 时 `cloaksTabBar()` 只挂空修饰（用于宽屏设置分栏的常驻 pane）
private struct SuppressTabBarCloakKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var suppressTabBarCloak: Bool {
        get { self[SuppressTabBarCloakKey.self] }
        set { self[SuppressTabBarCloakKey.self] = newValue }
    }
}

private struct TabBarCloakModifier: ViewModifier {
    @Environment(\.suppressTabBarCloak) private var suppressed
    /// 必须在**出现那一刻**记下当时是否被抑制，否则中途环境值变化会让
    /// onDisappear 少扣一次计数，把标签栏永久卡在收起态。
    @State private var engaged = false

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard !suppressed else { engaged = false; return }
                engaged = true
                TabBarCloak.shared.cover()
            }
            .onDisappear {
                guard engaged else { return }
                engaged = false
                DispatchQueue.main.async { TabBarCloak.shared.popSecondary() }
            }
    }
}

// MARK: - 设置 Tab 根容器

/// 「设置」Tab 的导航栈容器（SettingsView 本体在 ProfileView.swift）。
/// 单独包一层 NavigationStack：四个标签各自持有独立栈，push/pop 互不干扰。
struct SettingsTabRoot: View {
    /// 路径由 `RootTabModel` 持有（`.id(showsStats)` 之外），重建时不丢
    @Binding var path: NavigationPath

    var body: some View {
        NavigationStack(path: $path) {
            SettingsView()
        }
        .modifier(PaywallSheetDemo())
    }
}

/// 截图脚手架（仅调试）：`PAYWALL_SHEET=1` 直接在当前容器里弹订阅页。
///
/// 为什么要单独开这个口子：订阅页平时挂在「外观与个性化」和「iCloud 同步」两个
/// **二级页**上，而竖屏单列时它们是 NavigationLink 驱动的，`SETTINGS_OPEN`
/// 脚手架只对分栏分支（`pane` 绑定）有效，命令行进不去那条路。
/// 这里用的 sheet 容器与两处正式入口**完全相同**（同一个 `FullVersionView` +
/// 同一个 `PaywallSheetSizing`），量出来的宽度/可见性可以直接当准。
/// 正式运行时该环境变量不存在，零影响。
private struct PaywallSheetDemo: ViewModifier {
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $shown) {
                NavigationStack { FullVersionView() }
                    .modifier(PaywallSheetSizing())
            }
            .onAppear {
                guard ProcessInfo.processInfo.environment["PAYWALL_SHEET"] == "1" else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { shown = true }
            }
    }
}

/// TabView 的「常驻标签栏」行为只有 iOS 26 才有，用 modifier 收起来。
/// 标签栏可收缩（2026-11-26 开发者：「做成可以收缩的，Apple 原生的」）。
/// 之前是 `.never` 强制常驻，现在改成 `.onScrollDown`：
/// 向下滚动内容时标签栏自动收成一条细条，向上滑或点它再展开。
private struct TabBarMinimizeOnScroll: ViewModifier {
    @AppStorage(TabBarPrefs.autoMinimizeKey,
                store: PickupStorage.groupStore)
    private var autoMinimize = true

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            // 只认开关本身（2026-11-27 开发者：开关开着就该收起）。
            // 之前叠了 `isPro` 判断，非 Pro 用户开关显示「开」却永远不收起，是误导。
            content.tabBarMinimizeBehavior(autoMinimize ? .onScrollDown : .never)
        } else {
            content
        }
    }
}

// MARK: - iPad 底部标签栏（原生液态玻璃）

/// iPadOS 18+ 的原生标签栏在顶部、且没有公开 API 挪到底部。这里用系统
/// **Liquid Glass（iOS 26+ `glassEffect`，经 `appGlass`）**/ 系统毛玻璃（18 及以下）
/// 当背景，只负责排版四个按钮 —— 玻璃本身由系统绘制，不是自绘材质。

// MARK: - iPad 分栏侧栏的公共头（2026-11-14）

/// 分栏侧栏的大标题：与「统计」页 large title 同字号（34pt bold）。
/// 系统在 `NavigationSplitView` 的侧栏里只画 inline 标题，这里自己排一行。
struct PadSidebarHeader: View {
    var title: String
    /// 分栏侧栏的收放按钮（导航栏藏掉后要自己提供）
    var onToggleSidebar: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(title)
                .font(.system(size: 34, weight: .bold))
            Spacer(minLength: 0)
            if let onToggleSidebar {
                Button(action: onToggleSidebar) {
                    Image(systemName: "sidebar.leading")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("切换侧栏")
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, 12)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }
}

/// 分栏侧栏的搜索框（胶囊，与系统设置同观感）。
struct PadSidebarSearchField: View {
    @Binding var text: String
    var prompt: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.secondary)
            TextField(prompt, text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.system(size: 16))
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color(.tertiarySystemFill), in: .capsule)
        .padding(.horizontal, 18)
        .padding(.bottom, 8)
    }
}

/// `.searchable` 只在窄屏（单栈）启用；分栏侧栏改用 `PadSidebarSearchField`。
struct SidebarSearchable: ViewModifier {
    @Binding var text: String
    var enabled: Bool
    var prompt: String

    func body(content: Content) -> some View {
        if enabled {
            content.searchable(text: $text,
                               placement: .navigationBarDrawer(displayMode: .automatic),
                               prompt: prompt)
        } else {
            content
        }
    }
}


/// iOS 26+ 把底栏放进 `GlassEffectContainer`（液态玻璃需要容器参与合成）；
/// 低版本只是普通容器，观感由 `appGlass` 的毛玻璃兜底。
private struct PadBottomBarGlassHost: View {
    @Binding var selection: RootTab
    var showsStats: Bool

    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: 0) {
                PadBottomBar(selection: $selection, showsStats: showsStats)
            }
        } else {
            PadBottomBar(selection: $selection, showsStats: showsStats)
        }
    }
}
