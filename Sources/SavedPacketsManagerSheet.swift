import SwiftUI
import CoreBluetooth
import UIKit

/// 跨通道定时发送进行中提示条（例如在 FFF1 开启定时发送后切到 FFF2 查看接收数据时显示）
struct ActiveScheduledSendBanner: View {
    @ObservedObject var manager: BluetoothManager

    var body: some View {
        let targetUUID = manager.scheduledTargetCharacteristicUUID?.uuidString ?? "-"
        let isWaiting = manager.scheduledStartDate != nil

        HStack(spacing: 10) {
            ProgressView()
                .tint(isWaiting ? Color.orange : Color.green)
                .scaleEffect(0.8)

            VStack(alignment: .leading, spacing: 2) {
                Text("后台定时发送中 · 通道 \(targetUUID)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                if !manager.scheduledStatusText.isEmpty {
                    Text(manager.scheduledStatusText)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.78))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                manager.stopScheduledSending(reason: "已手动停止定时发送")
            } label: {
                Text("停止")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.red.opacity(0.85))
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background((isWaiting ? Color.orange : Color.green).opacity(0.16))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke((isWaiting ? Color.orange : Color.green).opacity(0.45), lineWidth: 0.8)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// 蓝牙首页左上角「数据包」独立管理面板：无需先连接设备即可添加、编辑、删除数据包及预设发送顺序
struct SavedPacketsManagerSheet: View {
    @ObservedObject var manager: BluetoothManager
    @ObservedObject var lanBridge: LANBridgeServer
    @Environment(\.dismiss) private var dismiss

    @State private var showAddSheet = false
    @State private var showLANBridge = false
    @State private var editingPacket: SavedBLEPacket? = nil

    var body: some View {
        NavigationStack {
            ZStack {
                BLEPalette.background.ignoresSafeArea()

                if manager.savedPackets.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "tray")
                            .font(.system(size: 36))
                            .foregroundStyle(BLEPalette.labelGray)
                        Text("暂无常用数据包")
                            .font(.headline)
                            .foregroundStyle(.white)
                        Text("点击右上角「+」提前添加常用 HEX / UTF-8 数据包，连接设备后可直接一键发送或定时按序发送。")
                            .font(.footnote)
                            .foregroundStyle(BLEPalette.labelGray)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                    }
                } else {
                    ScrollView {
                        VStack(spacing: 10) {
                            HStack {
                                Text("共 \(manager.savedPackets.count) 个数据包 · 已勾选定时队列 \(manager.scheduledPacketIDs.count) 个")
                                    .font(.caption)
                                    .foregroundStyle(BLEPalette.labelGray)
                                Spacer()
                                if !manager.scheduledPacketIDs.isEmpty {
                                    Button("清空勾选") {
                                        manager.clearScheduledPackets()
                                    }
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(BLEPalette.accentBlue)
                                }
                            }
                            .padding(.horizontal, 4)

                            ForEach(manager.savedPackets) { packet in
                                packetRow(packet)
                            }
                        }
                        .padding(14)
                    }
                }
            }
            .navigationTitle("常用数据包管理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        showLANBridge = true
                    } label: {
                        Image(systemName: "desktopcomputer.and.arrow.down")
                            .foregroundStyle(lanBridge.isRunning ? Color.green : BLEPalette.accentBlue)
                    }

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        showAddSheet = true
                    } label: {
                        Image(systemName: "plus")
                            .fontWeight(.semibold)
                    }
                }
            }
            .sheet(isPresented: $showLANBridge) {
                LANBridgeSheet(server: lanBridge, bluetoothManager: manager)
            }
            .sheet(isPresented: $showAddSheet) {
                PacketEditorSheet(mode: .add) { name, payload, isHex, checksum in
                    manager.addSavedPacket(name: name, payload: payload, isHex: isHex, checksumMode: checksum)
                }
            }
            .sheet(item: $editingPacket) { packet in
                PacketEditorSheet(mode: .edit(packet)) { name, payload, isHex, checksum in
                    manager.updateSavedPacket(id: packet.id, name: name, payload: payload, isHex: isHex, checksumMode: checksum)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func packetRow(_ packet: SavedBLEPacket) -> some View {
        let order = manager.scheduledOrder(for: packet.id)

        return HStack(spacing: 10) {
            // 勾选加入定时按序队列
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                manager.toggleScheduledPacket(packet.id)
            } label: {
                if let order {
                    Text("\(order)")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .frame(width: 24, height: 24)
                        .background(BLEPalette.accentBlue)
                        .clipShape(Circle())
                } else {
                    Circle()
                        .stroke(BLEPalette.labelGray.opacity(0.6), lineWidth: 1.5)
                        .frame(width: 24, height: 24)
                }
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(packet.isHex ? "HEX" : "UTF-8")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(packet.isHex ? Color.orange : BLEPalette.accentBlue)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background((packet.isHex ? Color.orange : BLEPalette.accentBlue).opacity(0.16))
                        .clipShape(Capsule())

                    if packet.checksumMode != .none {
                        Text(packet.checksumMode.shortBadge)
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(Color.green)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.16))
                            .clipShape(Capsule())
                    }

                    Text(packet.displayTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }

                Text(packet.payload)
                    .font(.caption.monospaced())
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(2)
            }

            Spacer(minLength: 6)

            // 编辑按钮
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                editingPacket = packet
            } label: {
                Image(systemName: "pencil")
                    .font(.subheadline)
                    .foregroundStyle(BLEPalette.accentBlue)
                    .frame(width: 30, height: 30)
                    .background(BLEPalette.accentBlue.opacity(0.14))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)

            // 删除按钮
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                manager.deleteSavedPacket(packet)
            } label: {
                Image(systemName: "trash")
                    .font(.subheadline)
                    .foregroundStyle(Color.red.opacity(0.9))
                    .frame(width: 30, height: 30)
                    .background(Color.red.opacity(0.14))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(BLEPalette.sectionCard)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct PacketEditorSheet: View {
    enum Mode {
        case add
        case edit(SavedBLEPacket)
    }

    let mode: Mode
    let onSave: (String, String, Bool, BLEChecksumMode) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String = ""
    @State private var payload: String = ""
    @State private var isHex: Bool = true
    @State private var checksumMode: BLEChecksumMode = .none
    @State private var errorText: String? = nil

    var body: some View {
        NavigationStack {
            ZStack {
                BLEPalette.background.ignoresSafeArea()

                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("数据包名称（可选）")
                            .font(.caption)
                            .foregroundStyle(BLEPalette.labelGray)
                        TextField("例如：查询电量 / 心跳包", text: $name)
                            .font(.subheadline)
                            .foregroundStyle(.white)
                            .padding(12)
                            .background(BLEPalette.sectionCard)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    Picker("格式", selection: $isHex) {
                        Text("HEX").tag(true)
                        Text("UTF-8").tag(false)
                    }
                    .pickerStyle(.segmented)

                    VStack(alignment: .leading, spacing: 6) {
                        Text(isHex ? "HEX 内容（例如 A5 5A 01 02）" : "UTF-8 文本内容")
                            .font(.caption)
                            .foregroundStyle(BLEPalette.labelGray)
                        TextField(isHex ? "AA BB 01 02" : "AT+STATUS", text: $payload, axis: .vertical)
                            .lineLimit(3...6)
                            .font(.system(size: 14, design: .monospaced))
                            .foregroundStyle(.white)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(12)
                            .background(BLEPalette.sectionCard)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    HStack {
                        Text("发包自动追加校验码")
                            .font(.caption)
                            .foregroundStyle(BLEPalette.labelGray)
                        Spacer()
                        Picker("校验码", selection: $checksumMode) {
                            ForEach(BLEChecksumMode.allCases) { m in
                                Text(m.displayName).tag(m)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(checksumMode == .none ? BLEPalette.labelGray : Color.orange)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(BLEPalette.sectionCard)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                    if let errorText {
                        Text(errorText)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    Spacer()
                }
                .padding(16)
            }
            .navigationTitle(isEditMode ? "编辑数据包" : "新增数据包")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") { save() }
                        .fontWeight(.semibold)
                }
            }
            .onAppear {
                if case .edit(let p) = mode {
                    name = p.name
                    payload = p.payload
                    isHex = p.isHex
                    checksumMode = p.checksumMode
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var isEditMode: Bool {
        if case .edit = mode { return true }
        return false
    }

    private func save() {
        let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorText = "数据包内容不能为空"
            return
        }
        if isHex && BLEFormatting.data(fromHex: trimmed) == nil {
            errorText = "HEX 格式无效，请输入偶数位十六进制字符"
            return
        }
        onSave(name, trimmed, isHex, checksumMode)
        dismiss()
    }
}
