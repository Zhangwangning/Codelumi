import Foundation
import NaturalLanguage

// MARK: ============================================================================
// 解析引擎：把 iOS 快捷指令「快递取件码」V7.3.0 的六套正则与优先级链移植进 App。
//
// 关键前提：App 与快捷指令的「匹配文本」动作同用 ICU（NSRegularExpression），
// 因此公式可逐字移植，行为一致——包括 lookbehind 必须定长、`\w`/`\d`/`\s`
// 的字符类语义（ICU 下 `\w` 含 CJK）。
//
// 本文件只依赖 Foundation，可独立编译做 51 条语料回归（见 tools/parser-regression）。
// ============================================================================

/// 一次解析的结果
///
/// 🔴 **字段口径（2026-09-23 开发者定）**：`company` = **平台**（【】里的品牌），
/// `courier` = **快递公司**（承运方，正文里找）——「【拼多多】您的圆通快递…」
/// 平台是拼多多、快递公司是圆通快递，两者必须分开，不能混成一个字段。
/// `waybill` / `tail` 是**次要凭证**：主凭证（`kind` + `value`）按优先级链只取一个，
/// 短信里同时出现的运单号 / 尾号落在其次要字段里，**没有就留空串**。
struct PickupParseResult: Equatable {
    var kind: PickupKind
    var value: String
    var company: String
    var address: String
    var rawText: String
    /// 快递公司（承运方）。判别不出时为空串。
    var courier: String = ""
    /// 快递驿站（快宝驿站 / 韵达快递超市…）。图片截图里和取件地址分开存储；
    /// 短信通道仍可为空，由 `PickupRecord.station` 从原文词表派生。
    var station: String = ""
    /// 运单号（主凭证是运单号时与 `value` 相同，否则为短信里另带的运单号）。
    var waybill: String = ""
    /// 尾号（主凭证是尾号时与 `value` 相同，否则为短信里另带的尾号）。
    var tail: String = ""
    /// 货架号（2026-10-14 参照「码上取」补的字段：菜鸟驿站等场景下，
    /// 货架号比取件码更能直接定位包裹 —— 「3号货架」「货架号：3-12」）。
    var shelf: String = ""
    /// 快递柜格口（2026-10-27 从快捷指令 V8.0.2 的「快递柜」公式移植）。
    ///
    /// 与 `shelf` 是**两种不同的东西**，不能合并：
    ///   · `shelf` = 驿站里的货架（「货架3-12」「3号货架」），人进去自己找；
    ///   · `locker` = 智能柜的格口（「2号柜」「12-34格口」「柜A12」），机器弹门。
    /// 到柜前必须先知道是几号柜，这条信息在小组件里紧跟取件码显示。
    var locker: String = ""
}

// MARK: ============================================================================
// （行程字段 TravelFields 已随出行功能下线一并移除 —— Codelumi回归快递单一主业。）
// ============================================================================


// MARK: - 地址兜底（NaturalLanguage）

/// 公式没抓到地址时，用**系统分词 + 地名标注**补一段。
///
/// 取舍：
///   · 只在 `address.isEmpty` 时调用，不动已命中的结果 —— 保证语料回归不回退；
///   · 取「第一个地名锚点」向右扩展到句读 / 取件码关键字之前，长度 ≥4 才采用；
///   · 纯本地运算（NaturalLanguage 不上传、不联网）。
func naturalLanguageAddress(from text: String) -> String? {
    let tagger = NLTagger(tagSchemes: [.nameType])
    tagger.string = text
    tagger.setLanguage(.simplifiedChinese, range: text.startIndex..<text.endIndex)

    var anchor: Range<String.Index>?
    tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word,
                         scheme: .nameType,
                         options: [.omitWhitespace, .omitPunctuation, .joinNames]) { tag, range in
        if tag == .placeName, anchor == nil {
            anchor = range
            return false
        }
        return true
    }
    guard let start = anchor?.lowerBound else { return nil }

    let stops = CharacterSet(charactersIn: "，。；！,;\n")
    var end = anchor!.upperBound
    while end < text.endIndex {
        let rest = text[end...]
        if text[end].unicodeScalars.contains(where: { stops.contains($0) }) { break }
        if rest.hasPrefix("取件码") || rest.hasPrefix("取货码") || rest.hasPrefix("请") { break }
        end = text.index(after: end)
    }
    let candidate = String(text[start..<end]).trimmingCharacters(in: .whitespaces)
    guard candidate.count >= 4, candidate.count <= 40 else { return nil }
    return candidate
}

/// 按**门牌形态**兜地址（2026-11-24）。
///
/// 为什么需要：OCR 掉字会把「…已到依山郡11栋1单元103号」读成
/// 「…圆通速递山郡 11 栋 1 单元 103 号包裹，已」—— 引导词「已到」没了，
/// `matchedAddressPattern` 抓不到；而 `naturalLanguageAddress` 靠 NLTagger 猜地名起点，
/// 实测会给出「速递山郡 11 栋 1 单元 103 号包裹」（把快递公司名和句尾也吃进来）。
///
/// 改成**先定位门牌骨架**（「11 栋」「3 号楼」），再左右各扫一段：
/// 向左收到第一个停用字（到 / 在 / 递 / 裹 …）为止，向右收全「单元 / 室 / 号」。
/// 只在主公式没抓到地址时调用，不会覆盖已命中的结果。
func addressByShape(from text: String) -> String? {
    guard let skeleton = try? NSRegularExpression(pattern: #"\d+\s*(?:号楼|号院|栋|幢)"#),
          let match = skeleton.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
          let matchRange = Range(match.range, in: text) else { return nil }

    // 向左：跳过空格继续找，遇到这些字说明已经越过地址边界
    let leadStops: Set<Character> = ["到", "在", "于", "至", "往", "由", "有", "的",
                                     "递", "裹", "送", "，", "。", "、", "；", "：",
                                     ",", ";", "！", "!", "\n"]
    var start = matchRange.lowerBound
    var steps = 0
    while start > text.startIndex, steps < 18 {
        let prev = text.index(before: start)
        if leadStops.contains(text[prev]) { break }
        start = prev
        steps += 1
    }

    // 向右：收「单元 / 室 / 号」，遇到句尾或下一句的动词就停
    let tailStops = ["包裹", "快递", "速递", "运单", "取件", "取货", "签收", "派送", "请", "有疑问"]
    var end = matchRange.upperBound
    while end < text.endIndex {
        let rest = text[end...]
        if tailStops.contains(where: { rest.hasPrefix($0) }) { break }
        if "，。；,;！!\n".contains(text[end]) { break }
        end = text.index(after: end)
    }

    let candidate = String(text[start..<end]).trimmingCharacters(in: .whitespaces)
    guard candidate.count >= 4, candidate.count <= 40 else { return nil }
    // 必须真的带门牌骨架，别把「1 单元」这种残片当地址
    guard candidate.range(of: #"\d+"#, options: .regularExpression) != nil else { return nil }
    return candidate
}

enum PickupParser {

    // MARK: - 正则真值（V7.3.0 本体实测，逐字移植）

    /// 关键词：V7.3.0 中作为**闸门**使用（凭证全空或关键词为空即拒绝写入）
    ///
    /// 🔴 2026-11-17：`京东` 补 `(?!卡)` —— 「京东卡」是营销奖品，不是承运方。
    ///    华为云那条推广短信就是靠「京东卡」混过这道闸门的。`京东快递` 不受影响。
    static let keywordPattern =
        #"快递|快件|速递|取件|取货|提货|包裹|近邻宝|兔喜生活|丰巢|顺丰|圆通|申通|中通|韵达|邮政|百世|德邦|京东(?!卡)|优速|速运|极兔|菜鸟|鸟箱|驿站"#

    /// 取件码（V7.3.0 本体值；`[:："\s]*` 在 lookbehind 之后属匹配内容，
    /// 故结果可能带前导 `"` / `：` —— App 侧统一 trimLeadingSeparators 清理）
    static let codePattern =
        #"(?<=盒|用|暂存码?|凭「?|"|“|”|快递码|“|”|快递码|(提|取)货?件?(验证)?码?「?为?|(提|取)货?件?(验证)?码?"|(提|取)货?件?(验证)?码?:|(提|取)货?件?(验证)?码?：|(提|取)货?件?(验证)?码?为"?|(提|取)货?件?(验证)?码?为:|(提|取)货?件?(验证)?码?为：|(提|取)货?件?(验证)?码?(为|是)?[:：]?[「"“（(【〔]|、|，|,[A-Z]?)\s*(?:\d+号柜)?\s*(?!(\+?86)?1[3-9]\d{9})((\[A-Z]\d{6,})|((\d+(-|—))+\d+[A-Za-z]?)|(\d+-[A-Za-z]\d{2,})|(\d?\+?[A-Za-z]+?(-?\d+)+)|(\d+[A-Za-z]\d+)|\d{5,})|(?<=包裹)(\d{4,8})(?!\d)|(?<=(提|取)货?件?(验证)?码?(为|是)?[:：]?)\s*(\d{4})(?!\d)|(?<=凭)\s*(\d{3,8})(?=\s*(?:取件|到店|领取|自提))|(?<=编号)\s*(\d{3,8})(?=\s*(?:[\u4E00-\u9FA5]{0,6}快递|到|请))"#

    /// 明确带「取件码 / 取货码 / 提货码」标签的取件码。
    /// 必须排在通用 `codePattern` 前面：通用公式的「逗号后字母+数字」分支会把
    /// 「…通过，EMS12345678901将于…上门，取件码9471」里的快递员电话当成取件码。
    static let explicitCodePattern =
        #"(?:取件码|取货码|提货码|取件号)\s*(?:为|是)?\s*[:：]?\s*[「“"（(【〔]?\s*(?:\d+号柜)?\s*([A-Za-z0-9][A-Za-z0-9\-－]{1,20})"#

    /// 运单号（V7.3.0 已补「快件」分支）
    static let waybillPattern =
        #"((?<=(包裹|(快|速)(递|件)】?|邮件))[A-Z]{0,3}\d{11,})|(?<=(快递|件|运单)尾号为?)\s*[:：”"\s]*\s*(?!(\+?86)?1[3-9]\d{9})(((\d+-)+\d+)|(\d?\+?[A-Za-z]+?(-?\d+)+)|(\d+[A-Za-z]\d+)|\d{4,})"#

    /// 尾号（V7.3.0 本体排除词 + 完整版补的 `储蓄`）
    static let tailPattern =
        #"(?<=尾号为?)\s*[:：”"\s]*\s*(?!(\+?86)?1[3-9]\d{9})(((\d+-)+\d+)|(\d?\+?[A-Za-z]+?(-?\d+)+)|(\d+[A-Za-z]\d+)|\d{4,})(?!\d)(?!.*(?:支付|快捷|(信用|银行)卡|扣款|储蓄|消费|交易|转账|转入|转出|汇出|入账|人民币))"#

    /// 「按需派送运单9005」这类**没有取件码**的派送短信（2026-11-12 内测反馈）：
    /// 4–7 位当运单尾号处理，8 位以上当运单号处理，否则整条短信会被直接拒掉。
    static let deliveryNoPattern =
        #"(?<=运单)\s*[:：]?\s*([A-Za-z0-9]{4,})"#

    /// 带「运单号 / 快递单号」标签的通用形式（短信、通知、OCR 都可能出现）。
    private static let waybillExplicitRegex: NSRegularExpression? =
        try? NSRegularExpression(pattern: #"(?:运单号|快递单号|运单编号)\s*[:：]?\s*([A-Za-z0-9]{8,24})"#)

    /// 快递详情页里「申通快递：777...」「极兔速递 JT...」「邮政快递包裹 984...」
    /// 这类公司名紧跟单号的形式。只允许标签与单号之间出现空白或冒号，
    /// 避免把「快递员电话 138...」误当成运单号。
    private static let waybillCarrierRegex: NSRegularExpression? =
        try? NSRegularExpression(pattern: #"(?:申通|圆通|中通|韵达|极兔|极免|顺丰|邮政|德邦|京东|百世|天天|优速|菜鸟|丰网|跨越|安能)(?:快递包裹|电商标快|快递|速递|速运|快运|物流)?\s*(?:运单号|快递单号|单号)?\s*[:：]?\s*([A-Za-z0-9]{8,24})"#)

    static func isValidWaybill(_ value: String) -> Bool {
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count >= 8, cleaned.count <= 24 else { return false }
        let digits = cleaned.unicodeScalars.filter { (48...57).contains($0.value) }.count
        guard digits >= 8 else { return false }
        // 11 位手机号即使紧跟在「快递员电话」后面，也不是运单号。
        if cleaned.count == 11, cleaned.allSatisfy({ $0.isNumber }), cleaned.hasPrefix("1") {
            return false
        }
        return true
    }

    private static func firstWaybillMatch(_ regex: NSRegularExpression?, in text: String) -> String? {
        guard let regex else { return nil }
        let ns = text as NSString
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            guard match.numberOfRanges > 1,
                  let range = Range(match.range(at: 1), in: text) else { continue }
            let candidate = String(text[range])
            if isValidWaybill(candidate) { return candidate }
        }
        return nil
    }

    /// 从短信、通知或 OCR 文本提取运单号；找不到返回空串，绝不猜订单号或手机号。
    static func extractWaybill(from text: String) -> String {
        guard !text.isEmpty else { return "" }
        if let explicit = firstWaybillMatch(waybillExplicitRegex, in: text), !explicit.isEmpty {
            return explicit
        }
        return firstWaybillMatch(waybillCarrierRegex, in: text) ?? ""
    }

    /// 给一条取件码找对应运单号：优先复用 OCR 条目切片，避免多码截图串号。
    static func waybill(in text: String, forCode code: String) -> String {
        let wanted = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty else { return extractWaybill(from: text) }
        let entries = ocrPickupEntries(in: text)
        if let match = entries.first(where: { $0.value == wanted }), !match.waybill.isEmpty {
            return match.waybill
        }
        return extractWaybill(from: text)
    }

    /// 特殊格式取件码（保持原样；匹配后把 `、`/`,` 归一为 `-`）
    static let specialPattern =
        #"(?<=快递码)(\d+?(,|、)){2}\d+?(?=，)"#

    /// 独立「地址:」字段（优先级高于主地址公式）
    static let standaloneAddressPattern =
        // 🔴 2026-11-05：原来把「兔喜生活/菜鸟驿站…」这些品牌名当成终点，
        //    导致「地址:甘州院子南门馨月湖南门兔喜生活」被截成「…馨月湖南门」。
        //    开发者人工标注里 13 条都属于这种截断 —— 品牌名本身是地址的一部分，不该当边界。
        //
        // 🔴 2026-11-24 加行尾：快递详情页的「收货地址：甘肃省…甘州院子」后面没有句号，
        //    也没有逗号，原 lookahead 只有 `。|,|$`，而 `$` 在未开 anchorsMatchLines 时
        //    只认整个字符串末尾 —— 于是整条地址一个都没命中（实测地址栏为空）。
        //    同时把「\n」加进字符类的排除项，避免跨行吞掉下面的按钮文字。
        #"(?<=地址[:：])\s*([^。，,\n]+?)\s*(?=。|,|\n|$)"#

    /// 匹配取件地址（V7.2.1 合并单条 v3 + 2026-09-19 宽容 lookahead）
    static let matchedAddressPattern =
        // 🔴 2026-11-11 内测反馈：申通「您…包裹已存放先锋翡翠湾44号楼一单元一楼商铺，
//    取件码1-4-9857」抓不到地址 —— 原来的引导词只有「在/放在/暂存」，没有「已存放」。
//    这一批补「已存放(于/在)、已投放到、已存至、投放到」等常见写法；只加引导词，
//    字符类与后瞻不动，避免影响已通过的语料回归。
        //
        // 🔴 2026-12-11 老大实测「【中通快递】您的包裹已送达成都市高新区天府三街兔喜超市，
        //    取件码为8-3-2046，请凭取件码尽快前往领取。」→ 地址解析成「领」：
        //    ① 引导词里没有「送达」，真正的地址一句都没被看见；
        //    ② 句尾「前往领取」的「前往」命中了引导词，把「领取」当成地址捞了出来。
        //    修法：lookbehind 补「送达」；「前往」后面紧跟「领取」时不再当引导词。
        //    字符类与后瞻一律不动，避免动到已通过的语料回归。
#"(?<=暂存)\S+\s?\d+?(?=，暂存码)|他人签收|(?<=至|前往(?!领取)|由|已?放?(?<!正)在|已?存放(?:于|在|至)?|已?投放(?:于|到|至)?|已?存(?:至|到)|暂存到|到达「|到「|到达|送达|到(?!达|店[扫自取领寄]))\s*([^\s到「，凭在码预]+?(?:站点)?)\s*(?=\s*(?:[（(]请前往|代签|滞留|请凭|免费|领?取件?|暂存码|取件码|取货码|码|签收|[，,。]|领取|自提|详询|有疑问|$))"#

    /// 快递公司名：优先 `【】` 内的品牌名
    static let companyBracketPattern = #"(?<=【)[^】]{1,20}(?=】)"#

    /// 括号里其实是一段**地址**时不算品牌名。
    ///
    /// 🔴 2026-11-24：快递详情页有「您的快件已取走【张掖市甘州区甘州院子南门兔喜生活】」，
    ///    这是强调取件地点，不是短信平台；原公式直接把它当成了平台名，
    ///    卡片上于是出现「张掖市甘州区甘州院子南门兔喜生活」这种一长串。
    static func looksLikeAddressBracket(_ s: String) -> Bool {
        let addressWords = ["省", "市", "区", "县", "镇", "乡", "村", "路", "街", "巷",
                            "小区", "院子", "花园", "大厦", "广场", "号楼", "单元"]
        let hits = addressWords.filter { s.contains($0) }.count
        return hits >= 2 || s.count > 12
    }
    /// 兜底：正文里的「xx快递/速递/物流/驿站/速运/快运」
    static let companyFallbackPattern = #"[\u4E00-\u9FA5A-Za-z]{2,6}(?:快递|速递|物流|驿站|速运|快运)"#

    // MARK: 快递公司（承运方）识别

    /// 快递公司品牌词根。**只收快递公司**，不含驿站 / 代收点 / 商家 ——
    /// 「【拼多多】您的圆通快递…」要从正文里捞出「圆通」，而不能把平台自己算进去。
    /// （与 `CourierBrand` 表里 company 分类的词根保持同集；这里单独维护一份，
    ///  是为了保住本文件「只依赖 Foundation、可独立编译回归」的红线。）
    static let courierCompanyKeys = [
        "中国邮政", "邮政", "EMS", "顺丰", "圆通", "申通", "中通", "韵达",
        "百世", "德邦", "京东", "极兔", "天天", "优速", "宅急送", "跨越",
        "安能", "中铁", "速尔",
        // 🔴 2026-10-27 按快捷指令 V8.0.3 的名单补齐（原来少了这 7 家）。
        //    「菜鸟速递 / 苏宁物流 / 丰网」用**整词**而不是词根：
        //    「菜鸟」单独出现时多是「菜鸟驿站 / 菜鸟裹裹」（驿站与平台，不是承运方），
        //    只认「菜鸟速递」这条真承运业务。
        "菜鸟速递", "丰网", "壹米滴答", "日日顺", "苏宁物流", "丹鸟", "递四方",
    ]

    /// 平台名若长这样（圆通快递 / 顺丰速运 / 中国邮政…），它本身就是快递公司。
    /// 🔴 用**白名单**而不是「以快递结尾就算」：【微快递】是驿站品牌，
    ///     「以快递结尾」会把它误判成快递公司。
    private static let platformIsCourierPattern =
        #"^(?:中国)?(?:顺丰|圆通|申通|中通|韵达|百世|德邦|京东|极兔|天天|优速|宅急送|跨越|安能|中铁|速尔)(?:快递|速递|速运|物流|快运)?$|^(?:中国邮政|EMS)$"#

    /// 快递公司后缀词：品牌词根后面紧跟这些字时一并算进公司名（「圆通」→「圆通快递」）
    private static let courierSuffixes = ["快递", "速递", "速运", "物流", "快运"]

    /// 一码多件的链式取件码（「取货码0909-0022、0909-0014」「取件码为260108,260110」）。
    /// lookbehind 各分支**定长**（ICU 红线），`、`/`,`/`，` 分隔 ≥2 段才算链。
    static let codeChainPattern =
        #"(?<=取件码为|取件码[:：]|取件码|取货码为|取货码[:：]|取货码)\s*[「“"]?\s*[\dA-Za-z][\dA-Za-z\-—]*(?:\s*[、,，]\s*[\dA-Za-z][\dA-Za-z\-—]*)+"#

    /// **成对分段的单个取件码**（2026-12-09 蜂巢截图反馈）。
    ///
    /// 丰巢 App 把 8 位码显示成 `9244 9288` —— 中间那个空格是**阅读分隔**，
    /// 它是**一个**取件码，不是两个。
    ///
    /// 上一版我误判成"一码多件"，加了空格链式正则，结果拆成两条独立记录
    /// （老大截图里 9244 / 9288 各占一张卡）。方向错了，改成本条：
    /// 整体捕获，写成 `9244 9288`，让用户看到的和丰巢 App 一致。
    ///
    /// · 两段各 4 位，中间只允许空白；
    /// · 后面不能再接数字（`(?!\d)`），避免 `9244 92881` 这种被截断。
    static let codePairedSpacePattern =
        #"(?<=取件码为|取件码[:：]|取件码|取货码为|取货码[:：]|取货码|待取件[:：]|待取件)\s*[「“"]?(\d{4}\s+\d{4})(?!\d)"#

    /// 「以柜 / 驿站结尾」的地址兜底（2026-12-09 蜂巢截图反馈）。
    ///
    /// 蜂巢那段 OCR 是「⊙ 家福来澜苑非机动车出入口处1号丰巢柜」，前面既没有
    /// 「地址:」也没有「在 / 放在 / 暂存」这类引导词；`addressByShape` 又要求
    /// 文本里有「号楼 / 号院 / 栋 / 幢」骨架，「1号丰巢柜」匹配不上，
    /// 于是地址整段为空。这条在其余规则全空时才用。
    static let lockerAddressPattern =
        #"(?<=[ >：:，。、⊙\n])([\u4e00-\u9fa5A-Za-z0-9]{2,10}(?:路|街|巷|道|苑|院|园|区|号|栋|幢|城|广场|花园|公寓|小区)[^，。、<>()（）\s]{0,25}?(?:丰巢柜|快递柜|菜鸟柜|格格柜|兔喜柜|驿站|兔喜生活|菜鸟驿站|丰巢))"#

    // MARK: 货架号（2026-10-14）

    /// ① 显式「货架号：3-12」（lookbehind「货架号：」定长，ICU 合法）
    static let shelfExplicitPattern =
        #"(?<=货架号[:：])\s*[0-9A-Za-z]{1,4}(?:[-—][0-9A-Za-z]{1,4})?"#
    /// ② 「货架3-12」紧贴写法（lookbehind「货架」定长）
    static let shelfGluedPattern =
        #"(?<=货架)\s*[0-9]{1,3}[-—][0-9]{1,4}"#
    /// ③ 「3号货架」前置写法（捕获在货架词之前，无 lookbehind）
    static let shelfLeadingPattern =
        #"[0-9]{1,3}(?:[-—][0-9]{1,4})?\s*号货架"#

    /// 快递柜格口（逐字移植自快捷指令 V8.0.2 的「快递柜」公式）。
    /// 三条分支：① 「2号」+ 前瞻柜/格口/箱（允许中间夹品牌词「2号 丰巢柜」）；
    /// ② 「12-34」+ 前瞻格口；③ 「柜A12」里的编号。
    static let lockerPattern =
        #"(?:(?:\d{1,3}|[一二三四五六七八九十]{1,3})\s*号(?=\s*(?:[兔喜菜鸟丰巢袋鼠格格心甜智能近邻宝]|快递)*(?:柜|格口|箱))|(?<![0-9])\d{1,3}(?=\s*(?:[兔喜菜鸟丰巢袋鼠格格心甜智能近邻宝]|快递)*(?:柜|格口|箱))|(?:\d{2}-\d{2})(?=\s*格口)|(?<=柜)[A-Z]\d{1,3}(?!\d))"#

    /// 精确格口「12-34格口」（2026-10-28 回归补：`#45` 微快递那条同时有
    /// 「快递驿站2号柜」和「快递柜02-23格口」，前者只是**柜体编号**，
    /// 后者才是要按的箱格 —— 原公式按出现顺序取到「2号柜」就停了。）
    static let lockerCellPattern = #"(?:\d{2}-\d{2})(?=\s*格口)"#

    /// 「第15箱」写法（2026-10-28 真机语料补：「秦皇帝锦钰翠轩一号柜第15箱」——
    /// 一号柜是柜体、第15箱才是箱格）。要求数字紧跟「箱」，避免误吃「鸟箱」这种品牌名。
    static let lockerBoxPattern = #"\d{1,3}(?=\s*箱)"#

    /// 快递柜格口提取。
    ///
    /// V8.0.2 的第一条分支只匹配到「2号」两个字符（柜字在前瞻里），
    /// 直接显示会变成孤零零的「2号」—— 所以这里把紧随的单位补回来：
    /// 「2号」+「柜」=「2号柜」、「12-34」+「格口」=「12-34格口」。
    ///
    /// 🔴 2026-10-30 开发者：「短信写 快递柜A3，你就写 A3 就行，什么叫柜A3」——
    ///    「柜」字是**短信里的柜体名词**，不是格口编号的一部分；卡片上已经
    ///    有图标和地址说明这是快递柜，再顶一个「柜」字纯属重复。
    ///    所以字母开头的格口编号**原样输出**，不再补前缀。
    static func locker(from text: String) -> String {
        // ① 「12-34格口」是最精确的箱格编号，优先于任何「N号柜」
        if let cell = firstMatch(lockerCellPattern, in: text) {
            return cell.trimmingCharacters(in: .whitespaces) + "格口"
        }
        // ② 「第15箱」：同样是箱格级信息，优先于柜体编号
        if let box = firstMatch(lockerBoxPattern, in: text) {
            return box.trimmingCharacters(in: .whitespaces) + "箱"
        }

        guard let raw = firstMatch(lockerPattern, in: text) else { return "" }
        let hit = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !hit.isEmpty else { return "" }

        if hit.hasSuffix("号") {
            return hit + (unitAfter(hit, in: text) ?? "柜")
        }
        // 🔴 2026-12-09：纯数字也要补单位 ——「7D免喜10柜」这种写法没有「号」字，
        //    原来直接原样返回 `10`，卡上显示成「10」，跟「2号柜」不是一个口径。
        if hit.allSatisfy(\.isNumber) {
            return hit + (unitAfter(hit, in: text) ?? "柜")
        }
        // 「12-34」这类纯数字区间，单位一定是格口
        if hit.contains("-"), hit.allSatisfy({ $0.isNumber || $0 == "-" }) {
            return hit + "格口"
        }
        // 「A12」这种是「快递柜A12」的编号 —— 原样返回，不补「柜」前缀
        return hit
    }

    /// 找「N号」后面紧跟的容器单位（可能隔着品牌词，只往后看 10 个字）。
    private static func unitAfter(_ hit: String, in text: String) -> String? {
        guard let range = text.range(of: hit) else { return nil }
        let tail = String(text[range.upperBound...].prefix(10))
        for unit in ["格口", "柜", "箱"] where tail.contains(unit) { return unit }
        return nil
    }

    /// 货架号提取：三种写法按「显式 > 紧贴 > 前置」顺序试。
    /// 「3号货架」命中后把后缀「号货架」裁掉，只留编号本身。
    static func shelf(from text: String) -> String {
        if let hit = firstMatch(shelfExplicitPattern, in: text) {
            return trimLeadingSeparators(hit)
        }
        if let hit = firstMatch(shelfGluedPattern, in: text) {
            return trimLeadingSeparators(hit)
        }
        if let hit = firstMatch(shelfLeadingPattern, in: text) {
            return hit
                .replacingOccurrences(of: "号货架", with: "")
                .trimmingCharacters(in: .whitespaces)
        }
        return ""
    }

    // MARK: - 编译缓存（正则只编译一次）

    private static let regexes: [String: NSRegularExpression] = {
        var map: [String: NSRegularExpression] = [:]
        // 🔴 三个 `shelf*Pattern` 必须在这里注册（2026-10-25 审查发现漏注册）：
        // `firstMatch` 只查这张表，没注册的 pattern 一律走 `guard let regex = regexes[pattern]
        // else { return nil }` 直接返回 nil。此前货架号三个正则全部缺席，
        // 导致 `shelf(from:)` 恒返回空串 —— 短信里的「3号货架」「货架号：3-12」从来没被识别过，
        // 用户只能手工去详情页补。
        for pattern in [keywordPattern, codePattern, explicitCodePattern, waybillPattern, tailPattern, deliveryNoPattern,
                        specialPattern, standaloneAddressPattern, matchedAddressPattern,
                        companyBracketPattern, companyFallbackPattern,
                        platformIsCourierPattern, codeChainPattern, codePairedSpacePattern,
                        shelfExplicitPattern, shelfGluedPattern, shelfLeadingPattern,
                        // 🔴 lockerPattern 也必须在这里注册（2026-10-27）：
                        // 与上面三个 shelf 正则同一个坑 —— 漏注册 → firstMatch 恒返回 nil
                        // → 快递柜永远抓不到，而且**不会报错**，只是安静地什么都不出。
                        lockerPattern,
                        // 2026-10-28 新增的精确格口公式，同样必须注册
                        lockerCellPattern, lockerBoxPattern, lockerAddressPattern] {
            map[pattern] = try? NSRegularExpression(pattern: pattern)
        }
        return map
    }()

    /// 正则是否全部编译通过（供自检 / 回归脚本使用）
    static var allPatternsValid: Bool {
        [keywordPattern, codePattern, explicitCodePattern, waybillPattern, tailPattern,
         specialPattern, standaloneAddressPattern, matchedAddressPattern,
         companyFallbackPattern, companyBracketPattern,
         platformIsCourierPattern, codeChainPattern,
         shelfExplicitPattern, shelfGluedPattern, shelfLeadingPattern].allSatisfy { regexes[$0] != nil }
    }

    // MARK: - 匹配工具

    /// 取第一个匹配的**整段匹配文本**（等价于快捷指令的 Text Match `m[0]`，不要取分组）
    /// 收集所有命中，按「像不像地址」打分取最高。
    /// 地址通常含代收点 / 驿站 / 超市 / 柜 / 店这类词，长度 4–20；
    /// 含签收、退货、派送这类状态词的一律重罚。
    static func bestAddressCandidate(in text: String) -> String? {
        let candidates = allMatches(matchedAddressPattern, in: text)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !addressStopWords.contains($0) }
        guard !candidates.isEmpty else { return nil }

        var best: (String, Int)?
        for candidate in candidates {
            let score = addressScore(candidate)
            if best == nil || score > best!.1 {
                best = (candidate, score)
            }
        }
        return best?.0
    }

    private static func addressScore(_ s: String) -> Int {
        var score = 0
        for keyword in ["代收点", "驿站", "超市", "快递", "菜鸟", "柜", "店", "小区", "门市", "站点", "自提点"] {
            if s.contains(keyword) { score += 3 }
        }
        if (4...20).contains(s.count) { score += 2 }
        if s.count > 30 { score -= 5 }
        for bad in ["签收", "退货", "退款", "派送", "中转", "送达"] {
            if s.contains(bad) { score -= 20 }
        }
        return score
    }

    /// 返回正则的全部捕获组（第 1 组），不做去重。
    private static func allMatches(_ pattern: String, in text: String) -> [String] {
        let regex: NSRegularExpression
        if let cached = regexes[pattern] {
            regex = cached
        } else if let made = try? NSRegularExpression(pattern: pattern) {
            regex = made
        } else {
            return []
        }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            // 正则不一定写了捕获组（如「暂存X，暂存码」那条），没有就取整个匹配
            let target = match.numberOfRanges > 1 ? match.range(at: 1) : match.range
            guard let r = Range(target, in: text) else { return nil }
            return String(text[r])
        }
    }

    private static func firstMatch(_ pattern: String, in text: String,
                                   group: Int = 0) -> String? {
        guard let regex = regexes[pattern] else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range) else { return nil }
        guard group < match.numberOfRanges,
              let r = Range(match.range(at: group), in: text) else { return nil }
        return String(text[r])
    }

    /// 归一：全角/引号类前导分隔符与空白一律去掉
    private static func trimLeadingSeparators(_ value: String) -> String {
        var result = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let junk: Set<Character> = [":", "：", "\"", "“", "”", "、", "，", ",", "；", ";"]
        while let first = result.first, junk.contains(first) {
            result.removeFirst()
            result = result.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return result
    }

    /// `、` / `,` → `-`（特殊格式取件码归一，对应快捷指令里的「替换文本」动作）
    private static func normalizeSeparators(_ value: String) -> String {
        value.replacingOccurrences(of: #"[、,]"#, with: "-", options: .regularExpression)
    }

    // MARK: - 快递公司识别

    /// **短信平台** = `【】` 内的内容（这条短信是谁发的）。2026-10-18 开发者定：
    /// 平台严格等于【】内文本；短信不含【】时平台为空串，**不回落正文、不猜**。
    ///
    /// 🔴 2026-11-24 我又违反过一次：为了让详情页的「家佳福超市｜甘州院子…」出现在
    ///    「短信平台」栏，加了条竖线匹配。那是错的 —— 竖线左边是**取件点/地址**，
    ///    跟"谁发的短信"是两回事。开发者当场纠正：**平台没有就留空，不要乱匹配。**
    static func company(from text: String) -> String {
        guard let name = bracketPlatform(in: text) else { return "" }
        // 🔴 2026-11-24 开发者：`【驿站】` 不是短信平台 —— 它只是"这是个驿站"的泛称。
        //    括号里只有泛称时同样留空，别硬当平台名。
        return genericPlatformNames.contains(name) ? "" : name
    }

    /// 泛称：单独出现时说明不了"这条短信是谁发的"
    private static let genericPlatformNames: Set<String> = [
        "驿站", "快递", "包裹", "代收点", "代收", "快递柜", "自提柜", "超市",
    ]

    /// 括号里的平台名。跳过「其实是地址」的括号（详情页「已取走【甘肃省…甘州院子】」）。
    private static func bracketPlatform(in text: String) -> String? {
        guard let regex = regexes[companyBracketPattern] else { return nil }
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text) else { continue }
            var name = String(text[range]).trimmingCharacters(in: .whitespaces)
            if looksLikeAddressBracket(name) { continue }
            name = name.replacingOccurrences(of: "\n", with: "").trimmingCharacters(in: .whitespaces)
            // 「【中国邮政】」这类前缀去掉更贴近用户叫法
            for prefix in ["中国", "国内"] where name.hasPrefix(prefix) && name.count > 4 {
                name.removeFirst(prefix.count)
            }
            return name
        }
        return nil
    }

    /// **快递公司（承运方）**：与平台（`company(from:)`）分开的两个概念。
    ///
    /// 规则：
    ///   1. 平台名本身就是快递公司（【圆通快递】【中国邮政】…命中白名单）→ 直接用它；
    ///   2. 否则在**正文**里找快递公司品牌词根的最早出现，后缀（快递/速递/…）一并带上
    ///      （「您的圆通快递YT886…」→「圆通快递」；「您的中国邮政包裹」→「中国邮政」）；
    ///   3. 找不到 → 空串（**留空**，不编造）。
    /// **快递公司（承运方）** —— 2026-10-18 开发者定口径：
    ///   1. 先在 `【】` **以外**的正文里找快递公司品牌词根（最早出现、带后缀）；
    ///   2. 正文没有，则看 `【】` 内内容（platform）本身是不是快递公司（白名单）；
    ///   3. 都不是 → 空串（**留空**，不编造）。
    /// 与 `company(from:)`（平台=【】内）彻底分离，不再互为回填。
    /// 自定义「图标管理」条目参与承运方识别（2026-12-11 老大：短信里出现该名称就归到它）。
    ///
    /// 用注入而不是直接引用 `IconLibrary`：`tools/parser-regression` 用 CommandLineTools
    /// 单独编这一个文件跑语料，那里没有 App Group。不注入 = 行为与以前完全一致。
    nonisolated(unsafe) static var customNameMatcher: ((String) -> String?)?

    static func courierCompany(from text: String, platform: String) -> String {
        // ① 正文（去掉【】内）优先
        let body = stripBracket(text)
        if let custom = customNameMatcher?(body), !custom.isEmpty { return custom }
        if let name = firstCourierKey(in: body) { return name }

        // 🔴 2026-11-24：OCR 形近字（「极兔速递」→「极免速」）会让整列空掉。
        //    注意纠正**只能在字段级重试** —— 放进 `candidates` 没用：
        //    取件码那一步就已经解析成功、循环随即 break，纠正候选永远轮不到。
        if let fixed = OCRTextNormalizer.glyphFixed(body),
           let name = firstCourierKey(in: fixed) { return name }

        // ② 正文无 → 看【】内是否为快递公司
        if !platform.isEmpty,
           let regex = regexes[platformIsCourierPattern],
           regex.firstMatch(in: platform, options: [],
                            range: NSRange(platform.startIndex..., in: platform)) != nil {
            return platform
        }
        return ""
    }

    /// 去掉 `【…】` 片段，得到纯粹的「正文」用于快递公司匹配
    private static func stripBracket(_ text: String) -> String {
        text.replacingOccurrences(of: #"【[^】]*】"#, with: "", options: .regularExpression)
    }

    /// 品牌词后面紧跟这些词 ⇒ 它是**店铺名的一部分**，不是承运方。
    ///
    /// 实测反例（2026-10-27 开发者）：「【中通快递】凭 9-1-1736 到 **乐苑圆通超市** 取 尾号…」
    /// —— 「乐苑圆通超市」是一个叫"圆通"的代收点，承运方其实是中通。
    /// 旧逻辑只在正文里找品牌词，「圆通」一出现就当成快递公司，
    /// 于是卡片主名、详情页「快递公司」全写成"圆通"，与短信里的中通自相矛盾。
    /// 超市 / 便利店 / 驿站代收的短信里这种写法极常见（XX 超市、XX 便利店、XX 驿站）。
    /// ⚠️ 这份词表等价于 V8.0.3 快递公司公式末尾的负向前瞻 `(?!超市|驿站|代收|快递柜)`，
    ///    并额外补了便利店 / 商店 / 小卖部 / 门市 / 店 —— 实际短信里"XX 便利店代收"很常见。
    private static let shopTailWords = ["超市", "便利店", "商店", "小卖部", "门市",
                                        "驿站", "代收", "快递柜", "店"]

    /// 候选词后面紧跟店名后缀？
    private static func isShopTail(_ tail: Substring) -> Bool {
        let probe = String(tail.prefix(8)).trimmingCharacters(in: .whitespaces)
        guard !probe.isEmpty else { return false }
        return shopTailWords.contains { probe.hasPrefix($0) }
    }

    /// 在给定文本里找最早的快递公司词根（带后缀），无则 nil
    private static func firstCourierKey(in text: String) -> String? {
        var best: (start: String.Index, name: String)?
        for key in courierCompanyKeys {
            guard let range = text.range(of: key) else { continue }

            var end = range.upperBound
            for suffix in courierSuffixes where text[end...].hasPrefix(suffix) {
                end = text.index(end, offsetBy: suffix.count)
                break
            }

            // 🔴 品牌词后面跟着「超市 / 便利店 / 驿站 / 店」⇒ 这是店名，跳过这个候选
            //    （2026-10-27）。注意判断位置在**吃完后缀之后**：
            //    「圆通快递超市」也要识别成店铺（后缀吃掉"快递"，剩下"超市"）。
            if isShopTail(text[end...]) { continue }

            if let found = best {
                if range.lowerBound > found.start { continue }
                if range.lowerBound == found.start && key.count <= found.name.count { continue }
            }
            best = (range.lowerBound, String(text[range.lowerBound..<end]))
        }
        return best?.name
    }

    /// 链式取件码（一码多件）：整段匹配文本按 `、`/`,`/`，` 切开。
    /// 返回 nil = 不是链式（单码）。调用方拿**首段**与主解析结果对齐。
    ///
    /// 🔴 2026-10-28 修：「，」既是链式分隔符，也是普通句读，会把柜位号误吞成第二件。
    /// 「【丰巢】…取件码8-2-4031，2号柜」切开得 `["8-2-4031", "2"]`，
    /// 于是多出一条码为「2」的垃圾记录（快捷指令 V8.0.3 只取第一段，
    /// 它没有「一码多件」这一步，所以天然不犯这个错；Codelumi要合并多件就必须自己判）。
    ///
    /// 判据 = **与首段同形 + 单段纯数字至少 4 位**：真实一码多件永远是同一种码型
    /// （`0909-0022、0909-0014`、`260108,260110`），而柜位/格口是「2」「12」这类短纯数字。
    static func codeChainParts(in text: String) -> [String]? {
        guard let matched = firstMatch(codeChainPattern, in: text) else { return nil }
        let parts = matched
            .components(separatedBy: CharacterSet(charactersIn: "、,，"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0.contains(where: \.isNumber) }
        guard let head = parts.first, parts.count >= 2 else { return nil }

        let shape = codeShape(head)
        let others = parts.dropFirst().filter { part in
            guard codeShape(part) == shape else { return false }
            // 单段纯数字：至少 4 位才算码，挡掉「2」「12」这种柜位 / 格口号
            let isPlainDigits = !part.contains("-") && !part.contains("—")
                && part.allSatisfy(\.isNumber)
            return isPlainDigits ? part.count >= 4 : true
        }

        return others.isEmpty ? nil : [head] + others
    }

    /// 码型指纹：数字段折叠成 `d`，字母段折叠成 `a`，用 `-` 连接。
    /// `0909-0022` → `d-d`；`260108` → `d`；`A-9182` → `a-d`。
    private static func codeShape(_ part: String) -> String {
        part.split(whereSeparator: { $0 == "-" || $0 == "—" })
            .map { $0.allSatisfy(\.isNumber) ? "d" : "a" }
            .joined(separator: "-")
    }

    // MARK: - 主流程

    /// 解析一条短信。返回 nil 表示「不是快递短信」（凭证与关键词双闸门均未通过）。
    /// 解析一条短信。
    ///
    /// - Parameter ocrTolerant: 来自**图片识别**时传 true。
    ///
    /// 🔴 两条通道的输入性质根本不同，规则必须分开（2026-11-24 开发者明确要求）：
    ///
    /// ```
    /// 文本通道（粘贴 / 短信库 / 存量重解析）
    ///   · 字是准的，换行是语义换行
    ///   · 公式**从严**：抓不到就是抓不到，宁可留空
    ///
    /// 图片通道（拍照 / 相册 OCR）
    ///   · 图标被识成汉字（「固【妈妈驿站】」）、涂鸦把行切断、掉字（「已到依」变「」）、
    ///     行序错乱（「包裹，已」跑到地址后面）
    ///   · 所以要多假设归一（`OCRTextNormalizer`）+ **宽容兜底**（地址按门牌形态兜）
    /// ```
    /// 约束：**所有 OCR 专用逻辑只能写在 `ocrTolerant` 分支里**，
    ///      不许进默认路径 —— 否则干净文本会被宽容规则误伤（「投诉电话88号」被当地址）。
    static func parse(_ rawText: String, ocrTolerant: Bool = false) -> PickupParseResult? {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        // ① 四套凭证公式
        // 🔴 2026-12-09：先试「成对分段」的码（丰巢 `9244 9288` 是**一个** 8 位码，
        //    空格只是阅读分隔）。这条必须排在 `codePattern` 之前 ——
        //    否则通用公式只会吃到前四位 `9244`。
        let pairedCode = firstMatch(codePairedSpacePattern, in: text)
            .map {
                $0.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            }
        let explicitCode = firstMatch(explicitCodePattern, in: text, group: 1)
            .map(trimLeadingSeparators)
            .flatMap { $0.isEmpty || isVersionLikeCode($0) ? nil : $0 }
        let code = (pairedCode ?? explicitCode ?? firstMatch(codePattern, in: text))
            .map(trimLeadingSeparators)
            .flatMap { $0.isEmpty || isVersionLikeCode($0) ? nil : $0 }
        let waybill = firstMatch(waybillPattern, in: text).map(trimLeadingSeparators).flatMap { $0.isEmpty ? nil : $0 }
        let tail = firstMatch(tailPattern, in: text).map(trimLeadingSeparators).flatMap { $0.isEmpty ? nil : $0 }
        let special = firstMatch(specialPattern, in: text).map(normalizeSeparators).flatMap { $0.isEmpty ? nil : $0 }
        // 「按需派送运单9005」：没有取件码，只有运单号/尾号（2026-11-12 内测反馈）
        let deliveryNo = firstMatch(deliveryNoPattern, in: text)
            .map(trimLeadingSeparators).flatMap { $0.isEmpty ? nil : $0 }

        // ② 全局闸门：四套全空 → 直接拒绝（V7.3.0 动作 51–62 的语义）
        guard code != nil || waybill != nil || tail != nil || special != nil || deliveryNo != nil else { return nil }

        // ②.5 「还没到」的派送通知不算取件（2026-11-05 开发者标注发现）：        //    「您的快递正在派送，将投放代收点」「快递将投递」这类短信里有运单号、有品牌，
        //    会命中凭证公式被当成待取件，但包裹还没到驿站，收进去就是脏数据。
        //    只在**没有任何到达/取件线索**时才拒绝，避免误伤同时含两者的长短信。
        if PickupParser.isPendingDeliveryOnly(text) { return nil }

        // ②.6 推广 / 营销短信不算取件（2026-11-17 训练样本暴露）：
        //    华为云那条「限时活动赢华为运动手表、京东卡等大奖…拒收请回复R」
        //    ① 「京东卡」里的「京东」命中了关键词闸门；
        //    ② codePattern 的 `(?<=，)[A-Za-z]+-?\d+` 分支从 `glm-5.3-flash`
        //       里截出「glm-5」当取件码；
        //    ③ 品牌词表又从「天天送」里认出「天天」当快递公司。
        //    三层全错，最后入库成一条假取件码。
        if PickupParser.isPromotionalOnly(text) { return nil }

        // ③ 关键词闸门：为空 → 拒绝，防止非快递短信触发写入
        guard firstMatch(keywordPattern, in: text) != nil else { return nil }

        // ④ 优先级链：取件码 → 运单号 → 尾号 → 特殊格式（命中即止）
        let outcome: (PickupKind, String)
        if let code {
            outcome = (.code, code)
        } else if let waybill {
            outcome = (.waybill, waybill)
        } else if let tail {
            outcome = (.tail, tail)
        } else if let deliveryNo {
            // 「运单9005」是尾号、「运单123456789012」才是运单号
            outcome = deliveryNo.count >= 8 ? (.waybill, deliveryNo) : (.tail, deliveryNo)
        } else {
            outcome = (.special, special ?? "")
        }

        // ⑤ 地址两级口径：独立「地址:」字段优先，未命中回落主公式
        // 🔴 2026-11-27：原来是 `firstMatch` —— 只认第一个命中。整屏截图合成一段长文本后，
        //    第一个命中往往是「已送达」「中转至张掖」这类状态描述，被黑名单拒掉就整段为空，
        //    真正的「兔喜快递超市代收点」反而永远轮不到。改成收集全部候选再评分。
        let address = firstMatch(standaloneAddressPattern, in: text)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            ?? bestAddressCandidate(in: text)
            ?? ""

        // ⑤.5 地址为空时的兜底：用系统分词 + 地名识别补一段（2026-11-05）
        //
        // 只在公式没抓到地址时启用，**绝不覆盖**已抓到的结果 —— 这条约束保证
        // 现有语料的地址命中数只可能持平或增加，不会因为兜底而变差。
        // 纯本地：NaturalLanguage 不联网、不上传，符合「数据不出手机」。
        var resolvedAddress = address
        // 先剔掉「界面文案被误当地址」的情况，再走兜底 —— 顺序不能反，
        // 否则清空之后就没有第二次机会了（第三张图的「开启已」就是这么来的）。
        if AddressUIPrefixes.contains(where: { resolvedAddress.hasPrefix($0) }) {
            resolvedAddress = ""
        }
        // OCR 专用：图片掉字会让「已到依山郡11栋…」变成「…速递山郡11栋…」，
        // 引导词没了主公式就抓不到。此处按门牌骨架兜一段。
        // **文本通道不走这条** —— 干净文本套宽容规则容易把无关数字串当地址。
        if ocrTolerant, resolvedAddress.isEmpty, let shaped = addressByShape(from: text) {
            resolvedAddress = shaped
        }
        // 2026-12-09：OCR / 截图通道的最后兜底 —— 以「柜 / 驿站」结尾的地点名。
        if resolvedAddress.isEmpty, let locker = firstMatch(lockerAddressPattern, in: text) {
            let cleaned = locker.trimmingCharacters(in: .whitespacesAndNewlines)
            if cleaned.count >= 4 { resolvedAddress = cleaned }
        }
        if resolvedAddress.isEmpty, let guess = naturalLanguageAddress(from: text) {
            resolvedAddress = guess
        }

        // ⑥ 次要凭证与快递公司（2026-09-23 扩展：字段尽量全，没有就留空）：
        //    主凭证之外的运单号 / 尾号落进次要字段（「凭A-9182…取运单尾号7872包裹」
        //    主凭证是取件码，运单尾号 7872 也要带上）；快递公司按平台 / 正文两级判别。
        let platform = company(from: text)
        var result = PickupParseResult(kind: outcome.0,
                                       value: outcome.1,
                                       company: platform,
                                       address: resolvedAddress,
                                       rawText: rawText)
        result.waybill = outcome.0 == .waybill ? outcome.1 : (waybill ?? "")
        if outcome.0 != .waybill, result.waybill.isEmpty {
            result.waybill = extractWaybill(from: text)
        }
        result.tail = outcome.0 == .tail ? outcome.1 : (tail ?? "")
        result.courier = courierCompany(from: text, platform: platform)
        result.shelf = shelf(from: text)
        result.locker = locker(from: text)

        // 货架描述被误当成地址（2026-10-25 审查修）：
        // 「您的包裹在3号货架，取件码8-8-8888」的地址公式会锚出「3号货架」，
        // 而它其实是货架号本身 —— 卡片上会变成「3号货架」+「货架3」重复显示，
        // 详情页地图还会拿它去做地理编码（必然失败、导航等于没用）。
        // 口径与存量清理共用 `PickupRecord.addressIsShelfOnly`；
        // 带门店名的（「甘州院子店3号货架」）不在此列，保留。
        if PickupRecord.addressIsShelfOnly(result.address, shelf: result.shelf) {
            result.address = ""
        }

        // 地址展示口径（2026-11-05 开发者定 B 方案）：
        //   去行政前缀、括号别名前置、去掉「站点/店」冗余尾巴，与人工标注一致。
        // 🆕 2026-12-07：「取件码 3号柜322041」这类写法，柜名会粘进码值。
        //    柜号归 locker，码里去掉这个前缀。
        result.value = result.value.replacingOccurrences(
            of: #"^\d+号柜"#, with: "", options: .regularExpression)

        result.address = normalizeAddressText(result.address)

        // 「已存放于X」的介词「于」会被吃进地址（2026-11-11 内测反馈修复）：
        // lookbehind 里的 `(?:于|在)?` 在「于」前也能匹配，结果变成「于家佳福…」。
        // 只在原文确实写了「存放于」时剥这一下，避免误伤「于家堡」这类真实地名。
        if result.address.hasPrefix("于"), text.contains("存放于") {
            result.address = String(result.address.dropFirst())
        }

        // 平台与快递公司彻底分离（2026-10-18 开发者定）：平台=【】内（无则空），
        // 快递公司=正文优先→【】内兜底→空，两者各算各的，不再互为回填。

        // 运单号公式里带「(快递|件|运单)尾号」分支（V7.3.0 本体行为），
        // 「取运单尾号7872包裹」会同时命中运单号与尾号两套公式 —— 同一串数字
        // 在两个字段里出现两遍是错的：它是尾号，把运单号字段清掉。
        if outcome.0 != .waybill, !result.waybill.isEmpty, result.waybill == result.tail {
            result.waybill = ""
        }

        // 地址误锚兜底：公式的「已?放?在」分支让 bare-在 也是锚点，
        // 「正在派送」会锚出「派送」这类状态词 —— 不是地址，整段弃用。
        // 详情页 UI 词被当成地址（2026-11-24）：
        // 「因通知关闭…前往开启」+ 下一行「已签收」，去换行归一后
        // 引导词「前往」正好把「开启已」捕获成地址。
        if AddressUIPrefixes.contains(where: { result.address.hasPrefix($0) }) {
            result.address = ""
        }

        if AddressFalseAnchors.contains(address) {
            result.address = ""
        } else if let parenRange = result.address.range(of: "（请") {
            // 「…2号柜（请前往自提）超72小时收费…」：括注是取件说明不是地址，
            // 从「（请」起整段截掉。
            result.address = String(result.address[..<parenRange.lowerBound])
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // 快递员的「话术前缀」不是地址（2026-10-28 回归补，实测 #16）：
        // 「已由放指定地点-家门口」→ 剥掉「放指定地点-」，留「家门口」。
        if let range = result.address.range(of: "放指定地点") {
            let tail = String(result.address[range.upperBound...])
                .trimmingCharacters(in: CharacterSet(charactersIn: "-—－ ").union(.whitespaces))
            result.address = tail.isEmpty ? "" : tail
        }

        // 「他人签收 / 本人签收」是**签收状态**，不是地址（实测 #57：
        // 「您的邮件NH1575…已他人签收」被锚成地址「他人签收」，详情页还会拿它去地理编码）。
        if result.address.contains("签收") {
            result.address = ""
        }

        // 整段被全角/半角括号包住 → 去括号（实测 #50「(北门架子上)」）
        result.address = trimWrappingParens(result.address)

        // 地址里紧邻重复的词折叠一次（2026-10-28 真机语料实测：
        // 「恒隆广场办公楼B3兔喜快递柜兔喜快递柜取件」→ 品牌词被抄了两遍）。
        result.address = collapseRepeatedTail(result.address)

        // ⑦ 「取件点｜地址」与「收货地址：…」合并成**一条完整可导航的地址**（2026-11-24 开发者）
        //
        // 详情页里两处信息各有长短：
        //   取件点  = 张掖市甘州区甘州院子南门兔喜生活   ← 更具体（到南门的兔喜生活）
        //   收货地址 = 甘肃省张掖市甘州区甘州院子        ← 更完整（带省级前缀，但只到院子）
        // 合成「甘肃省张掖市甘州区甘州院子南门兔喜生活」，比任何一边单独拿出来都能用。
        // 放在最后一步：前面所有清洗都跑完了，这里只做拼接，不再走 normalize（会把省市剥掉）。
        if let merged = mergedPickupAndShippingAddress(in: text) {
            result.address = merged
        }

        // ⑧ 驿站地址归一 —— 最后一步，盖过前面所有地址结果
        if let standardized = standardizedStationAddress(platform: platform, text: text) {
            result.address = standardized
        }

        // ⑨ 最后兜底（2026-12-07）：地址被整句吞成「取件码 3号柜322041 ，兔喜快递超市代收点」。
        //    放在 return 之前是因为前面 `mergedPickupAndShippingAddress` 与
        //    `standardizedStationAddress` 都会整体改写 address，中间做无效。
        if let cut = result.address.range(
            of: #"^(取件码|取货码|取件号)[^，,｜|]*[，,｜|]\s*"#,
            options: .regularExpression) {
            result.address = String(result.address[cut.upperBound...])
        }

        // ⑩ 截图 OCR 专属：取件码之后 / 暂存提示里的取件点地址。
        //    只在原地址为空、或原地址看起来不是取件点（缺柜/驿站锚点、带 UI 噪声）
        //    时采用；已经抓到可信取件点的 OCR 结果与短信通道都不受影响。
        if ocrTolerant,
           let ocrAddress = ocrPickupAddress(in: text, code: result.value),
           result.address.isEmpty || !isConfidentOCRPickupAddress(result.address) {
            result.address = normalizeAddressText(ocrAddress)
        }

        // ⑪ 截图里的取件点一行常是「驿站名代收点｜具体地址」。
        //    必须拆成两个字段：驿站 =「快宝驿站 / 韵达快递超市」，
        //    地址不再重复带品牌前缀，也保留用户看到的完整区县（如「沧县…」）。
        if ocrTolerant, let location = ocrPickupLocation(in: text) {
            result.station = location.station
            if let address = location.address, !address.isEmpty {
                result.address = address
            }
        }

        return result
    }

    // MARK: - OCR 取件点地址（仅截图通道）

    private static let ocrAddressTrailingNoise = [
        "复制", "分享取件", "分享", "导航", "物流服务", "快递员", "拨打电话",
        "订单编号", "运单编号", "收货地址", "收件地址", "收货地", "地址：", "地址:",
        "订阅提醒", "待取件", "展开", "收起", "取件码", "取货码",
    ]

    private static let ocrPickupAnchors = [
        "丰巢柜", "快递柜", "菜鸟柜", "格格柜", "兔喜柜", "驿站",
        "兔喜生活", "菜鸟驿站", "妈妈驿站", "代收点", "自提点", "丰巢",
    ]

    private static let ocrLocationWords = [
        "省", "市", "区", "县", "镇", "乡", "村", "路", "街", "巷", "道",
        "号", "栋", "幢", "单元", "楼", "小区", "会所", "花园", "广场",
        "公寓", "大厦", "超市", "便利", "市场", "园", "苑", "院", "城", "店",
    ]

    private static let ocrAddressNegativeWords = [
        "收货地址", "收件地址", "收货地", "订单编号", "运单编号", "快递员",
        "拨打电话", "物流服务", "订阅提醒", "分享取件", "取件码", "取货码", "复制",
        "号码保护", "隐私保护", "虚拟号码", "号码隐藏", "♥", "❤",
    ]


    struct OCRPickupLocation {
        let station: String
        let address: String?
    }

    private struct OCRLocationMark {
        let index: Int
        let station: String
        let address: String?
    }

    private static let ocrStationNoiseLines: Set<String> = [
        "电话", "拨打电话", "导航", "复制", "展开", "收起", "物流服务", "分享取件",
        "→分享取件", "→ 分享取件", "快递驿站", "驿站", "代收点",
    ]

    private static let ocrStationSuffixes = [
        "代收点", "自提点", "快递驿站", "快递超市", "驿站", "快递柜", "丰巢柜", "自提柜",
    ]

    private static let ocrStationBadWords = [
        "待取件", "已放入", "暂存", "存放", "取件码", "取货码", "快递员", "订单",
        "号码保护", "隐私保护", "虚拟号码", "退货", "包运费", "物流服务", "全部",
        "查看", "签收", "派送", "揽收", "送达", "收货地址", "收件地址", "分享取件",
        "电话", "导航", "复制", "展开", "收起", "待付款", "评价", "运输",
    ]

    private static func ocrIsNoiseOrPunctuation(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || ocrStationNoiseLines.contains(trimmed) { return true }
        let punctuation = CharacterSet(charactersIn: "。.!！?？，,、；;：:·•～~-—→<>《》「」（）()")
        return trimmed.trimmingCharacters(in: punctuation).isEmpty
    }

    /// 把截图里的一小段驿站名（「快宝驿站代收点」「韵达快递超市代收点」）
    /// 归一成真正的快递驿站字段；普通地址行与页面泛称返回 nil。
    static func normalizedStationName(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        s = normalizeOCRStoreSeparator(s)
        s = s.replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: "：:，,、；;。.!！?？-—→<>《》「」"))
        guard s.count >= 3, s.count <= 14 else { return nil }
        guard !ocrStationBadWords.contains(where: { s.contains($0) }) else { return nil }
        guard !s.contains(where: { "｜|丨，,。；;：:".contains($0) }) else { return nil }
        guard ocrStationSuffixes.contains(where: { s.hasSuffix($0) }) else { return nil }
        let generic: Set<String> = [
            "快递驿站", "快递柜", "驿站", "代收点", "自提点", "快递超市", "超市", "自提柜",
        ]
        guard !generic.contains(s) else { return nil }
        if !s.hasSuffix("代收点") && !s.hasSuffix("自提点") && s.count > 8 { return nil }
        if s.contains("卫生院") || s.contains("医院") || s.contains("中学") || s.contains("小学") {
            return nil
        }
        var name = s
        for suffix in ["代收点", "自提点"] where name.hasSuffix(suffix) {
            name.removeLast(suffix.count)
        }
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.count >= 2, !generic.contains(name) else { return nil }
        return name
    }

    private static func ocrTrimAddressAtAction(_ raw: String) -> String {
        let compact = raw.replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
        let stopWords = [
            "拨打电话", "复制", "快递员", "订单编号", "收货地址", "收件地址",
            "分享取件", "查看全部快递", "展开", "收起", "待取件", "订阅提醒",
        ]
        var cut = compact
        for word in stopWords {
            if let r = cut.range(of: word) {
                cut = String(cut[..<r.lowerBound])
            }
        }
        return cut
    }

    private static func ocrExtractStationBeforeSeparator(_ left: String) -> String? {
        let compact = left.replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
        let tokens = [
            "复制", "拨打电话", "分享取件", "→分享取件", "电话", "导航",
            "物流服务", "查看全部快递", "展开", "收起", "取件码", "取货码", "待取件",
        ]
        for token in tokens {
            if let r = compact.range(of: token, options: .backwards) {
                let tail = String(compact[r.upperBound...])
                if let station = normalizedStationName(tail) { return station }
            }
        }
        return normalizedStationName(compact)
    }

    private static func ocrSeparatorLocation(from rawLine: String) -> (station: String, address: String)? {
        let normalized = normalizeOCRStoreSeparator(
            rawLine.replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
        )
        guard let sep = normalized.firstIndex(where: { "｜|丨".contains($0) }) else { return nil }
        let left = String(normalized[..<sep])
        let right = String(normalized[normalized.index(after: sep)...])
        let address = ocrTrimAddressAtAction(right)
        guard let station = ocrExtractStationBeforeSeparator(left), !address.isEmpty else { return nil }
        return (station, address)
    }

    private static func ocrParenBalance(_ value: String) -> Int {
        let open = value.filter { $0 == "（" || $0 == "(" }.count
        let close = value.filter { $0 == "）" || $0 == ")" }.count
        return open - close
    }

    private static func ocrIsShortChineseTail(_ compact: String) -> Bool {
        guard compact.count <= 6, !compact.isEmpty else { return false }
        if ocrStationNoiseLines.contains(compact) { return false }
        if ocrStationBadWords.contains(where: { compact.contains($0) }) { return false }
        return compact.allSatisfy { ch in
            ch.unicodeScalars.allSatisfy { (0x4E00...0x9FFF).contains($0.value) }
        }
    }

    /// OCR 常把括号里的店名或「快递驿站」这样的尾词折到下一行；
    /// 只接上括号续行和短中文尾行，不把「拨打电话 / 复制 / 快递公司」等内容拼进地址。
    private static func ocrAddressWithContinuation(from lines: [String],
                                                   after index: Int,
                                                   initial: String) -> String {
        var result = initial
        var cursor = index + 1
        var looked = 0
        var appendedTail = false
        while cursor < lines.count, looked < 6 {
            let raw = lines[cursor].trimmingCharacters(in: .whitespacesAndNewlines)
            cursor += 1
            looked += 1
            if ocrIsNoiseOrPunctuation(raw) { continue }
            let compact = raw.replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
            if ocrAddressNegativeWords.contains(where: { compact.hasPrefix($0) }) { break }
            if result.contains("（") || result.contains("(") {
                if ocrParenBalance(result) > 0 {
                    result += compact
                    continue
                }
                break
            }
            if compact.hasPrefix("（") || compact.hasPrefix("(") {
                result += compact
                continue
            }
            // 「王祥庄卫生院南30米快」＋「递驿站」：只接短中文尾行，随后由
            // cleanStructuredOCRAddress 去掉末尾泛称「快递驿站」。
            if !appendedTail, ocrIsShortChineseTail(compact) {
                result += compact
                appendedTail = true
                continue
            }
            break
        }
        return result
    }

    private static func cleanStructuredOCRAddress(_ raw: String) -> String? {
        var value = raw
            .replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "(", with: "（")
            .replacingOccurrences(of: ")", with: "）")
            .trimmingCharacters(in: CharacterSet(charactersIn: "：:，,、；;。.!！?？-—→<>《》「」"))
        while value.hasSuffix("快递驿站") {
            value = String(value.dropLast("快递驿站".count))
        }
        return value.count >= 3 ? value : nil
    }

    private static func ocrLocationMarks(in lines: [String]) -> [OCRLocationMark] {
        var marks: [OCRLocationMark] = []
        for (index, line) in lines.enumerated() {
            if let pair = ocrSeparatorLocation(from: line) {
                let joined = ocrAddressWithContinuation(from: lines, after: index, initial: pair.address)
                marks.append(OCRLocationMark(index: index,
                                             station: pair.station,
                                             address: cleanStructuredOCRAddress(joined)))
                continue
            }
            if line.contains("｜") || line.contains("|") || line.contains("丨") { continue }
            guard let station = normalizedStationName(line) else { continue }
            var cursor = index + 1
            var looked = 0
            while cursor < lines.count, looked < 8 {
                let raw = lines[cursor].trimmingCharacters(in: .whitespacesAndNewlines)
                cursor += 1
                looked += 1
                if ocrIsNoiseOrPunctuation(raw) { continue }
                let compact = raw.replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
                if ocrStationBadWords.contains(where: { compact.contains($0) }) { break }
                if normalizedStationName(compact) != nil { break }
                if let address = cleanStructuredOCRAddress(compact) {
                    marks.append(OCRLocationMark(index: index, station: station, address: address))
                }
                break
            }
        }
        return marks
    }

    // MARK: - 合并行 OCR 扫描
    //
    // 「识别出的文字」在 App 里会按 120 字符合并成一条长行。合并后
    // 「驿站—地址—按钮—快递公司—下一个取件码」可能全在同一行里，
    // 不能再用「按行号找前后行」的模型。这里直接按全文里的驿站后缀和
    // 取件码位置切片，再按字符位置把二者配对。

    private struct OCRSpanLocation {
        let range: Range<String.Index>
        let station: String
        let address: String?
    }

    private static let ocrSpanStationSuffixes = ["代收点", "自提点"]
    private static let ocrSpanStationPrefixTokens = [
        "待取件", "待取", "取件", "复制", "分享取件", "电话", "拨打电话", "导航",
        "物流服务", "全部", "查看全部快递", "查看", "收货地址", "收件地址",
        "包裹", "快件", "存放至", "暂存至",
    ]
    private static let ocrSpanSkipAfterStation = [
        "拨打电话", "电话", "导航", "复制", "分享取件", "查看全部快递",
    ]
    private static let ocrSpanAddressStopWords = [
        "拨打电话", "复制", "快递员", "订单编号", "收货地址", "收件地址",
        "分享取件", "查看全部快递", "展开", "收起", "待取件", "订阅提醒",
        "取件码", "取货码", "电话", "支持退换货", "支持退换", "退换货", "包邮",
        "中通快递", "申通快递", "圆通快递", "韵达快递", "极兔速递", "极免速递",
        "邮政快递包裹", "邮政快递", "邮政电商标快", "顺丰速运",
        "中通快递：", "中通快递:", "申通快递：", "申通快递:",
        "圆通快递：", "圆通快递:", "韵达快递：", "韵达快递:",
        "极兔速递：", "极兔速递:", "极免速递：", "极免速递:",
        "邮政快递：", "邮政快递:", "邮政电商标快：", "邮政电商标快:",
    ]

    /// 没有「代收点 / 驿站」后缀、直接以品牌名出现的取件点（如「兔喜生活」「丰巢」）。
    private static let ocrSpanStandaloneBrands = [
        "兔喜快递超市", "兔喜生活超市", "兔喜生活", "菜鸟驿站", "妈妈驿站",
        "快宝驿站", "韵达快递超市", "多多代收点", "中邮驿站", "邮政驿站",
        "驿收发", "蜂站", "递管家", "丰巢快递柜", "丰巢", "熊猫快收",
        "近邻宝", "格格货栈",
    ]

    /// OCR 会把换行处的「拨打电话」按钮插进地址中间（如「馨月」+「拨打电话」+「湖南门」）。
    /// 这些是界面按钮，不是地点内容；先把它们去掉，后续的地址才不会被截断。
    private static let ocrSpanInlineNoise = [
        "拨打电话", "拔打电话", "援打电话", "及打电话", "打电话",
        "支持退换货", "支持退换", "退换货",
    ]

    /// 常见 OCR 形近字纠错（只作用于 OCR 取件点/地址字段，正常短信不走这里）。
    private static let ocrSpanAliasReplacements: [(String, String)] = [
        ("兔嘉快递超市", "兔喜快递超市"),
        ("兔客快递超市", "兔喜快递超市"),
        ("兔客生活", "兔喜生活"),
        ("兔嘉生活", "兔喜生活"),
        ("兔专生活", "兔喜生活"),
        ("兔專生活", "兔喜生活"),
        ("兔露生活", "兔喜生活"),
        ("免喜生活", "兔喜生活"),
        ("免森生活", "兔喜生活"),
        ("免落生活", "兔喜生活"),
        ("兔喜生活", "兔喜生活"),
        ("兔嘉", "兔喜"),
        ("兔客", "兔喜"),
        ("兔专", "兔喜"),
        ("兔專", "兔喜"),
        ("兔露", "兔喜"),
        ("六朝", "六期"),
    ]

    private static let ocrSpanBeforeStationStops = [
        "取件码", "取货码", "复制", "分享取件", "拨打电话", "电话", "导航",
        "物流服务", "全部", "查看全部快递", "已签收", "待取件", "订单编号",
        "收货地址", "收件地址", "【", "】", "｜", "|", "\n",
    ]

    private static let ocrSpanCodeRegex: NSRegularExpression? =
        try? NSRegularExpression(pattern: "(?:取件码|取货码)[\\s:：]*([0-9A-Za-z][0-9A-Za-z\\-－]{1,20})")

    private static func ocrSpanIsCJK(_ ch: Character) -> Bool {
        ch.unicodeScalars.allSatisfy { (0x4E00...0x9FFF).contains($0.value) }
    }

    private static func ocrSpanPreclean(_ raw: String) -> String {
        var value = normalizeOCRStoreSeparator(raw)
        for noise in ocrSpanInlineNoise {
            value = value.replacingOccurrences(of: noise, with: "")
        }
        for (bad, good) in ocrSpanAliasReplacements where bad != good {
            value = value.replacingOccurrences(of: bad, with: good)
        }
        return value
    }

    /// 「站名｜地址」分割出来的左侧不能其实是地址（如「张掖市…南门兔喜生活｜…」）。
    /// 已知品牌直接认可；未知店名要求不含行政区/门牌词，并具有门店后缀。
    private static func ocrSpanLooksLikeStationName(_ raw: String) -> Bool {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.count >= 2, value.count <= 18, value.contains(where: ocrSpanIsCJK) else { return false }
        if ocrSpanStandaloneBrands.contains(where: { value.hasPrefix($0) }) { return true }
        if ocrStationBadWords.contains(where: { value.contains($0) }) { return false }
        if value.contains(where: { $0.isASCII && $0.isNumber }) { return false }
        let storeSuffixes = ["超市", "便利店", "商店", "驿站", "代收点", "自提点",
                             "快递柜", "快递超市", "百货", "水果店", "药房", "小店", "生鲜"]
        if storeSuffixes.contains(where: { value.hasSuffix($0) }) { return true }
        let addressWords = ["省", "市", "县", "区", "乡", "镇", "村", "路", "街", "巷",
                            "号", "栋", "楼", "幢", "院", "小区", "花园", "公寓", "广场", "门"]
        if addressWords.contains(where: { value.contains($0) }) { return false }
        return value.count <= 10
    }

    /// 把「站名｜地址」左侧归一成真正的驿站名：
    /// 已知品牌取品牌名（兔喜生活蓝山公馆六期店 → 兔喜生活），
    /// 未知店名保留（家佳福超市 → 家佳福超市），并去掉「代收点 / 自提点」泛称。
    private static func ocrSpanCanonicalStation(_ raw: String) -> String? {
        var value = ocrSpanPreclean(raw)
            .replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "：:，,、；;。.!！?？-—→<>《》「」｜|丨()（）"))
        guard value.count >= 2, value.count <= 20, value.contains(where: ocrSpanIsCJK) else { return nil }
        if let brand = ocrSpanStandaloneBrands.first(where: { value.hasPrefix($0) }) {
            return brand
        }
        guard !ocrStationBadWords.contains(where: { value.contains($0) }) else { return nil }
        guard !value.contains(where: { $0.isASCII && $0.isNumber }) else { return nil }
        for suffix in ["代收点", "自提点"] where value.hasSuffix(suffix) {
            value.removeLast(suffix.count)
        }
        let generic: Set<String> = ["快递驿站", "驿站", "代收点", "自提点", "快递柜", "快递超市", "超市"]
        guard !generic.contains(value) else { return nil }
        return value.count >= 2 ? value : nil
    }

    private static func ocrSpanStationBeforeSuffix(_ prefix: String) -> String? {
        let compact = prefix
            .replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
        guard !compact.isEmpty else { return nil }
        // 「已放入代收点」「暂存至驿站」是动作文案，不是驿站名；否则后续的
        // 左侧裁短会把「放入」误当成一个合法驿站。
        if ["放入", "暂存", "存放", "派送", "送达"].contains(where: { compact.contains($0) }) {
            return nil
        }

        // 先截掉上一个地址/数字/ASCII 符号之前的内容，再截掉常见的界面按钮词。
        var tail = compact
        var lastNonCJK: String.Index?
        for idx in tail.indices where !ocrSpanIsCJK(tail[idx]) {
            lastNonCJK = idx
        }
        if let last = lastNonCJK {
            tail = String(tail[tail.index(after: last)...])
        }
        var best = tail.startIndex
        for token in ocrSpanStationPrefixTokens {
            var search = tail.startIndex
            while let r = tail.range(of: token, range: search..<tail.endIndex) {
                if r.upperBound > best { best = r.upperBound }
                search = r.upperBound
            }
        }
        if best > tail.startIndex { tail = String(tail[best...]) }
        while let first = tail.first, !ocrSpanIsCJK(first) { tail.removeFirst() }

        if let station = normalizedStationName(tail) { return station }
        // 前一个地址恰好以汉字结尾时，再从左侧逐字裁短找最长合法驿站名。
        let chars = Array(tail)
        if chars.count > 3 {
            for start in 1..<min(chars.count - 2, 14) {
                if let station = normalizedStationName(String(chars[start...])) {
                    return station
                }
            }
        }
        return nil
    }

    /// 「张掖市甘州区甘州院子南门兔喜生活」这种地址在左、品牌名在右的写法。
    /// 截图里品牌偶尔会被 OCR 拆到按钮两侧，但左侧这一段已足够完整，
    /// 直接沿品牌名向左找最近一次界面噪音之后的地点文字。
    private static func ocrSpanAddressBeforeStation(_ text: String,
                                                    stationStart: String.Index,
                                                    brand: String) -> String? {
        guard stationStart > text.startIndex else { return nil }
        let windowStart = text.index(stationStart, offsetBy: -90, limitedBy: text.startIndex) ?? text.startIndex
        let window = String(text[windowStart..<stationStart])
        var cut = window.startIndex
        for token in ocrSpanBeforeStationStops {
            var search = window.startIndex
            while let r = window.range(of: token, range: search..<window.endIndex) {
                if r.upperBound > cut { cut = r.upperBound }
                search = r.upperBound
            }
        }
        var tail = String(window[cut...])
        // 取件码和地址经常紧贴在一起：「取件码7-86张掖市…」。
        tail = tail.replacingOccurrences(
            of: #"^\s*(?:取件码|取货码)?\s*[0-9A-Za-z][0-9A-Za-z\-－]{1,20}"#,
            with: "", options: .regularExpression)
        tail = tail.trimmingCharacters(
            in: CharacterSet(charactersIn: "：:，,、；;。.!！?？-—→<>《》「」()（） "))
        guard tail.count >= 4, tail.contains(where: ocrSpanIsCJK) else { return nil }
        guard ocrLocationWords.contains(where: { tail.contains($0) }) else { return nil }
        guard !ocrStationBadWords.contains(where: { tail.contains($0) }) else { return nil }
        return ocrSpanCleanAddress(tail + brand)
    }

    /// 截掉 OCR 粘在完整地址后面的商品规格/广告尾巴（如「店具500ml」）。
    private static func ocrSpanTrimAddressTailNoise(_ raw: String) -> String {
        var value = raw
        // 括号门店名 + 可选「店/馆」之后若只剩含数字/英文的非地址碎片，直接截到门店后缀。
        if let close = value.lastIndex(of: "）") {
            var cut = value.index(after: close)
            if cut < value.endIndex, "店馆".contains(value[cut]) {
                cut = value.index(after: cut)
            }
            let rest = value[cut...]
            if !rest.isEmpty,
               rest.contains(where: { $0.isNumber || $0.isASCII }),
               !rest.contains(where: { "号楼栋室单元层街路巷弄区期".contains($0) }) {
                value = String(value[..<cut])
            }
        }
        // 其余地址尾部若是「500ml」「2kg」这类规格词，去掉规格及紧贴它的那个误识别汉字。
        let pattern = "(?i)[0-9]+(?:\\.[0-9]+)?\\s*(?:ml|mL|ML|l|L|g|kg|mg|cm|mm|元|件|瓶|包|袋|盒|支|片)\\s*$"
        if let regex = try? NSRegularExpression(pattern: pattern),
           let match = regex.firstMatch(in: value, range: NSRange(location: 0, length: (value as NSString).length)),
           let range = Range(match.range, in: value), range.upperBound == value.endIndex {
            var prefix = String(value[..<range.lowerBound])
            let stationEndings = "店馆区楼栋室单元层街路巷弄号期庄院园门米站"
            if let last = prefix.last, ocrSpanIsCJK(last), !stationEndings.contains(last) {
                let withoutNoise = String(prefix.dropLast())
                if let previous = withoutNoise.last, stationEndings.contains(previous) {
                    prefix = withoutNoise
                }
            }
            value = prefix
        }
        return value
    }

    private static func ocrSpanCleanAddress(_ raw: String) -> String? {
        var value = ocrSpanPreclean(raw)
            .replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "(", with: "（")
            .replacingOccurrences(of: ")", with: "）")
            .replacingOccurrences(of: "包邮", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "：:，,、；;。.!！?？-—→<>《》「」｜|丨"))
        value = ocrSpanTrimAddressTailNoise(value)
        let trailingNoise = ["支持退换货", "支持退换", "退换货", "包邮"]
        var trimmedNoise = true
        while trimmedNoise {
            trimmedNoise = false
            for noise in trailingNoise where value.hasSuffix(noise) {
                value.removeLast(noise.count)
                value = value.trimmingCharacters(in: CharacterSet(charactersIn: "：:，,、；;。.!！?？-—→<>《》「」｜|丨 "))
                trimmedNoise = true
            }
        }
        // 地址写到驿站品牌名后，截图里偶尔还粘着 OCR 认错的「支持退换货」按钮。
        // 品牌名后若只剩非地址后缀（如「皮特调換煲」），在品牌名处截断；
        // 但「兔喜生活（甘州院子店）」这类括号门店名不能截。
        var lastBrand: Range<String.Index>?
        for brand in ocrSpanStandaloneBrands {
            if let r = value.range(of: brand, options: .backwards) {
                if lastBrand == nil || r.upperBound > lastBrand!.upperBound { lastBrand = r }
            }
        }
        if let brandRange = lastBrand {
            let suffix = value[brandRange.upperBound...]
            if !suffix.isEmpty {
                let first = suffix.first!
                let addressContinuation = "（(）店路街巷号栋楼幢单门侧旁对南东西北区期小".contains(first)
                    || ocrLocationWords.contains(where: { suffix.contains($0) })
                if !addressContinuation { value = String(value[..<brandRange.upperBound]) }
            }
        }
        while value.hasSuffix("快递驿站") {
            value = String(value.dropLast("快递驿站".count))
        }
        value = value.trimmingCharacters(in: CharacterSet(charactersIn: "：:，,、；;。.!！?？-—→<>《》「」｜|丨"))
        guard value.count >= 3, value.contains(where: ocrSpanIsCJK) else { return nil }
        return value
    }

    private static func ocrSpanAddressAfterStation(_ text: String,
                                                   suffixEnd: String.Index) -> String? {
        var idx = suffixEnd
        let punctuation = CharacterSet(charactersIn: "｜|丨。.·•，,；;：:、→>》」")
        while idx < text.endIndex {
            let ch = text[idx]
            if ch.isWhitespace || (String(ch).trimmingCharacters(in: punctuation).isEmpty) {
                idx = text.index(after: idx)
                continue
            }
            let rest = text[idx...]
            if let skip = ocrSpanSkipAfterStation.first(where: { rest.hasPrefix($0) }) {
                idx = text.index(idx, offsetBy: skip.count)
                continue
            }
            break
        }
        guard idx < text.endIndex else { return nil }
        let firstRest = text[idx...]
        if firstRest.hasPrefix("取件码") || firstRest.hasPrefix("取货码") ||
            firstRest.hasPrefix("快递员") || firstRest.hasPrefix("订单") {
            return nil
        }

        let start = idx
        var cursor = idx
        var depth = 0
        var end = start
        while cursor < text.endIndex {
            let ch = text[cursor]
            if ch == "（" || ch == "(" { depth += 1 }
            if ch == "）" || ch == ")" , depth > 0 { depth -= 1 }
            if depth == 0 {
                if ch.isNewline { break }
                let rest = text[cursor...]
                if cursor > start {
                    if rest.hasPrefix("快递驿站") { break }
                    if ocrSpanAddressStopWords.contains(where: { rest.hasPrefix($0) }) { break }
                }
            }
            cursor = text.index(after: cursor)
            end = cursor
        }
        var candidate = String(text[start..<end])
        // 列表页地址后可能粘着商品标题（如「…聚闲农庄八角杯」），地址里的
        // 农庄/庄园名就是终点，不再把后面的标题带进去。
        if let farm = candidate.range(of: "农庄") {
            candidate = String(candidate[..<farm.upperBound])
        }

        // OCR 把「快」和「递驿站」拆到按钮两侧，或把括号店名排在按钮后面。
        var look = text[end...]
        while let first = look.first, first.isWhitespace { look = look.dropFirst() }
        if let skip = ocrSpanSkipAfterStation.first(where: { look.hasPrefix($0) }) {
            look = look.dropFirst(skip.count)
        }
        while let first = look.first, first.isWhitespace { look = look.dropFirst() }
        if candidate.hasSuffix("快"), look.hasPrefix("递驿站") {
            candidate += "递驿站"
        } else if look.hasPrefix("（") || look.hasPrefix("(") {
            var paren = ""
            var depth = 0
            for ch in look {
                paren.append(ch)
                if ch == "（" || ch == "(" { depth += 1 }
                if ch == "）" || ch == ")" { depth -= 1 }
                if depth == 0 { break }
                if paren.count > 30 { break }
            }
            if depth == 0 { candidate += paren }
        }
        return ocrSpanCleanAddress(candidate)
    }

    private static func ocrSpanLocationMarks(in text: String) -> [OCRSpanLocation] {
        let normalized = ocrSpanPreclean(text)
        var marks: [OCRSpanLocation] = []
        var barBlockedRanges: [Range<String.Index>] = []
        var searchStart = normalized.startIndex
        while searchStart < normalized.endIndex {
            var found: Range<String.Index>?
            for suffix in ocrSpanStationSuffixes {
                if let r = normalized.range(of: suffix, range: searchStart..<normalized.endIndex) {
                    if found == nil || r.lowerBound < found!.lowerBound { found = r }
                }
            }
            guard let suffixRange = found else { break }
            let suffixEnd = suffixRange.upperBound
            let windowStart = normalized.index(suffixEnd, offsetBy: -18, limitedBy: normalized.startIndex) ?? normalized.startIndex
            let prefix = String(normalized[windowStart..<suffixEnd])
            if let station = ocrSpanStationBeforeSuffix(prefix) {
                let address = ocrSpanAddressAfterStation(normalized, suffixEnd: suffixEnd)
                if !marks.contains(where: { $0.range == suffixRange }) {
                    marks.append(OCRSpanLocation(range: suffixRange, station: station, address: address))
                }
            }
            searchStart = suffixEnd
        }

        // 通用「任意驿站名｜完整地址」布局（如「家佳福超市｜甘州院子南门西侧」）。
        // 不依赖驿站品牌词表：左侧是短中文站点名、右侧是地址，就按分隔符拆开。
        var barSearch = normalized.startIndex
        while barSearch < normalized.endIndex {
            let bars = ["｜", "|", "丨"].compactMap {
                normalized.range(of: $0, range: barSearch..<normalized.endIndex)
            }
            guard let barRange = bars.min(by: { $0.lowerBound < $1.lowerBound }) else { break }
            barSearch = barRange.upperBound
            let windowStart = normalized.index(barRange.lowerBound, offsetBy: -60,
                                               limitedBy: normalized.startIndex) ?? normalized.startIndex
            let window = String(normalized[windowStart..<barRange.lowerBound])
            var cut = window.startIndex
            for token in ocrSpanBeforeStationStops {
                var search = window.startIndex
                while let r = window.range(of: token, range: search..<window.endIndex) {
                    if r.upperBound > cut { cut = r.upperBound }
                    search = r.upperBound
                }
            }
            var left = String(window[cut...])
            left = left.replacingOccurrences(
                of: #"^\s*(?:取件码|取货码)?\s*[0-9A-Za-z][0-9A-Za-z\-－]{1,20}"#,
                with: "", options: .regularExpression)
            left = left.trimmingCharacters(in: CharacterSet(charactersIn: "：:，,、；;。.!！?？-—→<>《》「」()（） "))
            guard ocrSpanLooksLikeStationName(left) else { continue }
            guard let station = ocrSpanCanonicalStation(left) else { continue }
            let address = ocrSpanAddressAfterStation(normalized, suffixEnd: barRange.upperBound)
            barBlockedRanges.append(windowStart..<barRange.upperBound)
            if !marks.contains(where: { $0.range == barRange }) {
                marks.append(OCRSpanLocation(range: barRange, station: station, address: address))
            }
        }

        // 不是所有截图都写「代收点」。像「张掖市甘州区甘州院子南门兔喜生活」
        // 这种品牌名直接跟在地址末尾的，也作为一个取件点标记。
        for brand in ocrSpanStandaloneBrands {
            var search = normalized.startIndex
            while search < normalized.endIndex,
                  let range = normalized.range(of: brand, range: search..<normalized.endIndex) {
                search = range.upperBound
                let after = normalized[range.upperBound...]
                // 已有「代收点 / 自提点」标记时由上面的后缀逻辑负责。
                if after.hasPrefix("代收点") || after.hasPrefix("自提点") { continue }
                if barBlockedRanges.contains(where: { $0.contains(range.lowerBound) }) { continue }
                if marks.contains(where: { $0.range.lowerBound >= range.lowerBound
                    && $0.range.lowerBound <= range.upperBound }) { continue }
                let station = normalizedStationName(brand)
                    ?? normalizedStationName(brand + "代收点")
                    ?? brand
                let addressBefore = ocrSpanAddressBeforeStation(normalized,
                                                                stationStart: range.lowerBound,
                                                                brand: station)
                let address = addressBefore ?? ocrSpanAddressAfterStation(normalized,
                                                                          suffixEnd: range.upperBound)
                if !marks.contains(where: { $0.range == range }) {
                    marks.append(OCRSpanLocation(range: range, station: station, address: address))
                }
            }
        }
        return marks
    }

    private struct OCRSpanCode {
        let range: Range<String.Index>
        let code: String
    }

    private static func ocrSpanCodes(in text: String) -> [OCRSpanCode] {
        guard let regex = ocrSpanCodeRegex else { return [] }
        let ns = text as NSString
        var out: [OCRSpanCode] = []
        var seen: Set<String> = []
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            guard match.numberOfRanges > 1,
                  let full = Range(match.range(at: 0), in: text),
                  let valueRange = Range(match.range(at: 1), in: text) else { continue }
            let code = String(text[valueRange])
                .replacingOccurrences(of: "－", with: "-")
                .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            guard code.count >= 2, seen.insert(code).inserted else { continue }
            out.append(OCRSpanCode(range: full, code: code))
        }
        return out
    }

    /// 截图里的取件点可能是「驿站名代收点｜具体地址」，也可能是两行
    /// 「快宝驿站代收点 / 王祥庄卫生院南30米」。统一拆成驿站名与地址。
    static func ocrPickupLocation(in text: String) -> OCRPickupLocation? {
        guard let mark = ocrSpanLocationMarks(in: text).first else { return nil }
        return OCRPickupLocation(station: mark.station, address: mark.address)
    }

    private static func ocrPickupEntries(in text: String) -> [PickupParseResult] {
        let normalized = ocrSpanPreclean(text)
        let codes = ocrSpanCodes(in: normalized)
        guard !codes.isEmpty else { return [] }
        let marks = ocrSpanLocationMarks(in: normalized)

        var out: [PickupParseResult] = []
        for (codeIndex, code) in codes.enumerated() {
            // 详情页的码在驿站上面，列表页的码在驿站下面：取字符位置最近的一段。
            let before = marks.last(where: { $0.range.upperBound <= code.range.lowerBound })
            let after = marks.first(where: { $0.range.lowerBound >= code.range.upperBound })
            let mark: OCRSpanLocation?
            if let before, let after {
                let beforeStart = normalized.distance(from: normalized.startIndex, to: before.range.lowerBound)
                let afterStart = normalized.distance(from: normalized.startIndex, to: after.range.lowerBound)
                let codeStart = normalized.distance(from: normalized.startIndex, to: code.range.lowerBound)
                mark = (codeStart - beforeStart <= afterStart - codeStart) ? before : after
            } else {
                mark = before ?? after
            }

            // 快递公司只在当前码到下一个码之间找，避免把下一条记录的「中通/极兔」算进来。
            let snippetEnd = codeIndex + 1 < codes.count ? codes[codeIndex + 1].range.lowerBound : normalized.endIndex
            var snippet = String(normalized[code.range.lowerBound..<snippetEnd])
            for location in marks {
                snippet = snippet.replacingOccurrences(of: location.station, with: "")
            }

            guard var item = parse("取件码 \(code.code)", ocrTolerant: true) else { continue }
            item.kind = .code
            item.value = code.code
            item.rawText = text
            item.courier = courierCompany(from: snippet, platform: "")
            item.waybill = extractWaybill(from: codes.count == 1 ? normalized : snippet)
            item.company = ""
            if let mark {
                item.station = mark.station
                // 没有直接地址宁可留空；绝不把按钮、广告或别的驿站地址塞进来。
                item.address = mark.address ?? ""
            } else {
                item.station = ""
                item.address = ""
            }
            out.append(item)
        }
        return out
    }

    /// 从 OCR 文本里补取截图中的取件点地址。
    ///
    /// 只给 `ocrTolerant` 通道使用，且调用方仅在原地址为空时采用：
    ///   · 优先取件码后面的「代收点｜具体位置」右半段；
    ///   · 其次取「暂存至 / 已放入」后的地点；
    ///   · 要求同时带代收点关键词（柜 / 驿站 / 代收点）和位置特征词，
    ///     挡住「丰巢快递柜」这种纯品牌，也挡住普通购物截图里的地名。
    static func ocrPickupAddress(in text: String, code: String?) -> String? {
        let flat = text.replacingOccurrences(of: "\n", with: " ")
        var scored: [(value: String, score: Int)] = []

        func add(_ raw: String, bonus: Int) {
            guard let value = cleanOCRPickupAddress(raw) else { return }
            if let index = scored.firstIndex(where: { $0.value == value }) {
                scored[index].score = max(scored[index].score, bonus + ocrPickupAddressScore(value))
            } else {
                scored.append((value, bonus + ocrPickupAddressScore(value)))
            }
        }

        func truncated(_ value: String) -> String {
            // 取件码后面的 OCR 经常先扫到一排界面按钮：「→ 分享取件 复制 真实地址」。
            // 旧逻辑只要在整段里找到任意噪音就截断，噪音在开头时会直接得到空串，
            // 于是真实地址（快宝驿站代收点｜王祥庄卫生院南30米）永远进不了候选。
            var start = value.startIndex
            while start < value.endIndex {
                let rest = value[start...]
                if let first = rest.first,
                   first.isWhitespace || "→➜➤〉»>".contains(first) {
                    start = value.index(after: start)
                    continue
                }
                if let noise = ocrAddressTrailingNoise.first(where: { rest.hasPrefix($0) }) {
                    start = value.index(start, offsetBy: noise.count)
                    continue
                }
                break
            }
            var end = value.endIndex
            for noise in ocrAddressTrailingNoise {
                guard let range = value[start..<end].range(of: noise) else { continue }
                if range.lowerBound < end { end = range.lowerBound }
            }
            return String(value[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // 1. 取件码后面紧接的取件点（丰巢 App / 订单页常见：品牌｜具体柜位）。
        if let code {
            let compact = Array(code.filter { !$0.isWhitespace })
            let pattern = compact
                .map { NSRegularExpression.escapedPattern(for: String($0)) }
                .joined(separator: #"\s*"#)
            if !pattern.isEmpty,
               let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(
                   in: flat, range: NSRange(flat.startIndex..., in: flat)),
               let range = Range(match.range, in: flat) {
                let limit = flat.index(
                    range.upperBound, offsetBy: 100, limitedBy: flat.endIndex) ?? flat.endIndex
                let tail = truncated(String(flat[range.upperBound..<limit]))
                if let sep = tail.firstIndex(where: { $0 == "｜" || $0 == "|" }) {
                    let left = String(tail[..<sep])
                    let right = String(tail[tail.index(after: sep)...])
                    add(right, bonus: 45)
                    add(left, bonus: 32)
                } else {
                    add(tail, bonus: 35)
                }
            }
        }

        // 2. 「已暂存至 / 已放入代收点」后面的地点。
        if let regex = try? NSRegularExpression(
            pattern: #"(?:暂存至|暂存到|存放至|存放于|已放入|已投放至|投放至|已存至|暂存于)\s*([^，。；;【】]{3,60})"#) {
            let range = NSRange(flat.startIndex..., in: flat)
            for match in regex.matches(in: flat, range: range) {
                guard match.numberOfRanges > 1,
                      let r = Range(match.range(at: 1), in: flat) else { continue }
                add(truncated(String(flat[r])), bonus: 42)
            }
        }

        // 3. 原有的「以柜 / 驿站结尾」兜底也参与评分。
        if let locker = firstMatch(lockerAddressPattern, in: flat) {
            add(locker, bonus: 25)
        }

        return scored.max(by: { $0.score < $1.score })?.value
    }

    private static func cleanOCRPickupAddress(_ raw: String) -> String? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }

        var end = value.endIndex
        for noise in ocrAddressTrailingNoise {
            guard let range = value.range(of: noise) else { continue }
            if range.lowerBound < end { end = range.lowerBound }
        }
        value = String(value[..<end]).trimmingCharacters(in: .whitespacesAndNewlines)

        // 中文地址里的视觉空格（「会所 1 号」）去掉，展示时不要夹空。
        value = value.replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
        value = normalizeOCRStoreSeparator(value)
        value = value.trimmingCharacters(
            in: CharacterSet(charactersIn: "：:，,、；;。.!！?？-—→<>《》「」"))

        guard value.count >= 4, value.count <= 45 else { return nil }
        guard isConfidentOCRPickupAddress(value) else { return nil }
        return value
    }

    /// OCR 常把「快宝驿站代收点｜王祥庄卫生院南30米」里的竖线读成数字 `1`。
    /// 只把紧跟在取件点名词后的 `1`（且后面不是栋/号/楼/柜这类门牌用语）还原成竖线。
    private static func normalizeOCRStoreSeparator(_ value: String) -> String {
        let anchors = ["代收点", "驿站", "超市", "自提点", "快递柜"]
        let excluded: Set<Character> = ["号", "栋", "幢", "楼", "单", "元", "室", "柜", "层", "排", "区", "座"]
        let chars = Array(value)
        var output = ""
        var index = 0
        while index < chars.count {
            let char = chars[index]
            if (char == "1" || char == "|" || char == "｜" || char == "丨"),
               anchors.contains(where: { output.hasSuffix($0) }) {
                let next = index + 1 < chars.count ? chars[index + 1] : nil
                let shouldBeBar: Bool
                if char == "1" {
                    let isChinese = next.map {
                        $0.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) })
                    } ?? false
                    shouldBeBar = isChinese && !(next.map { excluded.contains($0) } ?? false)
                } else {
                    shouldBeBar = true
                }
                if shouldBeBar {
                    output.append("｜")
                    index += 1
                    continue
                }
            }
            output.append(char)
            index += 1
        }
        return output
    }

    private static func isConfidentOCRPickupAddress(_ raw: String) -> Bool {
        let value = raw.replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
        guard (4...45).contains(value.count) else { return false }
        guard !ocrAddressNegativeWords.contains(where: { value.contains($0) }) else { return false }
        guard ocrPickupAnchors.contains(where: { value.contains($0) }) else { return false }
        return ocrLocationWords.contains(where: { value.contains($0) })
    }

    private static func ocrPickupAddressScore(_ value: String) -> Int {
        var score = 0
        for anchor in ["丰巢柜", "快递柜", "菜鸟柜", "格格柜", "兔喜柜"] where value.hasSuffix(anchor) {
            score += 12
        }
        for anchor in ["驿站", "代收点", "自提点", "兔喜生活", "菜鸟驿站"] where value.contains(anchor) {
            score += 10
        }
        for word in ["小区", "会所", "花园", "广场", "公寓", "大厦", "超市", "便利", "路", "街", "号", "栋", "单元"] where value.contains(word) {
            score += 2
        }
        if (8...32).contains(value.count) { score += 3 }
        // 光秃秃的品牌名（「丰巢快递柜」）不能压过「枫情水岸会所1号丰巢柜」。
        if value.count <= 10 && ["丰巢快递柜", "快递柜", "菜鸟驿站"].contains(value) {
            score -= 8
        }
        return score
    }

    /// 驿站地址归一（2026-11-24 开发者定）。
    ///
    /// 「甘州院子」和「馨月湖」是**同一个门的两个叫法**（甘州院子南门 = 馨月湖南门），
    /// 兔喜生活就开在那个门。语料库 514 条里，同时出现两者的 44 条全是这个门：
    /// ```
    /// 【兔喜生活】您有包裹已到达院子馨月湖南门店，取件码为X，地址:甘州院子南门馨月湖南门兔喜生活
    /// 【兔喜生活】您有快递已暂存院子馨月湖南门店，暂存码X      ← 地址被锚断成「湖南门店」
    /// ```
    ///
    /// 🔴 判据必须**精确**，两条同时成立才动手：
    ///   ① 短信平台恰好是「兔喜生活」（不是"含兔喜生活"，是【】里就这几个字）；
    ///   ② 文本里出现「甘州院子」或「馨月湖」。
    /// 只提兔喜生活、不涉这两个小区的短信**不走这条**
    /// （语料里的蓝山公馆六期西门 / 长江路14号驿站1号 / 张二饭店斜对面，共 9 条）。
    ///
    /// ⚠️ 这是**用户所在城市的固定驿站关系**，不是通用规律 ——
    /// 换个城市这套词就对不上了，所以判据收得很紧，宁可不动。
    static func standardizedStationAddress(platform: String, text: String) -> String? {
        guard platform == "兔喜生活" else { return nil }
        guard text.contains("甘州院子") || text.contains("馨月湖") else { return nil }
        return "馨月湖南门兔喜生活"
    }

    /// 合并「取件点｜地址」与「收货地址：…」。
    ///
    /// 只在**两处都有、且取件点确实是地址形态**时动手；别的情况下返回 nil，不动原结果。
    static func mergedPickupAndShippingAddress(in text: String) -> String? {
        // 取件点：竖线左边，必须像地址（否则是「家佳福超市｜…」这种店名，不是地址）
        let addressWords = ["省", "区", "县", "镇", "乡", "路", "街", "号", "栋", "院子", "小区"]
        let lines = text.components(separatedBy: "\n")
        var pickup: String?
        for (index, rawLine) in lines.enumerated() {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard let sep = line.firstIndex(where: { $0 == "｜" || $0 == "|" }) else { continue }
            let left = String(line[line.startIndex..<sep])
                .replacingOccurrences(of: "\n", with: "")
                .trimmingCharacters(in: .whitespaces)
            var right = String(line[line.index(after: sep)...])
                .replacingOccurrences(of: "\n", with: "")
                .trimmingCharacters(in: .whitespaces)

            // 🔴 括号常被 OCR 断成两行：「…南门西侧（家佳福」+「超市）皮持退換货」
            //    不接上就会丢掉店名，地址只剩「南门西侧」。
            if right.contains("（"), !right.contains("）") {
                var cursor = index + 1
                let uiNoise: Set<String> = ["拨打电话", "拔打电话", "复制", "展开", "收起", "物流服务"]
                while cursor < lines.count, !right.contains("）"), right.count < 60 {
                    let next = lines[cursor].trimmingCharacters(in: .whitespaces)
                    // 中间夹着的按钮行不能拼进地址（「家佳福拨打电话超市」）
                    if !uiNoise.contains(next) { right += next }
                    cursor += 1
                }
                // 括号闭合后把后面的杂字截掉
                if let close = right.firstIndex(of: "）") {
                    right = String(right[...close])
                }
            }

            // 竖线左边像地址 → 用它（「张掖市甘州区甘州院子南门兔喜生活｜…」）
            // 左边是店名 → 用右边（「家佳福超市｜甘州院子南门西侧（家佳福超市）」）
            let candidate = addressWords.contains(where: { left.contains($0) }) ? left : right
            guard candidate.count >= 6, candidate.count <= 40,
                  addressWords.contains(where: { candidate.contains($0) }) else { continue }
            pickup = candidate
            break
        }
        guard let point = pickup else { return nil }

        var merged = point
        // OCR 把一行截断时会留下没闭合的「（家佳福」—— 去掉这个残尾
        merged = merged.replacingOccurrences(of: #"（[^）]*$"#, with: "",
                                             options: .regularExpression)
        // 括号里是**店名**时提到门牌后面（2026-11-24 开发者）：
        // 「甘州院子南门西侧（家佳福超市）」→「甘州院子南门家佳福超市」
        // —— 家佳福超市就在南门，方位词和括号反而绕。
        merged = inliningStoreName(merged)
        // 🔴 2026-11-24 开发者：**没有省市区就不要补**。
        //    「甘州院子」本身就是小区名，加上「南门家佳福超市」已经能导航；
        //    再从「收货地址：甘肃省…」搬前缀过来，只会把地址撑长、还容易搬错。
        //    取件点自带什么就保留什么，一个前缀都不加。
        return merged.count >= 6 ? merged : nil
    }

    /// 把「…南门西侧（家佳福超市）」里的店名提出来接到门牌后面。
    ///
    /// 只认括号内是**店铺**（超市 / 驿站 / 便利店 / 商店 / 小卖部 / 门市）的情况；
    /// 括号里如果是别名、说明、电话号码之类，原样保留。
    static func inliningStoreName(_ address: String) -> String {
        guard let open = address.firstIndex(where: { $0 == "（" || $0 == "(" }),
              let close = address[open...].firstIndex(where: { $0 == "）" || $0 == ")" })
        else { return address }

        let store = String(address[address.index(after: open)..<close])
            .trimmingCharacters(in: .whitespaces)
        let storeWords = ["超市", "驿站", "便利店", "商店", "小卖部", "门市", "代收点"]
        guard !store.isEmpty, storeWords.contains(where: { store.contains($0) }) else { return address }

        var head = String(address[..<open])
        for suffix in ["西侧", "东侧", "南侧", "北侧", "旁边", "对面", "楼下", "门口"]
        where head.hasSuffix(suffix) {
            head = String(head.dropLast(suffix.count))
            break
        }
        head = head.trimmingCharacters(in: .whitespaces)
        guard head.count >= 4 else { return address }
        return head + store
    }

    /// 折叠地址中**紧邻重复**的短语，如「…兔喜快递柜兔喜快递柜取件」→「…兔喜快递柜取件」。
    ///
    /// 只处理 3–8 字、至少包含一个汉字的重复片段，且最多折 3 次 ——
    /// 避免把「1111 号」这类数字或正常叠词也折掉。
    private static func collapseRepeatedTail(_ text: String) -> String {
        var value = text
        for _ in 0..<3 {
            var didCollapse = false
            let chars = Array(value)
            // 窗外长度从长到短试，优先折掉最长的重复块
            outer: for length in stride(from: min(8, chars.count / 2), through: 3, by: -1) {
                guard chars.count >= length * 2 else { continue }
                for start in 0...(chars.count - length * 2) {
                    let head = String(chars[start..<(start + length)])
                    let next = String(chars[(start + length)..<(start + length * 2)])
                    guard head == next, head.contains(where: { $0.isLetter }) else { continue }
                    let folded = String(chars[0..<(start + length)]) + String(chars[(start + length * 2)...])
                    value = folded
                    didCollapse = true
                    break outer
                }
            }
            if !didCollapse { break }
        }
        return value
    }

    /// 去掉包裹整段文本的括号：「(北门架子上)」→「北门架子上」。
    /// 只处理「首尾成对且内部不含另一半括号」的情况，避免削掉正常括注。
    private static func trimWrappingParens(_ text: String) -> String {
        let pairs: [(Character, Character)] = [("（", "）"), ("(", ")"), ("【", "】")]
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = value.first, let last = value.last, first != last else { return value }
        for (open, close) in pairs where first == open && last == close {
            let inner = String(value.dropFirst().dropLast())
            guard !inner.isEmpty,
                  !inner.contains(open), !inner.contains(close) else { return value }
            value = inner.trimmingCharacters(in: .whitespacesAndNewlines)
            break
        }
        return value
    }

    /// 地址字段的整段弃用黑名单（精确匹配）
    /// 地址**开头**是这些词 → 一定是界面文案，不是地址（2026-11-24 详情页实测）
    private static let AddressUIPrefixes = [
        "开启", "关闭", "展开", "复制", "签收", "物流服务", "拨打电话", "前往", "订单编号",
    ]

    private static let AddressFalseAnchors: Set<String> = [
        "派送", "派件", "投递", "送达", "上门", "代收点", "自提柜",
    ]

    // MARK: - OCR 来源的多假设解析

    /// 面向 OCR 文本的解析入口。
    ///
    /// **为什么需要单独一条入口**：公式的 lookbehind 是定长的（ICU 限制），
    /// 一旦锚点被切开就再也接不回来 —— 而 OCR 恰恰会在**视觉折行**处插入换行，
    /// 例如把「取件码为C-4082」读成两行「取件码」+「为C-4082」，
    /// 使 `取件码为` 这个锚点中间多出一个 `\n`，公式随即失配。
    /// 这个换行来自排版折行、并非语义分段，无法先验判断，只能生成若干候选逐个尝试。
    ///
    /// 候选顺序按「越保守越靠前」排列，命中即止。
    static func parseOCR(_ raw: String) -> PickupParseResult? {
        for candidate in OCRTextNormalizer.candidates(raw) {
            if let parsed = parse(candidate, ocrTolerant: true) { return parsed }
        }
        return nil
    }

    // MARK: - 一次多条

    /// 把一段文本切成若干「独立短信段」。
    ///
    /// **为什么需要**：一次粘贴常常就是好几条短信（从短信 App 多选复制），
    /// 一张截图里也常有 2–4 条。`parseOCR` 是「命中第一条就收工」，
    /// 拿它处理这种输入会把后面的全丢掉。
    ///
    /// **切法**：快递短信几乎都以「【品牌】」起头，所以
    /// - 以「【」开头的行 → 开启新的一段；
    /// - 不以「【」开头的行 → 视作**上一条的视觉折行**，直接接回去（不加空格）。
    ///
    /// 第二条规则是关键：OCR 在视觉折行处会插 `\n`，如果见换行就切，
    /// 一条短会被误切成两条半截的，反而全都解析不出来。
    static func segments(_ raw: String) -> [String] {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let lines = normalized
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        guard !lines.isEmpty else { return [] }

        // 🔴 2026-11-24：短信**列表截图**里，每行左侧的「号码标签」图标会被 OCR
        //    识别成 1–2 个汉字，粘在「【」前面（"固【妈妈驿站】"、"国号【湖北兴润商业】"）。
        //    于是**一行都不以「【」开头**，下面那个 `hasPrefix("【")` 判断直接失败，
        //    整张图退化成一段 —— 一条图里三条取件码只认出第一条，
        //    而且地址锚点会串到前面那条无关短信上（实测：地址变成"姚家港化工"）。
        //    先在判断之前把「【」前面那点噪声剥掉。
        let cleaned = lines.map(strippingLeadingNoise)

        // 「多条」的形态有两种：
        //   ① 品牌行 —— 用户从短信 App 复制的纯文本；
        //   ② 号码行 + 紧随的时间行 —— 短信**列表截图**的每条抬头。
        let hasBrandLine = cleaned.contains { isBrandLine($0) }
        let hasHeaderBlock = zip(cleaned, cleaned.dropFirst()).contains {
            isBareNumberLine($0.0) && isTimestampLine($0.1)
        }

        // 🔴 2026-11-24：快递详情页（菜鸟/驿站 App 的包裹页）整页**只讲一个包裹**，
        //    但页面上有「【驿站】包裹已签收！」这类行 —— 会被当成品牌行切开，
        //    结果「收货地址：…」落到另一段，取件码那段的地址就空了（实测第三张图）。
        //    详情页特征：有「订单编号」这种短信里绝不会出现的字段。
        //    这种情况整页当一条，不切段。
        if raw.contains("订单编号"), !hasHeaderBlock {
            return [normalized.trimmingCharacters(in: .whitespacesAndNewlines)]
        }

        // 两种形态都不像 → 整体当一条处理（可能是单行裸码，也可能是不带品牌括号的短信）。
        guard hasBrandLine || hasHeaderBlock else {
            return [normalized.trimmingCharacters(in: .whitespacesAndNewlines)]
        }

        var out: [String] = []
        var current = ""
        for (index, line) in cleaned.enumerated() {
            // 号码行 + 下一行是时间 ⇒ 这是列表里的一条短信的抬头，号码与时间都不进正文。
            // 用「下一行必须是时间」做双条件：正文里单独一行的运单号（12 位数字）
            // 不能被误判成分条边界，否则那条短会被从中间劈开。
            if isBareNumberLine(line),
               index + 1 < cleaned.count,
               isTimestampLine(cleaned[index + 1]) {
                if !current.isEmpty { out.append(current) }
                current = ""
                continue
            }

            // 段首的时间行同样丢掉（"12:27 >" 这种带上箭头的也算）。
            if current.isEmpty, isTimestampLine(line) { continue }

            if line.hasPrefix("【") {
                if !current.isEmpty { out.append(current) }
                current = line
            } else {
                current = current.isEmpty ? line : current + line
            }
        }
        if !current.isEmpty { out.append(current) }

        return out
    }

    /// 剥掉「【」前面的 OCR 噪声。
    ///
    /// 短信列表左侧那个号码标签图标，OCR 常给出 `数` / `固` / `超` / `国号` 之类，
    /// 粘成 "固【妈妈驿站】"。只在**前缀不超过 3 个字、且全是汉字**时动手 ——
    /// 正常短信不会这样开头，误伤面极小；"您好【菜鸟驿站】" 这种被剥掉"您好"
    /// 也不影响解析（品牌与正文都在【】之后）。
    private static func strippingLeadingNoise(_ line: String) -> String {
        guard let bracket = line.firstIndex(of: "【") else { return line }
        let prefix = line[line.startIndex..<bracket]
        guard !prefix.isEmpty, prefix.count <= 3 else { return line }
        let allChinese = prefix.allSatisfy { ch in
            ch.unicodeScalars.allSatisfy { (0x4E00...0x9FFF).contains($0.value) }
        }
        guard allChinese else { return line }
        return String(line[bracket...])
    }

    /// 这一行能不能当「品牌行」（切段依据）。
    ///
    /// 🔴 2026-11-27 实测：短信列表截图里 OCR 常把号码和品牌名粘成一行 ——
    ///    「10000000000【兔喜生活】您有2个包裹…」。行首是数字，`hasPrefix("【")`
    ///    直接失败，整屏退化成一段，一条图里十几个取件码只认出第一个。
    ///    这里额外容忍「一串数字 + 【」的前缀形态。
    private static func isBrandLine(_ line: String) -> Bool {
        if line.hasPrefix("【") { return true }
        if strippingLeadingNoise(line).hasPrefix("【") { return true }
        guard let bracket = line.firstIndex(of: "【") else { return false }
        let prefix = line[line.startIndex..<bracket].filter { !$0.isWhitespace }
        guard prefix.count >= 5 else { return false }
        return prefix.allSatisfy { $0.isNumber }
    }

    /// 短信列表里的号码行：一串 8 位以上的号码，可能后面还跟着时间（OCR 同行时）。
    private static func isBareNumberLine(_ line: String) -> Bool {
        let text = line.trimmingCharacters(in: .whitespaces)
        let digits = text.prefix { $0.isNumber }
        guard digits.count >= 8 else { return false }
        let rest = text.dropFirst(digits.count).trimmingCharacters(in: .whitespaces)
        return rest.isEmpty || isTimestampLine(rest)
    }

    /// 短信列表里的时间：`15:28`、`12:27 >`、`昨天`。
    private static func isTimestampLine(_ line: String) -> Bool {
        let trimmed = line
            .trimmingCharacters(in: CharacterSet(charactersIn: " >＞›»"))
            .trimmingCharacters(in: .whitespaces)
        if ["昨天", "今天", "前天"].contains(trimmed) { return true }
        let parts = trimmed.split(separator: ":")
        guard parts.count == 2, parts[0].count <= 2, parts[1].count == 2 else { return false }
        return parts.allSatisfy { $0.allSatisfy(\.isNumber) }
    }

    /// 解析整段文本，返回**全部**可识别的取件信息（顺序 = 出现顺序）。
    ///
    /// `ocrSource` 决定段内是否要走 OCR 的多假设归一：
    /// 短信原文的换行是语义换行，直接解析即可；截图 / 相册来的换行多是视觉折行，
    /// 必须先归一。两者在这一层分开，是因为**切段**规则对它们是一样的。
    ///
    /// `fallback` = **非快递场景的兜底解析器**（当前是出行）。
    ///
    /// 它只在**同一个候选文本的快递公式全部落空之后**才被调用，顺序严格是
    /// 「先快递、后兜底」，因此快递用户看到的结果与不传它时逐位一致 ——
    /// 这条不变量由 tools/parser-regression 守着。
    /// 传 `nil`（默认）时行为与改动前完全相同。
    static func parseAll(_ raw: String,
                         ocrSource: Bool,
                         fallback: ((String) -> PickupParseResult?)? = nil) -> [PickupParseResult] {
        var results: [PickupParseResult] = []
        for segment in segments(raw) {
            let candidates = ocrSource ? OCRTextNormalizer.candidates(segment) : [segment]
            for candidate in candidates {
                if let parsed = parse(candidate, ocrTolerant: ocrSource) {
                    results.append(parsed)

                    // 🔴 一码多件（「取货码0909-0022、0909-0014」）：
                    //    主公式只吃第一段，把链上其余的码逐个补成独立结果 ——
                    //    与首条同平台 / 同地址，落库后各自成行、各自去重。
                    //    仅当主凭证就是取件码时才展开，避免误伤运单号 / 尾号。
                    if parsed.kind == .code,
                       let parts = codeChainParts(in: candidate), parts.count >= 2,
                       parts[0] == parsed.value {
                        for extra in parts.dropFirst() where extra != parsed.value {
                            var copy = parsed
                            copy.value = extra
                            results.append(copy)
                        }
                    }
                    break
                }
                if let extra = fallback?(candidate) {
                    results.append(extra)
                    break
                }
            }
        }
        if ocrSource {
            let entries = ocrPickupEntries(in: raw)
            if !entries.isEmpty, entries.count >= results.count {
                return entries
            }
        }
        return results
    }
}

// MARK: - OCR 文本归一化

enum OCRTextNormalizer {

    /// 生成候选文本。顺序即优先级。
    static func candidates(_ raw: String) -> [String] {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }

        let unwrapped = text.replacingOccurrences(of: "\n", with: "")
        let spaced = text.replacingOccurrences(of: "\n", with: " ")

        var out: [String] = [text]
        out.append(contentsOf: splitByBrandBracket(unwrapped))
        out.append(unwrapped)
        out.append(spaced)

        // 🔴 2026-11-16 开发者转来的用户反馈：「有时候会帮别人取快递，会发一张截图」——
        //    朋友在聊天里手打的是口语标签「取件号：Y1234」「地点：妈妈驿站（建设路店）」，
        //    正则只认「取件码 / 取货码 / 地址:」，整段直接解析为空。
        //    这里把**标签同义词**换成正则认得的写法，作为**最后一个候选**：
        //      · 不动数字、不动地址内容，只换标签词；
        //      · 原有候选全部落空才轮到它 → OCR 既有语料结果逐字不变；
        //      · 短信原文（ocrSource: false）根本不经过 `candidates`，零回归风险。
        if let normalized = chatLabelNormalized(unwrapped),
           let spacedNormalized = chatLabelNormalized(spaced) {
            out.append(normalized)
            out.append(spacedNormalized)
        }

        // 🔴 2026-11-24：截图 OCR 的**形近字**纠正，同样只作为最后候选。
        //    实测「极兔速递」被读成「极免速」→ 快递公司整列空掉。
        //    只收「这个字在这组词里根本不可能」的替换，正常的繁体写法（快遞）不动。
        if let fixed = glyphFixed(spaced) {
            out.append(fixed)
        }

        // 保序去重
        var seen = Set<String>()
        return out.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// OCR 形近字纠正表。**只收不可能出现在该词里的字**，逐个都是实测撞到的：
    ///   · 极免 → 极兔（兔 / 免 一撇之差）
    ///   · 快遷 / 快逆 → 快递（快递公司后缀被读错，整列会变空）
    private static let glyphFixMap: [(String, String)] = [
        ("极免速", "极兔速递"), ("极免", "极兔"),
        ("快遷", "快递"), ("快逆", "快递"), ("快递", "快递"),
    ]

    static func glyphFixed(_ text: String) -> String? {
        var out = text
        for (wrong, right) in glyphFixMap {
            out = out.replacingOccurrences(of: wrong, with: right)
        }
        return out == text ? nil : out
    }

    /// 聊天 / 截图里的口语标签 → 短信公式认得的标签。
    ///
    /// 顺序有讲究：长词必须先替换，否则「取件地点」被「地点」先吃掉，
    /// 会留下半截「取件地址」没人管。
    private static func chatLabelNormalized(_ text: String) -> String? {
        let synonyms: [(String, String)] = [
            ("取件号", "取件码"), ("取货号", "取货码"), ("提货号", "提货码"),
            ("提件码", "取件码"), ("提件号", "取件码"),
            ("取件地址", "地址"), ("取货地址", "地址"),
            ("取件地点", "地址"), ("取货地点", "地址"),
            ("地点", "地址"), ("位置", "地址"),
        ]
        var out = text
        for (spoken, canonical) in synonyms {
            out = out.replacingOccurrences(of: spoken, with: canonical)
        }
        return out == text ? nil : out
    }

    /// 按「【」切段。
    ///
    /// 快递短信几乎都以【 开头，所以一张截图里若有两条以上短信，切完自然分段 ——
    /// 段内公式的「读到句号或结尾」就不会一路读到下一条短信上去。
    /// 段内同样要去折行，理由见 `parseOCR` 的说明。
    private static func splitByBrandBracket(_ text: String) -> [String] {
        var pieces: [String] = []
        var current = ""

        for character in text {
            if character == "【", !current.isEmpty {
                pieces.append(current)
                current = ""
            }
            current.append(character)
        }
        if !current.isEmpty { pieces.append(current) }

        return pieces
    }

}

extension PickupParser {

    /// 版本号 / 型号不是取件码（2026-11-17）。
    ///
    /// `codePattern` 里有一条通用分支 `(\d?\+?[A-Za-z]+?(-?\d+)+)`，本意是接住
    /// `YT8861234`、`SF1234567890` 这类「字母前缀 + 长数字」的运单式取件码。
    /// 但它的字母段只要求 ≥1 个字符、数字段只要求 ≥1 位，于是
    /// **`glm-5.3-flash` 里的 `glm-5`**（前置逗号正好满足 lookbehind）也被当成了码。
    ///
    /// 判据刻意收得很窄：**纯字母 + 一个连字符 + 1~2 位数字**，整串就是版本号形态。
    /// · `glm-5` / `gpt-4` / `claude-3` → 是版本号；
    /// · `YT8861234`、`A-12`（柜位，且字母只有 1 位）、`8-4-3019` → 不受影响。
    /// 宁可漏掉极少数真长这样的码，也不能把推广短信里的模型名收成取件码。
    static func isVersionLikeCode(_ code: String) -> Bool {
        code.range(of: #"^[A-Za-z]{2,}-\d{1,2}$"#, options: .regularExpression) != nil
    }

    /// 仅"正在派送/将投递"、没有任何到达线索 → 不该收进待取件。
    static func isPendingDeliveryOnly(_ text: String) -> Bool {
        // 🔴 只挡「派送途中」，「将投递/即将送达」不挡：
        //    开发者标注里「将投递（含运单尾号）」判 pickup、「正在派送（只有长运单号）」判 other；
        //    语料基线也把「将投递」那条算作有效短信 —— 挡了会掉基线（实测 64 → 63）。
        let pendingWords = ["正在派送", "派送中", "马上送达"]
        guard pendingWords.contains(where: { text.contains($0) }) else { return false }
        let arrivedWords = ["已到达", "已到", "已放", "已入柜", "请凭", "取件码", "取货码",
                            "暂存", "自提", "已暂存", "到柜"]
        return !arrivedWords.contains(where: { text.contains($0) })
    }

    /// 推广 / 营销短信：**有营销特征 + 零取件线索**两条同时成立才算。
    ///
    /// 🔴 为什么不能只凭「拒收请回复R」判死：**真实驿站短信也常带这句**
    ///    （「【菜鸟驿站】您的包裹已到…取件码 8-4-3019…拒收请回复R」）。
    ///    只按营销词拦，会把一整批正经取件通知杀掉。
    ///
    /// 反向也一样：只按「没有取件码」拦，等于把 ② 的全局闸门再写一遍，没有意义。
    /// 所以判据必须是**两个条件同时成立** —— 有营销话术、且通篇找不到任何取件语境。
    static func isPromotionalOnly(_ text: String) -> Bool {
        let promoWords = ["拒收请回复", "退订回", "回T退订", "回复T退", "限时活动",
                          "免费开通", "免费领取", "限时免费", "抽奖", "大奖",
                          "优惠券", "领取福利", "新用户专享", "首月0元", "限时优惠",
                          "立即下载", "点击下载", "活动详情"]
        guard promoWords.contains(where: { text.contains($0) }) else { return false }

        // 任一命中即视为「有取件语境」，放行给后面的公式去判断。
        // 注意不收「京东」这类品牌词：营销短信里也有「京东卡」。
        let pickupWords = ["取件码", "取货码", "取件", "提货", "驿站", "快递柜",
                           "丰巢", "自提柜", "代收点", "暂存", "凭取", "请凭",
                           "到货", "格口", "货架", "派送", "签收"]
        return !pickupWords.contains(where: { text.contains($0) })
    }
}


private let stationBrandWords = [
    "菜鸟驿站", "菜鸟", "兔喜生活", "兔喜快递", "兔喜", "妈妈驿站", "多多代收点",
    "快宝驿站", "驿收发", "中邮驿站", "邮政驿站", "蜂站", "递管家", "快递驿站",
    "快递超市", "韵达快递超市", "韵达超市", "圆通超市", "超市", "便利店", "驿站", "快递柜"
]

/// 地址展示规整：`张掖市甘州区馨月湖小区南门兴裕隆超市` → `馨月湖小区南门兴裕隆超市`
/// `菜鸟驿站甘州院子店（家佳福超市）店站点` → `菜鸟驿站甘州院子店（家佳福超市）`
/// 地址不可能长这样：签收 / 退货 / 退款这类是**状态**，被锚点误抓了。
/// 命中就整段作废，宁可没地址也不写假地址。
private let addressStopWords: Set<String> = [
    "退货", "退款", "签收", "已签收", "送达", "派送", "中转", "揽收",
    "请您及时", "注意查收", "尽快退款", "无理由退货"
]

func normalizeAddressText(_ raw: String) -> String {
    var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !s.isEmpty else { return s }
    if addressStopWords.contains(s) { return "" }

    // ⓪ 详情页 UI 残留（2026-11-24）：地址行尾常粘着「展开～」「限开～」「复制」，
    //    OCR 会把那个向下的箭头读成「～」，一起清掉。
    if let range = s.range(of: #"(限开|展开|复制|拨打电话|＞|>)[～~⋯…\.\s]*$"#,
                           options: .regularExpression) {
        s = String(s[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
    }
    s = s.replacingOccurrences(of: "\n", with: "")
    // 🆕 2026-11-27：锚点有时只吃掉「存放」，把「至/到/在/于」留进地址里
    //    （「存放至家佳福超市」→「至家佳福超市」）。这里统一剥掉前导方向词。
    s = s.replacingOccurrences(of: #"^[至到在于往](?=[\u4E00-\u9FA5A-Za-z])"#,
                               with: "",
                               options: .regularExpression)

    // 🆕 2026-11-30（驿小哥那条）：锚点「到店」只吃掉「到」，「店」留在地址里
    //    →「店哈尔滨南岗哈体院驿小店」。只在「店」后面还有 3 个以上汉字时才剥，
    //    避免误伤「店口镇」这类真实地名。
    s = s.replacingOccurrences(of: #"^店(?=[\u4E00-\u9FA5]{3,})"#,
                               with: "",
                               options: .regularExpression)

    // 🆕 2026-11-30：句尾「提取」的「提」粘进地址（「…驿小店提」）。只剥结尾单个「提」。
    s = s.replacingOccurrences(of: #"提$"#, with: "", options: .regularExpression)

    // 🆕 2026-12-07：手动粘贴多条短信时，「第四条短信：」这类标注会粘在地址尾巴上
    //    （「临泽人家D4栋112库第四条短信」）。它不是地址的一部分，剥掉。
    s = s.replacingOccurrences(of: #"第[一二三四五六七八九十百\d]+条(短信)?[:：]?$"#,
                               with: "",
                               options: .regularExpression)
    s = s.trimmingCharacters(in: .whitespaces)

    s = s.trimmingCharacters(in: CharacterSet(charactersIn: "：:，,、；;．. "))
    // 尾部孤立数字：「甘肃省…甘州院子7展开～」里的 7 是「展」字被 OCR 切剩的残片
    if let range = s.range(of: #"[一-龥]\d$"#, options: .regularExpression) {
        s = String(s[..<s.index(before: range.upperBound)])
    }

    // ① 去行政前缀：省 / 市 / 区县（「小区」「园区」「新区」「景区」「校区」不算）
    s = stripAdminPrefix(s)

    // ② 括号原样保留（2026-11-22 开发者定，取代 2026-11-05 的「别名前置」）
    //
    // 老口径是「括号里的别名提到前面」：
    // `菜鸟驿站甘州院子店（家佳福超市）店` → `家佳福超市甘州院子店`。
    // 两个问题在真机上撞到一起：
    //   · 读起来语义是反的 —— 「家佳福超市甘州院子店」像是家佳福超市的分店，
    //     而原文说的是「菜鸟驿站甘州院子店，开在家佳福超市里」；
    //   · `超市` 本身是驿站品牌词（`stationBrandWords`），别名一被判成"驿站名"就
    //     整段丢弃，尾巴那个"店"再拼回去 —— 老大 2026-11-22 收到的
    //     `甘州院子店店` 就是这么来的。
    //
    // 现在的口径：**括号不动、品牌前缀不动**，只清句式尾巴。
    // `菜鸟驿站甘州院子店（家佳福超市）店站点` → `菜鸟驿站甘州院子店（家佳福超市）`
    if let open = s.firstIndex(where: { $0 == "（" || $0 == "(" }) {
        let closeChars: [Character] = ["）", ")"]
        if let close = s[open...].firstIndex(where: { closeChars.contains($0) }) {
            let alias = String(s[s.index(after: open)..<close])
                .trimmingCharacters(in: .whitespaces)
            let head = String(s[..<open]).trimmingCharacters(in: .whitespaces)
            var tail = String(s[s.index(after: close)...])
                .replacingOccurrences(of: "站点", with: "")
                .replacingOccurrences(of: "店面", with: "")
                .trimmingCharacters(in: .whitespaces)

            // 「…到XX店站点」的句式尾巴只剩一个"店"：
            // 前半段已经以「店」或某个驿站品牌词（超市 / 便利店 / 驿站…）收尾时它是重复的，丢掉；
            // 否则（`XX（别名）店` 本身就是店名的写法）留着。
            let headLooksLikeStore = head.hasSuffix("店")
                || stationBrandWords.contains { head.hasSuffix($0) }
            if tail == "店", headLooksLikeStore {
                tail = ""
            }

            // 说明性括注（「（请前往自提）」「（超72小时收费）」）不是门店名，不进地址。
            // 正常路径上正则的 lookahead 已经把它截掉了，这里只是兜底。
            let noteWords = ["请", "超", "收取", "收费", "营业", "工作日", "自提",
                             "免费", "凭", "超时", "逾期"]
            let isNote = !alias.isEmpty && noteWords.contains { alias.hasPrefix($0) }

            // 括号里是**行政地址**（「（甘肃省张掖市甘州区馨月湖南门）」）时也不进卡面：
            // 卡上从来只显示"到哪取"的门店/小区，省市县对取件没有作用，留着只是把地址拖长。
            let aliasIsAdmin = !alias.isEmpty && stripAdminPrefix(alias) != alias

            if !alias.isEmpty, !isNote, !aliasIsAdmin {
                // 括号统一用全角，跨短信观感一致（原文半角也归成全角）
                s = head + "（" + alias + "）" + tail
            } else {
                s = head + tail
            }
        }
    }

    // ②.5 括号处理后再剥一次行政前缀（个别短信把省市写在括号前面）
    s = stripAdminPrefix(s)

    // ③ 句式尾巴：孤零零的「站点」、以及叠起来的「店店」
    s = s.replacingOccurrences(of: "店站点", with: "店")
    // 🔴 2026-11-22：`甘州院子店店` 这种重复"店"无论从哪条分支漏出来，最后都在这里折掉一次。
    //    只在结尾折（不动中间的「店」），最多两次，避免把「店店铺」这类正常店名越折越短。
    for _ in 0..<2 where s.hasSuffix("店店") { s.removeLast() }
    return s.trimmingCharacters(in: .whitespaces)
}

/// 反复剥离开头的省 / 市 / 区县，直到剥不动（最多 3 轮，避免死循环）
func stripAdminPrefix(_ input: String) -> String {
    var s = input
    let patterns = [
        #"^[\u4E00-\u9FA5]{2,4}(?:省|自治区|特别行政区)"#,
        #"^[\u4E00-\u9FA5]{2,4}(?:市|自治州|地区)"#,
        #"^[\u4E00-\u9FA5]{2,4}(?:区|县|旗)"#
    ]
    let notAdmin = ["小区", "园区", "新区", "景区", "校区", "社区",
                    "超市", "夜市", "城市", "都市", "市场", "门市", "集市"]
    for _ in 0..<3 {
        var changed = false
        for pattern in patterns {
            guard let re = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(s.startIndex..., in: s)
            guard let m = re.firstMatch(in: s, range: range),
                  let r = Range(m.range, in: s) else { continue }
            let token = String(s[r])
            if notAdmin.contains(where: { token.contains($0) }) { continue }
            s.removeSubrange(r)
            changed = true
            break
        }
        if !changed { break }
    }
    return s
}
