import SwiftUI

// MARK: ============================================================================
// 版本历史（「我的 › 关于 › 版本」点开的二级页）
//
// 2026-09-24 开发者要求：把从 0 到现在的开发历程按版本总结，点版本号进来能看
// 每个版本的成果。
//
// 版式 = 时间线：左侧一条竖线串起各版本节点，当前版本（列表首项）用主题色
// 圆点 + 「当前版本」徽章高亮，历史版本灰点。每个版本一张卡：
//   版本号（大字等宽）· 日期 · 主题一句话 · 成果条目列表。
//
// 2026-11-15 开发者：「内测版本你可以写更新内容，但是后面的内测号 309、312 等也要
// 跟上，你把 1.0.0 的内测版本各版本内容也添加到版本历史页面中」。
//   → 1.0.0 卡片底部挂一个**可折叠的内测记录区**（默认收起，全铺开会把整页
//     拉到几万点高）。数据在 `BetaBuildLog.swift`，本页只负责画。
//   → 有折叠态就必须有 @State 了（`expandedBeta`），不再是纯静态页。
//
// 🔴 本页文案是**工作产出**，口径与对外承诺一致：
//   · 不出现「开发者」等对话称呼；
//   · 不写内测阶段的功能许诺，只写已经落地的成果。
//
// 🔴 2026-11-21 整页文案精简（用户原话，这是本页最重要的写作原则）：
//   「我是开发者，App 中的更新内容不是给我看的，是给用户看的，所以要精简，要有重点，
//     而不是长篇大论，告诉用户哪里有优化就行了」。
//   → 每个版本 2–7 条，**一条一句话**，只说「你现在能干什么 / 哪里变好了」；
//   → 不写实现：不出现 pt 数值、线程、字段名、「作用于当前可见集合（搜索、排序之后）」
//     这类只有写代码的人关心的定语；
//   → 已被移除的功能（纪念票、第三方模型通道、iPad 分栏）只留一句史实，不展开。
//   → 1.0.0 由 34 条降到 7 条，全页约 200 条降到 74 条。
// ============================================================================

struct VersionHistoryView: View {
    private struct Entry: Identifiable {
        let version: String
        let date: String
        let theme: String
        let highlights: [String]
        /// 这一版的内测构建记录（默认空 = 没有内测区）。目前只有 1.0.0 有。
        var beta: [BetaBuild] = []

        /// 🔴 身份必须用**版本号**，不能用 `UUID()`：
        /// `entries` 是 struct 的存储属性，视图结构体每被重建一次就重新生成一批 UUID，
        /// 而 `@State` 里的 UUID 是上一批的 —— 一改状态、外层 body 重算，
        /// `expandedBeta.contains(entry.id)` 就永远为假，表现为「点了展开又弹回去」。
        /// 版本号本来就是唯一的（1.0.0 那条重复的已合并），天然适合当身份。
        var id: String { version }
    }

    /// 展开了内测区的版本（按版本号记）。默认空 = 全部收起。
    @State private var expandedBeta: Set<String> = []

    /// 🔴 谁在最上面谁就是当前版本：不再手写 isCurrent，避免每发一版都要记得改上一个，
    ///    漏改就会出现两个"当前版本"（2026-11-05 开发者发现 0.3.1 还挂着标记）。
    private func isCurrent(_ entry: Entry) -> Bool {
        entries.first?.id == entry.id
    }

    private let entries: [Entry] = [
        Entry(version: "1.2.5", date: "2026-12-19", theme: "退货取件专用卡片 · 锁屏与灵动岛适配 · 全章指南配图", highlights: [
            "新增退货取件识别：从短信、通知或截图里识别退货申请与上门时段，并在待取、已取列表显示专用票根卡，单独呈现平台、商品和退货取件码。",
            "退货取件同步适配详情页、文本／识图添加确认页、锁屏实时活动和灵动岛。已取退货卡的取件码会划线并显示「已交寄」，相关按钮改为「标记为已退货」「已退货」和「恢复为待退货」。",
            "退货识别更谨慎：普通短信里的「支持退换货」「可预约上门取件」不会误判；只有取件码而缺少退货线索时仍按普通取件处理。承运方只在原文明确写出时显示，不再把运单号前缀误认成上门快递。",
            "取件码详情新增运单号显示：自动从短信、通知或截图提取，识别确认页不增加额外输入行。",
            "截屏识别地址更准：补全新截图中的驿站与门店地址，去掉混入地址的按钮文字、广告规格等无关尾巴。",
            "Codelumi 指南为全部章节补充实际界面截图与图注：从开始使用、图标与规则、添加识别、待取已取、详情统计、取件码管理，到桌面小组件、实时活动、退货取件、外观与身份码、数据备份同步、权限隐私和反馈都有对应示例。",
            "快捷指令章节新增自动化配置详情与自动化开关列表截图，并补充系统运行通知中自动化名称、触发条件和运行状态的说明，以及 iOS 27.2 前后关闭方式的差异。",
        ]),
        Entry(version: "1.2.4", date: "2026-12-18", theme: "截屏地址更准 · 编辑更顺手 · 材质与锁屏细节", highlights: [
            "截屏识别会从订单页提取取件点地址，已保存的记录重新识别后也能补上。",
            "修复丰巢带空格的取件码在重启 App 后可能消失的问题。",
            "详情编辑点键盘「完成」直接提交并收起键盘，不再插入换行。",
            "关闭液态玻璃后，详情页卡片与分享面板在浅色、深色下都看得清。",
            "锁屏实时活动的「深色 / 浅色」样式与设置里的预览保持一致。",
        ]),
        Entry(version: "1.2.3", date: "2026-12-15", theme: "权益恢复 · 小组件更顺手 · iCloud 合并重复数据", highlights: [
            "修复已解锁完整版的用户更新后原有权益可能未生效的问题。",
            "小组件新增取件码字号三档：标准、清晰、醒目，可在「待取清单」设置里调整。",
            "小组件勾选后支持立即更新、原生动画、同步实时活动三种节奏；待取数量会先更新，条目按所选节奏收起。",
            "同步实时活动在后台更新，不再拖慢小组件；修复只剩一条取件码时，锁屏卡片和灵动岛点「已取件」未能完成的问题。",
            "iCloud 同步新增「合并重复数据」：按当前重复件判断规则合并本机与云端记录，合并前会先确认规则。",
            "重新整理并修正 Codelumi 指南，覆盖全部功能，入口路径和说明更准确。",
        ]),
        Entry(version: "1.2.2", date: "2026-12-15", theme: "规则自由组合 · 到达提醒更顺手 · 小组件细节", highlights: [
            "自定义规则集新增「直接添加」：把多个驿站或快递柜合成一个组，组名会自动出现在图标管理，可单独配图；删除规则时，你换过的自定义图标会保留。",
            "到达提醒重新整理：通知里的驿站与快递柜收进「位置管理」，可搜索并直接进入定位与提醒；每个地点可绑定规则集里的驿站组，新建组时当前地点会自动选好。",
            "超时未取提醒新增更多时段：30 分钟、1 到 24 小时整点，以及 32、40、48 小时。",
            "实时活动默认保持关闭，可在设置里按需打开；锁屏卡片默认使用「默认」样式，也可照样预览并切换其他样式。",
            "待取清单小组件优化排布：数量、时间和地址更清楚，数量颜色会随背景与深色模式自动调整。",
            "设置页细节优化：深色模式配色更协调，界面切换更顺滑。",
            "关于页评价卡片更新文案；修复分享面板与列表选择态切换时的闪烁问题。",
        ]),
        Entry(version: "1.2.1", date: "2026-12-12", theme: "图标与规则自由配置 · Codelumi 指南 · 锁屏两档材质", highlights: [
            "新增「图标管理」：快递公司、驿站、电商、快递柜四类，都能给名字配自己的图；App 自带的图标也能换，换完还能恢复默认。",
            "换图标不用重启：卡片、详情、小组件、锁屏与灵动岛同时更新。卡片底色和取件码的颜色取自图标主色，换图即换色。",
            "新增「自定义规则集」：写一条规则，把短信里的原文换成你习惯的叫法，快递、驿站、地址、电商都能改。",
            "新增「Codelumi 指南」：九章四十余条，按功能分类讲清每一处怎么用、出问题按什么顺序查；支持搜索与逐条跳转。",
            "锁屏卡片新增两档材质：默认是品牌色背板加毛玻璃，液态玻璃则完全透明，壁纸直接透上来。",
            "小组件没有待取件时显示「暂无待取件」；锁屏与灵动岛的数量改成「还有 N 件」，不再把当前这条重复算进去。",
            "关于页新增评分卡；版本一行能直接看到有没有新版本，点一下去 App Store。",
            "修复：服务条款点开是空白、退回设置后整页点不动。",
            "修复：遇到「已送达…兔喜超市」这类短信时地址被截成一个字；补齐「兔喜超市」这个叫法。",
            "修复：自定义背景选纸纹时，小尺寸和中尺寸的标题被顶出画面。",
        ]),
        Entry(version: "1.2.0", date: "2026-12-09", theme: "小组件自定义背景 · 订阅与提醒修复", highlights: [
            "新增：小组件可换自己的背景图，每款单独设置，互不影响。",
            "新增：背景支持填充、适应、拉伸、平铺四种显示方式。",
            "新增：背景模糊四档可调。图片颜色太杂时打开，文字更清楚。",
            "新增：自定义背景下的文字按图片明暗自动换黑白，取件码信息始终看得清。",
            "修复：在 TestFlight 里买的模拟订阅，装正式版后仍显示已开通。",
            "修复：已取走的件，过 24 小时又被弹「还没取」提醒。",
            "修复：驿站编辑与添加是两个界面，现在统一成弹窗。",
            "变化：常见问题新增自动化、驿站管理、订阅三组，共九条。",
        ], beta: BetaBuildLog.all),
        Entry(version: "1.1.1", date: "2026-12-07", theme: "纸箱图标 · 会员状态 · 解析修正", highlights: [
            "图标新增第 16 套「纸箱包裹」。",
            "特别鸣谢页：「项目支持」卡片加入赞助者的卡通形象，点卡片可跳到其抖音主页。",
            "会员状态分开显示：体验会员、年费会员、永久会员，年费带到期日。",
            "解析修正三处：「取件码 3号柜322041」这种柜号与码连写的短信能识别了；地址开头不再挂着「取件码 …，」这一截；手动粘贴多条短信时，「第四条短信：」这类标注不再粘进地址。",
        ], beta: BetaBuildLog.all),
        Entry(version: "1.1.0", date: "2026-11-27", theme: "截屏也能识别 · 教程换成实拍图", highlights: [
            "新增「截屏解析」：截一张图就能读出取件码和地址，不用手打。",
            "一张长截图里的十几条消息能全部认出来了 —— 之前只认顶部几条，现在整屏都读。",
            "教程换成实拍截图，一步步对着做；左右翻页看，不用再读一长串文字。",
            "iOS 27 以下的系统，短信解析页底部多了「需手动配置自动化」，点一下直接跳到快捷指令 App。",
            "补上「27-D439」这种字母夹在中间的取件码。",
            "识别更准：被折成两行的地址能拼回来了；地址不会再被误认成「退货」这类状态词。",
            "底部标签栏会在下滑时自动收成左下角的小圆（iOS 26 起），设置里可以关掉。",
            "识别结果页的布局修正：卡片、标签、按钮各归其位，不再左右偏移。",
            "快捷指令动作新增返回值「是 / 否」，用来决定这条短信要不要处理：是 = 确实是取件短信且已收录，可以接着把它标记为已读；否 = 不是，跳过不动。",
            "重复件也会提醒了：同一条短信再次进来、或已取的件又到件，都会推通知。",
            "判重字段可以调：除取件码外，还能勾选快递公司、短信平台、快递柜货架、快递驿站、取件地址一起核对。",
            "取件地址更干净：「到店」「提取」这类词不再粘在地址前后。",
            "顺丰卡片的颜色统一了，详情页原本是灰的，现在跟列表、识别页一致。",
            "快捷指令新增「将结果添加到提示词」：把短信或截图套进提取提示词，直接交给大模型用。",
            "「解析文本录入Codelumi」能直接吃大模型返回的 JSON 了，一次多条也行。",
            "灵动岛与锁屏卡片的说明文字重写，去掉术语，讲人话。",
        ], beta: BetaBuildLog.all),
        Entry(version: "1.0.0", date: "2026-12-05", theme: "首个正式版 · 定名 Codelumi（珞米）", highlights: [
            "纯本地运行：记录只存在你的手机上，不联网、不上传、不需要注册。短信与图片的解析全部在设备本地完成，飞行模式下也能用。",
            "自动收录：通过快捷指令把取件短信自动送进来，支持关键词过滤、只处理含取件码的短信。也可以手动粘贴短信、拍照或截屏识别。",
            "取件码管理：待取 / 已取两个列表，一键标记已取，支持删除、恢复、批量操作。取件码支持数字、字母、带横杠的组合格式。",
            "驿站分组：按一个取件地点归组，同一驿站的多件包裹收在一起，到店一次取完。分组方式会记住，待取页、已取页与桌面小组件共用同一套排序。",
            "搜索与筛选：按快递公司、驿站、日期筛选，支持关键词搜索。",
            "统计页：按月看收件数量、驿站分布、取件及时率。",
            "桌面小组件 16 款：一张清单（小中大可就地换尺寸），加上取件进度、最近一件、驿站分布、最久未取、单个取件码各按尺寸分开。背景可选真透明或液态玻璃；显示内容可自定义。",
            "锁屏与灵动岛：待取数量实时显示，取件后自动更新。",
            "通知：取件或删除后自动撤掉通知中心里那条，不再堆积。",
            "iCloud 同步（默认关闭）：走你自己的 iCloud 账号，多台设备自动合并，不经过开发者服务器。",
            "图标可换：设置里 15 套内置图标任选。",
            "外观与字号：浅色 / 深色 / 跟随系统，字号可调，支持简体中文与繁體中文。",
            "数据导出：把全部记录导出成文本，换机或备份用。",
            "隐私：没有广告，没有第三方统计 SDK，不追踪任何行为。",
            "支持 iOS 17 及以上的 iPhone。",
        ], beta: BetaBuildLog.all),
    ]

    var body: some View {
        // 🔴 2026-10-25：底色改用 ZStack 独立铺一层 ——
        // 原先 `.background(...)` 挂在 ScrollView 上，在分栏 detail 列里撑不满，
        // 露出 NavigationStack 的默认白底，表现为「右栏整片白、左栏浅灰」。
        ZStack {
            AppTheme.pageBackground
                .ignoresSafeArea()

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        intro
                        // 2026-12-11 晚 老大：当前版本单独一张大卡，历史版本继续走下面的竖轴
                        if let current = shownEntries.first {
                            currentVersionCard(current)
                        }
                        timeline
                    }
                    .padding(.horizontal, AppTheme.hInset)
                    .padding(.top, 8)
                    .padding(.bottom, 110)
                }
                // 截图脚手架：`-e '{"SCROLL_BOTTOM":"1"}'` 直接把初始位置锚到底部，
                // 用来拍 1.0.0 卡片末尾的内测区（simctl 没法滚动）。正式运行恒 .top。
                .defaultScrollAnchor(ProcessInfo.processInfo.environment["SCROLL_BOTTOM"] == "1" ? .bottom : .top)
                // 截图脚手架：`-e '{"SCROLL_TO":"beta"}'` 精确滚到内测区开头。
                .onAppear {
                    guard ProcessInfo.processInfo.environment["SCROLL_TO"] == "beta" else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        proxy.scrollTo("beta", anchor: .top)
                    }
                }
            }
        }
        .navigationTitle("版本历史")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            // 截图脚手架：`-e '{"BETA_EXPAND":"1"}'` 直接展开内测区，省得手点。
            // 全展开要滚很久，截图用 `BETA_EXPAND=1` + 顶部可见区域即可。
            if ProcessInfo.processInfo.environment["BETA_EXPAND"] == "1" {
                expandedBeta = Set(entries.filter { !$0.beta.isEmpty }.map(\.id))
            }
        }
        .cloaksTabBar()
        // 隐藏入口：命中后推凭证页，返回即回到版本历史，不留任何标记

    }

    // MARK: 页首

    private var intro: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Codelumi")
                .font(.system(size: 17, weight: .semibold))
            Text("从第一行代码到现在的每一步。取件数据默认只在本机，开启 iCloud 同步后也只在你自己的 iCloud 里。")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingsCard()
    }

    // MARK: 时间线
    //
    // 结构 = 每个版本一行（左轨道 + 右卡片），行间不设间距 —— 卡片自身的
    // bottom padding 负责拉开卡片距离，这样轨道的竖线能**连续贯穿**：
    //   · 首行：13pt 空白（对齐卡内标题行）→ 圆点 → 竖线延伸到行底；
    //   · 中间行：竖线接上来 → 圆点 → 竖线继续；
    //   · 末行：竖线接上来 → 圆点收尾。
    private var timeline: some View {
        // 首项（当前版本）已经在上面的独立大卡里画过，竖轴只串历史版本
        let shown = Array(shownEntries.dropFirst())
        return VStack(spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, entry in
                HStack(alignment: .top, spacing: 14) {
                    track(for: entry, at: index, isLast: index == shown.count - 1)

                    entryCard(entry)
                        .padding(.bottom, index == shown.count - 1 ? 0 : 16)
                }
            }
        }
    }

    /// 正常情况就是全部版本；截图脚手架 `BETA_ONLY=1` 时只留首条（1.0.0），
    /// 这样 1.0.0 卡片末尾的内测区不用滚动就能拍全。正式运行恒定走全量分支。
    private var shownEntries: [Entry] {
        ProcessInfo.processInfo.environment["BETA_ONLY"] == "1" ? Array(entries.prefix(1)) : entries
    }

    /// 左轨道：宽 16pt，圆点落在卡内标题的视觉中心高度（顶 13pt + 圆点半径）。
    /// 当前版本大卡：比历史条目更醒目（主题色描边 + 顶部小标 + 更大的版本号）。
    private func currentVersionCard(_ entry: Entry) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("最新")
                    .font(.system(size: 10.5, weight: .bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(AppTheme.accent.opacity(0.16), in: .capsule)
                    .foregroundStyle(AppTheme.accent)

                Text("当前版本")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.tertiary)

                Spacer(minLength: 8)

                Text(entry.date)
                    .font(.system(size: 12, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(entry.version.L)
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(AppTheme.accent)
                Text("·")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.quaternary)
                Text(entry.theme.L)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 8) {
                ForEach(entry.highlights, id: \.self) { item in
                    HStack(alignment: .top, spacing: 8) {
                        Circle()
                            .fill(AppTheme.accent)
                            .frame(width: 4, height: 4)
                            .padding(.top, 6)

                        Text(item.L)
                            .font(.system(size: 13))
                            .foregroundStyle(.primary.opacity(0.85))
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingsCard()
        .overlay {
            RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
                .stroke(AppTheme.accent.opacity(0.22), lineWidth: 1)
        }
    }

    private func track(for entry: Entry, at index: Int, isLast: Bool) -> some View {
        VStack(spacing: 0) {
            if index > 0 {
                Rectangle()
                    .fill(trackColor)
                    .frame(width: 1.5, height: 13)
            } else {
                Color.clear.frame(height: 13)
            }

            Circle()
                .fill(isCurrent(entry) ? AppTheme.accent : Color(.tertiaryLabel).opacity(0.6))
                .frame(width: isCurrent(entry) ? 12 : 8,
                       height: isCurrent(entry) ? 12 : 8)
                .overlay {
                    if isCurrent(entry) {
                        Circle()
                            .stroke(AppTheme.accent.opacity(0.25), lineWidth: 4)
                    }
                }

            if !isLast {
                Rectangle()
                    .fill(trackColor)
                    .frame(width: 1.5)
                    .frame(maxHeight: .infinity)
            }
        }
        .frame(width: 16)
    }

    private var trackColor: Color { Color(.tertiaryLabel).opacity(0.25) }

    private func entryCard(_ entry: Entry) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(entry.version.L)
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(isCurrent(entry) ? AppTheme.accent : .primary)

                if isCurrent(entry) {
                    Text("当前版本")
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(AppTheme.accent.opacity(0.14), in: .capsule)
                        .foregroundStyle(AppTheme.accent)
                }

                Spacer(minLength: 8)

                Text("更新于 \(entry.date)")
                    .font(.system(size: 12, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
                    .accessibilityLabel("更新于 \(entry.date)")
            }

            Text(entry.theme.L)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 8) {
                ForEach(entry.highlights, id: \.self) { item in
                    HStack(alignment: .top, spacing: 8) {
                        Circle()
                            .fill(isCurrent(entry) ? AppTheme.accent : Color(.tertiaryLabel))
                            .frame(width: 4, height: 4)
                            .padding(.top, 6)

                        Text(item.L)
                            .font(.system(size: 13))
                            .foregroundStyle(.primary.opacity(0.82))
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            if !entry.beta.isEmpty {
                betaSection(entry)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingsCard()
    }

    // MARK: 内测记录（折叠区）
    //
    // 只挂在 1.0.0 卡内。收起时是一行"本次正式版之前，1.0.0 一共推了 N 次构建"，
    // 展开后按构建号倒序逐条列出「构建 312 · 2026-11-15」+ 这一版改了什么。
    // 不用 DisclosureGroup：系统那套会自带一圈缩进和灰底，跟卡内的排版打架。

    private func betaSection(_ entry: Entry) -> some View {
        let expanded = expandedBeta.contains(entry.id)

        return VStack(alignment: .leading, spacing: 0) {
            Rectangle()
                .fill(Color(.separator).opacity(0.5))
                .frame(height: 0.5)
                .padding(.bottom, 12)

            Button {
                withAnimation(.snappy(duration: 0.26)) {
                    if expanded {
                        expandedBeta.remove(entry.id)
                    } else {
                        expandedBeta.insert(entry.id)
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "hammer.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AppTheme.accent)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(entry.version) 内测记录")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.primary)

                        Text("\(entry.beta.count) 个构建 · 每个构建改了什么")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }

                    Spacer(minLength: 8)

                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                VStack(alignment: .leading, spacing: 0) {
                    // 2026-11-21 开发者：这一类说明（iPad / 折叠屏 / 分栏）整段去掉，
                    // 内测记录只写「改了什么」。
                    Text("以下是 TestFlight 的逐次构建记录。")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 10)
                        .padding(.bottom, 4)

                    ForEach(Array(entry.beta.enumerated()), id: \.element.id) { index, build in
                        betaRow(build,
                                isLatest: index == 0,
                                isLast: index == entry.beta.count - 1)
                    }
                }
                .padding(.top, 12)
            }
        }
        .id("beta")
    }

    private func betaRow(_ build: BetaBuild, isLatest: Bool, isLast: Bool) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                // 🔴 行内不再重复写 "1.0.0 (312)"：分区标题已经写明版本号，
                //    逐行都带一遍 1.0.0 反而像"版本号又重复了"（开发者 2026-11-15 的要求）。
                Text("构建 \(build.build)")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(isLatest ? AppTheme.accent : .secondary)

                if isLatest {
                    Text("最新构建")
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(AppTheme.accent.opacity(0.14), in: .capsule)
                        .foregroundStyle(AppTheme.accent)
                }

                Spacer(minLength: 8)

                Text(build.date)
                    .font(.system(size: 11, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }

            VStack(alignment: .leading, spacing: 5) {
                ForEach(build.points, id: \.self) { point in
                    HStack(alignment: .top, spacing: 7) {
                        Circle()
                            .fill(Color(.tertiaryLabel))
                            .frame(width: 3, height: 3)
                            .padding(.top, 6)

                        Text(point.L)
                            .font(.system(size: 12))
                            .foregroundStyle(.primary.opacity(0.72))
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.leading, 2)
        }
        .padding(.bottom, isLast ? 0 : 12)
        .overlay(alignment: .bottom) {
            if !isLast {
                Rectangle()
                    .fill(Color(.separator).opacity(0.35))
                    .frame(height: 0.5)
                    .padding(.bottom, 6)
            }
        }
    }
}
