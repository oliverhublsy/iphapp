import SwiftUI

struct MembersTabView: View {
    @ObservedObject var client: PhotoAPIClient

    @State private var users: [FamilyUser] = []
    @State private var isLoading = false
    @State private var errorMsg: String?
    @State private var showCreateSheet = false
    @State private var editingUser: FamilyUser?
    @State private var adminPrivatePhotos: [RemotePhotoItem] = []
    @State private var showAdminPrivateSheet: RemotePhotoItem?

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientOLEDBackground(accent: client.isSuperAdmin ? PhotoPalette.amber : PhotoPalette.accentBlue)

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 12) {
                        // 全员只读防删基线提示条
                        HStack(spacing: 8) {
                            Image(systemName: "shield.lefthalf.filled")
                                .foregroundStyle(PhotoPalette.cyan)
                            Text("全员权限基线：可上传 ✓ · 可无损下载 ✓ · 禁止删改 NAS 原件 ✕")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color(red: 0.72, green: 0.91, blue: 1.0))
                            Spacer()
                        }
                        .padding(11)
                        .liquidGlassCard(cornerRadius: 14, tint: PhotoPalette.cyan, borderOpacity: 0.28)

                        if let errorMsg {
                            Text(errorMsg)
                                .font(.caption)
                                .foregroundStyle(PhotoPalette.danger)
                        }

                        // 成员列表卡片
                        ForEach(users) { user in
                            memberCard(user)
                        }

                        // 超管专属：全库私密穿透预览区
                        if client.isSuperAdmin {
                            adminPenetrationCard
                        } else {
                            VStack(spacing: 5) {
                                Label("成员隐私隔离已生效", systemImage: "lock.fill")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(Color.white)
                                Text("您无法查看其他家庭成员标记为私密的照片，亦无权管理账号。")
                                    .font(.caption2)
                                    .foregroundStyle(PhotoPalette.labelGray)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(14)
                            .liquidGlassCard(cornerRadius: 16)
                        }

                        Color.clear.frame(height: 82)
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 6)
                }
                .refreshable {
                    await loadData()
                }
            }
            .navigationTitle("人员管理")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                if client.isSuperAdmin {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            showCreateSheet = true
                        } label: {
                            Label("新增成员", systemImage: "person.badge.plus")
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                }
            }
            .task {
                await loadData()
            }
            .sheet(isPresented: $showCreateSheet) {
                UserEditorSheet(client: client, existing: nil) {
                    Task { await loadData() }
                }
            }
            .sheet(item: $editingUser) { target in
                UserEditorSheet(client: client, existing: target) {
                    Task { await loadData() }
                }
            }
            .fullScreenCover(item: $showAdminPrivateSheet) { photo in
                PhotoDetailPagerView(
                    client: client,
                    photos: adminPrivatePhotos,
                    initialPhoto: photo,
                    onPhotoUpdated: { _ in Task { await loadData() } }
                )
            }
        }
    }

    private func memberCard(_ user: FamilyUser) -> some View {
        let isMe = user.id == client.currentUser?.id
        let used = user.used_bytes ?? 0
        let totalCount = user.total_count ?? 0
        let privCount = user.private_count ?? 0
        let ratio: Double = {
            if user.quota_bytes > 0 {
                return min(1.0, max(0.0, Double(used) / Double(user.quota_bytes)))
            }
            return totalCount > 0 ? 0.32 : 0.04
        }()

        return Button {
            if client.isSuperAdmin {
                editingUser = user
            }
        } label: {
            VStack(spacing: 9) {
                HStack(spacing: 10) {
                    AvatarCircleView(name: user.display_name, hexColor: user.avatar_color, size: 42)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(user.display_name)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(Color.white)
                            Text(user.isSuperAdmin ? "超管 · 全库" : "普通成员")
                                .font(.system(size: 9.5, weight: .bold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background((user.isSuperAdmin ? PhotoPalette.amber : Color.white).opacity(user.isSuperAdmin ? 0.22 : 0.10))
                                .foregroundStyle(user.isSuperAdmin ? PhotoPalette.amber : PhotoPalette.labelGray)
                                .clipShape(Capsule())
                            if isMe {
                                Text("当前")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .foregroundStyle(PhotoPalette.accentBlue)
                            }
                            if !user.is_active {
                                Text("已停用")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .foregroundStyle(PhotoPalette.danger)
                            }
                        }

                        if client.isSuperAdmin || isMe {
                            Text("账号 @\(user.username) · 共 \(totalCount) 项\(privCount > 0 ? "（含私密 \(privCount)）" : "") · \(photoFormatBytes(used))")
                                .font(.caption2)
                                .foregroundStyle(PhotoPalette.labelGray)
                        } else {
                            Text("共享 \(user.shared_count ?? 0) 项 · 个人私密已隐藏")
                                .font(.caption2)
                                .foregroundStyle(PhotoPalette.labelGray)
                        }
                    }

                    Spacer()

                    VStack(alignment: .trailing, spacing: 2) {
                        Text("传/下 ✓")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(PhotoPalette.green)
                        Text("删/改 ✕")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(PhotoPalette.danger)
                    }
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.08))
                        Capsule()
                            .fill(photoColor(fromHex: user.avatar_color))
                            .frame(width: geo.size.width * ratio)
                    }
                }
                .frame(height: 4)
            }
            .padding(13)
            .liquidGlassCard(
                cornerRadius: 18,
                borderOpacity: user.isSuperAdmin ? 0.34 : (isMe ? 0.32 : 0.16)
            )
        }
        .buttonStyle(.plain)
    }

    private var adminPenetrationCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("超管全库穿透（含成员私密照）", systemImage: "eye.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color(red: 0.90, green: 0.72, blue: 1.0))
                Spacer()
                Text("共 \(adminPrivatePhotos.count) 项")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(PhotoPalette.violet)
            }

            if adminPrivatePhotos.isEmpty {
                Text("当前暂无任何成员标记为私密的照片。")
                    .font(.caption2)
                    .foregroundStyle(PhotoPalette.labelGray)
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 5), GridItem(.flexible(), spacing: 5), GridItem(.flexible(), spacing: 5)], spacing: 5) {
                    ForEach(adminPrivatePhotos.prefix(9)) { photo in
                        Button {
                            showAdminPrivateSheet = photo
                        } label: {
                            ZStack(alignment: .topLeading) {
                                AsyncImage(url: client.tokenizedURL("/api/v2/photos/\(photo.id)/thumb")) { phase in
                                    switch phase {
                                    case .success(let img):
                                        img.resizable().scaledToFill()
                                    default:
                                        Color.white.opacity(0.08)
                                    }
                                }
                                .frame(height: 92)
                                .frame(maxWidth: .infinity)
                                .clipped()

                                Text("🔒 \(photo.owner_name)")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(Color.white)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(PhotoPalette.violet.opacity(0.88))
                                    .clipShape(Capsule())
                                    .padding(4)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                Text("普通家庭成员无法看到以上紫色私密标记照片，仅上传者本人与超级管理员可见。")
                    .font(.system(size: 10))
                    .foregroundStyle(PhotoPalette.labelGray)
            }
        }
        .padding(13)
        .liquidGlassCard(cornerRadius: 20, tint: PhotoPalette.violet, borderOpacity: 0.34)
    }

    private func loadData() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let resp = try await client.listUsers()
            users = resp.users
            errorMsg = nil
            if client.isSuperAdmin {
                let priv = try await client.listPhotos(scope: .privateVault, allPrivate: true, page: 1, limit: 30)
                adminPrivatePhotos = priv.items
            }
        } catch {
            errorMsg = error.localizedDescription
        }
    }
}

private struct UserEditorSheet: View {
    @ObservedObject var client: PhotoAPIClient
    let existing: FamilyUser?
    let onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var username = ""
    @State private var displayName = ""
    @State private var password = ""
    @State private var quotaGB = 0
    @State private var isActive = true
    @State private var avatarColor = "#4D82FC"
    @State private var errorMsg: String?
    @State private var isSaving = false

    private let palette = ["#4D82FC", "#FF5EA3", "#BF5AF2", "#34C759", "#FF9F0A", "#38BDF8"]

    var body: some View {
        NavigationStack {
            ZStack {
                PhotoPalette.background.ignoresSafeArea()
                Form {
                    Section("成员资料") {
                        if existing == nil {
                            TextField("登录账号（英文/数字，如 mom）", text: $username)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        } else {
                            HStack {
                                Text("登录账号")
                                Spacer()
                                Text("@\(existing?.username ?? "")").foregroundStyle(PhotoPalette.labelGray)
                            }
                        }
                        TextField("昵称（如 妈妈 / 爸爸）", text: $displayName)
                        SecureField(existing == nil ? "初始密码（至少 4 位）" : "留空表示不重置密码", text: $password)
                    }

                    Section("头像颜色") {
                        HStack(spacing: 12) {
                            ForEach(palette, id: \.self) { hex in
                                Button {
                                    avatarColor = hex
                                } label: {
                                    Circle()
                                        .fill(photoColor(fromHex: hex))
                                        .frame(width: 30, height: 30)
                                        .overlay {
                                            if avatarColor == hex {
                                                Circle().stroke(Color.white, lineWidth: 2.5)
                                            }
                                        }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }

                    Section("空间配额与状态") {
                        Stepper("配额：\(quotaGB == 0 ? "不限制" : "\(quotaGB) GB")", value: $quotaGB, in: 0...4000, step: 50)
                        if existing?.isSuperAdmin != true && existing != nil {
                            Toggle("启用该账号", isOn: $isActive)
                                .tint(PhotoPalette.green)
                        }
                    }

                    Section {
                        Label("系统默认锁定：允许上传与无损下载，严禁删除/编辑 NAS 原件", systemImage: "shield.lefthalf.filled")
                            .font(.caption)
                            .foregroundStyle(PhotoPalette.cyan)
                    }

                    if let errorMsg {
                        Section {
                            Text(errorMsg).font(.caption).foregroundStyle(PhotoPalette.danger)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle(existing == nil ? "添加家庭成员" : "管理成员")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(isSaving ? "保存中..." : "保存") {
                        Task { await save() }
                    }
                    .fontWeight(.bold)
                    .disabled(isSaving)
                }
            }
            .onAppear {
                if let e = existing {
                    username = e.username
                    displayName = e.display_name
                    avatarColor = e.avatar_color
                    quotaGB = Int(e.quota_bytes / (1024 * 1024 * 1024))
                    isActive = e.is_active
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        errorMsg = nil
        do {
            if let e = existing {
                _ = try await client.updateUser(
                    userId: e.id,
                    displayName: displayName,
                    avatarColor: avatarColor,
                    quotaGB: quotaGB,
                    isActive: isActive,
                    newPassword: password.isEmpty ? nil : password
                )
            } else {
                _ = try await client.createUser(
                    username: username,
                    displayName: displayName.isEmpty ? username : displayName,
                    password: password,
                    avatarColor: avatarColor,
                    quotaGB: quotaGB
                )
            }
            onSaved()
            dismiss()
        } catch {
            errorMsg = error.localizedDescription
        }
    }
}
