import SwiftUI
import PhotosUI
import UIKit
import Vision
import AVFoundation

// MARK: ============================================================================
// 识别添加（拍照 / 相册）
//
// 两条入口，同一个出口：
//   · 拍照识别 —— 现拍一张（朋友转发的聊天截图、驿站小票、面单）
//   · 相册识别 —— 从相册里挑图（截图一般先存在相册里）
//
// 🔴 2026-11-16 开发者：「扫码添加就不要了，软件本身不联网，扫码添加根本就无法使用，
//    到时候可以拍照识别添加，这样就和从相册选择图片是一样的原理了」——
//    原来的「扫一扫」走的是条码识别，二维码内容多半是需要联网兑换的链接，
//    离线状态下等于废的。现在两个入口都只做**端侧 OCR**，拿到一段文本后
//    统一交给 PickupParser —— 与快捷指令自动化、手动粘贴完全同一条链路。
// ============================================================================

enum ScanMode: String, CaseIterable, Identifiable {
    // 🔴 2026-12-11 老大：两个入口换位置，**相册优先** ——
    //    实际用起来绝大多数是「别人发来的截图」，先拍一张反而是少数；
    //    顺序即默认（`ScanPickupModel.mode` 也默认 `.photo`）。
    case photo = "相册识别"
    case capture = "拍照识别"

    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .capture: "camera.fill"
        case .photo: "photo.on.rectangle.angled"
        }
    }
}

/// 确认页上的一条**可编辑草稿**。
///
/// 识别结果一旦落成草稿，就与人手输入同等对待 —— 后续入库不再经过正则，
/// 否则用户改过的字会被重新解析覆盖（见 `PickupStore.commitEdited`）。
/// `rawText` 保留该条所在的原文片段，记录详情页仍能回看来源短信/截图。
struct ScanDraft: Identifiable, Equatable {
    let id = UUID()
    var kind: PickupKind
    var value: String
    /// 短信平台 / 取件点（"妈妈驿站"）—— 图标与配色都按它取
    var company: String
    /// 快递公司 / 承运方（"圆通速递"）。
    /// 🔴 2026-11-24 开发者要求卡片上把「短信平台 / 快递公司 / 取件地址」三个值分开显示：
    ///    妈妈驿站是**去哪儿取**，圆通速递是**谁送来的**，混在一个字段里就没法分类统计。
    var courier: String = ""
    var address: String
    /// 图片截图里的快递驿站（"快宝驿站" / "韵达快递超市"），与取件地址分开保存。
    var station: String = ""
    /// 物流运单号（短信/通知/截图里出现时才有）；与取件码、订单号分开保存。
    var waybill: String = ""
    var rawText: String
    /// 是否要录入（2026-11-24 开发者：一张图识别出多条时，要能全选、也能只挑一条）。
    /// 默认选中 —— 识别出来的东西，用户的默认意图就是全要。
    var isSelected: Bool = true
}

final class ScanPickupModel: ObservableObject {
    @Published var mode: ScanMode = .photo

    /// 识别到的原始文本（非空即进入「确认」态）
    @Published var captured: String?

    /// **每张图各自的 OCR 文本**（多图时才有意义）。
    ///
    /// 🔴 2026-11-24 严重 bug：三张包裹详情页一起传，只认出第一条。
    ///    原因是多图被 `joined(separator: "\n")` 拼成**一段**再解析，
    ///    而详情页有「含订单编号 → 整页当一条」的规则（为修单张图加的），
    ///    拼起来之后这条规则同样命中 → 三张图被并成一条。
    ///    正解：多图**逐张解析再合并**，拼接后的文本只用于展示与手改。
    /// 用户手动编辑文本时清空它 —— 那时要按改过的文字整段重新解析。
    @Published var perImageTexts: [String] = []
    /// 识别失败的中性提示
    @Published var errorMessage: String?
    @Published var isRecognizing = false
    /// 多图批量识别：相册一次可选中多张（2026-09-23）
    @Published var pickedItems: [PhotosPickerItem] = []
    /// 本轮识别一共处理了几张图（用于文案「已识别 N 张图」；1 张时不显示）
    @Published var photoCount = 0

    /// 本轮用过的原图 —— 「重新识别」要对**当前这张图**再跑一次 OCR，
    /// 而不是让用户重新去相册挑一遍（2026-11-24 开发者区分两个按钮的语义）。
    /// 只在 sheet 存活期内持有，关掉即释放；最多 9 张。
    @Published var lastImages: [UIImage] = []
    @Published var addedMessage: String?
    /// 快门信号：每自增一次，取景控制器就拍一张（见 `CameraPhotoView`）
    @Published var shutterToken = UUID()
    /// 拍照/识别失败的中性提示（与 `errorMessage` 同一条展示位）
    @Published var captureFailed = false

    /// 确认页的可编辑草稿（每个字段都能当场改）
    @Published var drafts: [ScanDraft] = []
    /// 草稿来自「没识别到 → 手动核对」，不是机器识别出来的（表头文案要用）
    @Published var isManualDraft = false
    /// 端侧模型正在读取图片/补全字段（确认页显示一个轻量状态行）
    @Published var isAIWorking = false
    /// 防止旧的异步识别结果覆盖新一轮识别/编辑后的草稿
    var aiTaskToken: UUID?

    /// 预置状态（仅供命令行截图验证注入，生产路径不传）
    init(seed: String = "", mode: ScanMode = .photo) {
        self.mode = mode
        if !seed.isEmpty {
            // 截图脚手架：`SEED` 里用「====」分隔可模拟**多图**识别结果
            let parts = seed.components(separatedBy: "====")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if parts.count > 1 {
                perImageTexts = parts
                captured = parts.joined(separator: "\n")
                photoCount = parts.count
            } else {
                captured = seed
            }
            rebuildDrafts()
        }
    }

    /// 识别结果。**可能是多条** —— 一张截图里常有 2–4 条短信，
    /// 一张面单照片也可能同时拍到两个码。
    var parsedList: [PickupParseResult] {
        guard let captured, !captured.isEmpty else { return [] }
        // 多图：**每张图各自解析**再合并，绝不拼成一段 ——
        // 详情页「整页一条」的规则会让拼接结果只剩第一条。
        if perImageTexts.count > 1 {
            return perImageTexts
                .flatMap { PickupParser.parseAll($0, ocrSource: true) }
                .map(\.normalized)
        }
        // 走 OCR 专用入口：OCR 的换行是视觉折行，会切断定长 lookbehind 锚点；
        // 该入口同时负责「一次多条」的切段。
        return PickupParser.parseAll(captured, ocrSource: true).map(\.normalized)
    }

    /// 从解析结果重建草稿。**只在「刚识别完」时调用** —— 确认页上用户
    /// 正在改的字不能被任何一次重算冲掉，所以它不挂在 computed 属性上。
    func rebuildDrafts() {
        drafts = parsedList.map {
            ScanDraft(kind: $0.kind,
                      value: $0.value,
                      company: $0.company,
                      courier: $0.courier,
                      address: $0.address,
                      station: $0.station,
                      waybill: $0.waybill,
                      rawText: Self.condensedRawText($0))
        }
    }

    /// 把图片模型的抽取结果并进确认页草稿。
    ///
    /// 正则已经给出的字段不覆盖；模型只负责补空缺的取件点、快递公司、地址，
    /// 并补充正则完全漏掉的取件码。地址若明显是界面标签（如「代收点♥号码保护」），
    /// 则允许用模型的真实取件地点替换。每条码都要过 `normalizedCode` 校验。
    @available(iOS 26.0, *)
    func mergeAIExtraction(_ fields: [AIPickupFields], sourceText: String) {
        guard !fields.isEmpty else { return }
        var updated = drafts
        var changed = false

        if isManualDraft,
           updated.allSatisfy({ $0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            updated = []
            isManualDraft = false
            changed = true
        }

        let fallbackRaw = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        for field in fields {
            guard let code = PickupAI.normalizedCode(field.code) else { continue }
            let aiCourier = field.courier.trimmingCharacters(in: .whitespacesAndNewlines)
            let aiStation = field.station.trimmingCharacters(in: .whitespacesAndNewlines)
            let aiAddress = field.address.trimmingCharacters(in: .whitespacesAndNewlines)
            let aiWaybill = field.waybill.trimmingCharacters(in: .whitespacesAndNewlines)
            let aiLocation = aiAddress

            let match = updated.firstIndex { draft in
                let value = draft.value.trimmingCharacters(in: .whitespacesAndNewlines)
                return (PickupAI.normalizedCode(value) ?? value) == code
            }

            if let index = match {
                if updated[index].courier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   !aiCourier.isEmpty {
                    updated[index].courier = aiCourier
                    changed = true
                }
                if updated[index].station.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   !aiStation.isEmpty {
                    updated[index].station = aiStation
                    changed = true
                }
                let currentAddress = updated[index].address
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !aiLocation.isEmpty,
                   (currentAddress.isEmpty || PickupAI.looksUnreliableAddress(currentAddress)) {
                    updated[index].address = aiLocation
                    changed = true
                }
                if updated[index].waybill.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   PickupParser.isValidWaybill(aiWaybill) {
                    updated[index].waybill = aiWaybill
                    changed = true
                }
            } else {
                updated.append(ScanDraft(kind: .code,
                                         value: code,
                                         company: "",
                                         courier: aiCourier,
                                         address: aiLocation,
                                         station: aiStation,
                                         waybill: PickupParser.isValidWaybill(aiWaybill) ? aiWaybill : "",
                                         rawText: fallbackRaw))
                changed = true
            }
        }

        if changed { drafts = updated }
    }

    /// 把整页 OCR 压成「这条记录真正相关的那几行」。
    ///
    /// 🔴 2026-11-24 开发者：图片录入后卡片里的「原始短信」直接写整页 OCR 太乱 ——
    ///    包裹详情页一屏有地图、复制/拨打电话按钮、商品广告，二十几行里只有四五行有用。
    /// 做法：留下含**取件码 / 快递公司 / 地址**的行，各带一行上下文，最多 8 行。
    /// 落库的 `rawMessage` 与详情页「来源」都用这一份。
    private static func condensedRawText(_ result: PickupParseResult) -> String {
        let lines = result.rawText
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard lines.count > 4 else { return result.rawText }   // 本来就短，原样保留

        let addressTail = String(result.address.suffix(4))
        var hits = Set<Int>()
        let returnWords = ["退货", "退换", "售后", "退款", "寄回", "寄出商品", "核对寄出", "上门"]
        var returnHits = Set<Int>()
        for (index, line) in lines.enumerated() {
            if !result.value.isEmpty, line.contains(result.value) { hits.insert(index) }
            if !result.courier.isEmpty, line.contains(result.courier) { hits.insert(index) }
            if !result.station.isEmpty, line.contains(result.station) { hits.insert(index) }
            if !result.waybill.isEmpty, line.contains(result.waybill) { hits.insert(index) }
            if result.address.count >= 3,
               line.contains(result.address) || line.contains(addressTail) { hits.insert(index) }
            if returnWords.contains(where: line.contains) { returnHits.insert(index) }
        }
        guard !hits.isEmpty || !returnHits.isEmpty else { return lines.prefix(4).joined(separator: "\n") }

        // 只带**后一行**做上下文：一长行被 OCR 折断时，后半截总在下一行
        // （前一行往往是地图水印「中华人民共和国」这类无关内容）。
        var keep = Set<Int>()
        for index in hits {
            keep.insert(index)
            if index + 1 < lines.count { keep.insert(index + 1) }
        }
        for index in returnHits {
            keep.insert(index)
            if index + 1 < lines.count { keep.insert(index + 1) }
        }
        // 纯按钮字、以及只剩符号的碎行，都不携带信息
        let buttonNoise: Set<String> = ["复制", "拨打电话", "展开", "收起", "物流服务", "支持退换货"]
        let picked = keep.sorted().filter { index in
            let line = lines[index]
            if buttonNoise.contains(line) { return false }
            if line.count <= 2, !line.contains(where: \.isNumber) { return false }
            return true
        }
        guard !returnHits.isEmpty else {
            return picked.prefix(8).map { lines[$0] }.joined(separator: "\n")
        }
        // 截图折行后「售后/上门」往往不在取件码所在行；让退货语境优先进入 8 行预算。
        var returnContext = Set<Int>()
        for index in returnHits {
            returnContext.insert(index)
            if index + 1 < lines.count { returnContext.insert(index + 1) }
        }
        let prioritized = picked.filter { returnContext.contains($0) }
            + picked.filter { !returnContext.contains($0) }
        return prioritized.prefix(8).sorted().map { lines[$0] }.joined(separator: "\n")
    }

    /// 待入库的结果：以草稿为准，用户没动过的字段原样保留。
    ///
    /// 2026-11-24：只取**勾选了的**那些 —— 一张图识别出三条，用户可以只要其中一条。
    var editedResults: [PickupParseResult] {
        drafts.filter(\.isSelected).map {
            PickupParseResult(kind: $0.kind,
                              value: $0.value.trimmingCharacters(in: .whitespacesAndNewlines),
                              company: $0.company.trimmingCharacters(in: .whitespacesAndNewlines),
                              address: $0.address.trimmingCharacters(in: .whitespacesAndNewlines),
                              rawText: $0.rawText,
                              courier: $0.courier.trimmingCharacters(in: .whitespacesAndNewlines),
                              station: $0.station.trimmingCharacters(in: .whitespacesAndNewlines),
                              waybill: $0.waybill.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    var selectedCount: Int { drafts.filter(\.isSelected).count }
    var allSelected: Bool { !drafts.isEmpty && drafts.allSatisfy(\.isSelected) }

    func toggleSelectAll() {
        let target = !allSelected
        for index in drafts.indices { drafts[index].isSelected = target }
    }

    // MARK: 原文编辑（2026-11-24）

    /// 原文被用户改过、还没按新文字重新解析。
    ///
    /// 🔴 为什么不在每次输入时立刻重算草稿：确认页上的草稿**允许手改**，
    ///    边打字边重建会把用户刚改对的平台 / 地址覆盖回机器识别值。
    ///    所以只打脏标记，由用户点「按这段文字重新识别」再一次性重建。
    @Published var textDirty = false

    /// 改原文（TextEditor 的两个方向都走这里）
    func setCaptured(_ text: String) {
        captured = text
        textDirty = true
        // 用户把文字改成整段了，逐图解析的分法不再成立
        perImageTexts = []
    }

    /// 按编辑后的原文重新解析，重建草稿
    func reparseFromText() {
        rebuildDrafts()
        textDirty = false
    }

    /// 有没有识别到东西（判空口径从 `parsedList` 换成草稿，因为后者才是真相）
    var hasResult: Bool { !drafts.isEmpty }

    /// 识别到的那串内容本身是否像一个可直接使用的取件码
    var looksLikeBareCode: Bool {
        guard let captured else { return false }
        let t = captured.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...48).contains(t.count), !t.contains("\n") else { return false }
        guard t.rangeOfCharacter(from: .whitespaces) == nil else { return false }
        let punctuation = CharacterSet(charactersIn: "。，,、；;！!？?")
        return t.rangeOfCharacter(from: punctuation) == nil
    }

    /// 识别不到任何凭证时，给一条**手动核对**的出路。
    ///
    /// 聊天截图常只有「8-4-2019 菜鸟驿站」这种没有标签的一行 —— 正则无从下手，
    /// 而原来的确认页在 `parsedList` 为空时只给「重新识别」，用户在这个 sheet 里
    /// 没有补救路径，只能退出去换「文本录入」。这里改成：把文字里**唯一一个**
    /// 像取件码的片段预填进可编辑草稿，用户改对了再添加。
    ///
    /// 保守规则：只认「含数字、4–24 字符」的独立片段；11 位手机号、日期形态不算；
    /// 片段多于一个（分不清哪个是码）就留空让用户自己填 —— 宁可不猜，绝不静默写错码。
    func startManualDraft() {
        let text = captured ?? ""
        drafts = [ScanDraft(kind: .code,
                            value: Self.guessBareCode(in: text),
                            company: "",
                            courier: "",
                            address: "",
                            rawText: text)]
        isManualDraft = true
    }

    private static func guessBareCode(in text: String) -> String {
        let tokens = text.split(whereSeparator: { $0.isWhitespace || "，,。.；;：:！!？?（）()「」【】".contains($0) })
            .map(String.init)
        let candidates = tokens.filter { token in
            guard (4...24).contains(token.count),
                  token.contains(where: \.isNumber) else { return false }
            // 手机号 / 纯日期 / 纯数字长串（更可能是运单号或订单号）都不预填
            if token.count == 11, token.allSatisfy(\.isNumber) { return false }
            if token.filter({ $0 == "-" || $0 == "—" }).count >= 2,
               token.allSatisfy({ $0.isNumber || $0 == "-" || $0 == "—" }) { return true }
            return token.contains(where: { $0 == "-" || $0 == "—" })
                || (token.contains(where: \.isLetter) && token.contains(where: \.isNumber))
                || (5...8).contains(token.count) && token.allSatisfy(\.isNumber)
        }
        return candidates.count == 1 ? candidates[0] : ""
    }

    func reset() {
        isRecognizing = false
        isAIWorking = false
        aiTaskToken = nil
        lastImages = []
        perImageTexts = []
        captured = nil
        errorMessage = nil
        addedMessage = nil
        photoCount = 0
        drafts = []
        isManualDraft = false
        captureFailed = false
        shutterToken = UUID()
    }
}

/// 量「识别出的文字」按当前宽度折行后到底有多高。
///
/// TextEditor 没有 intrinsic size，只能给它写死高度；而写死就会出现
/// "内容只有十二行、框却有三百点高"的下半屏空白（2026-11-24 开发者指出）。
/// 这里用一个同字体同宽度的隐藏 Text 去量真实高度，再交给 TextEditor。
private struct RawTextHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct ScanPickupSheet: View {
    /// 图标/主色一改就重画（老大 2026-12-11 深夜：换完图标不能等退出重进）
    @ObservedObject private var iconRevision = IconRevision.shared
    @EnvironmentObject private var store: PickupStore
    @StateObject private var model: ScanPickupModel
    @Environment(\.scenePhase) private var scenePhase

    /// 相机可用性**缓存成状态**，不再每次 body 求值现算（2026-10-25 审查修）。
    /// 现算的写法不监听权限变化：首次进入弹「允许使用相机？」→ 点不允许后，
    /// 界面会停在黑屏取景 + 「把短信放进取景框」，既没有提示也没有去设置的入口；
    /// 反过来在系统设置里打开相机再回来，界面也还是「没有相机权限」，只能退出重进。
        /// 切到「相册识别」时自动弹出系统相册（2026-11-27 开发者：授权后应直接看到照片，
    /// 不用再点一次「选择图片」）。
    @State private var autoPresentAlbum = false
    /// 相册至少弹过一次。用来区分「刚进页面还没弹」和「弹出后被取消」。
    @State private var albumHasPresented = false

@State private var availability = CameraAvailability.current()
    /// 正在等待系统相机授权弹窗返回。
    @State private var isRequestingCamera = false
    /// 防止切换模式与 .task 同时发起两次相机授权请求。
    @State private var cameraRequestInFlight = false
    /// 端侧图片解析任务；重来/重新识别/离开页面时取消上一轮。
    @State private var aiTask: Task<Void, Never>?

    /// 「识别出的文字」是否展开。
    ///
    /// 收起时 92pt 只露四五行 —— 这一块在手机上占了整整四分之一屏，
    /// 而**多数情况用户根本不用改**（识别是对的），把下面的识别卡片顶下去不值当。
    /// 需要看全文/改字时点右上角箭头展开。
    ///
    /// 截图脚手架：`RAW_EXPANDED=1` 让原文卡默认展开（命令行点不了箭头）。
    @State private var rawExpanded = BuildFlags.scaffoldsEnabled
        && ProcessInfo.processInfo.environment["RAW_EXPANDED"] == "1"

    /// 原文按当前宽度折行后的实测高度（隐藏 Text 量出来的）
    @State private var rawTextHeight: CGFloat = 0

    let onClose: () -> Void
    let onAdded: (IngestOutcome) -> Void

    /// 相册一次最多选几张。取件场景一趟十几件是极少数的极端情况，
    /// 9 张足够覆盖「一次帮家人取几件」；再多则识别耗时与确认页长度都失控。
    static let photoLimit = 9

    init(initialCaptured: String = "",
         initialMode: ScanMode = .photo,
         onClose: @escaping () -> Void,
         onAdded: @escaping (IngestOutcome) -> Void) {
        _model = StateObject(wrappedValue: ScanPickupModel(seed: initialCaptured,
                                                           mode: initialMode))
        self.onClose = onClose
        self.onAdded = onAdded
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if model.captured != nil || model.isRecognizing {
                    // 2026-11-24 开发者：选完图**直接进确认页**，先骨架后内容，
                    // 别再让用户盯着选图页那行「正在识别…」干等。
                    reviewPane
                } else {
                    modePicker
                        .padding(.horizontal, AppTheme.hInset)
                        .padding(.top, 10)
                        .padding(.bottom, 12)

                    Group {
                        switch model.mode {
                        case .capture:
                            // 只有用户真正切到「拍照识别」时才请求相机权限。
                            // 授权弹窗返回前先显示占位，不挂载相机预览层。
                            if isRequestingCamera {
                                cameraRequestPane
                            } else {
                                capturePane
                            }
                        case .photo:
                            // 相册即将弹出 / 正在弹出时先铺个静默底，避免空状态闪一下
                            // 只在相册确实在弹出时遮一下；权限被拒等情况下相册不弹，
                            // 必须保留 photoPane 里的「选择图片」，否则整页空白没出路
                            if autoPresentAlbum {
                                Color.clear
                            } else {
                                photoPane
                            }
                        }
                    }
                }
            }
            .background(AppTheme.sheetSurface)   // 半屏面板 = 比页面亮一档
            // 系统相册选择器：由 autoPresentAlbum 控制呈现，切到「相册识别」时自动弹
            .photosPicker(isPresented: $autoPresentAlbum,
                          selection: $model.pickedItems,
                          maxSelectionCount: Self.photoLimit,
                          matching: .images)
            .onChange(of: model.mode) { _, newMode in
                if newMode == .capture {
                    // 第一次点「拍照识别」才询问相机权限；默认进入相册页时完全不碰相机。
                    if PermGate.storedIsOn(.camera),
                       AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
                        isRequestingCamera = true
                    }
                    Task { await refreshAvailability(requestAccess: true) }
                } else if newMode == .photo {
                    // 已授权时切到相册页直接弹相册；未授权则系统自己会给授权流程
                    autoPresentAlbum = true
                    albumHasPresented = true
                }
            }
            .onChange(of: autoPresentAlbum) { _, presenting in
                // 相册被取消（关闭且没选任何图）→ 直接退出识别页，
                // 不要退回那个「选择图片」的空状态（2026-11-27 开发者）
                if !presenting, albumHasPresented, model.pickedItems.isEmpty,
                   model.captured == nil, model.drafts.isEmpty {
                    onClose()
                }
            }

            // 添加成功：**不换页**，就在当前确认页上浮一个小胶囊（2026-11-24 开发者：
            // 「不要显示这个页面」—— 整页白屏 + 大对勾太突兀，像跳到另一个界面）。
            .overlay {
                if let message = model.addedMessage {
                    successHUD(message)
                        .transition(.scale(scale: 0.86).combined(with: .opacity))
                }
            }
            .navigationTitle("识别添加")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(model.captured == nil ? "取消" : "重来") {
                        if model.captured == nil {
                            onClose()
                        } else {
                            withAnimation(.snappy) { model.reset() }
                            // reset 不会改 mode，onChange 不会触发 —— 这里直接再拉一次相册，
                            // 否则用户点「重来」会落回空白页而不是照片列表（2026-11-27）
                            if model.mode == .photo {
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                    autoPresentAlbum = true
                                    albumHasPresented = true
                                }
                            }
                        }
                    }
                    .disabled(false)
                }

                // 右上角「完成」= 保存并添加（2026-12-11 老大：把页内那颗大添加按钮搬上来，
                // 用系统导航栏按钮，iOS 26 由系统自己套液态玻璃胶囊）。
                if model.captured != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            finish(with: store.commitEdited(selectedResults, inputMethod: .image))
                        } label: {
                            Image(systemName: "checkmark")
                                .fontWeight(.semibold)
                        }
                        .disabled(!canFinish)
                        .accessibilityLabel(model.drafts.count > 1
                                            ? "添加 \(model.selectedCount) 条"
                                            : "添加")
                    }
                }
            }
            .onChange(of: model.pickedItems) { _, items in
                guard !items.isEmpty else { return }
                recognize(items)
            }
            // 进入页面只读取已有权限，不主动申请；默认的相册识别不触碰相机。
            // 只有模式切到「拍照识别」时才请求系统授权。
            .task {
                // 「关于 › 使用权限」里关掉相机 → 连系统授权都不问，
                // 直接把用户送到相册（那一路还能用）。
                if !PermGate.storedIsOn(.camera), PermGate.storedIsOn(.photos) {
                    model.mode = .photo
                } else if !PermGate.storedIsOn(.photos), PermGate.storedIsOn(.camera) {
                    model.mode = .capture
                }
                if model.mode == .capture,
                   PermGate.storedIsOn(.camera),
                   AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
                    isRequestingCamera = true
                }
                await refreshAvailability(requestAccess: model.mode == .capture)
                // 截图脚手架：`SIMCTL_CHILD_MANUAL_DRAFT=1` 直接走一次
                // 「没识别到 → 手动核对后添加」的兜底，验可编辑草稿卡能正常出来。
                if ProcessInfo.processInfo.environment["MANUAL_DRAFT"] == "1",
                   model.captured != nil, model.drafts.isEmpty {
                    model.startManualDraft()
                }
                // 截图脚手架：`SKELETON=1` 停在识别骨架页（命令行点不了相册）
                if BuildFlags.scaffoldsEnabled,
                   ProcessInfo.processInfo.environment["SKELETON"] == "1" {
                    model.isRecognizing = true
                }
                // 截图脚手架：`ADDED=1` 直接显示成功浮层（不调 finish，所以不会自动关闭）
                if BuildFlags.scaffoldsEnabled,
                   let msg = ProcessInfo.processInfo.environment["ADDED"], !msg.isEmpty {
                    model.addedMessage = msg
                }
            }
            // 从系统设置授权后回到 App → 立刻刷新，不用退出重进
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active else { return }
                Task { await refreshAvailability() }
            }
            .onDisappear { aiTask?.cancel() }
        }
    }

    /// 读相机权限并落到 `availability`。
    /// - Parameter requestAccess: 仅在用户切到「拍照识别」时传 true；首次进入相册页传 false，绝不弹相机授权。
    @MainActor
    private func refreshAvailability(requestAccess: Bool = false) async {
        // 「关于 › 使用权限」里关掉相机 → 不申请系统授权，直接按不可用处理
        guard PermGate.storedIsOn(.camera) else {
            isRequestingCamera = false
            availability = .denied
            return
        }
        // 截图脚手架下不必真去要权限：那个系统弹窗会盖住整块取景区，
        // 弹窗本身又点不掉（simctl 没有点击通道），拍出来什么也看不到。
        if ProcessInfo.processInfo.environment["FAKE_CAMERA"] == "1" {
            isRequestingCamera = false
            availability = .ready
            return
        }
        if requestAccess,
           AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            isRequestingCamera = true
            // 模式切换和 .task 可能同时触发刷新；只让一个调用真正拉起系统弹窗。
            if cameraRequestInFlight { return }
            cameraRequestInFlight = true
            _ = await AVCaptureDevice.requestAccess(for: .video)
            cameraRequestInFlight = false
            isRequestingCamera = false
            availability = CameraAvailability.current()
            return
        }
        availability = CameraAvailability.current()
        isRequestingCamera = false
    }

    /// 等待系统相机授权弹窗时的占位面板。
    private var cameraRequestPane: some View {
        VStack(spacing: 14) {
            ProgressView()
            Text("正在请求相机权限…")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: 模式切换

    private var modePicker: some View {
        Picker("识别方式", selection: $model.mode) {
            ForEach(ScanMode.allCases) { mode in
                Label(mode.rawValue, systemImage: mode.symbol).tag(mode)
            }
        }
        .pickerStyle(.segmented)
    }

    // MARK: 拍照识别

    /// 生效中的相机可用性。
    ///
    /// 截图脚手架：`SIMCTL_CHILD_FAKE_CAMERA=1` 让取景页在**没有摄像头**的模拟器上
    /// 也渲染出来（黑底 + 快门条 + 提示）。模拟器压根没有相机设备，快门条那套布局
    /// 没有别的取证手段 —— 这个开关只改这一处判定，不伪造拍摄结果。
    private var effectiveAvailability: CameraAvailability {
        ProcessInfo.processInfo.environment["FAKE_CAMERA"] == "1" ? .ready : availability
    }

    @ViewBuilder
    private var capturePane: some View {
        switch effectiveAvailability {
        case .ready:
            VStack(spacing: 0) {
                ZStack {
                    CameraPhotoView(captureToken: model.shutterToken,
                                    onCaptured: handleCapturedImage,
                                    onFailed: { model.captureFailed = true })
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()

                    // 取景提示：拍的是「有字的东西」，不是二维码 ——
                    // 文案要直接讲清对什么、拍什么。
                    VStack {
                        Spacer()
                        Text("把取件短信、聊天截图或面单放进取景框")
                            .font(.footnote)
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(.black.opacity(0.5), in: .capsule)
                            .padding(.bottom, 14)
                    }
                    .allowsHitTesting(false)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                shutterBar
            }

        case .denied:
            fallbackCard(
                symbol: "camera.metering.unknown",
                tint: AppTheme.amber,
                title: "没有相机权限",
                detail: "在「设置 → 隐私与安全性 → 相机」中允许Codelumi使用相机，然后重新进入本页。",
                primary: ("去设置", openSettings)
            )

        case .unsupported:
            fallbackCard(
                symbol: "iphone.slash",
                tint: AppTheme.sky,
                title: "当前设备没有可用相机",
                detail: "模拟器没有摄像头。可以改用「相册识别」，效果与拍照完全一样。",
                primary: ("改用相册识别", { withAnimation(.snappy) { model.mode = .photo } })
            )
        }
    }

    /// 快门条 —— 大圆钮，与系统相机同一个位置感（拇指够得到）。
    private var shutterBar: some View {
        VStack(spacing: 8) {
            Button {
                model.captureFailed = false
                model.shutterToken = UUID()
            } label: {
                ZStack {
                    Circle()
                        .strokeBorder(.white.opacity(0.9), lineWidth: 4)
                        .frame(width: 68, height: 68)
                    Circle()
                        .fill(.white)
                        .frame(width: 56, height: 56)
                }
            }
            .buttonStyle(.plain)
            .disabled(model.isRecognizing)
            .opacity(model.isRecognizing ? 0.5 : 1)

            if model.isRecognizing {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).tint(.white)
                    Text("正在识别…").font(.footnote).foregroundStyle(.white)
                }
            } else if model.captureFailed {
                // 拍失败 / OCR 没读出文字是两回事，提示要分清（相册页有独立文案，
                // 这里只有这一行，所以把 `errorMessage` 也带出来）。
                Text(model.errorMessage ?? "这一张没拍成，再按一次试试")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.amber)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            } else {
                Text("识别在本机完成，照片不出设备")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.65))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 16)
        .padding(.bottom, 22)
        .background(Color.black)
    }

    private func fallbackCard(symbol: String, tint: Color, title: String,
                              detail: String, primary: (String, () -> Void)) -> some View {
        VStack(spacing: 16) {
            Spacer(minLength: 20)

            IconBadge(symbol: symbol, tint: tint, size: 56)

            Text(title.L)
                .font(.headline)

            Text(detail.L)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 34)
                .fixedSize(horizontal: false, vertical: true)

            Button(primary.0, action: primary.1)
                .font(.system(size: 15, weight: .semibold))
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
                .background(AppTheme.accent, in: .capsule)
                .foregroundStyle(.white)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: 相册识别

    private var photoPane: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 12)

            IconBadge(symbol: "text.viewfinder", tint: AppTheme.violet, size: 56)

            Text("从图片里读文字")
                .font(.headline)

            Text("短信截图、取件小票、快递面单照片都可以，会自动识别其中的取件码与地址。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 34)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                autoPresentAlbum = true
            } label: {
                Label("选择图片", systemImage: "photo.badge.plus")
                    .font(.system(size: 15, weight: .semibold))
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                    .background(AppTheme.accent, in: .capsule)
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)

            Text("可一次选多张，最多 \(Self.photoLimit) 张")
                .font(.caption2)
                .foregroundStyle(.tertiary)

            if model.isRecognizing {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在识别…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else if let error = model.errorMessage {
                Text(error.L)
                    .font(.footnote)
                    .foregroundStyle(AppTheme.pendingTint)
                    .padding(.horizontal, 30)
                    .multilineTextAlignment(.center)
            }

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: 确认态

    private var reviewPane: some View {
        Group {
            if model.isRecognizing, model.captured == nil {
                recognizingPane
                    .transition(.opacity)
            } else {
                reviewContent
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.28), value: model.isRecognizing)
    }

    // MARK: 识别中 · 骨架页

    @State private var skeletonPulse = false

    /// 骨架占位条：宽度给 nil 表示撑满
    private func skeletonBar(width: CGFloat? = nil, height: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: min(height / 2.5, 6), style: .continuous)
            .fill(Color(.systemGray5))
            .opacity(skeletonPulse ? 1.0 : 0.55)
        return Group {
            if let width {
                shape.frame(width: width, height: height)
            } else {
                shape.frame(maxWidth: .infinity).frame(height: height)
            }
        }
    }

    /// 识别中的骨架页 —— 版式与真内容一一对位，内容一到位就直接顶替，
    /// 不会出现"骨架一套、内容另一套"的跳变。
    private var recognizingPane: some View {
        ScrollView {
            VStack(spacing: 14) {
                // 「识别出的文字」卡
                VStack(alignment: .leading, spacing: 10) {
                    skeletonBar(width: 92, height: 12)
                    skeletonBar(height: 10)
                    skeletonBar(width: 286, height: 10)
                    skeletonBar(width: 240, height: 10)
                    skeletonBar(width: 132, height: 10)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardSurface()

                // 状态行
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color(.systemGray5))
                        .frame(width: 13, height: 13)
                        .opacity(skeletonPulse ? 1.0 : 0.55)
                    skeletonBar(width: 64, height: 10)
                    Spacer(minLength: 0)
                }

                // 识别卡
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color(.systemGray5))
                            .frame(width: 26, height: 26)
                            .opacity(skeletonPulse ? 1.0 : 0.55)
                        skeletonBar(width: 104, height: 24)
                        Spacer(minLength: 0)
                    }
                    skeletonBar(height: 1)
                    HStack(spacing: 8) {
                        skeletonBar(width: 44, height: 11)
                        skeletonBar(height: 30)
                    }
                    HStack(spacing: 8) {
                        skeletonBar(width: 44, height: 11)
                        skeletonBar(height: 30)
                    }
                }
                .padding(15)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardSurface()

                // 进度提示
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在识别文字…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, AppTheme.hInset)
            .padding(.top, 14)
            .padding(.bottom, 26)
        }
    }

    /// 屏幕宽度。纯 iPhone 单窗口工程，直接取最稳。
    private var screenWidth: CGFloat { UIScreen.main.bounds.width }

    private var reviewContent: some View {
        // 🔴 2026-11-27 最终方案：用 List 而不是 ScrollView。
        //
        // 前面 14 种 ScrollView 内布局方案全部失败 —— padding / frame(width:) /
        // frame(maxWidth: .infinity) / GeometryReader / containerRelativeFrame /
        // safeAreaPadding / contentMargins / 双层 frame，一个都没修好。
        // 根因是 ScrollView 竖向布局**不给子视图传宽度约束**：
        // 子视图按「内容理想宽」布局，TextEditor 遇长 URL 报出 480+，
        // 整列跟着变宽再被居中，看起来就是整体左移。
        //
        // List 的每一行由系统强制 = 屏宽 − rowInsets，子视图再想撑也没有余地。
        // 视觉上用 plain 样式 + 隐藏分隔线 + 透明行背景，和原来的卡片栈一致。
        List {
            rawCard
                .listRowInsets(EdgeInsets(top: 14, leading: AppTheme.hInset,
                                          bottom: 7, trailing: AppTheme.hInset))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)

            if model.isAIWorking {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(model.hasResult ? "正在用端侧智能补全信息…" : "正在用端侧智能提取取件信息…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .listRowInsets(EdgeInsets(top: 0, leading: AppTheme.hInset,
                                          bottom: 10, trailing: AppTheme.hInset))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }

            if model.hasResult {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(AppTheme.doneTint)
                        Text(resultSummary.L)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        if model.drafts.count > 1 {
                            Button(model.allSelected ? "取消全选" : "全选") {
                                withAnimation(.snappy(duration: 0.15)) { model.toggleSelectAll() }
                            }
                            .font(.footnote.weight(.semibold))
                            .buttonStyle(.plain)
                            .foregroundStyle(AppTheme.accent)
                        }
                    }

                    ForEach(model.drafts.indices, id: \.self) { index in
                        EditableParseCard(draft: $model.drafts[index],
                                          showsSelection: model.drafts.count > 1)
                    }
                }
                .listRowInsets(EdgeInsets(top: 0, leading: AppTheme.hInset,
                                          bottom: 0, trailing: AppTheme.hInset))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }

            Button {
                reRecognize()
            } label: {
                Text("重新识别")
                    .font(.system(size: 15, weight: .medium))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(AppTheme.cardSurface, in: .capsule)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .listRowInsets(EdgeInsets(top: 14, leading: AppTheme.hInset,
                                      bottom: 26, trailing: AppTheme.hInset))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    /// 能否提交。条件与原来那颗页内「添加」按钮完全一致 ——
    /// 至少选了一条，且每条的主凭证都不是空串。
    private var canFinish: Bool {
        model.selectedCount > 0
            && model.editedResults.allSatisfy {
                !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
    }

    /// 勾选中的那些结果（顺序与 drafts 一致）。
    private var selectedResults: [PickupParseResult] {
        model.drafts.indices
            .filter { model.drafts[$0].isSelected }
            .map { model.editedResults[$0] }
    }

    /// 确认区标题。多图时把「几张图」也讲清楚 —— 否则用户看到一长串条目，
    /// 不知道它们是从几张图里来的，也无从判断是不是漏识别了某一张。
    private var resultSummary: String {
        // 手动核对的草稿不是「识别」出来的，别让人以为机器已经确认过了
        if model.isManualDraft { return "请核对取件码" }
        let count = model.drafts.count
        if model.photoCount > 1 { return "已识别 \(count) 条 · 来自 \(model.photoCount) 张图" }
        return count > 1 ? "已识别 \(count) 条" : "已识别"
    }

    private var rawCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: model.mode == .capture ? "camera.fill" : "doc.text.magnifyingglass")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
                Text(model.mode == .capture ? "拍到的文字" : "识别出的文字")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)

                // 点这块展开/收起全文（2026-11-24 开发者）。
                // 箭头朝下=能展开，朝上=能收起，不额外写文字说明。
                Button {
                    withAnimation(.snappy(duration: 0.22)) { rawExpanded.toggle() }
                } label: {
                    HStack(spacing: 3) {
                        Text("可直接修改")
                            .font(.caption2)
                        Image(systemName: rawExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .foregroundStyle(.tertiary)
                    .contentShape(.rect)
                    .padding(.leading, 10)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(rawExpanded ? "收起识别出的文字" : "展开识别出的文字")
            }

            // 🔴 2026-11-24 开发者：「识别出的文字不能直接修改」。
            //    OCR 偶尔会漏字、把「取件码」读成「取货码」，用户看得见却改不了，
            //    只能退出重拍。这里换成可编辑文本域 —— 改完点下面的
            //    「按这段文字重新识别」按新文字重建草稿。
            //
            //    用 TextEditor 而不是 `TextField(axis: .vertical)`：短信列表截图常有三四十行，
            //    后者超过行数上限就**看不到了**，而用户要改的恰恰可能是最后那几条。
            //    固定高度 + 内部滚动，整段都够得着。
            TextEditor(text: Binding(
                get: { model.captured ?? "" },
                set: { model.setCaptured($0) }
            ))
            .font(.system(size: 12.5, design: .monospaced))
            .foregroundStyle(.secondary)
            .scrollContentBackground(.hidden)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            // 展开高度 = 实测内容高度（最多 340），不再写死 300 ——
            // 三条短信只有十二行，写死就会在下面留一大块空白。
            // TextEditor 内部是 UIScrollView，遇长 URL 会按「内容理想宽度」上报，
            // 撑宽整列 —— 必须在这里掐死。屏宽 − 页面边距(16×2) − 卡片内边距(15×2)
            .frame(width: screenWidth - AppTheme.hInset * 2 - 30)
            .frame(height: rawExpanded ? min(max(rawTextHeight + 8, 92), 340) : 92)
            .padding(.leading, -5)   // TextEditor 自带一点左边距，和标题对齐
            // 🔴 2026-11-27 开发者截图：识别结果页整块内容左移出屏。
            //    TextEditor 内部是 UIScrollView，遇到长 URL 这类无空格文本
            //    会把自身宽度撑到超出屏幕，外层 VStack 跟着变宽、整体左移。
            //    这里把宽度锁死并裁掉溢出。
            .clipped()
            .background(alignment: .topLeading) {
                // 隐藏的测量层：同字体、同宽度（TextEditor 有约 5pt 左右内缩）
                Text(model.captured?.isEmpty == false ? (model.captured ?? "") : " ")
                    .font(.system(size: 12.5, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 5)
                    .hidden()
                    .background {
                        GeometryReader { proxy in
                            Color.clear
                                .preference(key: RawTextHeightKey.self, value: proxy.size.height)
                        }
                    }
            }
            .onPreferenceChange(RawTextHeightKey.self) { rawTextHeight = $0 }

            if model.textDirty {
                Button {
                    withAnimation(.snappy) { model.reparseFromText() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 11, weight: .semibold))
                        Text("按这段文字重新识别")
                            .font(.footnote.weight(.medium))
                    }
                    .foregroundStyle(AppTheme.accent)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    /// 添加成功的小浮层：图标弹一下 + 一行结果，0.9 秒后整页关闭回待取列表。
    private func successHUD(_ text: String) -> some View {
        VStack(spacing: 11) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 42))
                .foregroundStyle(AppTheme.doneTint)
                // iOS 17 的 symbolEffect：对勾自己弹一下，不用手写 keyframe
                .symbolEffect(.bounce, value: text)

            Text(text)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 8)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 24)
        .appGlass(.rect(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.16), radius: 22, y: 8)
        .padding(.horizontal, 44)
    }

    // MARK: 动作

    /// 拍照 → 端侧 OCR → 与相册选图**完全同一条链路**。
    ///
    /// 不做「拍完先给你看一眼原图再确认」的两步：取件场景下多一步就是多一次等待，
    /// 而确认页本来就把识别出的文字原样摊开（`rawCard`），看错了当场能改。
    private func handleCapturedImage(_ image: UIImage) {
        model.isRecognizing = true
        model.errorMessage = nil
        model.lastImages = [image]

        Task { @MainActor in
            let text = await Task.detached(priority: .userInitiated) {
                PickupOCR.recognize(image)
            }.value
            model.isRecognizing = false

            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                model.captureFailed = true
                model.errorMessage = "这张图里没读出文字，把字拍清楚一点再试"
                return
            }
            withAnimation(.snappy) {
                model.photoCount = 1
                model.perImageTexts = []
                model.captured = trimmed
                model.rebuildDrafts()
            }
            startAIExtraction(pairs: [(image, trimmed)])
        }
    }

    /// 「重新识别」—— 对**当前这几张图**再跑一遍 OCR（2026-11-24 开发者定义）。
    ///
    /// 与左上角「重来」的分工：
    ///   · 重来   = 丢掉这次结果，回选图页**重新挑照片**；
    ///   · 重新识别 = 照片不变，只是重跑识别（图没读好、或想再试一次时用）。
    /// 没有留存图片时（比如命令行种子注入）退化成「重来」，不会卡死。
    private func reRecognize() {
        let images = model.lastImages
        guard !images.isEmpty else {
            withAnimation(.snappy) { model.reset() }
            return
        }
        model.isRecognizing = true
        model.errorMessage = nil

        Task { @MainActor in
            var texts: [String] = []
            var pairs: [(UIImage, String)] = []
            for image in images {
                let text = await Task.detached(priority: .userInitiated) {
                    PickupOCR.recognize(image)
                }.value
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    texts.append(trimmed)
                    pairs.append((image, trimmed))
                }
            }
            model.isRecognizing = false

            guard !texts.isEmpty else {
                model.errorMessage = "再识别一次也没读出文字，换一张更清晰的图试试"
                return
            }
            withAnimation(.snappy) {
                model.photoCount = texts.count
                model.perImageTexts = texts
                model.captured = texts.joined(separator: "\n")
                model.rebuildDrafts()
            }
            startAIExtraction(pairs: pairs)
        }
    }

    /// 多图批量识别（2026-09-23）。
    ///
    /// 逐张串行 OCR 后**拼成一段文本**，再整体走一次 `parseAll` —— 而不是
    /// 每张图各自解析、各自弹一次确认页：用户一次圈了 5 张图，应该看到
    /// 一张合并后的确认清单；逐张确认就是 5 次交互，比逐张选图还累。
    ///
    /// 串行而非并发：Vision 是 CPU 密集的同步调用，同时跑多张只会互相抢核，
    /// 总耗时基本不变，峰值内存却按张数翻倍（一张截图解码后可达数十 MB）。
    private func recognize(_ items: [PhotosPickerItem]) {
        model.isRecognizing = true
        model.errorMessage = nil
        model.lastImages = []

        Task { @MainActor in
            defer {
                model.isRecognizing = false
                model.pickedItems = []
            }

            var texts: [String] = []
            var images: [UIImage] = []
            var pairs: [(UIImage, String)] = []
            for item in items {
                guard let data = try? await item.loadTransferable(type: Data.self),
                      let image = UIImage(data: data) else { continue }

                // OCR 是 CPU 密集的同步调用，放到后台（UIImage 本身即 Sendable）
                let text = await Task.detached(priority: .userInitiated) {
                    PickupOCR.recognize(image)
                }.value

                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    texts.append(trimmed)
                    pairs.append((image, trimmed))
                }
                images.append(image)   // 留给「重新识别」
            }

            guard !texts.isEmpty else {
                model.errorMessage = items.count > 1
                    ? "这 \(items.count) 张图里都没读出文字，换更清晰的试试"
                    : "这张图里没读出文字，换一张更清晰的试试"
                return
            }

            let merged = texts.joined(separator: "\n")
            withAnimation(.snappy) {
                model.lastImages = images
                model.photoCount = texts.count
                model.perImageTexts = texts      // 逐图解析的依据
                model.captured = merged          // 展示 / 手改用这一份
                model.rebuildDrafts()
            }
            startAIExtraction(pairs: pairs)
        }
    }

    /// 先让系统 OCRTool + Foundation Models 从图片抽字段；不可用或没抽出有效码时，
    /// 再用现有的 Vision OCR 文本让文本模型补全。整个过程不阻塞确认页，结果只填空不覆盖。
    private func startAIExtraction(pairs: [(UIImage, String)]) {
        aiTask?.cancel()
        guard !pairs.isEmpty, AISettings.isEnabled else {
            model.aiTaskToken = nil
            model.isAIWorking = false
            return
        }
        let token = UUID()
        let snapshot = model.captured
        model.aiTaskToken = token
        model.isAIWorking = true

        aiTask = Task { @MainActor in
            defer {
                if model.aiTaskToken == token { model.isAIWorking = false }
            }
            guard #available(iOS 26.0, *) else { return }
            var collected: [AIPickupFields] = []
            for pair in pairs {
                if Task.isCancelled { return }
                var found: [AIPickupFields] = []
                if #available(iOS 27.0, *) {
                    if let batch = await PickupAI.extractFields(from: pair.0) {
                        found = batch
                    }
                }
                if found.allSatisfy({ PickupAI.normalizedCode($0.code) == nil }) {
                    let localText = pair.1.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !localText.isEmpty,
                       let textFields = await PickupAI.extract(from: localText,
                                                                timeout: .seconds(12)) {
                        found = [textFields]
                    }
                }
                if Task.isCancelled { return }
                collected.append(contentsOf: found)
            }
            guard !Task.isCancelled,
                  model.aiTaskToken == token,
                  model.captured == snapshot,
                  !model.textDirty else { return }
            if !collected.isEmpty {
                withAnimation(.snappy) {
                    model.mergeAIExtraction(collected, sourceText: snapshot ?? "")
                }
            }
        }
    }

    private func finish(with outcome: IngestOutcome) {
        onAdded(outcome)

        // 文案统一取 `outcome.dialog` —— App 内所有入口（粘贴 / 拍照 / 相册）
        // 共用同一口径，不会出现"这个入口说 3 条、那个入口说 5 条"这种两套说法。
        withAnimation(.snappy) { model.addedMessage = outcome.dialog }

        Task { @MainActor in
            // 0.9s：浮层弹入 + 停留 + 关闭，再久就挡路（2026-11-24 开发者：添加完回待取页）
            try? await Task.sleep(nanoseconds: 900_000_000)
            onClose()
        }
    }

    private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

// MARK: - 可编辑识别结果卡

/// 与 `ParsePreviewCard` 的分工：这张**每个字段都能当场改**。
///
/// 为什么必须可编辑（2026-09-23）：OCR 认错一个字符（`8`↔`B`、`0`↔`O`、
/// `l`↔`1`）在取件现场是致命的 —— 报一个错码比没识别更糟，用户白跑一趟。
/// 而原版确认页只能看，发现错了唯一出路是整张重拍，多数人会直接放弃这条路。
///
/// 与 `AddPickupSheet` 里那张只读卡的区别：那边是「手动输入后确认」，字是
/// 用户自己打的，不需要再改；这边是「机器识别后确认」，出错概率高，必须给
/// 一条修的路。
///
/// 三个几何约定（2026-11-24 重排）：取件码顶在卡头、紧贴品牌图标，字号最大
/// （最常改的就是它）；短信平台与快递公司都是短值，并排一行；取件地址独占一行。
/// 所有字段统一「11pt 自适应标签 + 淡色填充输入框」，与二级设置页的输入行同一种手感。
struct EditableParseCard: View {
    @Binding var draft: ScanDraft
    /// 多条时卡头给一个勾选：一张图认出三条，用户可以只要其中一条。
    var showsSelection: Bool = false
    @Environment(\.colorScheme) private var colorScheme

    @ViewBuilder
    var body: some View {
        Group {
            if let info = returnInfo {
                returnEditableCard(info)
            } else {
                standardCard
            }
        }
        // 卡宽必须钉死：List 行虽然给了宽度，卡内 TextField 带 fixedSize
        // 仍可能按内容撑开，把整行推偏。
        .frame(width: UIScreen.main.bounds.width - AppTheme.hInset * 2, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        // 没勾选的卡整体压暗，但**仍然可编辑** —— 用户可以先改对了再勾回来
        .opacity(showsSelection && !draft.isSelected ? 0.45 : 1)
    }

    private var standardCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            DashedDivider()
                .padding(.vertical, 11)

            // 短信平台与快递公司都是短值，并排一行省下来的高度留给卡片间距。
            // 两个值都可能识别不到 —— 留空就行，**不写占位符**：
            // 灰色「取件点 / 承运方」看着像已经填了什么，反而要用户自己去清。
            HStack(spacing: 8) {
                compactRow(label: "快递驿站", text: $draft.station)
                compactRow(label: "快递公司", text: $draft.courier)
            }
            .padding(.bottom, 6)

            compactRow(label: "取件地址", text: $draft.address)
        }
        .padding(15)
        .cardSurface(tint: tint)
    }

    // MARK: 退货取件确认卡

    /// 与列表里的退货卡同一判断口径；从浓缩后的原文推商品、上门时间、
    /// 平台与承运方。普通取件返回 nil，完全走原卡片。
    private var returnInfo: ReturnPickupInfo? {
        guard draft.kind == .code || draft.kind == .special else { return nil }
        return ReturnPickupParser.info(rawMessage: draft.rawText,
                                       company: draft.company,
                                       courier: draft.courier.isEmpty ? nil : draft.courier,
                                       code: draft.value)
    }

    private var returnPrimaryInk: Color {
        colorScheme == .dark ? Color.white.opacity(0.92) : Color(hex: 0x302E56)
    }

    private var returnSecondaryInk: Color {
        colorScheme == .dark ? Color.white.opacity(0.60) : Color(hex: 0x6B6785)
    }

    private var returnStatusInk: Color {
        colorScheme == .dark ? Color(hex: 0xC5C1FF) : Color(hex: 0x4F4AA5)
    }

    private func returnEditableCard(_ info: ReturnPickupInfo) -> some View {
        HStack(spacing: 0) {
            returnMainColumn(info)
            returnTicketColumn
        }
        .frame(maxWidth: .infinity)
        .frame(height: 122)
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous))
        .settingsCard(tint: ReturnPickupCardStyle.cardTint)
    }

    private func returnMainColumn(_ info: ReturnPickupInfo) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if info.goodsSummary == nil { Spacer(minLength: 0) }

            returnTopRow(info)

            if let goods = info.goodsSummary {
                Text("商品：" + goods)
                    .font(.system(size: 10))
                    .foregroundStyle(colorScheme == .dark
                                     ? Color.white.opacity(0.82)
                                     : Color(hex: 0x5D5B7B))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
            }

            Spacer(minLength: 0)

            returnBottomRow(info)

            if info.goodsSummary == nil { Spacer(minLength: 0) }
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func editablePlatform(_ info: ReturnPickupInfo) -> String {
        let own = draft.company.trimmingCharacters(in: .whitespacesAndNewlines)
        return own.isEmpty ? (info.platform ?? "退货取件") : own
    }

    private func platformBinding(_ info: ReturnPickupInfo) -> Binding<String> {
        Binding(
            get: { editablePlatform(info) },
            set: { draft.company = $0 }
        )
    }

    private func editableCourier(_ info: ReturnPickupInfo) -> String {
        let own = draft.courier.trimmingCharacters(in: .whitespacesAndNewlines)
        return own.isEmpty ? (info.courierText ?? "") : own
    }

    private func courierBinding(_ info: ReturnPickupInfo) -> Binding<String> {
        Binding(
            get: { editableCourier(info) },
            set: { draft.courier = $0 }
        )
    }

    private func returnTopRow(_ info: ReturnPickupInfo) -> some View {
        HStack(spacing: 6) {
            CourierLogo(company: editablePlatform(info), size: 18, showsShadow: false)

            TextField("平台", text: platformBinding(info))
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(returnPrimaryInk)
                .tint(returnPrimaryInk)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 5))

            Spacer(minLength: 4)

            Text("退货取件")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(returnStatusInk)
                .lineLimit(1)
                .padding(.horizontal, 7)
                .frame(height: 18)
                .background(Color(hex: 0x6F66D8).opacity(0.10), in: Capsule())
                .fixedSize()
        }
        .frame(height: 20)
    }

    private func returnCourierField(_ info: ReturnPickupInfo) -> some View {
        HStack(spacing: 3) {
            TextField("承运", text: courierBinding(info))
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(returnSecondaryInk)
                .tint(returnSecondaryInk)
                .autocorrectionDisabled()
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 4))

            if !editableCourier(info).isEmpty {
                Text("上门")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(returnSecondaryInk)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }

    private func returnBottomRow(_ info: ReturnPickupInfo) -> some View {
        VStack(spacing: 0) {
            DashedDivider()
                .padding(.trailing, 2)

            HStack(alignment: .center, spacing: 5) {
                VStack(alignment: .leading, spacing: 1) {
                    if info.dateText != nil || info.timeText != nil {
                        if let date = info.dateText {
                            Text(date)
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(returnSecondaryInk)
                                .lineLimit(1)
                        }
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            if let time = info.timeText {
                                Text(time)
                                    .font(.system(size: time.count > 11 ? 13.5 : 15, weight: .bold))
                                    .foregroundStyle(returnPrimaryInk)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.72)
                            }
                            returnCourierField(info)
                        }
                    } else {
                        Text("快递员上门时出示取件码")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(returnSecondaryInk)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        returnCourierField(info)
                    }
                }

                Spacer(minLength: 2)

                if showsSelection {
                    Button {
                        withAnimation(.snappy(duration: 0.15)) { draft.isSelected.toggle() }
                    } label: {
                        Image(systemName: draft.isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 22))
                            .foregroundStyle(draft.isSelected ? AppTheme.accent : Color(.tertiaryLabel))
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(draft.isSelected ? "取消选择这一条" : "选择这一条")
                }
            }
            .padding(.top, 5)
        }
    }

    private var returnTicketColumn: some View {
        let code = draft.value
        let fontSize = code.isEmpty ? 20 : ReturnPickupCardStyle.codeFontSize(for: code)
        return VStack(spacing: 0) {
            Text("取件码")
                .font(.system(size: 8.5, weight: .semibold))
                .tracking(0.4)
                .foregroundStyle(ReturnPickupCardStyle.ticketInk.opacity(0.72))

            TextField("取件码", text: $draft.value)
                .font(.system(size: fontSize, weight: .bold, design: .rounded))
                .monospaced()
                .multilineTextAlignment(.center)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .foregroundStyle(ReturnPickupCardStyle.ticketInk)
                .tint(ReturnPickupCardStyle.ticketInk)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.characters)
                .padding(.top, 4)
                .padding(.horizontal, 3)
                .frame(maxWidth: .infinity)

            Text("出示核验")
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(ReturnPickupCardStyle.ticketInk.opacity(0.68))
                .padding(.top, 5)
        }
        .frame(width: ReturnPickupCardStyle.ticketWidth(for: code))
        .frame(maxHeight: .infinity)
        .background(
            LinearGradient(colors: [ReturnPickupCardStyle.ticketTop, ReturnPickupCardStyle.ticketBottom],
                           startPoint: .topLeading,
                           endPoint: .bottomTrailing)
        )
        .overlay(alignment: .leading) {
            VerticalDashedRule()
                .stroke(ReturnPickupCardStyle.ticketRule,
                        style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        }
    }

    /// 卡面命名 —— **与待取 / 已取 / 详情 / 分享卡完全同口径**。
    ///
    /// 🔴 2026-11-24 老大发现："明明识别出圆通速递，图标却是妈妈驿站。"
    ///    原因是这里直接拿 `draft.company`（短信平台）取图标，绕过了 `PickupNaming`
    ///    的优先级。结果是**确认页显示妈妈驿站、录入后列表里变圆通速递**，同一个件两个图标。
    ///    优先级由 `PickupNaming` 统一决定：快递公司 → 短信平台 → 驿站。
    ///    快递公司先归一到标准名（"圆通快递" → "圆通速递"），与落库口径一致。
    private var naming: PickupNaming {
        PickupNaming(courier: draft.courier.isEmpty
                     ? nil
                     : CourierBrand.canonicalName(for: draft.courier),
                     platform: draft.company,
                     station: draft.station.isEmpty ? nil : draft.station)
    }

    /// 卡片配色 = **图标主题色**，与图标同源（第一段是快递公司就用快递公司的颜色）
    private var tint: Color { CourierBrand.color(for: naming.iconSource) }

    /// 取件码输入框。字号由 ViewThatFits 决定，三档都能完整显示时取最大档。
    private func codeField(size: CGFloat) -> some View {
        TextField("取件码", text: $draft.value)
            .font(.system(size: size, weight: .bold, design: .rounded))
            .monospaced()
            .foregroundStyle(tint)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.characters)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 7))
    }

    private var header: some View {
        HStack(spacing: 10) {
            // 任一字段一改，图标跟着换 —— 这是"我改对了"最直接的反馈
            PickupIcon(naming: naming, size: 26)

            // 取件码顶到图标右侧（2026-11-24 开发者：原来压在下半区，
            // 卡头只剩一个图标和序号，读起来没有主次）。序号已去掉 ——
            // 三条并列时数字帮不上忙，反而挤占行宽。
            // 🔴 2026-11-27 开发者截图：`47-6-063Z` 末尾的 Z 被裁掉了。
            //    TextField 带 `.fixedSize(horizontal: true)`，宽度永远等于内容宽度，
            //    码一长（比如 47-6-063Z、YT8861990771306）就会被右边的勾挤出去。
            //    改成字号自适应：先试 22pt，放不下依次降到 19、16。
            codeField(size: 22)

            Spacer(minLength: 8)

            // 勾选挪到右上角（2026-11-24 开发者）。原来的删除按钮撤掉：
            // 「不勾选就等于不录入」，删掉一条和取消勾选是同一件事，两个入口没必要。
            if showsSelection {
                Button {
                    withAnimation(.snappy(duration: 0.15)) { draft.isSelected.toggle() }
                } label: {
                    Image(systemName: draft.isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22))
                        .foregroundStyle(draft.isSelected ? AppTheme.accent : Color(.tertiaryLabel))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(draft.isSelected ? "取消选择这一条" : "选择这一条")
            }
        }
    }

    /// 一行「标签 + 输入框」。标签用 11pt 自适应宽度 ——
    /// 固定宽度在并排时会把两个输入框挤到只剩几十点。
    private func compactRow(label: String, text: Binding<String>) -> some View {
        HStack(spacing: 8) {
            Text(label.L)
                .font(.system(size: 11))
                // 11pt 再用 tertiary 在浅色卡上几乎看不清，抬到 secondary
                .foregroundStyle(.secondary)
                .fixedSize()

            TextField("", text: text)
                .font(.system(size: 14))
                .autocorrectionDisabled()
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 8))
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - 中文 OCR

enum PickupOCR {
    /// 对一张图片做文字识别，按视觉上的「从上到下」顺序拼成多行文本。
    ///
    /// 同步实现（调用方负责放到后台线程）：`perform` 的同步版本返回后
    /// `request.results` 即已就绪，比走 completion handler + continuation
    /// 少一层并发状态，也不会出现「perform 抛错导致 continuation 永不 resume」。
    static func recognize(_ image: UIImage) -> String {
        // 🔴 2026-11-27 真机定论（同一张 883×1920 截图）：
        //    VNImageRequestHandler(cgImage: 原图)  → 5 行
        //    VNImageRequestHandler(ciImage: CIImage(cgImage: 裁切图)) → 7 行
        //    VNImageRequestHandler(ciImage: CIImage(image: UIImage))   → 49 行 ✅
        //    只有从 UIImage 直接构造 CIImage 才走原始 JPEG 解码路径；
        //    从已解码的 CGImage 再包一层，画质已经损失，Vision 认不出来。
        //    所以整条链路以 CIImage(image:) 为唯一入口。
        guard let base = CIImage(image: image) else { return "" }
        // 不做任何 translate / crop —— 自检证实一旦动过 CIImage，Vision 就认不出内容。
        let width = base.extent.width
        let height = base.extent.height

        // 🔴 2026-11-27 真机问题：整屏长截图（1500×3282 这种）一次性识别，
        //    Vision 只返回顶部几行，中部「取件码（B-8216）」整段丢失 ——
        //    文字密度高的长图会漏识别。改成竖向切块，逐块识别再拼。
        // 🔴 2026-11-27 实测（同一张多消息截图，16 个取件码）：
        //    原图 883px 宽 → 1:2 认得 14 个，1:1 只 13 个（块切太碎，句子上文断了）
        //    压缩图 281px 宽 → 1:2 只 8 个，1:1 能到 11 个（小字更需要放大逐块处理）
        //    所以按图片宽度分：清晰的原始截图用 1:2，被压过的小图用 1:1。
        // 🔴 2026-11-27 真机报：长截图只出顶部几条，中下部整段丢失。
        //    根因是「整块太高」—— Vision 对单个超高块同样只返回顶部几行，
        //    切了块也没用。所以除了按宽度定比例，再压一个绝对上限 1200px：
        //    任何图都不会切出超过 1200 高的块。
        // 🔴 2026-11-27 三张真实截图实测（18 个取件码），块高上限对比：
        //    1600px → 13/18    1200px → 13/18    900px → 14/18 ✅    700px → 12/18
        //    900 是拐点：再高 Vision 漏中下部，再低句子被切得太碎。
        //    并且强制至少 2 块 —— 真机上出现过「整图一次识别只回顶部 6 行」的情况。
        let ratio: CGFloat = width >= 600 ? 1.2 : 1.0
        let chunkHeight = min(width * ratio, 900)
        let chunks = max(2, Int(ceil(height / chunkHeight)))

        // 🔴 2026-11-27 真机定论：`VNImageRequestHandler(cgImage:)` 对这张 JPEG 解出的
        //    CGImage 只认 5 行，同一张图换 `ciImage` 能认 49 行 —— iOS 上 CGImage 的
        //    解码路径对 JPEG 源有问题（macOS 上没这个现象，所以命令行测不出来）。
        //    整条链路统一走 CIImage：裁切用 `cropped(to:)`，识别用 `ciImage:` handler。
        // 🔴 2026-11-27 第二轮实测（同一张图，OHR 行数）：
        //    自检里「CIImage(image:) 整图 + ciImage handler」→ 49 行 ✅
        //    「CIImage(image:) → cropped(to:) → ciImage handler」→ 7 行 ❌
        //    只要经过 cropping，不管用 CGImage 还是 CIImage，Vision 都认不出内容。
        //    所以不再分块：整图交给 Vision，它对这张 883×1920 的图能完整认出 49 行。
        //    分块方案保留在下面注释里，等找到能正常工作的裁切方式再启用。
        _ = chunkHeight
        _ = chunks
        return recognizeSingle(base)
    }

    static func recognizeSingle(_ image: CIImage) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        // 取件码是数字串，语言纠正会把它「纠」成看似合理的词，必须关闭
        request.usesLanguageCorrection = false

        let handler = VNImageRequestHandler(ciImage: image, options: [:])
        try? handler.perform([request])

        guard let observations = request.results else { return "" }

        let lines = observations
            // Vision 坐标系原点在左下角，midY 越大越靠上
            .sorted { $0.boundingBox.midY > $1.boundingBox.midY }
            .compactMap { $0.topCandidates(1).first?.string }

        // 🔴 2026-11-27：视觉换行 ≠ 语义换行。截图里一句地址会被折成
        //    「…已存放至家佳福超市代收」+「点，请凭取件码…」两行，
        //    直接按行拼会把地址切断、锚点也认错。这里把「行尾没有句读」的行接上。
        var merged: [String] = []
        let terminators = Set("，。；：！？、,.;:!?）)」")
        // 🔴 2026-11-27 真机定论：没有长度上限时，整屏 49 行会被合并成 5 行 ——
        //    短信正文几乎每行都不以句读结尾，一路串下去就把十几条消息粘成一条。
        //    加 120 字上限：一句被视觉折成两行能接上，跨消息不会粘连。
        let maxLineLength = 120
        for line in lines {
            // 以「【」开头的是新短信的品牌行，绝不能当上一行的续写
            if let last = merged.last, let tail = last.last,
               !terminators.contains(tail),
               !line.hasPrefix("【"),
               last.count + line.count <= maxLineLength {
                merged[merged.count - 1] = last + line
            } else {
                merged.append(line)
            }
        }
        return merged.joined(separator: "\n")
    }
}
