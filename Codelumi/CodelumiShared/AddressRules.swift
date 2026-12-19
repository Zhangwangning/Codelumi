import Foundation

// MARK: - 自定义规则（2026-12-11 老大）
//
// 来历：先是「取件地址管理」——用户自定义一个显示名 + 匹配文本，短信里出现匹配文本，
// 地址就显示成他写的名字。老大随后要求**推广成四类**：
//
//   「名称改成自定义规则管理，切换按钮为：快递（快递公司）、驿站（快递驿站）、
//     地址（取件地址）、电商（电商商家）。然后给快递公司、快递驿站、电商商家
//     也添加和取件地址一样大的规则功能。」
//
// 所以一条规则 = 「落在哪个字段」+「显示成什么」+「短信里长什么样」：
//   · 类别 = courier / station / address / merchant
//   · 显示名 = 卡片、详情、分享卡、小组件上看到的那个字段
//   · 匹配文本 = 拿去短信原文里比对的字符串，多条用 `$$` 分隔
//
// 🔴 三条硬口径（改之前先读）：
//   1. **只改显示，不改数据**：`record.address` / `courier` / `company` 一个字都不动，
//      详情页的编辑框、Siri 自动化输出、诊断日志仍读原字段。
//   2. **图标仍认原品牌**：快递公司被改名后，图标与品牌色还是按**原来的**承运方取
//      （`PickupNaming.iconKey`），否则「圆通速递 → 我家快递」会把圆通图标弄丢。
//   3. **旧数据必须能读**：规则里新增 `category` 字段，老规则（只有 title/patterns）
//      解码时一律当作 `.address`，不能因为缺字段把用户的规则全清空。
//
// ⚠️ 存 App Group：桌面小组件与实时活动进程读不到 App 私有的 standard。

/// 规则作用的字段（也是「自定义规则管理」页顶部的四个切换项）
enum RuleCategory: String, CaseIterable, Codable, Identifiable {
    // 🔴 case 顺序 = 顶部切换按钮顺序（2026-12-13 老大：与「图标管理」保持一致）。
    //    2026-12-13 晚改为**恢复原顺序**：驿站、地址、快递柜、电商。
    //    第三格原先是「快递（快递公司）」，老大当天确认「真改成快递柜字段」——
    //    这一格的规则改写的是记录里的**柜号**，不再改写快递公司名。
    case station
    case address
    case locker
    case merchant

    var id: String { rawValue }

    /// 老数据兼容：2026-12-13 之前存的 `courier` 是「快递公司」分类，
    /// 现在这一类整体换成「快递柜」，直接映射过去（用户能在界面上看到并改掉的自己的规则）。
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        if raw == "courier" { self = .locker; return }
        guard let value = RuleCategory(rawValue: raw) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                    debugDescription: "未知规则分类：\(raw)"))
        }
        self = value
    }

    /// 切换按钮上的短名
    var shortTitle: String {
        switch self {
        case .locker:   return "快递柜"
        case .station:  return "驿站"
        case .address:  return "地址"
        case .merchant: return "电商"
        }
    }

    /// 分区标题 / 设置行里的全名
    var title: String {
        switch self {
        case .locker:   return "智能快递柜"
        case .station:  return "快递驿站"
        case .address:  return "取件地址"
        case .merchant: return "电商商家"
        }
    }

    var symbol: String {
        switch self {
        case .locker:   return "archivebox.fill"
        case .station:  return "house.fill"
        case .address:  return "mappin.and.ellipse"
        case .merchant: return "bag.fill"
        }
    }

    /// 名称输入框的占位提示。
    ///
    /// 🔴 2026-12-13 老大给的四个范例：驿站「天天超市」、地址「小区南门兔喜生活」、
    ///    快递「邮政」、电商「库迪咖啡」—— 名字都可以和短信原文不一样，
    ///    所以占位里给的是「用户会怎么写」，不是「短信里长什么样」。
    var namePlaceholder: String {
        switch self {
        case .locker:   return "如「丰巢」"
        case .station:  return "如「天天超市」"
        case .address:  return "如「小区南门兔喜生活」"
        case .merchant: return "如「库迪咖啡」"
        }
    }

    /// 匹配文本输入框的占位提示：直接给「一条规则写多条」的示例，
    /// 用户照着改就行，不用先读说明。
    var patternPlaceholder: String {
        switch self {
        case .locker:   return "如「丰巢$$速递易」"
        case .station:  return "如「兔喜生活$$菜鸟」"
        case .address:  return "如「院子南门馨月湖南门兔喜生活」"
        case .merchant: return "如「库迪咖啡」"
        }
    }
}

/// 规则的匹配来源（2026-12-15）：
/// - `patterns`：文本 / 正则匹配（原有规则）
/// - `members`：从图标管理里直接选择驿站或快递柜，合并成一个组（只用于驿站 / 快递柜）
enum AddressRuleMatchMode: String, Codable, CaseIterable, Identifiable {
    case patterns
    case members

    var id: String { rawValue }

    var title: String {
        switch self {
        case .patterns: return "匹配文本"
        case .members: return "直接添加"
        }
    }
}

struct AddressRule: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    /// 规则作用在哪个字段
    var category: RuleCategory = .address
    /// 自定义的显示名（会当成该字段的值显示）
    var title: String
    /// 匹配文本（已拆分、已去重；多条时任意一条命中即生效）
    var patterns: [String]
    /// 匹配文本按正则表达式解释（默认关：纯文本子串比对）
    var useRegex: Bool = false
    /// 匹配来源：文本匹配 / 直接选择图标管理成员
    var matchMode: AddressRuleMatchMode = .patterns
    /// 直接添加模式选中的驿站 / 快递柜名称（图标仍从图标管理读取）
    var members: [String] = []

    init(id: UUID = UUID(), category: RuleCategory = .address,
         title: String, patterns: [String], useRegex: Bool = false,
         matchMode: AddressRuleMatchMode = .patterns, members: [String] = []) {
        self.id = id
        self.category = category
        self.title = title
        self.patterns = patterns
        self.useRegex = useRegex
        self.matchMode = matchMode
        self.members = members
    }

    private enum CodingKeys: String, CodingKey {
        case id, category, title, patterns, useRegex, matchMode, members
    }

    /// 🔴 手写解码：`category` 是 2026-12-11 才加的字段，老规则（JSON 里没有这个 key）
    ///    必须能读出来并当作「取件地址」，否则升级一次就把用户规则全丢了。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        category = (try? c.decodeIfPresent(RuleCategory.self, forKey: .category)) ?? .address
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        patterns = (try? c.decode([String].self, forKey: .patterns)) ?? []
        // 2026-12-13 新增：老规则没有这个 key，缺省一律按纯文本比对
        useRegex = (try? c.decodeIfPresent(Bool.self, forKey: .useRegex)) ?? false
        // 2026-12-15 新增：老规则没有这两种字段，缺省保持文本匹配
        matchMode = (try? c.decodeIfPresent(AddressRuleMatchMode.self, forKey: .matchMode)) ?? .patterns
        members = (try? c.decode([String].self, forKey: .members)) ?? []
    }
}

enum AddressRuleStore {

    /// App Group 里的键（存 JSON Data —— 数组套数组结构，用 `dictionary(forKey:)` 反而不稳）
    static let key = "codelumi.address.rules"

    static var all: [AddressRule] {
        guard let data = PickupStorage.groupStore.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([AddressRule].self, from: data)) ?? []
    }

    static func all(for category: RuleCategory) -> [AddressRule] {
        all.filter { $0.category == category }
    }

    static func save(_ rules: [AddressRule]) {
        guard let data = try? JSONEncoder().encode(rules) else { return }
        PickupStorage.groupStore.set(data, forKey: key)
    }

    /// 规范一条输入里的多处匹配文本：`$$` 分隔、去空白、去空项、去重。
    /// 与 `StationCatalog.splitMatchTexts` 同一套规则（用户两边看到的行为要一致）。
    static func splitPatterns(_ raw: String) -> [String] {
        var seen = Set<String>()
        return raw
            .components(separatedBy: "$$")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    static func joinedPatterns(_ patterns: [String]) -> String {
        patterns.joined(separator: "$$")
    }

    /// 规范直接添加模式的成员名：去空白、去空项、去重，保持顺序。
    static func normalizedMembers(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        return raw
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// 比对前先归一化：抹掉所有空白、忽略全半角与大小写。
    ///
    /// 🔴 2026-12-11 实测踩到的坑：记录里的地址是 `恒大御府南门西侧3栋104号`（无空格），
    ///    用户照卡片抄下来却是 `恒大御府南门西侧 3 栋 104 号`（带空格）—— 差一个空格就匹配不上。
    ///    用户不该为空格负责，所以两边都先归一化再比。
    static func normalize(_ text: String) -> String {
        text
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
            .folding(options: [.widthInsensitive, .caseInsensitive], locale: nil)
    }

    /// 在给定文本里找**某一类**规则的命中项，返回规则的显示名。
    ///
    /// 命中最长的匹配文本优先 —— 同时写「门房」和「龙王庙门房」时，后者更能说明是哪个门。
    /// 单字不算一条规则（「门」会把半个小区的名字都吃掉）。
    static func match(in texts: [String], category: RuleCategory) -> String? {
        let rules = all(for: category)
        #if DEBUG
        if ProcessInfo.processInfo.environment["ADDR_DEBUG"] == "1" {
            print("[addr-rule] category=\(category.rawValue) rules=\(rules.count) texts=\(texts.map { $0.debugDescription })")
        }
        #endif
        guard !rules.isEmpty else { return nil }
        let haystacks = texts.map(normalize).filter { !$0.isEmpty }
        // 正则按**原文**比对：归一化会抹掉空格，反而会破坏 \s、\b 这类写法
        let rawHaystacks = texts.filter { !$0.isEmpty }
        guard !haystacks.isEmpty else { return nil }
        var best: (title: String, length: Int)?
        for rule in rules {
            switch rule.matchMode {
            case .members:
                // 直接添加模式只服务驿站 / 快递柜：成员名命中即视为该组命中
                guard category == .station || category == .locker else { continue }
                for member in rule.members {
                    let p = normalize(member)
                    guard !p.isEmpty else { continue }
                    guard haystacks.contains(where: { $0.contains(p) }) else { continue }
                    if best == nil || p.count > best!.length { best = (rule.title, p.count) }
                }

            case .patterns:
                for pattern in rule.patterns {
                    if rule.useRegex {
                        // 正则这条路：写错的行直接跳过，不让一条坏正则拦住其它规则
                        guard let re = try? NSRegularExpression(pattern: pattern) else { continue }
                        let hit = rawHaystacks.contains { text in
                            re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
                        }
                        guard hit else { continue }
                        if best == nil || pattern.count > best!.length { best = (rule.title, pattern.count) }
                        continue
                    }
                    let p = normalize(pattern)
                    guard p.count >= 2 else { continue }
                    guard haystacks.contains(where: { $0.contains(p) }) else { continue }
                    if best == nil || p.count > best!.length { best = (rule.title, p.count) }
                }
            }
        }
        return best?.title
    }

    /// 一条匹配文本能不能当正则用（编辑器保存前校验，免得存进去一条永不命中的坏表达式）
    static func isValidRegex(_ pattern: String) -> Bool {
        (try? NSRegularExpression(pattern: pattern)) != nil
    }

    /// 兼容老调用点：只问「取件地址」这一类
    static func match(in texts: [String]) -> String? {
        match(in: texts, category: .address)
    }
}

// MARK: - 一条记录的规则命中结果

/// 一条记录被四类规则改写后的**显示值**（没命中就是 nil，调用方回落到原字段）。
struct RuleOverrides {
    var locker: String?
    var station: String?
    var address: String?
    var merchant: String?

    static let none = RuleOverrides()

    static func of(_ record: PickupRecord) -> RuleOverrides {
        let resolution = record.stationResolution
        let haystacks = [record.rawMessage,
                         record.address,
                         record.courier ?? "",
                         record.company,
                         record.station,
                         record.locker ?? "",
                         resolution.stationName,
                         resolution.groupName ?? ""]
        return RuleOverrides(
            locker: AddressRuleStore.match(in: haystacks, category: .locker),
            station: AddressRuleStore.match(in: haystacks, category: .station),
            address: AddressRuleStore.match(in: [record.rawMessage, record.address], category: .address),
            merchant: AddressRuleStore.match(in: haystacks, category: .merchant)
        )
    }
}

extension PickupRecord {
    /// 卡片 / 详情 / 小组件显示用的**柜号**：命中「快递柜」规则就显示规则名。
    /// 🔴 只改显示，`locker` 字段不动（详情页编辑框、Siri 输出仍读原字段）。
    var displayLocker: String? {
        if let custom = AddressRuleStore.match(in: [rawMessage, address, locker ?? ""], category: .locker) {
            return custom
        }
        let raw = locker?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? nil : raw
    }

    /// 卡片 / 详情 / 分享卡 / 小组件显示用的**取件地址**。
    ///
    /// 命中「取件地址」规则就显示规则名，否则原样返回解析出的地址。
    /// 🔴 只改显示，`address` 字段不动（详情页编辑框、Siri 自动化输出仍读原字段）。
    var displayAddress: String {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if let custom = AddressRuleStore.match(in: [rawMessage, trimmed], category: .address) {
            return custom
        }
        return trimmed
    }
}
