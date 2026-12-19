import SwiftUI

// MARK: ============================================================================
// 关于 Codelumi › 开源项目 / 特别鸣谢（2026-11-21 开发者）
//
// 口径（开发者 2026-11-21 第二次强调）：**页面上不写解释文字**。
//   · 开源项目：只有两个仓库，点进去自己看。
//   · 特别鸣谢：名单本身，一行分组标题足够。
// 两页都不放 IPA / 构建产物 / 签名私钥，这条写在 README 里，不写在 App 里。
// ============================================================================

/// GitHub 仓库地址（与 README 一致；改地址前先确认旧地址还能 301）
enum OpenSourceLinks {
    static let codelumiApp = URL(string: "https://github.com/Zhangwangning/Codelumi")!
    static let shortcuts = URL(string: "https://github.com/Zhangwangning/shortcut_pickup_code")!

    struct Repo: Identifiable {
        let name: String
        let symbol: String
        let tint: Color
        let url: URL
        var id: String { name }
    }

    static let repos: [Repo] = [
        Repo(name: "Codelumi",
             symbol: "app.badge.checkmark.fill",
             tint: AppTheme.indigo,
             url: codelumiApp),
        Repo(name: "快递取件码",
             symbol: "wand.and.stars",
             tint: AppTheme.amber,
             url: shortcuts),
    ]
}

// MARK: - 开源项目

struct OpenSourceView: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                VStack(spacing: 0) {
                    ForEach(Array(OpenSourceLinks.repos.enumerated()), id: \.element.id) { index, repo in
                        if index > 0 { SettingsDivider() }
                        Link(destination: repo.url) { row(repo) }
                            .buttonStyle(.plain)
                    }
                }
                .settingsCard()

                PageFooter()
            }
            .padding(.horizontal, AppTheme.hInset)
            .padding(.top, 12)
            .padding(.bottom, 40)
            .frame(maxWidth: AppTheme.contentMaxWidth)
            .frame(maxWidth: .infinity)
        }
        .background(AppTheme.pageBackground)
        .navigationTitle("开源项目信息")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ repo: OpenSourceLinks.Repo) -> some View {
        HStack(spacing: 12) {
            Image(systemName: repo.symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(repo.tint, in: .rect(cornerRadius: 8, style: .continuous))

            Text(repo.name)
                .font(AppTheme.TypeScale.rowTitle)
                .foregroundStyle(.primary)

            Spacer(minLength: 8)

            // 🔴 2026-11-22 开发者：跳转箭头改成 **Apple 蓝色文字「进一步了解」**。
            //    箭头只说明「能点」，一句话才说明「点进去看什么」。
            //    蓝色用系统语义色 `Color.blue`（#007AFF），不用 `AppTheme.accent`。
            Text("进一步了解")
                .font(AppTheme.TypeScale.bodyMedium)
                .foregroundStyle(Color.blue)
                .lineLimit(1)
                .layoutPriority(1)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
        .contentShape(.rect)
    }
}

// MARK: - 特别鸣谢

/// 只有名字（2026-11-21 开发者：不要图标、不要首字块 —— 没有头像，硬做图反而别扭）。
/// 版式按片尾字幕的思路：居中、留白、不加任何装饰。
struct CreditsView: View {
    /// 2026-11-24 开发者：项目金主，单独一栏。
    /// 点名字跳他的抖音主页（短链，装没装抖音都能落地：有 App 唤 App，没有就开网页版）。
    private let sponsorName = "@爱剪高压线"
    private let sponsorURL = URL(string: "https://v.douyin.com/WOhkP8Izcik/")!

    /// 2026-11-21 开发者给的名单（顺序即名单顺序，不代表重要程度）。
    private let testers = [
        "@我爱吃派大星", "@么么", "@很酷的Z", "@无言",
        "@青云", "@momo", "@春山springhil", "@低调肚兜",
        "@老姜不吃姜先生", "@张大胖", "@点点大王",
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                // 金主单列一栏：混在测试者里既说不清关系，也对不起这份支持。
                SectionHeader(title: "项目支持")
                sponsorCard

                SectionHeader(title: "深度测试与反馈")
                testersCard

                Text("排名不分先后")
                    .font(AppTheme.TypeScale.note)
                    .foregroundStyle(.tertiary)

                PageFooter()
            }
            .padding(.horizontal, AppTheme.hInset)
            .padding(.top, 12)
            .padding(.bottom, 40)
            .frame(maxWidth: AppTheme.contentMaxWidth)
            .frame(maxWidth: .infinity)
        }
        .background(AppTheme.pageBackground)
        .navigationTitle("特别鸣谢")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// 可点的那一个名字 —— 按**名片**排版，不是居中堆三行。
    ///
    /// 🔴 2026-11-24 走到第四版才定：
    ///    居中 + 名字 + 装饰线是最没设计感的一种（像占位符）。
    ///    名片的三要素是 **左对齐 / 层级 / 一个小标签**：
    ///    · 顶部 `SPONSOR` 拉字距的金色小字 —— 装饰性标签，不参与本地化（分区标题已经是中文）；
    ///    · 名字 22pt semibold 顶在第二层，是全卡唯一的视觉重心；
    ///    · 副标压在最底下，说明身份而不是重复标题。
    private var sponsorCard: some View {
        Button {
            UIApplication.shared.open(sponsorURL, options: [:], completionHandler: nil)
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                // 顶部一行两个小标签，把卡片的左右都占住 ——
                // 只放左边一个，右边就是一块空，看着像没排完。
                // 金色 SPONSOR 是身份，灰色「抖音」是渠道（点了会去哪），语义分层。
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text("SPONSOR")
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(2)
                        .foregroundStyle(AppTheme.sponsorInk)

                    Spacer(minLength: 8)
                }

                Text(sponsorName)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.primary)
                    .padding(.top, 10)

                // 副标靠右下：四个元素各占一角（SPONSOR 左上 / 抖音右上 /
                // 名字左中 / 这句右下），左右两边都被内容"贴住"，
                // 卡片才不会一边满一边空。
                // 🔴 2026-12-07 开发者：这句话与 ID 名称保持左对齐。
                Text("感谢对 Codelumi 的支持")
                    .font(AppTheme.TypeScale.note)
                    .foregroundStyle(.tertiary)
                    .padding(.top, 7)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.top, 22)
            .padding(.bottom, 27)

            // 卡片内容按圆角裁（不含人物 —— 人物在最外层 overlay，见下）
            .clipShape(.rect(cornerRadius: AppTheme.cardRadius, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        // 带颜色的液态玻璃：走过去 2026-11 建好的兼容层 ——
        // iOS 26+ 且「外观 › 液态玻璃」开着时是真玻璃（还能按下形变），
        // 否则回落系统毛玻璃 + 同色叠层，观感接近。
        // tint 给 0.16 而不是实色：毛玻璃分支会把 tint **叠两层**
        // （有效不透明度 ≈ 1-(1-0.16)² ≈ 0.29），太浓就成一块金牌了。
        .appGlass(.rect(cornerRadius: AppTheme.cardRadius, style: .continuous),
                  tint: AppTheme.sponsorGlass.opacity(0.20),
                  interactive: true)
        // 一圈 1pt 淡金描边收边界：玻璃自带高光边，但在纯色页底上太淡，
        // 加这一道才看得出「这是金色的卡」而不是「一张灰卡泛黄」。
        .overlay {
            RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
                .strokeBorder(AppTheme.sponsorInk.opacity(0.35), lineWidth: 1)
                .allowsHitTesting(false)
        }
        // 🔴 2026-12-07 开发者：让头部打破卡片边界，下半身仍在卡内 —— 高级感来自这层"穿出去"。
        //    必须放在 appGlass / clipShape **之后**，否则会被裁掉。
        //    `allowsHitTesting(false)` 保证点人物仍然触发整卡跳转。
        .overlay(alignment: .bottom) {
            // 底对齐：人像脚贴住卡片底边，头自然向上溢出。
            // 水平靠右用 frame(maxWidth:alignment:) 而不是 bottomTrailing —— 后者
            // 会让图片的底部也跟着走，图比卡高时会整块沉到卡外。
            Image("SponsorAvatar")
                .resizable()
                .scaledToFit()
                .frame(height: 158)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .offset(x: -4)
                // overlay 的对齐点比卡片底边低约 40pt（Button 的 frame 含外边距），
                // 用 offset 往下压正好抵消，图底才会真正贴住卡片底。
                .offset(y: 0)
                // 只裁右下角，让图片右下与卡片圆角严丝合缝
                .mask(
                    UnevenRoundedRectangle(
                        bottomTrailingRadius: AppTheme.cardRadius,
                        style: .continuous
                    )
                )
                .allowsHitTesting(false)
        }
    }

    private var testersCard: some View {
        VStack(spacing: 16) {
            ForEach(testers, id: \.self) { name in
                Text(name)
                    .font(.system(size: 17))
                    .foregroundStyle(.primary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
        .settingsCard()
    }
}
