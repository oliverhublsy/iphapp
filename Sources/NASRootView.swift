import AVKit
import Photos
import PhotosUI
import QuickLook
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import WebKit

struct NASRootView: View {
    @ObservedObject var nasClient: NASClient
    @ObservedObject var photoBackup: PhotoBackupManager
    @ObservedObject var bluetoothManager: BluetoothManager
    @ObservedObject var trackManager: TrackManager

    @State private var subTab: NASSubTab = .overview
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
                                photoBackup: photoBackup,
                                bluetoothManager: bluetoothManager,
                                trackManager: trackManager,
                                switchTab: { subTab = $0 }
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
                ToolbarItem(placement: .topBarLeading) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(nasClient.isOnline ? Color.green : (nasClient.isAuthenticated ? Color.orange : Color.gray))
                            .frame(width: 8, height: 8)
                        Text(nasClient.isOnline ? (nasClient.status?.storage_backend ?? "在线") : "未连接")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(BLEPalette.labelGray)
                    }
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    if nasClient.isAuthenticated {
                        Button {
                            Task { await nasClient.refreshStatus() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                    }

                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape.fill")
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

// MARK: - 1. 总览面板
private struct NASOverviewPanel: View {
    @ObservedObject var nasClient: NASClient
    @ObservedObject var photoBackup: PhotoBackupManager
    @ObservedObject var bluetoothManager: BluetoothManager
    @ObservedObject var trackManager: TrackManager
    let switchTab: (NASSubTab) -> Void

    @State private var backups: [NASBackupItem] = []
    @State private var backupToast: String?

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

                // 快捷操作
                VStack(alignment: .leading, spacing: 10) {
                    Text("常用 NAS 快捷入口")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)

                    HStack(spacing: 10) {
                        quickButton(icon: "photo.on.rectangle.angled", title: "相册备份", color: BLEPalette.accentBlue) {
                            switchTab(.photos)
                        }
                        quickButton(icon: "doc.richtext", title: "文档同步", color: Color.green) {
                            switchTab(.docs)
                        }
                    }
                }
                .padding(14)
                .background(BLEPalette.sectionCard)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                // XiaoO App 配置云端备份
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("XiaoO 配置与牧场/轨迹云备份")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                        Spacer()
                        Button("刷新") {
                            Task { await loadBackups() }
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
                        Text(backupToast)
                            .font(.caption2)
                            .foregroundStyle(Color.green)
                    }

                    if backups.isEmpty {
                        Text("暂无云端备份记录")
                            .font(.caption)
                            .foregroundStyle(BLEPalette.labelGray)
                    } else {
                        ForEach(backups.prefix(5)) { b in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(b.name)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Text(nasFormatBytes(b.size))
                                        .font(.caption2)
                                        .foregroundStyle(BLEPalette.labelGray)
                                }
                                Spacer()
                                Button("恢复") {
                                    Task { await restoreBackup(b) }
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
                .padding(14)
                .background(BLEPalette.sectionCard)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .padding(14)
        }
        .task {
            await loadBackups()
        }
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

    private func quickButton(icon: String, title: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .foregroundStyle(color)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(BLEPalette.innerCard)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func loadBackups() async {
        do {
            backups = try await nasClient.listAppBackups()
        } catch {}
    }

    private func uploadCurrentAppBackup() async {
        do {
            let fileURL = try AppBackupManager.createBackupFileURL(bluetooth: bluetoothManager, track: trackManager)
            let saved = try await nasClient.uploadAppBackup(from: fileURL)
            backupToast = "已备份至香橙派：\(saved.name)"
            await loadBackups()
            await nasClient.refreshStatus()
        } catch {
            backupToast = "备份失败：\(error.localizedDescription)"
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
            backupToast = summary
        } catch {
            backupToast = "恢复失败：\(error.localizedDescription)"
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

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                VStack(spacing: 12) {
                    if photo.media_type == "video", let url = nasClient.tokenizedURL("/api/v1/photos/\(photo.id)/raw") {
                        VideoPlayer(player: AVPlayer(url: url))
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

                    VStack(alignment: .leading, spacing: 4) {
                        Text(photo.orig_name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                        Text("拍摄：\(photo.taken_at) · 大小：\(nasFormatBytes(photo.size)) · 设备：\(photo.device_name)")
                            .font(.caption2)
                            .foregroundStyle(BLEPalette.labelGray)
                        if let statusText {
                            Text(statusText)
                                .font(.caption)
                                .foregroundStyle(Color.green)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)

                    HStack(spacing: 10) {
                        if photo.media_type == "image" {
                            Button {
                                Task { await saveToPhoneAlbum() }
                            } label: {
                                Label("存回手机相册", systemImage: "square.and.arrow.down")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(BLEPalette.accentBlue)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                        }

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

    private func saveToPhoneAlbum() async {
        do {
            let data = try await nasClient.downloadPhotoRawData(photoID: photo.id)
            guard let uiImg = UIImage(data: data) else {
                statusText = "无法解析原图格式"
                return
            }
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAsset(from: uiImg)
            }
            statusText = "已保存到 iPhone 相册"
        } catch {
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

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Button("根目录") {
                            Task { await loadDir("") }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(currentPath.isEmpty ? Color.white : BLEPalette.accentBlue)

                        let parts = currentPath.split(separator: "/").map(String.init)
                        ForEach(Array(parts.enumerated()), id: \.offset) { idx, part in
                            Text("/").foregroundStyle(BLEPalette.labelGray).font(.caption)
                            let subPath = parts[0...idx].joined(separator: "/")
                            Button(part) {
                                Task { await loadDir(subPath) }
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(idx == parts.count - 1 ? Color.white : BLEPalette.accentBlue)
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

            List {
                if items.isEmpty {
                    Text("当前目录暂无文档")
                        .font(.caption)
                        .foregroundStyle(BLEPalette.labelGray)
                        .listRowBackground(BLEPalette.sectionCard)
                } else {
                    ForEach(items) { item in
                        if item.is_dir {
                            Button {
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
                .foregroundStyle(item.is_dir ? Color.orange : BLEPalette.accentBlue)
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
        case ".docx", ".doc": return "doc.text.fill"
        case ".png", ".jpg", ".jpeg", ".webp", ".heic": return "photo.fill"
        default: return "doc.fill"
        }
    }

    private func loadDir(_ path: String) async {
        currentPath = path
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

// MARK: - 文档在线预览与编辑详情页
private struct NASDocDetailView: View {
    @ObservedObject var nasClient: NASClient
    let item: NASDocItem
    let onChanged: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var preview: NASDocPreview?
    @State private var isEditing = false
    @State private var editorText = ""
    @State private var statusText: String?
    @State private var quickLookURL: URL?
    @State private var shareURL: URL?
    @State private var showShare = false

    var body: some View {
        ZStack {
            BLEPalette.background.ignoresSafeArea()

            if let preview {
                VStack(spacing: 0) {
                    if let statusText {
                        Text(statusText)
                            .font(.caption)
                            .foregroundStyle(Color.green)
                            .padding(.vertical, 6)
                    }

                    if isEditing {
                        TextEditor(text: $editorText)
                            .font(.system(size: 14, design: .monospaced))
                            .scrollContentBackground(.hidden)
                            .background(BLEPalette.innerCard)
                            .foregroundStyle(.white)
                            .padding(10)
                    } else if preview.kind == "markdown" || preview.kind == "docx", let html = preview.html {
                        NASHTMLWebView(baseURL: URL(string: nasClient.normalizedBaseURL), bodyHTML: html)
                    } else if preview.kind == "image", let url = nasClient.tokenizedURL(preview.raw_url) {
                        AsyncImage(url: url) { phase in
                            if case .success(let img) = phase {
                                img.resizable().scaledToFit()
                            } else {
                                ProgressView().tint(.white)
                            }
                        }
                        .padding()
                    } else if let raw = preview.raw_text {
                        ScrollView {
                            Text(raw)
                                .font(.system(size: 13, design: .monospaced))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(14)
                        }
                    } else {
                        VStack(spacing: 12) {
                            Text("此文件支持原生系统预览或分享")
                                .font(.subheadline)
                                .foregroundStyle(BLEPalette.labelGray)
                            Button("使用系统 QuickLook 预览") {
                                Task { await openQuickLook() }
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            } else {
                ProgressView("正在加载文档...")
                    .tint(BLEPalette.accentBlue)
            }
        }
        .navigationTitle(item.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if preview?.kind == "markdown" || preview?.kind == "text" {
                    Button(isEditing ? "保存" : "编辑") {
                        if isEditing {
                            Task {
                                do {
                                    try await nasClient.saveDocText(relPath: item.rel_path, content: editorText)
                                    isEditing = false
                                    statusText = "已同步保存到香橙派"
                                    await loadPreview()
                                    onChanged()
                                } catch {
                                    statusText = error.localizedDescription
                                }
                            }
                        } else {
                            editorText = preview?.raw_text ?? ""
                            isEditing = true
                        }
                    }
                }

                Button {
                    Task { await openQuickLook() }
                } label: {
                    Image(systemName: "eye")
                }

                Button {
                    Task { await shareFile() }
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
            }
        }
        .task {
            await loadPreview()
        }
        .sheet(isPresented: $showShare) {
            if let shareURL {
                BackupShareSheet(items: [shareURL])
            }
        }
        .sheet(item: Binding(
            get: { quickLookURL.map { QuickLookWrapper(url: $0) } },
            set: { if $0 == nil { quickLookURL = nil } }
        )) { wrapper in
            QuickLookPreviewSheet(url: wrapper.url)
        }
    }

    private func loadPreview() async {
        do {
            preview = try await nasClient.previewDoc(relPath: item.rel_path)
        } catch {
            statusText = error.localizedDescription
        }
    }

    private func openQuickLook() async {
        if let local = try? await nasClient.downloadDocToTemp(relPath: item.rel_path, fileName: item.name) {
            quickLookURL = local
        }
    }

    private func shareFile() async {
        if let local = try? await nasClient.downloadDocToTemp(relPath: item.rel_path, fileName: item.name) {
            shareURL = local
            showShare = true
        }
    }
}

private struct QuickLookWrapper: Identifiable {
    let id = UUID()
    let url: URL
}

private struct QuickLookPreviewSheet: UIViewControllerRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    func makeUIViewController(context: Context) -> UINavigationController {
        let ql = QLPreviewController()
        ql.dataSource = context.coordinator
        return UINavigationController(rootViewController: ql)
    }

    func updateUIViewController(_ uiViewController: UINavigationController, context: Context) {}

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}

private struct NASHTMLWebView: UIViewRepresentable {
    let baseURL: URL?
    let bodyHTML: String

    func makeUIView(context: Context) -> WKWebView {
        let web = WKWebView()
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        let fullHTML = """
        <!DOCTYPE html>
        <html>
        <head>
        <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=3.0" />
        <style>
          body { font-family: -apple-system, BlinkMacSystemFont, sans-serif; background: #0b0e16; color: #f1f4fa; padding: 14px; line-height: 1.7; font-size: 15px; }
          img { max-width: 100%; height: auto; border-radius: 10px; margin: 10px 0; }
          pre { background: #141824; padding: 10px; border-radius: 8px; overflow-x: auto; font-size: 13px; }
          code { background: rgba(255,255,255,0.1); padding: 2px 5px; border-radius: 4px; }
          table { width: 100%; border-collapse: collapse; margin: 10px 0; }
          th, td { border: 1px solid rgba(255,255,255,0.18); padding: 6px 8px; font-size: 13px; text-align: left; }
          th { background: rgba(76,130,252,0.22); }
          blockquote { border-left: 3px solid #4c82fc; padding-left: 10px; color: #9aa3b8; margin: 8px 0; }
        </style>
        </head>
        <body>\(bodyHTML)</body>
        </html>
        """
        uiView.loadHTMLString(fullHTML, baseURL: baseURL)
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
                    Button("设为局域网默认 (192.168.0.25:8090)") {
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
