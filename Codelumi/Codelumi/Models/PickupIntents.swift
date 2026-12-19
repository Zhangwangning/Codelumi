import AppIntents
import Foundation
import os
import UIKit
import UniformTypeIdentifiers

// MARK: - 快捷指令调用入口
//
// 产品数据流：短信 → 快捷指令自动化（触发：信息 · 信息内容 · 包含【）
//   → **本 Intent**（后台运行，不切前台）→ PickupParser 解析
//   → PickupStore 落盘 → 列表 / 桌面小组件展示。
//
// 关键设计：
//  · 静默后台执行 —— 自动化触发时不打断用户当前操作，直接写库。
//    ⚠️ `IntentModes`（含 `.background`）是 iOS 26 新增；部署目标是 iOS 17，
//       所以两个动作都用等价的 `openAppWhenRun = false`（iOS 16 起可用）。
//       语义一致：后台跑、不把 App 拉到前台。
//  · 🔴 **绝不返回 dialog / 视图**（不声明 ProvidesDialog、不返回 value）。见下节。
//  · 参数 `inputConnectionBehavior = .connectToPreviousIntentResult` —— 在快捷指令里
//    拖入本动作时会**自动接上一环的输出**（自动化中即「快捷指令输入」= 刚收到的短信），
//    省掉让用户手动去变量面板里挑「快捷指令输入」这一步。
//  · 去重由 PickupStore.ingest 负责：同「类别+凭证+地址」不重复入库。

// MARK: - 为什么这两个动作不留对话框（2026-09-21 定案）
//
// 快捷指令里每个动作卡片底部都有一个「运行时显示」开关（内部键 `ShowWhenRun`，
// 与 `OpenInApp` / `InProcess` 同属 intent 动作的参数族）。实测结论：
//
//  · App Intents **没有任何 API 能预设这个开关的默认值** —— `AppIntent` 协议的全部属性
//    （title / supportedModes / authenticationPolicy / isDiscoverable /
//     allowedExecutionTargets / parameterSummary / description）里没有对应项。
//  · 它由 Shortcuts 侧按「动作」持久化在 `WFWorkflowActionParameters.ShowWhenRun`；
//    实测新建动作时该键**根本不落盘**（重启 Shortcuts、跑一遍都不会补写），
//    也就是说没有可被 App 影响的"默认值"来源。
//  · 它控制的是"运行动作时要不要把动作的**结果**显示出来"，
//    而 Shortcuts 只在**意图有可展示结果**时才提供这个能力 ——
//    所以让动作不产出结果（不返回 dialog、不返回 value），它就没有东西可显示。
//
// 权衡：动作不再在快捷指令里回一句「已记录 XX，当前待取 N 件」。
//  · 成功反馈改由 `PickupNotifier` 的**本地通知**承担（含取件码 + 平台｜地址，
//    多条时按取件码逐条发）—— 比快捷指令的弹窗更及时、更重要。
//  · 「没识别到取件信息」这类中性提示本来也不该打扰用户：自动化触发条件是
//    「信息内容包含【」，银行/验证码短信同样命中，逐条弹窗会是纯噪音。
//  · 需要排查时看日志：`log stream --predicate 'subsystem == "com.jikezhang.codelumi"'`。

struct ParsePickupTextIntent: AppIntent {
    static var title: LocalizedStringResource { "解析文本录入Codelumi" }

    static var description: IntentDescription {
        IntentDescription("从短信文本中提取取件码、运单号或尾号，连同取件地址写入「Codelumi」的待取件列表。写入成功返回「是」，没有取件信息返回「否」—— 所以这个动作同时可以当「这条是不是快递短信」的判断用。")
    }

    /// 只支持后台执行：自动化触发时不把 App 拉到前台，快捷指令里「运行时显示」默认关闭。
    /// 🔴 部署目标 iOS 17：`IntentModes`（含 `.background`）是 iOS 26 新增，用不了；
    ///    改用等价的 `openAppWhenRun = false`（iOS 16 起可用）：后台执行、不拉起 App。
    static var openAppWhenRun: Bool { false }

    // 🔴 2026-11-11 复核：`inputOptions` / `inputConnectionBehavior` 属于
    //    `IntentParameter where Value.ValueType == String` 的初始化器，
    //    iOS 16.0 起就有（iPhoneOS27.2.sdk 的 swiftinterface 里明写
    //    `@available(macOS 13.0, iOS 16.0, …)`），部署目标 iOS 17 可以直接用。
    //    之前误以为「iOS 18 才有」—— 那是 AppEntity / FileEntity 的 iOS 18 重载。
    //    `inputConnectionBehavior = .connectToPreviousIntentResult` 让快捷指令里
    //    拖入本动作时自动接上一环输出，也允许用户点开字段从变量面板改选
    //    「输入快捷指令的信息 / 信息 / 剪贴板」；`multiline` 让长短信能换行读。
    @Parameter(title: "短信",
               description: "接上一环的输出，或点开字段选「快捷指令输入」/「信息」/剪贴板；自动化触发时就是刚收到的那条短信",
               inputOptions: String.IntentInputOptions(multiline: true),
               inputConnectionBehavior: .connectToPreviousIntentResult)
    var text: String

    /// 🔴 2026-11-11 开发者要求：动作卡片第二行要像系统动作那样 —— **左边是标题「输入」，
    ///    右边是可点开选择变量的槽位**（输入快捷指令的信息 / 信息 / 剪贴板）。
    ///    只靠 `@Parameter` 时 Shortcuts 会把参数渲染成一行纯文本输入框，
    ///    变量面板要用户自己摸到；`parameterSummary` 把参数变成摘要里的 token，
    ///    卡片就显示成「输入 [变量槽]」，点槽位即弹出变量面板。
    static var parameterSummary: some ParameterSummary {
        Summary("解析 \(\.$text) 录入 Codelumi")
    }

    /// 🔴 2026-11-29 开发者：要在快捷指令里判断「刚刚那条到底录进去没有」，
    ///    所以这个动作改成**返回布尔值** —— 有取件信息写入 = true，没有 = false。
    ///    副作用：Shortcuts 会给动作加一个「运行时显示」开关（有结果才提供），
    ///    自动化里保持关闭即可，不会弹窗。
    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            PickupIntentLog.note("短信内容为空，已忽略")
            return .result(value: false)
        }

        // 🔴 2026-11-29 修正返回值语义（开发者截图：明明是快递短信却返回「否」）：
        //    原来用 `!outcome.isEmpty` 判断，可 IngestOutcome 只在「新增 / 更新 / 恢复」
        //    时非空 —— 同一条短信第二次进来会被去重逻辑吞掉，outcome 全空，
        //    于是返回 false。用户要的是「这条短信是不是快递短信」，不是「这次有没有新增」。
        //    改成先解析一次：能解析出取件信息就是 true，重复与否不影响判断。
        // 🆕 2026-11-30 开发者：先试大模型返回的 6 字段 JSON。
        //    认出来就直接入库，认不出来（普通短信）再走下面的正则解析。
        if let jsonOutcome = PickupStore.shared.ingestModelJSON(trimmed) {
            PickupIntentLog.report(jsonOutcome, source: "模型JSON")
            return .result(value: true)
        }

        guard PickupParser.parse(trimmed) != nil else {
            PickupIntentLog.note("[短信] 不是取件短信，未写入")
            return .result(value: false)
        }

        let outcome = PickupStore.shared.ingest(trimmed)
        PickupIntentLog.report(outcome, source: "短信")
        // 解析成功即认定是快递短信；重复件（outcome 为空）同样返回 true
        return .result(value: true)
    }
}

// MARK: - 截图识别（配合快捷指令的「截屏」动作）

/// 接收一张图片，做文字识别后解析写入。
///
/// **为什么要单独一个动作**：短信进来时自动收纳已有「信息 · 包含【」那条自动化覆盖；
/// 但取件信息还散落在别处 —— 微信群里转发的取件通知、快递 App 的推送、驿站发来的
/// 聊天截图。这些都没有可监听的系统事件，用户能做的动作只有「截屏」。
/// 于是这个动作衔接快捷指令自带的「截屏」：截屏 → 本动作 → 有取件信息才写入。
///
/// 识别不出取件信息时**不写入**，只回一句中性提示 —— 用户截错图（截了个聊天记录、
/// 截了个网页）不会污染待取件列表。
struct ParsePickupImageIntent: AppIntent {
    static var title: LocalizedStringResource { "解析截屏录入Codelumi" }

    static var description: IntentDescription {
        IntentDescription("传入截屏（图片）或一段文本，识别到取件码 / 运单号 / 尾号就存进「Codelumi」。给图片就做文字识别，给文本就直接解析；识别不到则不写入。")
    }

    /// 只支持后台执行：截屏后静默入库，不把 App 拉到前台打断当前操作
    /// 🔴 部署目标 iOS 17：`IntentModes`（含 `.background`）是 iOS 26 新增，用不了；
    ///    改用等价的 `openAppWhenRun = false`（iOS 16 起可用）：后台执行、不拉起 App。
    static var openAppWhenRun: Bool { false }

    // ⚠️ 2026-11-11：`supportedContentTypes` 只出现在 `FileEntity` 的 iOS 18 重载上，
    //    `IntentFile` 参数没有这个初始化参数；截图动作的输出本来就是 IntentFile，
    //    类型本身已经把内容限定成文件。这里只补 `inputConnectionBehavior`，
    //    效果和文本动作一致：接上一环「截屏」的输出，用户也能改选别的图片变量。
    /// 🔴 2026-11-25 开发者：「截屏是一个魔法变量，可以接收图片，也可以接收文本」。
    ///    参数类型仍是 `IntentFile` —— 快捷指令里唯一能接住任意上游输出的载体，
    ///    图片和纯文本都以文件形式进来。区分靠 `fileType` + 内容嗅探：
    ///    图片走 Vision 识别，文本直接按短信入口解析。
    @Parameter(title: "截屏",
               description: "选「截屏」动作的输出，或任意含取件信息的图片 / 文本",
               inputConnectionBehavior: .connectToPreviousIntentResult)
    var input: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("解析 \(\.$input) 录入 Codelumi")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let data = input.data

        // 图片优先：类型声明是图片，或字节本身能解码成图片
        let looksLikeImage = input.type?.conforms(to: .image) ?? true
        if looksLikeImage, let picture = UIImage(data: data) {
            let text = await Task.detached(priority: .userInitiated) {
                PickupOCR.recognize(picture)
            }.value

            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                PickupIntentLog.note("截图里没识别到文字，已忽略")
                return .result()
            }

            // OCR 入口：截图里的换行是视觉折行，一张图里可能有好几条
            PickupIntentLog.report(PickupStore.shared.ingestOCR(text), source: "截图")
            return .result()
        }

        // 文本兜底：按短信入口解析，与「解析取件文本」同一个 ingest
        if let text = String(data: data, encoding: .utf8),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            PickupIntentLog.report(PickupStore.shared.ingest(text), source: "截屏文本")
            return .result()
        }

        PickupIntentLog.note("传入内容既不是图片也不是文本，已忽略")
        return .result()
    }
}

// MARK: - 查找取件信息（2026-11-25）

/// 查哪个池子。待取是默认，已取用来翻历史。
enum PickupStatusFilter: String, AppEnum {
    case all, pending, picked
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "状态" }
    static var caseDisplayRepresentations: [PickupStatusFilter: DisplayRepresentation] {
        [.all: "全部", .pending: "待取", .picked: "已取"]
    }
}

/// 结果排序。`none` 保留原始顺序（与系统「查找」动作的"无"一致）。
enum PickupSortOrder: String, AppEnum {
    case none, newest, oldest, codeAsc, codeDesc
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "排序方式" }
    static var caseDisplayRepresentations: [PickupSortOrder: DisplayRepresentation] {
        [
            .none: "无",
            .newest: "按最新收到",
            .oldest: "按最早收到",
            .codeAsc: "按取件码正序",
            .codeDesc: "按取件码倒序"
        ]
    }
}

/// 查找取件信息：状态 + 排序 + 条数限制。
///
/// 🔴 2026-11-25 开发者：「筛选条件改成状态，点击后可以切换待取/已取，这样总可以吧」。
///    之前那套「按快递公司 / 平台 / 驿站 / 地址」的多条件筛选被砍掉了 ——
///    待取件列表里每一条的状态都是"待取"，翻来覆去筛不出东西，纯属摆设。
///    真正有意义的筛选维度只有一个：**这是待取的还是已取的**。
struct QueryPickupIntent: AppIntent {
    static var title: LocalizedStringResource { "查找取件信息" }

    static var description: IntentDescription {
        IntentDescription("按状态查找取件信息：待取或已取，可指定排序与条数。返回取件码与驿站。")
    }

    static var openAppWhenRun: Bool { false }

    @Parameter(title: "状态", default: .pending)
    var status: PickupStatusFilter

    @Parameter(title: "排序方式", default: .none)
    var sort: PickupSortOrder

    /// 摘要固定成一行文字，不带可接变量的参数 —— 2026-11-25 开发者：
    /// 「这里直接写成查找取件信息，不再可以接入变量」。
    static var parameterSummary: some ParameterSummary {
        Summary("查找取件信息") {
            \.$status
            \.$sort
        }
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> {
        let store = PickupStore.shared
        var records: [PickupRecord]
        switch status {
        case .all:     records = store.pending + store.pickedUpRecords
        case .pending: records = store.pending
        case .picked:  records = store.pickedUpRecords
        }

        switch sort {
        case .none:     break
        case .newest:   records.sort { $0.receivedAt > $1.receivedAt }
        case .oldest:   records.sort { $0.receivedAt < $1.receivedAt }
        case .codeAsc:  records.sort { PickupCodeOrder.compare($0.code, $1.code) == .before }
        case .codeDesc: records.sort { PickupCodeOrder.compare($0.code, $1.code) == .after }
        }

        let label: String
        switch status {
        case .all:     label = "待取与已取"
        case .pending: label = "待取"
        case .picked:  label = "已取"
        }
        guard !records.isEmpty else {
            return .result(value: "", dialog: "没有\(label)的取件信息")
        }

        // 返回**字典的 JSON 文本**：{ "取件码": { 各字段 } }
        // 🔴 AppIntents 的 ReturnsValue 只吃 String/Int/Bool/Date/URL 这类基础类型，
        //    没有 Dictionary。给 JSON 字符串，下游接一句「从 JSON 获取字典」就是字典，
        //    接「获取词典值」可以按码取单条。
        let payload: [String: [String: String]] = Dictionary(
            uniqueKeysWithValues: records.map { record in
                let station = PickupSortLogic.stationName(of: record)
                let place = station == PickupSortLogic.noStation ? (record.address ?? "") : station
                var detail: [String: String] = [
                    "取件码": record.code,
                    "快递公司": record.courier ?? "",
                    "短信平台": record.company ?? "",
                    "快递驿站": place,
                    "取件地址": record.address ?? ""
                ]
                detail["状态"] = record.isPickedUp ? "已取" : "待取"
                if let pickedAt = record.pickedUpAt {
                    detail["取走时间"] = Self.dateFormatter.string(from: pickedAt)
                }
                detail["到件时间"] = Self.dateFormatter.string(from: record.receivedAt)
                return (record.code, detail)
            }
        )

        let data = (try? JSONEncoder().encode(payload)) ?? Data()
        let json = String(data: data, encoding: .utf8) ?? "{}"
        return .result(value: json, dialog: "共 \(records.count) 件\(label)")
    }
}

// MARK: - 组装提示词（2026-11-30 开发者）
//
// 用途：把「刚收到的那条短信（或一张截图）」套进一段固定的提取提示词，
// 输出成一段纯文本，直接丢给大模型用。
// · 输入兼容文本与图片：图片先走端侧 OCR 转成文字，再套模板。
// · **不写库、不碰任何数据** —— 纯字符串拼接，可以放心丢在自动化最前面。
// · 模板里用 `{{SMS}}` 占位而不是 `String(format:)`：短信正文常含 `%`
//   （「5% 折扣」「100%中奖」），走 format 会被当成格式符解析出错。

struct BuildExtractionPromptIntent: AppIntent {
    static var title: LocalizedStringResource { "将结果添加到提示词" }

    static var description: IntentDescription {
        IntentDescription("把传入的短信或截图套进一段提取提示词，输出成可直接交给大模型的纯文本。图片会先在本地识别成文字。")
    }

    static var openAppWhenRun: Bool { false }

    @Parameter(title: "结果",
               description: "接上一环的输出：短信文本或一张截图",
               inputConnectionBehavior: .connectToPreviousIntentResult)
    var input: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("将 \(\.$input) 添加到提示词")
    }

    static let template = """
    你现在拿到的「结果」，严格从中提取6个字段，只输出纯JSON，不要多余文字、解释、markdown、代码块标记，缺失的值填null。
    字段清单：
    1. sms_platform：短信平台
    2. express_company：快递公司
    3. express_station：快递驿站名称
    4. pickup_code：取件码
    5. pickup_address：取件地址
    6. shelf_or_locker：快递柜/货架信息
    传入短信文本：{{SMS}}
    输出样例参考（只输出这一类JSON）：
    {"sms_platform":"xxx","express_company":"xxx","express_station":"xxx","pickup_code":"xxx","pickup_address":"xxx","shelf_or_locker":"xxx"}
    """

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let data = input.data

        let text: String
        if let picture = UIImage(data: data) {
            text = await Task.detached(priority: .userInitiated) {
                PickupOCR.recognize(picture)
            }.value
        } else if let plain = String(data: data, encoding: .utf8) {
            text = plain
        } else {
            PickupIntentLog.note("[提示词] 传入内容既不是图片也不是文本，未生成")
            return .result(value: "")
        }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            PickupIntentLog.note("[提示词] 内容为空，未生成")
            return .result(value: "")
        }

        PickupIntentLog.note("[提示词] 已生成（正文 \(trimmed.count) 字）")
        return .result(value: Self.template.replacingOccurrences(of: "{{SMS}}", with: trimmed))
    }
}

// MARK: - 动作诊断日志（不面向用户）
//
// 动作不再返回对话框，写入结果改由本地通知呈现；解析失败 / 重复这类
// 「不需要打扰用户」的情况只写系统日志，方便排查时回看：
//   log stream --predicate 'subsystem == "com.jikezhang.codelumi"'

enum PickupIntentLog {
    private static let logger = Logger(subsystem: "com.jikezhang.codelumi", category: "intent")

    static func note(_ message: String) {
        logger.log("\(message, privacy: .public)")
    }

    static func report(_ outcome: IngestOutcome, source: String) {
        guard !outcome.isEmpty else {
            note("[\(source)] 没识别到取件信息，未写入")
            return
        }
        note("[\(source)] 新增 \(outcome.added.count) 条（同码旧件自动完成 \(outcome.completed.count) 条），待取 \(outcome.pendingCount) 件")
    }
}

// MARK: - 让动作出现在快捷指令 App 的动作库里

struct CodelumiShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ParsePickupTextIntent(),
            phrases: [
                "用 \(.applicationName) 添加取件信息",
                "把短信存到 \(.applicationName)",
                "让 \(.applicationName) 记下这个取件码",
            ],
            shortTitle: "解析文本录入Codelumi",
            systemImageName: "shippingbox.fill"
        )
    }
}
