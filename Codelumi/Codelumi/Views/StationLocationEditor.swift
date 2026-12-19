import SwiftUI
import MapKit
import CoreLocation

// MARK: - 驿站定位编辑页（2026-11-16 开发者：到达提醒 / 实验室）
//
// 内置驿站与自定义驿站**共用这一页**：内置的只读项是名称 / 图标 / 能否删除，
// 位置同样可以自己设。交互按老大定的口径：
//   · 地图上点一下落点（可反复改）；
//   · 或「用当前位置」一键记点（只申请「使用期间」，不碰「始终」）；
//   · 再选提醒半径，决定这个驿站是否纳入到达提醒。
//
// ⚠️ 地图底图依赖系统地图服务，离线时可能空白 —— 但取坐标不依赖底图，
//    仍可点选 / 用当前位置，这也是把到达提醒标成实验功能的原因之一。

struct StationLocationEditor: View {

    let stationName: String

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var locationStore = StationLocationStore.shared

    @State private var coordinate: CLLocationCoordinate2D?
    @State private var radius: CLLocationDistance
    @State private var enabled: Bool
    @State private var camera: MapCameraPosition
    @State private var hint: String?
    @State private var askingLocation = false
    /// 没存过位置时，进页面自动取一次当前位置当默认点（只跑一次）
    @State private var didAutoLocate = false

    init(stationName: String) {
        self.stationName = stationName
        let saved = StationLocationStore.shared.location(for: stationName)
        _coordinate = State(initialValue: saved?.coordinate)
        _radius = State(initialValue: saved?.radius ?? StationLocation.defaultRadius)
        _enabled = State(initialValue: saved?.enabled ?? false)
        if let saved {
            let span = max(saved.radius * 4, 1_000)
            _camera = State(initialValue: .region(MKCoordinateRegion(
                center: saved.coordinate,
                latitudinalMeters: span,
                longitudinalMeters: span)))
        } else {
            _camera = State(initialValue: .automatic)
        }
    }

    private var corner: CGFloat { AppTheme.innerRadius }

    /// 当前地点本身已经是组（旧驿站组 / 规则合并组）时，不再显示「所属组」。
    private var isGroupTarget: Bool {
        if StationGroupStore.group(named: stationName) != nil { return true }
        let name = stationName.trimmingCharacters(in: .whitespacesAndNewlines)
        return AddressRuleStore.all.contains {
            $0.matchMode == .members
                && $0.title == name
                && ($0.category == .station || $0.category == .locker)
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                arrivalToggleCard
                mapCard
                coordinateCard
                settingsCard
                if !isGroupTarget {
                    // 这里的组绑定自定义规则集里「直接添加」合并出的组
                    RuleGroupMembershipRow(stationName: stationName)
                }
                disclaimer
                if locationStore.location(for: stationName) != nil {
                    deleteButton
                }
            }
            .padding(.horizontal, AppTheme.hInset)
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .background(AppTheme.pageBackground)
        .navigationTitle("定位与提醒")
        .navigationBarTitleDisplayMode(.inline)
        .cloaksTabBar()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("保存") { save() }
                    .fontWeight(.semibold)
                    .disabled(coordinate == nil)
            }
        }
        .task {
            // 老大 2026-11-17：定位直接手动选，打开就该有个可用的默认点 ——
            // 没存过位置时自动取当前位置落到地图上，想换就点地图别处。
            guard !didAutoLocate else { return }
            didAutoLocate = true
            guard coordinate == nil else { return }
            useCurrentLocation()
        }
    }

    // MARK: 地图

    private var mapCard: some View {
        MapReader { proxy in
            Map(position: $camera) {
                if let coordinate {
                    Marker(stationName, coordinate: coordinate)
                }
            }
            .frame(height: 260)
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .stroke(.primary.opacity(0.10), lineWidth: 0.5)
            }
            .mapControls {
                MapCompass()
            }
            // 🔴 2026-12-09：这套是「编辑已有驿站位置」的界面，和添加驿站时那个
            //    `StationLocationPicker` 是两套实现。上次只改了后者，这里就漏了 ——
            //    两个界面必须给同一句说明，否则用户会以为功能没了。
            .overlay(alignment: .bottom) {
                Text("拖动地图移动，双指缩放，点一下选位置")
                    .font(AppTheme.TypeScale.note)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .appGlass(.capsule)
                    .padding(.bottom, 10)
                    .allowsHitTesting(false)
            }
            // 点一下即落点。Map 自身的拖拽/缩放手势与 tap 不冲突。
            .onTapGesture { point in
                if let hit = proxy.convert(point, from: .local) {
                    coordinate = hit
                    hint = nil
                }
            }
            .overlay(alignment: .topTrailing) {
                // 🔴 放右上角：右下角是「高德地图」法律信息水印，圆钮压上去会打架
                locateButton
                    .padding(10)
            }
        }
        .overlay(alignment: .bottom) {
            if coordinate == nil {
                Text("在地图上点按，标记驿站所在位置")
                    .font(AppTheme.TypeScale.note)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .appGlass(.capsule)
                    .padding(.bottom, 10)
                    .allowsHitTesting(false)
            }
        }
    }

    /// 地图右下角的「定位到当前位置」圆钮。
    /// 🔴 2026-11-17：原来是整条白卡按钮，占地又显眼；定位改成默认自动取一次，
    ///    这里只留一个返场用的圆钮（失败了也能重试）。
    private var locateButton: some View {
        Button(action: useCurrentLocation) {
            Image(systemName: askingLocation ? "location.fill" : "location")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(AppTheme.violet)
                .frame(width: 38, height: 38)
                .appGlass(.circle)
                .overlay {
                    Circle().stroke(.primary.opacity(0.08), lineWidth: 0.5)
                }
        }
        .buttonStyle(.plain)
        .disabled(askingLocation)
        .accessibilityLabel("定位到当前位置")
    }

    private func useCurrentLocation() {
        askingLocation = true
        StationLocationService.shared.requestCurrentCoordinate { hit in
            askingLocation = false
            guard let hit else {
                hint = "没取到当前位置。可以在地图上点一下，或到系统设置里检查定位权限。"
                return
            }
            coordinate = hit
            camera = .region(MKCoordinateRegion(center: hit,
                                                latitudinalMeters: 1_000,
                                                longitudinalMeters: 1_000))
            hint = nil
        }
    }

    // MARK: 设置

    /// 顶部：这个地点的到达提醒开关
    private var arrivalToggleCard: some View {
        VStack(spacing: 0) {
            SettingsPlainRow(title: "到达提醒", isLab: true) {
                Toggle("", isOn: $enabled)
                    .labelsHidden()
                    .tint(AppTheme.accent)
            }
        }
        .settingsCard()
    }

    private var settingsCard: some View {
        VStack(spacing: 0) {
            SettingsPlainRow(title: "提醒半径") {
                // 原生 `Menu`：系统给对号、液态玻璃与展开/收起形变。
                // label 用灰字 + chevron 包一层，避免被系统强制染成按钮蓝。
                Menu {
                    Picker("", selection: Binding(
                        get: { radius },
                        set: { radius = $0 }
                    )) {
                        ForEach(StationLocation.radiusOptions, id: \.self) { option in
                            Text(Self.radiusLabel(option)).tag(option)
                        }
                    }
                } label: {
                    SettingsValueLabel(text: Self.radiusLabel(radius))
                }
                .tint(.primary)
            }
        }
        .settingsCard()
    }

    /// 半径的显示文案。
    private static func radiusLabel(_ value: CLLocationDistance) -> String {
        value >= 1_000 ? "1 公里" : "\(Int(value)) 米"
    }

    private var coordinateCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("当前坐标")
                .font(AppTheme.TypeScale.note)
                .foregroundStyle(.tertiary)
            if let coordinate {
                Text(String(format: "%.5f, %.5f",
                            coordinate.latitude, coordinate.longitude))
                    .font(AppTheme.TypeScale.body.monospacedDigit())
                    .foregroundStyle(.secondary)
            } else {
                Text("未设置")
                    .font(AppTheme.TypeScale.body)
                    .foregroundStyle(.tertiary)
            }
            if let hint {
                Text(hint.L)
                    .font(AppTheme.TypeScale.note)
                    .foregroundStyle(AppTheme.pendingTint)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .cardSurface()
    }

    private var disclaimer: some View {
        // 2026-11-22 开发者：「实验标记要挂在到达提醒的标题里」——
        // 徽章已挪到上面那一行，这里只留代价与承诺，不再重复标记。
        Text("系统围栏可能有几分钟延迟，低电量、离线或定位精度差时可能不触发。位置只存本机，用于判断你是否到达，不上传、不记录轨迹。")
            .font(AppTheme.TypeScale.note)
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var deleteButton: some View {
        Button {
            locationStore.set(nil, for: stationName)
            dismiss()
        } label: {
            Text("删除这个位置")
                .font(AppTheme.TypeScale.bodyMedium)
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Color.red.opacity(0.10),
                            in: .rect(cornerRadius: corner, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func save() {
        guard let coordinate else {
            hint = "先在地图上点一下，或按「用当前位置」。"
            return
        }
        locationStore.set(StationLocation(latitude: coordinate.latitude,
                                          longitude: coordinate.longitude,
                                          radius: radius,
                                          enabled: enabled),
                          for: stationName)
        dismiss()
    }
}
