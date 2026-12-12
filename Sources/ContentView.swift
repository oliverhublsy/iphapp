import SwiftUI
import UIKit

/// 预设的网易云音乐跳转协议选项
struct MusicLaunchPreset: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    let urlString: String
}

struct ContentView: View {
    // 常用直达协议预设（可在界面上切换或自定义）
    private let presets: [MusicLaunchPreset] = [
        MusicLaunchPreset(
            id: "songrcmd",
            title: "每日推荐（orpheus）",
            subtitle: "尝试直达每日推荐",
            urlString: "orpheus://songrcmd"
        ),
        MusicLaunchPreset(
            id: "widget_songrcmd",
            title: "每日推荐（widget）",
            subtitle: "小组件直达协议",
            urlString: "orpheuswidget://songrcmd"
        ),
        MusicLaunchPreset(
            id: "universal",
            title: "每日推荐（官方链接）",
            subtitle: "通过官方通用链接唤起 App",
            urlString: "https://music.163.com/m/atml/recommend.html"
        ),
        MusicLaunchPreset(
            id: "home",
            title: "仅打开网易云音乐",
            subtitle: "基础唤醒协议",
            urlString: "orpheus://"
        )
    ]

    @AppStorage("netease_custom_scheme") private var targetURLString = "orpheus://songrcmd"
    @State private var statusMessage = "点击下方按钮直达网易云音乐"
    @State private var launchSuccess: Bool? = nil
    @State private var showPresets = false
    @State private var showDeviceInfo = false
    @State private var now = Date()

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var buildInfo: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "v\(version) (\(build))"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    // 主功能卡片：网易云音乐每日推荐直达
                    musicHeroCard

                    // 叠卡展开：切换协议预设 / 自定义 URL
                    presetDeckCard

                    // 设备信息（可折叠）
                    deviceInfoCard
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("HelloiPhone")
            .onReceive(timer) { now = $0 }
        }
    }

    // MARK: - 主卡片
    private var musicHeroCard: some View {
        VStack(spacing: 16) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.91, green: 0.16, blue: 0.22),
                                    Color(red: 0.78, green: 0.08, blue: 0.16)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 56, height: 56)
                    Image(systemName: "music.note.list")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("网易云音乐 · 每日推荐")
                        .font(.headline)
                    Text(targetURLString)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
            }

            // 完成反馈按钮（点击收缩 -> 一笔画对勾 -> 粒子迸发）
            ActionConfirmButton(
                title: "打开每日推荐",
                systemImage: "play.fill",
                tint: Color(red: 0.88, green: 0.14, blue: 0.20),
                action: openNeteaseMusic
            )

            // 状态反馈
            HStack(spacing: 6) {
                if let launchSuccess {
                    Image(systemName: launchSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(launchSuccess ? .green : .orange)
                }
                Text(statusMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer()
            }
        }
        .padding(18)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    // MARK: - 叠卡展开：协议选择与自定义
    private var presetDeckCard: some View {
        VStack(spacing: 0) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) {
                    showPresets.toggle()
                }
            } label: {
                HStack {
                    Label("跳转协议设置", systemImage: "slider.horizontal.3")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    Spacer()
                    Text(showPresets ? "收起" : "切换 / 自定义")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(showPresets ? 180 : 0))
                }
                .padding(16)
            }
            .buttonStyle(.plain)

            if showPresets {
                Divider().padding(.horizontal, 16)

                VStack(spacing: 10) {
                    ForEach(Array(presets.enumerated()), id: \.element.id) { index, preset in
                        let isSelected = targetURLString == preset.urlString
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            withAnimation(.easeOut(duration: 0.2)) {
                                targetURLString = preset.urlString
                                statusMessage = "已切换到「\(preset.title)」"
                                launchSuccess = nil
                            }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(preset.title)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.primary)
                                    Text("\(preset.subtitle) · \(preset.urlString)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                if isSelected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(Color(red: 0.88, green: 0.14, blue: 0.20))
                                }
                            }
                            .padding(12)
                            .background(
                                isSelected
                                    ? Color(red: 0.88, green: 0.14, blue: 0.20).opacity(0.08)
                                    : Color(.tertiarySystemGroupedBackground)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                        .animation(
                            .spring(response: 0.28, dampingFraction: 0.8).delay(Double(index) * 0.03),
                            value: showPresets
                        )
                    }

                    // 自定义 URL 输入框（支持直接输入或粘贴任意协议）
                    VStack(alignment: .leading, spacing: 6) {
                        Text("自定义协议地址（可直接修改）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("例如：orpheus://songrcmd", text: $targetURLString)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.footnote.monospaced())
                            .padding(10)
                            .background(Color(.tertiarySystemGroupedBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .padding(.top, 4)
                }
                .padding(16)
            }
        }
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - 设备信息卡片
    private var deviceInfoCard: some View {
        VStack(spacing: 0) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                    showDeviceInfo.toggle()
                }
            } label: {
                HStack {
                    Label("设备信息", systemImage: "iphone")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    Spacer()
                    Text(buildInfo)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(showDeviceInfo ? 180 : 0))
                }
                .padding(16)
            }
            .buttonStyle(.plain)

            if showDeviceInfo {
                Divider().padding(.horizontal, 16)
                VStack(spacing: 10) {
                    infoRow("设备", value: UIDevice.current.model)
                    infoRow("系统", value: "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)")
                    infoRow("当前时间", value: now.formatted(date: .omitted, time: .standard))
                }
                .padding(16)
            }
        }
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func infoRow(_ label: String, value: String) -> some View {
        HStack {
            Text(label).font(.footnote).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.footnote.monospacedDigit())
        }
    }

    // MARK: - 唤醒网易云音乐
    private func openNeteaseMusic() {
        let trimmed = targetURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), !trimmed.isEmpty else {
            launchSuccess = false
            statusMessage = "协议地址格式无效，请检查输入"
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return
        }

        UIApplication.shared.open(url, options: [:]) { success in
            DispatchQueue.main.async {
                if success {
                    launchSuccess = true
                    statusMessage = "已请求打开网易云音乐"
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                } else {
                    launchSuccess = false
                    statusMessage = "未能打开，请确认已安装网易云音乐或更换下方协议"
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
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

        // 恢复按钮状态，方便再次点击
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
