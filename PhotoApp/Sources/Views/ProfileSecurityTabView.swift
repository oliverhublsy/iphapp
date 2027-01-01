import SwiftUI

struct ProfileSecurityTabView: View {
    @ObservedObject var client: PhotoAPIClient
    @AppStorage("xiaoo_photo_private_faceid_v1") private var privateLockEnabled: Bool = true

    @State private var showChangePassword = false
    @State private var oldPassword = ""
    @State private var newPassword = ""
    @State private var toast: (text: String, isError: Bool)?

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientOLEDBackground(accent: PhotoPalette.violet)

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 14) {
                        // 当前登录账号卡
                        if let me = client.currentUser {
                            HStack(spacing: 12) {
                                AvatarCircleView(name: me.display_name, hexColor: me.avatar_color, size: 52)
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(me.display_name)
                                            .font(.headline.weight(.bold))
                                            .foregroundStyle(Color.white)
                                        Text(me.isSuperAdmin ? "超级管理员" : "家庭成员")
                                            .font(.system(size: 10, weight: .bold))
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background((me.isSuperAdmin ? PhotoPalette.amber : PhotoPalette.accentBlue).opacity(0.22))
                                            .foregroundStyle(me.isSuperAdmin ? PhotoPalette.amber : PhotoPalette.accentBlue)
                                            .clipShape(Capsule())
                                    }
                                    Text("账号：@\(me.username) · 路由：\(client.activeTransferRoute.isEmpty ? "自动探测" : client.activeTransferRoute)")
                                        .font(.caption2)
                                        .foregroundStyle(PhotoPalette.labelGray)
                                }
                                Spacer()
                            }
                            .padding(14)
                            .liquidGlassCard(cornerRadius: 20)
                        }

                        if let toast {
                            Text(toast.text)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(toast.isError ? PhotoPalette.danger : PhotoPalette.green)
                                .frame(maxWidth: .infinity)
                                .padding(10)
                                .liquidGlassCard(cornerRadius: 12)
                        }

                        // 隐私与连接设置
                        VStack(spacing: 12) {
                            Toggle(isOn: $privateLockEnabled) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("私密空间 Face ID / 密码锁")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(Color.white)
                                    Text("进入「私密」标签前需本地身份验证")
                                        .font(.caption2)
                                        .foregroundStyle(PhotoPalette.labelGray)
                                }
                            }
                            .tint(PhotoPalette.violet)

                            Divider().background(Color.white.opacity(0.09))

                            VStack(alignment: .leading, spacing: 8) {
                                Text("NAS 服务器地址")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(PhotoPalette.labelGray)
                                TextField(PhotoAPIClient.publicDomainURL, text: $client.serverURL)
                                    .keyboardType(.URL)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .padding(10)
                                    .background(PhotoPalette.innerCard)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .foregroundStyle(Color.white)

                                HStack(spacing: 8) {
                                    routeBtn("公网域名", url: PhotoAPIClient.publicDomainURL)
                                    Button {
                                        Task {
                                            let (_, msg) = await client.detectAndApplyLAN()
                                            toast = (msg, false)
                                            await client.refreshProfile()
                                        }
                                    } label: {
                                        HStack(spacing: 4) {
                                            if client.isProbingLAN {
                                                ProgressView()
                                                    .scaleEffect(0.6)
                                                    .tint(PhotoPalette.accentBlue)
                                            }
                                            Text(client.isProbingLAN ? "探测中..." : "自动探测局域网")
                                        }
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(PhotoPalette.accentBlue)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(Color.white.opacity(0.08))
                                        .clipShape(Capsule())
                                    }
                                    .disabled(client.isProbingLAN)
                                    routeBtn("mDNS", url: PhotoAPIClient.mdnsDefaultURL)
                                }

                                if let st = client.storageSummary, !st.ip.isEmpty {
                                    Text("当前香橙派内网：http://\(st.ip):\(st.port)（局域网不通时自动回退公网域名）")
                                        .font(.system(size: 10))
                                        .foregroundStyle(PhotoPalette.labelGray)
                                }
                            }

                            Divider().background(Color.white.opacity(0.09))

                            HStack(spacing: 10) {
                                Button {
                                    showChangePassword = true
                                } label: {
                                    Label("修改密码", systemImage: "key.fill")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(Color.white)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 40)
                                        .background(Color.white.opacity(0.10))
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }

                                Button {
                                    client.logout()
                                } label: {
                                    Label("退出登录", systemImage: "rectangle.portrait.and.arrow.right")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(PhotoPalette.danger)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 40)
                                        .background(PhotoPalette.danger.opacity(0.14))
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                            }
                        }
                        .padding(14)
                        .liquidGlassCard(cornerRadius: 20)

                        // NAS 安全归档原则
                        VStack(alignment: .leading, spacing: 9) {
                            Text("NAS 安全归档原则")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(Color.white)
                            principleRow("shield.lefthalf.filled", "原件只读防删改", "所有成员（含超级管理员）通过 App 均不可删除或覆盖修改 NAS 原文件，仅支持无损下载。", PhotoPalette.cyan)
                            principleRow("checkmark.seal.fill", "SHA-256 逐张校验", "上传自动核验哈希与文件大小，重复照片自动去重，确保照片与实况视频零损坏。", PhotoPalette.green)
                            principleRow("livephoto", "实况 / 定位 / 时间无损", "HEIC 与配对 MOV 实况、拍摄时间、GPS 经纬度与 EXIF 镜头参数完整保存并 1:1 回写。", PhotoPalette.accentBlue)
                            principleRow("crown.fill", "超管全局穿透说明", "设为私密的照片对其他家庭成员完全隐藏，仅上传者本人与超级管理员可见。", PhotoPalette.amber)
                        }
                        .padding(14)
                        .liquidGlassCard(cornerRadius: 20)

                        Color.clear.frame(height: 82)
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 6)
                }
            }
            .navigationTitle("我的与安全")
            .navigationBarTitleDisplayMode(.large)
            .sheet(isPresented: $showChangePassword) {
                NavigationStack {
                    ZStack {
                        PhotoPalette.background.ignoresSafeArea()
                        Form {
                            SecureField("当前密码", text: $oldPassword)
                            SecureField("新密码（至少 4 位）", text: $newPassword)
                        }
                        .scrollContentBackground(.hidden)
                    }
                    .navigationTitle("修改登录密码")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("取消") { showChangePassword = false }
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("确定") {
                                Task {
                                    do {
                                        try await client.changeOwnPassword(oldPassword: oldPassword, newPassword: newPassword)
                                        oldPassword = ""
                                        newPassword = ""
                                        showChangePassword = false
                                        toast = ("密码修改成功", false)
                                    } catch {
                                        toast = (error.localizedDescription, true)
                                    }
                                }
                            }
                            .fontWeight(.bold)
                            .disabled(oldPassword.isEmpty || newPassword.count < 4)
                        }
                    }
                }
                .preferredColorScheme(.dark)
            }
        }
    }

    private func routeBtn(_ title: String, url: String) -> some View {
        Button(title) {
            client.serverURL = url
            Task { await client.refreshProfile() }
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(client.normalizedBaseURL == url ? Color.white : PhotoPalette.accentBlue)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(client.normalizedBaseURL == url ? PhotoPalette.accentBlue : Color.white.opacity(0.08))
        .clipShape(Capsule())
    }

    private func principleRow(_ icon: String, _ title: String, _ desc: String, _ color: Color) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.subheadline)
                .foregroundStyle(color)
                .frame(width: 22)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(color)
                Text(desc)
                    .font(.system(size: 11))
                    .foregroundStyle(PhotoPalette.labelGray)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PhotoPalette.innerCard)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
