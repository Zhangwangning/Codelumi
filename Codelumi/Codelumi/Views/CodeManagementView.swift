import SwiftUI
import WidgetKit

// MARK: ============================================================================
// 取件码管理（设置 › 桌面小组件下面那一行）
//
// 2026-11-16 开发者：「在设置页面中的桌面小组件的下面增加一个取件码管理，其二级页面中
//    可以设置取件码卡片中取件码的颜色……也可以设置一条取件码的透明度保持一个就行的，
//    还有一张卡片多个取件码的设置」。
//
// 四项设置，**全端统一**（待取 / 已取 / 详情 / 桌面小组件 / 灵动岛 / 分享卡）：
//   ① 取件码颜色：七档色板，默认「跟随品牌色」＝升级前观感；
//   ② 整码透明度：整条取件码只用一个透明度，不再前后段不一致；
//   ③ 末四位强调：保留原习惯（默认开），关掉后整串一个色一个透明度；
//      开的时候另有一档「前段透明度」可调；
//   ④ 一张卡片多个取件码：同一条短信拆出的多个码回到一张卡上，关掉立刻拆回一码一卡。
//
// 🔴 ④ 只改**显示层**：数据仍是一码一 `PickupRecord`（见 `PickupRecordGrouping`），
//    因此切换开关立即对全部历史生效，且不碰件数、去重、勾选、iCloud 同步。
//
// ⚠️ 所有值落在 App Group `UserDefaults`（`CodeAppearanceSettings`），
//    改完统一 `notifyChange()` 重画桌面时间线，再 `refreshRendering()` 重画实时活动 ——
//    ActivityKit 的活动不归 WidgetCenter 管，少这一步灵动岛要等下一条快递才变。
//
// 🔴 2026-11-20 开发者：「开关开着，为啥上面的预览是一个颜色……开关点击后预览要及时响应，
//    再把这个页面的布局优化一下，提示文字能少则少」。
//    根因有两层，都改在这里：
//      ① 预览原先读的是**存储里的** `CodeAppearanceStyle.current`。SwiftUI 先按新的
//         `@State` 重画一次，`onChange` 才把值写进 UserDefaults —— 于是预览永远慢一拍，
//         拨开关看到的还是上一档样式。现在预览直接用 `@State` 拼一份 `style` 传进去，
//         开关 / 色板 / 滑杆一动就同步重画。
//      ② 预览原来拿 `AppTheme.accent` 冒充品牌色，和真机上圆通的紫对不上。
//         现在走 `CourierBrand.color(for:)` + `CourierLogo`，与列表卡片同源。
//    文案按「非必要不提示」收口：只剩分组标题和行标题，说明一律删掉。
// ============================================================================

struct CodeManagementView: View {
    /// 图标/主色一改就重画（老大 2026-12-11 深夜：换完图标不能等退出重进）
    @ObservedObject private var iconRevision = IconRevision.shared
    @State private var colorRaw = CodeAppearanceSettings.colorRaw
    /// 自定义色值（`RRGGBB`）也是**视图状态**。
    ///
    /// 🔴 2026-12-11 老大：「我选了红色，取件码并没有实时更新」。
    ///    调色盘原来只写存储，预览读的是存储 —— 存储变了但没有任何 `@State` 变，
    ///    SwiftUI 不重算 body，预览就停在旧色。现在挑中的色值先进状态、预览立刻重画，
    ///    落盘与刷小组件走 0.25s 防抖（拖光谱时不会每一帧都 reload 一次时间线）。
    @State private var customHex = CodeAppearanceSettings.customHex
    @State private var opacity = CodeAppearanceSettings.opacity
    @State private var headOpacity = CodeAppearanceSettings.headOpacity
    @State private var emphasis = CodeAppearanceSettings.emphasisEnabled
    @State private var groupMultiple = CodeAppearanceSettings.groupsMultipleCodes

    /// 自定义颜色的防抖落盘任务（见 `scheduleCustomHexPersist`）。
    @State private var hexPersistTask: Task<Void, Never>?

    // 重复件判断（Pro 功能）
    @State private var dedupeCourier = CodeAppearanceSettings.dedupeCourier
    @State private var dedupePlatform = CodeAppearanceSettings.dedupePlatform
    @State private var dedupeLocker = CodeAppearanceSettings.dedupeLocker
    @State private var dedupeStation = CodeAppearanceSettings.dedupeStation
    @State private var dedupeAddress = CodeAppearanceSettings.dedupeAddress
    @State private var isPro = EntitlementSnapshot.licensedPro
    @State private var showPaywall = false

    private var choice: CodeColorChoice {
        CodeColorChoice(rawValue: colorRaw) ?? .brand
    }

    /// 预览专用样式：来源是视图状态，不是存储 —— 这样开关一动预览立刻跟上。
    private var previewStyle: CodeAppearanceStyle {
        CodeAppearanceStyle(choice: choice,
                            opacity: opacity,
                            headOpacity: headOpacity,
                            emphasisEnabled: emphasis,
                            customHex: customHex)
    }

    private var brandColor: Color {
        CourierBrand.color(for: Self.previewCompany)
    }

    /// 预览里取件码的实际颜色。
    ///
    /// 选了「自定义」就用挑中的色（跟着调色盘一帧一帧变）；否则用品牌色。
    /// 直接写 `choice.color` 会绕开视图状态、又回到读存储那条老路。
    private var previewCodeColor: Color {
        choice == .custom ? Color(hexString: customHex) : brandColor
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                previewSection
                colorSection
                styleSection
                groupingSection
                dedupeSection
            }
            .padding(.horizontal, AppTheme.hInset)
            .padding(.top, 8)
            .padding(.bottom, 60)
        }
        .background(AppTheme.pageBackground)        .navigationTitle("取件码管理")
        .cloaksTabBar()
        .navigationBarTitleDisplayMode(.inline)
        // 防抖没到点就离开页面时，把最后挑的颜色补写一次。
        .onDisappear { flushCustomHex() }
        // 未订阅时点任一判重开关 → 弹 Pro 页
        .sheet(isPresented: $showPaywall, onDismiss: {
            isPro = EntitlementSnapshot.licensedPro
        }) {
            FullVersionView()
        }
    }

    // MARK: 实时预览

    /// 用**真实的** `PickupCodeEmphasis.text` 渲染，所见即九个渲染面所取。
    private var previewSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "效果预览")
            previewCard
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var previewCodes: [String] {
        groupMultiple ? ["8-4-3019", "8-4-3020"] : ["8-4-3019"]
    }

    private var previewCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(Self.previewCompany.L)
                    .font(AppTheme.TypeScale.rowTitle.weight(.semibold))
                Text("|")
                    .font(AppTheme.TypeScale.rowSubtitle)
                    .foregroundStyle(Color.secondary.opacity(0.45))
                Text("菜鸟驿站")
                    .font(AppTheme.TypeScale.rowSubtitle)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 6)
                Text("今天 14:32")
                    .font(AppTheme.TypeScale.note)
                    .foregroundStyle(.tertiary)
            }

            Text("幸福里小区 3 号楼东侧门店")
                .font(AppTheme.TypeScale.note)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.top, 4)

            DashedDivider()
                .padding(.top, 8)

            HStack(alignment: .center, spacing: 8) {
                CourierLogo(company: Self.previewCompany, size: 26)

                VStack(alignment: .leading, spacing: previewCodes.count > 1 ? 1 : 0) {
                    ForEach(previewCodes, id: \.self) { code in
                        PickupCodeEmphasis.text(code,
                                                tint: previewCodeColor,
                                                style: previewStyle)
                            .font(.system(size: previewCodes.count > 1 ? 24 : 30,
                                          weight: .bold, design: .rounded))
                            .monospaced()
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                }

                Spacer(minLength: 6)

                Image(systemName: "circle")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(Color.secondary.opacity(0.45))
                    .frame(width: 44, height: 44)
            }
            .padding(.top, 7)
        }
        .padding(.horizontal, AppTheme.cardPadding)
        .padding(.vertical, 12)
        .cardSurface(tint: brandColor)
        .frame(maxWidth: 360)
    }

    private static let previewCompany = "圆通速递"

    // MARK: 颜色

    private var colorSection: some View {
        SettingsGroup(title: "取件码颜色") {
            VStack(spacing: 0) {
                // 默认 = 按快递公司图标取色；自定义 = 用户用系统调色盘挑一个
                Picker("", selection: Binding(
                    get: { choice },
                    set: { newValue in
                        CodeAppearanceSettings.setColorRaw(newValue.rawValue)
                        colorRaw = newValue.rawValue
                        refreshLiveActivity()
                    }
                )) {
                    ForEach(CodeColorChoice.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)

                if choice == .custom {
                    Divider().padding(.leading, 14)

                    HStack(spacing: 12) {
                        Text("号码颜色")
                            .font(AppTheme.TypeScale.rowTitle)
                            .foregroundStyle(.primary)

                        Spacer(minLength: 8)

                        ColorPicker("", selection: Binding(
                            get: { Color(hexString: customHex) },
                            set: { newColor in
                                // ① 先进视图状态：预览本帧就重画；
                                // ② 再防抖落盘 + 刷小组件 / 实时活动。
                                customHex = newColor.hexString
                                scheduleCustomHexPersist(customHex)
                            }
                        ), supportsOpacity: false)
                        .labelsHidden()
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 52)
                }
            }
        }
    }

    // MARK: 显示方式

    private var styleSection: some View {
        SettingsGroup(title: "显示方式") {
            SettingsPlainRow(title: "整码透明度") {
                // 原生 `Menu`：对号、液态玻璃、从按钮位置长出来的形变与回弹都由系统给
                Menu {
                    Picker("", selection: Binding(
                        get: { opacity },
                        set: { picked in
                            CodeAppearanceSettings.setOpacity(picked)
                            opacity = picked
                            refreshLiveActivity()
                        }
                    )) {
                        ForEach(CodeAppearanceSettings.opacityOptions, id: \.self) { option in
                            Text(Self.percent(option)).tag(option)
                        }
                    }
                } label: {
                    SettingsValueLabel(text: Self.percent(opacity))
                }
            }

            SettingsDivider(style: .plain)

            SettingsPlainRow(title: "末四位强调") {
                Toggle("", isOn: $emphasis)
                    .labelsHidden()
                    .tint(AppTheme.accent)
                    .onChange(of: emphasis) { _, newValue in
                        CodeAppearanceSettings.setEmphasisEnabled(newValue)
                        refreshLiveActivity()
                    }
            }

            if emphasis {
                SettingsDivider(style: .plain)

                SettingsPlainRow(title: "前段透明度") {
                    Menu {
                        Picker("", selection: Binding(
                            get: { headOpacity },
                            set: { picked in
                                CodeAppearanceSettings.setHeadOpacity(picked)
                                headOpacity = picked
                                refreshLiveActivity()
                            }
                        )) {
                            ForEach(CodeAppearanceSettings.headOpacityOptions, id: \.self) { option in
                                Text(Self.percent(option)).tag(option)
                            }
                        }
                    } label: {
                        SettingsValueLabel(text: Self.percent(headOpacity))
                    }
                }
            }
        }
    }

    // MARK: 卡片

    private var groupingSection: some View {
        SettingsGroup(title: "卡片") {
            SettingsPlainRow(title: "一张卡片多个取件码") {
                Toggle("", isOn: $groupMultiple)
                    .labelsHidden()
                    .tint(AppTheme.accent)
                    .onChange(of: groupMultiple) { _, newValue in
                        CodeAppearanceSettings.setGroupsMultipleCodes(newValue)
                        refreshLiveActivity()
                    }
            }
        }
    }

    // MARK: 工具

    /// 自绘选单（不用系统 `Menu`：它会把值染成蓝色，破坏「灰字 + chevron」口径）。
    private static func percent(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }

    /// `WidgetCenter` 的重画已在各 setter 里做过；这里补 ActivityKit 那一半。
    private func refreshLiveActivity() {
        Task { await PickupActivityController.refreshRendering() }
    }

    // MARK: 自定义颜色落盘（防抖）

    /// 拖光谱 / 滑杆时 `set` 每帧都会来一次，而落盘会连带刷一次桌面时间线 ——
    /// 每一帧都刷会让「拖动 → 桌面重画」互相打架。这里停手 0.25s 再写。
    private func scheduleCustomHexPersist(_ hex: String) {
        hexPersistTask?.cancel()
        hexPersistTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            applyCustomHex(hex)
        }
    }

    /// 页面退出时补一次：防抖还没到点就返回，最后挑的颜色不能丢。
    private func flushCustomHex() {
        hexPersistTask?.cancel()
        hexPersistTask = nil
        applyCustomHex(customHex)
    }

    private func applyCustomHex(_ hex: String) {
        guard CodeAppearanceSettings.customHex != hex else { return }
        CodeAppearanceSettings.customHex = hex   // setter 内部已 notifyChange()
        refreshLiveActivity()
    }

    // MARK: 重复件判断（Pro）

    private var dedupeSection: some View {
        SettingsGroup(title: "重复件判断",
                      note: "开启的字段需全部一致才算重复件，一项不同即为新件。") {
            dedupeRow("快递公司", binding: $dedupeCourier,
                      apply: { CodeAppearanceSettings.dedupeCourier = $0 })
            dedupeRow("短信平台", binding: $dedupePlatform,
                      apply: { CodeAppearanceSettings.dedupePlatform = $0 })
            dedupeRow("快递柜/货架", binding: $dedupeLocker,
                      apply: { CodeAppearanceSettings.dedupeLocker = $0 })
            dedupeRow("快递驿站", binding: $dedupeStation,
                      apply: { CodeAppearanceSettings.dedupeStation = $0 })
            dedupeRow("取件地址", binding: $dedupeAddress,
                      apply: { CodeAppearanceSettings.dedupeAddress = $0 })
        }
    }

    /// 单个判重开关。未订阅时点它只弹 Pro 页，不改值也不落盘。
    private func dedupeRow(_ title: String,
                           binding: Binding<Bool>,
                           apply: @escaping (Bool) -> Void) -> some View {
        SettingsPlainRow(title: title) {
            Toggle("", isOn: Binding(
                // 显示真实值，不受订阅状态影响 —— 默认「快递公司」要是开的。
                // 只有点击时才判 Pro，未订阅就弹订阅页、不改值。
                get: { binding.wrappedValue },
                set: { newValue in
                    guard isPro else {
                        showPaywall = true
                        return
                    }
                    binding.wrappedValue = newValue
                    apply(newValue)
                    refreshLiveActivity()
                }
            ))
            .labelsHidden()
            .tint(AppTheme.accent)
        }
    }
}
