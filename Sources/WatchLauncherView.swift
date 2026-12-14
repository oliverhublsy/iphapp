import Foundation
import SwiftUI
import UIKit

/// 表盘槽位触发动作（后续每新增一个子应用，只需在这里加一个 case 并填入槽位即可）
enum WatchSlotAction {
    case openTab(AppTab)
    case emptyPlaceholder
}

/// 单个 Apple Watch 蜂窝槽位定义
struct WatchAppSlot: Identifiable {
    let id: Int
    let axialQ: Int
    let axialR: Int
    let title: String?
    let systemImage: String?
    let topColor: UIColor
    let bottomColor: UIColor
    let action: WatchSlotAction
}

/// 生成 Apple Watch 风格的六边形蜂窝图标群（中心 1 + 1 圈 6 + 2 圈 12 + 3 圈 18 = 37 个）
private enum WatchLauncherCatalog {
    /// 苹果 watchOS 风格的高饱和度缤纷双色渐变色板（待添加槽位用纯色渐变圆球填充，相邻不撞色）
    private static let palette: [(UIColor, UIColor)] = [
        // 珊瑚红
        (UIColor(red: 1.00, green: 0.38, blue: 0.36, alpha: 1), UIColor(red: 0.92, green: 0.16, blue: 0.25, alpha: 1)),
        // 苹果绿
        (UIColor(red: 0.32, green: 0.92, blue: 0.48, alpha: 1), UIColor(red: 0.12, green: 0.72, blue: 0.34, alpha: 1)),
        // 落日橙
        (UIColor(red: 1.00, green: 0.66, blue: 0.20, alpha: 1), UIColor(red: 0.96, green: 0.40, blue: 0.12, alpha: 1)),
        // 晴空蓝
        (UIColor(red: 0.28, green: 0.78, blue: 1.00, alpha: 1), UIColor(red: 0.08, green: 0.48, blue: 0.98, alpha: 1)),
        // 薰衣草紫
        (UIColor(red: 0.74, green: 0.48, blue: 1.00, alpha: 1), UIColor(red: 0.48, green: 0.24, blue: 0.94, alpha: 1)),
        // 柠檬金
        (UIColor(red: 1.00, green: 0.88, blue: 0.28, alpha: 1), UIColor(red: 0.96, green: 0.66, blue: 0.08, alpha: 1)),
        // 玫瑰粉
        (UIColor(red: 1.00, green: 0.40, blue: 0.68, alpha: 1), UIColor(red: 0.88, green: 0.16, blue: 0.48, alpha: 1)),
        // 薄荷青
        (UIColor(red: 0.26, green: 0.92, blue: 0.84, alpha: 1), UIColor(red: 0.06, green: 0.68, blue: 0.68, alpha: 1)),
        // 电光靛蓝
        (UIColor(red: 0.40, green: 0.48, blue: 1.00, alpha: 1), UIColor(red: 0.24, green: 0.26, blue: 0.90, alpha: 1)),
        // 翡翠青绿
        (UIColor(red: 0.46, green: 0.92, blue: 0.32, alpha: 1), UIColor(red: 0.22, green: 0.74, blue: 0.20, alpha: 1)),
        // 蜜桃橘粉
        (UIColor(red: 1.00, green: 0.54, blue: 0.46, alpha: 1), UIColor(red: 0.94, green: 0.30, blue: 0.36, alpha: 1)),
        // 冰川青蓝
        (UIColor(red: 0.34, green: 0.86, blue: 0.98, alpha: 1), UIColor(red: 0.12, green: 0.60, blue: 0.86, alpha: 1)),
        // 洋红紫
        (UIColor(red: 0.92, green: 0.38, blue: 0.92, alpha: 1), UIColor(red: 0.68, green: 0.18, blue: 0.78, alpha: 1)),
        // 暖阳琥珀
        (UIColor(red: 1.00, green: 0.76, blue: 0.26, alpha: 1), UIColor(red: 0.94, green: 0.48, blue: 0.10, alpha: 1))
    ]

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

        coords.sort { lhs, rhs in
            if lhs.ring != rhs.ring { return lhs.ring < rhs.ring }
            return lhs.angle < rhs.angle
        }

        return coords.enumerated().map { index, coord in
            if coord.q == 0 && coord.r == 0 {
                // 中心：蓝牙
                return WatchAppSlot(
                    id: index,
                    axialQ: coord.q,
                    axialR: coord.r,
                    title: "蓝牙",
                    systemImage: "dot.radiowaves.left.and.right",
                    topColor: UIColor(red: 0.34, green: 0.56, blue: 1.00, alpha: 1),
                    bottomColor: UIColor(red: 0.16, green: 0.32, blue: 0.96, alpha: 1),
                    action: .openTab(.bluetooth)
                )
            } else if coord.q == 1 && coord.r == -1 {
                // 内圈右上：轨迹
                return WatchAppSlot(
                    id: index,
                    axialQ: coord.q,
                    axialR: coord.r,
                    title: "轨迹",
                    systemImage: "map.fill",
                    topColor: UIColor(red: 0.28, green: 0.90, blue: 0.56, alpha: 1),
                    bottomColor: UIColor(red: 0.08, green: 0.68, blue: 0.38, alpha: 1),
                    action: .openTab(.track)
                )
            } else {
                // 待添加槽位：用六边形哈希分配缤纷渐变实心色，相邻图标绝不撞色，无加号占位符
                let hash = ((coord.q * 5 + coord.r * 9 + 100) % palette.count + palette.count) % palette.count
                let pair = palette[hash]
                return WatchAppSlot(
                    id: index,
                    axialQ: coord.q,
                    axialR: coord.r,
                    title: nil,
                    systemImage: nil,
                    topColor: pair.0,
                    bottomColor: pair.1,
                    action: .emptyPlaceholder
                )
            }
        }
    }
}

/// 首页 Apple Watch 原生级 120Hz 蜂窝桌面容器（SwiftUI 桥接）
struct WatchLauncherView: UIViewRepresentable {
    let onOpenTab: (AppTab) -> Void

    func makeUIView(context: Context) -> HoneycombScrollStageView {
        let view = HoneycombScrollStageView(slots: WatchLauncherCatalog.makeSlots(rings: 3))
        view.onOpenTab = onOpenTab
        return view
    }

    func updateUIView(_ uiView: HoneycombScrollStageView, context: Context) {
        uiView.onOpenTab = onOpenTab
    }
}

/// 单个圆形图标视图（纯色渐变圆球 / 带 SF Symbol 图标，原生 CoreAnimation 渲染）
private final class HoneycombIconView: UIView {
    let slot: WatchAppSlot
    let basePosition: CGPoint
    var currentScale: CGFloat = 1.0

    private let gradientLayer = CAGradientLayer()
    private let sheenLayer = CAGradientLayer()
    private let symbolView = UIImageView()

    init(slot: WatchAppSlot, basePosition: CGPoint, diameter: CGFloat) {
        self.slot = slot
        self.basePosition = basePosition
        super.init(frame: CGRect(x: 0, y: 0, width: diameter, height: diameter))

        isUserInteractionEnabled = false
        backgroundColor = .clear
        layer.cornerRadius = diameter / 2.0
        layer.masksToBounds = true

        // 主渐变色底
        gradientLayer.colors = [slot.topColor.cgColor, slot.bottomColor.cgColor]
        gradientLayer.startPoint = CGPoint(x: 0.2, y: 0.0)
        gradientLayer.endPoint = CGPoint(x: 0.85, y: 1.0)
        gradientLayer.frame = bounds
        layer.addSublayer(gradientLayer)

        // 极柔和顶部玻璃高光，赋予圆球苹果原生润泽质感
        sheenLayer.colors = [
            UIColor.white.withAlphaComponent(0.24).cgColor,
            UIColor.white.withAlphaComponent(0.0).cgColor
        ]
        sheenLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        sheenLayer.endPoint = CGPoint(x: 0.5, y: 0.55)
        sheenLayer.frame = bounds
        layer.addSublayer(sheenLayer)

        layer.borderWidth = 0.5
        layer.borderColor = UIColor.white.withAlphaComponent(0.14).cgColor

        // 已接入功能的应用显示清晰白色图标；待添加槽位保持纯粹彩色圆球，无加号
        if let iconName = slot.systemImage {
            let config = UIImage.SymbolConfiguration(pointSize: diameter * 0.42, weight: .semibold)
            symbolView.image = UIImage(systemName: iconName, withConfiguration: config)
            symbolView.tintColor = .white
            symbolView.contentMode = .center
            symbolView.frame = bounds
            addSubview(symbolView)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// 120Hz 原生 UIScrollView 物理驱动的 Apple Watch 蜂窝桌面视图：
/// - 完整复用 iOS 原生 2D 惯性滑行、即时打断接住、边界橡皮筋回弹
/// - 每一帧在 scrollViewDidScroll 内用解析积分球面公式 (sech² + tanh) 同步变换 37 个图标
/// - 停稳时在 scrollViewWillEndDragging 自动磁吸到最近图标圆心，中心图标饱满放大，四周紧密聚拢缩小
final class HoneycombScrollStageView: UIView, UIScrollViewDelegate {
    var onOpenTab: ((AppTab) -> Void)?

    private let slots: [WatchAppSlot]
    private let hexSpacing: CGFloat = 74.0
    private let iconDiameter: CGFloat = 66.0
    private let scrollExtent: CGFloat = 232.0

    private let scrollView = UIScrollView()
    private let stageView = UIView()
    private var iconViews: [HoneycombIconView] = []

    private let selectionFeedback = UISelectionFeedbackGenerator()
    private let impactFeedback = UIImpactFeedbackGenerator(style: .light)
    private let mediumFeedback = UIImpactFeedbackGenerator(style: .medium)

    private var lastLayoutSize: CGSize = .zero
    private var hasInitializedOffset = false
    private var currentLogicalOffset: CGPoint = .zero
    private var focusedSlotID: Int = 0

    init(slots: [WatchAppSlot]) {
        self.slots = slots
        super.init(frame: .zero)

        backgroundColor = .clear
        clipsToBounds = true

        // 底层 UIScrollView 负责全部 2D 自由拖拽、原生惯性与边界弹性
        scrollView.delegate = self
        scrollView.backgroundColor = .clear
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.bounces = true
        scrollView.alwaysBounceHorizontal = true
        scrollView.alwaysBounceVertical = true
        scrollView.decelerationRate = .normal
        scrollView.contentInsetAdjustmentBehavior = .never
        addSubview(scrollView)

        // 上层图标舞台透传触控，完全由 UIScrollView 接管手势
        stageView.backgroundColor = .clear
        stageView.isUserInteractionEnabled = false
        stageView.clipsToBounds = true
        addSubview(stageView)

        // 构建全部 37 个蜂窝图标视图
        for slot in slots {
            let baseX = Double(hexSpacing) * (Double(slot.axialQ) + Double(slot.axialR) * 0.5)
            let baseY = Double(hexSpacing) * (Double(slot.axialR) * sqrt(3.0) / 2.0)
            let iconView = HoneycombIconView(
                slot: slot,
                basePosition: CGPoint(x: CGFloat(baseX), y: CGFloat(baseY)),
                diameter: iconDiameter
            )
            stageView.addSubview(iconView)
            iconViews.append(iconView)
        }

        // 点击手势：精准命中当前变形后的圆形图标
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.cancelsTouchesInView = false
        scrollView.addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }

        if bounds.size != lastLayoutSize {
            lastLayoutSize = bounds.size
            scrollView.frame = bounds
            stageView.frame = bounds
            scrollView.contentSize = CGSize(
                width: bounds.width + scrollExtent * 2.0,
                height: bounds.height + scrollExtent * 2.0
            )

            if !hasInitializedOffset {
                hasInitializedOffset = true
                currentLogicalOffset = .zero
                scrollView.setContentOffset(CGPoint(x: scrollExtent, y: scrollExtent), animated: false)
            } else {
                scrollView.setContentOffset(
                    CGPoint(x: scrollExtent + currentLogicalOffset.x, y: scrollExtent + currentLogicalOffset.y),
                    animated: false
                )
            }
            updateIconsLayout(notifyHaptic: false)
        }
    }

    // MARK: - UIScrollViewDelegate（120Hz 逐帧驱动）
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        selectionFeedback.prepare()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard hasInitializedOffset else { return }
        currentLogicalOffset = CGPoint(
            x: scrollView.contentOffset.x - scrollExtent,
            y: scrollView.contentOffset.y - scrollExtent
        )
        let isUserMoving = scrollView.isDragging || scrollView.isDecelerating
        updateIconsLayout(notifyHaptic: isUserMoving)
    }

    func scrollViewWillEndDragging(
        _ scrollView: UIScrollView,
        withVelocity velocity: CGPoint,
        targetContentOffset: UnsafeMutablePointer<CGPoint>
    ) {
        // 将系统惯性自然落点精准磁吸到最近图标圆心，停止过渡完全丝滑无跳变
        let projectedLogical = CGPoint(
            x: targetContentOffset.pointee.x - scrollExtent,
            y: targetContentOffset.pointee.y - scrollExtent
        )
        let nearest = nearestIconView(to: projectedLogical)
        targetContentOffset.pointee = CGPoint(
            x: scrollExtent + nearest.basePosition.x,
            y: scrollExtent + nearest.basePosition.y
        )
    }

    // MARK: - WatchOS 精确解析积分球面变换（sech² 缩放 + tanh 紧致聚拢）
    private func updateIconsLayout(notifyHaptic: Bool) {
        let width = bounds.width
        let height = bounds.height
        guard width > 0, height > 0 else { return }

        let centerX = width / 2.0
        let centerY = height / 2.0
        let lensRadius = Double(min(width, height)) * 0.52
        let maxVisibleRadius = Double(min(width, height)) * 0.50

        let sMax: Double = 1.12
        let sMin: Double = 0.20
        let k: Double = 1.38
        let sSpan = sMax - sMin

        var closestID = focusedSlotID
        var closestDist = Double.greatestFiniteMagnitude

        for iconView in iconViews {
            let dx = Double(iconView.basePosition.x - currentLogicalOffset.x)
            let dy = Double(iconView.basePosition.y - currentLogicalOffset.y)
            let dist = hypot(dx, dy)

            if dist < closestDist {
                closestDist = dist
                closestID = iconView.slot.id
            }

            // 1. 缩放曲线：s(r) = sMin + (sMax - sMin) * sech²(k * r / L)
            let u = (k * dist) / max(lensRadius, 1.0)
            let coshU = cosh(min(u, 10.0))
            let sech2 = 1.0 / (coshU * coshU)
            let scale = sMin + sSpan * sech2

            // 2. 精确解析积分径向位置：R(r) = sMin * r + (sMax - sMin) * (L / k) * tanh(k * r / L)
            // 保证从中心到边缘相邻图标始终紧密贴合、零重叠、零尴尬大黑缝
            let compressedDist: Double
            if dist > 0.001 {
                compressedDist = sMin * dist + sSpan * (lensRadius / k) * tanh(u)
            } else {
                compressedDist = 0.0
            }

            let ratio = dist > 0.001 ? (compressedDist / dist) : 0.0
            let displayX = centerX + CGFloat(dx * ratio)
            let displayY = centerY + CGFloat(dy * ratio)

            // 3. 靠近可视圆周极外沿柔和渐隐，边缘自然融入纯黑背景
            let edgeRatio = compressedDist / max(maxVisibleRadius, 1.0)
            let alpha: Double
            if edgeRatio <= 0.86 {
                alpha = 1.0
            } else {
                alpha = max(0.0, min(1.0, 1.0 - (edgeRatio - 0.86) / 0.24))
            }

            iconView.currentScale = CGFloat(scale)
            iconView.center = CGPoint(x: displayX, y: displayY)
            iconView.transform = CGAffineTransform(scaleX: CGFloat(scale), y: CGFloat(scale))
            iconView.alpha = CGFloat(alpha)
            iconView.layer.zPosition = CGFloat(scale * 100.0)
        }

        if closestID != focusedSlotID {
            focusedSlotID = closestID
            if notifyHaptic {
                selectionFeedback.selectionChanged()
                selectionFeedback.prepare()
            }
        }
    }

    private func nearestIconView(to logicalOffset: CGPoint) -> HoneycombIconView {
        var best = iconViews[0]
        var bestDist = Double.greatestFiniteMagnitude
        for iconView in iconViews {
            let d = hypot(
                Double(iconView.basePosition.x - logicalOffset.x),
                Double(iconView.basePosition.y - logicalOffset.y)
            )
            if d < bestDist {
                bestDist = d
                best = iconView
            }
        }
        return best
    }

    // MARK: - 点击交互
    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        let tapPoint = recognizer.location(in: stageView)

        // 从最上层（放大最大）往下命中被点击的圆形图标
        let sorted = iconViews.sorted { $0.currentScale > $1.currentScale }
        guard let hit = sorted.first(where: { iconView in
            guard iconView.alpha > 0.15 else { return false }
            let hitRadius = max(20.0, (iconDiameter * iconView.currentScale) / 2.0 + 4.0)
            let d = hypot(tapPoint.x - iconView.center.x, tapPoint.y - iconView.center.y)
            return d <= hitRadius
        }) else {
            return
        }

        let centerPoint = CGPoint(x: bounds.width / 2.0, y: bounds.height / 2.0)
        let distFromCenter = hypot(hit.center.x - centerPoint.x, hit.center.y - centerPoint.y)

        if distFromCenter > 22.0 {
            // 点击周围图标：丝滑滚到正中心放大
            impactFeedback.impactOccurred()
            let target = CGPoint(
                x: scrollExtent + hit.basePosition.x,
                y: scrollExtent + hit.basePosition.y
            )
            scrollView.setContentOffset(target, animated: true)
            return
        }

        // 点击已在正中心放大的图标：清脆弹性按压反馈并执行动作
        animateIconBounce(hit)
        switch hit.slot.action {
        case .openTab(let tab):
            mediumFeedback.impactOccurred()
            onOpenTab?(tab)
        case .emptyPlaceholder:
            impactFeedback.impactOccurred()
        }
    }

    private func animateIconBounce(_ iconView: HoneycombIconView) {
        let baseScale = iconView.currentScale
        UIView.animate(
            withDuration: 0.10,
            delay: 0,
            options: [.curveEaseOut, .allowUserInteraction]
        ) {
            iconView.transform = CGAffineTransform(scaleX: baseScale * 0.88, y: baseScale * 0.88)
        } completion: { _ in
            UIView.animate(
                withDuration: 0.32,
                delay: 0,
                usingSpringWithDamping: 0.56,
                initialSpringVelocity: 0.8,
                options: [.allowUserInteraction]
            ) {
                iconView.transform = CGAffineTransform(scaleX: iconView.currentScale, y: iconView.currentScale)
            }
        }
    }
}
