import WidgetKit
import SwiftUI

// MARK: ============================================================================
// 小组件壳（时间线 · 款式分发 · 容器背景）
//
// 本文件只负责「壳」：具体版式（勾选框 / 取件码 / 地址行 / 翻页控件）在
// `CodelumiShared/WidgetVisuals.swift`，款式的定义与清单在
// `CodelumiShared/WidgetPresets.swift` —— 放共享层是为了让 App 内能用同一份代码
// 做真实预览（桌面小组件无法脚本化添加）。
//
// 🔴 **2026-11-22 架构变更**：一个 `PickupWidget` + 六个显示开关 →
//    **每个款式一个 `PickupWidget` 实例**（8 个，各有独立 kind 与单一尺寸）。
//    理由与清单见 `WidgetPresets.swift` 文件头。
//
// 版式口径（不变）：
//   · **不放快递平台图标** —— 行首图标占宽约 41pt，去掉后全部让给取件码与地址；
//   · **取件码是唯一主角**；**行首圆形勾选框**可直接在桌面点掉；
//   · **中 / 大 / 超大尺寸支持上下翻页**（小尺寸没有分页余地）。
//
//   🔴 小组件不支持原生滚动 —— 已对 iOS 27 SDK 的 WidgetKit 与 SwiftUI 接口
//      逐一核实：不存在任何滚动相关 API。因此「上下翻动查看」用 iOS 17+ 的
//      可交互小组件实现：两个 `Button(intent:)` 改页码后重画时间线。
//
// 刷新策略（三层）：
//   1) **主 App 数据变更即刷新** —— PickupStore.records didSet 调
//      WidgetCenter.reloadAllTimelines()；
//   2) **桌面交互即刷新** —— 勾选 / 翻页意图写回后同样调用；
//   3) **兜底轮询 15 分钟** —— 覆盖跨天、系统内存回收后重新取时间线等场景。
//
// ⚠️ 与 App target 的差异：本文件不得使用 SwiftUI 宏（#Preview / @State），
//    原因见 DesignSystem.swift 顶部说明（本机 Xcode 命令行链路限制）。
// ============================================================================

// MARK: - 时间线条目

struct PickupEntry: TimelineEntry {
    let date: Date
    let configuration: PickupWidgetIntent
    let snapshot: WidgetSnapshot
    /// 这条款式每行显示到哪一层。
    ///
    /// 🔴 2026-11-22 晚：清单款的显示内容**回到用户开关**（详情页那三个），
    ///    所以这里存的是**取时间线时现读**的值 —— 与 `background` 同理，
    ///    用户在 App 里改完会 `reloadAllTimelines()`，缓存住就会一直画旧版式。
    ///    小尺寸三个固定变体则由 `preset.options` 覆盖，不看这个值。
    let options: WidgetDisplayOptions
    /// 背景材质（默认 / 真透明 / 液态玻璃）。
    ///
    /// Provider **每次取时间线时现读** App Group —— 用户在 App 里改了背景会
    /// `reloadAllTimelines()`，缓存住就会一直画旧材质。
    let background: WidgetBackground

    /// 🔴 2026-12-09：**背景图在 provider 阶段就读好，塞进 entry**。
    ///
    ///    实测：provider 里 `fileExists` = true、`Data(contentsOf:)` 读得到；
    ///    但同一个进程进入**视图渲染**阶段后，同一个路径 `fileExists` = false、
    ///    读图返回 nil（诊断打出来是 `Q:1 F:0 D:0` —— 字符串完全正确，就是读不到）。
    ///
    ///    WidgetKit 的渲染阶段对文件系统的访问跟 provider 阶段不一致，
    ///    这个行为没必要再深究 —— 正确做法本来就是 provider 做 IO、View 只画。
    ///    顺带还省掉了每次渲染都解码一遍图的成本。
    var backgroundImage: UIImage?
    /// 图片平均亮度，决定文字取深墨还是白墨。0.5 = 无图。
    var backgroundLuminance: Double = 0.5
}

// MARK: - 时间线提供者

struct PickupTimelineProvider: AppIntentTimelineProvider {
    /// 本实例服务的款式。由 `PickupWidget` 注入 —— 所有款式共用这一个 provider 类型。
    let preset: WidgetPreset

    private func makeEntry(date: Date,
                           configuration: PickupWidgetIntent,
                           snapshot: WidgetSnapshot) -> PickupEntry {
        let resolved = WidgetBackgroundSetting.current
        // 🔴 2026-12-10 老大：自定义背景整体下线，provider 不再读图，
        //    也不再需要图片亮度（文字恒用内置配色的墨）。

        // 🔴 2026-11-23 诊断：把**小组件进程真正读到的背景态**回写给 App。
        //    桌面上还是白底时，这行读数能一眼区分两件完全不同的事：
        //      · 读到 `clear` —— 开关值到了扩展，问题在系统愿不愿意撤底板；
        //      · 读到 `solid` —— 值根本没传过来（App Group / 键名 / 时间线没刷新）。
        //    前者改渲染写法，后者查跨进程存储，方向正好相反。
        if let defaults = UserDefaults(suiteName: PickupStorage.appGroupID) {
            defaults.set(resolved.rawValue, forKey: "codelumi.diag.widget.bg")
            defaults.set(Date(), forKey: "codelumi.diag.widget.bgAt")
        }

        return PickupEntry(date: date,
                   configuration: configuration,
                   snapshot: snapshot,
                   options: preset.options,
                   background: resolved,
                   backgroundImage: nil,
                   backgroundLuminance: 0.5)
    }

    func placeholder(in context: Context) -> PickupEntry {
        makeEntry(date: .now,
                  configuration: PickupWidgetIntent(),
                  snapshot: .preview())
    }

    func snapshot(for configuration: PickupWidgetIntent, in context: Context) async -> PickupEntry {
        // 图库预览用示例数据，真实快照读共享容器 —— 避免用户在小部件图库里
        // 看到自己「只有 0 条」的尴尬空态。
        let snapshot: WidgetSnapshot = context.isPreview ? .preview() : .load()
        return makeEntry(date: .now, configuration: configuration, snapshot: snapshot)
    }

    func timeline(for configuration: PickupWidgetIntent, in context: Context) async -> Timeline<PickupEntry> {
        // ⚠️ 临时诊断（定位完删除）：把路径与目录内容落到 App Group，主 App 侧可读。
        //    放在 provider 而不是 View 里 —— 渲染路径上写盘会超时变骨架。
        WidgetPathDiagnostics.dump(presetID: preset.id)

        let entry = makeEntry(date: .now,
                              configuration: configuration,
                              snapshot: .load())
        let next = Calendar.current.date(byAdding: .minute, value: 15, to: .now)
            ?? Date().addingTimeInterval(15 * 60)
        return Timeline(entries: [entry], policy: .after(next))
    }
}

// MARK: - 入口视图（按款式与状态分发到共享可视层）

struct PickupWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family

    /// 宿主到底有没有给这块画布垫底色 —— 透明的**唯一**判据。
    @Environment(\.showsWidgetContainerBackground) private var showsContainerBackground
    /// 当前渲染模式（fullColor / accented / vibrant）。
    @Environment(\.widgetRenderingMode) private var renderingMode

    var entry: PickupEntry
    var preset: WidgetPreset

    private var familyKey: String { WidgetPageSize.key(family) }

    var body: some View {
        // 点击行为（2026-11-25）：关掉开关时用 `Button(intent:)` 吃掉整块点击。
        // 🔴 **AppIntent 在小组件扩展进程里执行，不会启动宿主 App** ——
        //    这就是 Widgy 那句「此点击操作将使用 iOS 17 新小组件重新加载，
        //    这不会打开应用程序」的实现方式。
        //    `.widgetURL(无效 scheme)` 和 `Link` 都试过，系统会兜底回"打开 App"。
        Group {
            if WidgetTapSetting.isEnabled(preset.layout) {
                content
            } else {
                Button(intent: WidgetNoOpIntent()) {
                    content
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// 我们写进描述符的背景视图策略（-1 = 系统没有这个 setter）。
    private var descriptorPolicy: Int {
        diagnosticInteger("codelumi.diag.widget.policy")
    }

    /// 读一个诊断用的整数：键不存在时给 -8（`integer(forKey:)` 对缺失键返回 0，
    /// 会把它当成"写进去了 0"，排查时最容易看错）。
    private func diagnosticInteger(_ key: String) -> Int {
        guard let defaults = UserDefaults(suiteName: PickupStorage.appGroupID) else { return -9 }
        return defaults.object(forKey: key) == nil ? -8 : defaults.integer(forKey: key)
    }

    @ViewBuilder
    private var content: some View {
        let snapshot = entry.snapshot

        // 🔴 免费版只有小 / 中（`WidgetPageSize.freeFamilies`）。
        //    大尺寸以上款式照样注册（否则买完 Pro 也看不见），
        //    但免费用户拖到桌面时渲染「解锁 Codelumi Pro」占位，
        //    而不是空白或假数据 —— 见 `WidgetLockedContent`。
        //
        // 🔴 2026-11-22 晚：清单款一个 kind 撑 小+中+大，**必须按当前实际尺寸判**，
        //    不能再用 `preset.needsPro`（那是"主尺寸"的属性）—— 否则免费用户
        //    把清单放在小尺寸上也会看到一把锁。
        if !WidgetPageSize.isFreeFamily(family) && !EntitlementSnapshot.licensedPro {
            WidgetLockedContent()
        } else if snapshot.isEmpty, preset.layout == .list || preset.layout == .codeCard {
            // 🔴 2026-11-25 开发者：没有待取时，**只有清单款**该显示「暂无待取件」。
            //    取件进度 / 驿站分布 / 最久未取 / 取件码卡都是**统计与展示**用，
            //    没有待取也照样有内容（0 件、100%、0 个驿站…）。
            //    之前一刀切 `snapshot.isEmpty` 就把三款全变成同一个空态了。
            WidgetEmptyContent(pickedTodayCount: snapshot.pickedTodayCount,
                               compact: family == .systemSmall)
        } else {
            // 版式分发在共享层（`WidgetLayoutContent`）—— 与 App 内预览同一份代码。
            WidgetLayoutContent(preset: preset,
                                snapshot: snapshot,
                                family: family,
                                pageKey: familyKey,
                                pageSize: WidgetPageSize.rowCount(family: familyKey),
                                options: entry.options)
        }
    }
}

// MARK: - 小组件背景
//
// 三种材质，与 `WidgetBackgroundSetting` 一一对应：
//
//   · `.solid`（默认）—— 实体填充 + 顶部主色氛围渐变，改造前的观感；
//   · `.clear`（真透明）—— **什么都不画**。iOS 27 起桌面支持真透明小组件，
//     系统在没有背景内容时会直接透出壁纸；设备/系统不支持时，系统自己补默认底，
//     所以这里不需要写任何兜底分支 —— 这正是开发者定的口径：
//     「如果设备不支持也没关系，只是用户打开后还是默认的背景罢了」。
//   · `.glass`（液态玻璃）—— `glassEffect`（iOS 26.0+）。低版本回落实体填充。
//
// ⚠️ 小组件里的液态玻璃**不是实时的壁纸折射**：WidgetKit 渲染的是静态快照，
//    拿不到桌面壁纸，系统不会为它做实时背景采样。这里的玻璃是一层带高光与
//    描边的半透明材质，观感接近但不会随壁纸变化 —— 这是平台边界，不是实现偷懒。

struct WidgetSurface: View {
    var style: WidgetBackground = .solid
    @Environment(\.widgetFamily) private var family

    var body: some View {
        surface
    }



    /// 🔴 显式传进来的款式 ID —— **优先于 environment**。
    ///
    /// `containerBackground` 的闭包不继承外层 environment（实测），
    /// 只靠注入会读到空串，于是永远判定"没有背景"。
    /// 参数传递没有这种不确定性。
    var presetID: String = ""
    /// 由 entry 传进来的背景图（provider 阶段已读好，渲染阶段不再碰文件）。
    var entryImage: UIImage? = nil   // 恒为 nil：自定义背景下线后不再传图
    /// 图片亮度（文字取色依据）。
    var entryLuminance: Double = 0.5
    @Environment(\.widgetPresetID) private var envPresetID

    /// 真正生效的款式 ID：参数优先。
    private var resolvedPresetID: String {
        presetID.isEmpty ? envPresetID : presetID
    }

    @ViewBuilder
    private var surface: some View {
        // 🔴 2026-12-09 最终版：只有两条路。
        //
        //    玻璃 / 透明两个能力已在 12-08 下线（`WidgetBackground.resolve` 恒返回 `.solid`），
        //    原来那几条分支全是死代码，留着只会增加渲染失败的面。
        //
        //    另一处关键：`Image.resizable().scaledToFill()` **不会自己撑满父级** ——
        //    没有明确 frame 时按固有比例画，在 `containerBackground` 里会缩成一小块，
        //    看起来就是"背景没生效"。必须给 maxWidth/maxHeight 再 clipped。
        // 🔴 判定只用"能不能真的读出一张图"，不再先问 `fileExists`。
        //    实测 provider 里 `fileExists` = true、同一路径在 View 里却 = false，
        //    两个结果互相矛盾；那就不问它了，直接读。
        solidSurface
    }
    private var solidSurface: some View {
        // 🔴 2026-12-10：换成用户选的那套内置背景。
        //    `containerBackground` 闭包不继承 environment，所以款式 ID 走参数
        //    （`presetID` / `resolvedPresetID`），不读 `@Environment`。
        WidgetPresetBackgroundView(style: .current(for: resolvedPresetID))
    }

}

// MARK: - 小组件注册（每个款式一个）

/// 一个款式 = 一个 `Widget` 实例 = 系统小组件库里的一条独立条目。
///
/// 🔴 `kind` 就是 `preset.id`，**发出去之后不能改**（改了等于换组件，
///    老用户桌面上那个实例会变成「无法载入」的空框）。
struct PickupWidget: Widget {
    let preset: WidgetPreset

    /// 🔴 `Widget` 协议要求一个**无参 `init()`**（`WidgetKit` 在注册 / 还原条目时会调它）。
    ///    少了它，`PickupWidget` 直接报「does not conform to protocol 'Widget'」，
    ///    而且错误只会指向 `WidgetBundle` 的 `some Widget`，看不出真凶。
    ///
    ///    这里兜底给第一款（小尺寸「取件码」）—— 真实注册永远走 `init(preset:)`，
    ///    这个初始化器只是为了让类型满足协议。
    init() {
        preset = WidgetPreset.all[0]
    }

    init(preset: WidgetPreset) {
        self.preset = preset
    }

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: preset.id,
                               intent: PickupWidgetIntent.self,
                               provider: PickupTimelineProvider(preset: preset)) { entry in
            // 🔴 2026-11-22 晚（真机对拍后定）：
            //    「透明」必须走 **ShapeStyle 版**的 `.containerBackground(.clear, for: .widget)`，
            //    而不能再包一层「body 返回 Color.clear 的自定义 View」——
            //    后者在 WidgetKit 眼里是"提供了一个背景视图"，只是画出来是透明的，
            //    系统仍会在这层之上补它自己的容器材质，于是桌面看上去还是有一块底。
            //    给 `.clear` 才是"我声明这里没有背景"，壁纸才会真的透出来（iOS 26 起支持）。
            // 🔴 2026-12-08（对照 pookjw/ClearAndBlurredWidgets 源码）：
            //    透明态必须走 **ShapeStyle 版**的 `.containerBackground(.clear, for: .widget)`，
            //    不能包一层 body 返回 Color.clear 的自定义 View ——
            //    后者在 WidgetKit 眼里是"提供了一个背景视图"，系统仍会补容器。
            //    其余背景态照旧交给 `WidgetSurface` 画。
            // 🔴 2026-12-09：**只有一个分支**。
            //    透明 / 液态玻璃已整体删除，`entry.background` 恒为 `.solid`，
            //    原来那条 `.containerBackground(.clear)` 分支永远不会走到。
            // 🔴 2026-12-10 老大给的思路，也是**真正解决问题的那一版**：
            //
            //    之前一直想把图塞进 `containerBackground`（系统背景层）——
            //    那一层由 WidgetKit 接管：它自己裁圆角、自己叠容器材质，
            //    图放进去之后到底被谁盖住、被裁成什么样，都在系统手里，
            //    所以反复出现"图片没生效 / 只剩一小块"。
            //
            //    现在反过来：**图片画在内容层**（ZStack 最底下），
            //    文字、按钮、勾选这些照常叠在上面；`containerBackground`
            //    只声明 `.clear`（= 我没有背景），系统就不会再补一层材质把图压住。
            //    圆角裁剪仍然由系统对整块画布做，所以图不会溢出卡片。
            // 🔴 2026-12-10 第二版：图要画在**不参与布局**的那一层。
            //
            //    上一版写成 `ZStack { 图; 内容 }` —— 图带 maxWidth/maxHeight 撑满，
            //    在 ZStack 里会和内容抢尺寸，整块布局被撑歪（老大截图里卡片里
            //    的行距、留白全乱了）。`.background` 不参与父级尺寸计算，
            //    图铺满、布局纹丝不动。
            //
            //    `containerBackground` 仍然声明 `.clear`：系统就不会再补一层
            //    材质把图压住 —— 图是我们自己在内容层画的。
            PickupWidgetEntryView(entry: entry, preset: preset)
                .background {
                    WidgetSurface(style: entry.background,
                                  presetID: preset.id,
                                  entryImage: entry.backgroundImage,
                                  entryLuminance: entry.backgroundLuminance)
                }
                .containerBackground(for: .widget) { Color.clear }
            // 🔴 2026-12-09：注入点提到 Group 外面，**两个分支一次覆盖**。
            //    之前只在透明分支里写了一次，默认分支（绝大多数用户走这条）
            //    的 `WidgetSurface` 拿不到款式 ID —— 它读到空串就直接当没背景处理。
            .environment(\.widgetPresetID, preset.id)
        }
        .configurationDisplayName(preset.name)
        .description(preset.summary)
        .supportedFamilies(preset.families)
        // 允许用户在桌面「编辑小组件 › 样式」里把背景去掉 —— 只开放权限，
        // 不改变默认观感；不加这行的话系统层面就没这个选项。
        .containerBackgroundRemovable(true)
    }
}


// MARK: - 临时路径诊断（定位完删除）

enum WidgetPathDiagnostics {
    static func dump(presetID: String) {
        let dir = PickupStorage.directory
        var lines: [String] = []
        lines.append("presetID=[\(presetID)] len=\(presetID.count)")
        lines.append("isUsingAppGroup=\(PickupStorage.isUsingAppGroup)")
        lines.append("directory=\(dir.path)")

        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        lines.append("count=\(names.count)")
        for n in names.sorted() where n.contains("widget") || n.contains("records") {
            lines.append("  · \(n)  (\(n.count))")
        }
        let text = lines.joined(separator: "\n")
        let out = dir.appendingPathComponent("widget-path-diag.txt")
        try? text.write(to: out, atomically: true, encoding: .utf8)
    }
}
