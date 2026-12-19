import SwiftUI

// MARK: - 身份码管理
//
// 两块：位置（原生 Menu 弹出选）、平台开关。
// 不加任何说明文字 —— 开关本身就是说明。

struct IdentityCodeSettingsView: View {
    @State private var placement = IdentityCodeSettings.placement
    @State private var enabled = IdentityCodeSettings.enabledPlatforms
    /// 直接用 `@AppStorage` 绑存储键：**每敲一个字符就落盘**，
    /// 退出页面、杀进程都不会丢。原来用 `@State` 临时值，只活了当前视图周期。
    @AppStorage(IdentityCodeSettings.pinduoduoUIDKey,
                store: PickupStorage.groupStore)
    private var pinduoduoUID = ""

    private var availablePlatforms: [IdentityCodePlatform] {
        IdentityCodePlatform.allCases
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                locationSection
                platformGroup
                pinduoduoSection
            }
            .padding(.horizontal, AppTheme.hInset)
            .padding(.vertical, 18)
        }
        .background(AppTheme.pageBackground)
        .onReceive(NotificationCenter.default.publisher(for: .identityCodeSettingsChanged)) { _ in
            placement = IdentityCodeSettings.placement
        }
        .navigationTitle("身份码管理")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: 显示位置

    /// 一行 + 气泡式选择面板。
    ///
    /// 🔴 为什么不用 `Menu`：`Menu` 会把 label 压平成单个 `Text`，
    ///    对号只能拼在字符串里，和文字宽度对不齐 —— 做不出
    ///    「✓ 独占一列、三项文字左边缘齐平」的效果。
    ///    改用 `.popover` + 自绘行，和待取页的排序面板同一套观感。
    ///    `.presentationCompactAdaptation(.popover)` 让它在 iPhone 上也保持气泡。
    private var locationSection: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("显示位置")
                    .font(AppTheme.TypeScale.rowTitle)
                    .foregroundStyle(.primary)

                Spacer(minLength: 8)

                // 🔴 `popover` 挂在**右侧这一小段**上，不是整行。
                //    弹出位置由触发视图的 frame 决定 —— 挂整行（全宽）时
                //    气泡从整行中间弹出来、箭头也指在中间，和"点右边"这个动作对不上。
                //    挂在右侧，气泡贴着右边的值弹出，箭头也落在右侧。
                // 原生 `Menu`：系统给对号、液态玻璃与展开/收起形变
                Menu {
                    Picker("", selection: Binding(
                        get: { placement },
                        set: { option in
                            placement = option
                            IdentityCodeSettings.setPlacement(option)
                        }
                    )) {
                        ForEach(IdentityCodePlacement.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(placement.title)
                            .font(AppTheme.TypeScale.body)
                            .foregroundStyle(.secondary)

                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(.rect)
                }
                .tint(.primary)
            }
            .padding(.horizontal, 16)
            .frame(height: 52)
        }
        .settingsCard()
    }

    /// 平台开关组。加一个「快捷入口显示」的组标题 ——
    /// 三个开关管的是**待取页那个身份码按钮里出现哪些项**，
    /// 不写标题容易被当成"这三个 App 的全局开关"。
    private var platformGroup: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("快捷入口显示")
                .font(AppTheme.TypeScale.section)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            platformSection
        }
    }

    // MARK: 拼多多多多号

    /// 拼多多跳转要带 `uid` 才能落到本人账号（参考「码上取」）。
    /// 多多号在拼多多「我的资料」里能直接看到，属于公开标识。
    /// 🔴 2026-12-10 老大：整块**合并成一张卡**。
    ///
    ///    · 标题从「拼多多多多号」缩成「**多多号**」—— 前者占 6 个字，
    ///      12 位数字基本没地方放了；
    ///    · 输入行 + 教程入口放进同一个 `SettingsCard`，中间一条分隔线，
    ///      不再是一张卡 + 一段说明 + 又一张卡的三层结构。
    /// 🔴 2026-12-10 老大：整块合并成一张卡，卡片下面补一句用途说明。
    ///
    ///    · 标题从「拼多多多多号」缩成「**多多号**」—— 前者占 6 个字，
    ///      12 位数字基本没地方放；
    ///    · 输入行 + 教程入口同卡、中间一条分隔线；
    ///    · 卡外一句 caption 说清「填了有什么用」，一句话讲完。
    private var pinduoduoSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            SettingsCard {
                HStack(spacing: 12) {
                    Text("多多号")
                        .font(AppTheme.TypeScale.rowTitle)
                        .foregroundStyle(.primary)

                    Spacer(minLength: 8)

                    TextField("选填", text: Binding(
                        get: { pinduoduoUID },
                        set: { pinduoduoUID = $0 }
                    ))
                    .font(AppTheme.TypeScale.body)
                    .multilineTextAlignment(.trailing)
                    .keyboardType(.numberPad)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .frame(maxWidth: 210)
                }
                .padding(.horizontal, 16)
                .frame(height: 52)

                SettingsDivider()

                NavigationLink {
                    PinduoduoUIDGuideView()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "questionmark.circle")
                            .font(.system(size: 16))
                            .foregroundStyle(AppTheme.accent)

                        Text("如何查询多多号")
                            .font(AppTheme.TypeScale.body)
                            .foregroundStyle(.primary)

                        Spacer(minLength: 8)

                        Image(systemName: "arrow.up.forward")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 48)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }

            // 说清用途与收益：这串数字是给「拼多多身份码」跳转用的，
            // 填了才落到自己的取快递页而不是拼多多首页。
            Text("拼多多身份码跳转时使用，填了可直达取快递页")
                .font(AppTheme.TypeScale.note)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
        }
    }

    // MARK: 平台

    private var platformSection: some View {
        SettingsCard {
            ForEach(Array(availablePlatforms.enumerated()), id: \.element) { index, platform in
                SettingsPlainRow(title: platform.title) {
                    Toggle("", isOn: Binding(
                        get: { enabled.contains(platform) },
                        set: { on in
                            enabled = IdentityCodeSettings.enabledPlatforms
                            if on { enabled.insert(platform) } else { enabled.remove(platform) }
                            IdentityCodeSettings.setPlatform(platform, on)
                        }
                    ))
                    .labelsHidden()
                    .tint(AppTheme.accent)
                }

                if index < availablePlatforms.count - 1 {
                    Divider().padding(.leading, 16)
                }
            }
        }
    }
}


// MARK: - 位置选择面板

/// 与待取页排序面板同款：`.regularMaterial` 卡片、40pt 行、
/// 对号固定占 18pt 宽，未选中留白 —— 三项文字左边缘严格齐平。
