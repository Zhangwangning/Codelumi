import SwiftUI
import WidgetKit

// MARK: - 「所属驿站组」（2026-12-15）
//
// 到达提醒 › 位置管理 › XX驿站 › 所属
//   · 这里的组不再读旧的驿站管理组，而是直接读自定义规则集里
//     「驿站 / 快递柜」分类下、使用「直接添加」合并出的规则；
//   · 选中组 = 把当前驿站加入该规则 members；选「不归组」= 从这些规则里移除；
//   · 点「新建驿站组…」直接复用自定义规则集的添加页，并预选当前驿站、锁定直接添加模式。
//   · 图标仍然只从图标管理读取，规则本身不存图标。

struct RuleGroupMembershipRow: View {

    let stationName: String
    var showsHeader: Bool = true

    @StateObject private var model = AddressRuleStoreModel()
    @State private var showCreate = false

    private var cleanName: String {
        stationName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var ruleCategory: RuleCategory {
        if IconLibrary.builtinNames(in: .locker).contains(cleanName)
            || IconLibrary.entries(in: .locker).contains(where: { $0.name == cleanName }) {
            return .locker
        }
        if let rule = AddressRuleStore.all.first(where: {
            $0.title == cleanName && ($0.category == .station || $0.category == .locker)
        }) {
            return rule.category
        }
        return .station
    }

    private var groups: [AddressRule] {
        model.rules.filter { rule in
            guard rule.matchMode == .members,
                  rule.category == .station || rule.category == .locker else { return false }
            return rule.category == ruleCategory
        }
    }

    private var currentGroups: [AddressRule] {
        groups.filter { AddressRuleStore.normalizedMembers($0.members).contains(cleanName) }
    }

    private var currentGroupName: String {
        switch currentGroups.count {
        case 0: return "不归组"
        case 1: return currentGroups[0].title
        default: return "多个组"
        }
    }

    private var headerTitle: String {
        ruleCategory == .locker ? "快递柜组" : "驿站组"
    }

    var body: some View {
        Group {
            if showsHeader {
                SettingsGroup(title: headerTitle) { row }
            } else {
                row
            }
        }
        .task(id: stationName) { model.reload() }
        #if DEBUG
        .onAppear {
            if ProcessInfo.processInfo.environment["RULE_GROUP_NEW"] == "1" {
                showCreate = true
            }
        }
        #endif
        .onChange(of: showCreate) { _, isPresented in
            if !isPresented { model.reload() }
        }
        .sheet(isPresented: $showCreate) {
            NavigationStack {
                CustomRuleEditorPage(
                    rule: nil,
                    category: ruleCategory,
                    store: model,
                    preferredMatchMode: .members,
                    initialMembers: [cleanName],
                    pageTitle: ruleCategory == .locker ? "新建快递柜组" : "新建驿站组"
                )
            }
        }
    }

    private var row: some View {
        SettingsPlainRow(title: "所属") {
            Menu {
                Button {
                    assign(nil)
                } label: {
                    Label("不归组", systemImage: currentGroups.isEmpty ? "checkmark" : "")
                }
                if !groups.isEmpty {
                    Divider()
                    ForEach(groups) { group in
                        Button {
                            assign(group.id)
                        } label: {
                            Label(group.title,
                                  systemImage: currentGroups.contains(where: { $0.id == group.id }) ? "checkmark" : "")
                        }
                    }
                }
                Divider()
                Button {
                    showCreate = true
                } label: {
                    Label("新建驿站组…", systemImage: "plus")
                }
            } label: {
                SettingsValueLabel(text: currentGroupName)
            }
        }
    }

    // MARK: 动作

    /// 一个驿站只归一个「直接添加」组：选新组时从其它直接添加规则的 members 里移除，
    /// 原有文本匹配规则完全不动。
    private func assign(_ groupID: UUID?) {
        guard !cleanName.isEmpty else { return }
        var all = AddressRuleStore.all
        for index in all.indices {
            guard all[index].matchMode == .members,
                  all[index].category == .station || all[index].category == .locker else { continue }
            var members = AddressRuleStore.normalizedMembers(all[index].members)
            if all[index].id == groupID {
                if !members.contains(cleanName) { members.append(cleanName) }
            } else {
                members.removeAll { $0 == cleanName }
            }
            all[index].members = members
        }
        model.save(all)
        WidgetCenter.shared.reloadAllTimelines()
        model.reload()
    }
}
