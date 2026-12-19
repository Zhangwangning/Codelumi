import Foundation
import UIKit
import CoreImage

// MARK: ============================================================================
// 图标库（2026-12-11 老大）
//
// 需求原话：
//   「把所有的图标放在一起，名称为图标管理，其二级页面，按照快递公司（包含国际快递）、
//     电商商家、驿站/代收平台、智能快递柜进行一个分类，然后下面和驿站管理页面中驿站
//     一样显示，可以添加对应类型的图标，在这个图标管理页面中，仅仅是添加名称和图标，
//     然后我们的驿站管理就去除图标上传/编辑类的功能，参考取件地址管理的页面布局和功能」
//
// 设计取舍：
//   · 只存「名称 + 图标」两样，不多一个字段 —— 匹配文本仍归驿站管理 / 取件地址管理；
//   · 名称**参与短信识别**（2026-12-11 老大选的）：短信里出现该名称就归到它，
//     与自带品牌词表同一条路，只是优先级更高（用户亲手写的名字优先）；
//   · 名称与内置品牌同名 = **给内置品牌换图标**（显示层一律先查这里，再回落内置资源），
//     这样驿站管理去掉图标上传后，老用户想换图仍然有地方换；
//   · 元数据存 App Group（小组件要读），图片本体存 App Group 容器的 `Icons/` 目录，
//     统一缩放到 216px 存 JPEG —— 与 `StationDirectory` 的老口径一致。
// ============================================================================

/// 图标管理页的四个分类（与 `CourierBrand.Category` 是多对一：
/// 「快递公司」这一类把 `company` 与 `international` 并在一起，老大要的正是这个）。
enum IconCategory: String, CaseIterable, Codable, Identifiable {
    // 🔴 case 顺序 = 顶部切换按钮顺序（2026-12-11 晚 老大定的：驿站、快递柜、电商、快递）。
    //    rawValue 是中文分类名，存盘靠它，顺序不影响老数据。
    case station = "驿站·代收平台"
    case locker = "智能快递柜"
    case merchant = "电商商家"
    case courier = "快递公司"

    var id: String { rawValue }

    /// 界面上的排列顺序（2026-12-11 晚 老大：驿站 / 快递柜 / 电商 / 快递）。
    /// 只影响切换按钮与网格的先后，跟 `allCases`（枚举声明顺序）解耦 ——
    /// 枚举顺序还牵着别处的遍历，不动它。
    static let displayOrder: [IconCategory] = [.station, .locker, .merchant, .courier]

    /// 页内分类切换按钮上的短名（分段控件放不下长名字）
    var shortTitle: String {
        switch self {
        case .courier: "快递"
        case .merchant: "电商"
        case .station: "驿站"
        case .locker: "快递柜"
        }
    }

    var symbol: String {
        switch self {
        case .courier: "shippingbox.fill"
        case .merchant: "cart.fill"
        case .station: "storefront.fill"
        case .locker: "cabinet.fill"
        }
    }

    /// 这一类覆盖哪些内置品牌分类
    var brandCategories: [CourierBrand.Category] {
        switch self {
        case .courier: [.company, .international]
        case .merchant: [.merchant]
        case .station: [.station]
        case .locker: [.locker]
        }
    }

    /// 由内置品牌分类反推图标分类（加自定义图标时预置默认值用）
    static func of(_ category: CourierBrand.Category) -> IconCategory {
        switch category {
        case .company, .international: .courier
        case .merchant: .merchant
        case .station: .station
        case .locker: .locker
        }
    }
}

/// 一条自定义图标：名称 + 分类 + 图片文件名。
struct IconEntry: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var name: String
    var category: IconCategory
    /// 图片文件名（本体在 App Group 容器的 `Icons/` 里）
    var file: String
}

enum IconLibrary {

    /// 元数据键（App Group，小组件进程也读得到）
    private static let storeKey = "codelumi.iconLibrary.entries"

    private static let encoder = JSONEncoder()
    private static let decoder = JSONDecoder()

    /// 内存缓存：名称 → 图片（图片按名字取，同名只有一个）
    private static var cache: [String: UIImage] = [:]

    // MARK: 读写

    static var all: [IconEntry] {
        guard let data = PickupStorage.sharedDefaults.data(forKey: storeKey),
              let list = try? decoder.decode([IconEntry].self, from: data) else { return [] }
        return list
    }

    static func entries(in category: IconCategory) -> [IconEntry] {
        all.filter { $0.category == category }
    }

    static func entry(named name: String) -> IconEntry? {
        all.first { $0.name == name }
    }

    /// 同一分类里的同名条目（2026-12-11 老大：**名称只在分类内唯一**，跨分类可以重名）
    static func entry(named name: String, category: IconCategory) -> IconEntry? {
        all.first { $0.name == name && $0.category == category }
    }

    /// 该分类下的**内置**品牌名（内置的图不用重加，直接点它的格子换图）
    static func builtinNames(in category: IconCategory) -> Set<String> {
        Set(category.brandCategories
            .flatMap { CourierBrand.items(in: $0) }
            .map(\.name))
    }

    /// 是否有自定义图标（显示层先查这里，没有才回落内置资源）
    static func hasIcon(for name: String) -> Bool {
        entry(named: name) != nil
    }

    /// 图标库的「版本号」：卡片 / 详情订阅它，图标一改立刻重算图标与主题色。
    /// 只发信号，不搬数据（条目仍在 UserDefaults 里）。
    /// 图标/配色变了 → 全局版本号 +1。
    ///
    /// 🔴 2026-12-11 深夜 老大：「在图标管理中设置新图标完成后，能不能就相当于强制一次 App，
    ///    让用到应用图标的地方生效，强制刷新不能影响用户使用」。
    ///    真正的进程重启会丢掉导航栈与输入，换来的只是一次刷新，得不偿失。
    ///    改成**广播式重画**：这个版本号被 `CourierLogo`（全 App 图标唯一出口）与所有
    ///    画品牌色的视图订阅，`write()` 里 +1 一次，界面当帧就换成新图新色，
    ///    用户的滚动位置、当前页面、正在输入的内容都不动。
    ///    类型定义在 `CourierBrand.swift`（`IconRevision`），这样 `CourierLogo` 也能订阅，
    ///    而 `tools/*-check` 单编 `CourierBrand.swift` 时不需要拖进整个 `IconLibrary`。
    typealias Revision = IconRevision

    private static func write(_ list: [IconEntry]) {
        guard let data = try? encoder.encode(list) else { return }
        PickupStorage.sharedDefaults.set(data, forKey: storeKey)
        NotificationCenter.default.post(name: .iconLibraryChanged, object: nil)
        // 同步 bump 一次（主线程直接改，别的线程切回主线程）—— 界面要**这一帧**就换，
        // 不能等下一次 runloop 或用户退出重进（老大 2026-12-11 的原话）。
        // 缓存一定要跟着失效：主色是按名字缓存的，不清就会「图换了、颜色还是旧的」。
        cache.removeAll()
        colorCache.removeAll()
        if Thread.isMainThread {
            Revision.shared.bump()
        } else {
            DispatchQueue.main.async { Revision.shared.bump() }
        }
        // 桌面小组件 / 锁屏实时活动是另一个进程，得让 WidgetKit 重取一次时间线
        WidgetCenterBridge.reloadAll()
    }

    // MARK: 增删改

    /// 添加一条（名称 + 图标）。同名已存在时 = 覆盖图标与分类。
    @discardableResult
    /// 名称清洗（2026-12-11）：名称由用户随便写，但它会被当成「显示名 + 图标查表的键 + 规则的目标名」，
    /// 所以入库前统一过一遍：
    ///   · 去掉首尾空白与**所有换行 / 制表 / 控制字符 / 零宽字符**（换行会把列表行撑开，零宽字符会让同名看起来不同名）；
    ///   · 去掉 `$`（`$$` 是匹配文本的分隔符，出现在名字里会让人误以为能当分隔用）；
    ///   · 限长 20 个字符（卡片、小组件那一行的空间就这么多）。
    /// ⚠️ 图片文件名是 UUID（见 `saveImage`），**不拼接用户输入**，所以没有路径穿越面。
    static func sanitizedName(_ raw: String) -> String {
        let stripped = raw.unicodeScalars
            .filter { scalar in
                switch scalar.properties.generalCategory {
                case .control, .format, .unassigned, .lineSeparator, .paragraphSeparator:
                    return false
                default:
                    return scalar != "$"
                }
            }
            .map(String.init)
            .joined()
        let collapsed = stripped
            .replacingOccurrences(of: "\u{3000}", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(collapsed.prefix(20))
    }

    static func add(name rawName: String, category: IconCategory, imageData: Data) -> Bool {
        let name = sanitizedName(rawName)
        guard !name.isEmpty else { return false }
        guard let file = saveImage(imageData, replacing: entry(named: name, category: category)?.file) else { return false }

        var list = all
        // 键 = 名称 + 分类（老大 2026-12-11：不同分类之间可以重名）
        if let index = list.firstIndex(where: { $0.name == name && $0.category == category }) {
            list[index].category = category
            list[index].file = file
        } else {
            list.append(IconEntry(name: name, category: category, file: file))
        }
        write(list)
        cache[name] = image(forFile: file)
        return true
    }

    /// 自定义规则集中「驿站 / 快递柜 / 电商」规则自动同步到图标管理：
    /// · 规则名没有图标条目时，在该分类**最前面**插入一条空图占位（首字方块，等用户换图）；
    /// · 规则删掉或改名后，清掉那些仍然没有图的占位条目；
    /// · 用户已经上传过图的条目不动；与内置品牌同名的也不重复建条目（直接点内置格子换图）。
    static func reconcileRulePlaceholders(_ items: [(name: String, category: IconCategory)]) {
        let managed: Set<IconCategory> = [.station, .locker, .merchant]
        let wanted: [(name: String, category: IconCategory)] = items.compactMap { item in
            let clean = sanitizedName(item.name)
            guard !clean.isEmpty, managed.contains(item.category),
                  !builtinNames(in: item.category).contains(clean) else { return nil }
            return (clean, item.category)
        }
        func key(_ name: String, _ category: IconCategory) -> String {
            category.rawValue + "|" + name
        }
        let wantedKeys = Set(wanted.map { key($0.name, $0.category) })
        var list = all
        let before = list

        list.removeAll { entry in
            entry.file.isEmpty
                && managed.contains(entry.category)
                && !wantedKeys.contains(key(entry.name, entry.category))
        }

        // 倒序插入：规则列表里靠前的规则最终排在图标网格最前面。
        for item in wanted.reversed() {
            let exists = list.contains { $0.name == item.name && $0.category == item.category }
            if !exists {
                list.insert(IconEntry(name: item.name, category: item.category, file: ""), at: 0)
            }
        }
        if list != before { write(list) }
    }

    /// 只改名称（图标与分类跟着走）
    @discardableResult
    static func rename(_ oldName: String, to rawName: String) -> Bool {
        let name = sanitizedName(rawName)
        guard !name.isEmpty, name != oldName else { return false }
        var list = all
        guard let index = list.firstIndex(where: { $0.name == oldName }) else { return false }
        // 名称只在**分类内**唯一：同分类已有同名 → 拒绝；别的分类重名没关系
        let category = list[index].category
        if list.contains(where: { $0.name == name && $0.category == category && $0.id != list[index].id }) {
            return false
        }
        guard !list.contains(where: { $0.name == name }) else { return false }
        list[index].name = name
        write(list)
        if let image = cache.removeValue(forKey: oldName) { cache[name] = image }
        return true
    }

    /// 改分类（不改图）
    static func move(_ name: String, to category: IconCategory) {
        var list = all
        guard let index = list.firstIndex(where: { $0.name == name }) else { return }
        list[index].category = category
        write(list)
    }

    static func remove(named name: String) {
        var list = all
        guard let index = list.firstIndex(where: { $0.name == name }) else { return }
        let file = list[index].file
        list.remove(at: index)
        write(list)
        cache.removeValue(forKey: name)
        if !file.isEmpty {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(file))
        }
    }

    // MARK: 匹配（参与短信识别）

    /// 在文本里找命中的自定义名称，**取最长的那条**（与驿站口径一致）。
    /// - Parameter categories: 只在这些分类里找；传 nil = 全部分类。
    static func match(in text: String, categories: [IconCategory]? = nil) -> String? {
        guard !text.isEmpty else { return nil }
        let pool = all.filter { entry in
            guard let categories else { return true }
            return categories.contains(entry.category)
        }
        let hits = pool
            .filter { $0.name.count >= 1 && text.localizedStandardContains($0.name) }
            .sorted { $0.name.count > $1.name.count }
        return hits.first?.name
    }

    // MARK: 实时活动用的图标文件
    //
    // 🔴 2026-12-14 血泪：ActivityKit 的扩展进程里 `Image("brand-xxx")` 与 `UIImage(named:)`
    //    都取不到图（App 与 widget 里都正常），状态里直塞 PNG 又受 4KB 上限约束。
    //    唯一稳的通路是：App 把图标渲染成 PNG **落到 App Group 的磁盘**，
    //    状态里只传文件名（几十字节），扩展用 FileManager 读文件 —— 文件 I/O 不受资源目录限制。

    /// 图标文件目录（App Group 容器下 `ActivityIcons/`）
    static var activityIconDirectory: URL {
        let base = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: PickupStorage.appGroupID)
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("ActivityIcons", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// App 侧：把某个名字的品牌/自定义图标渲染成不透明 PNG 落盘，返回文件名。
    ///
    /// 不透明是必须的 —— 实时活动的 accented 渲染会按 alpha 生成掩膜，
    /// 透明底 + 图形的结果就是整块被涂白（真机踩过）。
    static func activityIconFile(for name: String, side: CGFloat = 132) -> String? {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return nil }
        let safe = key.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "icon"
        // 版本前缀：渲染逻辑改了就换前缀，避免读到旧图（文件名里没有别的东西可用来判新旧）
        // 文件名里带版本号：图标（或自定义图标）一改就换名字，旧的缓存图不会被复用
        let stamp = IconRevision.shared.value
        let filename = "act3-" + safe + "-" + String(Int(side)) + "-" + String(stamp) + ".png"
        let url = activityIconDirectory.appendingPathComponent(filename)
        var needsRender = !FileManager.default.fileExists(atPath: url.path)
        if !needsRender, let img = UIImage(contentsOfFile: url.path) {
            needsRender = img.size.width < side * 0.5
        }
        if needsRender {
            let size = CGSize(width: side, height: side)
            let image = UIGraphicsImageRenderer(size: size).image { ctx in
                let rect = CGRect(origin: .zero, size: size)
                UIBezierPath(roundedRect: rect, cornerRadius: side * 0.29).addClip()
                let info = CourierBrand.info(for: key)
                let colors = [info.from, info.to].map { value -> UIColor in
                    UIColor(red: CGFloat((value >> 16) & 0xFF) / 255,
                            green: CGFloat((value >> 8) & 0xFF) / 255,
                            blue: CGFloat(value & 0xFF) / 255, alpha: 1)
                }
                if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                             colors: colors as CFArray, locations: [0, 1]) {
                    ctx.cgContext.drawLinearGradient(gradient, start: .zero,
                                                     end: CGPoint(x: size.width, y: size.height),
                                                     options: [])
                }
                if let custom = iconImage(for: key) {
                    custom.draw(in: rect)
                } else if let asset = info.asset, let brand = UIImage(named: asset) {
                    // 品牌图铺满整块（等比填充，裁掉多余白边）
                    let scale = max(size.width / brand.size.width, size.height / brand.size.height)
                    let drawSize = CGSize(width: brand.size.width * scale,
                                          height: brand.size.height * scale)
                    brand.draw(in: CGRect(x: (size.width - drawSize.width) / 2,
                                          y: (size.height - drawSize.height) / 2,
                                          width: drawSize.width, height: drawSize.height))
                } else {
                    let mark = String(key.prefix(1)) as NSString
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: UIFont.systemFont(ofSize: side * 0.46, weight: .bold),
                        .foregroundColor: UIColor.white
                    ]
                    let bound = mark.size(withAttributes: attrs)
                    mark.draw(at: CGPoint(x: (size.width - bound.width) / 2,
                                          y: (size.height - bound.height) / 2),
                              withAttributes: attrs)
                }
            }
            guard let png = image.pngData() else { return nil }
            try? png.write(to: url, options: .atomic)
        }
        return filename
    }

    /// 扩展侧：按文件名读回图标位图
    static func activityIcon(matching filename: String, directory: String? = nil) -> UIImage? {
        // 优先用状态里带过来的**绝对路径**：扩展进程里 `containerURL(forSecurityApplicationGroupIdentifier:)`
        // 有时拿不到（返回 nil 就回落到了扩展自己的 App Support，读不到 App 写的文件）。
        if let directory, !directory.isEmpty {
            let url = URL(fileURLWithPath: directory).appendingPathComponent(filename)
            if let data = try? Data(contentsOf: url), let image = UIImage(data: data) { return image }
        }
        let url = activityIconDirectory.appendingPathComponent(filename)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    // MARK: 图片

    /// 读图标（同名取自定义；没有返回 nil，显示层回落内置品牌图）
    /// 调试用：图标目录路径（`ICON_DUMP=1` 时打印，确认 App 和文件在同一处）
    static var entriesDumpDirectoryPath: String { directory.path }

    static func iconImage(for name: String) -> UIImage? {
        if let cached = cache[name] { return cached }
        guard let entry = entry(named: name) else { return nil }
        let image = self.image(forFile: entry.file)
        cache[name] = image
        return image
    }

    /// 图片目录：App Group 容器下的 `Icons/`；没有 App Group 时回落 Application Support
    private static var directory: URL {
        let base = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: PickupStorage.appGroupID)
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("Icons", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: 主色（卡面色 / 取件码色跟着用户上传的图走）

    private nonisolated(unsafe) static var colorCache: [String: UIColor] = [:]

    /// 取这张自定义图的主色，供卡片淡染与取件码着色使用。
    ///
    /// 🔴 2026-12-11 老大：「卡片的颜色、取件码的颜色都是取图标的颜色啊，图标换了，颜色自然也会变的」。
    ///    做法＝对图片做一次 `CIAreaAverage`（面积平均色），比逐像素众数快得多，
    ///    也不会像「取中心像素」那样被单点杂色带偏。结果按名称缓存（同一张图只算一次）。
    static func dominantColor(for name: String) -> UIColor? {
        if let cached = colorCache[name] { return cached }
        guard let image = iconImage(for: name), let cg = image.cgImage else { return nil }

        // 🔴 只统计「有颜色」的像素（2026-12-11 老大第二遍反馈：卡片颜色没取到图标主色）。
        //    直接对整张图做面积平均，白底图标会被白压成灰、然后被当成"无效色"回落品牌色 ——
        //    看着就像"根本没取图标的颜色"。所以先把接近白（>0.86）和接近黑（<0.12）的像素剔掉，
        //    再对剩下的求平均；剩下的像素太少（<8%）才认输返回 nil。
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let space = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: &pixels, width: side, height: side,
                                  bitsPerComponent: 8, bytesPerRow: side * 4,
                                  space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .low
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))

        var r = 0.0, g = 0.0, b = 0.0, count = 0.0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let pr = Double(pixels[i]) / 255
            let pg = Double(pixels[i + 1]) / 255
            let pb = Double(pixels[i + 2]) / 255
            let maxC = max(pr, max(pg, pb)), minC = min(pr, min(pg, pb))
            if maxC > 0.86 && minC > 0.72 { continue }   // 接近白：纸底、图标留白
            if maxC < 0.12 { continue }                  // 接近黑：描边、阴影
            r += pr; g += pg; b += pb; count += 1
        }
        guard count >= Double(side * side) * 0.08 else { return nil }
        let color = UIColor(red: CGFloat(r / count), green: CGFloat(g / count), blue: CGFloat(b / count), alpha: 1)
        colorCache[name] = color
        return color
    }

    private static func image(forFile file: String) -> UIImage? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(file)) else { return nil }
        return UIImage(data: data)
    }

    /// 缩放 216px 居中裁方 + JPEG 0.85（与 `StationDirectory.setIcon` 同一口径）
    private static func saveImage(_ data: Data, replacing old: String?) -> String? {
        guard let image = UIImage(data: data),
              let scaled = scaledSquare(image),
              let jpeg = scaled.jpegData(compressionQuality: 0.85) else { return nil }
        let file = "\(UUID().uuidString).jpg"
        do {
            try jpeg.write(to: directory.appendingPathComponent(file), options: .atomic)
        } catch { return nil }
        if let old, !old.isEmpty {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(old))
        }
        return file
    }

    private static func scaledSquare(_ image: UIImage, edge: CGFloat = 216) -> UIImage? {
        let side = min(image.size.width, image.size.height)
        guard side > 0 else { return nil }
        let crop = CGRect(x: (image.size.width - side) / 2,
                          y: (image.size.height - side) / 2,
                          width: side, height: side)
        guard let cg = image.cgImage?.cropping(to: CGRect(x: crop.origin.x * image.scale,
                                                          y: crop.origin.y * image.scale,
                                                          width: side * image.scale,
                                                          height: side * image.scale)) else { return nil }
        let target = CGSize(width: edge, height: edge)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            UIImage(cgImage: cg, scale: 1, orientation: image.imageOrientation)
                .draw(in: CGRect(origin: .zero, size: target))
        }
    }

    /// 脚手架 / 回归用：清空（仅测试调用）
    static func removeAll() {
        all.filter { !$0.file.isEmpty }
            .forEach { try? FileManager.default.removeItem(at: directory.appendingPathComponent($0.file)) }
        write([])
        cache.removeAll()
    }
}

extension Notification.Name {
    /// 图标库变动（页面与卡片即时刷新）
    static let iconLibraryChanged = Notification.Name("codelumi.iconLibraryChanged")
}
