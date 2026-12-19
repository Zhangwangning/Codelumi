import SwiftUI
import UIKit

// MARK: - Apple G2 曲线图标
//
// 🔴 2026-12-10 老大定的铁律：
//    **App 内涉及图标的地方，一律用 Apple G2 曲线（squircle）圆角。**
//
//    · 半径 = 边长 × 22.5%（App Store 图标的实测比例）
//    · 必须 `style: .continuous` —— 那是 SwiftUI 对 G2 的实现
//      （曲率连续过渡）；`.circular` 是正圆弧，四角会有明显的“折”感
//
//    所有图标统一走这里，不要再各自写 `cornerRadius`。

enum SquircleMetrics {
    /// App 图标圆角比例：边长 × 22.5%
    static let radiusRatio: CGFloat = 0.225

    static func radius(for side: CGFloat) -> CGFloat {
        (side * radiusRatio * 10).rounded() / 10
    }
}

/// 带 Apple G2 圆角的图标（SwiftUI 视图）。
struct SquircleIcon: View {
    let image: Image
    var size: CGFloat = 22

    var body: some View {
        image
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .clipShape(
                RoundedRectangle(cornerRadius: SquircleMetrics.radius(for: size),
                                 style: .continuous)
            )
    }
}

/// 按资源名构造的品牌图标。
struct SquircleAssetIcon: View {
    let asset: String
    var size: CGFloat = 22

    var body: some View {
        SquircleIcon(image: Image(asset), size: size)
    }
}

// MARK: - 位图版本（给系统菜单用）

extension UIImage {
    /// 把图片裁成 Apple G2 圆角，**烤进像素**后返回。
    ///
    /// 🔴 为什么需要它：`Menu` 的 item 图标会被系统转成 `UIMenuItem.image`
    ///    （一个 `UIImage`），SwiftUI 层的 `clipShape` 在这步整个丢失，
    ///    菜单里永远显示直角矩形。唯一可靠的办法是让圆角在图片数据里就存在。
    ///
    ///    用 `ImageRenderer` 渲染 SwiftUI 的 `.continuous` 形状 ——
    ///    `UIBezierPath(roundedRect:cornerRadius:)` 是正圆弧，画不出 G2 曲线。
    @MainActor
    func squircle(size: CGFloat) -> UIImage {
        let view = Image(uiImage: self)
            .resizable()
            .scaledToFill()
            .frame(width: size, height: size)
            .clipShape(
                RoundedRectangle(cornerRadius: SquircleMetrics.radius(for: size),
                                 style: .continuous)
            )

        let renderer = ImageRenderer(content: view)
        renderer.scale = UIScreen.main.scale
        return renderer.uiImage ?? self
    }

    /// 按资源名加载并裁成 G2 圆角。
    @MainActor
    static func squircleAsset(_ name: String, size: CGFloat) -> UIImage? {
        UIImage(named: name)?.squircle(size: size)
    }
}
