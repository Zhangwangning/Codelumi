//
//  BackupService.swift
//  Codelumi
//
//  本机数据导出 / 导入（2026-11-25 老大要求）。
//
//  为什么要有它：记录默认只在本机，删 App 就没了。iCloud 同步是可选的，
//  而且只同步记录、不同步设置。这里给用户一个能自己保管的出口：
//  导出成一个文件，存进「文件」App，重装后导回来。
//
//  🔴 加密不是可选项：文件里是取件码、地址、手机号级别的信息，
//     落在「文件」App 里可能被任何 App 读到，必须密文。
//

import Foundation
import CryptoKit

enum BackupService {

    // MARK: 文件格式

    /// 文件头：`CDLB` + 版本号。导入时先验这两个字节，避免把别的文件喂进来。
    private static let magic = Data("CDLB".utf8)
    private static let formatVersion: UInt8 = 1

    /// 备份里装的东西。字段**只增不删**，导入时全部 `decodeIfPresent`，
    /// 老备份在新版本里仍能读。
    struct Payload: Codable {
        var version: Int = 1
        var exportedAt: Date = .now
        var appVersion: String = ""
        var records: [PickupRecord] = []
        var entitlement: EntitlementSnapshot? = nil
        /// 设置项白名单（key → 字符串值）。只导真正需要跟着数据走的那几项。
        var settings: [String: String] = [:]
    }

    enum BackupError: LocalizedError {
        case notABackup
        case unsupportedVersion(UInt8)
        case corrupt
        case keyUnavailable

        var errorDescription: String? {
            switch self {
            case .notABackup:        return "这个文件不是 Codelumi 的备份。"
            case .unsupportedVersion(let v): return "备份版本 \(v) 太新，请先更新 App。"
            case .corrupt:           return "备份文件已损坏，无法读取。"
            case .keyUnavailable:    return "找不到解密密钥。这个备份可能来自另一台设备或其他 iCloud 账号。"
            }
        }
    }

    // MARK: 密钥

    /// 密钥存在**钥匙串**里，并开 `kSecAttrSynchronizable`：
    ///  · iOS 删 App 不清钥匙串 → 重装后仍能解开自己导出的备份；
    ///  · 开了同步 → 换设备登录同一 iCloud 也能解。
    /// 换 iCloud 账号或抹机才会丢，那种情况下只能提示用户备份不可用。
    private static let keyService = "com.jikezhang.codelumi.backup"
    private static let keyAccount = "master-key"

    private static func masterKey() -> SymmetricKey? {
        if let existing = readKeyFromKeychain() {
            return existing
        }
        // 钥匙串里没有：先看**兜底密钥文件**（见下），再考虑新建
        if let raw = readFallbackKey() {
            return SymmetricKey(data: raw)
        }
        // 新建一把，两条路都写：钥匙串（删 App 仍在）+ 沙箱内密钥文件（钥匙串不可用时兜底）
        let fresh = SymmetricKey(size: .bits256)
        let raw = fresh.withUnsafeBytes { Data($0) }
        writeKeyToKeychain(raw)
        if readKeyFromKeychain() == nil {
            writeFallbackKey(raw)
        }
        return fresh
    }

    /// 🔴 兜底密钥文件（2026-12-13）：
    /// 有些环境根本没有可用钥匙串 —— 模拟器、未登录 iCloud 且关闭本机钥匙串、
    /// 或者签名缺 keychain 权限。那时带同步属性的 add 与不带属性的 add 全都失败，
    /// 密钥一变，写出去的备份**永远解不开**（实测 restore=corrupt）。
    /// 兜底把密钥写到 App 沙箱的 `Application Support/backup.key`：
    /// 它不在「文件」App 的可见目录里，备份文件（在 Documents）仍不会被别的 App 解开；
    /// 代价是删 App 会连密钥一起删，那种情况下只剩钥匙串那条路能救。
    private static var fallbackKeyURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("backup.key")
    }

    private static func readFallbackKey() -> Data? {
        guard let data = try? Data(contentsOf: fallbackKeyURL), data.count == 32 else { return nil }
        return data
    }

    private static func writeFallbackKey(_ raw: Data) {
        try? raw.write(to: fallbackKeyURL, options: [.atomic, .completeFileProtection])
    }

    private static func readKeyFromKeychain() -> SymmetricKey? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keyService,
            kSecAttrAccount as String: keyAccount,
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, data.count == 32 else { return nil }
        return SymmetricKey(data: data)
    }

    private static func writeKeyToKeychain(_ raw: Data) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keyService,
            kSecAttrAccount as String: keyAccount,
        ]
        SecItemDelete(base as CFDictionary)

        var attributes = base
        attributes[kSecValueData as String] = raw
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock

        // 🔴 2026-12-13 实测：没有 iCloud 钥匙串（模拟器、未登录 iCloud、
        //    关闭「密码与钥匙串」）时，带 `kSecAttrSynchronizable` 的 add 会失败，
        //    而失败被我们忽略 → 下次读不到 key → 当场生成新 key → 写出去的备份
        //    永远解不开（表现为 restore=corrupt）。所以：先试同步，失败就去掉
        //    同步属性再写一次，保证**至少本机能解开**。
        var withSync = attributes
        withSync[kSecAttrSynchronizable as String] = true
        if SecItemAdd(withSync as CFDictionary, nil) == errSecSuccess { return }
        SecItemAdd(attributes as CFDictionary, nil)
    }

    /// 调试用：钥匙串里到底有没有那把 key
    static func keyAvailable() -> Bool { readKeyFromKeychain() != nil }

    // MARK: 导出

    /// 生成加密备份文件，写到临时目录，返回 URL 供 `ShareLink` 分享。
    /// 生成**加密后的字节**（2026-12-13 抽出：备份到「文件」App 的固定目录也走这条，
    /// 与「分享出去」用的是同一份密文，不重复实现）。
    static func encryptedData(records: [PickupRecord],
                              entitlement: EntitlementSnapshot?) throws -> Data {
        guard let key = masterKey() else { throw BackupError.keyUnavailable }

        let payload = Payload(
            appVersion: (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "",
            records: records,
            entitlement: entitlement,
            settings: exportedSettings()
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let plain = try encoder.encode(payload)

        let sealed = try AES.GCM.seal(plain, using: key)
        guard let combined = sealed.combined else { throw BackupError.corrupt }

        var file = magic
        file.append(formatVersion)
        file.append(combined)
        return file
    }

    static func exportFile(records: [PickupRecord],
                           entitlement: EntitlementSnapshot?) throws -> URL {
        let file = try encryptedData(records: records, entitlement: entitlement)
        let stamp = ISO8601DateFormatter().string(from: .now)
            .replacingOccurrences(of: ":", with: "-")
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Codelumi 备份 \(stamp).codelumi")
        try file.write(to: url, options: .atomic)
        return url
    }

    /// 只导跟数据一起搬的东西：排序方式、显示开关、取件码外观。
    /// 不导 UI 偏好（语言、图标、字号）—— 那些是"这台设备上怎么显示"，不是数据。
    private static func exportedSettings() -> [String: String] {
        let keys = [
            PickupStorage.listSortKey,
            "codelumi.widget.showAddress",
            "codelumi.widget.showCompany",
            "codelumi.widget.showStation",
            "codelumi.widget.showComplete",
            CodeAppearanceSettings.colorKey,
            CodeAppearanceSettings.emphasisKey,
            CodeAppearanceSettings.groupMultipleKey,
        ]
        let defaults = PickupStorage.sharedDefaults
        var out: [String: String] = [:]
        for key in keys {
            if let value = defaults.object(forKey: key) {
                out[key] = "\(value)"
            }
        }
        return out
    }

    // MARK: 导入

    struct ImportResult {
        var added: Int
        var updated: Int
    }

    /// 解密并读回备份。**只解析，不落盘** —— 落库由调用方决定合并策略。
    static func read(from url: URL) throws -> Payload {
        // 从「文件」App 选来的文件位于沙箱外，必须取安全作用域
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let data = try Data(contentsOf: url)
        guard data.count > magic.count + 1,
              data.prefix(magic.count) == magic else { throw BackupError.notABackup }

        let version = data[magic.startIndex + magic.count]
        guard version <= formatVersion else { throw BackupError.unsupportedVersion(version) }

        guard let key = masterKey() else { throw BackupError.keyUnavailable }
        let body = data.dropFirst(magic.count + 1)

        do {
            let box = try AES.GCM.SealedBox(combined: body)
            let plain = try AES.GCM.open(box, using: key)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(Payload.self, from: plain)
        } catch {
            // 密钥不对 / 文件被截断，都归到这里 —— 不区分，避免泄露"密钥对了但内容坏了"
            throw BackupError.corrupt
        }
    }

    /// 把备份里的记录并进现有数据：同 id 取 `updatedAt` 新的那条，
    /// 新 id 直接加。返回各自条数，给用户一句准确的回执。
    static func merge(_ incoming: [PickupRecord], into current: [PickupRecord]) -> (merged: [PickupRecord], result: ImportResult) {
        var byID = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
        var added = 0, updated = 0
        for record in incoming {
            if let existing = byID[record.id] {
                if (record.updatedAt ?? .distantPast) > (existing.updatedAt ?? .distantPast) {
                    byID[record.id] = record
                    updated += 1
                }
            } else {
                byID[record.id] = record
                added += 1
            }
        }
        return (Array(byID.values), ImportResult(added: added, updated: updated))
    }

    /// 恢复设置项（类型靠 key 决定，这里只处理能确定的那几项）
    static func restoreSettings(_ settings: [String: String]) {
        let defaults = PickupStorage.sharedDefaults
        for (key, raw) in settings {
            switch key {
            case PickupStorage.listSortKey:
                defaults.set(raw, forKey: key)
            case "codelumi.widget.showAddress", "codelumi.widget.showCompany",
                 "codelumi.widget.showStation", "codelumi.widget.showComplete",
                 CodeAppearanceSettings.emphasisKey, CodeAppearanceSettings.groupMultipleKey:
                defaults.set(raw == "1" || raw.lowercased() == "true", forKey: key)
            default:
                defaults.set(raw, forKey: key)
            }
        }
    }
}
