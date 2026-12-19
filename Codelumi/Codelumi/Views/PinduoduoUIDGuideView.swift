import SwiftUI

// MARK: - 如何查询拼多多多多号
//
// 版式对齐「设置 › 快捷指令」那套步骤页（2026-12-10 老大指定）：
//   步骤说明 → 大白卡里的机模截图 → ‹ 页码 › 。
// 截图是加壳的真机图（1350×2760），放在 `Assets.xcassets/guide-pdd-uid-1|2`。

final class UIDGuideModel: ObservableObject {
    @Published var index = 0
}

struct PinduoduoUIDGuideView: View {
    @StateObject private var model = UIDGuideModel()

    /// 🔴 2026-12-10 老大：标题**言简意赅、一行内排完**。
    ///    上一版「在拼多多「个人中心」，点击左上角的账号头像」在 4.7 寸上会折成两行，
    ///    序号圆点跟着跳，看着很挤。
    private let steps: [(title: String, asset: String)] = [
        ("点「个人中心」左上角头像", "guide-pdd-uid-1"),
        ("在「我的资料」点多多号复制", "guide-pdd-uid-2"),
        ("弹出后点「复制多多号」", "guide-pdd-uid-3"),
    ]

    private var current: (title: String, asset: String) { steps[model.index] }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                stepCaption
                deviceCard
            }
            .padding(.horizontal, 20)
            .padding(.top, 6)
            .padding(.bottom, 24)
        }
        .background(AppTheme.pageBackground)
        .navigationTitle("查询多多号")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var intro: some View {
        Text("填了多多号，点「拼多多身份码」才会直接落到你自己的取快递页面，而不是拼多多首页。")
            .font(AppTheme.TypeScale.rowSubtitle)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// 步骤文案（跟着当前页走）。
    private var stepCaption: some View {
        HStack(spacing: 8) {
            Text("\(model.index + 1)")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Circle().fill(AppTheme.accent))

            Text(current.title)
                .font(AppTheme.TypeScale.rowTitle.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 4)
    }

    /// 大白卡：机模居中，**切换箭头贴在机模左右两侧**，**页码在机模下方**。
    ///
    /// 🔴 2026-12-10 老大对着「快捷指令」那页要求的：
    ///    箭头不跟页码排在一行，而是分列机模左右、垂直居中；
    ///    页码单独落在机模下方 —— 这样视线不用在底部来回跳。
    private var deviceCard: some View {
        VStack(spacing: 14) {
            ZStack {
                Image(current.asset)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 200)

                // 🔴 2026-12-10 老大：切换按钮**顶到卡片两端**，不贴着机模。
                //    参考「快捷指令」那页，箭头几乎贴着卡片的左右内边；
                //    原来和机模排在一起（HStack），两个按钮离手机只有 8pt。
                HStack(spacing: 0) {
                    pagerButton(systemName: "chevron.left",
                                enabled: model.index > 0,
                                visible: model.index > 0) {
                        model.index = max(0, model.index - 1)
                    }

                    Spacer(minLength: 8)

                    pagerButton(systemName: "chevron.right",
                                enabled: model.index < steps.count - 1,
                                visible: model.index < steps.count - 1) {
                        model.index = min(steps.count - 1, model.index + 1)
                    }
                }
            }
            .frame(maxWidth: .infinity)

            Text("\(model.index + 1) / \(steps.count)")
                .font(AppTheme.TypeScale.note)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(AppTheme.cardSurface)
                .shadow(color: .black.opacity(0.06), radius: 10, y: 3)
        }
    }

    private func pagerButton(systemName: String,
                             enabled: Bool,
                             visible: Bool,
                             action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.2)) { action() }
        } label: {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(enabled ? Color.secondary : Color.secondary.opacity(0.3))
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color(.secondarySystemFill)))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(visible ? 1 : 0)
    }

    private var tip: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle")
                .font(.system(size: 13))
                .foregroundStyle(.tertiary)
                .padding(.top, 1)

            Text("多多号是一串数字，就在「已绑定手机号」下面那一行。填进设置后不需要再填手机号。")
                .font(AppTheme.TypeScale.note)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 2)
    }
}
