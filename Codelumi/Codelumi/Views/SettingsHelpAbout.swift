import SwiftUI
import MessageUI

// MARK: ============================================================================
// 设置的两个二级页：帮助与反馈 / 关于（2026-10-31 重构）
//
// 参考了几款成熟 App 的设置页（VidHub、APTV、iCost、Scripting），共同点是：
//   · 根页面只放入口，**细节全部下沉到二级页**；
//   · 「帮助与反馈」「关于」各占一页，不在根页面铺开；
//   · 二级页底部固定一行小字：版本号。
// 我们原来把版本历史、反馈、两份法律文档全排在根页面，越加越长，
// 这一版按上面的结构拆开。
// ============================================================================

// MARK: - 帮助与反馈

struct HelpCenterView: View {
    /// 宽屏分栏下由外层传入「切换详情列」的能力（`pane = …`）。
    /// push 在常驻详情列里不落地，切 pane 是唯一可靠的做法。
    var openPane: ((SettingsPane) -> Void)? = nil

    @StateObject private var feedback = FeedbackModel()
    @State private var showClearConfirm = false
    @State private var showCleared = false
    // 🔴 2026-11-07：分栏布局（Duo 展开 / iPad）里，这个页是 NavigationSplitView 的
    //    详情列，直接放 `NavigationLink` 有时点不动（push 不落地）。
    //    改成显式状态 + `navigationDestination(isPresented:)`，两种布局都能进。
    @State private var showTraining = false
    /// 常见问题独立页（2026-11-24 老大要求：单独成页，不再内嵌）
    @State private var showFAQ = false
    @State private var showContact = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                VStack(spacing: 0) {
                    Button {
                        DiagnosticsLog.record("feedback", "open")
                        feedback.startMail(includeLog: feedback.includeLog)
                    } label: {
                        SettingsRow(symbol: "envelope.fill", title: "咨询或反馈",
                                    showsChevron: false,
                                    tint: AppTheme.doneTint)
                    }
                    .buttonStyle(.plain)

                    SettingsDivider()

                    // 常见问题（2026-11-24 老大：独立成页，放在「咨询或反馈」下面）
                    Button {
                        DiagnosticsLog.record("help", "tap-faq")
                        if let openPane { openPane(.faq) } else { showFAQ = true }
                    } label: {
                        SettingsRow(symbol: "book.closed.fill", title: "Codelumi 指南",
                                    tint: AppTheme.sky)
                    }
                    .buttonStyle(.plain)
                    .contentShape(Rectangle())

                    SettingsDivider()

                    // 诊断日志导出：直接走系统分享（可存文件、发给任何人）
                    ShareLink(item: DiagnosticsLog.exportText()) {
                        SettingsRow(symbol: "doc.badge.arrow.up.fill",
                                    title: "导出诊断日志",
                                    showsChevron: false,
                                    tint: AppTheme.sky)
                    }
                    .buttonStyle(.plain)

                    SettingsDivider()

                    // 🔴 2026-12-11 晚 老大：「帮助改进Codelumi 删掉吧，有了自定义规则集，
                    //    这就没多大意义了」。入口撤掉；`TrainingDataView` 与 `.trainingSamples`
                    //    路由仍在（老版本跳转不炸），但没有界面入口了。
                    SettingsDivider()

                    // 联系方式（2026-11-01 从「关于」移到这里：它属于"找我们"，不是"关于产品"）
                    Button {
                        DiagnosticsLog.record("help", "tap-contact")
                        if let openPane { openPane(.contactInfo) } else { showContact = true }
                    } label: {
                        SettingsRow(symbol: "at", title: "联系方式",
                                    tint: AppTheme.indigo)
                    }
                    .buttonStyle(.plain)
                }
                .settingsCard()

                VStack(spacing: 0) {
                    // 🔴 2026-11-08 开发者：设置行只留标题，说明统一放页面底部
                    Toggle(isOn: $feedback.includeLog) {
                        Text("反馈时附带诊断日志")
                            .font(AppTheme.TypeScale.rowTitle)
                    }
                    .tint(AppTheme.accent)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
                .settingsCard()

                VStack(spacing: 0) {
                    Button {
                        showClearConfirm = true
                    } label: {
                        SettingsRow(symbol: "trash.fill", title: "清除诊断日志",
                
                                    showsChevron: false,
                                    tint: AppTheme.pendingTint)
                    }
                    .buttonStyle(.plain)
                }
                .settingsCard()
                // 🔴 2026-11-22 开发者：与「反馈」页同一句，去掉过程描述。
                Text("日志只存本机，点发送才随邮件送出。")
                    .font(AppTheme.TypeScale.note)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
            .padding(.horizontal, AppTheme.hInset)
            .padding(.top, 12)
            .padding(.bottom, 40)
            .frame(maxWidth: AppTheme.contentMaxWidth)
            .frame(maxWidth: .infinity)
        }
        .background(AppTheme.pageBackground)
        .navigationTitle("帮助与反馈")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $feedback.showComposer) {
            MailComposeView(subject: feedback.composerSubject,
                            body: feedback.composerBody,
                            attachment: feedback.composerAttachment) {
                feedback.showComposer = false
            }
        }
        .overlay(alignment: .bottom) { feedbackToast }
        // 🔴 2026-11-07：push 在宽屏详情列里两种写法都点不动（NavigationLink、navigationDestination），
        //    改成 sheet —— 与导航栈无关，两种布局都一定能打开。
        .sheet(isPresented: $showTraining) {
            NavigationStack { TrainingDataView() }
        }
        .sheet(isPresented: $showContact) {
            NavigationStack { ContactView() }
        }
        // 2026-12-11 晚 老大：常见问题改成独立页，不再从底部弹起
        .navigationDestination(isPresented: $showFAQ) {
            GuideContainerView()
        }
        .alert("清除诊断日志？", isPresented: $showClearConfirm) {
            Button("取消", role: .cancel) {}
            Button("清除", role: .destructive) {
                DiagnosticsLog.clear()
                DiagnosticsLog.record("diagnostics", "cleared")
                withAnimation { showCleared = true }
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    withAnimation { showCleared = false }
                }
            }
        } message: {
            Text("只删除本机日志，取件记录不受影响。")
        }
    }

    @ViewBuilder private var feedbackToast: some View {
        if showCleared {
            Text("诊断日志已清除")
                .font(AppTheme.TypeScale.rowSubtitle.weight(.medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .appGlass(.capsule)
                .padding(.bottom, 24)
                .transition(.opacity)
        } else if feedback.showFallback {
            Text("邮件 App 不可用，邮箱已复制到剪贴板")
                .font(AppTheme.TypeScale.rowSubtitle.weight(.medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .appGlass(.capsule)
                .padding(.bottom, 24)
                .transition(.opacity)
        }
    }
}

// ⚠️ 2026-11-22：原 `AboutView`（四条事实卡 + 隐私/条款 + 版本历史 + 声明）整段删除 ——
//    它没有任何入口（`case "about"` 早已指向「关于 Codelumi」菜单页），
//    内容（尤其「没有广告」那一行）已搬进 `AboutCodelumiView`，避免同一段话两处各写一遍。

// MARK: - 二级页共用页脚

/// 版本号页脚。参考里这几个 App 都把它固定在二级页底部。
///
/// 页脚只显示版本号；Codelumi 是离线单机 App，不展示其他信息。
struct PageFooter: View {
    var body: some View {
        VStack(spacing: 4) {
            Text("Codelumi \(AppVersion.display)")
        }
        .font(AppTheme.TypeScale.note)
        .foregroundStyle(.tertiary)
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
    }
}



// MARK: - 常见问题（2026-11-24）

/// 一条问答。`answer` 里换行用 `\n`，展示时分段。
struct FAQItem: Identifiable, Hashable {
    let id: String
    let question: String
    let answer: String
    var images: [FAQImage] = []
}

/// 指南条目附带的说明截图。`asset` 指向 Asset Catalog 中的图片资源。
struct FAQImage: Identifiable, Hashable {
    let asset: String
    let caption: String
    var id: String { asset }
}

struct FAQGroup: Identifiable {
    let id: String
    /// 分组标题（2026-12-11 晚 老大：常见问题要按类别聚合，不是一长串）
    let title: String
    let items: [FAQItem]
}

@MainActor
final class FAQModel: ObservableObject {
    /// 展开项 id。默认全收起 —— 一屏能扫完全部问题，比默认摊开更省事。
    @Published var expanded: Set<String> = []

    init() {
        // 截图脚手架：`FAQ_EXPANDED=1` 全部展开（命令行点不了行）
        if BuildFlags.scaffoldsEnabled,
           ProcessInfo.processInfo.environment["FAQ_EXPANDED"] == "1" {
            expanded = Set(groups.flatMap { $0.items.map(\.id) })
        }
    }

    /// 指南内容按当前 App 功能和实际行为维护。
    ///
    /// 写法口径：讲清楚做什么、什么情况下会这样、用户接下来能怎么做；
    /// 不把说明写成功能宣传，也不把旧版本的界面当成现在的行为。
    let groups: [FAQGroup] = [
        FAQGroup(id: "start", title: "开始使用", items: [
            FAQItem(id: "start.about",
                    question: "Codelumi 是做什么的？",
                    answer: """
                    Codelumi 把短信、图片和手工输入的取件码收在一个本机清单里。它不替你登录快递或电商账号，也不参与取件，负责的是把取件码存下来、该取的时候提醒、取过之后留个记录。

                    默认不需要注册，记录存在这台手机上。只有你主动打开 iCloud 同步，记录才另存到你自己的 iCloud。
                    """),
            FAQItem(id: "start.first",
                    question: "第一次打开先做什么？",
                    answer: """
                    看完并同意使用条款和隐私政策后就能进入。马上要用的话，可以在首页点添加，粘贴一条短信或选一张取件码图片试试。

                    准备长期用，再去设置 › 快捷指令与自动化添加自动录入，并按需要打开通知。其它设置都可以以后慢慢调，不会影响已经保存的取件码。
                    """),
            FAQItem(id: "start.add",
                    question: "有哪些添加取件码的方式？",
                    answer: """
                    常用的是四种：把收到的短信通过快捷指令自动交给 Codelumi、在添加面板粘贴文字、从相册选图或直接拍照识别，以及手动填写。

                    只拿到一串取件码也能保存，不需要凑出一整条短信。识别出的公司、驿站和地址可以改，原始短信会留着供核对。

                    退货取件也可以直接粘贴或选图识别。确认页会显示退货取件卡：平台、商品、上门日期和时段，以及单独的退货取件码；平台、承运方和取件码可以在确认前修改。
                    """, images: [
                        FAQImage(asset: "GuideScanConfirm",
                                 caption: "识图确认页：上方保留识别原文，下方是退货取件卡；平台、承运方和取件码可直接修改。")
                    ]),
            FAQItem(id: "start.home",
                    question: "首页的圆圈、卡片和右上角分别做什么？",
                    answer: """
                    首页默认显示待取，顶部的数字是还剩多少件没取。点取件码左边的圆圈标为已取；点卡片其它位置进入详情。

                    右上角能搜索、排序和进入多选。已取的记录在「已取」页，不是被直接删掉了，可以在那里恢复待取或删除。

                    退货取件会显示成双栏卡片：左边是平台、商品和上门日期时段，右边是琥珀色票根的退货取件码。点圆圈后记录会移到「已取」，取件码划线，状态改为「已交寄」。
                    """, images: [
                        FAQImage(asset: "GuidePendingList",
                                 caption: "待取列表：普通取件卡与退货取件卡在同一列；退货卡突出平台、商品与预约时段。")
                    ]),
            FAQItem(id: "start.quick",
                    question: "想少手动操作，最少要设置什么？",
                    answer: """
                    把「收到短信 → 添加到 Codelumi」的快捷指令自动化设好，再打开入库通知，日常基本只需要取完点圆圈。

                    自动化由系统执行，Codelumi 只接收它传来的文字。自动化有没有运行、关键词是否命中，仍要去系统的快捷指令里看。
                    """),
        ]),

        FAQGroup(id: "icons", title: "图标、驿站与规则", items: [
            FAQItem(id: "icons.library",
                    question: "「图标管理」是做什么的？",
                    answer: """
                    图标管理给快递公司、快递驿站、快递柜和电商换图标。内置条目也可以换成自己的图片，换错了能恢复默认。自己加的名称没有配图时，会先用名字的第一个字占位。

                    这些图标用在列表、详情和分享卡等显示取件来源的地方。它和手机桌面上的 App 图标不是一回事。
                    """, images: [
                        FAQImage(asset: "GuideIcons",
                                 caption: "图标管理：按驿站、快递柜、电商、快递分类选择或更换图标；内置条目也可以恢复默认。")
                    ]),
            FAQItem(id: "icons.app",
                    question: "为什么改了图标管理，桌面 App 图标没变？",
                    answer: """
                    图标管理改的是取件内容里显示的快递公司、驿站、柜子和电商图标。桌面上的 App 图标在设置 › 外观与个性化 › App 图标里换，两套图标互不影响。
                    """, images: [
                        FAQImage(asset: "GuideAppIcon",
                                 caption: "设置 › 外观与个性化 › 自定义 App 图标：提供多套桌面图标，只改桌面图标，不改取件内容里的图标。")
                    ]),
            FAQItem(id: "rules.what",
                    question: "自定义规则集能解决什么问题？",
                    answer: """
                    规则按驿站、取件地址、快递柜和电商分类，主要用来补上 Codelumi 没认出来的写法、给固定取件点起个短名字，或者把同一个地点的不同写法合到一组。

                    保存后，新加入的记录会按规则显示；已有记录也会重新匹配。规则比内置词表优先，所以名称和匹配范围要写准。
                    """),
            FAQItem(id: "rules.match",
                    question: "「匹配文本」和「正则表达式」怎么选？",
                    answer: """
                    普通情况选「匹配文本」：把短信里原样出现的写法贴进去，一条规则可以填多条，用两个美元符号隔开，命中任意一条就算。

                    写法有规律、但一条条列不完时，再打开「正则匹配」。这时一条写一行，用正则表达式描述，两个美元符号不再当分隔符。坏的正则不会保存；拿不准就先从原文写法开始。
                    """),
            FAQItem(id: "rules.regex",
                    question: "正则规则写错了会怎样？",
                    answer: """
                    保存前会检查表达式，写错的规则不会存进去，免得以后永远匹配不到还不知道原因。开正则后，$ 是行尾符号，不能再把它当多条规则的分隔符。

                    正则只用于匹配和归类，不会改短信原文。先拿一条真实短信验证能命中，再放心批量使用。
                    """),
            FAQItem(id: "rules.members",
                    question: "「直接添加」和匹配文本有什么区别？",
                    answer: """
                    「直接添加」只用于驿站和快递柜：不靠短信里的关键字，而是从图标管理的名称里选成员，组成一个叫法组。记录里出现组内某个名称时，就会归到这条规则。

                    适合「同一个驿站有几个叫法」这种情况。位置管理里某个驿站或快递柜的「所属」也跟着这些组走：加进去或移出来，改的就是这条规则的成员，两边用的是同一份数据。
                    """, images: [
                        FAQImage(asset: "GuideRuleMembers",
                                 caption: "编辑规则 › 直接添加：名称写合并后的叫法，再从图标管理选择驿站或快递柜作为成员；同一个地点有几个叫法就加几个。")
                    ]),
            FAQItem(id: "rules.icons",
                    question: "规则里的名称为什么会出现在图标管理里？",
                    answer: """
                    在自定义规则里新建驿站、快递柜或电商名称后，它会自动出现在图标管理对应分类的前面，先用第一个字占位，点进去就能配图。这样不用在两个页面各建一次。

                    规则改名时，还没配图的占位会跟着更新；已经配过图的条目会保留，需要自己整理。图标仍然只在图标管理里设置，规则本身不保存图片。
                    """),
            FAQItem(id: "rules.priority",
                    question: "自定义规则和内置词表谁优先？",
                    answer: """
                    先看自定义规则有没有命中；命中了按你写的名称显示和归类，没命中才使用内置的快递公司、驿站词表。匹配时只认你填的原文或表达式，不要为了多命中把整句地址都塞进去。

                    同一分类里有多条规则同时命中时，匹配文本更长的那条优先。因此给规则起名时，让匹配文本能对应你想显示的名称，不要只靠写短来抢匹配。
                    """),
            FAQItem(id: "rules.delete",
                    question: "修改或删除规则会删掉图标吗？",
                    answer: """
                    修改规则后，已有记录也会按新规则重新算显示名称。删除规则时，只自动生成的空图占位会随规则一起移除；已经给它换过自己的图片，图标会留下。

                    拿不准会影响到哪些旧记录，可以先停用旧写法、新建一条规则，确认新记录和已有记录都正常后再删。
                    """),
            FAQItem(id: "rules.where",
                    question: "自定义规则和到达提醒的组在哪里改？",
                    answer: """
                    规则在设置 › 自定义规则集里。到达提醒的地点列表在设置 › 通知 › 位置管理，点进一个驿站或快递柜能看到「所属」。

                    这里的所属只显示当前分类的直接添加组。点新建组会打开规则编辑页并预选当前位置，保存后规则集和所属会一起更新。
                    """),
        ]),

        FAQGroup(id: "scan", title: "添加、识别与编辑", items: [
            FAQItem(id: "scan.photo",
                    question: "拍照或选图识别取件码要注意什么？",
                    answer: """
                    拍照或从相册选图后，文字识别在本机完成。短信截图、取件页面、快递面单和手写小票都可以试；图片别裁掉取件码，字迹清楚、画面正、光线均匀时更稳。

                    识别后先看原始文字和拆出来的字段，确认没问题再加入。不是每个数字都一定是取件码，所以需要你核对一次。
                    """, images: [
                        FAQImage(asset: "GuideScanConfirm",
                                 caption: "识图确认页（退货取件示例）：上方保留识别原文，下方可直接修改平台、承运方和取件码；普通取件卡仍是原来的布局。")
                    ]),
            FAQItem(id: "scan.paste",
                    question: "粘贴短信时，只贴取件码行不行？",
                    answer: """
                    行。整条短信能让公司、驿站和地址一起被认出来；只拿到一串取件码时也可以直接保存，缺的字段以后在详情里补。

                    粘贴后可以修改任一字段，原始文字会留在这条记录的详情里，方便回头核对。
                    """, images: [
                        FAQImage(asset: "GuideTextAdd",
                                 caption: "粘贴短信：输入后即时预览。图中为退货取件示例，显示平台、商品、上门日期时段与取件码。")
                    ]),
            FAQItem(id: "scan.multi",
                    question: "一条短信里有多个取件码，会怎样保存？",
                    answer: """
                    如果多个码的形态像同一类取件码，会拆成多条记录，方便分别勾选和取走；普通电话、订单号或随机长数字不会仅因为像数字就被当成取件码。

                    要不要把它们合在一张卡片上显示，由设置 › 取件码管理 › 一张卡片多个取件码决定，记录本身仍然是多条。
                    """),
            FAQItem(id: "scan.fail",
                    question: "图片识别不准怎么办？",
                    answer: """
                    先看是不是图片裁掉了码、字太小、反光、倾斜或手写太潦草。重新拍一张清楚的，或者直接换成粘贴文字通常更快。

                    取件码认出来了、只差了驿站或地址时，可以先用识别结果保存，再到详情手动补齐，不必因为一项没认全整条重来。
                    """),
            FAQItem(id: "scan.edit",
                    question: "识别错的字段在哪里改？",
                    answer: """
                    点进记录就能修改取件码、快递公司、驿站、柜位、地址和短信平台，驿站也可以手动选。改动只影响这一条记录，不会改短信原文。

                    想让以后同类写法都自动认对，应该去自定义规则集加一条规则；手动改单条不会自动给以后的新记录套用。
                    """),
            FAQItem(id: "scan.station",
                    question: "驿站没认出来，手动选和规则有什么区别？",
                    answer: """
                    手动选只改当前这条记录。规则会在之后添加时自动匹配同一类短信，还能把多个叫法合成一个名称；位置管理里的所属组也只认规则里的直接添加组。

                    经常收到同一个驿站的短信、但显示名称总是对不上时，用规则更省事。只偶尔遇到一次，手动选就够了。
                    """),
            FAQItem(id: "scan.text",
                    question: "识别页的「原始文字」有什么用？",
                    answer: """
                    它保留这次识别或粘贴读到的文字，方便你对照字段是不是拆错了。可以展开查看，也能按修正后的文字重新识别。

                    原始文字只用来核对和后续解析，不会上传，也不会被拿去做别的用途。最终保存的是你确认后的字段和原文快照。
                    """),
        ]),

        FAQGroup(id: "state", title: "待取与已取", items: [
            FAQItem(id: "state.mark",
                    question: "怎么把一条标为已取？",
                    answer: """
                    点取件码左边的圆圈就会标为已取，记录移到「已取」，待取数量同时减少。列表和小组件上的操作保存的是同一份状态。

                    条目什么时候从屏幕上收起取决于你选的勾选动画，但记录在点下时已经改为已取，不因为动画停留而继续算待取。
                    """, images: [
                        FAQImage(asset: "GuidePendingList",
                                 caption: "待取列表：取件码行右端的空心圆是「标为已取」按钮；左边是平台/驿站和地址等信息。")
                    ]),
            FAQItem(id: "state.undo",
                    question: "点错了圆圈，怎么恢复待取？",
                    answer: """
                    到「已取」页找到这条记录，向左滑点「恢复」，或长按记录，在顶部操作里点「待取」。恢复后会重新计入待取数量。

                    删除和恢复不是一回事。删除的记录会从列表和统计里消失，恢复待取只改状态。
                    """),
            FAQItem(id: "state.batch",
                    question: "怎样一次处理很多条？",
                    answer: """
                    点右上角的选择进入多选，勾选需要的记录，再统一标记为已取、恢复待取、分享或删除。待取页的操作菜单里还有「全部标记为已取件」，它只处理待取。

                    多选里的删除不会进回收站；条数多或者拿不准时，先确认选中了哪些，再做批量动作。
                    """),
            FAQItem(id: "state.sort",
                    question: "列表按什么顺序排，为什么新记录没在最上面？",
                    answer: """
                    列表可以按接收时间、快递公司或驿站等方式排序。排序只改变显示顺序，不会修改记录里的时间、驿站或状态。

                    如果刚加入的记录不在最上面，先看右上角排序是否被改成按公司或驿站了；切回按接收时间就能看到最新的。
                    """),
            FAQItem(id: "state.search",
                    question: "搜索找不到刚添加的取件码？",
                    answer: """
                    搜索会找取件码、快递公司、驿站和地址等内容，但只在当前这一页找：待取页搜待取，已取页搜已取。已经取走的记录要去已取页找。

                    另外输入里多了空格、或者记错了公司和驿站，也会漏掉。可以先只搜取件码中的一段，再逐步缩小。
                    """),
            FAQItem(id: "state.picked",
                    question: "已取的记录会自动删掉吗？",
                    answer: """
                    不会自动删。已取页会一直保留它们，供你回看、恢复待取或看本周、本月取件统计。只有你手动删除或清空，记录才会离开。

                    记录多占空间时可以在存储空间里清已取，也可以单条删。清空前记得确认里面还有没有需要查的内容。
                    """, images: [
                        FAQImage(asset: "GuidePickedList",
                                 caption: "已取页：已取记录不会自动删除；卡片变淡、取件码划线，右侧变为实心勾，可再点一下恢复待取。")
                    ]),
            FAQItem(id: "state.clear",
                    question: "清空已取件记录能不能撤销？",
                    answer: """
                    不能从 App 里撤销。清空是直接删除，没有回收站；删除前需要照着弹窗输入随机数字，这是防止误操作，不是备份。

                    里面还有想留的内容，先在设置 › 存储空间里导出备份，或者只手动删除确实不需要的那些。
                    """),
            FAQItem(id: "state.again",
                    question: "同一件快递又收到一次通知，会显示两件吗？",
                    answer: """
                    要看设置里的重复件判断。默认按「取件码 + 快递公司」判断：两样都一样就当成同一件，如果之前已经取过，会重新回到待取；某个开启的字段不一样，就会当成新件。

                    快递公司没填、驿站写法变了、或者你把地址也纳入判断，都可能让结果改变。重复出现时先看两张卡的字段哪里不同。
                    """),
            FAQItem(id: "state.many",
                    question: "一条短信里的几个码能合到一张卡片显示吗？",
                    answer: """
                    打开设置 › 取件码管理 › 一张卡片多个取件码后，同一段原始短信拆出的多个码会合在一张卡片上，其它码挂在主码下面。这个开关默认关闭。

                    它只改显示方式，不把几条记录合成一条，也不减少待取件数。整组勾选、复制或删除会一起处理；再关掉就回到一码一卡。
                    """),
        ]),

        FAQGroup(id: "detail", title: "详情、卡片与统计", items: [
            FAQItem(id: "detail.edit",
                    question: "详情里能改什么，改了会影响别的记录吗？",
                    answer: """
                    可以改这条记录的所有字段，也能看原始短信、复制内容和分享卡片。改的是当前这一条，和别的记录互不影响，也不会自动改变以后新消息的识别。

                    想统一改以后同类短信的叫法，去自定义规则集；只想给这一件改名，在详情里改。
                    """, images: [
                        FAQImage(asset: "GuideDetailNormal",
                                 caption: "取件码详情：卡片下方是快递公司、驿站、平台、地址、货架号等字段，可直接点进去修改，修改只影响这一条记录。")
                    ]),
            FAQItem(id: "detail.copy",
                    question: "复制出来的是什么内容？",
                    answer: """
                    详情、待取列表和分享卡都能复制取件码，复制的是取件码本身，不会把整条短信一起复制。原始短信可以在详情里另外复制。

                    如果只想要号码，直接点取件码旁的复制最方便；需要把取件信息发给别人，用分享卡预览后再发送。
                    """),
            FAQItem(id: "detail.share",
                    question: "分享取件卡会看到哪些信息？",
                    answer: """
                    分享会生成一张取件卡预览，可以保存、复制或走系统分享。卡片上显示取件码、快递公司、驿站等当前能显示的字段，预览里能看到最终内容。

                    别人拿到卡片就能看到这些取件信息，发到群里前留意一下收件人；卡片不是加密文件。
                    """),
            FAQItem(id: "detail.stats",
                    question: "统计里的数字怎么算？为什么有些记录没有取件时长？",
                    answer: """
                    统计包括累计入库、累计取走、当前待取、取件频率、取件时段、各快递数量和取件效率。入库按记录首次加入算，已取按实际标记为已取的时刻算。

                    取件效率要等一条记录从待取被标为已取才有完整时间；只添加没取过、或者被恢复后又改过状态的记录，可能不参与平均停留时间。
                    """, images: [
                        FAQImage(asset: "GuideStats",
                                 caption: "统计页：汇总已入库、已取、待取数量，以及取件频率、平均取件时长和各时段分布。")
                    ]),
            FAQItem(id: "detail.time",
                    question: "为什么已取记录的日期和我点圆圈的时间不一样？",
                    answer: """
                    记录里有两个时间：收到或加入的时间，以及实际标为已取的时间。列表上的日期、取件频率和取件效率使用的时间不一样，所以看起来会不同。

                    修改记录或恢复待取不会抹掉原始接收时间；取件统计看的是最终保存的取件时刻，详情里能看到具体时间。
                    """),
        ]),

        FAQGroup(id: "code", title: "取件码显示与判重", items: [
            FAQItem(id: "code.manage",
                    question: "「取件码管理」里能调什么？",
                    answer: """
                    这里能调整 App 内取件码的颜色、整码透明度、是否强调末四位和前段透明度，还能设置一张卡片多个取件码；桌面小组件会跟随其中的取件码颜色。

                    这些都是显示偏好，不会改取件码的内容，也不会改变哪些记录算重复。判重规则也在同一页的下面单独一组。
                    """, images: [
                        FAQImage(asset: "GuideCodeManagement",
                                 caption: "取件码管理：预览并调整取件码颜色、显示方式、整码/前段透明度、一张卡片多个取件码以及重复件判断。")
                    ]),
            FAQItem(id: "code.color",
                    question: "取件码颜色怎么选？改完什么时候生效？",
                    answer: """
                    默认跟随快递公司的品牌色，也可以统一选固定颜色或自己调。改完返回列表就会按新颜色显示，桌面小组件也会刷新。

                    桌面由系统安排重绘，刚改完可能晚一点才看到；App 内的卡片是即时生效的。号码颜色只影响取件码，不改其它文字和卡片底色。
                    """),
            FAQItem(id: "code.opacity",
                    question: "整码透明度和前段透明度有什么区别？",
                    answer: """
                    「整码透明度」控制整条取件码的深浅。打开「末四位强调」后，最后四位保持醒目，前面的部分还会再按「前段透明度」淡一层。

                    关掉末四位强调，就只剩整码一个透明度。想让整串一样清楚，可以关掉强调或把前段透明度调高。
                    """),
            FAQItem(id: "code.multi",
                    question: "「一张卡片多个取件码」会合并数据吗？",
                    answer: """
                    不会。它只把同一段原始短信拆出来、且取件状态相同的多个码在一张卡片上显示，其它码挂在主码下面。开关默认关闭。

                    数据仍然是多条记录，因此待取件数和统计不会缩水；整组勾选、复制、删除会一起处理，关闭后马上恢复一码一卡。
                    """),
            FAQItem(id: "code.dedupe",
                    question: "怎样才算重复件？",
                    answer: """
                    取件码始终参与判断，另外可以从快递公司、短信平台、快递柜或货架、快递驿站、取件地址里选几项。选中的字段要全部一致才算重复，任意一项不同就是新记录。

                    默认只额外看快递公司，所以「同一个码 + 同一家公司」一般会归为同一件；你打开了地址却有一个没写，二者就会被当作不同记录。
                    """),
            FAQItem(id: "code.dedupePro",
                    question: "重复件判断的开关为什么点不动？",
                    answer: """
                    修改重复件判断字段属于 Codelumi Pro；未解锁时开关保持原来的值，点击会进入解锁页，不会偷偷改动当前规则。

                    免费默认按「取件码 + 快递公司」判断，大多数通知够用。需要按地址、驿站等严格区分时，再解锁后打开对应字段。
                    """),
            FAQItem(id: "code.refresh",
                    question: "改了取件码外观或判重规则，旧记录会变吗？",
                    answer: """
                    外观会马上按新设置重新显示。判重规则改变后，之后新加入或再次收到的记录会按新字段判断；已有记录不会仅因为切换开关就自动合并或拆分。需要按当前规则清理已有重复项时，可以开启 iCloud 同步，再在设置 › iCloud 同步里使用「合并重复数据」。

                    拿不准会怎么分组时，先导出备份再改。颜色和透明度这类显示设置不会改记录，随时可以调回来。
                    """),
        ]),

        FAQGroup(id: "widget", title: "桌面小组件", items: [
            FAQItem(id: "widget.add",
                    question: "怎么把待取清单放到桌面？",
                    answer: """
                    长按桌面空白处，点左上角的加号，搜索 Codelumi，选「待取清单」添加。添加后可以长按组件换尺寸，或在 App 的设置 › 小组件 › 待取清单里调显示。

                    组件的字段、字号、背景和勾选动画由 App 里的配置统一管理，桌面本身不会单独保存一套配置。
                    """, images: [
                        FAQImage(asset: "GuideWidgetOverview",
                                 caption: "设置 › 小组件：查看待取清单示例；实际添加需回到桌面空白处长按并搜索 Codelumi。")
                    ]),
            FAQItem(id: "widget.sizes",
                    question: "小组件有哪些尺寸，哪些是完整版？",
                    answer: """
                    「待取清单」支持小号、中号、大号和竖版超大号。大号和竖版超大号属于完整版，小号和中号免费可用；不同尺寸共用同一套显示设置。

                    尺寸太小时，地址、日期等次要信息会先被省略，这是自适应布局，不是字段开关没保存。想看更多字段，换大一号通常更有效。
                    """),
            FAQItem(id: "widget.kinds",
                    question: "为什么桌面上的旧样式组件和设置页预览不一样？",
                    answer: """
                    现在 App 里维护的是「待取清单」这一款组件，旧版组件如果还留在桌面上，可能不会跟着新设置变化或已经不再提供。删掉旧组件，再重新搜索 Codelumi 添加待取清单，就能用当前的界面和设置。

                    删除旧组件不会删掉取件记录；记录仍在 App 里。
                    """),
            FAQItem(id: "widget.fields",
                    question: "小组件里能显示哪些信息？",
                    answer: """
                    可以开关取件地址、快递公司、快递驿站和完整信息。小尺寸空间有限，只会保留最必要的几项；想同时看更多字段，换成中号或大号更合适。

                    这些开关只影响桌面组件，App 列表和已取页的字段不会跟着变少。
                    """, images: [
                        FAQImage(asset: "GuideWidgetPreset",
                                 caption: "待取清单样式：可选尺寸，并逐项控制取件地址、快递公司、快递驿站、完整信息、透明背景、取件码字号、自定义背景与勾选后动画。")
                    ]),
            FAQItem(id: "widget.font",
                    question: "取件码字号的三档有什么区别？",
                    answer: """
                    取件码字号分标准、清晰、醒目三档，逐档放大取件码本身。地址、公司名和日期不会跟着一起变大，这样不会把有限的空间全挤满。

                    长取件码在较小的尺寸下仍可能被省略；需要看全时换更大的组件或点进 App。
                    """),
            FAQItem(id: "widget.bg",
                    question: "自定义背景是改壁纸吗？",
                    answer: """
                    不是。它只改小组件卡片的底色和质感，默认之外还有多套固定配色，会按浅色或深色外观调整文字颜色，不改变手机壁纸。

                    固定浅底或深底适合桌面壁纸比较花的时候；背景选择只作用于小组件，和 App 的整体外观分开保存。
                    """),
            FAQItem(id: "widget.toggle",
                    question: "勾选后动画的三档有什么区别？",
                    answer: """
                    立即更新会保存后马上刷新，条目直接收起。原生动画保留系统的勾选反馈，取件码约一秒后收起，待取数量先减少。同步实时活动在后台额外同步锁屏卡片和灵动岛，不阻塞小组件的刷新。

                    实时活动没开启时不会显示第三项。三档只决定点下后的刷新节奏，点下时记录已经标为已取。
                    """, images: [
                        FAQImage(asset: "GuideWidgetToggle",
                                 caption: "勾选后动画：可选择立即更新或类似原生的动画反馈；系统组件刷新仍可能稍有延迟。")
                    ]),
            FAQItem(id: "widget.page",
                    question: "小组件顶部的数量为什么比当前看到的条数多？",
                    answer: """
                    顶部数量统计所有待取，屏幕空间有限时一页只展示其中几条。组件上的上下切换用来翻看其它待取项，不会改变 App 里的排序。

                    待取数量减少后，页面会按当前数据重新显示；如果你点了勾选，数量会先变，再按所选的动画模式收起条目。
                    """),
            FAQItem(id: "widget.delay",
                    question: "在小组件上点了勾选，为什么桌面显示慢半拍？",
                    answer: """
                    点下时 Codelumi 会先保存状态并请求系统刷新；桌面真正重绘和条目收起的先后由 WidgetKit 调度，省电模式、锁屏或系统忙碌时可能延后。App 内打开就能看到记录已经是已取。

                    实时活动同步也在后台进行，和小组件刷新不是同一条时间线。所以两者偶尔先后不一致，最终状态以保存的记录为准。
                    """),
            FAQItem(id: "widget.tap",
                    question: "点组件上的哪里能进入 App？",
                    answer: """
                    点圆圈只会切换这一条的已取状态；点组件其它内容会打开 Codelumi。组件按钮依赖系统交互，如果点圆圈没有反应，先在 App 里检查并重开一次组件。

                    组件不能代替 App 做全部编辑；改字段、看原始短信和恢复待取都要进入 App。
                    """),
        ]),

        FAQGroup(id: "activity", title: "实时活动与灵动岛", items: [
            FAQItem(id: "activity.enable",
                    question: "实时活动怎么开，为什么默认是关闭的？",
                    answer: """
                    在设置 › 实时活动中打开「实时活动」。它属于完整版，默认关闭，只有你有待取件时才需要显示，所以不会默认占用锁屏和灵动岛。

                    开关打开后，有未取件时会出现锁屏卡片和灵动岛；关闭后已有活动会收起，之后不再新建。
                    """),
            FAQItem(id: "activity.what",
                    question: "锁屏卡片和灵动岛显示的是什么？",
                    answer: """
                    主要显示当前一条待取的取件码，并标出其它待取的数量。灵动岛收紧时只显示简要状态，展开后能看到取件码和操作按钮；锁屏卡片则会把取件码放在卡片中。

                    它显示的是待取里的一条，不是把全部取件码都铺开；全部取完后活动会结束。
                    """, images: [
                        FAQImage(asset: "GuideActivityLock",
                                 caption: "锁屏实时活动（退货取件示例）：显示平台、商品、上门日期时段、琥珀色取件码和「已退货」按钮；普通取件仍按普通内容显示。")
                    ]),
            FAQItem(id: "activity.styles",
                    question: "锁屏卡片的四种样式有什么区别？",
                    answer: """
                    默认是品牌色背板加毛玻璃；液态玻璃在支持的系统上呈透明玻璃，较旧系统会自动退回毛玻璃；深色和浅色是在玻璃上分别叠 50% 黑 / 白，适合不同壁纸。

                    四档样式都不改变卡片上的内容和操作，样式选择本身也不单独设限；使用实时活动功能需要 Codelumi Pro。默认样式在 iOS 26 上同样保留毛玻璃，不会强制切成透明玻璃。
                    """, images: [
                        FAQImage(asset: "GuideActivityStyles",
                                 caption: "设置 › 实时活动：可预览灵动岛展开、灵动岛紧凑和锁屏卡片，并在默认、液态玻璃、深色、浅色之间切换。图中为退货取件示例。")
                    ]),
            FAQItem(id: "activity.buttons",
                    question: "实时活动卡片上的「已取件」和「下一个」有什么用？",
                    answer: """
                    「已取件」会把当前这一条标为已取，然后更新成下一条；只剩这一条时，取完以后卡片会收起。「下一个」只是切换卡片当前展示的待取项，不会把记录标为已取。

                    两个按钮都直接使用保存后的记录，和 App 里点圆圈是同一套结果；同步到桌面组件可能稍晚一点。如果当前是退货取件，锁屏卡和灵动岛里的「已取件」会显示为「已退货」，含义仍是将这条退货取件标记为已交寄。
                    """),
            FAQItem(id: "activity.delay",
                    question: "为什么实时活动和小组件不是同时更新？",
                    answer: """
                    实时活动由 ActivityKit 更新，桌面清单由 WidgetKit 刷新，两条刷新时间线分开。系统可能先给其中一个机会，尤其是在锁屏、后台或省电时，出现先后差别属于调度差异。

                    Codelumi 会先保存状态，再分别请求刷新和后台同步；打开 App 会促使最新状态对齐，锁屏卡片上没有变化时可以等几秒或进入 App 看一眼。
                    """),
            FAQItem(id: "activity.off",
                    question: "锁屏上没有实时活动怎么办？",
                    answer: """
                    先确认设置 › 实时活动已打开、当前还有待取记录、系统允许 Codelumi 显示实时活动。全部取完后活动本来就会结束，不是故障。

                    系统长期没有更新或达到活动时限时也可能让它过期；只要还有待取件，重新打开一次 App 或切换数据即可重新评估是否显示。
                    """),
        ]),

        FAQGroup(id: "return", title: "退货取件", items: [
            FAQItem(id: "return.what",
                    question: "怎么判断一条信息是退货取件？",
                    answer: """
                    Codelumi 只看收到的文字本身，不看平台、快递公司或取件码长短来猜。取件码、取货码、寄件码、退货码、上门取件码这类凭据词，要和明确的退货／售后语境一起出现，才会识别为退货取件；例如“退货申请已通过，快递员将于某时段上门，取件码 9471”。

                    普通的驿站到件短信即使顺带写了“支持退换货”“可预约上门取件”，也不会被当成退货，仍使用原来的普通取件卡。只收到一串取件码、没有退货或上门线索时，同样按普通待取处理。

                    文字添加、识图添加、入库通知和旧记录重看共用同一套判断。多张截图合并或一条信息里有多个取件码时，按各自片段分别判断；拿不准的不会硬算成退货。
                    """, images: [
                        FAQImage(asset: "GuidePendingList",
                                 caption: "待取列表：退货取件用双栏票根卡，普通取件仍保留原来的卡片布局。")
                    ]),
            FAQItem(id: "return.card",
                    question: "退货取件卡上的信息分别从哪里来？",
                    answer: """
                    左栏依次是平台、商品和上门日期／时段；右栏浅黄色票根是退货取件码。平台从短信或通知里的平台名、签名提取；商品取自订单描述，例如“订单『爽然4包』……”；日期和时段只在原文写明“12月12日（星期六）13:00–15:00上门”这类内容时显示。

                    快递公司只认原文里紧挨着“快递员”“上门”“揽收”等词的明确承运方，例如“顺丰快递员将于……上门”。像 EMS12345678901 这种只是运单号或编号，不能凭前缀推断为 EMS 上门；原文没说清时就留空，不猜。

                    商品、日期、时段或承运方没识别出来时会留空或隐藏对应行，不会自己编造。详情页里可以继续补平台、承运方和备注；退货卡不再把误识别的售后提示当成取件地址。
                    """, images: [
                        FAQImage(asset: "GuideReturnDetail",
                                 caption: "退货取件详情：平台、商品、上门日期与时段分开显示；未明确的承运方保持空白，可手动填写。")
                    ]),
            FAQItem(id: "return.done",
                    question: "退货取件怎么标为已退货／已交寄？",
                    answer: """
                    在待取列表点退货卡左侧的圆圈即可标记；记录会移到「已取」，卡片状态从「退货取件」变成「已交寄」，取件码用横线划掉，整张卡淡一些。也可以在详情页点「标记为已退货」，或在锁屏、灵动岛的退货卡上点「已退货」。

                    点错了可以恢复：在已取列表再点一次圆圈，或在详情页点「恢复为待退货」。恢复到待取后划线消失，状态回到「退货取件」。这些入口改的都是同一条记录。
                    """, images: [
                        FAQImage(asset: "GuideReturnPicked",
                                 caption: "已取列表：退货卡的取件码被横线划掉并显示「已交寄」，普通已取卡仍按原样式显示。")
                    ]),
            FAQItem(id: "return.edit",
                    question: "文本和识图添加时，退货信息怎么核对？",
                    answer: """
                    文本添加面板识别后会直接显示一张只读的退货取件预览卡，平台、商品、上门时间、取件码和上方原始文字一起供你核对。识图确认页的退货卡可以直接修改：平台、承运方和取件码是输入框，日期、时段和商品只作展示。

                    退货卡不显示“快递驿站”“取件地址”这类普通取件字段；如果承运方没有明确提到，承运输入框留空并显示占位提示，不会带入运单号前缀。修改只影响这一次添加，原始识别文字仍保留在详情里供核对。
                    """, images: [
                        FAQImage(asset: "GuideTextAdd",
                                 caption: "文本添加：退货短信会显示只读的退货票根预览，直接核对平台、商品、时段与取件码。"),
                        FAQImage(asset: "GuideScanConfirm",
                                 caption: "识图确认页：平台、承运方、取件码可编辑；日期、时段和商品仅作展示，承运方不明确时保持为空。")
                    ]),
            FAQItem(id: "return.activity",
                    question: "退货取件在锁屏和灵动岛里是什么样？",
                    answer: """
                    当前展示的是退货取件时，锁屏实时活动会显示平台图标与名称、「退货取件」标记、商品、上门日期时段和琥珀色取件码；右下角按钮是「已退货」而不是「已取件」。灵动岛展开后，顶部显示平台与「退货取件」，左侧是商品、取件码和上门时间，右侧是「已退货」和「下一个」。

                    这里的样式和按钮来自实时活动的真实共享视图，不只是设置里的预览。点「已退货」与在 App 里点圆圈走同一套保存逻辑；普通取件记录仍然显示原来的锁屏卡和灵动岛布局。
                    """, images: [
                        FAQImage(asset: "GuideReturnActivity",
                                 caption: "灵动岛展开（退货取件）：顶部是平台与「退货取件」，左侧显示商品、取件码和上门时段，右侧是「已退货」和「下一个」。")
                    ]),
        ]),

        FAQGroup(id: "auto", title: "快捷指令、通知与到达提醒", items: [
            FAQItem(id: "auto.setup",
                    question: "怎么让收到短信后自动加入？",
                    answer: """
                    设置 › 快捷指令与自动化里有「收到短信 → 添加到 Codelumi」的自动化说明。iOS 27 及以上可以导入带触发器的文件，旧系统需要照着步骤在快捷指令 App 里新建。

                    导入或新建后，自动化可能默认是关闭的，要自己去系统的自动化页面打开。Codelumi 负责接住文字并解析，无法替你确保系统每次都执行。
                    """, images: [
                        FAQImage(asset: "GuideAutomation",
                                 caption: "设置 › 快捷指令与自动化：可查看收到短信自动入库的说明与教程，并一键添加快捷指令自动化。"),
                        FAQImage(asset: "GuideShortcutAutomation",
                                 caption: "快捷指令 › 自动化：确认列表里有一条「我收到包含“【”的信息时」，并确认最右侧开关已经打开；新导入的自动化默认可能是关的。")
                    ]),
            FAQItem(id: "auto.match",
                    question: "自动化里的关键词怎么选？",
                    answer: """
                    自动化靠短信是否包含关键词触发。默认推荐用【，也可以加「取」「快递」「包裹」等。关键词越短越宽，更多短信能进来，但也更容易带来无关内容，每多一条自动化系统还可能多显示一条运行通知。

                    解析时仍会筛掉没有取件码的内容，所以不是关键词命中就一定入库。拿不准时先用一个具体关键词跑几天，看漏得多不多。
                    """, images: [
                        FAQImage(asset: "GuideShortcutConfig",
                                 caption: "快捷指令自动化配置：触发条件是「信息 包含【」，动作是「解析 信息 录入 Codelumi」；关键词可在条件里修改。")
                    ]),
            FAQItem(id: "auto.trusted",
                    question: "快捷指令运行时的确认通知能关掉吗？",
                    answer: """
                    先在快捷指令里区分两件事：创建或编辑自动化时关闭「运行前询问」（新系统对应「立即运行」），只是不再要求你运行前点确认；自动化执行后仍然会弹出系统横幅，这条通知由 iOS 发出，Codelumi 无法关闭、替换或隐藏。它是系统级强制通知，不代表 Codelumi 的“入库成功”通知。

                    通知里的三行分别表示：第一行是自动化名称，例如「解析文本录入 Codelumi」；第二行是触发条件，例如收到包含「】」的信息（如果你改过关键词，这里会显示你设置的关键词）；第三行是系统正在运行这个自动化。图中就是 iOS 快捷指令发出的这种通知。

                    是否显示这条通知由系统版本决定：iOS 27.2 之前，可以在「设置 › 屏幕时间」里关闭；从 iOS 27.2 开始，系统已经移除了关闭入口，无法再关闭。能减少的只是运行次数，例如合并重复的自动化，但每运行一次仍会出现。通知出现了也不等于一定入库：短信里没有取件码、解析失败或权限受限时，仍要到 Codelumi 里看是否有新记录，必要时用手动粘贴核对。
                    """, images: [
                        FAQImage(asset: "GuideShortcutNotice",
                                 caption: "iOS 快捷指令系统通知：第一行「解析文本录入 Codelumi」是自动化名称；第二行「收到包含“】”的信息」是触发条件；第三行「正在运行解析文本录入 Codelumi」表示系统正在执行自动化。")
                    ]),
            FAQItem(id: "auto.failed",
                    question: "自动化没把取件码加进来，按什么顺序检查？",
                    answer: """
                    依次看：对应自动化是否打开、关键词是否真的在短信里、动作是不是「添加到 Codelumi」、系统是否拒绝了运行。还要确认短信自动化能读到的信息来源符合系统限制。

                    这些都没问题，就把原文复制到 App 里手动添加。手动能识别而自动不行，多半是自动化或系统权限；手动也识别不对，就把原文记下来反馈。
                    """),
            FAQItem(id: "auto.notify",
                    question: "入库通知怎么开？",
                    answer: """
                    在设置 › 通知打开「添加后发送通知」。这表示每次成功加入一条取件记录后发通知；但系统没有给 Codelumi 通知权限时，还是弹不出来，页面也会提示。

                    点开开关立即生效，不需要重启。通知由 Codelumi 在成功加入取件记录后统一发出，手动添加和自动化添加走同一套规则。
                    """, images: [
                        FAQImage(asset: "GuideNotify",
                                 caption: "设置 › 通知：打开「添加后发送通知」后，新取件记录入库时会发通知；下面还有每天定时、超时未取与到达提醒等可选提醒。")
                    ]),
            FAQItem(id: "auto.daily",
                    question: "每天定时提醒和超时提醒有什么区别？",
                    answer: """
                    每天定时提醒按你设定的时间提醒「还有几件没取」，适合形成固定查看时间的习惯。只有还有待取件时才会排这条提醒，全部取完后不会再说还有几件。超时未取提醒跟每一条记录绑定，入库后放了多久还没取才提醒，取走就不会再催。

                    两者可以单独开，也互不影响。每日提醒属于免费功能，超时提醒属于完整版。
                    """),
            FAQItem(id: "auto.timeout",
                    question: "超时未取提醒的等待时长怎么选？",
                    answer: """
                    从 30 分钟到 48 小时之间选一个等待时长，记录超过这个时间仍是待取就提醒一次，取走后停止。时长可以在设置 › 通知 › 提醒 · 超时未取里改。

                    这个功能属于完整版。系统通知什么时候真正弹出还受专注模式、通知权限和系统调度影响。
                    """),
            FAQItem(id: "auto.repeat",
                    question: "重复提醒和超时提醒能一起开吗？",
                    answer: """
                    可以。超时提醒负责某条放久了的第一次催促，重复提醒是全局按间隔继续提醒，还有待取件时才会发，全部取完后自动停。

                    两个开关各自独立，但都属于完整版。嫌提醒多可以只开每日定时或只开一个；等待和间隔都别设得太密，否则系统可能合并或延后通知。
                    """),
            FAQItem(id: "auto.arrival",
                    question: "到达提醒怎么设置？",
                    answer: """
                    在设置 › 通知打开到达提醒，再到位置管理里选一个驿站或快递柜，在地图上标出位置并设提醒半径。靠近那个位置时会触发到达通知，用来提醒你取件。

                    它属于完整版，需要定位权限，最多保存 20 个位置。位置只保存在本机，用于到达判断，不会上传，也不会记录你的移动轨迹。
                    """),
            FAQItem(id: "auto.arrivalGroup",
                    question: "位置管理里的「所属」为什么和规则集有关？",
                    answer: """
                    「所属」读取的是自定义规则集里驿站、快递柜的直接添加组。选一个组，就把当前驿站加入那个组的成员；选不归组，就从组里移出。新建组会打开规则编辑页，并把当前位置预选进去。

                    所以它不是在位置管理里另建一套组。改完保存，图标管理、规则集和位置管理里的组会保持一致。
                    """),
            FAQItem(id: "auto.location",
                    question: "到达提醒为什么有时收不到？",
                    answer: """
                    系统地理围栏本身可能有几分钟延迟；低电量、离线、地下车库或定位精度差时也可能不触发。半径太小、位置点偏了或被定位漂移越过，都会让提醒不稳定。

                    先在开阔处确认定位权限和地图上的位置是否准确，再把半径调到适合入口的范围。到达提醒只能作为提示，不能保证每一次到达都准时报。
                    """),
            FAQItem(id: "auto.perm",
                    question: "通知或定位开关开着，为什么没有弹提示？",
                    answer: """
                    App 里的开关只决定要不要发，真正弹出还受系统的通知或定位权限控制。到系统设置 › Codelumi 里看对应权限是否被关掉，以及是否处于专注模式。

                    权限被拒绝不会影响已有的取件记录，只是相关提醒不会出现。改完系统权限后，回到 App 再看页面状态，必要时重新打开对应开关。
                    """),
        ]),

        FAQGroup(id: "display", title: "外观与个性化", items: [
            FAQItem(id: "display.appearance",
                    question: "外观、字体大小和组件背景是一回事吗？",
                    answer: """
                    不是。外观控制整个 App 的浅色、深色或跟随系统；字体大小是 App 内文字的全局倍率；小组件背景只改桌面卡片，不影响 App 配色。

                    三者在设置里各有入口，互不覆盖。组件字号、背景具体在设置 › 小组件 › 待取清单里。
                    """, images: [
                        FAQImage(asset: "GuideAppearance",
                                 caption: "外观与个性化：可以设置自定义 App 图标、外观、字体大小、语言、液态玻璃以及底栏相关选项。")
                    ]),
            FAQItem(id: "display.font",
                    question: "字体大小怎么调，调了会影响哪些页面？",
                    answer: """
                    字体页有七个档位，也可以跟随系统动态字体。它用一个全局倍率缩放设置、列表和指南里的文字，不用一页页单独调。

                    调大后空间不够的地方可能换行或显示较少内容，这是为了让字更清楚；取件码组件自己的字号在小组件设置里单独切换。
                    """),
            FAQItem(id: "display.language",
                    question: "怎么切换简体或繁体中文？",
                    answer: """
                    设置 › 外观与个性化 › 语言里可以选跟随系统、中文（简体）或中文（繁體）。选完要把 Codelumi 完全退出再打开，界面才会全部按新语言显示。

                    快捷指令、短信原文和快递公司名称等业务数据不会翻译；切换语言只改变界面文字，不会改记录。
                    """),
            FAQItem(id: "display.glass",
                    question: "液态玻璃开关会影响实时活动卡片吗？",
                    answer: """
                    不影响。外观里的液态玻璃控制 App 设置、卡片等界面材质；实时活动锁屏卡片有自己的默认、液态玻璃、深色、浅色四档，在设置 › 实时活动里单独选。

                    App 的液态玻璃在旧系统会自动使用毛玻璃；实时活动默认使用品牌色背板和毛玻璃，四档样式都可选，但使用实时活动功能需要 Codelumi Pro。
                    """),
            FAQItem(id: "display.icons",
                    question: "App 图标有多少套，为什么换了不马上生效？",
                    answer: """
                    桌面 App 图标有十五套内置方案，在设置 › 外观与个性化 › App 图标里切换。连续快速换图标可能被系统限流，稍等一段时间再试，别把它当作卡死。

                    这里改的是桌面图标，不会改变图标管理里快递公司、驿站和电商的图标。
                    """, images: [
                        FAQImage(asset: "GuideAppIcon",
                                 caption: "自定义 App 图标：多套内置图标可选，选中后系统切换可能稍有延迟；它和取件内容里的图标管理互不影响。")
                    ]),
        ]),

        FAQGroup(id: "identity", title: "身份码入口", items: [
            FAQItem(id: "identity.what",
                    question: "身份码入口能做什么？",
                    answer: """
                    它是取件时的快捷跳转：在 App 里点一下，直接打开对应 App 的身份码页或取件页，省得每次自己翻应用。支持淘宝身份码、菜鸟出库码和拼多多身份码。

                    它只负责打开对方的页面，不读取或保存平台里的身份码、订单和登录状态，也不会把这些内容同步进取件清单。
                    """),
            FAQItem(id: "identity.entry",
                    question: "身份码按钮放在哪里可以改吗？",
                    answer: """
                    在设置 › 身份码管理里可选择顶部按钮、悬浮按钮或隐藏，三者只能选一个。也可以单独关闭不需要的平台，菜单里只保留你用的那些。

                    改完回首页就会按新位置显示。隐藏只是不显示入口，不会卸载平台 App，也不会影响取件码管理。
                    """, images: [
                        FAQImage(asset: "GuideIdentity",
                                 caption: "身份码管理：可调整顶部按钮显示位置，选择淘宝/菜鸟/拼多多等身份码入口，并可填写多多号。")
                    ]),
            FAQItem(id: "identity.taobao",
                    question: "淘宝和菜鸟能直接打开身份码吗？",
                    answer: """
                    淘宝通过淘宝的跳转打开身份码页，菜鸟使用菜鸟的深链试图直接打开出库码页。能否直达取决于对方 App 和当时版本是否还支持这个链接。

                    如果对方改了入口，可能只能打开 App 首页，再由你在里面找身份码。Codelumi 无法判断对方页面内容，也不读取它。
                    """),
            FAQItem(id: "identity.pdd",
                    question: "拼多多为什么要填「多多号」？",
                    answer: """
                    拼多多没有公开的身份码直达链接，只能用带活动参数的取快递页面。填多多号后，跳转会尽量落到你自己的页面，但中间可能先经过系统 Safari 确认，进入后仍可能需要手动找到身份码入口。

                    多多号只存在本机设置里，用于拼出跳转地址，不上传、不登录。不知道在哪找时，可以在身份码管理里打开「如何查询多多号」查看步骤。
                    """),
            FAQItem(id: "identity.missing",
                    question: "点身份码没打开，或者只打开了首页？",
                    answer: """
                    没装对方 App 时会提示去 App Store；已安装却只出现首页，通常是对方 App 没有可用的直达入口，或者系统拦截了这个跳转。拼多多需要经过浏览器落地页，也可能多一步确认。

                    这些情况入口本身不会读取你的账号。想直接回到身份码就手动进入对方 App；需要重新打开时再点一次即可。
                    """),
        ]),

        FAQGroup(id: "data", title: "数据、备份与 iCloud 同步", items: [
            FAQItem(id: "data.where",
                    question: "取件记录存在哪里？",
                    answer: """
                    默认只存在这台手机上，App 和桌面小组件通过本机共享空间读取同一份记录，不需要账号。开启 iCloud 同步后，记录和删除状态会另存在你自己的 iCloud 中，供自己的其它设备合并。

                    备份文件只有你主动导出才会生成，放在你自己选的文件位置。开发者服务器不保存你的取件记录。
                    """),
            FAQItem(id: "data.backup",
                    question: "备份文件里有什么，存在哪里？",
                    answer: """
                    设置 › 存储空间里可以导出 .codelumi 文件，里面包含取件记录，以及取件码外观、排序和小组件显示等相关设置。文件保存在你选择的位置，可以放进文件 App、电脑或网盘。

                    备份使用 AES-GCM 加密，不是明文文本。拿到文件的人需要对应密钥才能恢复，所以也要保管好备份文件本身。
                    """),
            FAQItem(id: "data.backupkey",
                    question: "备份的密钥在哪里，能自己设密码吗？",
                    answer: """
                    密钥由 App 自动生成，保存在系统钥匙串里，并尝试随 iCloud 钥匙串同步。它不是用户可以设置的密码，恢复时也不会要求手动输入；导出的文件要靠对应的钥匙串密钥解开。

                    换手机、抹掉设备或更换 Apple ID 后，如果旧密钥没有同步到当前环境，备份就会导入失败。换机时不要只留一个本机备份，配合 iCloud 同步或保留旧设备更稳妥。
                    """),
            FAQItem(id: "data.restore",
                    question: "导入备份会覆盖现在的数据吗？",
                    answer: """
                    导入是按记录 ID 合并：同一个 ID 选更新时间较新的那份，新的 ID 加进来，当前别的记录会保留。备份里的相关显示设置也会按文件恢复。

                    导入旧备份可能把已经删掉或改过的记录按旧版本带回来，所以导入前先导出一份当前备份。合并结果不是单纯覆盖，数量可能增加。
                    """),
            FAQItem(id: "data.sync",
                    question: "iCloud 同步都同步什么？",
                    answer: """
                    同步开启后，Codelumi 在自己账号的 iCloud 容器里合并本机与云端的取件记录和删除标记。同一条记录以较新的修改为准；删除留下的标记能阻止另一台旧设备把旧记录又带回来。

                    它不把全部个人设置都同步过去，比如背景、窗口布局这类偏好仍以各设备自己的设置为准。iCloud 同步属于完整版。
                    """, images: [
                        FAQImage(asset: "GuideICloud",
                                 caption: "iCloud 同步：默认关闭；开启后可查看网络、iCloud、同步状态和最近同步时间，数据只写入你自己的 iCloud Drive。")
                    ]),
            FAQItem(id: "data.merge",
                    question: "「合并重复数据」和「立即同步」有什么区别？",
                    answer: """
                    立即同步按记录 ID 合并本机和云端，同一条取较新的版本。合并重复数据会进一步按设置 › 取件码管理 › 重复件判断的当前规则，把多条不同 ID 的重复记录合在一起，每组保留一份，其余删除并写入删除标记。

                    合并窗口会显示当前参与的字段，改过判重开关后再次点击会重新读取。这个操作会从同步数据里移走重复项，点确认前先看清规则。
                    """),
            FAQItem(id: "data.icloudoff",
                    question: "关闭 iCloud 同步会删掉云端数据吗？",
                    answer: """
                    不会立刻删除。关闭只让这台设备停止自动读写云端，本机记录仍然保留；iCloud 里已有的文件也还在，别的设备是否继续读写由各自设置决定。

                    想彻底清理云端副本要另外处理。再次开启时仍会按同步规则合并，所以之前删除过的记录有没有回来，要看墓碑和云端文件是否还存在。
                    """),
            FAQItem(id: "data.uninstall",
                    question: "卸载 App 会丢数据吗？",
                    answer: """
                    卸载会删除这台手机上的 App 容器，里面的本地记录和设置都会丢失；你已经导出到「文件」App、电脑或其它位置的备份文件不受卸载影响。打开 iCloud 同步时，部分记录可能还留在你的 iCloud，重装后重新开启同步有机会找回；没有开启时卸载前应自己导出备份。

                    备份密钥由系统钥匙串管理；卸载 App 不等于清空 iCloud 里的所有东西，也不等于已导出的备份一定能在新环境里解开。
                    """),
            FAQItem(id: "data.deleted",
                    question: "删除记录后还能恢复吗？",
                    answer: """
                    删除会从本机移除记录并留下同步用的删除标记，没有回收站，误删后 App 内不能撤销。标记只是防止 iCloud 把旧记录带回来，不是一份可恢复的数据。

                    有导出备份或 iCloud 里存在完整旧版本时，可以通过导入或同步找回；否则需要重新录入。
                    """),
            FAQItem(id: "data.storage",
                    question: "存储空间里的清理和备份怎么选？",
                    answer: """
                    清理用于删掉已取件或不再需要的数据，备份用于换机或留底。清空已取件会直接删除，确认前要输入随机数字；备份不会删当前记录。

                    存储紧张、准备卸载或要改大量判重规则前，先导出备份。备份文件也要自己另存，不要只留在正在被清理的设备上。
                    """, images: [
                        FAQImage(asset: "GuideStorage",
                                 caption: "存储空间：可查看已存记录、待取、已取与数据大小；下方可导出/导入本机数据，或一键清除数据（需随机数字确认）。")
                    ]),
        ]),

        FAQGroup(id: "privacy", title: "权限与隐私", items: [
            FAQItem(id: "privacy.local",
                    question: "Codelumi 会把短信和取件码传到服务器吗？",
                    answer: """
                    取件码解析、规则匹配和图片文字识别主要在这台设备上完成，记录默认也只存在本机，不需要注册账号。开发者不提供接收取件内容的服务器。

                    iCloud 同步、App Store 内购、版本检查和身份码等第三方 App 跳转属于你主动使用或 Apple 自己服务的范围，它们不走 Codelumi 自己的收纳服务器。
                    """),
            FAQItem(id: "privacy.permissions",
                    question: "哪些权限是必须给的吗？",
                    answer: """
                    都不必一次全给。通知用于提醒，相机和相册用于拍照或选图识别，定位用于到达提醒；不用这些功能时，拒绝对应权限仍可粘贴文字、手动添加或从其它入口使用。

                    App 内会说明权限被拒绝后受影响的只是哪一部分功能，不会因为拒绝定位就把已有记录锁住。
                    """, images: [
                        FAQImage(asset: "GuidePermissions",
                                 caption: "使用权限：通知、相机、相册、定位、iCloud 与网络可按需开启或到系统设置里调整；关闭某项不影响手动管理取件码。")
                    ]),
            FAQItem(id: "privacy.ai",
                    question: "Apple 智能会覆盖我识别出来的取件码吗？",
                    answer: """
                    不会。端侧智能只作为正则解析的辅助，在正则没抓全的字段上补全或校对，取件码等已识别内容不会被它覆盖。设备不支持、系统没有提供或你关掉开关时，就按正则和本地地址规则解析。

                    它不连接第三方模型，不需要 API Key。国内机型上可能因为系统资格不可用，这不影响基础取件码识别。
                    """),
            FAQItem(id: "privacy.logs",
                    question: "反馈时附带的诊断日志里有什么？",
                    answer: """
                    日志只写运行信息，例如版本、系统、解析长度、条数、错误码和耗时，不写短信原文、取件码、地址、电话或设备标识。反馈页是否附带日志由你决定，关掉就只发你输入的说明。

                    日志用于定位「哪一步出了问题」，不是数据备份。需要保留或恢复记录时，用设置里的备份导出，不要用日志。帮助与反馈页也可以单独清除诊断日志。
                    """),
            FAQItem(id: "privacy.third",
                    question: "身份码和快递图标会涉及第三方授权吗？",
                    answer: """
                    身份码入口只是跳转到淘宝、菜鸟或拼多多的页面，不抓取对方页面、订单或登录状态。快递公司和驿站的图标只用来表示取件来源，版权属于各自权利人，不代表合作或得到授权。

                    第三方 App 打开后如何使用你的账号，由对方自己的设置和隐私规则决定。
                    """),
            FAQItem(id: "privacy.update",
                    question: "App 会联网检查更新吗？",
                    answer: """
                    关于页可能向 Apple 的 App Store 查询当前线上版本，用来告诉你是否有新版本，并会把结果在本地缓存一段时间。查询请求只带应用标识，不包含取件记录，也不影响正在使用的功能。

                    检查失败时只是不显示更新提示，已有记录和本地解析照常工作。
                    """),
        ]),

        FAQGroup(id: "subscription", title: "Codelumi Pro 与恢复购买", items: [
            FAQItem(id: "pro.features",
                    question: "Codelumi Pro 包含哪些功能？",
                    answer: """
                    完整版解锁更大的小组件尺寸、实时活动、修改重复件判断字段、超时未取提醒、重复提醒和到达提醒、iCloud 同步，以及不限同屏显示条数和本地存储上限。

                    免费版仍能录入、解析、编辑、查看、搜索和分享取件码，也能使用基础通知、取件码外观、组件字号和背景、备份导入导出。
                    """, images: [
                        FAQImage(asset: "GuideSubscription",
                                 caption: "Codelumi Pro 页面：展示当前权益状态、包含的功能以及恢复购买入口；具体可用能力以 App 内页面为准。")
                    ]),
            FAQItem(id: "pro.free",
                    question: "不购买会限制到什么程度？",
                    answer: """
                    免费版同一屏最多显示四条待取，本地最多保存 50 条记录，超过上限后入库时会按最旧记录淘汰。桌面组件的大号和竖版超大号、实时活动、到达提醒、超时和重复提醒、iCloud 同步以及判重字段调整属于完整版。

                    每日定时提醒、入库通知、取件码颜色和样式、备份导出与导入不因免费版而被关闭。
                    """),
            FAQItem(id: "pro.buy",
                    question: "购买后在哪里恢复？",
                    answer: """
                    重新安装或换设备后，在同一 Apple ID 下打开 Codelumi 的解锁页，点恢复购买，应用会向 App Store 查询有效交易。按年和永久购买按当前地区的实际商品处理，价格以 App Store 页面显示为准。

                    恢复时需要系统内购能联网，并确认当前登录的 Apple ID 是购买时那个。购买失败的支付问题由 Apple 处理，不影响已保存的取件记录。
                    """),
            FAQItem(id: "pro.restore",
                    question: "恢复购买提示没有找到有效记录怎么办？",
                    answer: """
                    先确认 Apple ID 是否与购买时一致，再确认系统内购可以联网，然后重试。有效中的订阅或永久购买会重新激活；已过期、已退款或不在当前 Apple ID 下的交易可能查不到。

                    以前买过旧商品的老用户也由 StoreKit 识别交易。换过账号、家庭共享或地区时更容易出现查不到，先核对订单上的账号，再带上购买时间反馈。
                    """),
            FAQItem(id: "pro.migrate",
                    question: "以前买过月付、年付或旧永久商品，更新后还算吗？",
                    answer: """
                    由 StoreKit 查询当前 Apple ID 的有效交易，仍在有效期内的旧订阅和合格的历史购买会继续识别为完整版；到期、撤销或退款的交易不会继续解锁。

                    如果恢复后没有生效，先确认订单还在有效期内并保留原购买账号。记录本身不会因为权益暂时没恢复而删除。
                    """),
            FAQItem(id: "pro.pay",
                    question: "购买失败或页面没有可购买商品怎么办？",
                    answer: """
                    通常是 Apple ID、支付方式、家长控制或商店地区限制。购买由系统内购页面完成，Codelumi 不收集银行卡和支付密码，支付失败也不会改动本机记录。

                    稍后在同一个解锁页重试，或先在 App Store 确认账号和付款方式。恢复购买和重新购买是两件事，已有有效交易时不需要重复付款。
                    """),
        ]),

        FAQGroup(id: "feedback", title: "指南与反馈", items: [
            FAQItem(id: "feedback.guide",
                    question: "指南怎么搜索，怎么跳着看？",
                    answer: """
                    打开设置 › 帮助与反馈 › Codelumi 指南，首页能直接搜问题或答案里的词；点一章看这一章的问题列表，点某一条看完整回答；相关问题可以用底部的另请参阅跳到同章内容。

                    指南内容随 App 离线保存，不需要网络。每页右上角还有目录，可以随时跳到别的章或具体问题。
                    """, images: [
                        FAQImage(asset: "GuideHelp",
                                 caption: "帮助与反馈：可以从这里进入 Codelumi 指南、导出诊断日志或联系开发者；「反馈时附带诊断日志」可按需关闭。")
                    ]),
            FAQItem(id: "feedback.mail",
                    question: "反馈问题时写什么更有用？",
                    answer: """
                    写清手机型号、iOS 版本、你在哪一步操作、屏幕看到了什么，例如「在小组件上点勾选后约几秒条目才消失」。能复现的话，说明每次都会还是偶尔出现。

                    在设置 › 帮助与反馈 › 咨询或反馈里可以发邮件，并可选择是否附带诊断日志；日志不含取件码和短信内容。公开平台反馈时请遮住取件码、手机号和地址。
                    """),
            FAQItem(id: "feedback.contact",
                    question: "在哪里联系开发者？",
                    answer: """
                    设置 › 帮助与反馈 › 联系方式里列出了邮箱和社交平台入口；没有配置邮件账号时，帮助页也会给出可复制的邮箱地址。

                    解析失败可以把原文样本脱敏后发来，界面问题可以带截图。涉及账号和购买的反馈，带上 Apple ID 对应的订单时间即可，不要把密码或完整订单号公开贴出。
                    """, images: [
                        FAQImage(asset: "GuideContact",
                                 caption: "联系方式：邮箱、小红书、抖音与微信公众号；反馈问题时附上系统版本和复现步骤更容易定位。")
                    ]),
        ]),
    ]
}
