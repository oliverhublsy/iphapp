import SwiftUI
import UIKit

struct ContentView: View {
    private let sevenDays: TimeInterval = 7 * 24 * 60 * 60

    @AppStorage("seven_day_target_timestamp") private var targetTimestamp: Double = 0
    @State private var now = Date()
    @State private var resetRotation: Double = 0
    @State private var showOpenFailedAlert = false

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    private let themeColor = Color(red: 0.88, green: 0.14, blue: 0.20)

    /// 剩余秒数
    private var remainingSeconds: TimeInterval {
        guard targetTimestamp > 0 else { return sevenDays }
        return max(0, targetTimestamp - now.timeIntervalSince1970)
    }

    /// 倒计时剩余比例 (0...1)
    private var progress: Double {
        min(1, max(0, remainingSeconds / sevenDays))
    }

    /// 剩余时间不足 24 小时切换提醒色
    private var ringColor: Color {
        remainingSeconds < 24 * 60 * 60 ? .orange : themeColor
    }

    private var formattedCountdown: (days: Int, clock: String) {
        let total = Int(remainingSeconds)
        let days = total / 86_400
        let hours = (total % 86_400) / 3_600
        let minutes = (total % 3_600) / 60
        let seconds = total % 60
        return (days, String(format: "%02d:%02d:%02d", hours, minutes, seconds))
    }

    var body: some View {
        ZStack {
            Color(.systemGroupedBackground)
                .ignoresSafeArea()

            VStack(spacing: 36) {
                Spacer()

                // 7 天倒计时环
                countdownRing

                // 下班听歌按钮（无标题、无小字）
                ActionConfirmButton(
                    title: "下班听歌",
                    systemImage: "play.fill",
                    tint: themeColor,
                    action: openNeteaseMusic
                )
                .padding(.horizontal, 28)

                Spacer()
            }
        }
        .onAppear {
            if targetTimestamp <= 0 {
                targetTimestamp = Date().timeIntervalSince1970 + sevenDays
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

    // MARK: - 7 天倒计时圆环
    private var countdownRing: some View {
        let time = formattedCountdown

        return ZStack {
            // 底部轨道环
            Circle()
                .stroke(Color.primary.opacity(0.08), lineWidth: 14)

            // 进度环
            Circle()
                .trim(from: 0, to: progress)
                .stroke(
                    ringColor,
                    style: StrokeStyle(lineWidth: 14, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.3), value: progress)

            // 倒计时数字 + 重置按钮
            VStack(spacing: 8) {
                Text("\(time.days)天")
                    .font(.system(size: 46, weight: .bold, design: .rounded))
                    .monospacedDigit()

                Text(time.clock)
                    .font(.system(size: 22, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)

                Button {
                    resetCountdown()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(resetRotation))
                        .frame(width: 36, height: 36)
                        .background(Color(.tertiarySystemGroupedBackground))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(.top, 6)
            }
        }
        .frame(width: 240, height: 240)
        .padding(28)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
    }

    // MARK: - 重置 7 天倒计时
    private func resetCountdown() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.72)) {
            resetRotation -= 360
            targetTimestamp = Date().timeIntervalSince1970 + sevenDays
            now = Date()
        }
    }

    // MARK: - 直接打开网易云音乐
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

// MARK: - 精致交互：完成反馈按钮（点击收缩 -> 一笔画对勾 -> 粒子迸发）
struct ActionConfirmButton: View {
    let title: String
    let systemImage: String
    let tint: Color
    let action: () -> Void

    private enum Phase {
        case idle, compacting, checked
    }

    @State private var phase: Phase = .idle
    @State private var checkProgress: CGFloat = 0
    @State private var particleBurst = false

    var body: some View {
        ZStack {
            // 粒子迸发层
            ForEach(0..<10, id: \.self) { index in
                let angle = Double(index) * (.pi * 2 / 10)
                Circle()
                    .fill(tint.opacity(particleBurst ? 0 : 0.85))
                    .frame(width: 6, height: 6)
                    .offset(
                        x: particleBurst ? CGFloat(cos(angle) * 44) : 0,
                        y: particleBurst ? CGFloat(sin(angle) * 44) : 0
                    )
                    .scaleEffect(particleBurst ? 0.5 : 1.1)
            }

            Button {
                trigger()
            } label: {
                ZStack {
                    Capsule(style: .continuous)
                        .fill(tint)
                        .frame(width: phase == .idle ? nil : 56, height: 56)
                        .frame(maxWidth: phase == .idle ? .infinity : 56)

                    if phase == .idle {
                        HStack(spacing: 8) {
                            Image(systemName: systemImage)
                            Text(title)
                        }
                        .font(.headline)
                        .foregroundStyle(.white)
                    } else if phase == .compacting {
                        ProgressView()
                            .tint(.white)
                    } else {
                        CheckmarkShape()
                            .trim(from: 0, to: checkProgress)
                            .stroke(
                                Color.white,
                                style: StrokeStyle(lineWidth: 3.2, lineCap: .round, lineJoin: .round)
                            )
                            .frame(width: 22, height: 22)
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(phase != .idle)
        }
        .frame(height: 58)
    }

    private func trigger() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()

        withAnimation(.spring(response: 0.25, dampingFraction: 0.72)) {
            phase = .compacting
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
            withAnimation(.easeOut(duration: 0.18)) {
                phase = .checked
            }
            withAnimation(.easeOut(duration: 0.26)) {
                checkProgress = 1
            }
            withAnimation(.easeOut(duration: 0.35)) {
                particleBurst = true
            }
            action()
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.78)) {
                phase = .idle
                checkProgress = 0
                particleBurst = false
            }
        }
    }
}

struct CheckmarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.15, y: rect.midY + rect.height * 0.05))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.42, y: rect.maxY - rect.height * 0.15))
        path.addLine(to: CGPoint(x: rect.maxX - rect.width * 0.12, y: rect.minY + rect.height * 0.18))
        return path
    }
}

#Preview {
    ContentView()
}
