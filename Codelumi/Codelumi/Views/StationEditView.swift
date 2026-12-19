import SwiftUI
import PhotosUI
import WidgetKit

// MARK: - 自定义驿站编辑页（2026-10-15 开发者定稿）
//
// 添加与编辑合并为同一页面：
//   · 名称必填，图标**可选** —— 不换图标则按名称首字自动生成（CourierLogo 兜底）；
//   · 图标来源不限（系统相册任意图片），保存后统一按圆角矩形呈现；
//   · 编辑模式可改名、可换图、可删除；内置驿站没有这个入口（只读）。

struct StationEditView: View {

    enum Mode: Equatable {
        case add
        case edit(String)   // 原名称
    }

    let mode: Mode

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var station = StationDirectory.shared
    /// 位置摘要要跟着设置页的改动即时刷新（2026-11-16 到达提醒）
    @ObservedObject private var locationStore = StationLocationStore.shared

    @State private var name: String
    /// 匹配文本（用户原样的 `$$` 串）：短信里出现任一段就认成这个驿站（2026-12-11 老大）
    @State private var matchText: String
    @State private var showError = false
    @State private var errorMessage = ""
    @State private var showDeleteConfirm = false
    /// 添加态的位置草稿：进页面即当前位置，保存时随新驿站名一起落盘
    @State private var draftCoordinate: CLLocationCoordinate2D?
    @State private var showLocationPicker = false

    init(mode: Mode) {
        self.mode = mode
        switch mode {
        case .add:
            _name = State(initialValue: "")
            _matchText = State(initialValue: "")
        case .edit(let original):
            _name = State(initialValue: original)
            _matchText = State(initialValue: StationCatalog.joinedMatchTexts(
                StationDirectory.shared.matchTexts(for: original)))
        }
    }

    private var isEdit: Bool {
        if case .edit = mode { return true }
        return false
    }

    private var originalName: String? {
        if case .edit(let name) = mode { return name }
        return nil
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSave: Bool { !trimmedName.isEmpty }

    private var corner: CGFloat { 96 * 0.29 }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                // 2026-11-21：图标与名称合并成一张卡（原来两张卡各占半屏，
                // 中间还夹一句说明）。现在「点头像＝换图、点名字＝改名」一眼就懂。
                headerCard
                // 2026-11-17 老大：创建时就能加位置（可选），不再要求「先建好再回来设」。
                locationCard
                if isEdit {
                    groupCard
                    deleteButton
                }
            }
            .padding(.horizontal, AppTheme.hInset)
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .background(AppTheme.pageBackground)
        .navigationTitle(isEdit ? "编辑驿站" : "添加驿站")
        .navigationBarTitleDisplayMode(.inline)
        .cloaksTabBar()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("保存") { save() }
                    .fontWeight(.semibold)
                    .disabled(!canSave)
            }
        }
        .sheet(isPresented: $showLocationPicker) {
            NavigationStack {
                StationLocationPicker(coordinate: $draftCoordinate,
                                      stationName: trimmedName)
            }
        }
        .alert("无法保存", isPresented: $showError) {
            Button("好", role: .cancel) { }
        } message: {
            Text(errorMessage.L)
        }
        .alert(isEdit ? "删除这个驿站？" : "放弃添加？", isPresented: $showDeleteConfirm) {
            Button("删除", role: .destructive) {
                if let original = originalName { station.remove(named: original) }
                dismiss()
            }
            Button("取消", role: .cancel) { }
        } message: {
            Text(isEdit
                 ? "删除后，卡片将不再自动标注「\(originalName ?? "")」。"
                 : "当前编辑的内容不会被保存。")
        }
    }

    // MARK: 头部卡（图标 + 名称，2026-11-21 合并）

    private var headerCard: some View {
        HStack(spacing: 14) {
            // 🔴 2026-12-11 老大：驿站不再管图标 —— 图标统一去「设置 › 图标管理」里配，
            //    这里只**显示**当前这个名称的图标（图标库里配过就用它，否则首字兜底），
            //    不再有任何上传 / 更换入口。
            preview

            VStack(alignment: .leading, spacing: 6) {
                TextField(isEdit ? "驿站名称" : "如「XX便利店」", text: $name)
                    .font(.system(size: 17, weight: .medium))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                // 🔴 2026-12-09 老大：名称必须来自短信，这句话要在编辑页也讲一次，
                //    否则老用户改个名就悄悄失效了。
                Text("须与短信里的写法一致，否则识别不到")
                    .font(AppTheme.TypeScale.note)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

            }

            // 匹配文本（2026-12-11 老大）：名称只是显示用，真正去短信里比的是这里。
            // 多条用 `$$` 分隔，命中任一条就把驿站显示成上面的名称。
            VStack(alignment: .leading, spacing: 6) {
                Text("匹配文本")
                    .font(AppTheme.TypeScale.note)
                    .foregroundStyle(.secondary)

                TextField("短信里的原文，多条用 $$ 分隔", text: $matchText, axis: .vertical)
                    .lineLimit(2...4)
                    .font(AppTheme.TypeScale.body)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }

            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    /// 预览优先级：图标库里配过的图 > 当前名称兜底首字（首字实时跟着输入变）
    @ViewBuilder
    private var preview: some View {
        if let image = IconLibrary.iconImage(for: trimmedName) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 64 * 0.29, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 64 * 0.29, style: .continuous)
                        .stroke(.primary.opacity(0.10), lineWidth: 0.5)
                }
        } else if !trimmedName.isEmpty {
            CourierLogo(company: trimmedName, size: 64)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 64 * 0.29, style: .continuous)
                    .fill(AppTheme.accent.opacity(0.12))
                Image(systemName: "plus")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
            }
            .frame(width: 64, height: 64)
        }
    }

    // MARK: 驿站组（2026-11-21 开发者：点驿站就能快速分组）

    private var groupCard: some View {
        // 与内置驿站定位页共用同一份 Menu（2026-11-21 抽出组件）
        StationGroupMembershipRow(stationName: originalName ?? trimmedName)
    }

    // MARK: 位置（创建态与编辑态都显示，2026-11-17 老大）

    @ViewBuilder
    private var locationCard: some View {
        if isEdit {
            // 已保存的驿站：进定位设置页（读写位置表，还能调半径 / 启停提醒）
            NavigationLink {
                StationLocationEditor(stationName: originalName ?? "")
            } label: {
                locationRowLabel(title: "位置",
                                 summary: locationSummary,
                                 showsChevron: true)
            }
            .buttonStyle(.plain)
        } else {
            // 还没保存：先在草稿里选，保存时随驿站名一起落盘
            Button {
                showLocationPicker = true
            } label: {
                locationRowLabel(title: "位置（可选）",
                                 summary: draftLocationSummary,
                                 showsChevron: true)
            }
            .buttonStyle(.plain)
        }
    }

    private var draftLocationSummary: String {
        guard let c = draftCoordinate else { return "未设置，默认不填也可以" }
        return String(format: "已选 %.4f, %.4f", c.latitude, c.longitude)
    }

    private func locationRowLabel(title: String,
                                  summary: String,
                                  showsChevron: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "mappin.circle.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(AppTheme.violet)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 3) {
                Text(title.L)
                    .font(AppTheme.TypeScale.bodyMedium)
                    .foregroundStyle(.primary)
                Text(summary.L)
                    .font(AppTheme.TypeScale.note)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(AppTheme.TypeScale.rowSubtitle.weight(.semibold))
                    .foregroundStyle(.quaternary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    private var locationSummary: String {
        guard let original = originalName,
              let loc = locationStore.location(for: original) else {
            return "未设置"
        }
        return String(format: "%.5f, %.5f", loc.latitude, loc.longitude)
    }

    // MARK: 删除（仅编辑态）

    private var deleteButton: some View {
        Button {
            showDeleteConfirm = true
        } label: {
            Text("删除驿站")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Color.red.opacity(0.10),
                            in: .rect(cornerRadius: AppTheme.innerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: 保存

    private func save() {
        guard !trimmedName.isEmpty else {
            errorMessage = "名称不能为空"
            showError = true
            return
        }

        if let original = originalName {
            // 编辑：先改名（重名会失败并提示），再按新名存图
            if trimmedName != original {
                guard station.rename(original, to: trimmedName) else {
                    errorMessage = "名称与内置或已有驿站重复"
                    showError = true
                    return
                }
            }
            station.setMatchTexts(matchText, for: trimmedName)
        } else {
            // 添加：先建名，再存图
            guard station.add(trimmedName) else {
                errorMessage = "名称与内置或已有驿站重复"
                showError = true
                return
            }
            station.setMatchTexts(matchText, for: trimmedName)
            // 位置草稿：创建时选过就一起落盘
            if let c = draftCoordinate {
                StationLocationStore.shared.set(
                    StationLocation(latitude: c.latitude,
                                    longitude: c.longitude,
                                    radius: StationLocation.defaultRadius,
                                    enabled: true),
                    for: trimmedName)
            }
        }
        dismiss()
    }
}

// MARK: - 添加驿站 · 居中弹窗（2026-11-08 开发者定）

/// 参考系统 alert 版式：半透明蒙层 + 居中玻璃卡，两个胶囊按钮（取消 / 保存）。
/// 原来「添加驿站」是推入的独立页面，开发者要求改成弹窗，不再切换页面。
struct StationAddDialog: View {
    /// 传值 = 编辑这个驿站；nil = 新建。
    var editingName: String?
    var onDismiss: () -> Void

    @ObservedObject private var station = StationDirectory.shared

    @State private var name: String
    @State private var errorMessage: String?
    /// 创建时顺手选的位置（草稿）：保存时才随驿站名一起落盘
    @State private var draftCoordinate: CLLocationCoordinate2D?
    @State private var showLocationPicker = false
    @State private var showDeleteConfirm = false
    /// 匹配文本（用户原样的 `$$` 串）：短信中出现任一段就认成这个驿站
    @State private var matchText: String

    private var isEdit: Bool { editingName != nil }

    /// 新建时全空；编辑时把名称、图标、位置一起带进来。
    init(editingName: String? = nil, onDismiss: @escaping () -> Void) {
        self.editingName = editingName
        self.onDismiss = onDismiss
        _name = State(initialValue: editingName ?? "")
        _matchText = State(
            initialValue: editingName.map {
                StationCatalog.joinedMatchTexts(StationDirectory.shared.matchTexts(for: $0))
            } ?? "")
        if let editingName {
            if let saved = StationLocationStore.shared.location(for: editingName) {
                _draftCoordinate = State(
                    initialValue: CLLocationCoordinate2D(latitude: saved.latitude,
                                                         longitude: saved.longitude))
            }
        }
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(spacing: 18) {
            Text(isEdit ? "编辑驿站" : "添加驿站")
                .font(AppTheme.TypeScale.rowTitle.weight(.semibold))
                .padding(.top, 4)

            // 🔴 2026-12-11 老大：图标不在这里配了 —— 统一去「设置 › 图标管理」，
            //    这里只显示图标库给这个名称配的图（没配就首字兜底）。
            iconPreview

            VStack(alignment: .leading, spacing: 6) {
                TextField("驿站名称，如「XX便利店」", text: $name)
                    .font(AppTheme.TypeScale.body)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(Color(.tertiarySystemFill),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                // 🔴 2026-12-09 老大：必须把「名称要来自短信」这件事讲明白，
                //    否则用户会随手写一个「公司楼下」，然后永远匹配不上，还以为功能坏了。
                Text("须与短信里的写法一致，否则识别不到")
                    .font(AppTheme.TypeScale.note)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, 2)

                // 匹配文本（2026-12-11 老大）：名称只是显示用的，真正拿去短信里比的是这里。
                // 一条短信里常有多种写法（「菜鸟驿站甘州院子店（家佳福超市）」
                // /「甘州区滨河新区甘州院子南门家佳福超市」），所以允许多段、用 $$ 分隔。
                TextField("匹配文本，多条用 $$ 分隔（可选）",
                          text: $matchText,
                          axis: .vertical)
                    .lineLimit(1...3)
                    .font(AppTheme.TypeScale.body)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(Color(.tertiarySystemFill),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(.top, 6)
            }

            // 位置（可选，2026-11-17 老大）：创建时就能加，进页面即当前位置，想改就点地图
            locationRow

            // 所属组：仅编辑时出现（新建的驿站还没进任何组，没必要占位置）
            if isEdit, let editingName {
                StationGroupMembershipRow(stationName: editingName)
            }

            if let errorMessage {
                Text(errorMessage.L)
                    .font(AppTheme.TypeScale.note)
                    .foregroundStyle(AppTheme.pendingTint)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if isEdit {
                Button {
                    showDeleteConfirm = true
                } label: {
                    Text("删除驿站")
                        .font(AppTheme.TypeScale.body.weight(.medium))
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Color.red.opacity(0.10),
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 12) {
                dialogButton("取消", filled: false) { onDismiss() }
                dialogButton(isEdit ? "完成" : "保存", filled: true) { save() }
                    .disabled(trimmedName.isEmpty)
                    .opacity(trimmedName.isEmpty ? 0.5 : 1)
            }
        }
        .padding(20)
        .frame(maxWidth: 320)
        // 🔴 弹窗要**读得清**：玻璃太透会透出后面的品牌图标。
        //    用系统厚材质打底 + 细描边 + 阴影，观感与系统 alert 一致。
        .background {
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .fill(AppTheme.cardSurface)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .stroke(.primary.opacity(0.08), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.18), radius: 24, y: 10)
        .padding(.horizontal, 28)
        .alert("删除「\(editingName ?? "")」？", isPresented: $showDeleteConfirm) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) { deleteStation() }
        } message: {
            Text("图标、位置和所属组会一起清掉。已经收进 App 的取件记录不受影响。")
        }
        .sheet(isPresented: $showLocationPicker) {
            NavigationStack {
                StationLocationPicker(coordinate: $draftCoordinate,
                                      stationName: trimmedName)
            }
        }
    }

    /// 位置一行：进页面即当前位置，可清空（不设位置）。
    private var locationRow: some View {
        Button {
            showLocationPicker = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: draftCoordinate == nil
                      ? "mappin.slash" : "mappin.circle.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(draftCoordinate == nil
                                     ? Color.secondary : AppTheme.violet)

                Text(draftLocationSummary)
                    .font(AppTheme.TypeScale.body)
                    .foregroundStyle(draftCoordinate == nil ? .secondary : .primary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(AppTheme.TypeScale.note.weight(.semibold))
                    .foregroundStyle(.quaternary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Color(.tertiarySystemFill),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var draftLocationSummary: String {
        guard let c = draftCoordinate else { return "位置（可选）" }
        return String(format: "位置 %.4f, %.4f", c.latitude, c.longitude)
    }

    @ViewBuilder
    private var iconPreview: some View {
        ZStack {
            if let image = IconLibrary.iconImage(for: trimmedName) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 84, height: 84)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            } else if !trimmedName.isEmpty {
                CourierLogo(company: trimmedName, size: 84)
            } else {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(AppTheme.accent.opacity(0.12))
                    .frame(width: 84, height: 84)
                    .overlay {
                        Image(systemName: "plus")
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundStyle(AppTheme.accent)
                    }
            }
        }
    }

    private func dialogButton(_ title: String,
                              filled: Bool,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(AppTheme.TypeScale.body.weight(.semibold))
                .foregroundStyle(filled ? .white : .primary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .appGlass(.capsule,
                          tint: filled ? AppTheme.accent : nil,
                          interactive: true)
        }
        .buttonStyle(.plain)
    }

    private func save() {
        guard !trimmedName.isEmpty else { return }

        if let original = editingName {
            // 编辑：先改名（重名会失败并提示），再按新名存图
            if trimmedName != original {
                guard station.rename(original, to: trimmedName) else {
                    errorMessage = "名称与内置或已有驿站重复"
                    return
                }
            }
            station.setMatchTexts(matchText, for: trimmedName)
            writeDraftLocation()
        } else {
            guard station.add(trimmedName) else {
                errorMessage = "名称与内置或已有驿站重复"
                return
            }
            station.setMatchTexts(matchText, for: trimmedName)
            writeDraftLocation()
        }
        onDismiss()
    }

    /// 删掉这个驿站：图标、位置、组关系一起清。
    private func deleteStation() {
        guard let editingName else { return }
        StationLocationStore.shared.remove(named: editingName)
        StationIdentity.remove(editingName)
        station.remove(named: editingName)
        onDismiss()
    }

    /// 创建时选过位置就一起落盘（2026-11-17 老大）。
    /// 点了「位置」就是要提醒，所以直接 `enabled: true`；全局开关 / 权益 /
    /// 权限任一不满足时 `syncRegions()` 自己会跳过，不会偷偷起围栏。
    private func writeDraftLocation() {
        guard let c = draftCoordinate else { return }
        StationLocationStore.shared.set(
            StationLocation(latitude: c.latitude,
                            longitude: c.longitude,
                            radius: StationLocation.defaultRadius,
                            enabled: true),
            for: trimmedName)
    }
}
