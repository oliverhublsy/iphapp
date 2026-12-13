import SwiftUI

/// 「下班听歌」按键框内部的实时实景天气背景
/// - 下雪：雪花飘落并在框底慢慢堆积蓬松起伏的积雪层（类谷歌积雪效果）
/// - 下雨/雷阵雨：雨丝落下、水面微涟漪，框底慢慢积累流动的雨水液面
/// - 晴天白天/夜晚、多云、雾：对应柔和光影、星点、流动云雾
struct WeatherCardBackground: View {
    let kind: WeatherKind

    @State private var effectStartDate = Date()

    var body: some View {
        ZStack {
            // 1. 天气底色渐变（与纯黑界面协调，保证白色「下班听歌」与浅白温度高对比可读）
            baseGradient

            // 2. 实时物理微缩动效层
            if kind != .unknown {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                    let elapsed = max(0, timeline.date.timeIntervalSince(effectStartDate))

                    Canvas { context, size in
                        switch kind {
                        case .snow:
                            drawSnowScene(in: &context, size: size, elapsed: elapsed)
                        case .rain:
                            drawRainScene(in: &context, size: size, elapsed: elapsed, withLightning: false)
                        case .thunderstorm:
                            drawRainScene(in: &context, size: size, elapsed: elapsed, withLightning: true)
                        case .clearDay:
                            drawClearDayScene(in: &context, size: size, elapsed: elapsed)
                        case .clearNight:
                            drawClearNightScene(in: &context, size: size, elapsed: elapsed)
                        case .cloudy:
                            drawCloudyScene(in: &context, size: size, elapsed: elapsed)
                        case .fog:
                            drawFogScene(in: &context, size: size, elapsed: elapsed)
                        case .unknown:
                            break
                        }
                    }
                }
            }
        }
        .onChange(of: kind) { _, _ in
            // 天气类型变化时重新开始积雪/积水生长过程
            effectStartDate = Date()
        }
    }

    // MARK: - 氛围底色渐变（提升层次与明度对比，稳稳浮在暗黑地图上方不被融没）
    private var baseGradient: some View {
        let colors: [Color]
        switch kind {
        case .clearDay:
            colors = [
                Color(red: 0.14, green: 0.36, blue: 0.64),
                Color(red: 0.22, green: 0.49, blue: 0.78)
            ]
        case .clearNight:
            colors = [
                Color(red: 0.10, green: 0.16, blue: 0.34),
                Color(red: 0.17, green: 0.24, blue: 0.46)
            ]
        case .cloudy:
            colors = [
                Color(red: 0.18, green: 0.23, blue: 0.32),
                Color(red: 0.27, green: 0.33, blue: 0.44)
            ]
        case .fog:
            colors = [
                Color(red: 0.22, green: 0.26, blue: 0.32),
                Color(red: 0.31, green: 0.36, blue: 0.43)
            ]
        case .rain:
            colors = [
                Color(red: 0.11, green: 0.21, blue: 0.35),
                Color(red: 0.16, green: 0.29, blue: 0.46)
            ]
        case .snow:
            colors = [
                Color(red: 0.15, green: 0.24, blue: 0.40),
                Color(red: 0.23, green: 0.34, blue: 0.52)
            ]
        case .thunderstorm:
            colors = [
                Color(red: 0.14, green: 0.13, blue: 0.29),
                Color(red: 0.22, green: 0.20, blue: 0.40)
            ]
        case .unknown:
            colors = [
                Color(red: 0.13, green: 0.15, blue: 0.21),
                Color(red: 0.18, green: 0.20, blue: 0.28)
            ]
        }

        return LinearGradient(
            colors: colors,
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    // MARK: - 下雪：雪花飘落 + 底部逐渐堆高的蓬松积雪（类似谷歌积雪）
    private func drawSnowScene(in context: inout GraphicsContext, size: CGSize, elapsed: TimeInterval) {
        // 积雪高度在 22 秒内从 0 缓慢堆积到卡片高度的 32%
        let buildProgress = CGFloat(min(1.0, elapsed / 22.0))
        let maxSnowHeight = size.height * 0.32 * easeOutCubic(buildProgress)

        // 1. 飘落的雪花（32 枚，分远近大小与速度）
        for i in 0..<32 {
            let seed = Double(i)
            let speed = 14.0 + hash(seed * 1.7) * 18.0
            let phaseY = hash(seed * 3.1) * Double(size.height)
            let rawY = (phaseY + elapsed * speed).truncatingRemainder(dividingBy: Double(size.height + 12)) - 6
            let baseX = hash(seed * 5.3) * Double(size.width)
            let sway = sin(elapsed * (1.2 + hash(seed * 2.3)) + seed) * (6.0 + hash(seed * 4.1) * 8.0)
            let x = CGFloat((baseX + sway).truncatingRemainder(dividingBy: Double(size.width) + 20))
            let y = CGFloat(rawY)
            let radius = CGFloat(1.3 + hash(seed * 7.9) * 2.0)
            let alpha = 0.45 + hash(seed * 6.7) * 0.45

            let rect = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
            context.fill(Path(ellipseIn: rect), with: .color(Color.white.opacity(alpha)))
        }

        // 2. 底部双层柔和起伏的积雪丘
        if maxSnowHeight > 0.5 {
            // 后层淡冷蓝雪丘
            let backSnow = snowDriftPath(
                size: size,
                baseHeight: maxSnowHeight * 1.15,
                waveAmp: 3.5,
                phase: 1.4
            )
            context.fill(
                backSnow,
                with: .linearGradient(
                    Gradient(colors: [
                        Color(red: 0.80, green: 0.89, blue: 0.99).opacity(0.42),
                        Color(red: 0.72, green: 0.83, blue: 0.96).opacity(0.65)
                    ]),
                    startPoint: CGPoint(x: 0, y: size.height - maxSnowHeight * 1.3),
                    endPoint: CGPoint(x: 0, y: size.height)
                )
            )

            // 前层蓬松纯白积雪
            let frontSnow = snowDriftPath(
                size: size,
                baseHeight: maxSnowHeight,
                waveAmp: 4.0,
                phase: 0.2
            )
            context.fill(
                frontSnow,
                with: .linearGradient(
                    Gradient(colors: [
                        Color.white.opacity(0.86),
                        Color(red: 0.88, green: 0.94, blue: 1.0).opacity(0.92)
                    ]),
                    startPoint: CGPoint(x: 0, y: size.height - maxSnowHeight),
                    endPoint: CGPoint(x: 0, y: size.height)
                )
            )
        }
    }

    private func snowDriftPath(size: CGSize, baseHeight: CGFloat, waveAmp: CGFloat, phase: Double) -> Path {
        var path = Path()
        let steps = 28
        let topY = size.height - baseHeight
        path.move(to: CGPoint(x: 0, y: size.height))
        for step in 0...steps {
            let ratio = CGFloat(step) / CGFloat(steps)
            let x = ratio * size.width
            let hill = CGFloat(
                sin(Double(ratio) * .pi * 2.2 + phase) * 0.65 +
                cos(Double(ratio) * .pi * 4.5 + phase * 1.7) * 0.35
            ) * waveAmp
            let y = min(size.height, topY + hill)
            path.addLine(to: CGPoint(x: x, y: y))
        }
        path.addLine(to: CGPoint(x: size.width, y: size.height))
        path.closeSubpath()
        return path
    }

    // MARK: - 下雨 / 雷阵雨：斜雨丝 + 水面涟漪 + 底部缓慢积累流动雨水
    private func drawRainScene(in context: inout GraphicsContext, size: CGSize, elapsed: TimeInterval, withLightning: Bool) {
        // 雷阵雨偶尔柔和闪光（每 ~4.8 秒轻闪一次，不刺眼）
        if withLightning {
            let cycle = elapsed.truncatingRemainder(dividingBy: 4.8)
            if cycle > 4.45 && cycle < 4.62 {
                let flash = sin(((cycle - 4.45) / 0.17) * .pi) * 0.22
                context.fill(
                    Path(CGRect(origin: .zero, size: size)),
                    with: .color(Color(red: 0.78, green: 0.86, blue: 1.0).opacity(flash))
                )
            }
        }

        // 雨水在 20 秒内从 0 缓慢蓄积到卡片高度的 36%
        let fillProgress = CGFloat(min(1.0, elapsed / 20.0))
        let waterHeight = size.height * 0.36 * easeOutCubic(fillProgress)
        let waterTopY = size.height - waterHeight

        // 1. 倾斜雨丝
        let dropCount = withLightning ? 34 : 26
        for i in 0..<dropCount {
            let seed = Double(i)
            let speed = 135.0 + hash(seed * 2.1) * 75.0
            let phase = hash(seed * 4.7) * Double(size.height + 24)
            let y = CGFloat((phase + elapsed * speed).truncatingRemainder(dividingBy: Double(size.height + 24))) - 12
            let xBase = CGFloat(hash(seed * 6.3) * Double(size.width + 24)) - 12
            let length = CGFloat(8.0 + hash(seed * 3.9) * 7.0)
            let slant: CGFloat = -2.6

            // 雨丝落入水面以下就不再绘制，并在水面激起小涟漪
            if y > waterTopY + 2 {
                if waterHeight > 2 && y < waterTopY + 12 {
                    let splashR = CGFloat(2.0 + hash(seed * 9.1) * 3.0)
                    let splashRect = CGRect(x: xBase - splashR, y: waterTopY - 1.2, width: splashR * 2, height: 2.4)
                    context.stroke(
                        Path(ellipseIn: splashRect),
                        with: .color(Color(red: 0.72, green: 0.88, blue: 1.0).opacity(0.45)),
                        lineWidth: 0.9
                    )
                }
                continue
            }

            var line = Path()
            line.move(to: CGPoint(x: xBase, y: y))
            line.addLine(to: CGPoint(x: xBase + slant, y: y + length))
            context.stroke(
                line,
                with: .color(Color(red: 0.68, green: 0.84, blue: 1.0).opacity(0.32 + hash(seed * 8.3) * 0.25)),
                lineWidth: 1.0
            )
        }

        // 2. 底部慢慢积累并带波浪晃动的雨水层
        if waterHeight > 0.5 {
            // 后层慢波浪
            let backWave = waterWavePath(
                size: size,
                waterHeight: waterHeight + 1.5,
                amp: 2.4,
                freq: 2.0,
                speed: -2.2,
                elapsed: elapsed
            )
            context.fill(
                backWave,
                with: .color(Color(red: 0.26, green: 0.55, blue: 0.92).opacity(0.28))
            )

            // 前层主波浪雨水
            let frontWave = waterWavePath(
                size: size,
                waterHeight: waterHeight,
                amp: 2.8,
                freq: 2.6,
                speed: 3.1,
                elapsed: elapsed
            )
            context.fill(
                frontWave,
                with: .linearGradient(
                    Gradient(colors: [
                        Color(red: 0.34, green: 0.68, blue: 1.0).opacity(0.42),
                        Color(red: 0.16, green: 0.42, blue: 0.78).opacity(0.58)
                    ]),
                    startPoint: CGPoint(x: 0, y: waterTopY),
                    endPoint: CGPoint(x: 0, y: size.height)
                )
            )

            // 水面顶边反光亮线
            var crest = Path()
            let steps = 32
            for s in 0...steps {
                let ratio = CGFloat(s) / CGFloat(steps)
                let x = ratio * size.width
                let y = waterTopY + CGFloat(sin(Double(ratio) * .pi * 2.6 + elapsed * 3.1)) * 2.8
                if s == 0 {
                    crest.move(to: CGPoint(x: x, y: y))
                } else {
                    crest.addLine(to: CGPoint(x: x, y: y))
                }
            }
            context.stroke(
                crest,
                with: .color(Color(red: 0.74, green: 0.90, blue: 1.0).opacity(0.55)),
                lineWidth: 1.0
            )
        }
    }

    private func waterWavePath(
        size: CGSize,
        waterHeight: CGFloat,
        amp: CGFloat,
        freq: Double,
        speed: Double,
        elapsed: TimeInterval
    ) -> Path {
        var path = Path()
        let steps = 32
        let baseY = size.height - waterHeight
        path.move(to: CGPoint(x: 0, y: size.height))
        for s in 0...steps {
            let ratio = CGFloat(s) / CGFloat(steps)
            let x = ratio * size.width
            let y = baseY + CGFloat(sin(Double(ratio) * .pi * freq + elapsed * speed)) * amp
            path.addLine(to: CGPoint(x: x, y: min(size.height, y)))
        }
        path.addLine(to: CGPoint(x: size.width, y: size.height))
        path.closeSubpath()
        return path
    }

    // MARK: - 晴天白天：右上暖阳呼吸光晕 + 漂浮暖金微光
    private func drawClearDayScene(in context: inout GraphicsContext, size: CGSize, elapsed: TimeInterval) {
        let pulse = CGFloat(1.0 + sin(elapsed * 1.1) * 0.08)
        let sunCenter = CGPoint(x: size.width * 0.84, y: size.height * 0.18)
        let radius = size.height * 1.15 * pulse

        context.fill(
            Path(ellipseIn: CGRect(
                x: sunCenter.x - radius,
                y: sunCenter.y - radius,
                width: radius * 2,
                height: radius * 2
            )),
            with: .radialGradient(
                Gradient(colors: [
                    Color(red: 1.0, green: 0.78, blue: 0.34).opacity(0.38),
                    Color(red: 1.0, green: 0.65, blue: 0.25).opacity(0.10),
                    Color.clear
                ]),
                center: sunCenter,
                startRadius: 2,
                endRadius: radius
            )
        )

        // 柔和飘动的暖光微粒
        for i in 0..<12 {
            let seed = Double(i)
            let x = CGFloat((hash(seed * 3.7) * Double(size.width) + elapsed * (5 + hash(seed) * 6)).truncatingRemainder(dividingBy: Double(size.width)))
            let y = CGFloat(hash(seed * 7.1) * Double(size.height) + sin(elapsed * 1.4 + seed) * 4.0)
            let r = CGFloat(1.2 + hash(seed * 2.9) * 1.5)
            let alpha = 0.16 + 0.16 * (0.5 + 0.5 * sin(elapsed * 2.0 + seed))
            context.fill(
                Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                with: .color(Color(red: 1.0, green: 0.90, blue: 0.66).opacity(alpha))
            )
        }
    }

    // MARK: - 晴天夜晚：温柔月晕 + 闪烁星辰 + 偶尔划过流星
    private func drawClearNightScene(in context: inout GraphicsContext, size: CGSize, elapsed: TimeInterval) {
        // 右侧柔和月光辉晕
        let moonCenter = CGPoint(x: size.width * 0.78, y: size.height * 0.28)
        let moonGlowR = size.height * 0.95
        context.fill(
            Path(ellipseIn: CGRect(
                x: moonCenter.x - moonGlowR,
                y: moonCenter.y - moonGlowR,
                width: moonGlowR * 2,
                height: moonGlowR * 2
            )),
            with: .radialGradient(
                Gradient(colors: [
                    Color(red: 0.75, green: 0.86, blue: 1.0).opacity(0.28),
                    Color(red: 0.55, green: 0.72, blue: 1.0).opacity(0.06),
                    Color.clear
                ]),
                center: moonCenter,
                startRadius: 2,
                endRadius: moonGlowR
            )
        )

        for i in 0..<24 {
            let seed = Double(i)
            let x = CGFloat(hash(seed * 4.3) * Double(size.width))
            let y = CGFloat(hash(seed * 8.1) * Double(size.height))
            let twinkle = 0.28 + 0.65 * (0.5 + 0.5 * sin(elapsed * (1.8 + hash(seed * 2.7) * 2.2) + seed * 3.0))
            let r = CGFloat(1.0 + hash(seed * 5.9) * 1.2)
            context.fill(
                Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                with: .color(Color.white.opacity(twinkle))
            )
        }

        // 每 6 秒划过一颗温柔小流星
        let cycle = elapsed.truncatingRemainder(dividingBy: 6.0)
        if cycle < 0.75 {
            let p = CGFloat(cycle / 0.75)
            let headX = size.width * (0.35 + p * 0.45)
            let headY = size.height * (0.12 + p * 0.55)
            let tailX = headX - 24
            let tailY = headY - 9
            var streak = Path()
            streak.move(to: CGPoint(x: tailX, y: tailY))
            streak.addLine(to: CGPoint(x: headX, y: headY))
            let alpha = sin(Double(p) * .pi) * 0.65
            context.stroke(
                streak,
                with: .linearGradient(
                    Gradient(colors: [Color.clear, Color.white.opacity(alpha)]),
                    startPoint: CGPoint(x: tailX, y: tailY),
                    endPoint: CGPoint(x: headX, y: headY)
                ),
                lineWidth: 1.2
            )
        }
    }

    // MARK: - 多云：缓缓漂浮的柔焦云团
    private func drawCloudyScene(in context: inout GraphicsContext, size: CGSize, elapsed: TimeInterval) {
        for i in 0..<5 {
            let seed = Double(i)
            let speed = 7.0 + seed * 2.2
            let span = Double(size.width) + 140.0
            let cx = CGFloat((hash(seed * 3.3) * span + elapsed * speed).truncatingRemainder(dividingBy: span) - 70.0)
            let cy = CGFloat(size.height * (0.28 + hash(seed * 5.7) * 0.48))
            let w: CGFloat = 110 + CGFloat(i) * 16
            let h: CGFloat = 42 + CGFloat(i % 2) * 12

            context.fill(
                Path(ellipseIn: CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h)),
                with: .radialGradient(
                    Gradient(colors: [
                        Color.white.opacity(0.14),
                        Color.white.opacity(0.0)
                    ]),
                    center: CGPoint(x: cx, y: cy),
                    startRadius: 4,
                    endRadius: w * 0.55
                )
            )
        }
    }

    // MARK: - 雾：缓慢流动的薄雾层
    private func drawFogScene(in context: inout GraphicsContext, size: CGSize, elapsed: TimeInterval) {
        for i in 0..<3 {
            let fi = Double(i)
            let offset = CGFloat(sin(elapsed * (0.45 + fi * 0.15) + fi * 2.0) * 28.0)
            let y = size.height * CGFloat(0.25 + fi * 0.28)
            let rect = CGRect(x: -40 + offset, y: y - 16, width: size.width + 80, height: 32)
            context.fill(
                Path(ellipseIn: rect),
                with: .color(Color.white.opacity(0.08 + fi * 0.02))
            )
        }
    }

    // MARK: - 确定性伪随机与缓动
    private func hash(_ x: Double) -> Double {
        let s = sin(x * 12.9898 + 78.233) * 43758.5453
        return s - floor(s)
    }

    private func easeOutCubic(_ x: CGFloat) -> CGFloat {
        let inv = 1.0 - x
        return 1.0 - inv * inv * inv
    }
}
