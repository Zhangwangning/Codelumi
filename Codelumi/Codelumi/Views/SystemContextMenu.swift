import SwiftUI
import UIKit

/// 长按菜单的一项。用 UIKit 的 `UIAction` 建，菜单样式与排布完全由系统负责。
struct SystemMenuAction {
    enum Role { case normal, destructive }
    let title: String
    var systemImage: String?
    var role: Role = .normal
    let perform: () -> Void

    init(title: String, systemImage: String? = nil, role: Role = .normal, perform: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.role = role
        self.perform = perform
    }
}

/// 把 SwiftUI 卡片包进 UIKit，在它自己的 `UIView` 上装 `UIContextMenuInteraction`。
///
/// 为什么不用 SwiftUI 的 `.contextMenu`：那套会另外拍一份快照放进系统预览容器，
/// 容器自带圆角白底和默认内边距，卡片外面永远多一圈白边，抬起时还要在
/// 「原行尺寸 → 预览尺寸」之间换算，于是先放大再缩小。
///
/// 这里用 `UITargetedPreview(view:)` 指向**卡片自己的视图实例**，并给
/// `UIPreviewParameters` 配 `.clear` 背景 + 卡片圆角的 `visiblePath`，
/// 效果就和 iOS 天气 / 提醒事项一样：原地轻微放大、没有底板，菜单自己避让弹出。
private struct SystemContextMenuHost<Content: View>: UIViewRepresentable {
    var content: Content
    var topActions: [SystemMenuAction]
    var actions: [SystemMenuAction]
    var cornerRadius: CGFloat
    var enabled: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(topActions: topActions, actions: actions, enabled: enabled, cornerRadius: cornerRadius)
    }

    func makeUIView(context: Context) -> UIView {
        let host = UIHostingController(rootView: content)
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false

        let container = ContextHostView()
        container.backgroundColor = .clear
        container.clipsToBounds = false
        container.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: container.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])

        let interaction = UIContextMenuInteraction(delegate: context.coordinator)
        container.addInteraction(interaction)
        container.preservesSuperviewLayoutMargins = false

        context.coordinator.host = host
        context.coordinator.container = container
        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        if context.coordinator.host?.rootView != nil {
            context.coordinator.host?.rootView = content
        }
        context.coordinator.topActions = topActions
        context.coordinator.actions = actions
        context.coordinator.enabled = enabled
        context.coordinator.cornerRadius = cornerRadius
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIView, context: Context) -> CGSize? {
        guard let host = context.coordinator.host else { return nil }
        let width = proposal.width ?? uiView.bounds.width
        let height = host.sizeThatFits(in: CGSize(width: width, height: UIView.layoutFittingCompressedSize.height)).height
        return CGSize(width: width, height: height)
    }

    final class ContextHostView: UIView {}

    final class Coordinator: NSObject, UIContextMenuInteractionDelegate {
        var host: UIHostingController<Content>?
        weak var container: UIView?
        var topActions: [SystemMenuAction]
        var actions: [SystemMenuAction]
        var enabled: Bool
        var cornerRadius: CGFloat

        init(topActions: [SystemMenuAction], actions: [SystemMenuAction], enabled: Bool, cornerRadius: CGFloat) {
            self.topActions = topActions
            self.actions = actions
            self.enabled = enabled
            self.cornerRadius = cornerRadius
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                    configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
            guard enabled, !actions.isEmpty || !topActions.isEmpty else { return nil }
            let top = topActions.map { makeAction($0, iconPointSize: 18) }
            // 普通项合成一组（编辑 / 多选），破坏性项单独一组 → 系统自动在「删除」上面画分割线
            let normal = actions.filter { $0.role == .normal }.map { makeAction($0) }
            let destructive = actions.filter { $0.role == .destructive }.map { makeAction($0) }
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
                var children: [UIMenuElement] = []
                if !top.isEmpty {
                    // 顶部横排大图标（同 iOS「文件」/「照片」App：图标在上、标题在下）
                    // ⚠️ 用 .medium 而不是 .large：.large 是默认的整宽竖排，.medium 才是横排并排
                    let header = UIMenu(title: "", options: .displayInline, children: top)
                    header.preferredElementSize = .medium
                    children.append(header)
                }
                if !normal.isEmpty {
                    children.append(UIMenu(title: "", options: .displayInline, children: normal))
                }
                children.append(contentsOf: destructive)
                return UIMenu(children: children)
            }
        }

        private func makeAction(_ action: SystemMenuAction, iconPointSize: CGFloat? = nil) -> UIAction {
            let image: UIImage? = action.systemImage.flatMap { name in
                guard let size = iconPointSize else { return UIImage(systemName: name) }
                return UIImage(systemName: name,
                                 withConfiguration: UIImage.SymbolConfiguration(pointSize: size, weight: .regular))
            }
            return UIAction(title: action.title,
                            image: image,
                            attributes: action.role == .destructive ? .destructive : []) { _ in
                action.perform()
            }
        }

        private func preview() -> UITargetedPreview? {
            guard let view = host?.view else { return nil }
            let parameters = UIPreviewParameters()
            // 卡片底色是「品牌色淡染 + 页面底色」，本身半透明。
            // 预览用 .clear 会让系统变暗遮罩透过卡片 → 菜单弹出后卡片突然变暗。
            // 用页面底色垫在底下（与列表里看到的一致），既不变暗也不露白边。
            parameters.backgroundColor = UIColor(AppTheme.pageBackground)
            parameters.visiblePath = UIBezierPath(roundedRect: view.bounds,
                                                  cornerRadius: cornerRadius)
            return UITargetedPreview(view: view, parameters: parameters)
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                    previewForHighlightingMenuWithConfiguration configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
            preview()
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                    previewForDismissingMenuWithConfiguration configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
            preview()
        }
    }
}

extension View {
    /// 系统长按菜单（原位抬起、无底板）。
    /// - `top`: 顶部大图标行（两个最常用动作），留空则不显示这一行
    /// - `actions`: 下方列表项
    func systemContextMenu(top: [SystemMenuAction] = [],
                           actions: [SystemMenuAction],
                           cornerRadius: CGFloat = 22,
                           enabled: Bool = true) -> some View {
        SystemContextMenuHost(content: self,
                              topActions: top,
                              actions: actions,
                              cornerRadius: cornerRadius,
                              enabled: enabled)
    }
}
