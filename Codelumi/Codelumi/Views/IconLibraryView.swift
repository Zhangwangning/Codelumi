import SwiftUI
import PhotosUI

// MARK: ============================================================================
// 图标管理（2026-12-11 老大）
//
// 版式照「驿站管理」：顶部四个分类切换（快递 / 电商 / 驿站 / 快递柜），
// 下面就是这一类已有的图标格子，**第一格是「添加」**。
// 每格点开只填两样：名称 + 图标（「仅仅是添加名称和图标」——老大原话）。
//
// 与「驿站管理」的分工：
//   · 这里管**图标**（谁长什么样），名称会参与短信识别；
//   · 驿站管理管**取件地点**（增删驿站名、匹配文本、位置、分组），不再上传图标。
// ============================================================================

/// 页面数据源：图标库是静态枚举，这里包一层 `ObservableObject` 以便增删后刷新
final class IconLibraryModel: ObservableObject {
    @Published private(set) var entries: [IconEntry] = IconLibrary.all

    func reload() { entries = IconLibrary.all }

    func entries(in category: IconCategory) -> [IconEntry] {
        entries.filter { $0.category == category }
    }

    func delete(_ name: String) {
        IconLibrary.remove(named: name)
        reload()
    }
}

struct IconLibraryView: View {

    @StateObject private var model = IconLibraryModel()
    /// 默认落在第一个切换项（驿站）——老大 2026-12-11 晚：「二级页面中默认显示
    /// 第一个切换按钮中的内容」。`IconCategory.displayOrder` 的首项就是它。
    @State private var category: IconCategory = IconCategory.displayOrder[0]

    /// 编辑中的格子；`nil` = 没开编辑页
    @State private var editing: IconEditorTarget?

    /// 编辑目标：既有格子的名称 + 该分类（新建时名称为空）
    struct IconEditorTarget: Identifiable, Hashable {
        var id: String { name + category.rawValue }
        var name: String
        var category: IconCategory
        /// 是否是从内置品牌点进来的（决定「删除」按钮是否出现）
        var isBuiltin: Bool
    }

    /// 🔴 2026-12-11 老大：「一行四个图标」—— 固定四列，不再自适应。
    /// 自适应在 402pt 上会挤成五列，图标一格比一格小，读起来散。
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 14), count: 4)

    var body: some View {
        VStack(spacing: 12) {
            categorySwitcher
                .padding(.horizontal, AppTheme.hInset)

            ScrollView {
                // 版式照「驿站管理」（2026-12-11 老大给的参考）：分区标题在卡外，
                // 网格装进一张卡，**第一格是添加**。
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 6) {
                        Image(systemName: category.symbol)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(AppTheme.accent)
                        Text(category.rawValue)
                            .font(.footnote.weight(.semibold))
                        Text("\(totalCount)")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.tertiary)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 4)

                    LazyVGrid(columns: columns, spacing: 14) {
                        // 顺序（2026-12-11 老大）：**添加 → 自定义（按添加先后）→ 内置品牌**。
                        // 自己加的排在内置前面，一眼就能看到，不用翻到最后一屏。
                        addCell

                        ForEach(customEntries) { entry in
                            iconCell(name: entry.name, category: category, info: nil, isBuiltin: false)
                        }

                        ForEach(builtinItems, id: \.name) { info in
                            iconCell(name: info.name, category: category, info: info, isBuiltin: true)
                        }
                    }
                    .padding(14)
                    .settingsCard()
                }
                .padding(.horizontal, AppTheme.hInset)
                .padding(.top, 8)
                .padding(.bottom, 110)
            }
        }
        .background(AppTheme.pageBackground)
        .navigationTitle("图标管理")
        .navigationBarTitleDisplayMode(.inline)
        .cloaksTabBar()
        .sheet(item: $editing) { target in
            IconEditorSheet(target: target) { model.reload() }
                .presentationDetents([.large])
        }
        .onReceive(NotificationCenter.default.publisher(for: .iconLibraryChanged)) { _ in
            model.reload()
        }
        .onAppear {
            RuleIconCatalog.sync()
            model.reload()
        }
        #if DEBUG
        .onAppear {
            // 截图脚手架：命令行点不到格子
            let env = ProcessInfo.processInfo.environment
            if let raw = env["ICON_CATEGORY"], let parsed = IconCategory(rawValue: raw) { category = parsed }
            if env["ICON_ADD"] == "1" {
                editing = IconEditorTarget(name: "", category: category, isBuiltin: false)
            }
            if let name = env["ICON_EDIT"], !name.isEmpty {
                editing = IconEditorTarget(name: name, category: category,
                                           isBuiltin: builtinNames.contains(name))
            }
        }
        #endif
    }

    // MARK: 分类切换

    /// 系统原生分段控件（2026-12-13 老大点名：照「设置 › 快捷指令」那页的写法，
    /// 不要自绘胶囊）。
    ///
    /// 之前自绘的原因是 `Picker(.segmented)` 对自定义枚举「首屏选中态可能错位」；
    /// 根因是 `selection` 绑的是枚举它自己的合成 Hashable，段与值偶发对不上。
    /// 现在绑 `rawValue`（String）并把 `tag` 也写成 rawValue，值域就是纯字符串，
    /// 不会再错位。
    private var categorySwitcher: some View {
        NativeSegmentedControl(
            items: IconCategory.displayOrder.map {
                .init(title: $0.shortTitle, value: $0.rawValue)
            },
            selected: Binding(
                get: { category.rawValue },
                set: { category = IconCategory(rawValue: $0) ?? .courier }
            ))
    }

    // MARK: 数据

    /// 当前分类下的内置品牌
    private var builtinItems: [CourierBrand.Info] {
        category.brandCategories.flatMap { CourierBrand.items(in: $0) }
    }

    /// 本分类一共几格（不含「添加」格）
    private var totalCount: Int {
        builtinItems.count + customEntries.count
    }

    private var builtinNames: Set<String> {
        Set(builtinItems.map(\.name))
    }

    /// 本分类里**纯自定义**的条目（与内置同名的走内置那一格，覆盖图标而已）
    private var customEntries: [IconEntry] {
        model.entries(in: category).filter { !builtinNames.contains($0.name) }
    }

    // MARK: 格子

    /// 第一格：添加
    private var addCell: some View {
        Button {
            editing = IconEditorTarget(name: "", category: category, isBuiltin: false)
        } label: {
            VStack(spacing: 7) {
                ZStack {
                    // 圆角比例与品牌图标一致（CourierLogo 是 0.29×尺寸），
                    // 否则「添加」那一格看起来比旁边的图标方一点（2026-12-11 老大指出）
                    RoundedRectangle(cornerRadius: 60 * 0.29, style: .continuous)
                        .fill(AppTheme.accent.opacity(0.10))
                    Image(systemName: "plus")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(AppTheme.accent)
                }
                // 🔴 宽高**都**要锁 60（2026-12-11）：只锁 height 时，宽度会被
                //    LazyVGrid 的格宽撑到 ~87pt，跟旁边 60×60 的品牌图标一比就「大了一圈」。
                .frame(width: 60, height: 60)

                Text("添加")
                    .font(AppTheme.TypeScale.note)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("添加图标")
    }

    private func iconCell(name: String, category: IconCategory,
                          info: CourierBrand.Info?, isBuiltin: Bool) -> some View {
        Button {
            editing = IconEditorTarget(name: name, category: category, isBuiltin: isBuiltin)
        } label: {
            VStack(spacing: 7) {
                ZStack {
                    if let image = IconLibrary.iconImage(for: name) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 60, height: 60)
                            .clipShape(RoundedRectangle(cornerRadius: 60 * 0.29, style: .continuous))
                    } else if let info {
                        CourierLogo(info: info, size: 60, showsShadow: false)
                    } else {
                        // 没图也没内置条目（理论上不该出现）：首字兜底
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(AppTheme.accent.opacity(0.12))
                            .frame(width: 60, height: 60)
                            .overlay {
                                Text(String(name.prefix(1)))
                                    .font(AppTheme.TypeScale.rowTitle.weight(.semibold))
                                    .foregroundStyle(AppTheme.accent)
                            }
                    }
                }
                .frame(width: 60, height: 60)

                // 自定义条目的名字前面挂一个**小黄点**（老大 2026-12-11：类似 iPhone 上
                // TestFlight 版 App 名字前面那颗点）—— 内置品牌不带，一眼分得清哪些是自己加的。
                // 点用 overlay 挂，不占布局宽度 —— 否则名字会被顶得比内置那几格偏右
                Text(name)
                    .font(AppTheme.TypeScale.note)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .overlay(alignment: .leading) {
                        if !isBuiltin {
                            Circle()
                                .fill(Color(hexString: "FFB300"))
                                .frame(width: 5, height: 5)
                                .offset(x: -7)
                                .allowsHitTesting(false)
                        }
                    }
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            // 🔴 2026-12-11 老大：内置图标也能被用户换掉，但必须能一键恢复默认
            if isBuiltin {
                if IconLibrary.iconImage(for: name) != nil {
                    Button {
                        IconLibrary.remove(named: name)
                        model.reload()
                    } label: {
                        Label("恢复默认图标", systemImage: "arrow.uturn.backward")
                    }
                }
            } else {
                Button("删除", role: .destructive) { model.delete(name) }
            }
        }
        .accessibilityLabel(isBuiltin ? "\(name)，内置品牌" : name)
    }
}

// MARK: - 添加 / 编辑（弹窗；两样：名称 + 图标）

struct IconEditorSheet: View {
    let target: IconLibraryView.IconEditorTarget
    var onChange: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var category: IconCategory
    @State private var pickerItem: PhotosPickerItem?
    @State private var showPicker = false
    @State private var imageData: Data?
    @State private var errorMessage: String?

    init(target: IconLibraryView.IconEditorTarget, onChange: @escaping () -> Void) {
        self.target = target
        self.onChange = onChange
        _name = State(initialValue: target.name)
        _category = State(initialValue: target.category)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    previewCard
                    formCard

                    // 🔴 2026-12-11 老大（圈图）：提示文字放在**整张表单卡下方**，
                    //    不是在卡里挤在「名称」和「分类」之间 ——
                    //    「这里的名称可以是短信中有的，也可以是随便写的；随便写的那个可以在
                    //      自定义规则管理里加一条规则，匹配文本命中就把该字段换成这个名称和它的图标。」
                    if !target.isBuiltin {
                        Text("名称可以是任意字符，不必出现在短信、通知或快递信息里。\n想让这个图标和名称出现在 App 内的信息卡片、小组件、灵动岛和锁屏卡片上，需要到「自定义规则集」里添加对应的规则：名称填这里这个名字，匹配文本填信息里真正出现的原文。")
                            .font(AppTheme.TypeScale.rowSubtitle)
                            .foregroundStyle(.secondary)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 4)
                    }

                    // 自定义条目 → 给一颗「删除图标」（老大 2026-12-11：
                    // 「自定义添加的图标在其配置页面中增加一个删除按钮」）
                    if !target.isBuiltin, !target.name.isEmpty {
                        Button {
                            IconLibrary.remove(named: target.name)
                            onChange()
                            dismiss()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "trash")
                                Text("删除图标")
                            }
                            .font(AppTheme.TypeScale.rowTitle)
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .settingsCard()
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("删除图标")
                    }

                    // 内置品牌被换过图 → 给一颗「恢复默认图标」。
                    // 老大原话：「我们有的图标就可以让用户再次编辑修改，但是要添加一个恢复的按钮。」
                    if target.isBuiltin, IconLibrary.iconImage(for: target.name) != nil {
                        Button {
                            restoreDefault()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.uturn.backward")
                                Text("恢复默认图标")
                            }
                            .font(AppTheme.TypeScale.rowTitle)
                            .foregroundStyle(AppTheme.accent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .settingsCard()
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("恢复默认图标")
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(AppTheme.TypeScale.note)
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, AppTheme.hInset)
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            .background(AppTheme.pageBackground)
            .navigationTitle(target.isBuiltin ? "更换图标" : (target.name.isEmpty ? "添加图标" : "编辑图标"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .fontWeight(.semibold)
                        .disabled(!canSave)
                }
            }
            .photosPicker(isPresented: $showPicker, selection: $pickerItem,
                          matching: .images, photoLibrary: .shared())
            .onChange(of: pickerItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        imageData = data
                    }
                    // 选完就清空：同一张图再选一次也要能触发（否则 onChange 不再回调）
                    pickerItem = nil
                }
            }
        }
    }

    // MARK: 预览

    /// 当前是否已经有图标可显示（决定按钮写「从相册选图」还是「更换图标」）
    private var hasAnyIcon: Bool {
        if imageData != nil { return true }
        if IconLibrary.iconImage(for: target.name) != nil { return true }
        return target.isBuiltin
    }

    private var previewCard: some View {
        // 2026-12-11 老大：这颗预览「留白有点大」→ 容器 96→84、图 80→76、上下 16→11
        VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(AppTheme.accent.opacity(0.10))
                    .frame(width: 84, height: 84)

                // 预览的顺序：刚选的新图 → 图标库里的自定义图 → **内置品牌的原始图标**
                // （2026-12-11 老大：点内置图标进来时要看到它现在的样子，不是一个空占位）
                if let imageData, let image = UIImage(data: imageData) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 76, height: 76)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                } else if let existing = IconLibrary.iconImage(for: target.name) {
                    Image(uiImage: existing)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 76, height: 76)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                } else if target.isBuiltin {
                    CourierLogo(info: CourierBrand.info(for: target.name), size: 76, showsShadow: false)
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: 30, weight: .regular))
                        .foregroundStyle(.secondary)
                }
            }

            Button {
                showPicker = true
            } label: {
                // 有图（新选的 / 库里已有的 / 内置原始图）→「更换图标」；什么都没有 →「从相册选图」
                Text(hasAnyIcon ? "更换图标" : "从相册选图")
                    .font(AppTheme.TypeScale.rowTitle)
                    .foregroundStyle(AppTheme.accent)
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 11)
        .settingsCard()
    }

    // MARK: 表单

    private var formCard: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Text("名称")
                    .font(AppTheme.TypeScale.rowTitle)
                    .frame(width: 76, alignment: .leading)

                TextField("自定义名称", text: $name, axis: .vertical)
                    .font(AppTheme.TypeScale.rowTitle)
                    .lineLimit(1)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .disabled(target.isBuiltin)
                    .foregroundStyle(target.isBuiltin ? .secondary : .primary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)

            Divider().padding(.leading, 16)

            // 🔴 2026-12-11 老大：「在哪个分类中添加图标就是哪个分类的」——
            //    分类跟着你点的那个 tab 走，不给选，省掉一次误操作。
            HStack(spacing: 12) {
                Text("分类")
                    .font(AppTheme.TypeScale.rowTitle)
                    .frame(width: 76, alignment: .leading)

                Text(category.rawValue)
                    .font(AppTheme.TypeScale.rowTitle)
                    .foregroundStyle(.secondary)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
        }
        .settingsCard()
    }

    // MARK: 动作

    /// 名称只校验「非空」—— 用户想写什么都行（2026-12-11 老大）。
    /// 真正入库前 `IconLibrary.sanitizedName` 会去掉控制字符 / `$` 并限长 20。
    private var canSave: Bool {
        guard !IconLibrary.sanitizedName(name).isEmpty else { return false }
        // 内置品牌换图必须有新图；新建条目也必须有图
        return imageData != nil || IconLibrary.iconImage(for: target.name) != nil
    }

    /// 一键恢复内置品牌的原图标：删掉自定义覆盖条目（含图片文件），列表随之刷新。
    private func restoreDefault() {
        IconLibrary.remove(named: target.name)
        imageData = nil
        refreshSurfaces()
        onChange()
        dismiss()
    }

    /// 保存后把「用到图标的地方」一次性刷新：App 内靠 `IconRevision` 当帧重画，
    /// 小组件靠 `write()` 里的 `WidgetCenterBridge.reloadAll()`，
    /// 锁屏/灵动岛的实时活动得由主 App 进程再推一次（这里补上）。
    private func refreshSurfaces() {
        Task { await PickupActivityController.refreshRendering() }
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = imageData
                ?? IconLibrary.iconImage(for: target.name)?.jpegData(compressionQuality: 0.9) else {
            errorMessage = "先选一张图"
            return
        }
        // 内置品牌换图：名称锁定，只覆盖图标与分类
        if target.isBuiltin {
            guard IconLibrary.add(name: target.name, category: category, imageData: data) else {
                errorMessage = "图标保存失败，换一张图再试"
                return
            }
        } else if target.name.isEmpty {
            // 🔴 2026-12-11 老大：名称与内置重复 → 提示重复、禁止添加；
            //    **不同分类之间可以重名**（名称唯一性 = 名称 + 分类）。
            let clean = IconLibrary.sanitizedName(trimmed)
            if clean.isEmpty {
                errorMessage = "名称不能为空"
                return
            }
            if IconLibrary.builtinNames(in: category).contains(clean) {
                errorMessage = "「\(clean)」是内置图标，不用重复添加 —— 直接点它的格子换图就行"
                return
            }
            if IconLibrary.entry(named: clean, category: category) != nil {
                errorMessage = "这个分类里已经有「\(clean)」了"
                return
            }
            guard IconLibrary.add(name: clean, category: category, imageData: data) else {
                errorMessage = "图标保存失败，换一张图再试"
                return
            }
        } else {
            // 已有自定义条目：可能改名 + 换图
            if trimmed != target.name, !IconLibrary.rename(target.name, to: trimmed) {
                errorMessage = "改名失败：名称重复或为空"
                return
            }
            guard IconLibrary.add(name: trimmed, category: category, imageData: data) else {
                errorMessage = "图标保存失败，换一张图再试"
                return
            }
        }
        refreshSurfaces()
        onChange()
        dismiss()
    }
}
