import SwiftUI
import UIKit

struct ContentView: View {
    private let sevenDaysSeconds = 7 * 24 * 60 * 60

    @AppStorage("seven_day_origin_timestamp") private var originTimestamp: Double = 0
    @State private var now = Date()
    @State private var showOpenFailedAlert = false

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    private let themeColor = Color(red: 0.88, green: 0.14, blue: 0.20)

    /// 7 天循环倒计时剩余秒数（满 7 天自动重新计时）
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
            Color(.systemGroupedBackground)
                .ignoresSafeArea()

            VStack(spacing: 18) {
                // 第一行：下班听歌按钮
                ActionConfirmButton(
                    title: "下班听歌",
                    systemImage: "play.fill",
                    tint: themeColor,
                    action: openNeteaseMusic
                )
                .padding(.horizontal, 16)
                .padding(.top, 16)

                Spacer()

                // 最底下一行：灰色小字 7 天循环倒计时
                Text("倒计时 \(countdownText)")
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 16)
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
                        .frame(width: phase == .idle ? nil : 52, height: 52)
                        .frame(maxWidth: phase == .idle ? .infinity : 52)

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
        .frame(height: 54)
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
