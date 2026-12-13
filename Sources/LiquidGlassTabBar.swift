import SwiftUI
import UIKit

enum AppTab: Int, CaseIterable, Identifiable {
    case home = 0
    case bluetooth = 1

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .home: return "首页"
        case .bluetooth: return "蓝牙"
        }
    }

    var systemImage: String {
        switch self {
        case .home: return "music.note.house.fill"
        case .bluetooth: return "dot.radiowaves.left.and.right"
        }
    }
}

/// 悬浮液态玻璃底部 Tab 栏（参考 iOS 液态玻璃 + bilalgursen/liquid-glass GlassTabs 透镜滑动）
/// 支持点击切换，也支持按住左右拖动，透镜滑块会随手势弹性膨胀并折射高光。
struct LiquidGlassTabBar: View {
    @Binding var selectedTab: AppTab
    var forceDarkAppearance: Bool

    @Environment(\.colorScheme) private var systemScheme
    @State private var dragProgress: CGFloat? = nil
    @State private var isDragging = false
    @State private var lastHapticTab: AppTab? = nil

    private let barHeight: CGFloat = 62
    private let barInset: CGFloat = 5

    private var isDark: Bool {
        forceDarkAppearance || systemScheme == .dark
    }

    private var activeAccent: Color {
        selectedTab == .bluetooth
            ? Color(red: 0.30, green: 0.51, blue: 0.99)
            : Color(red: 0.90, green: 0.16, blue: 0.24)
    }

    /// 0.0 = 首页，1.0 = 蓝牙（拖动中实时连续插值，松手弹簧吸附）
    private var lensProgress: CGFloat {
        dragProgress ?? CGFloat(selectedTab.rawValue)
    }

    var body: some View {
        GeometryReader { geo in
            let totalWidth = geo.size.width
            let innerWidth = max(totalWidth - barInset * 2, 1)
            let slotWidth = innerWidth / CGFloat(AppTab.allCases.count)
            let lensWidth = slotWidth
            let lensHeight = barHeight - barInset * 2

            // 允许轻微越界橡皮筋阻尼（-0.06 ... 1.06）
            let clamped = min(max(lensProgress, -0.06), 1.06)
            let lensCenterX = barInset + slotWidth * (0.5 + clamped)

            let baseMaterial: Material = isDark ? .ultraThinMaterial : .thinMaterial

            ZStack {
                // 1. 悬浮液态玻璃胶囊底座
                Capsule(style: .continuous)
                    .fill(baseMaterial)
                    .overlay {
                        Capsule(style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: isDark
                                        ? [Color.white.opacity(0.11), Color.white.opacity(0.04)]
                                        : [Color.white.opacity(0.55), Color.white.opacity(0.26)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                    }
                    .overlay {
                        // 外层菲涅尔高光边框
                        Capsule(style: .continuous)
                            .stroke(
                                LinearGradient(
                                    colors: isDark
                                        ? [Color.white.opacity(0.32), Color.white.opacity(0.07), Color.white.opacity(0.20)]
                                        : [Color.white.opacity(0.90), Color.white.opacity(0.32), Color.white.opacity(0.68)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.0
                            )
                    }
                    .shadow(
                        color: Color.black.opacity(isDark ? 0.55 : 0.16),
                        radius: 22,
                        x: 0,
                        y: 10
                    )

                // 2. 行走液态玻璃透镜滑块（拖动/切换时像水珠透镜一样膨胀并折射高光）
                ZStack {
                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: isDark
                                    ? [
                                        Color.white.opacity(isDragging ? 0.26 : 0.18),
                                        Color.white.opacity(isDragging ? 0.12 : 0.08)
                                    ]
                                    : [
                                        Color.white.opacity(isDragging ? 0.92 : 0.80),
                                        Color.white.opacity(isDragging ? 0.56 : 0.48)
                                    ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        // 透镜内部微妙色散光晕
                        .overlay {
                            Capsule(style: .continuous)
                                .fill(
                                    RadialGradient(
                                        colors: [
                                            activeAccent.opacity(isDragging ? 0.24 : 0.13),
                                            Color.clear
                                        ],
                                        center: .center,
                                        startRadius: 2,
                                        endRadius: lensWidth * 0.6
                                    )
                                )
                        }
                        // 顶部弧面高光反光条
                        .overlay(alignment: .top) {
                            Capsule(style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [Color.white.opacity(isDark ? 0.35 : 0.85), Color.clear],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .frame(height: lensHeight * 0.42)
                                .padding(.horizontal, 6)
                                .padding(.top, 2)
                        }
                        // 透镜菲涅尔镜面亮边
                        .overlay {
                            Capsule(style: .continuous)
                                .stroke(
                                    LinearGradient(
                                        colors: [
                                            Color.white.opacity(isDark ? 0.55 : 0.95),
                                            Color.white.opacity(isDark ? 0.12 : 0.35),
                                            activeAccent.opacity(isDragging ? 0.55 : 0.25)
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    lineWidth: isDragging ? 1.4 : 1.0
                                )
                        }
                }
                .frame(width: lensWidth, height: lensHeight)
                .scaleEffect(x: isDragging ? 1.06 : 1.0, y: isDragging ? 1.12 : 1.0)
                .shadow(
                    color: activeAccent.opacity(isDragging ? 0.28 : 0.12),
                    radius: isDragging ? 12 : 6,
                    x: 0,
                    y: 3
                )
                .position(x: lensCenterX, y: barHeight / 2)

                // 3. Tab 图标与标题层
                HStack(spacing: 0) {
                    ForEach(AppTab.allCases) { tab in
                        let distance = abs(lensProgress - CGFloat(tab.rawValue))
                        let highlight = max(0, 1 - distance)

                        VStack(spacing: 3) {
                            Image(systemName: tab.systemImage)
                                .font(.system(size: 18, weight: highlight > 0.5 ? .semibold : .medium))
                                .scaleEffect(1.0 + highlight * 0.08 + (isDragging && highlight > 0.5 ? 0.06 : 0))

                            Text(tab.title)
                                .font(.system(size: 11, weight: highlight > 0.5 ? .semibold : .medium))
                        }
                        .foregroundStyle(
                            highlight > 0.5
                                ? activeAccent
                                : (isDark ? Color.white.opacity(0.62) : Color.black.opacity(0.54))
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                    }
                }
                .padding(.horizontal, barInset)
            }
            .contentShape(Capsule(style: .continuous))
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let raw = (value.location.x - barInset - slotWidth / 2) / max(slotWidth, 1)
                        // 超出首尾时橡皮筋柔和阻尼
                        let elastic: CGFloat
                        if raw < 0 {
                            elastic = raw * 0.22
                        } else if raw > 1 {
                            elastic = 1 + (raw - 1) * 0.22
                        } else {
                            elastic = raw
                        }

                        if !isDragging {
                            withAnimation(.spring(response: 0.24, dampingFraction: 0.72)) {
                                isDragging = true
                            }
                        }

                        withAnimation(.interactiveSpring(response: 0.22, dampingFraction: 0.78)) {
                            dragProgress = elastic
                        }

                        let candidate: AppTab = elastic >= 0.5 ? .bluetooth : .home
                        if lastHapticTab != candidate {
                            lastHapticTab = candidate
                            UISelectionFeedbackGenerator().selectionChanged()
                        }
                    }
                    .onEnded { value in
                        let raw = (value.location.x - barInset - slotWidth / 2) / max(slotWidth, 1)
                        let target: AppTab = raw >= 0.5 ? .bluetooth : .home
                        let changed = target != selectedTab

                        if changed {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        }

                        withAnimation(.spring(response: 0.34, dampingFraction: 0.70)) {
                            selectedTab = target
                            dragProgress = nil
                            isDragging = false
                        }
                        lastHapticTab = nil
                    }
            )
        }
        .frame(height: barHeight)
        .frame(maxWidth: 260)
    }
}
