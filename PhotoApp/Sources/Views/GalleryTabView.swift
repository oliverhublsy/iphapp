import LocalAuthentication
import SwiftUI
import UIKit

private struct GalleryTopBarHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 76
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct GalleryTabView: View {
    @ObservedObject var client: PhotoAPIClient
    @AppStorage("xiaoo_photo_private_faceid_v1") private var privateLockEnabled: Bool = true

    @State private var scope: GalleryScope = .family
    @State private var density: GridDensity = .standard3
    @State private var selectedOwnerId: Int? = nil
    @State private var members: [FamilyUser] = []
    @State private var photos: [RemotePhotoItem] = []
    @State private var page = 1
    @State private var totalFiltered = 0
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var isPrivateUnlocked = false
    @State private var lockError: String?
    @State private var storageWarning: String?
    @State private var selectedPhoto: RemotePhotoItem?
    @State private var topBarHeight: CGFloat = 76

    private var availableScopes: [GalleryScope] {
        client.isSuperAdmin
            ? [.all, .family, .mine, .privateVault]
            : [.family, .mine, .privateVault]
    }

    var body: some View {
        ZStack(alignment: .top) {
            PhotoPalette.background.ignoresSafeArea()

            // Edge-to-Edge 可缩放照片网格
            if scope == .privateVault && privateLockEnabled && !isPrivateUnlocked {
                privateLockPlaceholder
            } else if photos.isEmpty && !isLoading {
                emptyStateView
            } else {
                ZoomablePhotoGridView(
                    photos: photos,
                    density: $density,
                    client: client,
                    onSelectPhoto: { photo in selectedPhoto = photo },
                    onLoadMore: { Task { await loadMoreIfNeeded() } },
                    onRefresh: { Task { await reload(reset: true) } },
                    topInset: topBarHeight,
                    bottomInset: 64
                )
                .ignoresSafeArea()
            }

            // 顶部紧凑深色底栏 + 悬浮液态玻璃控制栏（紧贴日期吸顶头，杜绝图片露缝）
            VStack(spacing: 6) {
                // 第一行：标题 + 范围分段液态玻璃胶囊
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [Color(red: 0.10, green: 0.49, blue: 1.0), Color(red: 0.49, green: 0.30, blue: 1.0)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 24, height: 24)
                            .overlay {
                                Circle().stroke(Color.white, lineWidth: 2.6).padding(5)
                            }
                        Text("相册")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(Color.white)
                    }

                    Spacer()

                    HStack(spacing: 2) {
                        ForEach(availableScopes) { sc in
                            let active = sc == scope
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                switchScope(sc)
                            } label: {
                                Text(sc.label)
                                    .font(.system(size: 12, weight: active ? .bold : .semibold))
                                    .foregroundStyle(active ? Color.white : Color.white.opacity(0.70))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .background {
                                        if active {
                                            Capsule(style: .continuous)
                                                .fill(activeScopeTint(sc))
                                                .overlay {
                                                    Capsule(style: .continuous)
                                                        .stroke(Color.white.opacity(0.30), lineWidth: 0.7)
                                                }
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(3)
                    .liquidGlassCapsule()
                }

                // 第二行：成员筛选头像条 + 列数密度切换按钮（支持双指捏合或点击轮切）
                HStack(spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            memberChip(id: nil, name: "全部家人", colorHex: "#4D82FC")
                            ForEach(members) { m in
                                memberChip(id: m.id, name: m.display_name, colorHex: m.avatar_color)
                            }
                        }
                    }
                    .opacity((scope == .mine) ? 0.35 : 1.0)
                    .allowsHitTesting(scope != .mine)

                    Menu {
                        ForEach(GridDensity.allCases) { d in
                            Button {
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                    density = d
                                }
                            } label: {
                                Label(d.label, systemImage: d == density ? "checkmark" : "square.grid.3x3")
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 10, weight: .bold))
                            Text(density.shortLabel)
                                .font(.system(size: 11, weight: .bold).monospacedDigit())
                        }
                        .foregroundStyle(Color(red: 0.62, green: 0.76, blue: 1.0))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .liquidGlassCapsule(borderColor: PhotoPalette.accentBlue.opacity(0.45))
                    }
                }

                if let storageWarning, !storageWarning.isEmpty {
                    Text(storageWarning)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(PhotoPalette.amber)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .liquidGlassCapsule(tint: PhotoPalette.amber, borderColor: PhotoPalette.amber.opacity(0.4))
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 4)
            .padding(.bottom, 4)
            .background {
                Color.black.opacity(0.88)
                    .ignoresSafeArea(edges: .top)
            }
            .background {
                GeometryReader { geo in
                    Color.clear.preference(key: GalleryTopBarHeightKey.self, value: geo.size.height)
                }
            }
            .onPreferenceChange(GalleryTopBarHeightKey.self) { newHeight in
                if abs(newHeight - topBarHeight) > 0.5 && newHeight > 20 {
                    topBarHeight = newHeight
                }
            }
        }
        .onChange(of: density) { _, newDensity in
            if newDensity.columns >= 13 && photos.count < totalFiltered && photos.count < 900 {
                Task { await loadMoreIfNeeded() }
            }
        }
        .task {
            await loadMembers()
            await reload(reset: true)
        }
        .fullScreenCover(item: $selectedPhoto) { photo in
            PhotoDetailPagerView(
                client: client,
                photos: photos,
                initialPhoto: photo,
                onPhotoUpdated: { updated in
                    if let idx = photos.firstIndex(where: { $0.id == updated.id }) {
                        if (scope == .family && updated.isPrivate) || (scope == .privateVault && !updated.isPrivate) {
                            photos.remove(at: idx)
                        } else {
                            photos[idx] = updated
                        }
                    }
                }
            )
        }
    }

    private func activeScopeTint(_ sc: GalleryScope) -> Color {
        switch sc {
        case .all: return PhotoPalette.amber.opacity(0.55)
        case .privateVault: return PhotoPalette.violet.opacity(0.62)
        default: return PhotoPalette.accentBlue.opacity(0.68)
        }
    }

    private func memberChip(id: Int?, name: String, colorHex: String) -> some View {
        let active = selectedOwnerId == id
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            selectedOwnerId = id
            Task { await reload(reset: true) }
        } label: {
            HStack(spacing: 5) {
                if id != nil {
                    AvatarCircleView(name: name, hexColor: colorHex, size: 18)
                }
                Text(name)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(active ? Color.white : Color.white.opacity(0.75))
            }
            .padding(.leading, id == nil ? 10 : 4)
            .padding(.trailing, 10)
            .padding(.vertical, 5)
            .liquidGlassCapsule(
                tint: active ? PhotoPalette.accentBlue : nil,
                borderColor: active ? PhotoPalette.accentBlue.opacity(0.72) : Color.white.opacity(0.18)
            )
        }
        .buttonStyle(.plain)
    }

    private var privateLockPlaceholder: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 52))
                .foregroundStyle(PhotoPalette.violet)
            Text("私密空间已锁定")
                .font(.title3.weight(.bold))
                .foregroundStyle(Color.white)
            Text("私密照片对其他家庭成员完全隐藏\n仅本人与超级管理员可见")
                .font(.caption)
                .foregroundStyle(PhotoPalette.labelGray)
                .multilineTextAlignment(.center)
            if let lockError {
                Text(lockError)
                    .font(.caption2)
                    .foregroundStyle(PhotoPalette.danger)
            }
            Button {
                unlockPrivateVault()
            } label: {
                Label("使用 Face ID / 密码解锁", systemImage: "faceid")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                    .background(PhotoPalette.violet)
                    .clipShape(Capsule())
            }
            Spacer()
        }
        .padding(24)
    }

    private var emptyStateView: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: scope == .privateVault ? "lock.open" : "photo.on.rectangle.angled")
                .font(.system(size: 46))
                .foregroundStyle(PhotoPalette.labelGray.opacity(0.7))
            Text(scope == .privateVault ? "私密保险箱暂无照片" : "这里还没有照片")
                .font(.headline)
                .foregroundStyle(Color.white)
            Text("前往底部「同步」勾选手机相册即可无损上传至家庭 NAS")
                .font(.caption)
                .foregroundStyle(PhotoPalette.labelGray)
                .multilineTextAlignment(.center)
            Button("重新加载") {
                Task { await reload(reset: true) }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(PhotoPalette.accentBlue)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .liquidGlassCapsule(borderColor: PhotoPalette.accentBlue.opacity(0.45))
            Spacer()
        }
        .padding(24)
    }

    private func switchScope(_ newScope: GalleryScope) {
        scope = newScope
        if newScope == .privateVault && privateLockEnabled && !isPrivateUnlocked {
            unlockPrivateVault()
            return
        }
        Task { await reload(reset: true) }
    }

    private func unlockPrivateVault() {
        let context = LAContext()
        var err: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else {
            isPrivateUnlocked = true
            Task { await reload(reset: true) }
            return
        }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "验证身份以查看个人私密相册") { success, evalError in
            DispatchQueue.main.async {
                if success {
                    self.lockError = nil
                    self.isPrivateUnlocked = true
                    Task { await self.reload(reset: true) }
                } else {
                    self.lockError = evalError?.localizedDescription ?? "验证未通过"
                }
            }
        }
    }

    private func loadMembers() async {
        do {
            let resp = try await client.listUsers()
            members = resp.users
        } catch {}
    }

    private func reload(reset: Bool) async {
        guard !isLoading else { return }
        if reset {
            page = 1
        }
        isLoading = true
        defer { isLoading = false }
        do {
            let allPriv = (scope == .privateVault && client.isSuperAdmin && selectedOwnerId == nil)
            let ownerArg = (scope == .mine) ? nil : selectedOwnerId
            let resp = try await client.listPhotos(
                scope: scope,
                ownerId: ownerArg,
                allPrivate: allPriv,
                page: page,
                limit: 300
            )
            storageWarning = resp.storage_warning
            if reset {
                photos = resp.items
            } else {
                let existing = Set(photos.map(\.id))
                photos.append(contentsOf: resp.items.filter { !existing.contains($0.id) })
            }
            totalFiltered = resp.filtered_total
        } catch {
            storageWarning = error.localizedDescription
        }
    }

    private func loadMoreIfNeeded() async {
        guard !isLoading && !isLoadingMore && photos.count < totalFiltered else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        page += 1
        await reload(reset: false)
    }
}
