import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 首页：
/// - 底层背景：可移动、可缩放、显示当前位置的暗黑个人足迹热力图（参考 erik/derive 与 erik/hotpot）
/// - 支持在「作为首页背景显示」与「全屏沉浸显示」之间一键切换
/// - 背景模式下保留：第一行实时天气动效「下班听歌」卡片（点击放彩带并播放私人漫游）+ 最底下一行灰色 7 天循环倒计时
struct HomeView: View {
    @ObservedObject var weatherManager: WeatherManager
    @ObservedObject var trackManager: TrackManager
    @ObservedObject var roadManager: MinimalRoadNetworkManager
    @Binding var isHeatmapFullscreen: Bool

    private let sevenDaysSeconds = 7 * 24 * 60 * 60
    @AppStorage("seven_day_origin_timestamp") private var originTimestamp: Double = 0
    @State private var now = Date()
    @State private var showOpenFailedAlert = false

    // 地图控制状态
    @State private var recenterTrigger = 0
    @State private var showGPXImporter = false
    @State private var showClearConfirm = false

    // 彩带礼花触发状态
    @State private var confettiBurst: ConfettiBurst? = nil
    @State private var isLaunching = false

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

    private var formattedDistance: String {
        let km = trackManager.totalDistanceMeters / 1000.0
        if km < 1.0 {
            return "\(Int(trackManager.totalDistanceMeters)) m"
        }
        return String(format: "%.2f km", km)
    }

    private var gpxContentTypes: [UTType] {
        var list: [UTType] = [.xml]
        if let gpx = UTType(filenameExtension: "gpx") {
            list.insert(gpx, at: 0)
        }
        return list
    }

    var body: some View {
        ZStack {
            // 前景内容严格处于安全区内（灵动岛下方、底部 Tab 栏上方），并位于地图 .background 之上
            if isHeatmapFullscreen {
                fullscreenOverlayControls
                    .transition(.opacity)
            } else {
                backgroundModeOverlay
                    .transition(.opacity)
            }

            // 轻量操作反馈 Toast
            if let toast = trackManager.statusToast {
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
                        .padding(.bottom, isHeatmapFullscreen ? 92 : 68)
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
            // 底层地图与柔暗角严格位于 .background 层，永远在天气按钮之下且铺满全屏
            ZStack {
                HeatmapMapView(
                    trackManager: trackManager,
                    roadManager: roadManager,
                    recenterTrigger: $recenterTrigger,
                    isFullscreen: isHeatmapFullscreen
                )

                if !isHeatmapFullscreen && trackManager.mapStyle == .detailedMap {
                    VStack(spacing: 0) {
                        LinearGradient(
                            colors: [Color.black.opacity(0.58), Color.black.opacity(0.0)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 135)

                        Spacer()

                        LinearGradient(
                            colors: [Color.black.opacity(0.0), Color.black.opacity(0.64)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 110)
                    }
                    .allowsHitTesting(false)
                }
            }
            .ignoresSafeArea()
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.84), value: isHeatmapFullscreen)
        .onAppear {
            if originTimestamp <= 0 {
                originTimestamp = Date().timeIntervalSince1970
            }
            now = Date()
            weatherManager.fetchOnceOnLaunch()
            trackManager.startIfNeeded()
        }
        .onChange(of: trackManager.currentLocation) { _, loc in
            if let loc {
                weatherManager.fetchWeatherOnceIfNeeded(using: loc)
            }
        }
        .onReceive(timer) { date in
            now = date
        }
        .fileImporter(
            isPresented: $showGPXImporter,
            allowedContentTypes: gpxContentTypes,
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                for url in urls {
                    trackManager.importGPX(from: url)
                }
            }
        }
        .alert("无法打开网易云音乐", isPresented: $showOpenFailedAlert) {
            Button("好", role: .cancel) {}
        }
        .confirmationDialog("确定清空所有已记录的足迹轨迹？", isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("清空轨迹", role: .destructive) {
                trackManager.clearAllTracks()
            }
            Button("取消", role: .cancel) {}
        }
    }

    // MARK: - 背景显示模式前景（不拦截中间区域的地图滑动与缩放）
    private var backgroundModeOverlay: some View {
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
                    // 不透明纯黑衬底 + 实时天气动效层，彻底隔离底层地图，绝不被地图串色或覆盖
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

            // 中间留白完全透传手势，可直接拖动、放大缩小背景轨迹热力图
            Spacer()

            // 最底下一行：居中灰色 7 天循环倒计时 + 左下角风格切换 + 右下角定位回中 / 全屏切换
            ZStack {
                Text("倒计时 \(countdownText)")
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(BLEPalette.labelGray)

                HStack(spacing: 8) {
                    // 一键切换：当前暗黑地图风格 <-> 简约纯黑白色线路风格
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        trackManager.toggleMapStyle()
                    } label: {
                        Image(systemName: trackManager.mapStyle.systemImage)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.82))
                            .frame(width: 30, height: 30)
                            .background(.ultraThinMaterial)
                            .clipShape(Circle())
                            .overlay {
                                Circle().stroke(Color.white.opacity(0.18), lineWidth: 0.6)
                            }
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        recenterTrigger += 1
                    } label: {
                        Image(systemName: "location.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.78))
                            .frame(width: 30, height: 30)
                            .background(.ultraThinMaterial)
                            .clipShape(Circle())
                            .overlay {
                                Circle().stroke(Color.white.opacity(0.16), lineWidth: 0.6)
                            }
                    }
                    .buttonStyle(.plain)

                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        isHeatmapFullscreen = true
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.85))
                            .frame(width: 30, height: 30)
                            .background(.ultraThinMaterial)
                            .clipShape(Circle())
                            .overlay {
                                Circle().stroke(Color.white.opacity(0.18), lineWidth: 0.6)
                            }
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
            }
            .padding(.bottom, 14)
        }
    }

    // MARK: - 全屏热力轨迹模式悬浮控件
    private var fullscreenOverlayControls: some View {
        VStack(spacing: 0) {
            // 顶部信息条 + 退出全屏（切回背景显示）按钮
            HStack(spacing: 10) {
                HStack(spacing: 7) {
                    Circle()
                        .fill(trackManager.isRecording ? Color.green : Color.gray)
                        .frame(width: 7, height: 7)
                    Text(formattedDistance)
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white)
                    Text("· \(trackManager.totalPointCount) 点")
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(Color.white.opacity(0.65))
                }
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(.ultraThinMaterial)
                .clipShape(Capsule())
                .overlay {
                    Capsule().stroke(Color.white.opacity(0.18), lineWidth: 0.7)
                }

                Spacer()

                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    isHeatmapFullscreen = false
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                            .font(.system(size: 12, weight: .semibold))
                        Text("设为背景")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 13)
                    .frame(height: 36)
                    .background(.ultraThinMaterial)
                    .clipShape(Capsule())
                    .overlay {
                        Capsule().stroke(Color.white.opacity(0.22), lineWidth: 0.8)
                    }
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)

            Spacer()

            // 底部悬浮工具胶囊（记录开关 / 定位回中 / 地图与简约风切换 / 配色切换 / 导入 GPX / 清空）
            HStack(spacing: 2) {
                mapToolButton(
                    icon: trackManager.isRecording ? "pause.fill" : "record.circle",
                    label: trackManager.isRecording ? "记录中" : "已暂停",
                    tint: trackManager.isRecording ? .green : .white
                ) {
                    trackManager.toggleRecording()
                }

                mapToolButton(icon: "location.fill", label: "位置", tint: BLEPalette.accentBlue) {
                    recenterTrigger += 1
                }

                mapToolButton(
                    icon: trackManager.mapStyle.systemImage,
                    label: trackManager.mapStyle.displayName,
                    tint: .white
                ) {
                    trackManager.toggleMapStyle()
                }

                if trackManager.mapStyle == .detailedMap {
                    mapToolButton(
                        icon: "flame.fill",
                        label: trackManager.theme.displayName,
                        tint: trackManager.theme.previewColor
                    ) {
                        trackManager.cycleTheme()
                    }
                }

                mapToolButton(icon: "square.and.arrow.down", label: "GPX", tint: .white) {
                    showGPXImporter = true
                }

                if trackManager.totalPointCount > 0 {
                    mapToolButton(icon: "trash", label: "清空", tint: Color.white.opacity(0.75)) {
                        showClearConfirm = true
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(.ultraThinMaterial)
            .clipShape(Capsule())
            .overlay {
                Capsule().stroke(Color.white.opacity(0.20), lineWidth: 0.8)
            }
            .shadow(color: .black.opacity(0.45), radius: 16, x: 0, y: 6)
            .padding(.horizontal, 12)
            .padding(.bottom, 16)
        }
    }

    private func mapToolButton(icon: String, label: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tint)
                Text(label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.85))
                    .lineLimit(1)
            }
            .frame(minWidth: 54, minHeight: 42)
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
