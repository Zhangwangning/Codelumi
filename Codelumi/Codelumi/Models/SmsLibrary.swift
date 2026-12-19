import Foundation

// MARK: - 短信示例库（Debug 专用）
//
// 这里只保留**虚构**的取件、验证码和营销短信，用来给 Debug 示例数据与截图提供
// 稳定的解析样本。任何真实短信、姓名、电话、地址、银行卡或验证码都不得写进仓库。
// Release 包不编译本文件。

#if DEBUG
enum SmsLibrary {

    /// 虚构短信样本（多行字符串可由 `PickupParser.segments` 拆成多条）。
    /// 收尾 `"""` 必须独占一行（当前工具链对多行 raw string 有编译 bug）。
    static let raw: String = """
【菜鸟驿站】您的包裹已到示例小区南门菜鸟驿站，请凭8-2-301取件。
【兔喜生活】您的圆通快递包裹已到示例花园东门兔喜生活，取件码240351，请及时取件。
【拼多多】您的圆通快递快件已到示例广场店（便利超市）店站点，取件码D-1-3516
【微快递】凭取件码199480，前往示例大厦底商快递驿站2号柜取您的包裹
【申通快递】请凭9-15-34到示例便利店取件
【妈妈驿站】取货码47-6-637，您有圆通快递包裹，已到示例大学北门妈妈驿站
【丰巢】凭取件码5521到示例小区南门丰巢智能柜取件
【京东物流】您的运单尾号为7712的快递已到示例路营业部，请凭尾号取件
【极兔速递】凭A-2667到示例超市取运单尾号6624包裹
【圆通快递】凭0627-0070到示例小区南门便利店取运单尾号3334包裹
【兔喜生活】您有快递已暂存示例小区北门店，暂存码110226
【中通快递】取件码03-1-502，请到示例驿站领取
【顺丰速运】您的快件已到达示例花园顺丰驿站，运单号SF1234567890123，请凭取件码6603取件
【邮政EMS】您的包裹已到示例路邮政EMS揽投部，取件码4420
【极兔速递】您的包裹已到示例小区北门快递超市，请凭取件码1017-2211领取
【示例驿站】取件码A-3-206，请到示例广场2号柜领取
【示例快递】您的包裹已到示例社区西门驿站，凭取件码5-2-2277取件。
【示例商城】您的验证码为123456，5分钟内有效，请勿泄露。
【示例银行】您尾号0000的储蓄卡消费人民币58.00元。
【示例快递】您的包裹正在派送中，请保持电话畅通。
"""

    /// 解析全部虚构短信，返回能识别的取件记录（按 类别+凭证+地址 指纹去重）。
    /// 时间分散在过去约两天，约 1/4 标记已取，用于 Debug 页面展示。
    static func parsedRecords() -> [PickupRecord] {
        let parsed = PickupParser.parseAll(raw, ocrSource: false)
        var seen = Set<String>()
        var out: [PickupRecord] = []
        let now = Date()
        for (i, item) in parsed.enumerated() {
            let it = item.normalized
            let fp = it.kind.rawValue + "|" + it.value + "|" + it.address
            if !seen.insert(fp).inserted { continue }
            var record = PickupRecord(
                company: it.company,
                code: it.value,
                kind: it.kind,
                address: it.address,
                rawMessage: it.rawText,
                receivedAt: now.addingTimeInterval(-Double(i * 53 + 37) * 60),
                isPickedUp: false,
                courier: it.courier.isEmpty ? nil : it.courier,
                waybill: it.kind == .waybill ? nil : (it.waybill.isEmpty ? nil : it.waybill),
                tail: it.kind == .tail ? nil : (it.tail.isEmpty ? nil : it.tail),
                shelf: it.shelf.isEmpty ? nil : it.shelf,
                locker: it.locker.isEmpty ? nil : it.locker
            )
            let pick = (out.count % 4 == 0)
            record.isPickedUp = pick
            if pick { record.pickedUpAt = record.receivedAt.addingTimeInterval(2 * 3600) }
            out.append(record)
        }
        return out
    }

    /// 示例库解析统计。
    struct Stats {
        let totalSegments: Int
        let matched: Int
        let unmatched: Int
    }

    static func stats() -> Stats {
        let segs = PickupParser.segments(raw)
        let matched = segs.filter { PickupParser.parse($0) != nil }.count
        return Stats(totalSegments: segs.count, matched: matched, unmatched: segs.count - matched)
    }

    /// 分段展示条目：示例短信段 + 是否成功解析为取件。
    struct Entry {
        let text: String
        let isPickup: Bool
    }

    static func entries() -> [Entry] {
        PickupParser.segments(raw).map { Entry(text: $0, isPickup: PickupParser.parse($0) != nil) }
    }
}
#endif
