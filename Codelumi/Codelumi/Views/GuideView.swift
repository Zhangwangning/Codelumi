import SwiftUI

// MARK: - Codelumi 指南
//
// 版式照 Apple《iPhone 使用手册》：白底、不用卡片、大标题 + 17pt 正文 + 通栏分隔线。
// 内容复用 `FAQModel.groups`（`SettingsHelpAbout.swift`），一份文本三种壳子。
//
// 🔴 层级与返回（2026-12-12 老大反复强调，别再改回去）：
//    指南内部**不用 NavigationStack 逐层 push**，而是用一个容器持有「现在在看哪一章/哪一条」。
//    原因：从快速目录跳某一条时，push 出来的栈会变成「原来的页面 → 章 → 条目」，
//    按返回会退回「跳转之前的那个页面」，而老大要的是**上级页面**：
//        条目 → 它的章 → 指南目录
//    所以：条目页返回 = 章页；章页返回 = 目录；目录返回 = 系统返回（回到设置里的入口）。
//    每页左上角给自绘返回按钮，标题写清返回到哪（「目录」/章名）。

struct GuideContainerView: View {
    /// 当前在看的章（nil = 停在目录首页）
    @State private var groupID: String?
    /// 当前在看的条目（nil = 停在章页）
    @State private var itemID: String?

    @Environment(\.dismiss) private var dismiss

    init() {
        #if DEBUG
        // 截图脚手架：命令行点不到列表，只能直渲某一章 / 某一条
        let env = ProcessInfo.processInfo.environment
        if let topic = env["GUIDE_TOPIC"], let picked = GuideContainerView.topic(withID: topic) {
            _groupID = State(initialValue: picked.0.id)
            _itemID = State(initialValue: picked.1.id)
        } else if let chapter = env["GUIDE_CHAPTER"],
                  GuideContainerView.chapter(withID: chapter) != nil {
            _groupID = State(initialValue: chapter)
        }
        #endif
    }

    private var groups: [FAQGroup] { FAQModel().groups }

    private var group: FAQGroup? {
        guard let groupID else { return nil }
        return groups.first { $0.id == groupID }
    }

    private var item: FAQItem? {
        guard let itemID else { return nil }
        return group?.items.first { $0.id == itemID }
    }

    var body: some View {
        content
            .background(AppTheme.pageBackground)
            .toolbar { backToolbar }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(true)
            .guideTOCToolbar { request in
                // 快速目录：一次落到目标（章或条目），返回仍按层级走
                groupID = request.groupID
                itemID = request.itemID
            }
    }

    @ViewBuilder
    private var content: some View {
        if let group, let item {
            GuideTopicPage(group: group, item: item,
                           onOpenChapter: { itemID = nil },
                           onOpenTopic: { targetGroup, targetItem in
                               groupID = targetGroup
                               itemID = targetItem
                           })
            .id(item.id)
        } else if let group {
            GuideChapterPage(group: group,
                             onOpenChapter: { itemID = nil },
                             onOpenTopic: { id in itemID = id })
        } else {
            GuideHomePage(groups: groups,
                          onOpenChapter: { id in
                              groupID = id
                              itemID = nil
                          },
                          onOpenTopic: { targetGroup, targetItem in
                              groupID = targetGroup
                              itemID = targetItem
                          })
        }
    }

    // MARK: 返回

    @ToolbarContentBuilder
    private var backToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            if item != nil {
                backButton(title: group?.title ?? "目录") { itemID = nil }
            } else if let group {
                backButton(title: "目录") { groupID = nil; itemID = nil }
                    .accessibilityLabel("返回目录")
                    .id(group.id)
            } else {
                backButton(title: "返回") { dismiss() }
            }
        }
    }

    private func backButton(title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: "chevron.leading")
                    .font(.system(size: 15, weight: .semibold))
                Text(title)
                    .font(.system(size: 17))
                    .lineLimit(1)
            }
        }
        .accessibilityLabel("返回\(title)")
    }
}

// MARK: - 目录（首页）

private struct GuideHomePage: View {
    let groups: [FAQGroup]
    let onOpenChapter: (String) -> Void
    let onOpenTopic: ((String, String)) -> Void

    @State private var query = ""

    private var hits: [(group: FAQGroup, items: [FAQItem])] {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return [] }
        return groups.compactMap { group in
            let matched = group.items.filter {
                $0.question.localizedCaseInsensitiveContains(keyword)
                    || $0.answer.localizedCaseInsensitiveContains(keyword)
            }
            return matched.isEmpty ? nil : (group, matched)
        }
    }

    private var isSearching: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                if isSearching { searchResults } else { contents }
                footer
            }
            .padding(.horizontal, AppTheme.hInset)
            .padding(.bottom, 48)
            .frame(maxWidth: AppTheme.contentMaxWidth)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Codelumi 指南")
                .font(.system(size: 34, weight: .bold))
            Text("Codelumi \(AppVersion.display)")
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
            searchField
                .padding(.top, 10)
                .padding(.bottom, 4)
            Text("按功能整理的使用说明和常见问题。")
                .font(.system(size: 17))
                .foregroundStyle(.secondary)
                .lineSpacing(6)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 8)
        .padding(.bottom, 26)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16))
                .foregroundStyle(.secondary)
            TextField("搜索指南", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 17))
                .submitLabel(.search)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空搜索")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .modifier(GuideSearchChrome())
    }

    private var contents: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("目录")
                .font(.system(size: 22, weight: .semibold))
                .padding(.top, 28)
                .padding(.bottom, 14)
            ForEach(groups) { group in
                Button {
                    onOpenChapter(group.id)
                } label: {
                    row(group.title, tint: .primary)
                }
                .buttonStyle(.plain)
                Divider()
            }
        }
    }

    private var searchResults: some View {
        VStack(alignment: .leading, spacing: 0) {
            if hits.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("没有匹配的条目")
                        .font(.system(size: 17, weight: .semibold))
                    Text("换个词试试，比如「图标」「小组件」「自动化」。")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 24)
            } else {
                ForEach(Array(hits.enumerated()), id: \.element.group.id) { _, section in
                    Text(section.group.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.top, 18)
                        .padding(.bottom, 2)
                    ForEach(section.items) { item in
                        Button {
                            onOpenTopic((section.group.id, item.id))
                        } label: {
                            row(item.question, tint: .primary)
                        }
                        .buttonStyle(.plain)
                        Divider()
                    }
                }
            }
        }
    }

    private func row(_ title: String, tint: Color) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 17))
                .foregroundStyle(tint)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Image(systemName: "chevron.forward")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 13)
        .contentShape(Rectangle())
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider().padding(.vertical, 24)
            Text("没找到想要的答案？到「帮助与反馈 › 咨询或反馈」直接发给开发者。")
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
                .lineSpacing(5)
        }
    }
}

// MARK: - 章页

private struct GuideChapterPage: View {
    let group: FAQGroup
    let onOpenChapter: () -> Void
    let onOpenTopic: (String) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(group.title)
                    .font(.system(size: 30, weight: .bold))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 18)

                ForEach(group.items) { item in
                    Button {
                        onOpenTopic(item.id)
                    } label: {
                        HStack(spacing: 12) {
                            Text(item.question)
                                .font(.system(size: 17))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.forward")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 13)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider()
                }
            }
            .padding(.horizontal, AppTheme.hInset)
            .padding(.top, 6)
            .padding(.bottom, 48)
            .frame(maxWidth: AppTheme.contentMaxWidth)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - 条目页

private struct GuideTopicPage: View {
    let group: FAQGroup
    let item: FAQItem
    let onOpenChapter: () -> Void
    let onOpenTopic: (String, String) -> Void
    @Environment(\.displayScale) private var displayScale

    private var related: [FAQItem] {
        group.items.filter { $0.id != item.id }
    }

    private var paragraphs: [String] {
        item.answer
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(item.question)
                    .font(.system(size: 30, weight: .bold))
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 22)

                VStack(alignment: .leading, spacing: 18) {
                    ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, text in
                        Text(text)
                            .font(.system(size: 17))
                            .foregroundStyle(.primary.opacity(0.86))
                            .lineSpacing(7)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                if !item.images.isEmpty {
                    VStack(spacing: 22) {
                        ForEach(item.images) { shot in
                            VStack(spacing: 8) {
                                Image(shot.asset)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxWidth: .infinity)
                                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                                            .strokeBorder(Color.primary.opacity(0.10),
                                                          lineWidth: 1 / max(displayScale, 1))
                                    )
                                    .accessibilityLabel(shot.caption)

                                Text(shot.caption)
                                    .font(.system(size: 13))
                                    .foregroundStyle(.secondary)
                                    .lineSpacing(3)
                                    .multilineTextAlignment(.center)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity)
                            }
                        }
                    }
                    .padding(.top, 24)
                }

                if !related.isEmpty {
                    Divider().padding(.vertical, 28)
                    Text("另请参阅")
                        .font(.system(size: 20, weight: .semibold))
                        .padding(.bottom, 4)
                    ForEach(related) { other in
                        Button {
                            onOpenTopic(group.id, other.id)
                        } label: {
                            HStack(spacing: 12) {
                                Text(other.question)
                                    .font(.system(size: 17))
                                    .foregroundStyle(AppTheme.accent)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.forward")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(AppTheme.accent.opacity(0.5))
                            }
                            .padding(.vertical, 11)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Divider()
                    }
                }

                Button(action: onOpenChapter) {
                    Text("回到「\(group.title)」")
                        .font(.system(size: 17))
                        .foregroundStyle(AppTheme.accent)
                        .padding(.vertical, 11)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, AppTheme.hInset)
            .padding(.top, 6)
            .padding(.bottom, 48)
            .frame(maxWidth: AppTheme.contentMaxWidth)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - 搜索框材质

/// 搜索框用 iOS 原生液态玻璃（iOS 26+）；更早的系统退回系统灰底。
private struct GuideSearchChrome: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: .capsule)
        } else {
            content.background(Color(.secondarySystemFill),
                               in: Capsule(style: .continuous))
        }
    }
}

// MARK: - 每页的「目录」按钮 + 快速目录弹页

private struct GuideTOCToolbar: ViewModifier {
    /// 目录里点了章 / 条目 —— 由容器接住并切换当前页
    let onJump: (GuideRequest) -> Void

    @State private var showingTOC = GuideTOCToolbar.initiallyOpen

    static var initiallyOpen: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.environment["GUIDE_TOC"] == "1"
        #else
        return false
        #endif
    }

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    // 目录弹出来时不再显示这个按钮（否则盖在弹页上）
                    if !showingTOC {
                        Button {
                            showingTOC = true
                        } label: {
                            Label("目录", systemImage: "list.bullet")
                                .labelStyle(.titleAndIcon)
                        }
                        .accessibilityLabel("目录")
                    }
                }
            }
            .sheet(isPresented: $showingTOC) {
                NavigationStack {
                    GuideTOCSheet(onJump: onJump)
                }
            }
    }
}

extension View {
    func guideTOCToolbar(onJump: @escaping (GuideRequest) -> Void) -> some View {
        modifier(GuideTOCToolbar(onJump: onJump))
    }
}

/// 快速目录里点了什么：章，或章里的某一条
struct GuideRequest: Identifiable, Hashable {
    let groupID: String
    /// nil = 只打开整章
    let itemID: String?
    var id: String { groupID + "/" + (itemID ?? "") }
}

private struct GuideTOCSheet: View {
    let onJump: (GuideRequest) -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = FAQModel()

    /// 已展开的章（可同时展开多章）
    @State private var expanded: Set<String> = GuideTOCSheet.initiallyExpanded

    static var initiallyExpanded: Set<String> {
        #if DEBUG
        let raw = ProcessInfo.processInfo.environment["GUIDE_TOC_EXPAND"] ?? ""
        return Set(raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty })
        #else
        return []
        #endif
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(model.groups) { group in
                    chapterSection(group)
                    Divider()
                }
            }
            .padding(.horizontal, AppTheme.hInset)
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .background(AppTheme.pageBackground)
        .navigationTitle("目录")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("完成") { dismiss() }
            }
        }
    }

    /// 章名点了只展开/收起子目录；条目点了才跳正文（老大 2026-12-12 定的交互）
    @ViewBuilder
    private func chapterSection(_ group: FAQGroup) -> some View {
        let open = expanded.contains(group.id)

        Button {
            withAnimation(.snappy(duration: 0.22)) {
                if open { expanded.remove(group.id) } else { expanded.insert(group.id) }
            }
        } label: {
            HStack(spacing: 12) {
                Text(group.title)
                    .font(.system(size: 17))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Image(systemName: "chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(open ? 180 : 0))
            }
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(open ? "收起\(group.title)" : "展开\(group.title)")

        if open {
            VStack(alignment: .leading, spacing: 0) {
                // 章名本身也能点进去看整章
                Button {
                    onJump(GuideRequest(groupID: group.id, itemID: nil))
                    dismiss()
                } label: {
                    HStack(spacing: 10) {
                        Text("浏览整章")
                            .font(.system(size: 15))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.forward")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.leading, 4)
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                ForEach(group.items) { item in
                    Button {
                        onJump(GuideRequest(groupID: group.id, itemID: item.id))
                        dismiss()
                    } label: {
                        HStack(spacing: 10) {
                            Text(item.question)
                                .font(.system(size: 15))
                                .foregroundStyle(AppTheme.accent)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.forward")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(AppTheme.accent.opacity(0.4))
                        }
                        .padding(.leading, 4)
                        .padding(.vertical, 9)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.bottom, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - 按 id 查章 / 条目（脚手架与跳转共用）

extension GuideContainerView {
    static func chapter(withID id: String) -> FAQGroup? {
        FAQModel().groups.first { $0.id == id }
    }

    static func topic(withID id: String) -> (FAQGroup, FAQItem)? {
        for group in FAQModel().groups {
            if let item = group.items.first(where: { $0.id == id }) {
                return (group, item)
            }
        }
        return nil
    }
}
