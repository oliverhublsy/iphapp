import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 首页：
/// - 底层全屏背景：俯视微缩黏土风自主意识小羊牧场 + 小黑球牧羊犬（实时同步今日天气、双指调俯角/旋转、轻点种草、长按种树、点树5下删除、点小黑球放彩带并跳转网易云听歌）
/// - 右上角：星期几（一~七）+ 今日实时天气温度（°C）
/// - 左侧边缘右滑：隐藏式侧边栏，提供全量配置/蓝牙数据包/足迹轨迹/牧场布局的导出与导入备份
struct HomeView: View {
    @ObservedObject var weatherManager: WeatherManager
    @ObservedObject var bluetoothManager: BluetoothManager
    @ObservedObject var trackManager: TrackManager
    @ObservedObject var ambientAudio: PastureAmbientAudioEngine
    @ObservedObject var lanBridge: LANBridgeServer

    @AppStorage("pasture_tilt_parallax_enabled") private var tiltParallaxEnabled: Bool = true
    @State private var now = Date()
    @State private var showOpenFailedAlert = false
    @State private var showLANBridgeSheet = false

    // 彩带礼花触发状态
    @State private var confettiBurst: ConfettiBurst? = nil
    @State private var isLaunching = false

    // 左侧边栏（默认隐藏，左边缘右滑拖出）
    @State private var isSidebarOpen = false
    @State private var sidebarDragOffset: CGFloat = 0
    private let sidebarWidth: CGFloat = 282

    // 备份导出 / 导入状态
    @State private var shareBackupURL: URL? = nil
    @State private var showShareSheet = false
    @State private var showImportPicker = false
    @State private var importMergeMode = true
    @State private var backupMessage: (text: String, isError: Bool)? = nil

    private let timer = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    /// 用「一二三四五六七」单字表示星期几（周日对应「七」）
    private var weekdaySingleChar: String {
        let weekday = Calendar.current.component(.weekday, from: now)
        switch weekday {
        case 2: return "一"
        case 3: return "二"
        case 4: return "三"
        case 5: return "四"
        case 6: return "五"
        case 7: return "六"
        default: return "七"
        }
    }

    private var weatherSymbolName: String {
        switch weatherManager.snapshot?.kind ?? .unknown {
        case .clearDay: return "sun.max.fill"
        case .clearNight: return "moon.stars.fill"
        case .cloudy: return "cloud.fill"
        case .fog: return "cloud.fog.fill"
        case .rain: return "cloud.rain.fill"
        case .snow: return "snowflake"
        case .thunderstorm: return "cloud.bolt.rain.fill"
        case .unknown: return "sun.max.fill"
        }
    }

    var body: some View {
        ZStack(alignment: .leading) {
            // 1. 顶部右上角：白噪音一键开关（默认关闭）+ 星期几（一~七）+ 今日温度
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Spacer()

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        ambientAudio.toggle()
                    } label: {
                        Image(systemName: ambientAudio.isEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(ambientAudio.isEnabled ? Color.green : Color.white.opacity(0.72))
                            .frame(width: 32, height: 32)
                            .background(Color.black.opacity(0.36))
                            .overlay {
                                Circle()
                                    .stroke(
                                        ambientAudio.isEnabled ? Color.green.opacity(0.65) : Color.white.opacity(0.22),
                                        lineWidth: 0.7
                                    )
                            }
                            .clipShape(Circle())
                            .shadow(color: .black.opacity(0.25), radius: 6, x: 0, y: 2)
                    }
                    .buttonStyle(.plain)

                    HStack(spacing: 6) {
                        Text(weekdaySingleChar)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.92))

                        if let tempText = weatherManager.snapshot?.formattedTemperature {
                            Image(systemName: weatherSymbolName)
                                .font(.system(size: 13, weight: .semibold))
                                .symbolRenderingMode(.multicolor)
                            Text(tempText)
                                .font(.system(size: 15, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.36))
                    .overlay {
                        Capsule()
                            .stroke(Color.white.opacity(0.22), lineWidth: 0.7)
                    }
                    .clipShape(Capsule())
                    .shadow(color: .black.opacity(0.25), radius: 6, x: 0, y: 2)
                    .allowsHitTesting(false)
                }
                .padding(.horizontal, 14)
                .padding(.top, 10)

                Spacer()
            }

            // 2. 彩带礼花动效层（不阻挡任何点击）
            if let burst = confettiBurst {
                ConfettiOverlayView(burst: burst)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            // 3. 左边缘隐形右滑触发带（平时完全不可见，右滑拖出侧边栏，不干扰牧场中央互动）
            if !isSidebarOpen {
                Color.clear
                    .frame(width: 24)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 12)
                            .onChanged { value in
                                if value.translation.width > 0 {
                                    sidebarDragOffset = min(sidebarWidth, value.translation.width)
                                }
                            }
                            .onEnded { value in
                                let shouldOpen = value.translation.width > 65 || value.predictedEndTranslation.width > 120
                                withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                                    isSidebarOpen = shouldOpen
                                    sidebarDragOffset = 0
                                }
                                if shouldOpen {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                }
                            }
                    )
            }

            // 4. 侧边栏遮罩与抽屉本体
            let revealProgress: CGFloat = isSidebarOpen
                ? max(0, min(1, 1 + sidebarDragOffset / sidebarWidth))
                : max(0, min(1, sidebarDragOffset / sidebarWidth))

            if revealProgress > 0.01 {
                Color.black.opacity(0.48 * revealProgress)
                    .ignoresSafeArea()
                    .onTapGesture {
                        closeSidebar()
                    }

                homeLeftSidebar
                    .frame(width: sidebarWidth)
                    .offset(x: -sidebarWidth * (1.0 - revealProgress))
                    .gesture(
                        DragGesture(minimumDistance: 10)
                            .onChanged { value in
                                if value.translation.width < 0 {
                                    sidebarDragOffset = max(-sidebarWidth, value.translation.width)
                                }
                            }
                            .onEnded { value in
                                let shouldClose = value.translation.width < -65 || value.predictedEndTranslation.width < -120
                                withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                                    if shouldClose {
                                        isSidebarOpen = false
                                    }
                                    sidebarDragOffset = 0
                                }
                            }
                    )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            // 全屏自主意识小羊牧场 + 小黑球牧羊犬交互背景（实时同步今日天气 + 摇一摇/微倾视差）
            SheepPastureBackgroundView(
                weatherKind: weatherManager.snapshot?.kind ?? .clearDay,
                tiltParallaxEnabled: tiltParallaxEnabled,
                onBlackBallTap: {
                    triggerOffWorkMusic()
                }
            )
            .ignoresSafeArea()
        }
        .onAppear {
            now = Date()
            weatherManager.fetchOnceOnLaunch()
        }
        .onReceive(timer) { date in
            now = date
        }
        .alert("无法打开网易云音乐", isPresented: $showOpenFailedAlert) {
            Button("好", role: .cancel) {}
        }
        .sheet(isPresented: $showLANBridgeSheet) {
            LANBridgeSheet(server: lanBridge, bluetoothManager: bluetoothManager)
        }
        .sheet(isPresented: $showShareSheet) {
            if let url = shareBackupURL {
                BackupShareSheet(items: [url])
            }
        }
        .fileImporter(
            isPresented: $showImportPicker,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            handleImportResult(result)
        }
    }

    // MARK: - 左侧边栏：牧场体验、Windows 局域网传字与全局数据备份
    private var homeLeftSidebar: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("XiaoO 控制中心")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)
                        Text("牧场感官 · 局域网互传 · 数据备份")
                            .font(.caption)
                            .foregroundStyle(BLEPalette.labelGray)
                    }
                    Spacer()
                    Button {
                        closeSidebar()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.white.opacity(0.65))
                    }
                    .buttonStyle(.plain)
                }

                // 1. 牧场感官与白噪音控制（默认静音）
                VStack(alignment: .leading, spacing: 10) {
                    Text("牧场体验")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BLEPalette.labelGray)

                    Toggle(isOn: $ambientAudio.isEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("天气环境白噪音")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                            Text("当前随天气切换：\(ambientAudio.currentModeLabel)")
                                .font(.caption2)
                                .foregroundStyle(BLEPalette.labelGray)
                        }
                    }
                    .tint(Color.green)

                    if ambientAudio.isEnabled {
                        HStack(spacing: 8) {
                            Image(systemName: "speaker.fill")
                                .font(.caption2)
                                .foregroundStyle(BLEPalette.labelGray)
                            Slider(value: $ambientAudio.volume, in: 0.05...1.0)
                                .tint(Color.green)
                            Image(systemName: "speaker.wave.3.fill")
                                .font(.caption2)
                                .foregroundStyle(BLEPalette.labelGray)
                        }
                    }

                    Divider().background(Color.white.opacity(0.10))

                    Toggle(isOn: $tiltParallaxEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("手机微倾盒景视差")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                            Text("握持倾斜轻柔跟随 · 摇一摇震动牧场")
                                .font(.caption2)
                                .foregroundStyle(BLEPalette.labelGray)
                        }
                    }
                    .tint(BLEPalette.accentBlue)
                }
                .padding(12)
                .background(Color.white.opacity(0.07))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                // 2. Windows ↔ iPhone 局域网极速传字 / 传 HEX 数据包
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    closeSidebar()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                        showLANBridgeSheet = true
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "desktopcomputer.and.arrow.down")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(Color.indigo.opacity(0.85))
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text("Windows 局域网传字/发包")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                if lanBridge.isRunning {
                                    Circle()
                                        .fill(Color.green)
                                        .frame(width: 7, height: 7)
                                }
                            }
                            Text(lanBridge.isRunning ? lanBridge.serverURLText : "同一 Wi-Fi 免云端互传文本与 HEX")
                                .font(.caption2)
                                .foregroundStyle(BLEPalette.labelGray)
                                .lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(BLEPalette.labelGray)
                    }
                    .padding(10)
                    .background(Color.white.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)

                // 3. 当前数据概览卡片
                VStack(alignment: .leading, spacing: 8) {
                    Text("当前已保存数据（可在「个人云」Tab 备份至香橙派）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BLEPalette.labelGray)
                    summaryRow(icon: "tray.full.fill", title: "蓝牙数据包", value: "\(bluetoothManager.savedPackets.count) 个")
                    summaryRow(icon: "waveform.path.ecg", title: "协议解码模板", value: "\(bluetoothManager.decodeRules.count) 条")
                    summaryRow(icon: "map.fill", title: "足迹轨迹", value: "\(trackManager.sessions.count) 段 · \(trackManager.totalPointCount) 点")
                    summaryRow(icon: "tree.fill", title: "牧场树木", value: "\(PastureStorage.load()?.trees.count ?? PastureStorage.defaultTrees().count) 棵")
                }
                .padding(12)
                .background(Color.white.opacity(0.07))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                // 4. 导出 / 导入按钮组
                VStack(spacing: 10) {
                    Button {
                        exportAllBackup()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "square.and.arrow.up.fill")
                            Text("导出全部配置与数据 (.json)")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(BLEPalette.accentBlue)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button {
                        importMergeMode = true
                        showImportPicker = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "square.and.arrow.down.fill")
                            Text("导入备份（合并保留现有）")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(Color.green.opacity(0.75))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button {
                        importMergeMode = false
                        showImportPicker = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.counterclockwise.circle.fill")
                            Text("导入备份（覆盖恢复）")
                                .font(.subheadline.weight(.medium))
                        }
                        .foregroundStyle(.white.opacity(0.9))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Color.white.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                if let msg = backupMessage {
                    Text(msg.text)
                        .font(.caption)
                        .foregroundStyle(msg.isError ? Color.red : Color.green)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background((msg.isError ? Color.red : Color.green).opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                // 5. 牧场交互速查
                VStack(alignment: .leading, spacing: 6) {
                    Text("牧场手势说明")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BLEPalette.labelGray)
                    Text("• 点击小黑球：放彩带并打开网易云听歌")
                    Text("• 双指拖动：上下调俯视角度，左右旋转视角")
                    Text("• 摇一摇手机：牧场大震动 + 漫天落樱")
                    Text("• 轻点空草地：种嫩草喂小羊")
                    Text("• 长按空草地：种一棵新树")
                    Text("• 连点树木 5 下：删除这棵树")
                }
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.72))
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.05))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 26)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(.ultraThinMaterial)
        .background(Color.black.opacity(0.72))
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(Color.white.opacity(0.14))
                .frame(width: 0.7)
        }
    }

    private func summaryRow(icon: String, title: String, value: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(BLEPalette.accentBlue)
                .frame(width: 18)
            Text(title)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.85))
            Spacer()
            Text(value)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.white)
        }
    }

    private func closeSidebar() {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            isSidebarOpen = false
            sidebarDragOffset = 0
        }
    }

    private func exportAllBackup() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        do {
            let url = try AppBackupManager.createBackupFileURL(
                bluetooth: bluetoothManager,
                track: trackManager
            )
            shareBackupURL = url
            showShareSheet = true
            backupMessage = ("备份文件已生成，请选择保存位置或发送", false)
        } catch {
            backupMessage = ("导出失败：\(error.localizedDescription)", true)
        }
    }

    private func handleImportResult(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            do {
                let summary = try AppBackupManager.importBackup(
                    from: url,
                    bluetooth: bluetoothManager,
                    track: trackManager,
                    merge: importMergeMode
                )
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                backupMessage = (summary, false)
            } catch {
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                backupMessage = (error.localizedDescription, true)
            }
        case .failure(let error):
            backupMessage = ("选择文件失败：\(error.localizedDescription)", true)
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
