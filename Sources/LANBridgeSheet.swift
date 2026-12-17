import SwiftUI
import UIKit

/// Windows ↔ iPhone 局域网极速传字 / 传蓝牙 HEX 数据包交互面板
struct LANBridgeSheet: View {
    @ObservedObject var server: LANBridgeServer
    @ObservedObject var bluetoothManager: BluetoothManager
    @Environment(\.dismiss) private var dismiss

    @State private var phoneInputText = ""
    @State private var toastText: String? = nil

    var body: some View {
        NavigationStack {
            ZStack {
                BLEPalette.background.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 14) {
                        // 1. 服务开关与局域网访问地址卡片
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                HStack(spacing: 8) {
                                    Circle()
                                        .fill(server.isRunning ? Color.green : BLEPalette.labelGray)
                                        .frame(width: 9, height: 9)
                                    Text("局域网 HTTP 传字服务")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.white)
                                }
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { server.isRunning },
                                    set: { enabled in
                                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                        if enabled {
                                            server.bluetoothManager = bluetoothManager
                                            server.start()
                                        } else {
                                            server.stop()
                                        }
                                    }
                                ))
                                .labelsHidden()
                                .tint(Color.green)
                            }

                            Text(server.statusText)
                                .font(.caption)
                                .foregroundStyle(BLEPalette.labelGray)

                            if server.isRunning && !server.serverURLText.isEmpty {
                                HStack {
                                    Text(server.serverURLText)
                                        .font(.system(size: 15, weight: .bold, design: .monospaced))
                                        .foregroundStyle(BLEPalette.accentBlue)
                                        .textSelection(.enabled)
                                    Spacer()
                                    Button {
                                        UIPasteboard.general.string = server.serverURLText
                                        showToast("已复制局域网地址")
                                    } label: {
                                        Text("复制")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(BLEPalette.accentBlue)
                                            .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(10)
                                .background(BLEPalette.innerCard)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                        }
                        .padding(14)
                        .background(BLEPalette.sectionCard)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                        // 2. 从 iPhone 发送文字或剪贴板到 Windows 浏览器
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("从 iPhone 发给电脑")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                Spacer()
                                Button {
                                    if let clip = UIPasteboard.general.string, !clip.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        server.sendFromPhone(text: clip, title: "iPhone 剪贴板")
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        showToast("已推送剪贴板到电脑网页")
                                    } else {
                                        showToast("剪贴板为空")
                                    }
                                } label: {
                                    Text("一键发剪贴板")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(BLEPalette.accentBlue)
                                }
                                .buttonStyle(.plain)
                            }

                            HStack(spacing: 8) {
                                TextField("输入文字发给电脑浏览器...", text: $phoneInputText)
                                    .font(.subheadline)
                                    .foregroundStyle(.white)
                                    .padding(10)
                                    .background(BLEPalette.innerCard)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                                Button {
                                    let trimmed = phoneInputText.trimmingCharacters(in: .whitespacesAndNewlines)
                                    guard !trimmed.isEmpty else { return }
                                    server.sendFromPhone(text: trimmed)
                                    phoneInputText = ""
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    showToast("已发送到电脑网页")
                                } label: {
                                    Text("发送")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 14)
                                        .frame(height: 38)
                                        .background(BLEPalette.accentBlue)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(14)
                        .background(BLEPalette.sectionCard)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                        if let toastText {
                            Text(toastText)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(Color.green)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Color.green.opacity(0.14))
                                .clipShape(Capsule())
                        }

                        // 3. 实时互传记录列表
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("互传记录 (\(server.messages.count))")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                Spacer()
                                if !server.messages.isEmpty {
                                    Button("清空") {
                                        server.clearMessages()
                                    }
                                    .font(.caption)
                                    .foregroundStyle(BLEPalette.labelGray)
                                }
                            }

                            if server.messages.isEmpty {
                                Text("在 Windows 浏览器打开上方地址即可发送文字、链接，或直接写入蓝牙 HEX 数据包。")
                                    .font(.caption)
                                    .foregroundStyle(BLEPalette.labelGray)
                                    .padding(.vertical, 8)
                            } else {
                                ForEach(server.messages) { msg in
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack {
                                            Text(msg.fromPC ? "PC → 手机" : "手机 → PC")
                                                .font(.system(size: 10, weight: .bold))
                                                .foregroundStyle(msg.fromPC ? BLEPalette.accentBlue : Color.green)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background((msg.fromPC ? BLEPalette.accentBlue : Color.green).opacity(0.16))
                                                .clipShape(Capsule())
                                            Text(msg.title)
                                                .font(.caption.weight(.medium))
                                                .foregroundStyle(.white.opacity(0.85))
                                                .lineLimit(1)
                                            Spacer()
                                            Text(msg.timestamp)
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(BLEPalette.labelGray)
                                        }

                                        Text(msg.content)
                                            .font(.caption.monospaced())
                                            .foregroundStyle(.white)
                                            .textSelection(.enabled)

                                        HStack(spacing: 10) {
                                            Button {
                                                UIPasteboard.general.string = msg.content
                                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                                showToast("已复制到剪贴板")
                                            } label: {
                                                Label("复制内容", systemImage: "doc.on.doc")
                                                    .font(.caption2.weight(.semibold))
                                                    .foregroundStyle(BLEPalette.accentBlue)
                                            }
                                            .buttonStyle(.plain)

                                            if let url = URL(string: msg.content),
                                               let scheme = url.scheme?.lowercased(),
                                               (scheme == "http" || scheme == "https") {
                                                Button {
                                                    UIApplication.shared.open(url)
                                                } label: {
                                                    Label("打开链接", systemImage: "safari")
                                                        .font(.caption2.weight(.semibold))
                                                        .foregroundStyle(Color.green)
                                                }
                                                .buttonStyle(.plain)
                                            }
                                        }
                                    }
                                    .padding(10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(BLEPalette.innerCard)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                            }
                        }
                        .padding(14)
                        .background(BLEPalette.sectionCard)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .padding(14)
                }
            }
            .navigationTitle("Windows 局域网传字")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear {
                server.bluetoothManager = bluetoothManager
                if !server.isRunning {
                    server.start()
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func showToast(_ text: String) {
        withAnimation(.easeOut(duration: 0.2)) {
            toastText = text
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            if toastText == text {
                withAnimation(.easeOut(duration: 0.2)) {
                    toastText = nil
                }
            }
        }
    }
}
