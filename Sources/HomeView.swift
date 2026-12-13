import SwiftUI
import UIKit

/// 首页：统一采用蓝牙界面的纯黑背景与深灰蓝卡片结构
/// - 第一行：与蓝牙设备行同款结构的深灰蓝卡片，只保留「下班听歌」四个字
/// - 最底下一行：灰色小字 7 天循环倒计时（满 7 天自动重新计时）
struct HomeView: View {
    private let sevenDaysSeconds = 7 * 24 * 60 * 60
    @AppStorage("seven_day_origin_timestamp") private var originTimestamp: Double = 0
    @State private var now = Date()
    @State private var showOpenFailedAlert = false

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
            BLEPalette.background
                .ignoresSafeArea()

            VStack(spacing: 0) {
                // 第一行：与蓝牙设备卡片完全一致的结构和字体，只保留「下班听歌」四个字
                Button {
                    openNeteaseMusic()
                } label: {
                    HStack {
                        Text("下班听歌")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 16)
                    .background(BLEPalette.sectionCard)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(CardPressButtonStyle())
                .padding(.horizontal, 14)
                .padding(.top, 14)

                Spacer()

                // 最底下一行：一行灰色小字 7 天循环倒计时
                Text("倒计时 \(countdownText)")
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(BLEPalette.labelGray)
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

    private func openNeteaseMusic() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        // 方案 B：优先使用网易云小组件私人漫游/FM 协议，失败时依次兜底
        openFirstAvailableURL([
            "orpheuswidget://radio",
            "orpheus://radio",
            "orpheus://"
        ])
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

/// 轻快克制的卡片按压缩放回弹反馈
private struct CardPressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.975 : 1.0)
            .opacity(configuration.isPressed ? 0.86 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.75), value: configuration.isPressed)
    }
}
