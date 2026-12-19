import SwiftUI
import AVKit
import SafariServices
import UIKit

// MARK: ============================================================================
// 设置 › 快捷指令自动化（2026-11-05 重构）
//
// 版式按开发者给的清单做：一行一个关键词，右侧「添加」，点开是弹出菜单：
//   · iCloud 链接（推荐，填了才有）
//   · 用文件导入（App 内自带已签名的文件）
//
// 🔴 **不显示「已导入」状态**：用户可能在快捷指令里删掉，App 无从得知，
//    显示状态只会制造"明明显示已导入却没生效"的误会。
//
// 🔴 自定义关键词仍不可行：未签名文件导入失败（已实测），
//    导入时询问（WFWorkflowImportQuestions）对触发器不生效（B1/B2 实测无弹窗），
//    所以只能提供预设关键词。
//
// 🔴 2026-11-11 开发者：**一键添加（iCloud 链接 / 文件导入）只在 iOS 27+ 可用**；
//    iOS 26 及更早的系统不支持导入带触发器的自动化，只能照下面「手动配置」
//    的步骤在「快捷指令」里自己新建一条。本页按系统版本分流，不给无用的按钮。
// ============================================================================

/// App 内打开网页（SFSafariViewController），不跳出 App
struct SafariSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        let config = SFSafariViewController.Configuration()
        config.entersReaderIfAvailable = false
        let vc = SFSafariViewController(url: url, configuration: config)
        vc.dismissButtonStyle = .close
        return vc
    }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

struct AutoRecordSettingsView: View {
    @State private var linkURL: URL?

    /// 两种解析方式（2026-11-25 开发者要求分栏）：
    /// 短信解析走「自动化 + 快捷指令」，截屏解析走照片识字。
    private enum GuideMode: String, CaseIterable, Identifiable {
        case message = "短信解析"
        case screenshot = "截屏解析"
        var id: String { rawValue }
        var title: String { rawValue }
    }
    @State private var mode: GuideMode = .message
    /// 分步教程当前第几张（0 基）。10 张图对应 10 步，文件名 Step01…Step10。
    @State private var stepIndex = 0
    private let messageStepCount = 10
    private let shotStepCount = 8
    /// 当前 tab 的步数：短信 10 张、截屏 8 张。
    private var stepCount: Int { mode == .message ? messageStepCount : shotStepCount }
    /// 底部按钮一直显示：iOS 27+ 短信页走导入，低版本短信页跳转 App，截屏页各版本走 iCloud。
    /// 当前页在**本 tab 图集**里的有效下标。切 tab 那一帧 stepIndex 可能还是旧页的值
    /// （比如短信页停在 9，截屏只有 8 张），不夹紧会取到不存在的图、渲染成空白。
    private var clampedStep: Int { min(max(stepIndex, 0), stepCount - 1) }

    /// 截屏解析的图集名（ShotStep01…ShotStep08），各系统版本共用同一套。
    private var shotImageName: String {
        String(format: "ShotStep%02d", clampedStep + 1)
    }


    /// 一键添加快捷指令（分享 .shortcut / 打开 iCloud 链接）只在 iOS 27+ 可用；
    /// iOS 26 及更早只能手动新建自动化（2026-11-11 开发者定）。
    private var quickImportAvailable: Bool {
        // 截图/验收脚手架：本机只有 iOS 27 运行时，用 FORCE_MANUAL_SHORTCUT=1
        // 模拟 iOS 26 及更早（Release 不含脚手架）。
        #if DEBUG
        if ProcessInfo.processInfo.environment["FORCE_MANUAL_SHORTCUT"] != nil { return false }
        #endif
        if #available(iOS 27.0, *) { return true } else { return false }
    }

    /// 页内播放器（2026-11-15 开发者：直接在页面里播，不要全屏弹出）
    @State private var player: AVPlayer?
    @State private var isPlaying = false
    @State private var progress: Double = 0          // 0…1，拖动进度条用
    @State private var isScrubbing = false
    @State private var timeObserver: Any?

    init() {
        #if DEBUG
        // 截图脚手架：`AUTOMATION_MODE=shot` 直接落到「截屏解析」那一页
        if ProcessInfo.processInfo.environment["AUTOMATION_MODE"] == "shot" {
            _mode = State(initialValue: .screenshot)
        }
        #endif
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                modeSwitch
                introCard

                if mode == .message {
                    manualSetupCard
                    linksCard
                } else {
                    shotCard
                }
            }
            .padding(.horizontal, AppTheme.hInset)
            .padding(.top, 16)
            .padding(.bottom, 28)
        }
        .background(AppTheme.pageBackground)
        // 让 ZStack 铺到屏幕下沿，padding 才算「距屏幕底」而不是「距安全区底」
        .onChange(of: mode) { _, _ in
            // 两页的教程图集完全不同（短信 10 张、截屏 8 张），页码不能共用 ——
            // 在短信页看到第 10 张再切到截屏页，会落到一个不存在的空图（2026-11-27 开发者反馈）。
            stepIndex = 0
        }
        .navigationTitle("快捷指令与自动化")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: Binding(
            get: { linkURL.map(WebLink.init) },
            set: { linkURL = $0?.url }
        )) { link in
            SafariSheet(url: link.url).ignoresSafeArea()
        }
    }

    // MARK: 主卡片（图标 + 两行字 + 主按钮）

    /// 系统原生分段控件（2026-11-26 开发者要求用原生组件）。
    private var modeSwitch: some View {
        Picker("", selection: $mode) {
            ForEach(GuideMode.allCases) { item in
                Text(item.title).tag(item)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    /// 选择行下方那行灰字    /// 分段控件下方那一行。
    /// 短信页是小标题（2026-11-26 开发者：换成「手动创建自动化教程」，并把卡片里重复的标题删掉）；
    /// 截屏页仍是灰字说明 —— 那边没有「教程」这层结构。
    @ViewBuilder
    private var modeSummary: some View {
        // 这两句都是「这一步该干什么」的教程标题，不是功能说明 —— 两页统一：
        // 不加粗、13pt、次级色，避免短信页看着像重点、截屏页像附注（2026-11-27 开发者）。
        Text(mode == .message ? "「短信解析」自动化配置步骤" : "「截屏解析」快捷指令配置步骤")
            .font(AppTheme.TypeScale.rowSubtitle)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }


    // MARK: 顶部说明卡（2026-12-13 参考同类产品的"先讲清这一步在干什么"）

    private var introCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(mode == .message ? "收到短信自动记一条" : "截图自动识字")
                    .font(AppTheme.TypeScale.rowTitle)
                Spacer(minLength: 8)
                // 只有短信解析受系统版本限制（导入带触发器的自动化要 iOS 27+）；
                // 截屏解析是普通快捷指令，任何版本都能加，所以那一页不挂版本标签。
                if mode == .message {
                    Text(quickImportAvailable ? "iOS 27+" : "手动配置")
                        .font(AppTheme.TypeScale.badge)
                        .foregroundStyle(quickImportAvailable ? AppTheme.doneTint : AppTheme.amber)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background {
                            Capsule().fill((quickImportAvailable ? AppTheme.doneTint : AppTheme.amber).opacity(0.14))
                        }
                }
            }

            Text(introText)
                .font(AppTheme.TypeScale.rowSubtitle)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            primaryAddButton
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .settingsCard()
    }

    /// 说明文字：短信页要讲清「点按钮添加 → 去自动化开开关」这一步，
    /// 截屏页没有版本与开关的限制，只说明它在做什么。
    private var introText: String {
        switch (mode, quickImportAvailable) {
        case (.message, true):
            return "点下面的按钮一键添加快捷指令，然后到「快捷指令 › 自动化」把开关打开即可。"
                + "取件码由系统识别后交给 Codelumi 记一条，全程不联网。"
        case (.message, false):
            return "当前系统不支持一键导入带触发器的自动化，点下面的按钮进「快捷指令」，照下面的步骤新建一条并打开开关。"
                + "取件码由系统识别后交给 Codelumi 记一条，全程不联网。"
        case (.screenshot, _):
            return "用系统「照片识字」读出截图里的取件码，再交给 Codelumi。全程不联网。"
        }
    }

    /// 卡内主按钮：iOS 27+ 点开菜单导入带触发器的快捷指令；低版本只能进「快捷指令」手动建。
    @ViewBuilder
    private var primaryAddButton: some View {
        if mode == .message, !quickImportAvailable {
            Button {
                openShortcutsApp()
            } label: {
                addButtonLabel("打开「快捷指令」App", fullWidth: true)
            }
            .buttonStyle(.plain)
        } else {
            let preset = mode == .message
                ? ShortcutAutomation.messagePreset
                : ShortcutAutomation.shotPreset
            Menu {
                if let link = ShortcutAutomation.icloudURL(for: preset.keyword) {
                    Button {
                        linkURL = link
                    } label: {
                        Label("iCloud 链接（推荐）", systemImage: "link")
                    }
                }
                Button {
                    guard let url = ShortcutAutomation.preparedImportURL(for: preset) else { return }
                    ShareSheetPresenter.present([url])
                } label: {
                    Label("用文件导入", systemImage: "square.and.arrow.down")
                }
            } label: {
                addButtonLabel(mode == .message ? "添加快捷指令自动化" : "添加快捷指令",
                               fullWidth: true)
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: 底部入口（常见问题）

    private var linksCard: some View {
        NavigationLink {
            GuideContainerView()
        } label: {
            linkRow(title: "自动化没跑起来？看常见问题",
                    symbol: "questionmark.circle.fill",
                    tint: AppTheme.sky)
        }
        .buttonStyle(.plain)
        .settingsCard()
    }

    private func linkRow(title: String, symbol: String, tint: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 17))
                .foregroundStyle(tint)
                .frame(width: 26)

            Text(title)
                .font(AppTheme.TypeScale.rowTitle)
                .foregroundStyle(.primary)

            Spacer(minLength: 8)

            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
        .contentShape(.rect)
    }

    // MARK: 机模（教程截图装在 iPhone 壳里，别让它看着像一张裸图）

    /// 机模：黑色边框 + 圆角 + 顶部灵动岛占位。
    /// 图本身是竖屏截图（1290×2796 一类），装进壳里只露上半段就够看清每一步。
    private func deviceStage(imageName: String) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                arrowSlot(.left)
                phoneShell(imageName: imageName)
                arrowSlot(.right)
            }
            .frame(maxWidth: .infinity)

            pageDots

            Text("\(clampedStep + 1) / \(stepCount)")
                .font(AppTheme.TypeScale.note)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .padding(.top, 6)
        }
    }

    /// 教程图本身是带机壳、带透明通道的 HEIF 实拍，直接铺在卡片上即可，
    /// 不要再套圆角/描边/投影（那就是给已经有壳的图再加一层壳）。
    private func phoneShell(imageName: String) -> some View {
        Image(imageName)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(height: 330)
            .accessibilityHidden(true)
    }

    /// 箭头槽位：永远占位（不可点时透明），翻页时手机不会左右跳。
    private func arrowSlot(_ direction: HorizontalDirection) -> some View {
        let canGo = direction == .left ? clampedStep > 0 : clampedStep < stepCount - 1
        return stepArrow(direction) {
            withAnimation(.easeInOut(duration: 0.18)) {
                clampedStep(left: direction == .left)
            }
        }
        .opacity(canGo ? 1 : 0)
        .disabled(!canGo)
        .frame(width: 34)
    }

    private var pageDots: some View {
        HStack(spacing: 6) {
            ForEach(0..<stepCount, id: \.self) { index in
                Capsule()
                    .fill(index == clampedStep ? AppTheme.accent : Color.primary.opacity(0.15))
                    .frame(width: index == clampedStep ? 16 : 6, height: 6)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: clampedStep)
        .padding(.top, 16)
    }

    /// 截屏解析的说明（视频换了之后这行仍然成立）。
    private var screenshotNote: some View {
        Text("截屏后自动识别取件码，不用手打。视频里演示的是从截屏到入库的完整过程。")
            .font(AppTheme.TypeScale.note)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }

    // MARK: 三步（一条卡里的三行，带序号）

    // MARK: 视频教程（页内播放）

    /// 教程图集名：iOS 27+ 用「一键添加」流程的截图（Step01…），
    /// 更低版本用「手动建自动化」流程的截图（StepLegacy01…）。
    /// 两套截图的操作路径完全不同，不能混用（2026-11-27 开发者给的第二套）。
    private var stepImageName: String {
        quickImportAvailable
            ? String(format: "Step%02d", clampedStep + 1)
            : String(format: "StepLegacy%02d", clampedStep + 1)
    }

    /// 图片左右两侧的圆形箭头。压在图片的空白区，不占布局宽度。
    private func stepArrow(_ direction: HorizontalDirection, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: direction == .left ? "chevron.left" : "chevron.right")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.primary)
                .frame(width: 32, height: 32)
                .appGlass(.circle)
                .overlay(Circle().stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }

    private enum HorizontalDirection { case left, right }

    /// 两页共用的分步教程卡：手机壳里装一张实拍截图，两侧箭头翻页。
    private func stepCard(imageName: String) -> some View {
        deviceStage(imageName: imageName)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
            .settingsCard()
    }

    /// 翻页（夹紧到 0…stepCount-1，连点不会滑出空图）
    private func clampedStep(left: Bool) {
        stepIndex = left ? max(0, clampedStep - 1) : min(stepCount - 1, clampedStep + 1)
    }

    private var shotCard: some View {
        stepCard(imageName: shotImageName)
    }

    private var manualSetupCard: some View {
        stepCard(imageName: stepImageName)
    }

    /// 底部悬浮胶囊：主色填充 + 投影，宽度随文字自适应。
    /// 底部胶囊。三种情况：
    /// · iOS 27+ 短信页 / 任意版本截屏页 → 弹菜单（iCloud 链接 / 文件导入）
    /// · iOS 27 以下短信页 → 低版本没有 AppIntents 一键导入，只能手动配，
    ///   点一下直接跳到快捷指令 App，文案也改成「需手动配置自动化」（2026-11-27 开发者）
    @ViewBuilder
    /// 胶囊外观（三种入口共用，保证大小一致）。
    private func addButtonLabel(_ title: String, fullWidth: Bool = false) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "plus.circle.fill")
                .font(.system(size: 17, weight: .semibold))
            Text(title)
                .font(AppTheme.TypeScale.bodyMedium)
        }
        .foregroundStyle(AppTheme.accent)
        .padding(.vertical, 13)
        .frame(maxWidth: fullWidth ? .infinity : nil)
        .padding(.horizontal, fullWidth ? 12 : 22)
        .appGlass(.capsule, tint: AppTheme.accent.opacity(0.18), interactive: true)
    }

    /// 打开系统「快捷指令」App。
    private func openShortcutsApp() {
        if let url = URL(string: "shortcuts://") {
            UIApplication.shared.open(url)
        }
    }

    private func addMenu(_ preset: ShortcutAutomation.Preset, wide: Bool) -> some View {
        Menu {
            if let link = ShortcutAutomation.icloudURL(for: preset.keyword) {
                Button {
                    linkURL = link
                } label: {
                    Label("iCloud 链接（推荐）", systemImage: "link")
                }
            }
            Button {
                // 与首启引导同一个修法：分享面板直接挂最上层控制器
                guard let url = ShortcutAutomation.preparedImportURL(for: preset) else { return }
                ShareSheetPresenter.present([url])
            } label: {
                Label("用文件导入", systemImage: "square.and.arrow.down")
            }
        } label: {
            // 主按钮铺满一行；可选关键词是小胶囊。
            HStack(spacing: 6) {
                if wide {
                    Image(systemName: "plus.circle.fill")
                    Text("添加「\(preset.keyword)」自动化")
                } else {
                    Text(preset.keyword)
                }
            }
            .font(AppTheme.TypeScale.bodyMedium)
            .foregroundStyle(.white)
            .frame(maxWidth: wide ? .infinity : nil)
            .padding(.vertical, 8)
            .padding(.horizontal, 16)
            .appGlass(.capsule, tint: AppTheme.accent, interactive: true)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
    }

    // MARK: 说明

    private var note: some View {
        // 🔴 2026-11-22 开发者：与上方预设脚注**去重** —— 那句「每多一条自动化就多一条通知」
        //    已经写在上面的脚注里，这里只留用户一定会踩的那一步（开关默认是关的）。
        Text("加完请到「快捷指令 › 自动化」把开关打开（默认是关的）。")
            .font(AppTheme.TypeScale.note)
            .foregroundStyle(.secondary)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
    }
}

/// 让 URL 能作为 sheet(item:) 的标识
private struct WebLink: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}


/// 只做画面输出的播放层：`AVPlayerLayer`，不带任何系统控件。
/// 需要播放/暂停/拖进度条各一个自绘控件（开发者 2026-11-15：不要系统播放器 UI）。
private struct PlayerSurface: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerSurfaceView {
        let view = PlayerSurfaceView()
        view.backgroundColor = .clear
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ uiView: PlayerSurfaceView, context: Context) {
        if uiView.playerLayer.player !== player { uiView.playerLayer.player = player }
    }
}

private final class PlayerSurfaceView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
