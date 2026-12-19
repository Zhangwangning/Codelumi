import SwiftUI

/// 退货取件卡（列表 / 文本预览 / 识图确认）共用的尺寸与颜色。
enum ReturnPickupCardStyle {
    static let cardTint = Color(hex: 0x7168C9)
    static let ticketInk = Color(hex: 0x715020)
    static let ticketTop = Color(hex: 0xFFE8AB)
    static let ticketBottom = Color(hex: 0xFFF5DA)
    static let ticketRule = Color(hex: 0xB99A5B).opacity(0.45)

    /// 右栏票根宽度：从 92pt 起，每多一位放宽 7pt，最多 152pt。
    static func ticketWidth(for code: String) -> CGFloat {
        min(152, 92 + CGFloat(max(0, code.count - 4)) * 7)
    }

    static func codeFontSize(for code: String) -> CGFloat {
        switch code.count {
        case ...4: return 27
        case 5: return 25
        case 6: return 23.5
        case 7: return 22
        case 8: return 20.5
        case 9: return 19
        case 10: return 17.5
        case 11: return 16.5
        case 12: return 15.5
        default: return code.count > 12 ? 15.5 : 14
        }
    }
}

/// 退货取件卡：和普通取件卡同宽、同高（122pt）、同圆角；左边放平台消息与上门时段，
/// 右边票根只放取件码。分类与字段来自 `ReturnPickupParser`，这里只负责排版。
struct ReturnPickupCard: View {
    let code: String
    let info: ReturnPickupInfo
    let isDone: Bool
    var selectionState: Bool? = nil
    /// 传 nil 时只画一个静态的空勾选圈（文本添加页的只读预览）。
    var onToggle: (() -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme

    init(record: PickupRecord, info: ReturnPickupInfo, isDone: Bool,
         selectionState: Bool? = nil, onToggle: @escaping () -> Void = {}) {
        self.code = record.code
        self.info = info
        self.isDone = isDone
        self.selectionState = selectionState
        self.onToggle = onToggle
    }

    init(code: String, info: ReturnPickupInfo) {
        self.code = code
        self.info = info
        self.isDone = false
        self.selectionState = nil
        self.onToggle = nil
    }

    private let cardTint = Color(hex: 0x7168C9)
    private let ticketInk = Color(hex: 0x715020)
    private let ticketTop = Color(hex: 0xFFE8AB)
    private let ticketBottom = Color(hex: 0xFFF5DA)
    private let doneFill = Color(hex: 0x9A682C)
    private let selectionTint = Color(hex: 0x6F66D8)

    private var primaryInk: Color {
        colorScheme == .dark ? Color.white.opacity(0.92) : Color(hex: 0x302E56)
    }

    private var secondaryInk: Color {
        colorScheme == .dark ? Color.white.opacity(0.60) : Color(hex: 0x6B6785)
    }

    var body: some View {
        HStack(spacing: 0) {
            mainColumn
            ticketColumn
        }
        .frame(maxWidth: .infinity)
        .frame(height: 122)
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous))
        .settingsCard(tint: cardTint)
        .opacity(isDone ? 0.72 : 1)
    }

    // MARK: 左栏：平台消息 + 上门时段

    private var mainColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            if info.goodsSummary == nil {
                Spacer(minLength: 0)
            }

            topRow

            if let goods = info.goodsSummary {
                goodsLine(goods)
                    .padding(.top, 5)
            }

            Spacer(minLength: 0)

            bottomRow

            if info.goodsSummary == nil {
                Spacer(minLength: 0)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var topRow: some View {
        HStack(spacing: 6) {
            platformAvatar

            Text(info.platform ?? "退货取件")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(primaryInk)
                .lineLimit(1)

            if let statusText {
                Spacer(minLength: 4)
                Text(statusText)
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(statusInk)
                    .lineLimit(1)
                    .padding(.horizontal, 7)
                    .frame(height: 18)
                    .background(statusBackground, in: Capsule())
                    .fixedSize()
            } else {
                Spacer(minLength: 0)
            }
        }
        .frame(height: 18)
    }

    private var statusText: String? {
        if isDone { return "已交寄" }
        return info.platform == nil ? nil : "退货取件"
    }

    private var statusInk: Color {
        if isDone {
            return colorScheme == .dark ? Color(hex: 0x7FD6B4) : Color(hex: 0x246E54)
        }
        return colorScheme == .dark ? Color(hex: 0xC5C1FF) : Color(hex: 0x4F4AA5)
    }

    private var statusBackground: Color {
        isDone ? Color(hex: 0x2F9C7B).opacity(0.10) : selectionTint.opacity(0.10)
    }

    private var platformAvatar: some View {
        CourierLogo(company: info.platform ?? "退货取件", size: 18, showsShadow: false)
    }

    private func goodsLine(_ goods: String) -> some View {
        Text("商品：" + goods)
            .font(.system(size: 10, weight: .regular))
            .foregroundStyle(colorScheme == .dark ? Color.white.opacity(0.82) : Color(hex: 0x5D5B7B))
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var bottomRow: some View {
        VStack(spacing: 0) {
            DashedDivider()
                .padding(.trailing, 2)

            HStack(alignment: .center, spacing: 6) {
                if info.dateText != nil || info.timeText != nil {
                    VStack(alignment: .leading, spacing: 0) {
                        if let date = info.dateText {
                            Text(date)
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(secondaryInk)
                                .lineLimit(1)
                        }
                        if let time = info.timeText {
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                Text(time)
                                    .font(.system(size: time.count > 11 ? 13.5 : 15, weight: .bold))
                                    .foregroundStyle(primaryInk)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                                if let courier = info.courierText {
                                    Text("\(courier) 上门")
                                        .font(.system(size: 8, weight: .semibold))
                                        .foregroundStyle(secondaryInk)
                                        .lineLimit(1)
                                        .fixedSize(horizontal: true, vertical: false)
                                }
                            }
                        }
                    }
                } else {
                    Text("快递员上门时出示取件码")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(secondaryInk)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }

                Spacer(minLength: 4)

                rightControl
            }
            .padding(.top, 5)
        }
    }

    @ViewBuilder
    private var rightControl: some View {
        if let selected = selectionState {
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(selected ? selectionTint : Color.secondary.opacity(0.45))
                .frame(width: 44, height: 44)
        } else if let onToggle {
            CompleteButton(isDone: isDone,
                           tint: doneFill,
                           action: onToggle,
                           doneAccessibilityLabel: "已交寄，轻点可恢复为待取件",
                           pendingAccessibilityLabel: "标记为已交寄")
        } else {
            Circle()
                .strokeBorder(Color.secondary.opacity(0.5), lineWidth: 1.8)
                .frame(width: 27, height: 27)
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)
        }
    }

    // MARK: 右栏：取件码票根

    private var ticketColumn: some View {
        VStack(spacing: 0) {
            Text("取件码")
                .font(.system(size: 8.5, weight: .semibold))
                .tracking(0.4)
                .foregroundStyle(ticketInk.opacity(0.72))

            Text(code)
                .font(.system(size: codeFontSize, weight: .bold, design: .rounded))
                .monospaced()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundStyle(ticketInk)
                .strikethrough(isDone, color: ticketInk.opacity(0.72))
                .padding(.top, 4)
                .padding(.horizontal, 3)

            Text("出示核验")
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(ticketInk.opacity(0.68))
                .padding(.top, 5)
        }
        .frame(width: ticketWidth)
        .frame(maxHeight: .infinity)
        .background(
            LinearGradient(colors: [ticketTop, ticketBottom],
                           startPoint: .topLeading,
                           endPoint: .bottomTrailing)
        )
        .overlay(alignment: .leading) {
            VerticalDashedRule()
                .stroke(Color(hex: 0xB99A5B).opacity(0.45),
                        style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        }
    }

    private var ticketWidth: CGFloat {
        ReturnPickupCardStyle.ticketWidth(for: code)
    }

    private var codeFontSize: CGFloat {
        ReturnPickupCardStyle.codeFontSize(for: code)
    }
}

struct VerticalDashedRule: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + 0.5, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + 0.5, y: rect.maxY))
        return path
    }
}
