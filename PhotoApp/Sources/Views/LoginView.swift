import SwiftUI

struct LoginView: View {
    @ObservedObject var client: PhotoAPIClient
    @State private var username = "admin"
    @State private var password = ""
    @State private var errorMsg: String?
    @State private var probeNote: String?

    var body: some View {
        ZStack {
            AmbientOLEDBackground(accent: PhotoPalette.accentBlue)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 22) {
                    Spacer(minLength: 42)

                    VStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [Color(red: 0.10, green: 0.49, blue: 1.0), Color(red: 0.49, green: 0.30, blue: 1.0)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 78, height: 78)
                                .shadow(color: PhotoPalette.accentBlue.opacity(0.45), radius: 20, x: 0, y: 10)
                            Circle()
                                .stroke(Color.white, lineWidth: 7)
                                .frame(width: 40, height: 40)
                        }
                        Text("XiaoO 相册")
                            .font(.title.weight(.bold))
                            .foregroundStyle(Color.white)
                        Text("家庭私有云 · 只读防删 · 实况与元数据无损保留")
                            .font(.caption)
                            .foregroundStyle(PhotoPalette.labelGray)
                            .multilineTextAlignment(.center)
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        Text("NAS 服务器地址")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(PhotoPalette.labelGray)
                        TextField(PhotoAPIClient.publicDomainURL, text: $client.serverURL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(12)
                            .background(PhotoPalette.innerCard)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .foregroundStyle(Color.white)

                        HStack(spacing: 8) {
                            quickURLChip("公网域名", PhotoAPIClient.publicDomainURL)
                            Button {
                                Task {
                                    probeNote = nil
                                    let (_, msg) = await client.detectAndApplyLAN()
                                    probeNote = msg
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    if client.isProbingLAN {
                                        ProgressView()
                                            .scaleEffect(0.65)
                                            .tint(PhotoPalette.accentBlue)
                                    }
                                    Text(client.isProbingLAN ? "探测中..." : "自动探测局域网")
                                }
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(PhotoPalette.accentBlue)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.white.opacity(0.08))
                                .clipShape(Capsule())
                            }
                            .disabled(client.isProbingLAN)
                            quickURLChip("mDNS", PhotoAPIClient.mdnsDefaultURL)
                        }

                        if let probeNote {
                            Text(probeNote)
                                .font(.caption2)
                                .foregroundStyle(PhotoPalette.cyan)
                        }

                        Text("成员账号")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(PhotoPalette.labelGray)
                        TextField("例如 admin / mom / dad", text: $username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(12)
                            .background(PhotoPalette.innerCard)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .foregroundStyle(Color.white)

                        Text("登录密码")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(PhotoPalette.labelGray)
                        SecureField("请输入密码", text: $password)
                            .padding(12)
                            .background(PhotoPalette.innerCard)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .foregroundStyle(Color.white)

                        if let errorMsg {
                            Text(errorMsg)
                                .font(.caption)
                                .foregroundStyle(PhotoPalette.danger)
                        }

                        Button {
                            Task {
                                errorMsg = nil
                                do {
                                    try await client.login(username: username, password: password)
                                    password = ""
                                } catch {
                                    errorMsg = error.localizedDescription
                                }
                            }
                        } label: {
                            HStack(spacing: 8) {
                                if client.isBusy {
                                    ProgressView().tint(.white)
                                }
                                Text("登录家庭相册")
                                    .font(.subheadline.weight(.bold))
                            }
                            .foregroundStyle(Color.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .background(PhotoPalette.accentBlue)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .disabled(username.isEmpty || password.isEmpty || client.isBusy)
                    }
                    .padding(18)
                    .liquidGlassCard(cornerRadius: 24, borderOpacity: 0.24)

                    HStack(spacing: 6) {
                        Image(systemName: "shield.lefthalf.filled")
                            .foregroundStyle(PhotoPalette.cyan)
                        Text("默认超级管理员账号：admin（密码同 XiaoO 个人云密码）")
                            .font(.caption2)
                            .foregroundStyle(PhotoPalette.labelGray)
                    }
                }
                .padding(18)
            }
        }
        .preferredColorScheme(.dark)
    }

    private func quickURLChip(_ label: String, _ value: String) -> some View {
        Button(label) {
            client.serverURL = value
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(PhotoPalette.accentBlue)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.08))
        .clipShape(Capsule())
    }
}
