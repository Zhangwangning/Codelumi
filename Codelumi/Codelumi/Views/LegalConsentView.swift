import SwiftUI

// MARK: ============================================================================
// 首次启动的法律同意页
//
// 历史：
//   2026-11-01 首启必须先读并同意《使用条款》《隐私政策》；
//   2026-11-21 重做成「像 Apple 欢迎页」的一屏：本地、离线、没有账号一眼讲清；
//   2026-11-24 视觉重做（竖排品牌区、统一圆底图标、内容垂直居中）。
//
// 2026-11-24 第三次改（本次）：老大否掉了「点两次就放行」的两段式确认，明确要求
//   **强制阅读 + 强制勾选**。落地为三个硬条件：
//     ① 主按钮未勾选时**真禁用**（灰底灰字），点了只给拒绝回执（抖动 + 提示），绝不进入；
//     ② 勾选**只能用户自己点**，系统不再替他勾；
//     ③ 🔴 勾选前**必须先打开过一次《隐私政策》**（打开过即算触达，不要求读完、
//        不做计时 —— 合规要的是"明示同意 + 已触达"，不是折腾人）；
//        没读就点勾选 → 勾不上，勾选行抖动、隐私政策行闪一下、底部给提示。
//   条款区也随之升层级：单独一张**主色描边**卡，与上面三张「介绍性」卡片分开 ——
//   这一块是"你要做的事"，不是"我们的卖点"。
//
// 2026-11-24 同时删掉了「卸载 App 或删除记录后无法找回」那条提示：
//   首次启动就讲"丢数据"，语境不对（老大原话：首次使用你就提醒这个，不对吧）。
//   该说明保留在 App 内的使用教程与关于页。
// ============================================================================

struct LegalConsentView: View {
    /// 同意后回调（首启模式必传）
    var onAccept: () -> Void

    @State private var agreed = false
    @State private var showDeclineAlert = false

    /// 正在查看的文档（sheet）
    @State private var readingDoc: LegalDocument?
    /// 最近一次打开的文档，用于 dismiss 时记账
    @State private var lastDoc: LegalDocument?
    /// 已经打开过哪些文档（只在本页生命周期内有效）
    @State private var readDocs: Set<LegalDocument> = []

    /// 底部提示（未满足条件时的明确说明）
    @State private var hint: String?
    /// 抖动触发器（GeometryEffect 的 animatableData）
    @State private var ctaShake: CGFloat = 0
    @State private var toggleShake: CGFloat = 0
    /// 点勾选但没读隐私政策时，让隐私政策行闪一下
    @State private var pulsePrivacy = false

    /// 是否已满足「勾选」的前置条件
    private var canTickConsent: Bool { readDocs.contains(.privacy) }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        hero
                            .padding(.bottom, 26)

                        differentiators
                            .padding(.bottom, 22)

                        consentCard
                    }
                    .padding(.horizontal, AppTheme.hInset)
                    .padding(.vertical, 24)
                    // 内容列宽上限：iPhone 上就是满宽，iPad / Duo 展开时不至于拉成一条
                    .frame(maxWidth: AppTheme.contentMaxWidth, alignment: .leading)
                    // 内容不满一屏时整体垂直居中，贴顶排会在按钮上方空出一大截
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height, alignment: .center)
                }
                .background(AppTheme.pageBackground)
            }
            .safeAreaInset(edge: .bottom) { bottomBar }
            .toolbar(.hidden, for: .navigationBar)
            // 截图脚手架：
            //   CONSENT_SCAFFOLD=ready → 已读两份文档 + 已勾选（可直接点通过）
            //   CONSENT_SCAFFOLD=gated → 未读未勾 + 已显示拒绝提示（验收禁用态）
            .onAppear {
                guard BuildFlags.scaffoldsEnabled,
                      let mode = ProcessInfo.processInfo.environment["CONSENT_SCAFFOLD"] else { return }
                switch mode {
                case "ready":
                    readDocs = [.terms, .privacy]
                    agreed = true
                case "gated":
                    hint = "请先查看《隐私政策》，再勾选同意"
                case "doc":
                    // 验收文档页（simctl 点不了屏幕）
                    lastDoc = .privacy
                    readingDoc = .privacy
                case "skip":
                    // 直接放行，用于把「同意 → 引导」这条链路一次跑完（截图验收）
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { onAccept() }
                default:
                    break
                }
            }
        }
        .alert("需要同意后才能使用", isPresented: $showDeclineAlert) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text("《使用条款》与《隐私政策》说明了数据处理方式与使用规则。不同意的话，暂时无法使用Codelumi。")
        }
        .sheet(item: $readingDoc, onDismiss: {
            // 打开过就算"已阅读"（合规要的是触达与明示，不是计时/读完）
            if let doc = lastDoc { readDocs.insert(doc) }
            hint = nil
        }) { doc in
            // 🔴 不要再包 NavigationStack、也不要再加「完成」：
            //    LegalDocumentView 自带 NavigationStack + 标题 + 右上角「完成」，
            //    外面再套一层就会出现**两个完成按钮**（2026-11-24 老大截图指出）。
            LegalDocumentView(document: doc)
        }
    }

    // MARK: 顶部：图标 + 名称 + 一句话主张 + 离线标签

    private var hero: some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(AppIconStore.current.assetName)
                .resizable()
                .interpolation(.high)
                .frame(width: 64, height: 64)
                .clipShape(.rect(cornerRadius: 64 * 0.2237, style: .continuous))
                .padding(.bottom, 14)

            Text("Codelumi")
                .font(.system(.title, design: .rounded).weight(.bold))
                .padding(.bottom, 5)

            Text("取件码，只留在你手机上")
                .font(AppTheme.TypeScale.body)
                .foregroundStyle(.secondary)
                .padding(.bottom, 11)

            HStack(spacing: 5) {
                Image(systemName: "wifi.slash")
                    .font(.system(size: 11, weight: .semibold))
                Text("全程离线 · 不需要账号")
                    .font(AppTheme.TypeScale.badge)
            }
            .foregroundStyle(AppTheme.accent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Codelumi。取件码，只留在你手机上。全程离线，不需要账号。")
    }

    // MARK: 三句差异点

    private var differentiators: some View {
        VStack(spacing: 0) {
            point(symbol: "wifi.slash", tint: AppTheme.accent,
                  title: "不联网") {
                "不看你的短信内容，也不往外发一个字节。"
            }
            SettingsDivider()
            point(symbol: "icloud.slash", tint: AppTheme.violet,
                  title: "不上传") {
                "没有开发者服务器，没有云端备份。"
            }
            SettingsDivider()
            point(symbol: "person.crop.circle.badge.xmark", tint: AppTheme.doneTint,
                  title: "不用注册") {
                "打开就能用，没有手机号和密码。"
            }
        }
        .settingsCard()
    }

    private func point(symbol: String, tint: Color, title: String,
                       @ViewBuilder detail: () -> String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            IconBadge(symbol: symbol, tint: tint, size: 30)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(AppTheme.TypeScale.rowTitleMedium)
                Text(detail())
                    .font(AppTheme.TypeScale.note)
                    .foregroundStyle(.secondary)
                    .lineSpacing(1.5)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .accessibilityElement(children: .combine)
    }

    // MARK: 同意区（本页唯一"必须完成"的动作）

    /// 结构 = 两个文档入口（隐私政策带"必读"）+ 分隔线 + 勾选。
    ///
    /// 2026-11-24 改：原先给它加了一圈 1pt 主色描边想让"必做项"更突出，
    /// 老大直接否掉（「太廉价」）—— iOS 原生分组列表**从不靠描边强调层级**，
    /// 那种蓝框只会像网页表单。现在与上面那张介绍卡用同一套卡片语言，
    /// 层级交给内容自己表达：「必读」标签、勾选状态、禁用态的主按钮。
    private var consentCard: some View {
        VStack(spacing: 0) {
            docRow(.terms)
            SettingsDivider()
            docRow(.privacy)
            SettingsDivider()
            consentToggle
        }
        .settingsCard()
    }

    private func docRow(_ doc: LegalDocument) -> some View {
        Button {
            open(doc)
        } label: {
            HStack(spacing: 12) {
                IconBadge(symbol: doc == .terms ? "doc.text.fill" : "hand.raised.fill",
                          tint: doc == .terms ? AppTheme.sky : AppTheme.doneTint,
                          size: 28)

                Text(doc.title)
                    .font(AppTheme.TypeScale.rowTitleMedium)
                    .foregroundStyle(.primary)

                Spacer(minLength: 0)

                if doc == .privacy {
                    if readDocs.contains(.privacy) {
                        // 读过：只留一个小勾，不再占视觉重量
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(AppTheme.doneTint)
                    } else {
                        Text("必读")
                            .font(AppTheme.TypeScale.badge)
                            .foregroundStyle(AppTheme.amber)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(AppTheme.amber.opacity(0.14), in: .capsule)
                    }
                }

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(.rect)
            .background {
                // 点勾选但没读时闪一下，把注意力引到"该先看这个"
                if doc == .privacy, pulsePrivacy {
                    Rectangle().fill(AppTheme.accent.opacity(0.10))
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint(doc == .privacy && !readDocs.contains(.privacy)
                           ? "必读，看完才能勾选同意" : "")
    }

    /// 勾选：**只能用户自己点**，且必须先读过隐私政策。
    private var consentToggle: some View {
        Button {
            toggleConsent()
        } label: {
            HStack(spacing: 11) {
                Image(systemName: agreed ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(agreed ? AppTheme.accent : Color(.tertiaryLabel))
                    .contentTransition(.symbolEffect(.replace))

                Text("我已阅读并同意以上条款")
                    .font(AppTheme.TypeScale.body)
                    .foregroundStyle(.primary)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .modifier(ShakeEffect(animatableData: toggleShake))
        .animation(.snappy(duration: 0.2), value: agreed)
        .accessibilityAddTraits(agreed ? [.isSelected] : [])
        .accessibilityHint(canTickConsent ? "" : "需先查看隐私政策")
    }

    private func toggleConsent() {
        if agreed {
            withAnimation(.snappy(duration: 0.2)) { agreed = false }
            hint = nil
            return
        }
        guard canTickConsent else {
            // 没读隐私政策：勾不上，给三重回执（抖动 + 闪行 + 文字）
            withAnimation(.linear(duration: 0.35)) { toggleShake += 1 }
            hint = "请先查看《隐私政策》，再勾选同意"
            flashPrivacyRow()
            return
        }
        withAnimation(.snappy(duration: 0.2)) { agreed = true }
        hint = nil
    }

    private func flashPrivacyRow() {
        withAnimation(.easeInOut(duration: 0.18)) { pulsePrivacy = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            withAnimation(.easeInOut(duration: 0.35)) { pulsePrivacy = false }
        }
    }

    private func open(_ doc: LegalDocument) {
        lastDoc = doc
        readingDoc = doc
        hint = nil
        if pulsePrivacy { withAnimation { pulsePrivacy = false } }
    }

    // MARK: 底部按钮

    private var bottomBar: some View {
        VStack(spacing: 8) {
            // 提示行固定占位（16pt），出没只做透明度，按钮不会被顶得上下跳
            HStack(spacing: 5) {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 11, weight: .semibold))
                Text(hint ?? " ")
                    .font(AppTheme.TypeScale.note)
            }
            .foregroundStyle(AppTheme.amber)
            .opacity(hint == nil ? 0 : 1)
            .frame(height: 16)
            .accessibilityHidden(hint == nil)

            Button {
                primaryAction()
            } label: {
                Text("同意并继续")
                    .font(.system(.body, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    // 未勾选 = **真·禁用态**：灰底灰字，不是"淡一点但仍像能点"。
                    // 让"还差一步"在视觉上没有任何歧义。
                    .background(agreed ? AppTheme.accent : Color(.systemGray5), in: .capsule)
                    .foregroundStyle(agreed ? Color.white : Color(.tertiaryLabel))
            }
            .buttonStyle(.plain)
            .modifier(ShakeEffect(animatableData: ctaShake))
            .animation(.snappy(duration: 0.2), value: agreed)
            .accessibilityHint(agreed ? "" : "需先勾选同意条款")

            Button {
                showDeclineAlert = true
            } label: {
                Text("不同意")
                    .font(AppTheme.TypeScale.note)
                    .foregroundStyle(.secondary)
                    .frame(minHeight: 30)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, AppTheme.hInset)
        .padding(.top, 6)
        .padding(.bottom, 6)
        .animation(.snappy(duration: 0.22), value: hint)
        .sensoryFeedback(.warning, trigger: ctaShake)
        .sensoryFeedback(.warning, trigger: toggleShake)
        // ⚠️ 这里**不要**再垫一层背景（.bar / 玻璃都不行）：底栏是
        //    `safeAreaInset(edge: .bottom)`，正文本来就不会滚到它下面。
    }

    private func primaryAction() {
        guard agreed else {
            // 禁用态被点：不进、不静默，给一个明确的拒绝回执
            withAnimation(.linear(duration: 0.35)) { ctaShake += 1 }
            hint = canTickConsent ? "请先勾选「我已阅读并同意以上条款」"
                                  : "请先查看《隐私政策》，再勾选同意"
            if !canTickConsent { flashPrivacyRow() }
            return
        }
        DiagnosticsLog.record("consent", "accepted")
        onAccept()
    }
}

// MARK: - 抖动

/// 未满足条件时给按钮/勾选行的横向抖动。
/// 用 `GeometryEffect` 而不是硬改 offset：可以直接叠在 `Button` 上，
/// 也不影响布局宽度。
private struct ShakeEffect: GeometryEffect {
    var travel: CGFloat = 7
    var shakesPerUnit: CGFloat = 3
    var animatableData: CGFloat

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(
            CGAffineTransform(translationX: travel * sin(animatableData * .pi * shakesPerUnit), y: 0)
        )
    }
}
