import SwiftUI

// MARK: - 身份码入口
//
// 用系统原生的 `Menu` 呈现选项 —— 不自己画卡片：
// 系统负责弹出位置、圆角、材质、动画、无障碍，跟着 iOS 版本自动升级。
//
// 图标用 App 自己的品牌资产（`brand-taobao` 等），不套系统 symbol。

/// 用来在设置变化时逼 `Menu` 重建（`platforms` 是静态 computed）。
final class EntryRefreshModel: ObservableObject {
    @Published var token = UUID()
}

/// 身份码按钮的两种外观。
enum IdentityCodeButtonStyle {
    /// 顶栏：跟工具栏其他按钮同族的图标
    case toolbar
    /// 右下角：液态玻璃圆形
    case floating
}

struct IdentityCodeEntry: View {
    var style: IdentityCodeButtonStyle = .toolbar
    /// 悬浮按钮距底部内容区的距离
    var bottomInset: CGFloat = 0

    @StateObject private var refresh = EntryRefreshModel()
    @State private var notInstalled: IdentityCodePlatform?
    @State private var failureMessage: String?

    private var platforms: [IdentityCodePlatform] { IdentityCodeSettings.menuPlatforms }

    var body: some View {
        Menu {
            // `platforms` 读的是静态 computed（`menuPlatforms`），
            // 设置页关掉某个平台**不会**让这里重绘 —— 用 token 逼它重建。
            ForEach(platforms, id: \.self) { platform in
                Button {
                    handle(platform)
                } label: {
                    // 🔴 用 `HStack` 而不是 `Label`：
                    //    `Label` 会走系统的 LabelStyle，图标被重新渲染成 `UIMenuItem.image`，
                    //    我们在视图上加的 `clipShape` 会被整个丢掉 ——
                    //    菜单里永远是直角矩形（老大截图确认）。
                    //    `HStack` 是普通视图，修饰符原样保留。
                    HStack(spacing: 10) {
                        icon(for: platform)
                        Text(platform.title)
                    }
                }
            }
        } label: {
            label
        }
        .id(refresh.token)
        .onReceive(
            NotificationCenter.default.publisher(for: .identityCodeSettingsChanged)
        ) { _ in
            refresh.token = UUID()
        }
        .alert("没有找到对应的 App",
               isPresented: Binding(get: { notInstalled != nil },
                                    set: { if !$0 { notInstalled = nil } }),
               presenting: notInstalled) { platform in
            Button("去 App Store") {
                if let url = platform.appStoreURL {
                    UIApplication.shared.open(url)
                }
                notInstalled = nil
            }
            Button("取消", role: .cancel) { notInstalled = nil }
        } message: { _ in
            Text("安装后就能从这里直接跳转。")
        }
        .alert("跳转没有成功",
               isPresented: Binding(get: { failureMessage != nil },
                                    set: { if !$0 { failureMessage = nil } })) {
            Button("好", role: .cancel) { failureMessage = nil }
        } message: {
            Text(failureMessage ?? "")
        }
    }

    // MARK: 按钮外观

    @ViewBuilder
    private var label: some View {
        switch style {
        case .toolbar:
            // 🔴 2026-12-13 老大：顶栏那几个按钮都换成不带外圈的符号了，
            //    这个也别再套卡片外框 —— `person.text.rectangle` 换成纯人像 `person.fill`。
            //    走 SF Symbol 就自动是 17pt 系统字号、和旁边按钮同一个基线和视觉重量 ——
            //    不用再算自定义 PDF 的内容留白（之前就是栽在这上面）。
            Image(systemName: "person.fill.viewfinder")
                .accessibilityLabel("身份码")

        case .floating:
            floatingLabel
                .padding(.trailing, 16)
                .padding(.bottom, bottomInset)
                .accessibilityLabel("身份码")
        }
    }

    /// 悬浮按钮本体：液态玻璃圆形，图标走主色（和顶栏那个二维码同色）。
    @ViewBuilder
    private var floatingLabel: some View {
        // 🔴 2026-12-10 老大给的参考（iCost，16 Pro 真机）：
        //    直径 ≈ 45pt、右边距 ≈ 28pt、距 tab bar ≈ 18pt。
        //    这里取 48 / 20 / 18，视觉上对齐。
        //
        //    按钮**蓝色实底 + 白色图标 + 液态玻璃**：
        //    玻璃保持通透，蓝色负责可识别，白色图标压在蓝底上对比最干净。
        // 2026-12-14：悬浮按钮与顶栏统一，使用同一个人像取景框符号。
        let base = Image(systemName: "person.fill.viewfinder")
            .font(.system(size: 26, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: 58, height: 58)
            .background {
                Circle().fill(AppTheme.accent)
            }

        if #available(iOS 26.0, *) {
            base.glassEffect(.clear.interactive(), in: .circle)
        } else {
            base.shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        }
    }

    // MARK: 菜单图标

    @ViewBuilder
    private func icon(for platform: IdentityCodePlatform) -> some View {
        // 🔴 圆角必须**烤进位图**：Menu 会把图标转成 `UIMenuItem.image`，
        //    SwiftUI 的 clipShape 在这一步丢失，界面上永远是直角矩形。
        if let asset = platform.asset,
           let rendered = UIImage.squircleAsset(asset, size: 22) {
            Image(uiImage: rendered)
                .renderingMode(.original)
        } else {
            Image(systemName: platform.symbol)
        }
    }

    // MARK: 跳转

    private func handle(_ platform: IdentityCodePlatform) {
        switch IdentityCodeLauncher.open(platform) {
        case .opened:
            break
        case .notInstalled:
            notInstalled = platform
        case .failed, .unavailable:
            failureMessage = "\(platform.title) 的链接暂时打不开。"
        }
    }
}
