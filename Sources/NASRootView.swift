import AVKit
import Photos
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct NASRootView: View {
    @ObservedObject var nasClient: NASClient
    @ObservedObject var photoBackup: PhotoBackupManager
    @ObservedObject var bluetoothManager: BluetoothManager
    @ObservedObject var trackManager: TrackManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var subTab: NASSubTab = .overview
    @State private var refreshAngle = 0.0
    @State private var showSettings = false
    @State private var loginPassword = ""
    @State private var loginError: String?

    var body: some View {
        NavigationStack {
            ZStack {
                BLEPalette.background.ignoresSafeArea()

                if !nasClient.isAuthenticated {
                    loginGateView
                } else {
                    VStack(spacing: 10) {
                        Picker("功能", selection: $subTab) {
                            ForEach(NASSubTab.allCases) { tab in
                                Text(tab.rawValue).tag(tab)
                            }
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal, 14)
                        .padding(.top, 6)

                        switch subTab {
                        case .overview:
                            NASOverviewPanel(
                                nasClient: nasClient,
                                bluetoothManager: bluetoothManager,
                                trackManager: trackManager
                            )
                        case .photos:
                            NASPhotosPanel(
                                nasClient: nasClient,
                                photoBackup: photoBackup
                            )
                        case .docs:
                            NASDocsPanel(nasClient: nasClient)
                        }
                    }
                }
            }
            .navigationTitle("个人云 NAS")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    // 保留系统共用外框，每个 Button 独立处理按压反馈。
                    HStack(spacing: 0) {
                        if nasClient.isAuthenticated {
                            Button {
                                refreshAngle += 360
                                Task { await nasClient.refreshStatus() }
                            } label: {
                                Image(systemName: "arrow.clockwise")
                                    .rotationEffect(.degrees(refreshAngle))
                                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.55), value: refreshAngle)
                            }
                            .buttonStyle(NASRefreshButtonStyle())
                            .accessibilityLabel("刷新")
                        }

                        Button {
                            showSettings = true
                        } label: {
                            Image(systemName: "gearshape.fill")
                        }
                        .buttonStyle(NASSettingsButtonStyle())
                        .accessibilityLabel("设置")
                    }
                }
            }
            .sheet(isPresented: $showSettings) {
                NASSettingsSheet(nasClient: nasClient, photoBackup: photoBackup)
            }
            .task {
                if nasClient.isAuthenticated {
                    await nasClient.refreshStatus()
                }
            }
        }
    }

    private var loginGateView: some View {
        ScrollView {
            VStack(spacing: 16) {
                VStack(spacing: 8) {
                    Image(systemName: "server.rack")
                        .font(.system(size: 42))
                        .foregroundStyle(BLEPalette.accentBlue)
                    Text("连接香橙派个人服务器")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.white)
                    Text("同步 Markdown / Word 文档、备份 iPhone 相册释放手机空间")
                        .font(.caption)
                        .foregroundStyle(BLEPalette.labelGray)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 24)

                VStack(alignment: .leading, spacing: 12) {
                    Text("服务器地址")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BLEPalette.labelGray)
                    TextField(NASClient.publicDomainURL, text: $nasClient.serverURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(11)
                        .background(BLEPalette.innerCard)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .foregroundStyle(.white)

                    HStack(spacing: 8) {
                        Button("公网域名") {
                            nasClient.serverURL = NASClient.publicDomainURL
                        }
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.08))
                        .clipShape(Capsule())

                        Button("局域网 IP") {
                            nasClient.serverURL = NASClient.lanDefaultURL
                        }
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.08))
                        .clipShape(Capsule())

                        Button("mDNS 域名") {
                            nasClient.serverURL = NASClient.mdnsDefaultURL
                        }
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.08))
                        .clipShape(Capsule())
                    }
                    .foregroundStyle(BLEPalette.accentBlue)

                    Text("访问密码")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BLEPalette.labelGray)
                    SecureField("请输入服务器密码", text: $loginPassword)
                        .padding(11)
                        .background(BLEPalette.innerCard)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .foregroundStyle(.white)

                    if let loginError {
                        Text(loginError)
                            .font(.caption)
                            .foregroundStyle(Color.red)
                    }

                    Button {
                        Task {
                            loginError = nil
                            do {
                                try await nasClient.login(password: loginPassword)
                                loginPassword = ""
                            } catch {
                                loginError = error.localizedDescription
                            }
                        }
                    } label: {
                        HStack {
                            if nasClient.isBusy {
                                ProgressView().tint(.white)
                            }
                            Text("连接并登录")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(BLEPalette.accentBlue)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .disabled(loginPassword.isEmpty || nasClient.isBusy)
                }
                .padding(16)
                .background(BLEPalette.sectionCard)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .padding(16)
        }
    }
}

private struct NASRefreshButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        let animatePress = pressed && !reduceMotion
        return configuration.label
            .scaleEffect(animatePress ? 0.80 : 1)
            .frame(width: 44, height: 44)
            .background {
                Circle()
                    .fill(BLEPalette.accentBlue.opacity(pressed ? 0.38 : 0))
                    .frame(width: 36, height: 36)
            }
            .contentShape(Rectangle())
            .animation(pressed || reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.68), value: pressed)
    }
}

private struct NASSettingsButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        return configuration.label
            .scaleEffect(pressed ? 1.20 : 1)
            .animation(pressed || reduceMotion ? nil : .easeOut(duration: 0.12), value: pressed)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
}

// MARK: - 1. 总览面板
private struct NASOverviewPanel: View {
    @ObservedObject var nasClient: NASClient
    @ObservedObject var bluetoothManager: BluetoothManager
    @ObservedObject var trackManager: TrackManager

    @State private var backups: [NASBackupItem] = []
    @State private var showAllBackups = false
    @State private var backupToast: (text: String, isError: Bool)?
    @State private var backupListError: String?
    @State private var wolToast: String?
    @State private var wolToastIsError = false
    @State private var wakingDeviceIDs: Set<String> = []
    @State private var showWOLDeviceSheet = false
    @State private var editingWOLDevice: NASWOLDevice?

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                // 服务器状态卡
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("香橙派 Zero 3 状态", systemImage: "cpu")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                        Spacer()
                        if let st = nasClient.status {
                            Text(st.storage_backend)
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background((st.storage_backend == "SSD" ? Color.green : Color.orange).opacity(0.22))
                                .foregroundStyle(st.storage_backend == "SSD" ? Color.green : Color.orange)
                                .clipShape(Capsule())
                        }
                    }

                    if let st = nasClient.status {
                        let usedRatio = st.disk.total_bytes > 0
                            ? Double(st.disk.used_bytes) / Double(st.disk.total_bytes)
                            : 0

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("存储空间 (\(st.storage_backend))")
                                    .font(.caption)
                                    .foregroundStyle(BLEPalette.labelGray)
                                Spacer()
                                Text("\(nasFormatBytes(st.disk.used_bytes)) / \(nasFormatBytes(st.disk.total_bytes))")
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.white)
                            }
                            ProgressView(value: min(1.0, usedRatio))
                                .tint(BLEPalette.accentBlue)
                        }

                        HStack(spacing: 12) {
                            metricBadge(title: "CPU", value: String(format: "%.0f%% · %.1f°C", st.cpu_percent, st.cpu_temp_c))
                            metricBadge(title: "内存", value: "\(st.memory.used_mb)/\(st.memory.total_mb)MB")
                            metricBadge(title: "媒体库", value: "\(st.counts.docs)文档 · \(st.counts.photos)图")
                        }

                        if st.storage_backend != "SSD" && !st.external_disks.isEmpty {
                            Text("检测到新接入的 USB 固态硬盘，请在电脑浏览器打开 \(nasClient.normalizedBaseURL) 一键迁移数据到 SSD。")
                                .font(.caption2)
                                .foregroundStyle(Color.orange)
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.orange.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    } else {
                        Text(nasClient.lastError ?? "正在同步服务器硬件状态...")
                            .font(.caption)
                            .foregroundStyle(BLEPalette.labelGray)
                    }
                }
                .padding(14)
                .background(BLEPalette.sectionCard)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                // 远程一键开机 (WOL) 与 EasyTier 组网状态
                wolPowerCard

                // XiaoO App 配置云端备份
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("XiaoO 配置与牧场/轨迹云备份")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                        Spacer()
                        Button("刷新") {
                            Task {
                                await nasClient.syncTrackBackups()
                                await loadBackups()
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(BLEPalette.accentBlue)
                    }

                    Button {
                        Task { await uploadCurrentAppBackup() }
                    } label: {
                        Label("一键备份蓝牙/轨迹/牧场配置到香橙派", systemImage: "icloud.and.arrow.up.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(BLEPalette.accentBlue)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    if let backupToast {
                        Text(backupToast.text)
                            .font(.caption2)
                            .foregroundStyle(backupToast.isError ? Color.orange : Color.green)
                    }

                    if let issue = nasClient.trackBackupIssue {
                        Text(issue)
                            .font(.caption2)
                            .foregroundStyle(Color.orange)
                    }
                    backupHistory
                }
                .padding(14)
                .background(BLEPalette.sectionCard)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .padding(14)
        }
        .task(id: nasClient.lastUploadedBackup) {
            await loadBackups()
        }
        .task {
            await nasClient.refreshWOLDevices()
        }
        .sheet(isPresented: $showWOLDeviceSheet) {
            NASWOLDeviceEditorSheet(nasClient: nasClient, existingDevice: editingWOLDevice)
        }
    }

    private var wolPowerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label("远程一键开机 (WOL)", systemImage: "power.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Spacer()
                if let mesh = nasClient.easyTierStatus {
                    Text(mesh.running ? "EasyTier \(mesh.peers.count)对端" : "EasyTier未运行")
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background((mesh.running ? Color.green : Color.orange).opacity(0.20))
                        .foregroundStyle(mesh.running ? Color.green : Color.orange)
                        .clipShape(Capsule())
                }
                Button {
                    Task { await nasClient.refreshWOLDevices() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BLEPalette.accentBlue)
                }
                Button {
                    editingWOLDevice = nil
                    showWOLDeviceSheet = true
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(BLEPalette.accentBlue)
                }
            }

            if let wolToast {
                HStack(spacing: 6) {
                    Image(systemName: wolToastIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.caption2)
                    Text(wolToast)
                        .font(.caption2)
                        .lineLimit(2)
                }
                .foregroundStyle(wolToastIsError ? Color.red : Color.green)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background((wolToastIsError ? Color.red : Color.green).opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            if let wolErr = nasClient.wolError, nasClient.wolDevices.isEmpty {
                Text("WOL 状态加载失败：\(wolErr)")
                    .font(.caption)
                    .foregroundStyle(Color.orange)
            } else if nasClient.wolDevices.isEmpty {
                Text("暂无已配置的 WOL 设备，点右上角 + 添加。")
                    .font(.caption)
                    .foregroundStyle(BLEPalette.labelGray)
            } else {
                ForEach(nasClient.wolDevices) { dev in
                    let isWaking = wakingDeviceIDs.contains(dev.id)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(dev.name)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                Text("MAC \(dev.mac)")
                                    .font(.system(size: 10).monospaced())
                                    .foregroundStyle(BLEPalette.labelGray)
                                HStack(spacing: 8) {
                                    if !dev.ip.isEmpty {
                                        Text("LAN \(dev.ip)")
                                            .font(.system(size: 10).monospaced())
                                            .foregroundStyle(BLEPalette.labelGray)
                                    }
                                    if !dev.easytier_ip.isEmpty {
                                        Text("串流 \(dev.easytier_ip)")
                                            .font(.system(size: 10).monospaced())
                                            .foregroundStyle(BLEPalette.labelGray)
                                    }
                                }
                            }
                            Spacer()
                            HStack(spacing: 5) {
                                statusChip(
                                    text: dev.online ? "局域网在线" : "已关机/休眠",
                                    color: dev.online ? .green : .orange
                                )
                                if !dev.easytier_ip.isEmpty {
                                    statusChip(
                                        text: dev.mesh_online
                                            ? (dev.mesh_lat_ms.isEmpty ? "组网在线" : "组网 \(dev.mesh_lat_ms)ms")
                                            : "组网离线",
                                        color: dev.mesh_online ? .green : .gray
                                    )
                                }
                            }
                        }

                        HStack(spacing: 8) {
                            Button {
                                Task { await triggerWake(dev) }
                            } label: {
                                HStack(spacing: 6) {
                                    if isWaking {
                                        ProgressView()
                                            .scaleEffect(0.75)
                                            .tint(.white)
                                    } else {
                                        Image(systemName: "power")
                                            .font(.caption.weight(.bold))
                                    }
                                    Text(isWaking ? "正在发送唤醒包..." : "一键开机 (WOL)")
                                        .font(.caption.weight(.semibold))
                                }
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(dev.online ? Color.green.opacity(0.65) : BLEPalette.accentBlue)
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .disabled(isWaking)

                            Button {
                                editingWOLDevice = dev
                                showWOLDeviceSheet = true
                            } label: {
                                Image(systemName: "pencil")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 34, height: 34)
                                    .background(Color.white.opacity(0.10))
                                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(10)
                    .background(BLEPalette.innerCard)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .contextMenu {
                        Button {
                            editingWOLDevice = dev
                            showWOLDeviceSheet = true
                        } label: {
                            Label("编辑设备", systemImage: "pencil")
                        }
                        Button(role: .destructive) {
                            Task {
                                do {
                                    try await nasClient.deleteWOLDevice(id: dev.id)
                                    wolToast = "已删除设备：\(dev.name)"
                                    wolToastIsError = false
                                } catch {
                                    wolToast = "删除失败：\(error.localizedDescription)"
                                    wolToastIsError = true
                                }
                            }
                        } label: {
                            Label("删除设备", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(BLEPalette.sectionCard)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func statusChip(text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(color.opacity(0.18))
            .foregroundStyle(color)
            .clipShape(Capsule())
    }

    private func triggerWake(_ dev: NASWOLDevice) async {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        wakingDeviceIDs.insert(dev.id)
        wolToast = nil
        do {
            let msg = try await nasClient.wakeWOLDevice(id: dev.id)
            wolToast = msg
            wolToastIsError = false
            // 发送魔术包后延时刷新在线状态
            Task {
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                await nasClient.refreshWOLDevices()
            }
        } catch {
            wolToast = "唤醒失败：\(error.localizedDescription)"
            wolToastIsError = true
        }
        wakingDeviceIDs.remove(dev.id)
    }

    private func metricBadge(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(BLEPalette.labelGray)
            Text(value)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.white)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(BLEPalette.innerCard)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    @ViewBuilder
    private var backupHistory: some View {
        if let backupListError {
            Text(backupListError)
                .font(.caption)
                .foregroundStyle(Color.orange)
        } else if backups.isEmpty {
            Text("暂无云端备份记录")
                .font(.caption)
                .foregroundStyle(BLEPalette.labelGray)
        }

        if backups.count > 1 {
            Button {
                showAllBackups.toggle()
            } label: {
                HStack {
                    Text("共 \(backups.count) 条备份")
                        .foregroundStyle(BLEPalette.labelGray)
                    Spacer()
                    Text(showAllBackups ? "只显示最新一条" : "展开全部")
                    Image(systemName: showAllBackups ? "chevron.up" : "chevron.down")
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(BLEPalette.accentBlue)
                .padding(.vertical, 5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }

        LazyVStack(spacing: 8) {
            ForEach(backups.prefix(showAllBackups ? backups.count : 1)) { item in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text("\(item.name.hasPrefix(TrackBackup.filePrefix) ? "轨迹自动备份" : "手动备份") · \(nasFormatBytes(item.size))")
                            .font(.caption2)
                            .foregroundStyle(BLEPalette.labelGray)
                    }
                    Spacer()
                    Button("恢复") {
                        Task { await restoreBackup(item) }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.green)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.green.opacity(0.16))
                    .clipShape(Capsule())
                }
                .padding(8)
                .background(BLEPalette.innerCard)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
    }

    private func loadBackups() async {
        do {
            let items = try await nasClient.listAppBackups()
            guard !Task.isCancelled else { return }
            backups = items.sorted { $0.mtime > $1.mtime }
            backupListError = nil
        } catch {
            guard !Task.isCancelled else { return }
            backupListError = "读取备份失败：\(error.localizedDescription)"
        }
    }

    private func uploadCurrentAppBackup() async {
        do {
            let fileURL = try AppBackupManager.createBackupFileURL(bluetooth: bluetoothManager, track: trackManager)
            let saved = try await nasClient.uploadAppBackup(from: fileURL)
            backupToast = ("已备份至香橙派：\(saved.name)", false)
            await nasClient.refreshStatus()
        } catch {
            backupToast = ("备份失败：\(error.localizedDescription)", true)
        }
    }

    private func restoreBackup(_ item: NASBackupItem) async {
        do {
            let localURL = try await nasClient.downloadAppBackupToTemp(name: item.name)
            let summary = try AppBackupManager.importBackup(
                from: localURL,
                bluetooth: bluetoothManager,
                track: trackManager,
                merge: true
            )
            backupToast = (summary, false)
        } catch {
            backupToast = ("恢复失败：\(error.localizedDescription)", true)
        }
    }
}

// MARK: - 2. 相册 NAS 备份与空间释放面板
private struct NASPhotosPanel: View {
    @ObservedObject var nasClient: NASClient
    @ObservedObject var photoBackup: PhotoBackupManager

    @State private var remotePhotos: [NASPhotoItem] = []
    @State private var remoteTotalCount = 0
    @State private var remoteTotalBytes: Int64 = 0
    @State private var page = 1
    @State private var showCleanupSheet = false
    @State private var showSelectUploadSheet = false
    @State private var pickedUploadItems: [PhotosPickerItem] = []
    @State private var selectedPhoto: NASPhotoItem?

    private let columns = [
        GridItem(.flexible(), spacing: 4),
        GridItem(.flexible(), spacing: 4),
        GridItem(.flexible(), spacing: 4)
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                // 手机相册备份与清理控制台
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("iPhone 相册增量备份", systemImage: "icloud.and.arrow.up")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                        if !nasClient.activeTransferRoute.isEmpty {
                            let isLAN = nasClient.activeTransferRoute == "局域网直连"
                            Text(nasClient.activeTransferRoute)
                                .font(.system(size: 9, weight: .bold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background((isLAN ? Color.green : BLEPalette.accentBlue).opacity(0.20))
                                .foregroundStyle(isLAN ? Color.green : BLEPalette.accentBlue)
                                .clipShape(Capsule())
                        }
                        Spacer()
                        Toggle("含视频", isOn: $photoBackup.includeVideos)
                            .labelsHidden()
                            .tint(BLEPalette.accentBlue)
                        Text("含视频")
                            .font(.caption2)
                            .foregroundStyle(BLEPalette.labelGray)
                    }

                    HStack(spacing: 8) {
                        statPill(label: "手机本地", value: "\(photoBackup.allLocalItems.count)")
                        statPill(label: "已安全备份", value: "\(photoBackup.backedUpItems.count)")
                        statPill(label: "待备份", value: "\(photoBackup.pendingItems.count)")
                        statPill(label: "可省空间", value: nasFormatBytes(photoBackup.releasableBytes))
                    }

                    Text(photoBackup.statusMessage)
                        .font(.caption)
                        .foregroundStyle(BLEPalette.labelGray)

                    if let err = photoBackup.lastError {
                        Text(err)
                            .font(.caption2)
                            .foregroundStyle(Color.red)
                    }

                    if photoBackup.isBackingUp && photoBackup.progressTotal > 0 {
                        ProgressView(
                            value: Double(photoBackup.progressCurrent),
                            total: Double(photoBackup.progressTotal)
                        )
                        .tint(Color.green)
                    }

                    HStack(spacing: 8) {
                        Button {
                            Task {
                                await photoBackup.requestPermissionAndScan(client: nasClient)
                            }
                        } label: {
                            Label("扫描对比", systemImage: "magnifyingglass")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(Color.white.opacity(0.10))
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .disabled(photoBackup.isScanning || photoBackup.isBackingUp)

                        Button {
                            showSelectUploadSheet = true
                        } label: {
                            Label("勾选待备份", systemImage: "checkmark.square.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(BLEPalette.accentBlue)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(BLEPalette.accentBlue.opacity(0.16))
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .disabled(photoBackup.isScanning || photoBackup.isBackingUp)
                    }

                    HStack(spacing: 8) {
                        PhotosPicker(
                            selection: $pickedUploadItems,
                            maxSelectionCount: nil,
                            matching: photoBackup.includeVideos ? .any(of: [.images, .videos]) : .images,
                            photoLibrary: .shared()
                        ) {
                            Label("系统相册挑图", systemImage: "photo.on.rectangle")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(Color.white.opacity(0.10))
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .disabled(photoBackup.isScanning || photoBackup.isBackingUp)

                        Button {
                            if photoBackup.isBackingUp {
                                photoBackup.cancelBackup()
                            } else {
                                Task {
                                    await photoBackup.startIncrementalBackup(client: nasClient)
                                    await loadRemotePhotos(reset: true)
                                    await nasClient.refreshStatus()
                                }
                            }
                        } label: {
                            Label(
                                photoBackup.isBackingUp ? "暂停备份" : "一键增量备份",
                                systemImage: photoBackup.isBackingUp ? "pause.fill" : "arrow.up.circle.fill"
                            )
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(photoBackup.isBackingUp ? Color.orange : BLEPalette.accentBlue)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .disabled(photoBackup.isScanning)
                    }

                    if !photoBackup.backedUpItems.isEmpty {
                        Button {
                            showCleanupSheet = true
                        } label: {
                            Label(
                                "清理已备份照片释放空间（可省 \(nasFormatBytes(photoBackup.releasableBytes))）",
                                systemImage: "trash.slash.fill"
                            )
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.green)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Color.green.opacity(0.14))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .disabled(photoBackup.isBackingUp || photoBackup.isDeleting)
                    }
                }
                .padding(14)
                .background(BLEPalette.sectionCard)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                // 云端 NAS 相册网格
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("NAS 已备份相册 (\(remoteTotalCount) 项 · \(nasFormatBytes(remoteTotalBytes)))")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                        Spacer()
                        Button("刷新") {
                            Task { await loadRemotePhotos(reset: true) }
                        }
                        .font(.caption)
                        .foregroundStyle(BLEPalette.accentBlue)
                    }

                    if remotePhotos.isEmpty {
                        Text("云端相册暂无照片，点击上方“一键增量备份”即可开始。")
                            .font(.caption)
                            .foregroundStyle(BLEPalette.labelGray)
                            .padding(.vertical, 18)
                    } else {
                        LazyVGrid(columns: columns, spacing: 4) {
                            ForEach(remotePhotos) { item in
                                Button {
                                    selectedPhoto = item
                                } label: {
                                    ZStack(alignment: .bottomTrailing) {
                                        AsyncImage(url: nasClient.tokenizedURL("/api/v1/photos/\(item.id)/thumb")) { phase in
                                            switch phase {
                                            case .success(let image):
                                                image
                                                    .resizable()
                                                    .scaledToFill()
                                            default:
                                                Color.white.opacity(0.06)
                                            }
                                        }
                                        .frame(height: 112)
                                        .frame(maxWidth: .infinity)
                                        .clipped()

                                        if item.media_type == "video" {
                                            Image(systemName: "play.circle.fill")
                                                .font(.caption)
                                                .foregroundStyle(.white)
                                                .padding(4)
                                        }
                                    }
                                    .overlay(alignment: .topLeading) {
                                        if item.isLivePhoto {
                                            HStack(spacing: 2) {
                                                Image(systemName: "livephoto")
                                                    .font(.system(size: 8, weight: .bold))
                                                Text("实况")
                                                    .font(.system(size: 8, weight: .bold))
                                            }
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 2)
                                            .background(Color.black.opacity(0.62))
                                            .clipShape(Capsule())
                                            .padding(4)
                                        }
                                    }
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        if remotePhotos.count < remoteTotalCount {
                            Button("加载更多") {
                                Task {
                                    page += 1
                                    await loadRemotePhotos(reset: false)
                                }
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BLEPalette.accentBlue)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                        }
                    }
                }
                .padding(14)
                .background(BLEPalette.sectionCard)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .padding(14)
        }
        .task {
            await loadRemotePhotos(reset: true)
        }
        .onChange(of: pickedUploadItems) { _, newItems in
            guard !newItems.isEmpty else { return }
            let picks = newItems
            pickedUploadItems = []
            Task {
                await photoBackup.uploadPickedPhotos(picks, client: nasClient)
                await loadRemotePhotos(reset: true)
                await nasClient.refreshStatus()
            }
        }
        .sheet(isPresented: $showSelectUploadSheet) {
            NASLocalPhotoSelectSheet(nasClient: nasClient, photoBackup: photoBackup) { selected in
                Task {
                    await photoBackup.backupSelectedItems(selected, client: nasClient)
                    await loadRemotePhotos(reset: true)
                    await nasClient.refreshStatus()
                }
            }
        }
        .sheet(isPresented: $showCleanupSheet) {
            NASPhotoCleanupSheet(nasClient: nasClient, photoBackup: photoBackup)
        }
        .sheet(item: $selectedPhoto) { photo in
            NASPhotoDetailSheet(nasClient: nasClient, photo: photo) {
                Task {
                    await loadRemotePhotos(reset: true)
                    await nasClient.refreshStatus()
                }
            }
        }
    }

    private func statPill(label: String, value: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(.white)
                .lineLimit(1)
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(BLEPalette.labelGray)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(BLEPalette.innerCard)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func loadRemotePhotos(reset: Bool) async {
        if reset { page = 1 }
        do {
            let resp = try await nasClient.listPhotos(page: page, limit: 45)
            if reset {
                remotePhotos = resp.items
            } else {
                remotePhotos.append(contentsOf: resp.items)
            }
            remoteTotalCount = resp.filtered_total
            remoteTotalBytes = resp.total_bytes
        } catch {}
    }
}

// MARK: - 单选 / 多选自选照片上传弹窗
private struct NASLocalPhotoSelectSheet: View {
    enum FilterMode: String, CaseIterable, Identifiable {
        case pending
        case all
        var id: String { rawValue }
    }

    @ObservedObject var nasClient: NASClient
    @ObservedObject var photoBackup: PhotoBackupManager
    let onUploadSelected: ([LocalPhotoItem]) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var filterMode: FilterMode = .pending
    @State private var selectedIDs: Set<String> = []

    private let columns = [
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6)
    ]

    private var visibleItems: [LocalPhotoItem] {
        switch filterMode {
        case .pending: return photoBackup.pendingItems
        case .all: return photoBackup.allLocalItems
        }
    }

    private var selectedItems: [LocalPhotoItem] {
        photoBackup.allLocalItems.filter { selectedIDs.contains($0.id) }
    }

    private var selectedBytes: Int64 {
        selectedItems.reduce(0) { $0 + $1.estimatedSize }
    }

    private var allVisibleSelected: Bool {
        !visibleItems.isEmpty && visibleItems.allSatisfy { selectedIDs.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                BLEPalette.background.ignoresSafeArea()

                VStack(spacing: 10) {
                    Picker("筛选", selection: $filterMode) {
                        Text("待备份 (\(photoBackup.pendingItems.count))").tag(FilterMode.pending)
                        Text("全部本地 (\(photoBackup.allLocalItems.count))").tag(FilterMode.all)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 14)
                    .padding(.top, 4)

                    HStack {
                        Text("点击照片或视频单选/多选（已选 \(selectedItems.count) 项）")
                            .font(.caption)
                            .foregroundStyle(BLEPalette.labelGray)
                        Spacer()
                        Button(allVisibleSelected ? "取消全选" : "全选当前") {
                            let visibleIDs = Set(visibleItems.map(\.id))
                            if allVisibleSelected {
                                selectedIDs.subtract(visibleIDs)
                            } else {
                                selectedIDs.formUnion(visibleIDs)
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BLEPalette.accentBlue)
                        .disabled(visibleItems.isEmpty)
                    }
                    .padding(.horizontal, 14)

                    if photoBackup.isScanning {
                        Spacer()
                        ProgressView("正在扫描相册并比对已备份清单...")
                            .tint(BLEPalette.accentBlue)
                            .foregroundStyle(BLEPalette.labelGray)
                        Spacer()
                    } else if visibleItems.isEmpty {
                        Spacer()
                        Text(filterMode == .pending ? "当前没有待备份的照片，可切换到「全部本地」挑选。" : "未读取到本地照片或视频，请检查相册权限。")
                            .font(.caption)
                            .foregroundStyle(BLEPalette.labelGray)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                        Spacer()
                    } else {
                        ScrollView {
                            LazyVGrid(columns: columns, spacing: 6) {
                                ForEach(visibleItems) { item in
                                    let isSelected = selectedIDs.contains(item.id)
                                    let isBackedUp = photoBackup.backedUpAssetIDs.contains(item.id)
                                    Button {
                                        if isSelected {
                                            selectedIDs.remove(item.id)
                                        } else {
                                            selectedIDs.insert(item.id)
                                        }
                                    } label: {
                                        ZStack(alignment: .topTrailing) {
                                            PHAssetThumbView(asset: item.asset)
                                                .frame(height: 106)
                                                .frame(maxWidth: .infinity)
                                                .clipped()
                                                .opacity(isSelected ? 1.0 : 0.72)

                                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                                .font(.title3)
                                                .foregroundStyle(isSelected ? BLEPalette.accentBlue : Color.white)
                                                .padding(6)
                                        }
                                        .overlay(alignment: .topLeading) {
                                            if isBackedUp {
                                                Text("已备份")
                                                    .font(.system(size: 9, weight: .bold))
                                                    .foregroundStyle(.white)
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 2)
                                                    .background(Color.green.opacity(0.85))
                                                    .clipShape(Capsule())
                                                    .padding(4)
                                            }
                                        }
                                        .overlay(alignment: .bottomLeading) {
                                            Text(nasFormatBytes(item.estimatedSize))
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundStyle(.white)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 2)
                                                .background(Color.black.opacity(0.65))
                                                .clipShape(Capsule())
                                                .padding(4)
                                        }
                                        .overlay(alignment: .bottomTrailing) {
                                            if item.isVideo {
                                                Image(systemName: "play.circle.fill")
                                                    .font(.caption)
                                                    .foregroundStyle(.white)
                                                    .padding(5)
                                            } else if item.isLivePhoto {
                                                Image(systemName: "livephoto")
                                                    .font(.caption)
                                                    .foregroundStyle(.white)
                                                    .padding(5)
                                            }
                                        }
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .stroke(isSelected ? BLEPalette.accentBlue : Color.clear, lineWidth: 2.5)
                                        }
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 14)
                        }
                    }

                    Button {
                        let chosen = selectedItems
                        dismiss()
                        onUploadSelected(chosen)
                    } label: {
                        Text("上传所选 \(selectedItems.count) 项（\(nasFormatBytes(selectedBytes))）")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(selectedItems.isEmpty || photoBackup.isBackingUp ? Color.gray : BLEPalette.accentBlue)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .disabled(selectedItems.isEmpty || photoBackup.isBackingUp)
                    .padding(14)
                }
            }
            .navigationTitle("选择要上传的照片")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
            }
            .task {
                if photoBackup.allLocalItems.isEmpty {
                    await photoBackup.requestPermissionAndScan(client: nasClient)
                }
                if photoBackup.pendingItems.isEmpty && !photoBackup.allLocalItems.isEmpty {
                    filterMode = .all
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

// MARK: - 清理已备份照片确认弹窗
private struct NASPhotoCleanupSheet: View {
    @ObservedObject var nasClient: NASClient
    @ObservedObject var photoBackup: PhotoBackupManager
    @Environment(\.dismiss) private var dismiss

    @State private var selectedIDs: Set<String> = []
    @State private var resultText: String?

    private let columns = [
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6)
    ]

    private var selectedItems: [LocalPhotoItem] {
        photoBackup.backedUpItems.filter { selectedIDs.contains($0.id) }
    }

    private var selectedBytes: Int64 {
        selectedItems.reduce(0) { $0 + $1.estimatedSize }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                BLEPalette.background.ignoresSafeArea()

                VStack(spacing: 10) {
                    HStack {
                        Text("仅列出已完成 SHA-256 校验安全备份的项目，删除后进入 iOS「最近删除」保留 30 天。")
                            .font(.caption)
                            .foregroundStyle(BLEPalette.labelGray)
                        Spacer()
                        Button(selectedIDs.count == photoBackup.backedUpItems.count ? "取消全选" : "全选") {
                            if selectedIDs.count == photoBackup.backedUpItems.count {
                                selectedIDs.removeAll()
                            } else {
                                selectedIDs = Set(photoBackup.backedUpItems.map(\.id))
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BLEPalette.accentBlue)
                    }
                    .padding(.horizontal, 14)

                    if let resultText {
                        Text(resultText)
                            .font(.caption)
                            .foregroundStyle(Color.green)
                            .padding(.horizontal, 14)
                    }

                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 6) {
                            ForEach(photoBackup.backedUpItems) { item in
                                let isSelected = selectedIDs.contains(item.id)
                                Button {
                                    if isSelected {
                                        selectedIDs.remove(item.id)
                                    } else {
                                        selectedIDs.insert(item.id)
                                    }
                                } label: {
                                    ZStack(alignment: .topTrailing) {
                                        PHAssetThumbView(asset: item.asset)
                                            .frame(height: 106)
                                            .frame(maxWidth: .infinity)
                                            .clipped()
                                            .opacity(isSelected ? 1.0 : 0.65)

                                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                            .font(.title3)
                                            .foregroundStyle(isSelected ? Color.green : Color.white)
                                            .padding(6)
                                    }
                                    .overlay(alignment: .bottomLeading) {
                                        Text(nasFormatBytes(item.estimatedSize))
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 2)
                                            .background(Color.black.opacity(0.65))
                                            .clipShape(Capsule())
                                            .padding(4)
                                    }
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 14)
                    }

                    Button {
                        Task {
                            do {
                                let count = try await photoBackup.deleteBackedUpAssets(selectedItems, client: nasClient)
                                selectedIDs.removeAll()
                                resultText = "已成功清理 \(count) 项本地已备份照片"
                                if photoBackup.backedUpItems.isEmpty {
                                    dismiss()
                                }
                            } catch {
                                resultText = "清理取消或失败：\(error.localizedDescription)"
                            }
                        }
                    } label: {
                        Text("从手机清理所选 \(selectedItems.count) 项（释放 \(nasFormatBytes(selectedBytes))）")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(selectedItems.isEmpty ? Color.gray : Color.red)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .disabled(selectedItems.isEmpty || photoBackup.isDeleting)
                    .padding(14)
                }
            }
            .navigationTitle("清理释放手机空间")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                selectedIDs = Set(photoBackup.backedUpItems.map(\.id))
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct PHAssetThumbView: View {
    let asset: PHAsset
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Color.white.opacity(0.08)
            }
        }
        .onAppear {
            let opts = PHImageRequestOptions()
            opts.deliveryMode = .opportunistic
            opts.resizeMode = .fast
            opts.isNetworkAccessAllowed = true
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: 240, height: 240),
                contentMode: .aspectFill,
                options: opts
            ) { img, _ in
                if let img {
                    self.image = img
                }
            }
        }
    }
}

// MARK: - 云端照片大图/视频详情页
private struct NASPhotoDetailSheet: View {
    @ObservedObject var nasClient: NASClient
    let photo: NASPhotoItem
    let onDeleted: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var statusText: String?
    @State private var statusIsError = false
    @State private var isPlayingLiveVideo = false
    @State private var isSavingToAlbum = false

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                VStack(spacing: 12) {
                    if photo.media_type == "video", let url = nasClient.tokenizedURL("/api/v1/photos/\(photo.id)/raw") {
                        VideoPlayer(player: AVPlayer(url: url))
                            .frame(maxHeight: 480)
                    } else if photo.isLivePhoto && isPlayingLiveVideo,
                              let liveURL = nasClient.tokenizedURL("/api/v1/photos/\(photo.id)/live") {
                        VideoPlayer(player: AVPlayer(url: liveURL))
                            .frame(maxHeight: 480)
                    } else if let url = nasClient.tokenizedURL("/api/v1/photos/\(photo.id)/raw") {
                        AsyncImage(url: url) { phase in
                            switch phase {
                            case .success(let image):
                                image
                                    .resizable()
                                    .scaledToFit()
                            case .failure:
                                Text("图片加载失败").foregroundStyle(Color.red)
                            default:
                                ProgressView().tint(.white)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text(photo.orig_name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            if photo.isLivePhoto {
                                Label("实况", systemImage: "livephoto")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color.white.opacity(0.18))
                                    .clipShape(Capsule())
                            }
                            Spacer()
                            if photo.isLivePhoto {
                                Button {
                                    isPlayingLiveVideo.toggle()
                                } label: {
                                    Label(
                                        isPlayingLiveVideo ? "返回静态图" : "播放实况",
                                        systemImage: isPlayingLiveVideo ? "photo" : "livephoto.play"
                                    )
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(BLEPalette.accentBlue)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(BLEPalette.accentBlue.opacity(0.18))
                                    .clipShape(Capsule())
                                }
                            }
                        }
                        Text(detailMetaLine)
                            .font(.caption2)
                            .foregroundStyle(BLEPalette.labelGray)
                        if let statusText {
                            Text(statusText)
                                .font(.caption)
                                .foregroundStyle(statusIsError ? Color.red : Color.green)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)

                    HStack(spacing: 10) {
                        Button {
                            Task { await saveToPhoneAlbum() }
                        } label: {
                            HStack(spacing: 6) {
                                if isSavingToAlbum {
                                    ProgressView()
                                        .scaleEffect(0.75)
                                        .tint(.white)
                                } else {
                                    Image(systemName: "square.and.arrow.down")
                                }
                                Text(isSavingToAlbum ? "正在无损保存..." : saveButtonTitle)
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(BLEPalette.accentBlue)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .disabled(isSavingToAlbum)

                        Button {
                            Task {
                                try? await nasClient.deleteRemotePhoto(photoID: photo.id)
                                onDeleted()
                                dismiss()
                            }
                        } label: {
                            Label("删除云端副本", systemImage: "trash")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.red)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(Color.red.opacity(0.16))
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .disabled(isSavingToAlbum)
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
                }
            }
            .navigationTitle("照片详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var saveButtonTitle: String {
        if photo.isLivePhoto { return "无损存回实况图" }
        if photo.media_type == "video" { return "无损存回原视频" }
        return "无损存回原图"
    }

    private var detailMetaLine: String {
        let sizeText = photo.isLivePhoto && photo.live_video_size > 0
            ? "\(nasFormatBytes(photo.size)) + 实况 \(nasFormatBytes(photo.live_video_size))"
            : nasFormatBytes(photo.size)
        return "拍摄：\(photo.taken_at) · 大小：\(sizeText) · 设备：\(photo.device_name)"
    }

    private func saveToPhoneAlbum() async {
        guard !isSavingToAlbum else { return }
        isSavingToAlbum = true
        statusIsError = false
        defer { isSavingToAlbum = false }

        do {
            let auth = PHPhotoLibrary.authorizationStatus(for: .addOnly)
            if auth == .notDetermined {
                let requested = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
                guard requested == .authorized || requested == .limited else {
                    statusIsError = true
                    statusText = "请允许 XiaoO 写入 iPhone 相册"
                    return
                }
            } else if auth == .denied || auth == .restricted {
                statusIsError = true
                statusText = "请在系统设置中允许 XiaoO 添加照片到相册"
                return
            }

            if photo.isLivePhoto {
                let photoURL = try await nasClient.downloadPhotoRawToTemp(photoID: photo.id, origName: photo.orig_name)
                let liveURL = try await nasClient.downloadLiveVideoToTemp(photoID: photo.id, origName: photo.orig_name)
                defer {
                    try? FileManager.default.removeItem(at: photoURL.deletingLastPathComponent())
                    try? FileManager.default.removeItem(at: liveURL.deletingLastPathComponent())
                }

                let photoOpts = PHAssetResourceCreationOptions()
                photoOpts.originalFilename = photo.orig_name
                photoOpts.shouldMoveFile = false

                let stem = (photo.orig_name as NSString).deletingPathExtension
                let videoOpts = PHAssetResourceCreationOptions()
                videoOpts.originalFilename = "\(stem.isEmpty ? "live_\(photo.id)" : stem).MOV"
                videoOpts.shouldMoveFile = false

                try await PHPhotoLibrary.shared().performChanges {
                    let req = PHAssetCreationRequest.forAsset()
                    req.addResource(with: .photo, fileURL: photoURL, options: photoOpts)
                    req.addResource(with: .pairedVideo, fileURL: liveURL, options: videoOpts)
                }
                statusText = "已无损保存为实况图 (Live Photo) 到 iPhone 相册"
            } else if photo.media_type == "video" {
                let videoURL = try await nasClient.downloadPhotoRawToTemp(photoID: photo.id, origName: photo.orig_name)
                defer {
                    try? FileManager.default.removeItem(at: videoURL.deletingLastPathComponent())
                }
                let opts = PHAssetResourceCreationOptions()
                opts.originalFilename = photo.orig_name
                opts.shouldMoveFile = false
                try await PHPhotoLibrary.shared().performChanges {
                    let req = PHAssetCreationRequest.forAsset()
                    req.addResource(with: .video, fileURL: videoURL, options: opts)
                }
                statusText = "已无损保存原视频到 iPhone 相册"
            } else {
                let photoURL = try await nasClient.downloadPhotoRawToTemp(photoID: photo.id, origName: photo.orig_name)
                defer {
                    try? FileManager.default.removeItem(at: photoURL.deletingLastPathComponent())
                }
                let opts = PHAssetResourceCreationOptions()
                opts.originalFilename = photo.orig_name
                opts.shouldMoveFile = false
                try await PHPhotoLibrary.shared().performChanges {
                    let req = PHAssetCreationRequest.forAsset()
                    req.addResource(with: .photo, fileURL: photoURL, options: opts)
                }
                statusText = "已无损保存原图（无损原画质 + EXIF）到 iPhone 相册"
            }
        } catch {
            statusIsError = true
            statusText = "保存失败：\(error.localizedDescription)"
        }
    }
}

// MARK: - 3. 文档中心面板
private struct NASDocsPanel: View {
    @ObservedObject var nasClient: NASClient

    @State private var currentPath = ""
    @State private var items: [NASDocItem] = []
    @State private var searchText = ""
    @State private var showFileImporter = false
    @State private var pickedPhotoItems: [PhotosPickerItem] = []
    @State private var showNewFolderAlert = false
    @State private var newFolderName = ""
    @State private var showNewMDAlert = false
    @State private var newMDName = ""
    @State private var statusBanner: String?
    @State private var isSearchMode = false
    @State private var swipeBackOffset: CGFloat = 0

    private var parentPath: String {
        let parts = currentPath.split(separator: "/").map(String.init)
        guard parts.count > 1 else { return "" }
        return parts.dropLast().joined(separator: "/")
    }

    private var parentFolderDisplayName: String {
        let parent = parentPath
        if parent.isEmpty { return "根目录" }
        return parent.split(separator: "/").last.map(String.init) ?? "上一级"
    }

    private var canNavigateBack: Bool {
        !currentPath.isEmpty || isSearchMode
    }

    var body: some View {
        VStack(spacing: 10) {
            // 搜索与路径栏
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    TextField("搜索文档名或 Markdown 内容...", text: $searchText)
                        .font(.caption)
                        .foregroundStyle(.white)
                        .padding(9)
                        .background(BLEPalette.innerCard)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .onSubmit {
                            Task { await performSearch() }
                        }

                    Button("搜索") {
                        Task { await performSearch() }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(BLEPalette.accentBlue)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                HStack(spacing: 8) {
                    if canNavigateBack {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            Task { await navigateBackOneLevel() }
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 11, weight: .bold))
                                Text(isSearchMode ? "返回目录" : "上一级")
                                    .font(.caption.weight(.semibold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(BLEPalette.accentBlue.opacity(0.28))
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            Button("根目录") {
                                isSearchMode = false
                                searchText = ""
                                Task { await loadDir("") }
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(currentPath.isEmpty && !isSearchMode ? Color.white : BLEPalette.accentBlue)

                            let parts = currentPath.split(separator: "/").map(String.init)
                            ForEach(Array(parts.enumerated()), id: \.offset) { idx, part in
                                Text("/").foregroundStyle(BLEPalette.labelGray).font(.caption)
                                let subPath = parts[0...idx].joined(separator: "/")
                                Button(part) {
                                    isSearchMode = false
                                    searchText = ""
                                    Task { await loadDir(subPath) }
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(idx == parts.count - 1 && !isSearchMode ? Color.white : BLEPalette.accentBlue)
                            }

                            if isSearchMode {
                                Text("/ 搜索").foregroundStyle(Color.orange).font(.caption.weight(.semibold))
                            }
                        }
                    }
                }

                // 快捷创建与上传栏
                HStack(spacing: 8) {
                    Button {
                        showFileImporter = true
                    } label: {
                        Label("传文件", systemImage: "doc.badge.plus")
                    }
                    .buttonStyle(NASSmallActionStyle())

                    PhotosPicker(selection: $pickedPhotoItems, maxSelectionCount: 10, matching: .images) {
                        Label("传图片", systemImage: "photo.badge.plus")
                    }
                    .buttonStyle(NASSmallActionStyle())

                    Button {
                        newMDName = ""
                        showNewMDAlert = true
                    } label: {
                        Label("建笔记", systemImage: "square.and.pencil")
                    }
                    .buttonStyle(NASSmallActionStyle())

                    Button {
                        newFolderName = ""
                        showNewFolderAlert = true
                    } label: {
                        Label("建目录", systemImage: "folder.badge.plus")
                    }
                    .buttonStyle(NASSmallActionStyle())
                }
            }
            .padding(12)
            .background(BLEPalette.sectionCard)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, 14)

            if let statusBanner {
                Text(statusBanner)
                    .font(.caption)
                    .foregroundStyle(Color.green)
                    .padding(.horizontal, 14)
            }

            ZStack(alignment: .leading) {
                List {
                    if !currentPath.isEmpty && !isSearchMode {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            Task { await navigateBackOneLevel() }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "arrow.uturn.backward.circle.fill")
                                    .foregroundStyle(BLEPalette.accentBlue)
                                    .frame(width: 24)
                                Text("返回上一级（\(parentFolderDisplayName)）")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(BLEPalette.accentBlue)
                                Spacer()
                            }
                        }
                        .listRowBackground(BLEPalette.sectionCard)
                    }

                    if items.isEmpty {
                        Text(isSearchMode ? "未找到匹配的文档" : "当前目录暂无文档")
                            .font(.caption)
                            .foregroundStyle(BLEPalette.labelGray)
                            .listRowBackground(BLEPalette.sectionCard)
                    } else {
                        ForEach(items) { item in
                            if item.is_dir {
                                Button {
                                    isSearchMode = false
                                    Task { await loadDir(item.rel_path) }
                                } label: {
                                    docRowLabel(item)
                                }
                                .listRowBackground(BLEPalette.sectionCard)
                            } else {
                                NavigationLink {
                                    NASDocDetailView(nasClient: nasClient, item: item) {
                                        Task { await loadDir(currentPath) }
                                    }
                                } label: {
                                    docRowLabel(item)
                                }
                                .listRowBackground(BLEPalette.sectionCard)
                            }
                        }
                        .onDelete { offsets in
                            Task {
                                for idx in offsets {
                                    let target = items[idx]
                                    try? await nasClient.deleteDoc(relPath: target.rel_path)
                                }
                                await loadDir(currentPath)
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .offset(x: swipeBackOffset)

                if swipeBackOffset > 12 {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.caption.weight(.bold))
                        Text(isSearchMode ? "返回目录" : "上一级")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(BLEPalette.accentBlue.opacity(0.92))
                    .clipShape(Capsule())
                    .padding(.leading, 12)
                    .opacity(min(1.0, Double(swipeBackOffset / 56.0)))
                    .allowsHitTesting(false)
                }
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 24, coordinateSpace: .local)
                    .onChanged { value in
                        guard canNavigateBack else { return }
                        let dx = value.translation.width
                        let dy = value.translation.height
                        if dx > 16 && abs(dx) > abs(dy) * 1.6 {
                            swipeBackOffset = min(72, (dx - 16) * 0.72)
                        }
                    }
                    .onEnded { value in
                        guard canNavigateBack else {
                            swipeBackOffset = 0
                            return
                        }
                        let dx = value.translation.width
                        let dy = value.translation.height
                        let shouldGoBack = (dx > 68 || value.predictedEndTranslation.width > 120)
                            && abs(dx) > abs(dy) * 1.4
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                            swipeBackOffset = 0
                        }
                        if shouldGoBack {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            Task { await navigateBackOneLevel() }
                        }
                    }
            )
        }
        .task {
            await loadDir(currentPath)
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.item],
            allowsMultipleSelection: true
        ) { result in
            Task { await handleFileImport(result) }
        }
        .onChange(of: pickedPhotoItems) { _, newItems in
            guard !newItems.isEmpty else { return }
            Task { await uploadPickedImages(newItems) }
        }
        .alert("新建文件夹", isPresented: $showNewFolderAlert) {
            TextField("文件夹名称", text: $newFolderName)
            Button("取消", role: .cancel) {}
            Button("创建") {
                let trimmed = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                let rel = currentPath.isEmpty ? trimmed : "\(currentPath)/\(trimmed)"
                Task {
                    try? await nasClient.createDocFolder(relPath: rel)
                    await loadDir(currentPath)
                }
            }
        }
        .alert("新建 Markdown 笔记", isPresented: $showNewMDAlert) {
            TextField("例如：会议记录.md", text: $newMDName)
            Button("取消", role: .cancel) {}
            Button("创建") {
                var trimmed = newMDName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                if !trimmed.lowercased().hasSuffix(".md") { trimmed += ".md" }
                let rel = currentPath.isEmpty ? trimmed : "\(currentPath)/\(trimmed)"
                Task {
                    try? await nasClient.saveDocText(relPath: rel, content: "# \(trimmed)\n\n")
                    await loadDir(currentPath)
                }
            }
        }
    }

    private func docRowLabel(_ item: NASDocItem) -> some View {
        HStack(spacing: 10) {
            Image(systemName: iconName(for: item))
                .foregroundStyle(iconColor(for: item))
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white)
                Text(item.is_dir ? "文件夹" : "\(item.rel_path) · \(nasFormatBytes(item.size))")
                    .font(.caption2)
                    .foregroundStyle(BLEPalette.labelGray)
                    .lineLimit(1)
            }
            Spacer()
        }
    }

    private func iconName(for item: NASDocItem) -> String {
        if item.is_dir { return "folder.fill" }
        switch item.ext.lowercased() {
        case ".md", ".markdown": return "doc.richtext.fill"
        case ".txt": return "doc.plaintext.fill"
        case ".docx", ".doc": return "doc.text.fill"
        case ".xlsx": return "tablecells.fill"
        case ".pdf": return "doc.viewfinder.fill"
        case ".canvas": return "point.3.connected.trianglepath.dotted"
        case ".png", ".jpg", ".jpeg", ".webp", ".heic": return "photo.fill"
        default: return "doc.fill"
        }
    }

    private func iconColor(for item: NASDocItem) -> Color {
        if item.is_dir { return .orange }
        switch item.ext.lowercased() {
        case ".md", ".markdown": return Color(red: 0.45, green: 0.65, blue: 1.0)
        case ".xlsx": return .green
        case ".pdf": return .red
        case ".canvas": return .purple
        case ".docx", ".doc": return BLEPalette.accentBlue
        case ".png", ".jpg", ".jpeg", ".webp", ".heic": return .cyan
        default: return Color.white.opacity(0.75)
        }
    }

    private func navigateBackOneLevel() async {
        if isSearchMode {
            isSearchMode = false
            searchText = ""
            await loadDir(currentPath)
            return
        }
        guard !currentPath.isEmpty else { return }
        await loadDir(parentPath)
    }

    private func loadDir(_ path: String) async {
        currentPath = path
        isSearchMode = false
        do {
            items = try await nasClient.listDocs(path: path)
        } catch {
            statusBanner = error.localizedDescription
        }
    }

    private func performSearch() async {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty {
            await loadDir(currentPath)
            return
        }
        isSearchMode = true
        do {
            items = try await nasClient.searchDocs(query: q)
        } catch {
            statusBanner = error.localizedDescription
        }
    }

    private func handleFileImport(_ result: Result<[URL], Error>) async {
        switch result {
        case .success(let urls):
            var okCount = 0
            for u in urls {
                let accessing = u.startAccessingSecurityScopedResource()
                defer { if accessing { u.stopAccessingSecurityScopedResource() } }
                do {
                    try await nasClient.uploadDocFile(fileURL: u, targetDir: currentPath)
                    okCount += 1
                } catch {
                    statusBanner = "上传失败：\(error.localizedDescription)"
                }
            }
            if okCount > 0 {
                statusBanner = "已同步上传 \(okCount) 个文档到香橙派"
                await loadDir(currentPath)
            }
        case .failure(let err):
            statusBanner = err.localizedDescription
        }
    }

    private func uploadPickedImages(_ picks: [PhotosPickerItem]) async {
        var count = 0
        for (idx, p) in picks.enumerated() {
            if let data = try? await p.loadTransferable(type: Data.self) {
                let fname = "img_\(Int(Date().timeIntervalSince1970))_\(idx).jpg"
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(fname)
                try? data.write(to: tmp)
                defer { try? FileManager.default.removeItem(at: tmp) }
                try? await nasClient.uploadDocFile(fileURL: tmp, targetDir: currentPath, customFileName: fname)
                count += 1
            }
        }
        pickedPhotoItems = []
        if count > 0 {
            statusBanner = "已上传 \(count) 张图片到当前文档目录"
            await loadDir(currentPath)
        }
    }
}

private struct NASSmallActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(Color.white.opacity(configuration.isPressed ? 0.16 : 0.09))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

// MARK: - WOL 设备新增/编辑弹窗
private struct NASWOLDeviceEditorSheet: View {
    @ObservedObject var nasClient: NASClient
    let existingDevice: NASWOLDevice?
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var mac = ""
    @State private var ip = ""
    @State private var easytierIP = ""
    @State private var errorMessage: String?
    @State private var isSaving = false

    var body: some View {
        NavigationStack {
            Form {
                Section("设备信息") {
                    TextField("设备名称（如 公司电脑）", text: $name)
                    TextField("MAC 地址（如 4C:ED:FB:46:F7:FD）", text: $mac)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                    TextField("局域网 IP（可选，如 192.168.0.90）", text: $ip)
                        .keyboardType(.decimalPad)
                    TextField("EasyTier / Moonlight IP（可选）", text: $easytierIP)
                        .keyboardType(.decimalPad)
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(Color.red)
                    }
                }
            }
            .navigationTitle(existingDevice == nil ? "添加 WOL 设备" : "编辑 WOL 设备")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(isSaving ? "保存中..." : "保存") {
                        Task { await save() }
                    }
                    .disabled(isSaving || name.trimmingCharacters(in: .whitespaces).isEmpty || mac.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                if let d = existingDevice {
                    name = d.name
                    mac = d.mac
                    ip = d.ip
                    easytierIP = d.easytier_ip
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        do {
            try await nasClient.upsertWOLDevice(
                id: existingDevice?.id,
                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                mac: mac.trimmingCharacters(in: .whitespacesAndNewlines),
                ip: ip.trimmingCharacters(in: .whitespacesAndNewlines),
                easytierIP: easytierIP.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - 4. 设置弹窗
private struct NASSettingsSheet: View {
    @ObservedObject var nasClient: NASClient
    @ObservedObject var photoBackup: PhotoBackupManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("服务器连接配置") {
                    TextField("服务器地址", text: $nasClient.serverURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("设为永久公网域名 (nas.op0527.asia)") {
                        nasClient.serverURL = NASClient.publicDomainURL
                    }
                    Button("设为局域网默认 (192.168.0.2:8090)") {
                        nasClient.serverURL = NASClient.lanDefaultURL
                    }
                    Button("设为 mDNS (orangepizero3.local:8090)") {
                        nasClient.serverURL = NASClient.mdnsDefaultURL
                    }
                    Text("提示：公网域名支持 4G/5G 远程访问；单次上传超过 100MB 的手机长视频建议回家切回局域网 IP 备份。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Section("相册备份选项") {
                    Toggle("同时备份手机视频 (.mov / .mp4)", isOn: $photoBackup.includeVideos)
                }

                if nasClient.isAuthenticated {
                    Section {
                        Button("退出当前服务器登录", role: .destructive) {
                            Task {
                                await nasClient.logout()
                                dismiss()
                            }
                        }
                    }
                }
            }
            .navigationTitle("个人云设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
