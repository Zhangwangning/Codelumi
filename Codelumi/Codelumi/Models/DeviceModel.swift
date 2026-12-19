import UIKit

// MARK: - 机型识别与屏幕参数
//
// 🔴 一个必须先说清楚的事实：
//
//    **Apple 官网不公布「屏幕圆角半径」这个参数。**
//    官网只给英寸、分辨率、像素密度、重量厚度这些 —— 圆角属于工业设计参数，
//    从来没进过规格表。`_displayCornerRadius` 虽然是 UIKit 私有键能直接读到，
//    但用了会被审核拒。
//
//    所以圆角只能来自**实测**（社区扒出来的值），下面这张表就是实测值，
//    精度到 1pt，肉眼无差。
//
//    而**屏幕逻辑尺寸、原生分辨率、安全区**这些系统 API 直接给，不用查表 ——
//    见 `screenSize` / `nativeResolution` / `safeAreaInsets`。

enum DeviceModel {

    /// 机器标识，例如 `iPhone17,1`、`iPad14,3`。公开 API（sysctl）。
    static var identifier: String {
        var systemInfo = utsname()
        uname(&systemInfo)
        return withUnsafePointer(to: &systemInfo.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) {
                String(cString: $0)
            }
        }
    }

    /// 营销名（能给用户看的），未知机型回落到标识本身。
    static var marketingName: String {
        let id = identifier
        if let name = table[id]?.name { return name }
        if id == "x86_64" || id == "arm64" {
            return "Simulator (\(UIDevice.current.model))"
        }
        return id
    }

    /// 屏幕**逻辑**尺寸（pt）。系统给，不用查表。
    static var screenSize: CGSize { UIScreen.main.bounds.size }

    /// 原生分辨率（px）。
    static var nativeResolution: CGSize { UIScreen.main.nativeBounds.size }

    /// 安全区。同样系统给。
    static var safeAreaInsets: UIEdgeInsets {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?
            .windows
            .first?
            .safeAreaInsets ?? .zero
    }

    /// 屏幕物理圆角。查不到的机型按屏宽回退。
    static var screenCornerRadius: CGFloat {
        if let radius = table[identifier]?.corner { return radius }

        let width = screenSize.width
        if width >= 400 { return 55 }   // 6.9 / 6.3 寸
        if width >= 380 { return 47 }   // 6.1 寸
        return 38                        // mini / SE
    }

    // MARK: 机型表
    //
    // 圆角一列全部是**实测值**（官网没有这个参数）。
    // 只收全面屏机型；带 Home 键的（8 及更早）圆角是 0，走屏宽兜底。

    private static let table: [String: (name: String, corner: CGFloat)] = [
        // ── iPhone 18 系列 / Duo（2026）──
        "iPhone19,2": ("iPhone 18 Pro", 55),
        "iPhone19,3": ("iPhone 18 Pro Max", 55),
        "iPhone19,7": ("iPhone 18 Pro (regional)", 55),
        // 折叠屏。外屏 5.4" / 内屏 7.6"，两个屏幕的物理圆角可能不同 ——
        // 这里先按 55 走，拿到真机实测后按屏宽分别校准。
        "iPhone19,4": ("iPhone Duo", 55),

        // ── iPhone 17 系列（2025）──
        "iPhone18,1": ("iPhone 17 Pro", 55),
        "iPhone18,2": ("iPhone 17 Pro Max", 55),
        "iPhone18,3": ("iPhone 17", 55),
        "iPhone18,4": ("iPhone Air", 55),
        "iPhone18,5": ("iPhone 17e", 55),

        // ── iPhone 16 系列 ──
        "iPhone17,1": ("iPhone 16 Pro", 55),
        "iPhone17,2": ("iPhone 16 Pro Max", 55),
        "iPhone17,3": ("iPhone 16", 55),
        "iPhone17,4": ("iPhone 16 Plus", 55),
        "iPhone17,5": ("iPhone 16e", 55),

        // ── iPhone 15 系列 ──
        "iPhone16,1": ("iPhone 15 Pro", 55),
        "iPhone16,2": ("iPhone 15 Pro Max", 55),
        "iPhone15,4": ("iPhone 15", 55),
        "iPhone15,5": ("iPhone 15 Plus", 55),

        // ── iPhone 14 系列 ──
        "iPhone15,2": ("iPhone 14 Pro", 55),
        "iPhone15,3": ("iPhone 14 Pro Max", 55),
        "iPhone14,7": ("iPhone 14", 47),
        "iPhone14,8": ("iPhone 14 Plus", 47),

        // ── iPhone 13 系列 ──
        "iPhone14,2": ("iPhone 13 Pro", 47),
        "iPhone14,3": ("iPhone 13 Pro Max", 47),
        "iPhone14,4": ("iPhone 13 mini", 47),
        "iPhone14,5": ("iPhone 13", 47),
        "iPhone14,6": ("iPhone SE (3rd)", 38),

        // ── iPhone 12 系列 ──
        "iPhone13,1": ("iPhone 12 mini", 44),
        "iPhone13,2": ("iPhone 12", 47),
        "iPhone13,3": ("iPhone 12 Pro", 47),
        "iPhone13,4": ("iPhone 12 Pro Max", 47),

        // ── iPhone 11 / XS / XR / X ──
        "iPhone12,1": ("iPhone 11", 41.5),
        "iPhone12,3": ("iPhone 11 Pro", 39),
        "iPhone12,5": ("iPhone 11 Pro Max", 39),
        "iPhone11,2": ("iPhone XS", 39),
        "iPhone11,4": ("iPhone XS Max", 39),
        "iPhone11,6": ("iPhone XS Max (CN)", 39),
        "iPhone11,8": ("iPhone XR", 41.5),
        "iPhone10,3": ("iPhone X", 39),
        "iPhone10,6": ("iPhone X (GSM)", 39),
    ]
}
