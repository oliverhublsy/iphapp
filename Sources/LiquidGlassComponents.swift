import SwiftUI
import UIKit

/// 逐帧插值驱动 Metal 液态玻璃着色器的 Animatable 修饰器
struct LiquidGlassSceneModifier: ViewModifier, Animatable {
    var pillCenter: CGPoint
    var pillHalfSize: CGSize
    var dropCenter: CGPoint
    var dropRadius: CGFloat
    var meltK: CGFloat
    var touchPos: CGPoint
    var pressAmount: CGFloat
    var cornerRadius: CGFloat
    var tintColor: Color

    var animatableData: AnimatablePair<
        AnimatablePair<CGPoint.AnimatableData, CGSize.AnimatableData>,
        AnimatablePair<
            AnimatablePair<CGPoint.AnimatableData, CGFloat>,
            AnimatablePair<CGFloat, CGFloat>
        >
    > {
        get {
            AnimatablePair(
                AnimatablePair(pillCenter.animatableData, pillHalfSize.animatableData),
                AnimatablePair(
                    AnimatablePair(dropCenter.animatableData, dropRadius),
                    AnimatablePair(meltK, pressAmount)
                )
            )
        }
        set {
            pillCenter.animatableData = newValue.first.first
            pillHalfSize.animatableData = newValue.first.second
            dropCenter.animatableData = newValue.second.first.first
            dropRadius = newValue.second.first.second
            meltK = newValue.second.second.first
            pressAmount = newValue.second.second.second
        }
    }

    func body(content: Content) -> some View {
        content.layerEffect(
            ShaderLibrary.liquidGlassScene(
                .float4(
                    Float(pillCenter.x),
                    Float(pillCenter.y),
                    Float(pillHalfSize.width),
                    Float(pillHalfSize.height)
                ),
                .float4(
                    Float(dropCenter.x),
                    Float(dropCenter.y),
                    Float(dropRadius),
                    Float(meltK)
                ),
                .float4(
                    Float(touchPos.x),
                    Float(touchPos.y),
                    Float(pressAmount),
                    Float(cornerRadius)
                ),
                .color(tintColor)
            ),
            maxSampleOffset: CGSize(width: 48, height: 48)
        )
    }
}

/// 柔和流动的光学背景：让液态玻璃的斜边折射、色散和通透感清晰可见
struct LiquidBackdropView: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate * 0.28

            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                let isDark = colorScheme == .dark

                ZStack {
                    // 基底柔和色调
                    LinearGradient(
                        colors: isDark
                            ? [
                                Color(red: 0.06, green: 0.07, blue: 0.11),
                                Color(red: 0.09, green: 0.08, blue: 0.14),
                                Color(red: 0.05, green: 0.06, blue: 0.09)
                            ]
                            : [
                                Color(red: 0.95, green: 0.96, blue: 0.99),
                                Color(red: 0.97, green: 0.94, blue: 0.96),
                                Color(red: 0.93, green: 0.95, blue: 0.98)
                            ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )

                    // 顶部主光学色斑（恰好穿过第一行液态玻璃按钮背后，折射与色散最明显）
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    Color(red: 0.98, green: 0.29, blue: 0.36).opacity(isDark ? 0.55 : 0.42),
                                    Color(red: 0.98, green: 0.29, blue: 0.36).opacity(0.0)
                                ],
                                center: .center,
                                startRadius: 10,
                                endRadius: w * 0.52
                            )
                        )
                        .frame(width: w * 0.96, height: w * 0.96)
                        .position(
                            x: w * (0.28 + 0.16 * sin(t)),
                            y: h * 0.14 + 22 * cos(t * 0.8)
                        )

                    // 右上侧清透天青/冰蓝光斑（形成冷暖对比，折射边缘呈现细腻彩虹层次）
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    Color(red: 0.22, green: 0.62, blue: 0.99).opacity(isDark ? 0.52 : 0.38),
                                    Color(red: 0.22, green: 0.62, blue: 0.99).opacity(0.0)
                                ],
                                center: .center,
                                startRadius: 10,
                                endRadius: w * 0.48
                            )
                        )
                        .frame(width: w * 0.88, height: w * 0.88)
                        .position(
                            x: w * (0.78 + 0.12 * cos(t * 0.9)),
                            y: h * 0.18 + 26 * sin(t * 0.7)
                        )

                    // 中部柔紫光带
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    Color(red: 0.68, green: 0.44, blue: 0.96).opacity(isDark ? 0.34 : 0.24),
                                    Color(red: 0.68, green: 0.44, blue: 0.96).opacity(0.0)
                                ],
                                center: .center,
                                startRadius: 10,
                                endRadius: w * 0.55
                            )
                        )
                        .frame(width: w * 1.05, height: w * 1.05)
                        .position(
                            x: w * (0.52 + 0.18 * sin(t * 0.6 + 1.4)),
                            y: h * 0.48 + 30 * cos(t * 0.5)
                        )

                    // 极浅的光学丝线弧线，经过玻璃斜边时会被清晰折弯，强化“真透镜”质感
                    Canvas { context, size in
                        let lineColor = isDark
                            ? Color.white.opacity(0.09)
                            : Color(red: 0.16, green: 0.22, blue: 0.38).opacity(0.075)
                        for idx in 0..<5 {
                            let fi = Double(idx)
                            var path = Path()
                            let baseY = size.height * (0.06 + fi * 0.055)
                            path.move(to: CGPoint(x: -20, y: baseY))
                            let cp1 = CGPoint(
                                x: size.width * 0.35,
                                y: baseY + sin(t * 1.1 + fi) * 32
                            )
                            let cp2 = CGPoint(
                                x: size.width * 0.68,
                                y: baseY + cos(t * 0.9 + fi * 1.3) * 34
                            )
                            path.addCurve(
                                to: CGPoint(x: size.width + 20, y: baseY - 12),
                                control1: cp1,
                                control2: cp2
                            )
                            context.stroke(path, with: .color(lineColor), lineWidth: 1.4)
                        }
                    }
                }
            }
        }
    }
}

/// 一笔画出的对勾形状（用于完成反馈）
struct LiquidCheckmarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.14, y: rect.midY + rect.height * 0.06))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.42, y: rect.maxY - rect.height * 0.16))
        path.addLine(to: CGPoint(x: rect.maxX - rect.width * 0.12, y: rect.minY + rect.height * 0.16))
        return path
    }
}
