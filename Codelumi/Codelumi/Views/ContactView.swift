import SwiftUI

// MARK: ============================================================================
// 联系方式（2026-11-01 开发者第二版要求）
//
// 交互口径：
//   · 每行显示**平台名 + 账号名**（不是那串 ID——ID 对用户没有意义）；
//   · 行尾动作写明做什么：「写邮件」「去小红书」「去抖音」；
//   · 2026-11-24 改：邮箱从「只能复制」改成**一键唤起邮件**（mailto 会预填收件人与主题，
//     原来注释里"还得自己填收件人"的判断是错的）；长按仍可复制，
//     唤起失败（设备没配邮箱账号）也会自动复制并提示。
//   · **不再展示二维码**；
//   · 微信公众号没有可用的跳转方式（`weixin://` 只能打开微信本体，定位不到某个公众号），
//     按要求改成直接展示开发者给的那张「微信搜一搜 极客ZHANG」横幅。
//
// 🔴 账号口径（改前核对）：
//    邮箱 zhang_wangning@126.com、小红书「极客 ZHANG」、
//    抖音「John Wayne」、公众号「极客 ZHANG」。
// ============================================================================

private enum ContactLink {
    /// 小红书主页（开发者给的口令链接，会跳到 App 或网页）
    static let xiaohongshu = URL(string: "https://xhslink.cn/o/7EXKCLCJzB0")!
    /// 抖音主页（分享短链；不装抖音会落到网页版）
    static let douyin = URL(string: "https://v.douyin.com/jUUUICs4WuY/")!
}

struct ContactView: View {
    @State private var copiedMail = false
    /// 邮箱唤起失败、已退回复制
    @State private var mailFallbackCopied = false
    /// 小红书/抖音链接打不开
    @State private var linkOpenFailed = false

    private let mail = FeedbackModel.mail

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                rowsCard
                wechatImage
            }
            .padding(.horizontal, AppTheme.hInset)
            .padding(.top, 12)
            .padding(.bottom, 40)
            .frame(maxWidth: AppTheme.contentMaxWidth)
            .frame(maxWidth: .infinity)
        }
        .background(AppTheme.pageBackground)
        .navigationTitle("联系方式")
        .navigationBarTitleDisplayMode(.inline)
        .alert("已复制邮箱", isPresented: $mailFallbackCopied) {
            Button("好", role: .cancel) {}
        } message: {
            Text("这台设备还没设置邮箱账号。地址已经复制，粘贴到任意邮件 App 都能发给我。")
        }
        .alert("打不开链接", isPresented: $linkOpenFailed) {
            Button("好", role: .cancel) {}
        } message: {
            Text("系统没有能打开这个链接的 App，请稍后再试。")
        }
    }

    // MARK: 三个渠道

    private var rowsCard: some View {
        VStack(spacing: 0) {
            // 邮箱：点一下直接写邮件（收件人 + 主题已填好）；长按可复制
            Button {
                writeMail()
            } label: {
                SettingsRow(symbol: "envelope.fill", imageAsset: "IconMail",
                            title: "邮箱", subtitle: mail, subtitleOneLine: true,
                            detail: copiedMail ? "已复制" : "写邮件",
                            showsChevron: false)
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button {
                    copyMail()
                } label: {
                    Label("复制邮箱地址", systemImage: "doc.on.doc")
                }
            }

            SettingsDivider()

            Button {
                open(ContactLink.xiaohongshu, id: "xhs")
            } label: {
                SettingsRow(symbol: "heart.fill", imageAsset: "IconXiaohongshu",
                            title: "小红书", subtitle: "@极客 ZHANG",
                            detail: "去小红书")
            }
            .buttonStyle(.plain)

            SettingsDivider()

            Button {
                open(ContactLink.douyin, id: "douyin")
            } label: {
                SettingsRow(symbol: "music.note", imageAsset: "IconDouyin",
                            title: "抖音", subtitle: "@John Wayne",
                            detail: "去抖音")
            }
            .buttonStyle(.plain)
        }
        .settingsCard()
    }

    // MARK: 微信公众号（只放图片）

    /// 2026-11-01 开发者：**只放那张图**，不要卡片边框、不要标题、不要微信图标。
    /// 图里的二维码与「微信搜一搜 极客ZHANG」已经是完整信息，再加一层壳就是重复。
    /// 下方这句话的用途是**引导反馈**，不是引导关注 —— 措辞要克制。
    private var wechatImage: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image("QRWeChatBanner")
                .resizable()
                .interpolation(.high)
                .scaledToFit()

            Text("有使用上的问题，可以在公众号后台留言。")
                .font(AppTheme.TypeScale.note)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
    }

    // MARK: 动作

    /// 一键唤起邮件：`mailto` 会把收件人和主题带过去，比自己复制再切 App 少两步。
    /// 设备没配邮箱账号时 `open` 可能直接失败 —— 这时退回复制，不让用户卡住。
    private func writeMail() {
        DiagnosticsLog.record("contact", "compose mail")
        let subject = "Codelumi 反馈".addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "Codelumi"
        guard let url = URL(string: "mailto:\(mail)?subject=\(subject)") else {
            copyMail(); return
        }
        UIApplication.shared.open(url, options: [:]) { success in
            guard !success else { return }
            DispatchQueue.main.async {
                copyMail()
                mailFallbackCopied = true
            }
        }
    }

    private func copyMail() {
        UIPasteboard.general.string = mail
        DiagnosticsLog.record("contact", "copy mail")
        withAnimation(.snappy(duration: 0.2)) { copiedMail = true }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            withAnimation(.snappy(duration: 0.2)) { copiedMail = false }
        }
    }

    private func open(_ url: URL, id: String) {
        DiagnosticsLog.record("contact", "open \(id)")
        UIApplication.shared.open(url, options: [:]) { success in
            guard !success else { return }
            DispatchQueue.main.async { linkOpenFailed = true }
        }
    }
}
