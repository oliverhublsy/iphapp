import SwiftUI
import UIKit

/// 首页：
/// - 顶部第一行：实时天气动态背景「下班听歌」卡片（点击放彩带并跳转网易云私人漫游）
/// - 中间核心区：Apple Watch 蜂窝圆形表盘应用启动器（拖动哪一个图标到中心，哪一个就会放大）
/// - 最底下一行：居中灰色 7 天循环倒计时
struct HomeView: View {
    @ObservedObject var weatherManager: WeatherManager
    @Binding var selectedTab: AppTab

    private let sevenDaysSeconds = 7 * 24 * 60 * 60
    @AppStorage("seven_day_origin_timestamp") private var originTimestamp: Double = 0
    @State private var now = Date()
    @State private var showOpenFailedAlert = false

    // 彩带礼花触发状态
    @State private var confettiBurst: ConfettiBurst? = nil
    @State private var isLaunching = false

    // 空图标点击轻量提示
    @State private var slotToast: String? = nil
    @State private var slotToastID = UUID()

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var remainingSeconds: Int {
        guard originTimestamp > 0 else { return sevenDaysSeconds }
        let elapsed = max(0, Int(now.timeIntervalSince1970 - originTimestamp))
        let mod = elapsed % sevenDaysSeconds
        return mod == 0 ? sevenDaysSeconds : (sevenDaysSeconds - mod)
    }

    private var countdownText: String {
        let total = remainingSeconds
        let days = total / 86_400
        let hours = (total % 86_400) / 3_600
        let minutes = (total % 3_600) / 60
        let seconds = total % 60
        return String(format: "%d天 %02d:%02d:%02d", days, hours, minutes, seconds)
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                // 第一行：实时天气动态背景「下班听歌」卡片
                Button {
                    triggerOffWorkMusic()
                } label: {
                    HStack {
                        Text("下班听歌")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.28), radius: 2, x: 0, y: 1)

                        Spacer()

                        if let tempText = weatherManager.snapshot?.formattedTemperature {
                            Text(tempText)
                                .font(.system(size: 14, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(Color.white.opacity(0.62))
                                .shadow(color: .black.opacity(0.25), radius: 2, x: 0, y: 1)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 16)
                    .background {
                        ZStack {
                            Color.black
                            WeatherCardBackground(kind: weatherManager.snapshot?.kind ?? .unknown)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(Color.white.opacity(0.18), lineWidth: 0.8)
                    }
                    .compositingGroup()
                    .shadow(color: .black.opacity(0.55), radius: 14, x: 0, y: 6)
                }
                .buttonStyle(CardPressButtonStyle())
                .padding(.horizontal, 14)
                .padding(.top, 14)

                // 中间核心区：Apple Watch 蜂窝表盘效果
                WatchLauncherView(
                    onOpenTab: { tab in
                        selectedTab = tab
                    },
                    onEmptySlotTap: { slot in
                        showSlotToast("\(slot.displayTitle)（预留应用位）")
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.vertical, 10)

                // 最底下一行：居中灰色 7 天循环倒计时
                Text("倒计时 \(countdownText)")
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(BLEPalette.labelGray)
                    .padding(.bottom, 14)
            }

            // 轻量提示 Toast
            if let toast = slotToast {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial)
                        .clipShape(Capsule())
                        .overlay {
                            Capsule().stroke(Color.white.opacity(0.18), lineWidth: 0.7)
                        }
                        .padding(.bottom, 52)
                }
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            // 彩带礼花动效层（不阻挡任何点击）
            if let burst = confettiBurst {
                ConfettiOverlayView(burst: burst)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            ZStack {
                BLEPalette.background
                RadialGradient(
                    colors: [
                        Color(red: 0.08, green: 0.11, blue: 0.18).opacity(0.45),
                        Color.black
                    ],
                    center: .center,
                    startRadius: 20,
                    endRadius: 360
                )
            }
            .ignoresSafeArea()
        }
        .animation(.easeOut(duration: 0.22), value: slotToast)
        .onAppear {
            if originTimestamp <= 0 {
                originTimestamp = Date().timeIntervalSince1970
            }
            now = Date()
            weatherManager.fetchOnceOnLaunch()
        }
        .onReceive(timer) { date in
            now = date
        }
        .alert("无法打开网易云音乐", isPresented: $showOpenFailedAlert) {
            Button("好", role: .cancel) {}
        }
    }

    private func showSlotToast(_ message: String) {
        let currentID = UUID()
        slotToastID = currentID
        slotToast = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            if slotToastID == currentID {
                slotToast = nil
            }
        }
    }

    // MARK: - 下班听歌彩带与跳转
    private func triggerOffWorkMusic() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let burst = ConfettiBurst.make()
        confettiBurst = burst

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }

        let currentID = burst.id
        DispatchQueue.main.asyncAfter(deadline: .now() + ConfettiBurst.duration + 0.15) {
            if confettiBurst?.id == currentID {
                confettiBurst = nil
            }
        }

        guard !isLaunching else { return }
        isLaunching = true

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.42) {
            openFirstAvailableURL([
                "orpheuswidget://radio",
                "orpheus://radio",
                "orpheus://"
            ])
            isLaunching = false
        }
    }

    private func openFirstAvailableURL(_ candidates: [String]) {
        guard let first = candidates.first, let url = URL(string: first) else {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            showOpenFailedAlert = true
            return
        }

        UIApplication.shared.open(url, options: [:]) { success in
            DispatchQueue.main.async {
                if success {
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                } else {
                    self.openFirstAvailableURL(Array(candidates.dropFirst()))
                }
            }
        }
    }
}

// MARK: - 彩带礼花粒子数据与物理动画渲染（Canvas 120Hz 高刷）
private struct ConfettiParticle: Identifiable {
    enum ShapeKind {
        case ribbon
        case dot
        case diamond
    }

    let id = UUID()
    let originXFraction: CGFloat
    let vx: CGFloat
    let vy: CGFloat
    let size: CGSize
    let color: Color
    let shape: ShapeKind
    let spinSpeed: Double
    let flipSpeed: Double
    let wobblePhase: Double
    let wobbleAmplitude: CGFloat
    let initialRotation: Double
}

private struct ConfettiBurst: Identifiable {
    static let duration: TimeInterval = 2.2

    let id = UUID()
    let startTime: Date
    let particles: [ConfettiParticle]

    static func make() -> ConfettiBurst {
        let palette: [Color] = [
            Color(red: 1.00, green: 0.31, blue: 0.42),
            Color(red: 1.00, green: 0.78, blue: 0.18),
            Color(red: 0.24, green: 0.85, blue: 0.65),
            Color(red: 0.30, green: 0.62, blue: 1.00),
            Color(red: 0.74, green: 0.44, blue: 1.00),
            Color(red: 1.00, green: 0.54, blue: 0.24),
            Color(red: 0.35, green: 0.90, blue: 1.00)
        ]

        var items: [ConfettiParticle] = []
        items.reserveCapacity(60)

        for index in 0..<60 {
            let originX = CGFloat.random(in: 0.14...0.86)
            let spread = (originX - 0.5) * 460 + CGFloat.random(in: -220...220)
            let upward = CGFloat.random(in: -440 ... -140)

            let kind: ConfettiParticle.ShapeKind
            let size: CGSize
            switch index % 5 {
            case 0, 1, 2:
                kind = .ribbon
                size = CGSize(width: CGFloat.random(in: 10...16), height: CGFloat.random(in: 4.5...7))
            case 3:
                kind = .dot
                let d = CGFloat.random(in: 6...9)
                size = CGSize(width: d, height: d)
            default:
                kind = .diamond
                let d = CGFloat.random(in: 8...11)
                size = CGSize(width: d, height: d)
            }

            items.append(
                ConfettiParticle(
                    originXFraction: originX,
                    vx: spread,
                    vy: upward,
                    size: size,
                    color: palette[index % palette.count],
                    shape: kind,
                    spinSpeed: Double.random(in: -8...8),
                    flipSpeed: Double.random(in: 6...14),
                    wobblePhase: Double.random(in: 0...(Double.pi * 2)),
                    wobbleAmplitude: CGFloat.random(in: 10...28),
                    initialRotation: Double.random(in: 0...(Double.pi * 2))
                )
            )
        }

        return ConfettiBurst(startTime: Date(), particles: items)
    }
}

private struct ConfettiOverlayView: View {
    let burst: ConfettiBurst

    var body: some View {
        TimelineView(.animation) { timeline in
            let elapsed = max(0, timeline.date.timeIntervalSince(burst.startTime))
            let progress = min(1.0, elapsed / ConfettiBurst.duration)

            Canvas { context, size in
                guard progress < 1.0 else { return }

                let t = CGFloat(elapsed)
                let drag: CGFloat = 1.65
                let dragFactor = (1.0 - CGFloat(exp(Double(-drag * t)))) / drag
                let gravity: CGFloat = 680
                let launchY: CGFloat = 108

                let fadeAlpha = progress > 0.65 ? max(0, 1 - (progress - 0.65) / 0.35) : 1.0

                for p in burst.particles {
                    let startX = size.width * p.originXFraction
                    let wobbleX = sin(Double(t) * 5.2 + p.wobblePhase) * Double(p.wobbleAmplitude) * min(Double(t), 1.0)
                    let x = startX + p.vx * dragFactor + CGFloat(wobbleX)
                    let y = launchY + p.vy * dragFactor + 0.5 * gravity * t * t

                    if y > size.height + 30 { continue }

                    let flipScale = CGFloat(max(0.18, abs(cos(Double(t) * p.flipSpeed + p.wobblePhase))))
                    let angle = p.initialRotation + Double(t) * p.spinSpeed

                    var sub = context
                    sub.opacity = fadeAlpha
                    sub.translateBy(x: x, y: y)
                    sub.rotate(by: .radians(angle))
                    sub.scaleBy(x: 1.0, y: flipScale)

                    let rect = CGRect(
                        x: -p.size.width / 2,
                        y: -p.size.height / 2,
                        width: p.size.width,
                        height: p.size.height
                    )

                    switch p.shape {
                    case .ribbon:
                        let path = Path(roundedRect: rect, cornerRadius: 2.2)
                        sub.fill(path, with: .color(p.color))
                    case .dot:
                        let path = Path(ellipseIn: rect)
                        sub.fill(path, with: .color(p.color))
                    case .diamond:
                        var path = Path()
                        path.move(to: CGPoint(x: 0, y: -p.size.height / 2))
                        path.addLine(to: CGPoint(x: p.size.width / 2, y: 0))
                        path.addLine(to: CGPoint(x: 0, y: p.size.height / 2))
                        path.addLine(to: CGPoint(x: -p.size.width / 2, y: 0))
                        path.closeSubpath()
                        sub.fill(path, with: .color(p.color))
                    }
                }
            }
        }
    }
}

/// 轻快克制的卡片按压缩放回弹反馈
private struct CardPressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.975 : 1.0)
            .opacity(configuration.isPressed ? 0.86 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.75), value: configuration.isPressed)
    }
}
