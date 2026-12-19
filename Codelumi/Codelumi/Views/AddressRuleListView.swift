import SwiftUI

// MARK: ============================================================================
// 自定义规则管理（设置 › 更多 › 驿站管理 下面一行，2026-12-11 老大）
//
// 演变：
//   ① 起初只有「取件地址管理」——自定义显示名 + 匹配文本，命中就把地址换成你写的名字；
//   ② 2026-12-11 晚老大扩成四类：
//      「名称改成自定义规则管理，二级页面中顶部的卡片不要了，也要和图标管理页面中
//        顶部的切换按钮一样，切换按钮为：快递（就是快递公司）、驿站（就是快递驿站）、
//        地址（就是取件地址）、电商（就是电商商家）。然后给快递公司、快递驿站、
//        电商商家也添加和取件地址一样大的规则功能。」
//
// 所以现在的形态：**顶部四段切换**（与图标管理同一款自绘胶囊）→ 「已添加的 X 规则」列表
// → 右下角蓝色玻璃悬浮 ＋（58×58，与身份码悬浮按钮同款）→ 添加/编辑是推入的整页。
// 规则本体与四类匹配逻辑在 `CodelumiShared/AddressRules.swift`，App / 小组件读同一份 App Group。
// ============================================================================

/// 规则存储的单一入口：两个页面共用一个实例，保存后列表即时刷新。
final class AddressRuleStoreModel: ObservableObject {
    @Published private(set) var rules: [AddressRule] = AddressRuleStore.all

    func reload() {
        rules = AddressRuleStore.all
        RuleIconCatalog.sync(rules)
    }

    func rules(in category: RuleCategory) -> [AddressRule] {
        rules.filter { $0.category == category }
    }

    func save(_ rules: [AddressRule]) {
        AddressRuleStore.save(rules)
        reload()
        // 桌面小组件与实时活动读同一份规则，改完要它们重画
        WidgetCenterBridge.reloadAll()
    }

    func delete(_ rule: AddressRule) {
        var all = AddressRuleStore.all
        all.removeAll { $0.id == rule.id }
        save(all)
    }
}

/// 自定义规则里的「驿站 / 快递柜 / 电商」→ 图标管理里的分类；
/// 规则保存或相关页面出现时，把规则名同步成图标网格最前面的占位条目。
enum RuleIconCatalog {
    static func iconCategory(for category: RuleCategory) -> IconCategory? {
        switch category {
        case .station: .station
        case .locker: .locker
        case .merchant: .merchant
        case .address: nil
        }
    }

    static func sync(_ rules: [AddressRule] = AddressRuleStore.all) {
        let items: [(name: String, category: IconCategory)] = rules.compactMap { rule in
            guard let category = iconCategory(for: rule.category) else { return nil }
            return (rule.title, category)
        }
        IconLibrary.reconcileRulePlaceholders(items)
    }
}

// MARK: - 列表页

struct CustomRuleListView: View {

    @StateObject private var store = AddressRuleStoreModel()
    /// 默认落在第一个切换项（驿站）——老大 2026-12-11 晚：「二级页面中默认显示
    /// 第一个切换按钮中的内容」。`RuleCategory.allCases` 的顺序就是按钮顺序。
    @State private var category: RuleCategory = RuleCategory.allCases[0]
    @State private var showAdd = false
    @State private var editing: AddressRule?

    private var currentRules: [AddressRule] { store.rules(in: category) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                categorySwitcher
                    .padding(.bottom, 2)

                SectionHeader(title: "已添加的\(category.title)规则",
                              trailing: "\(currentRules.count)")

                rulesCard
            }
            .padding(.horizontal, AppTheme.hInset)
            .padding(.top, 10)
            // 底部留出悬浮按钮的高度，最后一条不会被压住
            .padding(.bottom, 108)
        }
        .background(AppTheme.pageBackground)
        .overlay(alignment: .bottomTrailing) { floatingAddButton }
        .navigationTitle("自定义规则集")
        .navigationBarTitleDisplayMode(.inline)
        .cloaksTabBar()
        .navigationDestination(isPresented: $showAdd) {
            CustomRuleEditorPage(rule: nil, category: category, store: store)
        }
        .navigationDestination(item: $editing) { rule in
            CustomRuleEditorPage(rule: rule, category: rule.category, store: store)
        }
        .onAppear { store.reload() }
        .onChange(of: showAdd) { _, isShowing in
            if !isShowing { store.reload() }
        }
        .onChange(of: editing) { _, rule in
            if rule == nil { store.reload() }
        }
        #if DEBUG
        .onAppear {
            // 截图脚手架：命令行点不到分段与悬浮按钮
            let env = ProcessInfo.processInfo.environment
            if let raw = env["RULE_CATEGORY"], let parsed = RuleCategory(rawValue: raw) {
                category = parsed
            }
            if env["ADDR_RULE_ADD"] == "1" { showAdd = true }
            if let name = env["ADDR_RULE_EDIT"],
               let rule = AddressRuleStore.all.first(where: { $0.title == name }) {
                editing = rule
            }
        }
        #endif
    }

    // MARK: 四段切换（与图标管理同一款自绘胶囊）

    /// 系统原生分段控件（2026-12-13 老大点名：与「设置 › 快捷指令」一致，不要自绘）。
    /// 绑 `rawValue` 而不是枚举本身，避免首屏选中态错位。
    private var categorySwitcher: some View {
        NativeSegmentedControl(
            items: RuleCategory.allCases.map {
                .init(title: $0.shortTitle, value: $0.rawValue)
            },
            selected: Binding(
                get: { category.rawValue },
                set: { category = RuleCategory(rawValue: $0) ?? .address }
            ))
    }

    // MARK: 已添加的规则

    private var rulesCard: some View {
        SettingsCard {
            if currentRules.isEmpty {
                Text("还没有添加")
                    .font(AppTheme.TypeScale.rowSubtitle)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 22)
            } else {
                ForEach(Array(currentRules.enumerated()), id: \.element.id) { index, rule in
                    if index > 0 {
                        Divider().padding(.leading, 16)
                    }
                    ruleRow(rule)
                }
            }
        }
    }

    private func ruleRow(_ rule: AddressRule) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Button {
                editing = rule
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    // 标题位 = 用户自定义的**显示名**
                    Text(rule.title)
                        .font(AppTheme.TypeScale.rowTitle)
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    // 🔴 2026-12-11 老大：保存后匹配文本**不换行**，只占一行、超出截断 ——
                    //    一条规则写十条匹配文本时，多行会把列表撑成一堵墙。
                    Text(rule.matchMode == .members
                         ? "直接添加 · \(rule.members.count) 个 · \(rule.members.joined(separator: "、"))"
                         : rule.patterns.joined(separator: "、"))
                        .font(AppTheme.TypeScale.rowSubtitle)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            Button {
                store.delete(rule)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 17))
                    .foregroundStyle(.red)
                    .frame(width: 34, height: 34)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("删除「\(rule.title)」")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: 悬浮 ＋（尺寸 / 风格照 `IdentityCodeEntry.floating`）

    private var floatingAddButton: some View {
        Button {
            showAdd = true
        } label: {
            // 与身份码悬浮按钮同一口径：58×58 圆、蓝色实底、白色图标、
            // iOS 26 走液态玻璃（`.clear.interactive()`），低版本退化成投影。
            let base = Image(systemName: "plus")
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 58, height: 58)
                .background { Circle().fill(AppTheme.accent) }

            if #available(iOS 26.0, *) {
                base.glassEffect(.clear.interactive(), in: .circle)
            } else {
                base.shadow(color: .black.opacity(0.18), radius: 8, y: 3)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("添加\(category.title)规则")
        .padding(.trailing, 20)
        .padding(.bottom, 18)
    }
}

// MARK: - 添加 / 编辑（整页，不是弹窗）
//
// 🔴 2026-12-11 老大给的参照：系统「设置 › 通用 › 键盘 › 自定义短语」那一页 ——
//    一张分组卡、左侧标签 + 右侧输入、保存是导航栏右上角的纯文字按钮（iOS 26 自己套玻璃），
//    说明文字放在卡片**下面**。

struct CustomRuleEditorPage: View {

    var rule: AddressRule?
    var category: RuleCategory
    @ObservedObject var store: AddressRuleStoreModel
    private let pageTitle: String?

    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var patterns: String
    @State private var useRegex: Bool
    @State private var matchMode: AddressRuleMatchMode
    @State private var members: [String]
    @State private var showMemberPicker = false

    init(rule: AddressRule?, category: RuleCategory, store: AddressRuleStoreModel,
         preferredMatchMode: AddressRuleMatchMode? = nil,
         initialMembers: [String] = [],
         pageTitle: String? = nil) {
        self.rule = rule
        self.category = category
        self.store = store
        self.pageTitle = pageTitle
        #if DEBUG
        // 截图脚手架：`ADDR_RULE_DEMO=1` 预填一份示例，方便看「已填」时的按钮与输入框
        let demo = ProcessInfo.processInfo.environment["ADDR_RULE_DEMO"] == "1"
        #else
        let demo = false
        #endif
        _title = State(initialValue: rule?.title ?? (demo ? "兔喜生活" : ""))
        _useRegex = State(initialValue: rule?.useRegex ?? false)
        let isGroupCategory = category == .station || category == .locker
        _matchMode = State(initialValue: isGroupCategory
                           ? (rule?.matchMode ?? preferredMatchMode ?? .patterns)
                           : .patterns)
        _members = State(initialValue: AddressRuleStore.normalizedMembers(rule?.members ?? initialMembers))
        #if DEBUG
        // 截图脚手架：命令行点不到分段，直接看「直接添加」模式
        if isGroupCategory, ProcessInfo.processInfo.environment["ADDR_RULE_MODE"] == "members" {
            _matchMode = State(initialValue: .members)
            if ProcessInfo.processInfo.environment["ADDR_RULE_MEMBERS"] == "1" {
                let iconCategory: IconCategory = category == .locker ? .locker : .station
                let sample = IconLibrary.builtinNames(in: iconCategory).sorted().prefix(2)
                _members = State(initialValue: Array(sample))
            }
        }
        #endif
        _patterns = State(
            initialValue: rule.map {
                // 🔴 两种模式的**分隔符不同**（2026-12-13 老大：正则与非正则要分开、不通用）：
                //    字面规则按 `$$` 分行显示，正则规则按换行 —— 正则里 `$` 是行尾锚点，
                //    再拿 `$$` 当分隔符会把它吃掉。
                $0.useRegex ? $0.patterns.joined(separator: "\n")
                            : AddressRuleStore.joinedPatterns($0.patterns)
            } ?? (demo ? "甘州院子南门馨月湖南门兔喜生活$$馨月湖南门兔喜生活" : "")
        )
    }

    private var trimmedTitle: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 当前输入按**当前模式**切分：
    /// · 字面：`$$` 分隔（可以一次写好几条原文写法）
    /// · 正则：一条一行（每行一个表达式，`$$` 不再当分隔符）
    private var parsedPatterns: [String] {
        useRegex ? Self.splitRegexLines(patterns) : AddressRuleStore.splitPatterns(patterns)
    }

    /// 正则模式的分行切分：按行 + trim + 去空 + 去重（与 `splitPatterns` 同口径，只是分隔符换行）
    private static func splitRegexLines(_ raw: String) -> [String] {
        var seen = Set<String>()
        return raw
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// 开了正则但表达式写坏时，保存按钮直接置灰 —— 坏正则存进去只会「永不命中」，
    /// 用户看着像规则失灵，比不让存更糟。
    private var isGroupCategory: Bool {
        category == .station || category == .locker
    }

    private var isMemberMode: Bool {
        isGroupCategory && matchMode == .members
    }

    private var invalidRegexPatterns: [String] {
        guard useRegex, !isMemberMode else { return [] }
        return parsedPatterns.filter { !AddressRuleStore.isValidRegex($0) }
    }

    private var canSave: Bool {
        if isMemberMode {
            return !trimmedTitle.isEmpty && !members.isEmpty
        }
        return !trimmedTitle.isEmpty && !parsedPatterns.isEmpty && invalidRegexPatterns.isEmpty
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                fieldsCard

                if isMemberMode, !members.isEmpty {
                    selectedMembersCard
                }

                VStack(alignment: .leading, spacing: 6) {
                    if isMemberMode {
                        Text("从图标管理中选择驿站或快递柜，合并成一个组；图标统一在图标管理中设置。")
                    } else {
                        Text("① 补上 Codelumi 没认出来的写法：名称随便写，匹配文本填短信里的原文。")
                        Text("② 固定取件点：名称写「门卫室」这类短名，匹配文本填短信里那个位置的原文；写法有差异就多写几条。")
                        Text("③ 驿站合并：名称写你认得的叫法，匹配文本填各家短信里的驿站名，命中后统一显示这个名称。")
                        Text("不开正则：匹配文本是短信里照抄的原文，多条用 $$ 分隔，命中任意一条即可。")
                        Text("开了正则：这里改叫「正则表达式」，一条一行，$$ 不再当分隔符（它是正则里的行尾符号）。如「^兔喜」表示以兔喜开头，「驿站\\d+号」表示驿站后面跟数字。写坏了的表达式不会保存。")
                            .padding(.top, 2)
                    }
                }
                .font(AppTheme.TypeScale.rowSubtitle)
                .foregroundStyle(.secondary)
                .lineSpacing(2)
                .padding(.horizontal, 16)
                .padding(.top, 2)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, AppTheme.hInset)
            .padding(.top, 12)
            .padding(.bottom, 40)
        }
        .background(AppTheme.pageBackground)
        // 切模式时把已经写好的内容跟着转分隔符：字面 `$$` ↔ 正则换行。
        // 这样用户先写三条原文、再打开正则，不用重打一遍。
        .onChange(of: useRegex) { _, isOn in
            if isOn {
                patterns = AddressRuleStore.splitPatterns(patterns).joined(separator: "\n")
            } else {
                patterns = Self.splitRegexLines(patterns).joined(separator: "$$")
            }
        }
        .onChange(of: matchMode) { _, mode in
            if mode == .members { useRegex = false }
        }
        .sheet(isPresented: $showMemberPicker) {
            RuleMemberPickerSheet(category: category, selection: $members)
        }
        .navigationTitle(pageTitle ?? (rule == nil ? "添加规则" : "编辑规则"))
        .navigationBarTitleDisplayMode(.inline)
        .cloaksTabBar()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { saveButton }
        }
    }

    // MARK: 输入卡

    private var fieldsCard: some View {
        VStack(spacing: 0) {
            if isGroupCategory {
                Picker("匹配方式", selection: $matchMode) {
                    ForEach(AddressRuleMatchMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                Divider().padding(.leading, 16)
            }

            HStack(alignment: .top, spacing: 12) {
                fieldLabel("名称")

                TextField(category.namePlaceholder, text: $title)
                    .font(AppTheme.TypeScale.rowTitle)
                    .foregroundStyle(.primary)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)

            if isMemberMode {
                Divider().padding(.leading, 16)

                Button {
                    showMemberPicker = true
                } label: {
                    HStack(spacing: 12) {
                        fieldLabel(category == .locker ? "添加快递柜" : "添加驿站")
                        Spacer(minLength: 0)
                        Text(members.isEmpty ? "请选择" : "\(members.count) 个")
                            .font(AppTheme.TypeScale.rowTitle)
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(AppTheme.TypeScale.rowSubtitle.weight(.semibold))
                            .foregroundStyle(.quaternary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 13)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            } else {
                Divider().padding(.leading, 16)

                // 🔴 两行都用 `.top` 对齐，**不要**再给标签加 `.padding(.top, 2)` 之类的手调：
                //    `.firstTextBaseline` 在多行输入框上会按**最后一行**的基线对齐，
                //    大字号/窄屏时占位文字会被挤到第二行（2026-12-11 真机复现）。
                HStack(alignment: .top, spacing: 12) {
                    fieldLabel(useRegex ? "正则表达式" : "匹配文本")

                    // 默认只占一行，写长了自动往下长（最多 6 行，再多就内部滚动）
                    // 🔴 多行输入框**不能用自带 placeholder**：`TextField(axis: .vertical)` 的
                    //    prompt 会被挤到第二行，看着像「标签一行、输入另起一行」。自己叠一层占位。
                    ZStack(alignment: .topLeading) {
                        TextField("", text: $patterns, axis: .vertical)
                            .font(AppTheme.TypeScale.rowTitle)
                            .foregroundStyle(.primary)
                            .lineLimit(1...6)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        if patterns.isEmpty {
                            Text(useRegex ? "如「^(兔喜|菜鸟)」" : category.patternPlaceholder)
                                .font(AppTheme.TypeScale.rowTitle)
                                .foregroundStyle(.tertiary)
                                .allowsHitTesting(false)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)

                Divider().padding(.leading, 16)

                // 正则匹配：默认关 —— 绝大多数人写的是短信里的原话，纯文本比对就够；
                // 开开以后匹配文本按 NSRegularExpression 解释（2026-12-13 老大要求）。
                // 开关放**行尾**（系统设置页那种原生位置）：标签左、开关右，
                // 不跟上面两个输入框的 92pt 标签列对齐 —— 它不是输入框，是开关。
                HStack(spacing: 12) {
                    Text("正则匹配")
                        .font(AppTheme.TypeScale.rowTitle)
                        .foregroundStyle(.primary)
                    Spacer(minLength: 8)
                    Toggle("", isOn: $useRegex)
                        .labelsHidden()
                        .tint(AppTheme.accent)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)
            }

            Divider().padding(.leading, 16)

            // 规则作用在哪一栏：跟你在列表页点的那个 tab 走，不给选（与图标管理同口径）
            HStack(spacing: 12) {
                fieldLabel("作用")
                Text(category.title)
                    .font(AppTheme.TypeScale.rowTitle)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // 🔴 这页的卡片也跟着 App 的材质走：`settingsCard()` 在 iOS 26 是原生液态玻璃，
        //    低版本是不透明白卡。不要写死 `cardSurface()`。
        .settingsCard()
    }

    private var selectedMembersCard: some View {
        SettingsCard {
            ForEach(members, id: \.self) { name in
                HStack(spacing: 12) {
                    CourierLogo(company: name, size: 30, showsShadow: false)
                    Text(name)
                        .font(AppTheme.TypeScale.rowTitle)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Button {
                        members.removeAll { $0 == name }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("移除「\(name)」")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
        }
    }

    /// 左侧标签：定宽对齐，两行的输入起点才会齐（照系统「自定义短语」那页）。
    ///
    /// 🔴 真机（402pt 宽 + 用户把字号调大）实测：宽度只给 76 时「匹配文本」会被挤到换行。
    ///    现在固定 92pt，并允许超大字号下轻微缩排，但不许折行。
    private func fieldLabel(_ text: String) -> some View {
        Text(text)
            .font(AppTheme.TypeScale.rowTitle)
            .foregroundStyle(.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(width: 92, alignment: .leading)
    }

    /// 导航栏右上角「保存」—— 与「添加驿站 / 编辑驿站组」完全同一种写法。
    private var saveButton: some View {
        Button("保存") { save() }
            .fontWeight(.semibold)
            .disabled(!canSave)
    }

    private func save() {
        guard canSave else { return }
        let finalMode: AddressRuleMatchMode = isGroupCategory ? matchMode : .patterns
        let finalPatterns = finalMode == .members ? [] : parsedPatterns
        let finalMembers = finalMode == .members ? AddressRuleStore.normalizedMembers(members) : []
        var all = AddressRuleStore.all
        if let rule, let index = all.firstIndex(where: { $0.id == rule.id }) {
            all[index].title = trimmedTitle
            all[index].patterns = finalPatterns
            all[index].category = category
            all[index].useRegex = finalMode == .members ? false : useRegex
            all[index].matchMode = finalMode
            all[index].members = finalMembers
        } else {
            all.append(AddressRule(category: category, title: trimmedTitle,
                                   patterns: finalPatterns,
                                   useRegex: finalMode == .members ? false : useRegex,
                                   matchMode: finalMode,
                                   members: finalMembers))
        }
        store.save(all)
        dismiss()
    }
}

// MARK: - 直接添加：从图标管理选择驿站 / 快递柜

private struct RuleMemberOption: Identifiable, Hashable {
    let id: String
    let name: String
    let category: IconCategory
}

private enum RuleMemberCatalog {
    static func options(for category: RuleCategory) -> [RuleMemberOption] {
        let iconCategory: IconCategory
        switch category {
        case .station: iconCategory = .station
        case .locker: iconCategory = .locker
        default: return []
        }
        let builtin = IconLibrary.builtinNames(in: iconCategory)
        let custom = IconLibrary.entries(in: iconCategory).map(\.name)
        let names = builtin.union(Set(custom)).sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
        return names.map { RuleMemberOption(id: "\(iconCategory.rawValue):\($0)", name: $0, category: iconCategory) }
    }
}

private struct RuleMemberPickerSheet: View {
    let category: RuleCategory
    @Binding var selection: [String]
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var options: [RuleMemberOption] {
        let all = RuleMemberCatalog.options(for: category)
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return all }
        return all.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(options) { option in
                    let isOn = selection.contains(option.name)
                    Button {
                        if isOn {
                            selection.removeAll { $0 == option.name }
                        } else {
                            selection.append(option.name)
                        }
                    } label: {
                        HStack(spacing: 12) {
                            CourierLogo(company: option.name, size: 30, showsShadow: false)
                            Text(option.name)
                                .font(AppTheme.TypeScale.rowTitle)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 20))
                                .foregroundStyle(isOn ? AppTheme.accent : .secondary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .listStyle(.plain)
            .searchable(text: $query, prompt: category == .locker ? "搜索快递柜" : "搜索驿站")
            .navigationTitle(category == .locker ? "选择快递柜" : "选择驿站")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
    }
}
