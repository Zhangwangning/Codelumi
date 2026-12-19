import SwiftUI

// MARK: - 驿站选择（系统 sheet + 原生搜索）
//
// 2026-12-13 老大：从"气泡式自绘面板"换成**系统 sheet + `.searchable`**。
// 理由：驿站可能有几十个，气泡面板里既没有搜索、也不好滚；系统 sheet 自带
// 搜索栏、工具条、滚动回弹与液态玻璃，比自绘更像 iOS。
//
// 语义不变：`onPick(nil, nil)` = 恢复自动识别；`onPick(nil, groupID)` = 选组；
// `onPick(name, nil)` = 选具体驿站。

struct StationPickerSheet: View {
    /// 当前手工指定的驿站（nil = 走自动识别）
    let stationOverride: String?
    /// 当前手工指定的组（nil = 未指定）
    let groupOverride: String?
    /// 是否有任何手工指定（决定「自动识别」那一项是否打勾）
    let isManual: Bool
    let groups: [StationGroup]
    let stations: [String]
    /// (station, groupID) —— station 非 nil 表示选具体驿站，groupID 非 nil 表示选组
    let onPick: (_ station: String?, _ groupID: String?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var shownGroups: [StationGroup] {
        guard !trimmedQuery.isEmpty else { return groups }
        return groups.filter { $0.name.localizedCaseInsensitiveContains(trimmedQuery) }
    }

    private var shownStations: [String] {
        guard !trimmedQuery.isEmpty else { return stations }
        return stations.filter { $0.localizedCaseInsensitiveContains(trimmedQuery) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    pick(title: "自动识别", isOn: !isManual) {
                        onPick(nil, nil)
                        dismiss()
                    }
                }

                if !shownGroups.isEmpty {
                    Section("驿站组") {
                        ForEach(shownGroups) { group in
                            pick(title: group.name, isOn: groupOverride == group.id) {
                                onPick(nil, group.id)
                                dismiss()
                            }
                        }
                    }
                }

                if !shownStations.isEmpty {
                    Section("驿站") {
                        ForEach(shownStations, id: \.self) { name in
                            pick(title: name, isOn: stationOverride == name) {
                                onPick(name, nil)
                                dismiss()
                            }
                        }
                    }
                }
            }
            .searchable(text: $query,
                        placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "搜索驿站或驿站组")
            .navigationTitle("选择驿站")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("取消") { dismiss() }
                }
            }
            .overlay {
                if shownGroups.isEmpty && shownStations.isEmpty {
                    ContentUnavailableView.search(text: trimmedQuery)
                }
            }
        }
    }

    /// 一行：标题在左、选中打勾在右（List 里的原生单选样式）
    private func pick(title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 8)

                if isOn {
                    Image(systemName: "checkmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
