import Foundation
import SwiftUI
import UIKit

/// 表盘槽位触发动作（后续每新增一个子应用，只需在这里加一个 case 并填入槽位即可）
enum WatchSlotAction {
    case openTab(AppTab)
    case emptyPlaceholder
}

/// 单个表盘应用槽位定义
struct WatchAppSlot: Identifiable {
    let id: Int
    let axialQ: Int
    let axialR: Int
    let title: String?
    let systemImage: String?
    let gradientColors: [Color]?
    let action: WatchSlotAction

    var isEmpty: Bool {
        title == nil
    }

    var displayTitle: String {
        if let title {
            return title
        }
        return String(format: "待添加 · #%02d", id + 1)
    }
}

/// 生成 Apple Watch 风格的六边形同心圆图标槽位（中心 1 + 1 圈 6 + 2 圈 12 + 3 圈 18 = 37 个）
private enum WatchLauncherCatalog {
    static func makeSlots(rings: Int = 3) -> [WatchAppSlot] {
        var coords: [(q: Int, r: Int, ring: Int, angle: Double)] = []
        for q in -rings...rings {
            for r in -rings...rings {
                let s = -q - r
                let ring = max(abs(q), abs(r), abs(s))
                if ring <= rings {
                    let x = Double(q) + Double(r) * 0.5
                    let y = Double(r) * sqrt(3.0) / 2.0
                    let angle = atan2(y, x)
                    coords.append((q: q, r: r, ring: ring, angle: angle))
                }
            }
        }

        // 按由内向外、顺时针排序，保证编号规律直观
        coords.sort { lhs, rhs in
            if lhs.ring != rhs.ring { return lhs.ring < rhs.ring }
            return lhs.angle < rhs.angle
        }

        return coords.enumerated().map { index, coord in
            // 已有模块放入最内层核心位置，其余槽位全部预留为空图标，方便以后持续扩充
            if coord.q == 0 && coord.r == 0 {
                return WatchAppSlot(
                    id: index,
                    axialQ: coord.q,
                    axialR: coord.r,
                    title: "轨迹",
                    systemImage: "map.fill",
                    gradientColors: [
                        Color(red: 0.14, green: 0.68, blue: 0.96),
                        Color(red: 0.18, green: 0.36, blue: 0.95)
                    ],
                    action: .openTab(.track)
                )
            } else if coord.q == 1 && coord.r == -1 {
                return WatchAppSlot(
                    id: index,
                    axialQ: coord.q,
                    axialR: coord.r,
                    title: "蓝牙",
                    systemImage: "dot.radiowaves.left.and.right",
                    gradientColors: [
                        Color(red: 0.36, green: 0.45, blue: 1.00),
                        Color(red: 0.52, green: 0.28, blue: 0.96)
                    ],
                    action: .openTab(.bluetooth)
                )
            } else {
                return WatchAppSlot(
                    id: index,
                    axialQ: coord.q,
                    axialR: coord.r,
                    title: nil,
                    systemImage: nil,
                    gradientColors: nil,
                    action: .emptyPlaceholder
                )
            }
        }
    }
}

/// 单个槽位经球面透镜计算后的绘制参数
private struct SlotLayoutMetrics {
    let displayX: CGFloat
    let displayY: CGFloat
    let baseScale: Double
    let finalScale: CGFloat
    let edgeFade: Double
    let isFocused: Bool
}

/// 首页 Apple Watch 蜂窝圆形应用表盘：
/// - 37 个圆形图标围成六边形同心大圆（当前保留「轨迹」「蓝牙」，其余用精致空图标占位）
/// - 手指自由拖动，被拖入中心焦点的图标实时按球面鱼眼曲线放大，边缘图标自然聚拢缩小
/// - 松手带克制惯性并磁吸居中对齐，焦点切换配细腻触感反馈
struct WatchLauncherView: View {
    let onOpenTab: (AppTab) -> Void
    let onEmptySlotTap: (WatchAppSlot) -> Void

    private let slots: [WatchAppSlot] = WatchLauncherCatalog.makeSlots(rings: 3)

    // 六边形基础中心距与单图标基准尺寸
    private let hexSpacing: CGFloat = 74
    private let iconBaseSize: CGFloat = 54

    // 拖动状态
    @State private var settledOffset: CGSize = .zero
    @State private var dragTranslation: CGSize = .zero
    @State private var isDragging: Bool = false
    @State private var focusedSlotID: Int = 0
    @State private var pulseSlotID: Int? = nil

    private var currentOffset: CGSize {
        let rawX = settledOffset.width + dragTranslation.width
        let rawY = settledOffset.height + dragTranslation.height
        return applyBoundaryRubberBand(CGSize(width: rawX, height: rawY))
    }

    private var focusedSlot: WatchAppSlot {
        slots.first(where: { $0.id == focusedSlotID }) ?? slots[0]
    }

    private var isCenteredAtOrigin: Bool {
        hypot(Double(settledOffset.width), Double(settledOffset.height)) < 2.0
    }

    var body: some View {
        VStack(spacing: 14) {
            GeometryReader { geo in
                let dialDiameter = min(geo.size.width - 16, geo.size.height)
                let dialRadius = max(120, dialDiameter / 2.0)
                let center = CGPoint(x: geo.size.width / 2.0, y: geo.size.height / 2.0)

                ZStack {
                    // 极克制的暗夜表盘玻璃底晕与细腻圆环边界
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    Color(red: 0.12, green: 0.15, blue: 0.24).opacity(0.32),
                                    Color(red: 0.05, green: 0.06, blue: 0.09).opacity(0.24),
                                    Color.clear
                                ],
                                center: .center,
                                startRadius: 8,
                                endRadius: dialRadius
                            )
                        )
                        .frame(width: dialRadius * 2, height: dialRadius * 2)
                        .overlay {
                            Circle()
                                .stroke(
                                    LinearGradient(
                                        colors: [
                                            Color.white.opacity(0.14),
                                            Color.white.opacity(0.04),
                                            Color.white.opacity(0.08)
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    lineWidth: 0.8
                                )
                        }

                    // 中心微弱瞄准光圈，提示焦点放大区
                    Circle()
                        .stroke(BLEPalette.accentBlue.opacity(isDragging ? 0.26 : 0.12), lineWidth: 1.0)
                        .frame(width: iconBaseSize * 1.38, height: iconBaseSize * 1.38)
                        .animation(.easeOut(duration: 0.2), value: isDragging)

                    // 渲染全部 37 个表盘图标，按球面鱼眼曲线实时计算位置、缩放与透明度
                    ForEach(slots) { slot in
                        let metrics = layoutMetrics(for: slot, offset: currentOffset, dialRadius: dialRadius)

                        WatchAppIconCell(
                            slot: slot,
                            baseSize: iconBaseSize,
                            isFocused: metrics.isFocused
                        )
                        .scaleEffect(metrics.finalScale)
                        .opacity(metrics.edgeFade)
                        .position(x: center.x + metrics.displayX, y: center.y + metrics.displayY)
                        .zIndex(metrics.isFocused ? 100.0 : metrics.baseScale)
                        .onTapGesture {
                            handleTap(on: slot)
                        }
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .contentShape(Rectangle())
                .mask {
                    // 圆形柔边蒙版，图标滑出表盘边缘时优雅羽化
                    RadialGradient(
                        stops: [
                            .init(color: .white, location: 0.0),
                            .init(color: .white, location: 0.86),
                            .init(color: .clear, location: 1.0)
                        ],
                        center: .center,
                        startRadius: 0,
                        endRadius: dialRadius * 1.02
                    )
                    .frame(width: dialRadius * 2.04, height: dialRadius * 2.04)
                    .position(center)
                }
                .gesture(
                    DragGesture(minimumDistance: 6)
                        .onChanged { value in
                            if !isDragging {
                                isDragging = true
                            }
                            dragTranslation = value.translation
                            updateFocusedSlot(for: currentOffset, haptic: true)
                        }
                        .onEnded { value in
                            isDragging = false
                            // 结合原生预测终点做克制惯性，并磁吸到最近的图标中心
                            let predictedDeltaX = value.predictedEndTranslation.width - value.translation.width
                            let predictedDeltaY = value.predictedEndTranslation.height - value.translation.height
                            let inertiaX = value.translation.width + predictedDeltaX * 0.32
                            let inertiaY = value.translation.height + predictedDeltaY * 0.32

                            let targetRaw = clampToPanBoundary(
                                CGSize(
                                    width: settledOffset.width + inertiaX,
                                    height: settledOffset.height + inertiaY
                                )
                            )
                            let nearest = nearestSlot(to: targetRaw)
                            let snapped = snapOffset(for: nearest)

                            if nearest.id != focusedSlotID {
                                focusedSlotID = nearest.id
                                UISelectionFeedbackGenerator().selectionChanged()
                            }

                            withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) {
                                settledOffset = snapped
                                dragTranslation = .zero
                            }
                        }
                )
            }

            // 表盘下方当前放大聚焦项标签 + 一键归中按钮
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(focusedSlot.isEmpty ? Color.white.opacity(0.32) : BLEPalette.accentBlue)
                        .frame(width: 6, height: 6)
                    Text(focusedSlot.displayTitle)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(focusedSlot.isEmpty ? Color.white.opacity(0.72) : .white)
                        .contentTransition(.numericText())
                }
                .padding(.horizontal, 13)
                .frame(height: 30)
                .background(Color.white.opacity(0.07))
                .clipShape(Capsule())
                .overlay {
                    Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.6)
                }
                .animation(.easeOut(duration: 0.18), value: focusedSlotID)

                if !isCenteredAtOrigin {
                    Button {
                        recenterToOrigin()
                    } label: {
                        Image(systemName: "scope")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.78))
                            .frame(width: 30, height: 30)
                            .background(Color.white.opacity(0.07))
                            .clipShape(Circle())
                            .overlay {
                                Circle().stroke(Color.white.opacity(0.12), lineWidth: 0.6)
                            }
                    }
                    .buttonStyle(.plain)
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
                }
            }
            .animation(.spring(response: 0.28, dampingFraction: 0.82), value: isCenteredAtOrigin)
        }
    }

    // MARK: - 几何坐标与磁吸计算
    private func layoutMetrics(for slot: WatchAppSlot, offset: CGSize, dialRadius: CGFloat) -> SlotLayoutMetrics {
        let lensRadius = max(150.0, Double(dialRadius) * 1.16)
        let base = basePosition(for: slot)
        let rawX = Double(base.x + offset.width)
        let rawY = Double(base.y + offset.height)
        let dist = hypot(rawX, rawY)
        let u = dist / lensRadius

        // 球面压缩位移：中心 1:1 跟随，靠近边缘平滑聚拢，避免出现大黑缝
        let compressedDist: Double = dist > 0.001
            ? lensRadius * tanh(u * 0.92) / 0.92
            : 0.0
        let ratio = dist > 0.001 ? (compressedDist / dist) : 0.0
        let displayX = CGFloat(rawX * ratio)
        let displayY = CGFloat(rawY * ratio)

        // 高斯焦点放大曲线：中心约 1.24x，边缘柔和缩小到约 0.36x
        let focusFactor = exp(-pow(u * 1.32, 2.0))
        let baseScale = 0.34 + 0.90 * focusFactor
        let isFocused = (slot.id == focusedSlotID)
        let pulseBoost: Double = (pulseSlotID == slot.id) ? 0.08 : 0.0
        let finalScale = CGFloat(baseScale + pulseBoost)

        // 靠近圆形表盘最外沿柔和淡出
        let radialRatio = compressedDist / Double(max(dialRadius, 1))
        let edgeFade = max(0.0, min(1.0, 1.0 - max(0.0, radialRatio - 0.78) / 0.26))

        return SlotLayoutMetrics(
            displayX: displayX,
            displayY: displayY,
            baseScale: baseScale,
            finalScale: finalScale,
            edgeFade: edgeFade,
            isFocused: isFocused
        )
    }

    private func basePosition(for slot: WatchAppSlot) -> CGPoint {
        let x = Double(hexSpacing) * (Double(slot.axialQ) + Double(slot.axialR) * 0.5)
        let y = Double(hexSpacing) * (Double(slot.axialR) * sqrt(3.0) / 2.0)
        return CGPoint(x: CGFloat(x), y: CGFloat(y))
    }

    private var maxPanRadius: Double {
        Double(hexSpacing) * 3.05
    }

    private func applyBoundaryRubberBand(_ offset: CGSize) -> CGSize {
        let dist = hypot(Double(offset.width), Double(offset.height))
        guard dist > maxPanRadius, dist > 0.001 else { return offset }
        let excess = dist - maxPanRadius
        let damped = maxPanRadius + excess * 0.28
        let ratio = damped / dist
        return CGSize(
            width: CGFloat(Double(offset.width) * ratio),
            height: CGFloat(Double(offset.height) * ratio)
        )
    }

    private func clampToPanBoundary(_ offset: CGSize) -> CGSize {
        let dist = hypot(Double(offset.width), Double(offset.height))
        guard dist > maxPanRadius, dist > 0.001 else { return offset }
        let ratio = maxPanRadius / dist
        return CGSize(
            width: CGFloat(Double(offset.width) * ratio),
            height: CGFloat(Double(offset.height) * ratio)
        )
    }

    private func snapOffset(for slot: WatchAppSlot) -> CGSize {
        let base = basePosition(for: slot)
        return CGSize(width: -base.x, height: -base.y)
    }

    private func nearestSlot(to offset: CGSize) -> WatchAppSlot {
        var best = slots[0]
        var bestDist = Double.greatestFiniteMagnitude
        for slot in slots {
            let base = basePosition(for: slot)
            let d = hypot(Double(base.x + offset.width), Double(base.y + offset.height))
            if d < bestDist {
                bestDist = d
                best = slot
            }
        }
        return best
    }

    private func updateFocusedSlot(for offset: CGSize, haptic: Bool) {
        let nearest = nearestSlot(to: offset)
        if nearest.id != focusedSlotID {
            focusedSlotID = nearest.id
            if haptic {
                UISelectionFeedbackGenerator().selectionChanged()
            }
        }
    }

    // MARK: - 点击与归中交互
    private func handleTap(on slot: WatchAppSlot) {
        if slot.id != focusedSlotID {
            // 非居中图标：平滑滚到正中心并放大
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            focusedSlotID = slot.id
            withAnimation(.spring(response: 0.38, dampingFraction: 0.80)) {
                settledOffset = snapOffset(for: slot)
                dragTranslation = .zero
            }
            return
        }

        // 已居中图标：执行绑定动作或空槽位微弹反馈
        switch slot.action {
        case .openTab(let tab):
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            triggerPulse(for: slot.id)
            onOpenTab(tab)
        case .emptyPlaceholder:
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            triggerPulse(for: slot.id)
            onEmptySlotTap(slot)
        }
    }

    private func triggerPulse(for id: Int) {
        withAnimation(.spring(response: 0.18, dampingFraction: 0.65)) {
            pulseSlotID = id
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.72)) {
                if pulseSlotID == id {
                    pulseSlotID = nil
                }
            }
        }
    }

    private func recenterToOrigin() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        focusedSlotID = slots[0].id
        withAnimation(.spring(response: 0.42, dampingFraction: 0.80)) {
            settledOffset = .zero
            dragTranslation = .zero
        }
    }
}

/// 单个表盘圆形图标（区分已入驻应用图标与暗夜磨砂空槽位）
private struct WatchAppIconCell: View {
    let slot: WatchAppSlot
    let baseSize: CGFloat
    let isFocused: Bool

    var body: some View {
        ZStack {
            if let colors = slot.gradientColors, let iconName = slot.systemImage {
                // 已入驻应用图标
                Circle()
                    .fill(
                        LinearGradient(
                            colors: colors,
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay {
                        Circle()
                            .stroke(
                                Color.white.opacity(isFocused ? 0.50 : 0.20),
                                lineWidth: isFocused ? 1.4 : 0.8
                            )
                    }
                    .shadow(
                        color: (colors.first ?? BLEPalette.accentBlue).opacity(isFocused ? 0.50 : 0.20),
                        radius: isFocused ? 12 : 5,
                        x: 0,
                        y: 3
                    )

                Image(systemName: iconName)
                    .font(.system(size: baseSize * 0.42, weight: .semibold))
                    .foregroundStyle(.white)
            } else {
                // 预留空图标槽位（暗夜玻璃圆 + 细描边 + 克制加号占位）
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(white: isFocused ? 0.20 : 0.13),
                                Color(white: isFocused ? 0.11 : 0.07)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay {
                        Circle()
                            .strokeBorder(
                                isFocused
                                    ? BLEPalette.accentBlue.opacity(0.62)
                                    : Color.white.opacity(0.14),
                                style: StrokeStyle(
                                    lineWidth: isFocused ? 1.25 : 0.85,
                                    dash: isFocused ? [] : [3.2, 3.2]
                                )
                            )
                    }
                    .shadow(
                        color: isFocused ? BLEPalette.accentBlue.opacity(0.28) : Color.black.opacity(0.35),
                        radius: isFocused ? 10 : 4,
                        x: 0,
                        y: 2
                    )

                Image(systemName: "plus")
                    .font(.system(size: baseSize * 0.30, weight: .light))
                    .foregroundStyle(Color.white.opacity(isFocused ? 0.62 : 0.22))
            }
        }
        .frame(width: baseSize, height: baseSize)
        .contentShape(Circle())
    }
}
