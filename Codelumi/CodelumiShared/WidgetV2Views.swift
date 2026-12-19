import WidgetKit
import SwiftUI

// MARK: - 重写版小组件（视图层，App 与 Widget 共用）
//
// 2026-12-09 整套重写的一部分。这里只放**纯视图**：
//   · `WidgetV2Kind`      —— 4 款的定义（名称 / 尺寸 / 背景键）
//   · `WidgetEntryV2`     —— 时间线条目（含 provider 读好的背景图）
//   · `WidgetBackgroundV2` 与 4 个内容视图
//
// 放在 `CodelumiShared/` 的原因：App 内「设置 › 小组件」的预览要用同一套视图渲染，
// 否则预览和桌面长得不一样 —— 用户按预览调的观感，加到桌面又是另一个样子。
// provider 与 Widget 定义留在 widget target（App 里不需要）。

// MARK: - 款式清单（唯一真源）

/// 重写版的 4 款小组件。
///
/// `kind` 是系统识别标识，写死在这里 —— **不要和旧的 `CodelumiCode` 之类混用**，
/// 混用就等于复用旧缓存。
enum WidgetV2Kind: String, CaseIterable {
    /// 待取清单：小 / 中 / 大 / 超大 通用。
    case list = "CodelumiV2List"

    /// 对外名称。
    var title: String { "待取清单" }

    /// 一句话说明。
    var summary: String { "一眼看到所有待取的快递。" }

    /// 支持的尺寸。
    ///
    /// 🔴 iPhone 上的「超大」是 **`systemExtraLargePortrait`**（竖版，iOS 27 才有），
    ///    不是 iPad 那个横版 `systemExtraLarge` —— 写错的话系统图库里
    ///    那一档根本不会出现，长按只能选到小/中/大三种（老大真机截图确认）。
    var families: [WidgetFamily] {
        var result: [WidgetFamily] = [.systemSmall, .systemMedium, .systemLarge]
        // `systemExtraLargePortrait` 是 iOS 27 新增，低版本加了会崩/编译报错
        if #available(iOS 27.0, *) {
            result.append(.systemExtraLargePortrait)
        }
        return result
    }

    /// 背景图的存储键。
    ///
    /// 🔴 2026-12-10 修（"选了图预览和桌面都不变"的真因）：
    ///
    ///    这里原来**恒返回 `"CodelumiCode"`** —— 那是 18 款合并成 4 款之前
    ///    唯一一款的旧 ID。而设置页存图走的是 `WidgetBackgroundStore.setImage(_, for: preset.id)`，
    ///    现在 `preset.id` 是 `"CodelumiV2List"`。
    ///
    ///    于是：用户选的图存在 `widget-background-CodelumiV2List`，
    ///    预览和桌面却都去读 `widget-background-CodelumiCode` —— 读不到，画内置卡。
    ///    UI 上「自定义背景」亮着（那只读 hasImage 布尔），形成"开关开了但没图"。
    ///
    ///    改成自己的 rawValue，每款各存各的。
    var backgroundKey: String { rawValue }

    /// 款式库展示用的尺寸。中尺寸最能代表清单款。
    var displayFamily: WidgetFamily { .systemMedium }
}

// MARK: - Entry

struct WidgetEntryV2: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
    /// 这一款当前选中的**内置背景样式**。
    ///
    /// 🔴 2026-12-11：替掉了原来的 `backgroundImage` + `luminance`。
    ///
    ///    自定义图片下线（2026-12-10）之后这两个值恒为 nil / 0.5，而墨色判定
    ///    一直看 `backgroundImage != nil` —— 于是「深海」「极夜」永远是黑字压深底。
    ///    背景和墨色现在共用一个值：画什么底，就用什么墨，物理上拆不开。
    ///
    ///    由 provider（桌面）/ 预览调用方读好塞进来，不在渲染期读 UserDefaults
    ///    —— 跨进程读默认值不可靠（见本文件头部对 `displayState` 的说明）。
    var background: WidgetPresetBackground = .builtin
    /// 全局透明背景开关。打开时只画内容，壁纸从卡片后面透出来。
    var isTransparent: Bool = false
    /// 这一款组件自己的 Siri AI 风格渐变背景开关。
    var usesSiriAIBackground: Bool = false
    /// 显示内容开关（地址 / 公司 / 驿站 / 完整信息）。
    var displayState = WidgetDisplaySetting.State(address: true, company: false,
                                                  station: true, complete: false)

    /// 取件码的**自定义颜色**（用户在外面「取件码管理」里选了「自定义」才有值）。
    ///
    /// 🔴 2026-12-11 老大：「这个取件码管理要管到小组件，主屏幕那个也一样」——
    ///    推翻了 2026-12-10 那条「桌面保持独立观感、不跟 App 码色走」。
    ///    现在和 App 内同一个口径：选固定色时，桌面 / App 内预览都跟着变；
    ///    没选（跟随品牌色）时仍是各快递公司的品牌色。
    ///
    ///    由 provider（桌面）/ 预览调用方读好塞进来 —— 渲染期不读 UserDefaults。
    var codeColorOverride: Color? = nil
    /// 取件码字号。偏好由 provider / 预览调用方读好塞进来，不在渲染期读 UserDefaults。
    var codeFontSize: CGFloat = WidgetCodeFontSize.standard.pointSize
    /// 勾选后的更新方式。由 provider / 预览调用方读好塞进来，渲染期不读 UserDefaults。
    var toggleBehavior: WidgetToggleBehavior = .nativeAnimation

    /// 当前背景对应的整组墨色。
    private var inkSet: WidgetInkSet {
        if usesSiriAIBackground { return .onRibbon }
        // 真正透明时壁纸直接透出，文字跟随系统深浅色；
        // 其它情况由用户选中的内置背景决定墨色。
        return isTransparent ? .adaptive : background.ink
    }

    /// 主文字颜色。
    var ink: Color { inkSet.primary }

    /// 次要文字颜色。
    var subInk: Color { inkSet.secondary }

    /// 更弱的一层（时间戳）。
    var tertiaryInk: Color { inkSet.tertiary }

    /// 「待取件」右边那个数字的颜色。
    ///
    /// 2026-12-09 老大：纯黑太压抑，换成明亮但不刺眼的天蓝；深底上再提亮一档。
    var numberInk: Color { inkSet.number }

    /// 控件（翻页箭头 / 柜号胶囊 / 勾选后的勾）。
    var controlInk: Color { inkSet.control }

    /// 勾选框的空心描边。
    var ringInk: Color { inkSet.ring }

    /// 品牌色按当前背景调整（深底提亮）。
    func brandInk(_ color: Color) -> Color {
        color.lightened(inkSet.brandLighten)
    }
}

// MARK: - 背景

/// 小组件背景。整个重写版只有这一处画背景。
struct WidgetBackgroundV2: View {
    /// 画哪一套样式。
    ///
    /// 🔴 2026-12-11：改成**值传递**，不再由这里自己去读
    ///    `WidgetPresetBackground.current(for: presetID)`。
    ///
    ///    上一版是「视图自己按 presetID 读存储」，而桌面那条链
    ///    （`WidgetsV2.swift` 的 `containerBackground`）根本没把 presetID 传进来 ——
    ///    它拿到的是默认的空串，于是永远读 `codelumi.widget.background.`（空键），
    ///    恒等于 `.builtin`。用户换了背景，**桌面上一点变化都没有**。
    ///
    ///    换成值传递后，「读存储」只发生在一处（provider / 预览调用方），
    ///    画背景的人拿到的就是那个值 —— 少一次间接，就少一次"键对不上"。
    var style: WidgetPresetBackground = .builtin
    /// 是否使用真正的透明背景（由「小组件 › 透明背景」开关控制）。
    var isTransparent: Bool = false
    var usesSiriAIBackground: Bool = false

    var body: some View {
        base
    }

    @ViewBuilder
    private var base: some View {
        if usesSiriAIBackground {
            // 支持真正透明时，上深下透，壁纸从下方透出来；
            // 不支持或用户没开透明时，走同一套渐变的不透明版本。
            WidgetPresetBackgroundView(style: .ribbon, isTransparent: isTransparent)
        } else if isTransparent {
            Color.clear
        } else {
            // 只画这一层：样式换了整层重建，星点 / 沙丘这类用 GeometryReader 的
            // 绘制才不会沿用上一套的排版。
            WidgetPresetBackgroundView(style: style, isTransparent: false)
                .id(style.rawValue)
        }
    }
}

// MARK: - 待取清单

struct ListViewV2: View {
    var entry: WidgetEntryV2
    /// App 内预览用：那边没有 `widgetFamily`，必须显式指定。
    var familyOverride: WidgetFamily? = nil
    /// 翻页游标的键（= 款式 kind）。每款独立，互不干扰。
    var pagingKey: String = ""

    @Environment(\.widgetFamily) private var envFamily
    private var family: WidgetFamily { familyOverride ?? envFamily }

    private var isSmall: Bool { family == .systemSmall }

    /// 竖版超大（iPhone 的「超大」）。
    private var isExtraLarge: Bool {
        if #available(iOS 27.0, *) { return family == .systemExtraLargePortrait }
        return false
    }

    /// 取件码字号。四个尺寸共用配置页里的同一档偏好（13 / 14 / 15pt）。
    private var codeFontSize: CGFloat { entry.codeFontSize }

    /// 地址行（公司 · 驿站 · 地址）字号。**统一 11pt**。
    private var addressFontSize: CGFloat { 11 }

    /// 一页几条。老大 2026-12-09 定：**中尺寸固定 3 条**。
    /// 小尺寸放不下 3 条（高度只有 158），降到 2 条。
    /// 一页几条。
    ///
    /// | 尺寸 | 条数 | 依据 |
    /// |---|---|---|
    /// | 小 | 3 | 只画码+柜号，3 条最稳（4 条要压 header，会崩） |
    /// | 中 | 3 | 老大 2026-12-09 定 |
    /// | 大 | 8 | 老大 2026-12-09 定（原来 6，下方还空着一截） |
    /// | 超大 | 12 | 竖版 690pt 高，老大 2026-12-10 定为 12 条上限 |
    ///
    /// 大尺寸预算：可用高约 357pt，header 32 + 8×39 = 344，刚好放下。
    private var pageSize: Int {
        switch family {
        case .systemSmall: return 3
        case .systemMedium: return 3
        case .systemLarge: return 8
        case .systemExtraLargePortrait: return 12
        default: return 12
        }
    }

    /// 每行固定高度。
    ///
    /// 🔴 2026-12-10 老大：**条数变化时行位置不能动**。
    ///    之前行高由内容撑（码行 + 地址行 + 各自行高），地址长短、
    ///    有没有柜号标签都会让某一行高一点矮一点，条数一变整个列表就上下漂。
    ///    现在锁死行高，第 N 条永远落在同一个位置。
    private var rowHeight: CGFloat {
        switch family {
        case .systemSmall: return 34
        case .systemMedium: return 30
        case .systemLarge: return 34
        // 超大竖版 690pt 高，可用约 658：12×38 + 11×5 + header 24 = 535，留 123 余量
        case .systemExtraLargePortrait: return 38
        default: return 34
        }
    }

    /// 列表区域固定高度：与一页固定槽位完全一致。
    /// 空态使用同一高度，避免全部勾选后列表分支切换引起根 VStack 高度变化，
    /// 从而把顶部标题、数量和分割线带着上下移动。
    private var listAreaHeight: CGFloat {
        let spacing: CGFloat = isSmall ? 3 : 5
        return CGFloat(pageSize) * rowHeight + CGFloat(max(0, pageSize - 1)) * spacing
    }

    /// 一条待取都没有 —— 与待取页同一个说法（老大 2026-12-12：
    /// 「没有待取件时，在原本显示取件码的区域显示一下待取页面中的暂无待取件」）。
    private var isEmpty: Bool { entry.snapshot.items.isEmpty }

    private var total: Int { entry.snapshot.items.count }
    private var pageCount: Int { max(1, (total + pageSize - 1) / pageSize) }

    /// 顶部固定高度。
    ///
    /// 🔴 2026-12-10 老大：**条数变化时位置不能动**。
    ///    之前 header 高度由内容撑：一页放不下时有翻页胶囊（约 20pt 高），
    ///    只有一页时没有 —— 两种情况下 header 差 4~6pt，下面整个列表就跟着位移。
    ///    锁死高度后，有没有翻页按钮都不影响下面的行。
    /// 顶部高度。
    ///
    /// 🔴 小尺寸不能压到 18pt：那里要放「待取件」11.5pt 标签 + 18pt 数字 +
    ///    翻页胶囊，塞不下就被裁光（真机截图：header 整个不见了，只剩列表）。
    ///    24pt 是能完整容纳这一行的最小值。
    private var headerHeight: CGFloat { 24 }



    /// 当前页。游标存在 App Group，翻页不唤醒主 App 也能持久。
    private var page: Int {
        guard !pagingKey.isEmpty else { return 0 }
        return min(WidgetPaging.page(family: pagingKey), pageCount - 1)
    }

    private var pageItems: [PickupRecord] {
        Array(entry.snapshot.items.dropFirst(page * pageSize).prefix(pageSize))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: isSmall ? 3 : 4) {
            header

            // 标题与列表之间的分隔线 —— 让「待取件 N」这一行独立成头部，
            // 不与下面第一条挤在一起。
            Rectangle()
                .fill(entry.subInk.opacity(0.18))
                .frame(height: 0.5)

            // 🔴 固定槽位（2026-12-10 老大）：一页永远占 `pageSize` 个位置，
            //    没有记录就留空。少一条时底部空一格，**上面的行一格都不动**。
            //    这比"行高固定 + Spacer 吃掉剩余空间"更直接 —— 后者在内容不足时
            //    仍可能被外层按比例分配，槽位占位则是绝对固定的。
            if isEmpty {
                emptyState
            } else {
                VStack(alignment: .leading, spacing: isSmall ? 3 : 5) {
                    // 行必须按记录 ID 保持身份：这样删除一条时，下面的记录才会
                    // 在同一个页面里向上顺移，下一页的第一条从底部补进当前页；
                    // 若用固定下标槽位，系统只看到“整格内容被换掉”，没有行位移动画。
                    ForEach(pageItems, id: \.id) { record in
                        row(record)
                            .transition(.asymmetric(
                                insertion: .move(edge: .bottom).combined(with: .opacity),
                                removal: .opacity
                            ))
                    }
                    // 不足一页时保留空槽，维持固定三行高度且上方行位不漂移。
                    ForEach(0..<max(0, pageSize - pageItems.count), id: \.self) { _ in
                        Color.clear.frame(height: rowHeight)
                    }
                }
                .animation(.easeInOut(duration: 0.28), value: pageItems.map(\.id))
            }
        }
        // 🔴 必须显式撑满：`VStack` 本身不给子视图宽度约束，里面的 `Spacer`
        //    没有可争的空间就会塌，整个内容按"最宽那一行"的固有宽度收在左上角
        //    （缩略图里看到的就是左上角一小块、右边一大片白）。
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: 空态

    /// 没有待取时，取件码区域换成这句话 —— 版式对齐待取页的空态（图标 + 标题 + 一行说明），
    /// 颜色全部取当前背景推导出的墨色，八套背景上都能看清。
    /// 小尺寸只放图标和标题：那里连副文案的余地都没有（158pt 画布）。
    private var emptyState: some View {
        VStack(spacing: isSmall ? 5 : 7) {
            ZStack {
                Circle()
                    .fill(entry.controlInk.opacity(0.15))
                    .frame(width: isSmall ? 30 : 40, height: isSmall ? 30 : 40)
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: isSmall ? 16 : 21, weight: .semibold))
                    .foregroundStyle(entry.controlInk)
            }

            Text("暂无待取件")
                .font(.system(size: isSmall ? 12 : 13, weight: .semibold))
                .foregroundStyle(entry.ink)

            if !isSmall {
                Text(entry.snapshot.pickedTodayCount > 0
                     ? "今天已取 \(entry.snapshot.pickedTodayCount) 件"
                     : "收到取件短信后会自动出现在这里")
                    .font(.system(size: 10.5))
                    .foregroundStyle(entry.subInk)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: listAreaHeight, alignment: .center)
    }

    // MARK: 顶部（固定）

    /// 顶部一行：左边「待取件 N」常驻，右边翻页控件（只有一页时不显示）。
    private var header: some View {
        HStack(alignment: .center, spacing: 4) {
            Text("待取件")
                // 2026-12-14 老大：字号放大 1/3（11.5 → 15.5）。
                .font(.system(size: 15.5, weight: .medium))
                // 2026-12-14 老大：与数量颜色互换。
                .foregroundStyle(entry.numberInk)
                .fixedSize()

            Text("\(entry.snapshot.pendingTotal)")
                // 2026-12-14 老大：待取件后面的数量放大 1/3（18 → 24）。
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .monospacedDigit()
                // 数量跟随当前背景的墨色：默认背景跟随系统深浅色，
                // 固定浅色背景用深墨、深海/极夜用白墨，避免写死 #333 在深底上看不清。
                .foregroundStyle(entry.ink)
                // 数量变化时使用数字滚动过渡：减少时向下滚、增加时向上滚。
                // `numericText(value:)` 会按新旧数值自动决定方向，四个尺寸共用这一处。
                .contentTransition(.numericText(value: Double(entry.snapshot.pendingTotal)))
                .fixedSize()

            Spacer(minLength: 2)

            if pageCount > 1 {
                pager
            }
        }
        .frame(height: headerHeight)
        // 🔴 空间不足时，`VStack` 会优先压扁可压缩的 Text —— header 里的
        //    「待取件 N」和翻页就是被这么压没的（真机截图：超大尺寸顶部整行消失）。
        //    给它最高优先级，宁可挤下面的行，也不能让标题消失。
        .layoutPriority(1)
    }

    private var pager: some View {
        HStack(spacing: 0) {
            pageButton("chevron.up", delta: -1, label: "上一页")

            Text("\(page + 1)/\(pageCount)")
                .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(entry.subInk)
                .padding(.horizontal, 1)
                .fixedSize()

            pageButton("chevron.down", delta: 1, label: "下一页")
        }
        .padding(.horizontal, 2)
        .padding(.vertical, 1)
        .background(entry.subInk.opacity(0.12), in: .capsule)
    }

    private func pageButton(_ symbol: String, delta: Int, label: String) -> some View {
        Button(intent: WidgetPageIntent(familyKey: pagingKey, delta: delta)) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(entry.subInk)
                // 视觉 9pt，命中面积 18×16 —— 小组件上手指精度差，视觉不变但好按。
                .frame(width: 18, height: 16)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: 行

    /// 一行。
    ///
    /// 🔴 2026-12-10 老大：小尺寸**不画地址、不画时间**，码过长直接尾部省略。
    ///
    ///    小尺寸可用宽只有约 123pt，而「圆圈 17 + 码 50 + 柜号 35 + 时间 62」
    ///    加起来 164pt —— 挤爆的结果是取件码整个被压没了（真机截图确认）。
    ///    本来小尺寸也塞不下地址和时分，砍掉反而干净。
    private func row(_ record: PickupRecord) -> some View {
        return HStack(alignment: .center, spacing: 10) {
            checkCircle(record)

                // 🔴 2026-12-13 老大：**小尺寸与大中超大用同一套行样式**。
                //    现在四个尺寸共用：码使用配置的取件码字号 bold rounded + 柜号胶囊 + 副行 11pt，
                //    差异只剩「宽度不够时省略」和「小尺寸不画时间」。
                VStack(alignment: .leading, spacing: 2) {
                    // 日期时间与取件码同处首行、底部对齐；这样副行（地址）
                    // 能占满整段宽度，长地址能多显示字。
                    HStack(alignment: .lastTextBaseline, spacing: 5) {
                        Text(record.code)
                            // 🔴 2026-12-10 老大：取件码加粗（semibold → bold）。
                            //    桌面上一眼要扫出码，比旁边的公司名、地址都该更重。
                            .font(.system(size: codeFontSize, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(codeInk(record))
                            .lineLimit(1)
                            .truncationMode(.middle)

                        if let locker = record.locker, !locker.isEmpty {
                            Text(locker)
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(entry.controlInk)
                                .lineLimit(1)
                                .fixedSize()
                                .padding(.horizontal, 4)
                                .padding(.vertical, 0.5)
                                .background(entry.controlInk.opacity(0.13), in: .capsule)
                        }

                        Spacer(minLength: 4)

                        // 时间只在中/大/超大显示：小尺寸可用宽只有约 123pt，
                        // 一行 `MM/dd HH:mm` 要 62pt，塞进去会把取件码压没。
                        if !isSmall {
                            Text(Self.addedFormatter.string(from: record.receivedAt))
                                .font(.system(size: 9.5, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(entry.tertiaryInk)
                                .fixedSize()
                        }
                    }

                    let detail = subtitle(record)
                    if !detail.isEmpty {
                        Text(detail)
                            .font(.system(size: addressFontSize))
                            .foregroundStyle(entry.subInk)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: rowHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 勾选框 —— 用系统 `Toggle(intent:)`，拿到和「提醒事项」同款反馈：
    ///
    /// 1. 点下去系统**先做乐观切换**：圆圈立刻变蓝、勾亮出来（Toggle 自带动画）；
    /// 2. 同时后台跑 `TogglePickupIntent`（写库 + 记日志）；
    /// 3. Intent 等约 1.1 秒再 `reloadAllTimelines()`，这一条才真正移除、
    ///    顶部数字跟着减 1。
    ///
    /// 之前的 `Button(intent:)` 没有乐观态：点完得等系统重载时间线才变化，
    /// 看起来像"没反应"。Toggle 的自带动画是第三方能拿到的最接近系统列表的反馈。
    @ViewBuilder
    private func checkCircle(_ record: PickupRecord) -> some View {
        let done = entry.snapshot.fadingIDs.contains(record.id)

        // 2026-12-14 老大：对齐提醒事项勾选圈大小，四个尺寸统一 22pt。
        let size: CGFloat = 22
        let ring = Color(red: 0xC5 / 255.0, green: 0xC4 / 255.0, blue: 0xC5 / 255.0)
        let blue = Color(red: 0x53 / 255.0, green: 0xAB / 255.0, blue: 0xF1 / 255.0)
        Group {
            switch entry.toggleBehavior {
            case .immediate:
                Toggle(isOn: done,
                       intent: TogglePickupImmediateIntent(recordID: record.id.uuidString)) {
                    checkCircleLabel(size)
                }
            case .nativeAnimation:
                Toggle(isOn: done,
                       intent: TogglePickupIntent(recordID: record.id.uuidString)) {
                    checkCircleLabel(size)
                }
            case .syncLiveActivity:
                Toggle(isOn: done,
                       intent: TogglePickupSyncIntent(recordID: record.id.uuidString)) {
                    checkCircleLabel(size)
                }
            }
        }
        .toggleStyle(.button)
        .buttonBorderShape(.circle)
        .controlSize(.mini)
        .tint(blue)
        // 降低系统灰底填充的不透明度（描边在 overlay 里，不受影响）
        .opacity(0.55)
        // 只在系统胶囊外加一圈 #C5C4C5 描边；蓝色高亮完全由系统给
        .overlay {
            Circle()
                .strokeBorder(ring, lineWidth: 1.5)
                .allowsHitTesting(false)
        }
        .contentShape(.rect)
        .accessibilityLabel(done ? "已取件" : "标记为已取")
    }

    /// 不画任何圈：空白占位只用来给系统胶囊定尺寸。
    private func checkCircleLabel(_ size: CGFloat) -> some View {
        Color.clear
            .frame(width: size, height: size)
            // 抵消系统 `.button` 样式的内边距；-8 比 -10 让灰底圆整体大一点
            .padding(-8)
            .contentShape(.rect)
    }

    /// 加入时间格式：`MM/dd HH:mm`（老大 2026-12-09 定）。
    private static let addedFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "MM/dd HH:mm"
        return f
    }()

    /// 取件码的颜色。
    ///
    /// 🔴 2026-12-10 老大：**和 App 待取卡上的取件码同一套品牌色**
    ///    （圆通紫、申通橙、顺丰红…）。桌面和 App 里看到的是同一个码，
    ///    颜色不一致会让人以为是两套数据。
    ///
    /// 🔴 2026-12-11：品牌色在**深底**上要向白提亮一档（`brandInk`）。
    ///    圆通紫 / 菜鸟蓝这类在原色下压在深蓝黑底上几乎看不见 ——
    ///    但也不能一律换成白字，那样就丢掉了「按快递公司分色」这件事。
    ///    提亮比例写在 `WidgetInkSet.brandLighten`，浅底是 0（原色不动）。
    private func codeInk(_ record: PickupRecord) -> Color {
        // 2026-12-19 开发者：打开「使用 Siri AI 风格背景」后，待取清单里
        // 所有文字（包括取件码）统一纯白，忽略品牌色和取件码管理的固定色。
        // 关闭 Siri 背景后，继续按原口径取色：
        // 固定色（取件码管理）优先，否则使用快递公司品牌色。
        if entry.usesSiriAIBackground { return .white }

        // 🔴 2026-12-10 老大：小组件的码色按快递公司品牌色（圆通紫、申通橙、顺丰红…），
        //    和 App 待取卡同一套。
        // 🔴 2026-12-11 老大：**用户选了自定义颜色就跟用户走**（含桌面小组件），
        //    没选才回到品牌色。深底上的提亮对自定义色同样适用 ——
        //    否则挑了个深蓝，压在深海 / 极夜上等于没写。
        let brand = entry.codeColorOverride
            ?? CourierBrand.color(for: record.namingResolved.primary.L)
        return entry.brandInk(brand)
    }

    /// 第二行内容，按「显示内容」四个开关拼。
    ///
    /// 顺序固定「公司 · 驿站 · 地址」——和 App 待取卡的读法一致：
    /// 先知道是谁发的，再知道放在哪，最后才是详细位置。
    /// `complete`（完整信息）是总开关，开了就当三项全开。
    private func subtitle(_ record: PickupRecord) -> String {
        let state = entry.displayState
        let naming = record.namingResolved
        var parts: [String] = []

        if state.complete || state.company {
            let name = naming.primary.L
            if !name.isEmpty { parts.append(name) }
        }
        if state.complete || state.station {
            if let station = naming.secondary {
                let name = station.L
                if !name.isEmpty { parts.append(name) }
            }
        }
        if state.complete || state.address {
            let address = record.displayAddress
            if !address.isEmpty { parts.append(address) }
        }

        // 全关 = 只显示取件码。返回空串，`row` 里就不画第二行了 ——
        // 不要拿取件码顶上去，那会让同一行里出现两次码。
        // 🔴 2026-12-10 老大：分隔符用竖线 `|`，比中点 `·` 更醒目，
        //    在 11pt 小字上也能把「公司 / 驿站 / 地址」三段落分清。
        return parts.joined(separator: " | ")
    }
}



// MARK: - 取件码




// MARK: - 今日进度




// MARK: - 最久未取





// MARK: - App 内预览（设置 › 小组件）

/// 设置页与款式库里的预览，用**和桌面完全同一套视图**渲染。
///
/// 之前预览走 `WidgetCanvas` + 旧的 `WidgetLayoutContent`，桌面走 `PickupWidgetEntryView`，
/// 两套代码画同一个东西 —— 用户按预览调好的观感，加到桌面又是另一个样子。
/// 现在只有一套。
/// 小组件尺寸门禁：小 / 中免费，大 / 超大要 Pro（2026-12-14 老大口径）。
///
/// 放在共享层而不是小组件 target：**配置页预览与桌面真实渲染必须同一套判断**，
/// 否则又会出现"预览被锁、桌面上照样能用"的分裂。
/// `.supportedFamilies` 是静态的，系统不允许按权益裁剪尺寸，所以门禁只能落在内容渲染上。
struct ProFamilyGateV2<Content: View>: View {
    let family: WidgetFamily
    @ViewBuilder var content: () -> Content

    var body: some View {
        if WidgetPageSize.isFreeFamily(family) || EntitlementSnapshot.licensedPro {
            content()
        } else {
            ProLockedCardV2()
        }
    }
}

/// 未解锁的大尺寸卡面：不画任何取件码 —— 免费版不该在桌面上看到完整清单。
struct ProLockedCardV2: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "lock.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(Color.accentColor)

            Text("大尺寸需 Codelumi Pro")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)

            Text("在 App › 设置 › 小组件里解锁")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(12)
    }
}

struct WidgetV2Preview: View {
    let kind: WidgetV2Kind
    let snapshot: WidgetSnapshot
    /// 预览按哪个尺寸排版。
    var family: WidgetFamily = .systemMedium
    /// 显示内容开关 —— 配置页把它的 `@State` 传进来，开关一动预览立刻跟着变。
    /// 不传时读当前全局设置（主屏预览之外的地方用）。
    var displayState = WidgetDisplaySetting.state
    /// 预览的圆角（配置页传入当前机型的圆角，主屏由系统裁，不用这个）。
    var cornerRadius: CGFloat = 24
    /// 画布的**实际尺寸**（158×158 / 338×158 / …）。
    ///
    /// 🔴 必须显式给：SwiftUI 会按内容自己撑开，不给尺寸就会变成"内容多高卡片多高"，
    ///    缩略图比原件高一截、下面空一大片（改这版时截图确认过）。
    var canvasSize: CGSize = CGSize(width: 338, height: 158)
    /// 外部观察者推来的重绘令牌：收到「背景样式变了」就 +1。
    var revision: Int = 0
    /// 指定画哪套背景；nil = 现读存储（单帧预览、不需要观察者的地方）。
    ///
    /// 传值而不是一律现读，是为了让"这一个预览用哪套背景"变得可见、可测 ——
    /// 之前的问题是同一份设置在三个地方各读一次，其中一处读错了键。
    var background: WidgetPresetBackground? = nil
    /// 取件码的自定义颜色；nil = 跟随品牌色（与桌面 provider 同一套判定）。
    var codeColorOverride: Color? = nil
    /// 为 nil 时读这一款组件自己的背景开关；调用方也可以显式传值。
    var backgroundOptions: WidgetBackgroundSetting.Options? = nil

    private var style: WidgetPresetBackground {
        background ?? WidgetPresetBackground.current(for: kind.rawValue)
    }

    private var options: WidgetBackgroundSetting.Options {
        backgroundOptions ?? WidgetBackgroundSetting.options(for: kind.rawValue)
    }

    private var transparent: Bool {
        options.usesTrueTransparency && WidgetBackgroundSetting.isTrueTransparencySupported
    }

    private var entry: WidgetEntryV2 {
        WidgetEntryV2(date: .now,
                      snapshot: snapshot,
                      background: style,
                      isTransparent: transparent,
                      usesSiriAIBackground: options.usesSiriAIBackground,
                      displayState: displayState,
                      codeColorOverride: codeColorOverride,
                      codeFontSize: WidgetCodeFontSize.current.pointSize,
                      toggleBehavior: WidgetToggleBehavior.current)
    }

    var body: some View {
        ZStack {
            WidgetBackgroundV2(style: style,
                               isTransparent: transparent,
                               usesSiriAIBackground: options.usesSiriAIBackground)
            // 预览与桌面同口径：未解锁时大/超大也显示同一块「需 Pro」卡
            ProFamilyGateV2(family: family) {
                ListViewV2(entry: entry, familyOverride: family, pagingKey: kind.rawValue)
            }
            // 预览自己给内边距：主屏由系统 content margins 给（也是 16pt），
            // 预览没有那层，得自己补，否则内容贴边。
            .padding(16)
            .shadow(color: options.usesSiriAIBackground ? Color.black.opacity(0.55) : .clear,
                    radius: options.usesSiriAIBackground ? 1.5 : 0,
                    x: 0,
                    y: options.usesSiriAIBackground ? 1 : 0)
        }
        // 按真实尺寸渲染，外层再整体缩放 —— 与 `WidgetPresetThumbnail` 的算法配套。
        .frame(width: canvasSize.width, height: canvasSize.height)
        // 圆角跟随机型（`WidgetCanvasMetrics.cornerRadius` 已按屏宽缩放）。
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        // 🔴 样式 + 令牌一起进 `id`：换背景时整块重建。
        //    没有观察者时 `id` 不会被求值（交接文档 §7.1 那条），
        //    所以调用方必须传 `revision`，见 `WidgetPresetPreview`。
        .id("\(style.rawValue)-\(revision)")
    }
}
