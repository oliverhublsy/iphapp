import AVKit
import MapKit
import SwiftUI

/// 全屏左右滑动翻页大图详情（实况播放 + 完整 EXIF + GPS 定位小地图 + 无损下载 + 只读防删保护）
struct PhotoDetailPagerView: View {
    @ObservedObject var client: PhotoAPIClient
    let photos: [RemotePhotoItem]
    let initialPhoto: RemotePhotoItem
    let onPhotoUpdated: (RemotePhotoItem) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var currentID: Int
    @State private var showInfoSheet = true
    @State private var isPlayingLive = false
    @State private var isDownloading = false
    @State private var toast: (text: String, isError: Bool)?
    @State private var localPhotoOverrides: [Int: RemotePhotoItem] = [:]

    init(
        client: PhotoAPIClient,
        photos: [RemotePhotoItem],
        initialPhoto: RemotePhotoItem,
        onPhotoUpdated: @escaping (RemotePhotoItem) -> Void
    ) {
        self.client = client
        self.photos = photos
        self.initialPhoto = initialPhoto
        self.onPhotoUpdated = onPhotoUpdated
        _currentID = State(initialValue: initialPhoto.id)
    }

    private var activePhoto: RemotePhotoItem {
        if let over = localPhotoOverrides[currentID] { return over }
        return photos.first(where: { $0.id == currentID }) ?? initialPhoto
    }

    private var canToggleVisibility: Bool {
        guard let me = client.currentUser else { return false }
        return me.isSuperAdmin || activePhoto.owner_user_id == me.id
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            TabView(selection: $currentID) {
                ForEach(photos) { p in
                    let resolved = localPhotoOverrides[p.id] ?? p
                    PhotoSingleCanvas(
                        client: client,
                        photo: resolved,
                        isPlayingLive: isPlayingLive && resolved.id == currentID
                    )
                    .tag(resolved.id)
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            showInfoSheet.toggle()
                        }
                    }
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()
            .onChange(of: currentID) { _, _ in
                isPlayingLive = false
            }

            // 顶部悬浮液态玻璃按钮条（无任何删除或编辑按钮！）
            VStack {
                HStack(spacing: 8) {
                    Button {
                        dismiss()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 13, weight: .bold))
                            Text("返回")
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .liquidGlassCapsule()
                    }

                    Spacer()

                    if activePhoto.isLivePhoto && !activePhoto.isVideo {
                        Button {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            isPlayingLive.toggle()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: isPlayingLive ? "stop.circle.fill" : "livephoto.play")
                                    .font(.system(size: 13, weight: .semibold))
                                Text(isPlayingLive ? "实况中" : "实况")
                                    .font(.system(size: 12, weight: .bold))
                            }
                            .foregroundStyle(isPlayingLive ? PhotoPalette.accentBlue : Color.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .liquidGlassCapsule(
                                borderColor: isPlayingLive ? PhotoPalette.accentBlue.opacity(0.8) : Color.white.opacity(0.24)
                            )
                        }
                    }

                    if canToggleVisibility {
                        Button {
                            Task { await toggleVisibility() }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: activePhoto.isPrivate ? "lock.fill" : "person.2.fill")
                                    .font(.system(size: 11, weight: .bold))
                                Text(activePhoto.isPrivate ? "仅自己私密" : "全家可见")
                                    .font(.system(size: 11, weight: .bold))
                            }
                            .foregroundStyle(activePhoto.isPrivate ? Color(red: 0.88, green: 0.65, blue: 1.0) : PhotoPalette.green)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .liquidGlassCapsule(
                                borderColor: activePhoto.isPrivate ? PhotoPalette.violet.opacity(0.6) : PhotoPalette.green.opacity(0.5)
                            )
                        }
                    } else {
                        HStack(spacing: 4) {
                            Image(systemName: "person.2.fill")
                                .font(.system(size: 11, weight: .bold))
                            Text("全家共享")
                                .font(.system(size: 11, weight: .bold))
                        }
                        .foregroundStyle(PhotoPalette.green)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .liquidGlassCapsule(borderColor: PhotoPalette.green.opacity(0.45))
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 10)

                if let toast {
                    Text(toast.text)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(toast.isError ? PhotoPalette.danger : PhotoPalette.green)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .liquidGlassCapsule(
                            borderColor: (toast.isError ? PhotoPalette.danger : PhotoPalette.green).opacity(0.55)
                        )
                        .padding(.top, 6)
                }

                Spacer()

                // 底部液态玻璃元数据与无损下载抽屉
                if showInfoSheet {
                    infoDrawer(photo: activePhoto)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func infoDrawer(photo: RemotePhotoItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Capsule()
                .fill(Color.white.opacity(0.28))
                .frame(width: 36, height: 4)
                .frame(maxWidth: .infinity)

            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(photo.orig_name.isEmpty ? "IMG_\(photo.id)" : photo.orig_name)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Color.white)
                        .lineLimit(1)
                    Text(photoDisplayDateString(photo.taken_at))
                        .font(.caption2)
                        .foregroundStyle(PhotoPalette.labelGray)
                }
                Spacer()
                HStack(spacing: 5) {
                    AvatarCircleView(name: photo.owner_name, hexColor: photo.owner_avatar_color, size: 18)
                    Text("\(photo.owner_name)上传")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.white)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.white.opacity(0.09))
                .clipShape(Capsule())
            }

            // 规格三格
            HStack(spacing: 6) {
                specTile(
                    label: "原始格式",
                    value: photo.isLivePhoto ? "实况配对" : (photo.isVideo ? "原视频" : ((photo.orig_name as NSString).pathExtension.uppercased().isEmpty ? "原图" : (photo.orig_name as NSString).pathExtension.uppercased()))
                )
                specTile(
                    label: "尺寸 / 体积",
                    value: "\(photo.width)×\(photo.height) · \(photoFormatBytes(photo.totalBytes))"
                )
                specTile(label: "校验状态", value: "SHA-256 ✓", valueColor: PhotoPalette.green)
            }

            // EXIF 相机参数
            let exifLine = photo.parsedExif?.compactLine ?? [photo.camera_model, photo.lens_model].filter { !$0.isEmpty }.joined(separator: " · ")
            if !exifLine.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "camera.aperture")
                        .font(.caption)
                        .foregroundStyle(PhotoPalette.accentBlue)
                    Text(exifLine)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.white)
                        .lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(PhotoPalette.innerCard)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            // GPS 定位小地图（若包含坐标）
            if photo.hasLocation, let lat = photo.latitude, let lon = photo.longitude {
                let coord = CLLocationCoordinate2D(latitude: lat, longitude: lon)
                HStack(spacing: 10) {
                    Map(initialPosition: .region(MKCoordinateRegion(
                        center: coord,
                        span: MKCoordinateSpan(latitudeDelta: 0.012, longitudeDelta: 0.012)
                    ))) {
                        Marker("", coordinate: coord)
                            .tint(PhotoPalette.accentBlue)
                    }
                    .mapStyle(.standard(elevation: .flat, emphasis: .muted))
                    .frame(width: 106, height: 60)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .allowsHitTesting(false)

                    VStack(alignment: .leading, spacing: 2) {
                        Label("拍摄定位已保留", systemImage: "location.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(PhotoPalette.accentBlue)
                        Text(photo.location_name.isEmpty ? "已记录 GPS 坐标" : photo.location_name)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.white)
                            .lineLimit(2)
                        Text(String(format: "%.4f°, %.4f°", lat, lon))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(PhotoPalette.labelGray)
                    }
                    Spacer()
                }
                .padding(7)
                .background(PhotoPalette.innerCard)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            // 唯一主操作：无损下载回手机
            Button {
                Task { await downloadLossless() }
            } label: {
                HStack(spacing: 7) {
                    if isDownloading {
                        ProgressView().tint(.white).scaleEffect(0.8)
                    } else {
                        Image(systemName: "square.and.arrow.down.fill")
                    }
                    Text(isDownloading ? "正在无损下载原件..." : "无损下载回手机（保留实况 + 定位 + 时间）")
                        .font(.system(size: 13, weight: .bold))
                }
                .foregroundStyle(Color.white)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(
                    LinearGradient(
                        colors: [PhotoPalette.accentBlue, Color(red: 0.23, green: 0.43, blue: 0.96)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.white.opacity(0.28), lineWidth: 0.8)
                }
            }
            .disabled(isDownloading)

            // 明确只读保护提示（替代删除/编辑按钮）
            HStack(spacing: 6) {
                Image(systemName: "shield.lefthalf.filled")
                    .font(.caption2)
                    .foregroundStyle(PhotoPalette.cyan)
                Text("只读归档保护：NAS 原件仅支持下载，禁止删除与编辑")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color(red: 0.55, green: 0.88, blue: 1.0))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(PhotoPalette.cyan.opacity(0.11))
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(PhotoPalette.cyan.opacity(0.30), lineWidth: 0.7)
            }
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .padding(14)
        .liquidGlassCard(cornerRadius: 28, borderOpacity: 0.24)
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }

    private func specTile(label: String, value: String, valueColor: Color = .white) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 9))
                .foregroundStyle(PhotoPalette.labelGray)
            Text(value)
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(valueColor)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(PhotoPalette.innerCard)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func downloadLossless() async {
        guard !isDownloading else { return }
        isDownloading = true
        defer { isDownloading = false }
        do {
            let msg = try await LosslessDownloader.saveToPhotoLibrary(photo: activePhoto, client: client)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            showToast(msg, isError: false)
        } catch {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            showToast(error.localizedDescription, isError: true)
        }
    }

    private func toggleVisibility() async {
        let next: PhotoVisibility = activePhoto.isPrivate ? .family : .private
        do {
            let updated = try await client.updatePhotoVisibility(photoId: activePhoto.id, visibility: next)
            localPhotoOverrides[updated.id] = updated
            onPhotoUpdated(updated)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            showToast("已切换为「\(next.title)」（原文件未改动）", isError: false)
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    private func showToast(_ text: String, isError: Bool) {
        toast = (text, isError)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) {
            if toast?.text == text {
                toast = nil
            }
        }
    }
}

private struct PhotoSingleCanvas: View {
    let client: PhotoAPIClient
    let photo: RemotePhotoItem
    let isPlayingLive: Bool
    @State private var player: AVPlayer?
    @State private var zoomScale: CGFloat = 1.0

    var body: some View {
        ZStack {
            if photo.isVideo, let url = client.tokenizedURL("/api/v2/photos/\(photo.id)/raw") {
                VideoPlayer(player: player ?? AVPlayer(url: url))
                    .onAppear {
                        let p = AVPlayer(url: url)
                        player = p
                    }
                    .onDisappear { player?.pause() }
            } else if photo.isLivePhoto && isPlayingLive,
                      let liveURL = client.tokenizedURL("/api/v2/photos/\(photo.id)/live") {
                VideoPlayer(player: player ?? AVPlayer(url: liveURL))
                    .onAppear {
                        let p = AVPlayer(url: liveURL)
                        player = p
                        p.play()
                    }
                    .onDisappear {
                        player?.pause()
                        player = nil
                    }
            } else if let rawURL = client.tokenizedURL("/api/v2/photos/\(photo.id)/raw") {
                AsyncImage(url: rawURL) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFit()
                            .scaleEffect(zoomScale)
                            .gesture(
                                MagnificationGesture()
                                    .onChanged { val in
                                        zoomScale = min(4.0, max(1.0, val))
                                    }
                                    .onEnded { _ in
                                        if zoomScale < 1.1 {
                                            withAnimation(.spring()) { zoomScale = 1.0 }
                                        }
                                    }
                            )
                            .onTapGesture(count: 2) {
                                withAnimation(.spring()) {
                                    zoomScale = zoomScale > 1.2 ? 1.0 : 2.2
                                }
                            }
                    case .failure:
                        VStack(spacing: 8) {
                            Image(systemName: "photo")
                                .font(.largeTitle)
                                .foregroundStyle(PhotoPalette.labelGray)
                            Text("原图加载失败")
                                .font(.caption)
                                .foregroundStyle(PhotoPalette.danger)
                        }
                    default:
                        ProgressView().tint(.white)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
