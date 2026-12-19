import WidgetKit
import SwiftUI

// MARK: - 小组件扩展入口
//
// 单一 @main 入口。实时活动（锁屏卡片 + 灵动岛）也注册在这里 ——
// Live Activity 的 UI 必须由 widget extension 提供，不能放在宿主 App 内。
//
// 🔴 **每条桌面小组件必须在这里逐个写出来，不能用 `ForEach`。**
//    `@WidgetBundleBuilder` 没有 `ForEach` 支持（只接受 `Widget` 表达式），
//    而且系统是在**编译期**扫描这个 body 来登记所有 kind 的：写成运行时循环，
//    图库里一条都不会出现。
//
// 🔴 2026-12-09 整套重写：款式从 18 减到 4，kind 全部换新。
//
//    换 kind 不是为了好看 —— 是**唯一能彻底清掉系统渲染缓存的开关**。
//    之前改了几版代码，主屏一直画旧快照（红字诊断一直是旧格式的字符串），
//    `reloadAllTimelines()` 只刷数据、不强制重绘视图。新 kind = 全新小组件 = 无缓存可复用。
//
//    旧的 `PickupWidget(preset:)` 那条路仍然在代码里（可回退），但**不再注册** ——
//    没注册就不会生成 kind，图库里也不会出现。

@main
struct CodelumiWidgetBundle: WidgetBundle {
    var body: some Widget {
        // ── 重写版：4 款，全部免费（2026-12-09 老大定）──────────────
        // 一款覆盖全部尺寸是这次的核心设计：用户加哪个尺寸都叫「待取清单」，
        // 背景设一次全尺寸生效，不会再出现"我设了但没生效"。
        ListWidgetV2()

        // ── 实时活动（锁屏 + 灵动岛）──────────────────────────────
        PickupLiveActivity()
    }
}
