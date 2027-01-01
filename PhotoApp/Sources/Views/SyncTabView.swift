import Photos
import PhotosUI
import SwiftUI

struct SyncTabView: View {
    @ObservedObject var client: PhotoAPIClient
    @ObservedObject var syncManager: SelectiveSyncManager

    @State private var pickedItems: [PhotosPickerItem] = []
    @State private var showCleanupSheet = false

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientOLEDBackground(accent: PhotoPalette.accentBlue)

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 14) {
                        // 顶部状态卡
                        headerStatusCard

                        // 同步进度（队列进度 + 当前文件分片字节与速率）
                        if syncManager.isSyncing && syncManager.progressTotal > 0 {
                            VStack(alignment: .leading, spacing: 7) {
                                HStack {
                                    Text(syncManager.currentFileName.isEmpty ? "正在同步..." : syncManager.currentFileName)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Color.white)
                                        .lineLimit(1)
                                    Spacer()
                                    Text("\(syncManager.progressCurrent) / \(syncManager.progressTotal)")
                                        .font(.caption.weight(.bold).monospacedDigit())
                                        .foregroundStyle(PhotoPalette.accentBlue)
                                }
                                ProgressView(
                                    value: Double(syncManager.progressCurrent),
                                    total: Double(syncManager.progressTotal)
                                )
                                .tint(PhotoPalette.green)

                                if syncManager.fileTotalBytes > 0 {
                                    ProgressView(
                                        value: Double(syncManager.fileUploadedBytes),
                                        total: Double(syncManager.fileTotalBytes)
                                    )
                                    .tint(PhotoPalette.accentBlue)
                                    HStack {
                                        Text("\(photoFormatBytes(syncManager.fileUploadedBytes)) / \(photoFormatBytes(syncManager.fileTotalBytes))")
                                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                            .foregroundStyle(PhotoPalette.labelGray)
                                        Spacer()
                                        if syncManager.transferSpeedBytesPerSec > 100 {
                                            let isLAN = client.activeTransferRoute.contains("局域网")
                                            Text("\(photoFormatBytes(Int64(syncManager.transferSpeedBytesPerSec)))/s · \(isLAN ? "局域网 2通道" : "公网 4通道并发")")
                                                .font(.system(size: 10, weight: .bold).monospacedDigit())
                                                .foregroundStyle(PhotoPalette.cyan)
                                        } else {
                                            let isLAN = client.activeTransferRoute.contains("局域网")
                                            Text(isLAN ? "局域网 8MB×2 分片上传中" : "公网 1MB×4 并发分片中")
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundStyle(PhotoPalette.cyan)
                                        }
                                    }
                                }

                                if client.activeTransferRoute.contains("公网") {
                                    Text("提示：当前已启用公网 HTTP/2 + 1MB×4 通道并发分片加速与小图双文件流水线；连同一 Wi-Fi 自动切局域网极速直连。")
                                        .font(.system(size: 10))
                                        .foregroundStyle(PhotoPalette.amber)
                                }
                            }
                            .padding(13)
                            .liquidGlassCard(cornerRadius: 18)
                        }

                        // 操作按钮组（置于手机相册列表上方，无需滑到底部）
                        HStack(spacing: 10) {
                            Button {
                                Task { await syncManager.scanSelectedAlbums(client: client) }
                            } label: {
                                Label("扫描对比", systemImage: "magnifyingglass")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(Color.white)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 44)
                                    .liquidGlassCard(cornerRadius: 14)
                            }
                            .disabled(syncManager.isScanning || syncManager.isSyncing)

                            PhotosPicker(
                                selection: $pickedItems,
                                maxSelectionCount: nil,
                                matching: syncManager.includeVideos ? .any(of: [.images, .videos]) : .images,
                                photoLibrary: .shared()
                            ) {
                                Label("手动挑图", systemImage: "photo.on.rectangle")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(Color.white)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 44)
                                    .liquidGlassCard(cornerRadius: 14)
                            }
                            .disabled(syncManager.isScanning || syncManager.isSyncing)
                        }

                        Button {
                            if syncManager.isSyncing {
                                syncManager.cancelSync()
                            } else {
                                Task {
                                    await syncManager.startIncrementalSync(client: client)
                                    await client.refreshProfile()
                                }
                            }
                        } label: {
                            Label(
                                syncManager.isPausing ? "正在暂停..." : (syncManager.isSyncing ? "暂停同步" : "立即增量同步所选相册"),
                                systemImage: syncManager.isSyncing ? "pause.fill" : "arrow.up.circle.fill"
                            )
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Color.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .background(syncManager.isSyncing ? PhotoPalette.amber : PhotoPalette.accentBlue)
                            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 15, style: .continuous)
                                    .stroke(Color.white.opacity(0.28), lineWidth: 0.8)
                            }
                        }
                        .disabled(syncManager.isScanning || syncManager.isPausing)

                        // 安全清理手机本地副本（绝不删 NAS）
                        if !syncManager.backedUpItems.isEmpty {
                            Button {
                                showCleanupSheet = true
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "sparkles")
                                        .foregroundStyle(PhotoPalette.green)
                                    Text("清理手机已备份本地副本（可省 \(photoFormatBytes(syncManager.releasableBytes)) · 绝不删 NAS）")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Color(red: 0.56, green: 0.93, blue: 0.69))
                                        .multilineTextAlignment(.leading)
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption2)
                                        .foregroundStyle(PhotoPalette.green)
                                }
                                .padding(12)
                                .background(PhotoPalette.green.opacity(0.12))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .stroke(PhotoPalette.green.opacity(0.32), lineWidth: 0.8)
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .disabled(syncManager.isSyncing || syncManager.isCleaning)
                        }

                        // 默认上传可见性与含视频开关
                        uploadPreferencesCard

                        // 可选择手机相册勾选列表
                        selectiveAlbumsCard

                        Color.clear.frame(height: 82)
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 6)
                }
            }
            .navigationTitle("相册同步")
            .navigationBarTitleDisplayMode(.large)
            .task {
                await syncManager.requestPermissionAndLoadAlbums()
            }
            .onChange(of: pickedItems) { _, newItems in
                guard !newItems.isEmpty else { return }
                let copy = newItems
                pickedItems = []
                Task {
                    await syncManager.uploadPickedPhotos(copy, client: client)
                    await client.refreshProfile()
                }
            }
            .onChange(of: syncManager.includeVideos) { _, _ in
                Task { await syncManager.loadPhoneAlbums() }
            }
            .sheet(isPresented: $showCleanupSheet) {
                LocalCleanupSheet(client: client, syncManager: syncManager)
            }
        }
    }

    private var headerStatusCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(client.storageSummary?.hostname ?? "家庭香橙派 NAS")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Color.white)
                    if let disk = client.storageSummary?.disk {
                        Text("可用 \(photoFormatBytes(disk.available_bytes)) / 共 \(photoFormatBytes(disk.total_bytes))")
                            .font(.caption2)
                            .foregroundStyle(PhotoPalette.labelGray)
                    }
                }
                Spacer()
                if !client.activeTransferRoute.isEmpty {
                    let isLAN = client.activeTransferRoute.contains("局域网")
                    let routeBadge = isLAN ? "局域网极速直连" : "公网 4通道并发分片"
                    HStack(spacing: 5) {
                        Circle()
                            .fill(isLAN ? PhotoPalette.green : PhotoPalette.accentBlue)
                            .frame(width: 7, height: 7)
                        Text(routeBadge)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(isLAN ? PhotoPalette.green : PhotoPalette.accentBlue)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .liquidGlassCapsule(borderColor: (isLAN ? PhotoPalette.green : PhotoPalette.accentBlue).opacity(0.45))
                }
            }

            if let disk = client.storageSummary?.disk, disk.total_bytes > 0 {
                let ratio = min(1.0, max(0.0, Double(disk.used_bytes) / Double(disk.total_bytes)))
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.10))
                        Capsule()
                            .fill(LinearGradient(colors: [PhotoPalette.accentBlue, PhotoPalette.green], startPoint: .leading, endPoint: .trailing))
                            .frame(width: geo.size.width * ratio)
                    }
                }
                .frame(height: 6)
            }

            HStack(spacing: 7) {
                statBox(value: "\(syncManager.scannedItems.count)", label: "已扫描", color: .white)
                statBox(value: "\(syncManager.backedUpItems.count)", label: "已同步", color: PhotoPalette.green)
                statBox(value: "\(syncManager.pendingItems.count)", label: "待同步", color: PhotoPalette.accentBlue)
                statBox(value: photoFormatBytes(syncManager.releasableBytes), label: "可省空间", color: PhotoPalette.amber)
            }

            Text(syncManager.statusMessage)
                .font(.caption2)
                .foregroundStyle(PhotoPalette.labelGray)
            if let err = syncManager.lastError {
                Text(err)
                    .font(.caption2)
                    .foregroundStyle(PhotoPalette.danger)
            }
        }
        .padding(14)
        .liquidGlassCard(cornerRadius: 20)
    }

    private func statBox(value: String, label: String, color: Color) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(color)
                .lineLimit(1)
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(PhotoPalette.labelGray)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 7)
        .background(PhotoPalette.innerCard)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var uploadPreferencesCard: some View {
        VStack(spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("新上传默认可见性")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.white)
                    Text("上传后可在大图详情随时切换全家/私密")
                        .font(.system(size: 10))
                        .foregroundStyle(PhotoPalette.labelGray)
                }
                Spacer()
                HStack(spacing: 2) {
                    ForEach(PhotoVisibility.allCases) { vis in
                        let active = syncManager.defaultVisibility == vis
                        Button {
                            syncManager.defaultVisibility = vis
                        } label: {
                            Text(vis.shortTitle)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(active ? Color.white : PhotoPalette.labelGray)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background {
                                    if active {
                                        Capsule().fill(vis == .private ? PhotoPalette.violet : PhotoPalette.accentBlue)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(PhotoPalette.innerCard)
                .clipShape(Capsule())
            }

            Divider().background(Color.white.opacity(0.09))

            Toggle(isOn: $syncManager.includeVideos) {
                Text("同步视频文件（保留原画质与拍摄时间）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.white)
            }
            .tint(PhotoPalette.accentBlue)
        }
        .padding(13)
        .liquidGlassCard(cornerRadius: 18)
    }

    private var selectiveAlbumsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("选择要同步的手机相册")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color.white)
                Spacer()
                Text("已选 \(syncManager.selectedAlbumIDs.count) / \(syncManager.phoneAlbums.count)")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(PhotoPalette.accentBlue)
            }

            if syncManager.phoneAlbums.isEmpty {
                Text("未获取到手机相册列表，请确认已授权「完全访问」照片权限。")
                    .font(.caption)
                    .foregroundStyle(PhotoPalette.labelGray)
                    .padding(.vertical, 10)
            } else {
                ForEach(syncManager.phoneAlbums) { album in
                    let isOn = syncManager.selectedAlbumIDs.contains(album.id)
                    HStack(spacing: 10) {
                        AlbumCoverThumb(asset: album.coverAsset)
                            .frame(width: 40, height: 40)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                        VStack(alignment: .leading, spacing: 2) {
                            Text(album.title)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Color.white)
                            Text("\(album.count) 项 · \(album.isSmartAlbum ? "系统相簿" : "自建相簿")")
                                .font(.system(size: 10))
                                .foregroundStyle(PhotoPalette.labelGray)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { isOn },
                            set: { _ in syncManager.toggleAlbum(album.id) }
                        ))
                        .labelsHidden()
                        .tint(PhotoPalette.green)
                    }
                    .padding(8)
                    .background(PhotoPalette.innerCard)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
        }
        .padding(14)
        .liquidGlassCard(cornerRadius: 20)
    }
}

private struct AlbumCoverThumb: View {
    let asset: PHAsset?
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Color.white.opacity(0.08)
            }
        }
        .onAppear {
            guard let asset else { return }
            let opts = PHImageRequestOptions()
            opts.deliveryMode = .opportunistic
            opts.resizeMode = .fast
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: 120, height: 120),
                contentMode: .aspectFill,
                options: opts
            ) { img, _ in
                if let img { self.image = img }
            }
        }
    }
}

private struct LocalCleanupSheet: View {
    @ObservedObject var client: PhotoAPIClient
    @ObservedObject var syncManager: SelectiveSyncManager
    @Environment(\.dismiss) private var dismiss
    @State private var selectedIDs: Set<String> = []
    @State private var msg: String?

    private let columns = [
        GridItem(.flexible(), spacing: 5),
        GridItem(.flexible(), spacing: 5),
        GridItem(.flexible(), spacing: 5)
    ]

    private var selectedItems: [LocalPhotoAsset] {
        syncManager.backedUpItems.filter { selectedIDs.contains($0.id) }
    }

    private var selectedBytes: Int64 {
        selectedItems.reduce(0) { $0 + $1.estimatedSize }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PhotoPalette.background.ignoresSafeArea()
                VStack(spacing: 10) {
                    Text("仅列出已通过 SHA-256 核验安全归档至 NAS 的照片。\n清理仅移入 iPhone「最近删除」30 天，绝不影响 NAS 原件。")
                        .font(.caption)
                        .foregroundStyle(PhotoPalette.labelGray)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                        .padding(.top, 8)

                    if let msg {
                        Text(msg)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(PhotoPalette.green)
                    }

                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 5) {
                            ForEach(syncManager.backedUpItems) { item in
                                let on = selectedIDs.contains(item.id)
                                Button {
                                    if on { selectedIDs.remove(item.id) } else { selectedIDs.insert(item.id) }
                                } label: {
                                    ZStack(alignment: .topTrailing) {
                                        AlbumCoverThumb(asset: item.asset)
                                            .frame(height: 108)
                                            .frame(maxWidth: .infinity)
                                            .clipped()
                                            .opacity(on ? 1.0 : 0.55)
                                        Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                            .font(.title3)
                                            .foregroundStyle(on ? PhotoPalette.green : Color.white)
                                            .padding(6)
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
                                let count = try await syncManager.cleanBackedUpLocalPhotos(selectedItems, client: client)
                                msg = "已清理 \(count) 项本地副本"
                                if syncManager.backedUpItems.isEmpty { dismiss() }
                            } catch {
                                msg = error.localizedDescription
                            }
                        }
                    } label: {
                        Text("从手机清理所选 \(selectedItems.count) 项（\(photoFormatBytes(selectedBytes))）")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Color.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(selectedItems.isEmpty ? Color.gray : PhotoPalette.danger)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .disabled(selectedItems.isEmpty || syncManager.isCleaning)
                    .padding(14)
                }
            }
            .navigationTitle("清理手机本地空间")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                selectedIDs = Set(syncManager.backedUpItems.map(\.id))
            }
        }
        .preferredColorScheme(.dark)
    }
}
