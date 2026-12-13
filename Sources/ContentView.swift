import SwiftUI
import UIKit

/// 上报按钮行在全屏坐标系下的精确位置
private struct GlassRowFrameKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next != .zero {
            value = next
        }
    }
}

struct ContentView: View {
    @Environment(\.colorScheme) private var colorScheme

    // 7 天循环倒计时（满 7 天自动重新计时）
    private let sevenDaysSeconds = 7 * 24 * 60 * 60
    @AppStorage("seven_day_origin_timestamp") private var originTimestamp: Double = 0
    @State private var now = Date()
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    // 液态玻璃几何与手势物理状态
    @State private var rowFrame: CGRect = .zero
    @State private var isPressing = false
    @State private var isMerged = false
    @State private var isConfirmed = false
    @State private var checkProgress: CGFloat = 0
    @State private var pullOffset: CGSize = .zero
    @State private var touchPoint: CGPoint = .zero
    @State private var showOpenFailedAlert = false

    private let buttonHeight: CGFloat = 58
    private let dropletGap: CGFloat = 12

    /// 7 天循环倒计时剩余秒数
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

    // MARK: - 计算实时传给 Metal 着色器的胶囊与液滴几何参数
    private var glassGeometry: (
        pillCenter: CGPoint,
        pillHalf: CGSize,
        dropCenter: CGPoint,
        dropRadius: CGFloat,
        meltK: CGFloat,
        pressAmount: CGFloat
    ) {
        guard rowFrame.width > 10 else {
            return (.zero, .zero, .zero, 0, 1, 0)
        }

        let swell: CGFloat = isPressing ? 2.8 : (isConfirmed ? 2.0 : 0.0)
        let merged = isMerged || isConfirmed
        let r = buttonHeight / 2

        // 主胶囊：未融合时留出右侧水滴空间；融合后拉长成完整一体胶囊
        let idlePillWidth = max(rowFrame.width - buttonHeight - dropletGap, 120)
        let currentPillWidth = (merged ? rowFrame.width : idlePillWidth) + swell * 2
        let currentPillHeight = buttonHeight + swell * 2

        let pillMinX = rowFrame.minX - swell + pullOffset.width
        let pillCenter = CGPoint(
            x: pillMinX + currentPillWidth / 2,
            y: rowFrame.midY + pullOffset.height
        )

        // 右侧播放水滴：未融合时独立悬浮在右侧；融合时向内收缩并融进胶囊右侧
        let idleDropX = rowFrame.maxX - r + pullOffset.width * 1.12
        let mergedDropX = rowFrame.maxX - r - 6 + pullOffset.width
        let dropCenter = CGPoint(
            x: merged ? mergedDropX : idleDropX,
            y: rowFrame.midY + pullOffset.height * (merged ? 1.0 : 1.08)
        )

        let dropRadius = (merged ? r * 0.72 : r) + swell * 0.85
        let meltK: CGFloat = merged ? 24.0 : (isPressing ? 18.0 : 9.0)
        let pressAmount: CGFloat = isPressing ? 1.0 : (isConfirmed ? 0.55 : 0.0)

        return (
            pillCenter,
            CGSize(width: currentPillWidth / 2, height: currentPillHeight / 2),
            dropCenter,
            dropRadius,
            meltK,
            pressAmount
        )
    }

    private var glassTintColor: Color {
        if colorScheme == .dark {
            return Color.white.opacity(0.14)
        } else {
            return Color.white.opacity(0.32)
        }
    }

    var body: some View {
        GeometryReader { safeProxy in
            Color.clear
                .ignoresSafeArea()
                .overlay {
                    let g = glassGeometry

                    ZStack {
                        // 底层流动光学背景 + 实时 GPU Metal 液态玻璃透镜渲染
                        LiquidBackdropView()
                            .modifier(
                                LiquidGlassSceneModifier(
                                    pillCenter: g.pillCenter,
                                    pillHalfSize: g.pillHalf,
                                    dropCenter: g.dropCenter,
                                    dropRadius: g.dropRadius,
                                    meltK: g.meltK,
                                    touchPos: touchPoint == .zero ? g.pillCenter : touchPoint,
                                    pressAmount: g.pressAmount,
                                    cornerRadius: buttonHeight / 2 + 2,
                                    tintColor: glassTintColor
                                )
                            )

                        // 前景内容层：严格遵循极简布局（第一行按钮 + 最底下一行灰色小字倒计时）
                        VStack(spacing: 0) {
                            liquidMusicButtonRow
                                .padding(.horizontal, 16)
                                .padding(.top, safeProxy.safeAreaInsets.top + 16)

                            Spacer()

                            Text("倒计时 \(countdownText)")
                                .font(.footnote)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .padding(.bottom, max(safeProxy.safeAreaInsets.bottom, 16) + 8)
                        }
                    }
                    .coordinateSpace(name: "liquidRoot")
                }
        }
        .onAppear {
            if originTimestamp <= 0 {
                originTimestamp = Date().timeIntervalSince1970
            }
            now = Date()
        }
        .onReceive(timer) { date in
            now = date
        }
        .alert("无法打开网易云音乐", isPresented: $showOpenFailedAlert) {
            Button("好", role: .cancel) {}
        }
    }

    // MARK: - 第一行：液态玻璃「下班听歌」按钮（主体 + 可融合液滴）
    private var liquidMusicButtonRow: some View {
        let merged = isMerged || isConfirmed
        let labelColor: Color = colorScheme == .dark ? .white : Color(red: 0.10, green: 0.11, blue: 0.15)
        let accentColor = Color(red: 0.90, green: 0.16, blue: 0.24)

        return HStack(spacing: merged ? 0 : dropletGap) {
            // 主玻璃胶囊文字区
            HStack {
                Spacer()
                Text("下班听歌")
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .foregroundStyle(labelColor)
                    .scaleEffect(isPressing ? 1.03 : 1.0)
                Spacer()
            }
            .frame(height: buttonHeight)
            .frame(maxWidth: .infinity)
            .offset(pullOffset)

            // 右侧液态玻璃播放水滴（按下时融进主胶囊，触发后画对勾）
            ZStack {
                if isConfirmed {
                    LiquidCheckmarkShape()
                        .trim(from: 0, to: checkProgress)
                        .stroke(
                            accentColor,
                            style: StrokeStyle(lineWidth: 2.8, lineCap: .round, lineJoin: .round)
                        )
                        .frame(width: 19, height: 19)
                } else {
                    Image(systemName: "play.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(accentColor)
                        .offset(x: 1)
                        .scaleEffect(isPressing ? 1.12 : 1.0)
                }
            }
            .frame(width: buttonHeight, height: buttonHeight)
            .offset(
                x: merged ? pullOffset.width - 6 : pullOffset.width * 1.12,
                y: pullOffset.height * (merged ? 1.0 : 1.08)
            )
        }
        .contentShape(Rectangle())
        .background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: GlassRowFrameKey.self,
                    value: proxy.frame(in: .named("liquidRoot"))
                )
            }
        )
        .onPreferenceChange(GlassRowFrameKey.self) { frame in
            rowFrame = frame
        }
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named("liquidRoot"))
                .onChanged { value in
                    touchPoint = value.location

                    // 橡皮筋弹性牵拉（Pull Physics）
                    let dx = value.translation.width
                    let dy = value.translation.height
                    let dampedX = CGFloat(tanh(Double(dx) / 70.0) * 12.0)
                    let dampedY = CGFloat(tanh(Double(dy) / 70.0) * 10.0)

                    if !isPressing {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.72)) {
                        isPressing = true
                        isMerged = true
                        pullOffset = CGSize(width: dampedX, height: dampedY)
                    }
                }
                .onEnded { value in
                    // 只要手指未滑出过远，就触发打开网易云音乐
                    let expanded = rowFrame.insetBy(dx: -44, dy: -44)
                    let shouldTrigger = expanded.contains(value.location)

                    withAnimation(.spring(response: 0.36, dampingFraction: 0.66)) {
                        isPressing = false
                        pullOffset = .zero
                    }

                    if shouldTrigger {
                        triggerMusicLaunch()
                    } else {
                        withAnimation(.spring(response: 0.42, dampingFraction: 0.68)) {
                            isMerged = false
                        }
                    }
                }
        )
    }

    // MARK: - 触发融合完成动效并打开网易云音乐
    private func triggerMusicLaunch() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()

        withAnimation(.easeOut(duration: 0.2)) {
            isConfirmed = true
            isMerged = true
        }
        withAnimation(.easeOut(duration: 0.28)) {
            checkProgress = 1.0
        }

        openNeteaseMusic()

        // 1 秒后右侧播放水滴优雅分离复原
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.05) {
            withAnimation(.spring(response: 0.44, dampingFraction: 0.68)) {
                isConfirmed = false
                isMerged = false
                checkProgress = 0
            }
        }
    }

    private func openNeteaseMusic() {
        guard let url = URL(string: "orpheus://") else { return }
        UIApplication.shared.open(url, options: [:]) { success in
            DispatchQueue.main.async {
                if success {
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                } else {
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                    showOpenFailedAlert = true
                }
            }
        }
    }
}

#Preview {
    ContentView()
}
