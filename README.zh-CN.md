# Codelumi · 珞米

**纯离线的 iOS 取件码收集与管理工具。** Codelumi 把分散在短信、通知、截图和文本里的取件信息整理成清晰的卡片：待取、已取、退货上门，一眼找到需要的取件码，不让记录离开你的设备。

> **当前版本：1.2.5**

[English overview](README.md)

## 功能

- **收集取件信息**：粘贴文本、导入截图（含长截图），或通过快捷指令自动化接收短信。取件码、平台、快递公司、驿站与地址都在本机解析。
- **退货取件专用卡**：只有原文明确带有退货/售后语境，并出现取件凭证与上门线索时，才显示双栏退货卡。卡面展示平台、商品、上门日期/时段，以及琥珀色票根里的退货取件码；普通快递卡保持原样。
- **退货状态**：清单里的圆圈、详情页按钮、锁屏实时活动和灵动岛展开视图都使用退货语义。已取后取件码会划线，状态显示为「已交寄」，按钮显示为「标记为已退货」「已退货」或「恢复为待退货」。
- **清晰的记录管理**：待取/已取列表、搜索排序、货架与柜号、驿站分组、地址合并、详情编辑、备注、运单号、导出与本机备份。
- **多入口查看**：桌面小组件、锁屏卡片与灵动岛（支持时）；可在详情页与列表中直接标记已取或恢复待取。
- **本机提醒与快捷指令**：入库通知、每日提醒和基于短信触发条件的快捷指令自动化。Apple 端侧智能仅作为正则解析的辅助，用于补齐未识别的字段；不接第三方模型、API Key 或网络服务。
- **个性化**：浅色/深色外观、字体大小、自定义 App 图标、简体/繁体中文。

## 隐私

- 不需要账号，不接入第三方统计 SDK，不向开发者的服务器上传数据。
- 解析、OCR 与数据存储都在本机完成；开启 iCloud 同步时，数据只保存在你自己的 iCloud 账户。
- 卸载 App 或清除记录会移除本机数据，不设云端回收站。

## 本地构建

环境：带 iOS 27 SDK 的 Xcode，最低部署目标 iOS 17.0。工程没有第三方依赖，也不使用 Swift Package Manager。

```bash
xcodebuild \
  -project Codelumi/Codelumi.xcodeproj \
  -scheme Codelumi \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath /tmp/codelumi-build \
  build \
  CODE_SIGNING_ALLOWED=NO \
  OTHER_SWIFT_FLAGS="-disable-sandbox"
```

要在真机运行，请用 Xcode 打开 `Codelumi/Codelumi.xcodeproj`，选择 `Codelumi` scheme，并配置自己的开发团队与 Bundle ID。App 与小组件通过 App Group 共享记录。

## 仓库结构

```text
Codelumi/        Xcode 工程：App、共享代码、小组件扩展与资源
docs/            解析规格与 iPhone Duo 适配笔记
tools/           离线的解析/品牌自检脚本与图标源素材工具
```

## 解析原则

1. **正则为主**：用确定性的本地规则提取取件码、运单号、快递公司、地址与退货字段，；离线回归覆盖 514 个测试片段，识别 193 条、地址 192 条。测试语料不入库，仓库只保留统计数量。
2. **端侧智能只补空**：Apple 端侧模型可用时，只辅助补齐正则没识别的字段，不覆盖已识别取件码；不可用时全部功能照常工作。
3. **退货判断看证据**：「取件码/取货码/退货码/上门取件码」等凭证词，要和明确的退货、售后或上门语境同时出现，才判为退货取件；普通驿站短信里顺带一句「支持退换货」「可预约上门取件」不会误判。快递公司只认原文里紧邻「快递员/上门/揽收」等词的明确称呼，不会拿运单号前缀当承运方。

详见 [docs/parser-spec.md](docs/parser-spec.md)。

## 本地自检

```bash
# 解析回归
swiftc -O -o /tmp/parser-regression \
  Codelumi/Codelumi/Models/PickupParser.swift \
  tools/parser-regression/main.swift
/tmp/parser-regression /path/to/your-test-messages.txt   # 自备测试文本，语料不入库
```

`tools/` 下还包含品牌表、去重、通知、OCR 管线与 iOS 17 兼容性等独立自检脚本；这些脚本只在开发时运行，不随 App 打包。

## 开发与致谢

Codelumi 由极客ZHANG独立设计与开发。解析思路源自作者自己的「快递取件码」快捷指令项目，后来演进为原生 iOS App。快递公司、驿站和平台的图标仅用于标识取件来源，相关名称与标识归各自权利人所有，不代表授权、合作或背书。联系方式：zhang_wangning@126.com。
