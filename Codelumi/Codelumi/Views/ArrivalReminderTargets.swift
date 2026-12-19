import SwiftUI

// MARK: - 到达提醒：可选地点列表（2026-12-15）
//
// 地点来源：
//   ① 图标管理里的驿站 / 快递柜（内置 + 自定义，名称与图标都从这里取）；
//   ② 自定义规则集里驿站 / 快递柜的规则（匹配文本规则与直接添加合并组）；
//   ③ 兼容旧数据：已经设过位置、但不在上面两处的名称，继续列出来，避免无处可改。
//
// 图标只从图标管理读取（`CourierLogo` 的单一出口），规则里不另存图标。

private enum ArrivalTargetOrigin: Hashable {
    case icon
    case rule(members: Int?)   // members == nil 表示文本规则；否则是合并组
    case legacy
}

private struct ArrivalReminderTarget: Identifiable, Hashable {
    let name: String
    let category: RuleCategory
    let origin: ArrivalTargetOrigin

    var id: String { "\(category.rawValue):\(name)" }

    var subtitle: String? {
        switch origin {
        case .icon:
            return nil
        case .rule(let members):
            if let members { return "合并 \(members) 个" }
            return "自定义规则"
        case .legacy:
            return "已设置位置"
        }
    }
}

private enum ArrivalTargetCatalog {

    static func targets() -> [ArrivalReminderTarget] {
        var byName: [String: ArrivalReminderTarget] = [:]

        // ① 图标管理：内置 + 自定义
        for iconCategory in [IconCategory.station, .locker] {
            let ruleCategory: RuleCategory = iconCategory == .station ? .station : .locker
            let names = IconLibrary.builtinNames(in: iconCategory)
                .union(Set(IconLibrary.entries(in: iconCategory).map(\.name)))
            for name in names where !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
                byName[clean] = ArrivalReminderTarget(name: clean,
                                                      category: ruleCategory,
                                                      origin: .icon)
            }
        }

        // ② 自定义规则集：驿站 / 快递柜规则
        for rule in AddressRuleStore.all where rule.category == .station || rule.category == .locker {
            let clean = rule.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { continue }
            let members = rule.matchMode == .members
                ? AddressRuleStore.normalizedMembers(rule.members).count
                : nil
            byName[clean] = ArrivalReminderTarget(name: clean,
                                                  category: rule.category,
                                                  origin: .rule(members: members))
        }

        // ③ 旧数据兜底：已经设过位置的其它名称
        for name in StationLocationStore.shared.configuredNames {
            let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, byName[clean] == nil else { continue }
            let isLocker = IconLibrary.builtinNames(in: .locker).contains(clean)
                || IconLibrary.entries(in: .locker).contains(where: { $0.name == clean })
            byName[clean] = ArrivalReminderTarget(name: clean,
                                                  category: isLocker ? .locker : .station,
                                                  origin: .legacy)
        }

        return byName.values.sorted {
            if $0.category != $1.category { return $0.category == .station }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
}

/// 位置管理：到达提醒里可配置的驿站 / 快递柜统一列表。
struct ArrivalReminderTargetView: View {

    @ObservedObject private var locationStore = StationLocationStore.shared
    @ObservedObject private var iconRevision = IconRevision.shared
    @State private var query = ""
    @State private var refresh = 0

    private var allTargets: [ArrivalReminderTarget] {
        _ = refresh
        return ArrivalTargetCatalog.targets()
    }

    private var filteredTargets: [ArrivalReminderTarget] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return allTargets }
        return allTargets.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }

    private var stationTargets: [ArrivalReminderTarget] {
        filteredTargets.filter { $0.category == .station }
    }

    private var lockerTargets: [ArrivalReminderTarget] {
        filteredTargets.filter { $0.category == .locker }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("搜索驿站或快递柜", text: $query)
                    .font(AppTheme.TypeScale.rowTitle)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .appGlass(.capsule)

            if !stationTargets.isEmpty {
                SettingsGroup(title: "驿站") {
                    targetRows(stationTargets)
                }
            }

            if !lockerTargets.isEmpty {
                SettingsGroup(title: "快递柜") {
                    targetRows(lockerTargets)
                }
            }

            if filteredTargets.isEmpty {
                Text("没有找到")
                    .font(AppTheme.TypeScale.rowSubtitle)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
            }
        }
        .onAppear { refresh += 1 }
        .onReceive(NotificationCenter.default.publisher(for: .iconLibraryChanged)) { _ in
            refresh += 1
        }
    }

    @ViewBuilder
    private func targetRows(_ targets: [ArrivalReminderTarget]) -> some View {
        ForEach(Array(targets.enumerated()), id: \.element.id) { index, target in
            if index > 0 {
                SettingsDivider(style: .plain)
            }
            NavigationLink {
                StationLocationEditor(stationName: target.name)
            } label: {
                targetRow(target)
            }
            .buttonStyle(.plain)
        }
    }

    private func targetRow(_ target: ArrivalReminderTarget) -> some View {
        let location = locationStore.location(for: target.name)
        let enabled = location?.enabled == true
        let status: String = {
            if location == nil { return "未设置" }
            return enabled ? "已开启" : "已关闭"
        }()

        return HStack(spacing: 12) {
            CourierLogo(company: target.name, size: 30, showsShadow: false)

            VStack(alignment: .leading, spacing: 2) {
                Text(target.name)
                    .font(AppTheme.TypeScale.rowTitle)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let subtitle = target.subtitle {
                    Text(subtitle)
                        .font(AppTheme.TypeScale.rowSubtitle)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            Text(status)
                .font(AppTheme.TypeScale.rowSubtitle)
                .foregroundStyle(enabled ? AppTheme.doneTint : .secondary)

            Image(systemName: "chevron.right")
                .font(AppTheme.TypeScale.rowSubtitle.weight(.semibold))
                .foregroundStyle(.quaternary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 48)
        .contentShape(.rect)
    }
}

/// 通知 › 到达提醒 › 位置管理二级页。
struct ArrivalLocationManagementView: View {

    var body: some View {
        ScrollView {
            ArrivalReminderTargetView()
                .padding(.horizontal, AppTheme.hInset)
                .padding(.top, 14)
                .padding(.bottom, 60)
        }
        .background(AppTheme.pageBackground)
        .navigationTitle("位置管理")
        .navigationBarTitleDisplayMode(.inline)
        .cloaksTabBar()
    }
}
