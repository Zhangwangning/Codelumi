import WidgetKit
import SwiftUI
import AppIntents

// MARK: - 重写版小组件（Widget 定义）
//
// 视图在 `CodelumiShared/WidgetV2Views.swift`（App 预览共用同一套）。
// 这里只留 provider 与 4 个 Widget 定义。

// MARK: - Provider

struct WidgetProviderV2: AppIntentTimelineProvider {
    let kind: WidgetV2Kind

    typealias Entry = WidgetEntryV2
    typealias Intent = PickupWidgetIntent

    /// 骨架：用示例数据，保证图库里看着不空。
    func placeholder(in context: Context) -> WidgetEntryV2 {
        makeEntry(preview: true)
    }

    func snapshot(for configuration: PickupWidgetIntent, in context: Context) async -> WidgetEntryV2 {
        makeEntry(preview: context.isPreview)
    }

    func timeline(for configuration: PickupWidgetIntent, in context: Context) async -> Timeline<WidgetEntryV2> {
        let entry = makeEntry(preview: false)
        // 点击后先渲染「数量已减、刚勾选的一行仍在淡出」，
        // 再把淡出结束作为同一条时间线里的下一个 entry。
        // 这样不用让 AppIntent 睡到 1.1 秒后再重载，数量也不会被同步耗时拖住。
        let now = entry.date
        var entries = [entry]
        for fadeDate in fadeTransitionDates(for: entry.snapshot) {
            let snapshot = entry.snapshot.removingFadingItems(upTo: fadeDate)
            entries.append(makeEntry(preview: false, date: fadeDate, snapshotOverride: snapshot))
        }

        // 15 分钟一个周期；用户改数据时主 App 会 reload，不用靠这个兜。
        let next = Calendar.current.date(byAdding: .minute, value: 15, to: now)
            ?? now.addingTimeInterval(15 * 60)
        return Timeline(entries: entries, policy: .after(next))
    }

    // MARK: 组装

    private func fadeTransitionDates(for snapshot: WidgetSnapshot) -> [Date] {
        let now = Date()
        let dates = snapshot.fadingIDs.compactMap { id -> Date? in
            guard let record = snapshot.items.first(where: { $0.id == id }),
                  let pickedAt = record.pickedUpAt else {
                return nil
            }
            return pickedAt.addingTimeInterval(WidgetSnapshot.toggleFadeDuration + 0.05)
        }
        .filter { $0 > now }
        return Array(Set(dates)).sorted()
    }

    private func makeEntry(preview: Bool,
                           date: Date = .now,
                           snapshotOverride: WidgetSnapshot? = nil) -> WidgetEntryV2 {
        let snapshot: WidgetSnapshot = snapshotOverride ?? (preview ? .preview() : .load())

        // 🔴 2026-12-11：背景样式**在这里读**（provider 阶段），塞进 entry。
        //
        //    上一版让视图自己按款式 ID 读，而桌面那条链没把 ID 传下去 ——
        //    读到的是空键，恒等于「默认」。现在读一次、传下去，
        //    背景和墨色都从这一个值推出来。
        //
        //    provider 阶段读 App Group 是可靠的（渲染阶段才不可靠），
        //    用户改完会 `WidgetCenter.reloadTimelines(ofKind:)` 重新走到这里。
        let options = WidgetBackgroundSetting.options(for: kind.rawValue)
        let style = WidgetPresetBackground.current(for: kind.rawValue)
        let isTransparent = options.usesTrueTransparency
            && WidgetBackgroundSetting.isTrueTransparencySupported

        // 取件码颜色：用户在「取件码管理」里选了固定色就跟固定色，否则 nil = 品牌色。
        // 同样在 provider 阶段读一次 —— 渲染期读 App Group 不可靠。
        let codeOverride = CodeAppearanceStyle.current.fixedColor

        return WidgetEntryV2(date: date,
                             snapshot: snapshot,
                             background: style,
                             isTransparent: isTransparent,
                             usesSiriAIBackground: options.usesSiriAIBackground,
                             displayState: WidgetDisplaySetting.state,
                             codeColorOverride: codeOverride,
                             codeFontSize: WidgetCodeFontSize.current.pointSize,
                             toggleBehavior: WidgetToggleBehavior.current)
    }
}

/// 桌面侧的薄封装：`widgetFamily` 只有渲染期才知道，provider 拿不到。
struct ProGateV2<Content: View>: View {
    @Environment(\.widgetFamily) private var family
    @ViewBuilder var content: () -> Content

    var body: some View {
        ProFamilyGateV2(family: family, content: content)
    }
}

struct ListWidgetV2: Widget {
    let kind = WidgetV2Kind.list

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind.rawValue,
                               intent: PickupWidgetIntent.self,
                               provider: WidgetProviderV2(kind: kind)) { entry in
            // 大 / 超大尺寸属 Codelumi Pro：免费用户在桌面上只看到一块"升级解锁"的卡，
            // 而不是照常渲染完整清单（`.supportedFamilies` 是静态的，系统不允许按权益裁剪，
            // 所以门禁只能落在内容渲染这一层）。
            let needsBackgroundLayer = entry.usesSiriAIBackground || !entry.isTransparent
            if needsBackgroundLayer {
                ProGateV2 {
                    ListViewV2(entry: entry, pagingKey: kind.rawValue)
                }
                .shadow(color: entry.usesSiriAIBackground ? Color.black.opacity(0.55) : .clear,
                        radius: entry.usesSiriAIBackground ? 1.5 : 0,
                        x: 0,
                        y: entry.usesSiriAIBackground ? 1 : 0)
                .containerBackground(for: .widget) {
                    WidgetBackgroundV2(style: entry.background,
                                       isTransparent: entry.isTransparent,
                                       usesSiriAIBackground: entry.usesSiriAIBackground)
                }
            } else {
                // 纯透明且没开 Siri AI：声明无背景，壁纸直接透出。
                // 必须走 ShapeStyle 版 `.clear`，自定义 View 仍会被系统补容器底色。
                ProGateV2 {
                    ListViewV2(entry: entry, pagingKey: kind.rawValue)
                }
                .containerBackground(.clear, for: .widget)
            }
        }
        .configurationDisplayName(kind.title)
        .description(kind.summary)
        .supportedFamilies(kind.families)
        .containerBackgroundRemovable(true)
    }
}
