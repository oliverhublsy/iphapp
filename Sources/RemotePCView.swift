import SwiftUI
import UIKit

enum RemoteQualityPreset: String, CaseIterable, Identifiable {
    case smooth = "流畅"
    case balanced = "标清"
    case sharp = "高清"

    var id: String { rawValue }

    var maxW: Int {
        switch self {
        case .smooth: return 800
        case .balanced: return 1120
        case .sharp: return 1600
        }
    }

    var quality: Int {
        switch self {
        case .smooth: return 45
        case .balanced: return 60
        case .sharp: return 75
        }
    }

    var fps: Int {
        switch self {
        case .smooth: return 14
        case .balanced: return 10
        case .sharp: return 8
        }
    }
}

enum RemoteInputMode: String, CaseIterable, Identifiable {
    case trackpad = "触控板"
    case touch = "直触"

    var id: String { rawValue }
}

@MainActor
final class RemoteSessionManager: ObservableObject {
    @Published var isConnected = false
    @Published var isConnecting = false
    @Published var statusText = "未连接"
    @Published var frameImage: UIImage?
    @Published var frameWidth: Int = 1920
    @Published var frameHeight: Int = 1080
    @Published var activeMonitor: Int = 0
    @Published var qualityPreset: RemoteQualityPreset = .balanced
    @Published var fps: Int = 0
    @Published var rttMs: Int?
    @Published var routeLabel: String = ""

    private var wsTask: URLSessionWebSocketTask?
    private var urlSession: URLSession?
    private var receiveTask: Task<Void, Never>?
    private var pingTimer: Timer?
    private var fpsCounter = 0
    private var lastFpsTick = Date()
    private var pingSentAt: [Int: Date] = [:]
    private var pingSeq = 1

    func connect(using client: NASClient, monitor: Int, preset: RemoteQualityPreset) {
        disconnect()
        isConnecting = true
        statusText = "正在选择最快链路..."
        activeMonitor = monitor
        qualityPreset = preset

        Task {
            let baseURL = await client.resolveBestBaseURL(forceRefresh: true)
            let isLAN = baseURL.contains("192.168.") || baseURL.contains("10.") || baseURL.contains(".local")
            self.routeLabel = isLAN ? "局域网直连" : "公网 WSS"

            guard let url = client.makeRemoteWebSocketURL(
                baseURL: baseURL,
                monitor: monitor,
                maxW: preset.maxW,
                quality: preset.quality,
                fps: preset.fps
            ) else {
                self.isConnecting = false
                self.statusText = "登录状态无效，请重新登录"
                return
            }

            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 15
            cfg.waitsForConnectivity = true
            let session = URLSession(configuration: cfg)
            let task = session.webSocketTask(with: url)
            self.urlSession = session
            self.wsTask = task
            self.statusText = "正在连接桌面..."
            task.resume()

            self.startPingTimer()
            self.receiveTask = Task { [weak self] in
                await self?.receiveLoop(task: task)
            }
        }
    }

    func disconnect() {
        pingTimer?.invalidate()
        pingTimer = nil
        receiveTask?.cancel()
        receiveTask = nil
        wsTask?.cancel(with: .goingAway, reason: nil)
        wsTask = nil
        urlSession?.invalidateAndCancel()
        urlSession = nil
        isConnected = false
        isConnecting = false
        fps = 0
        rttMs = nil
        fpsCounter = 0
        pingSentAt.removeAll()
    }

    private func startPingTimer() {
        pingTimer?.invalidate()
        pingTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.sendPing()
            }
        }
    }

    private func receiveLoop(task: URLSessionWebSocketTask) async {
        while !Task.isCancelled {
            do {
                let message = try await task.receive()
                if !isConnected {
                    isConnected = true
                    isConnecting = false
                    statusText = "已连接"
                    sendPing()
                }
                switch message {
                case .data(let data):
                    handleBinaryFrame(data)
                case .string(let text):
                    handleTextFrame(text)
                @unknown default:
                    break
                }
            } catch {
                if !Task.isCancelled {
                    isConnected = false
                    isConnecting = false
                    statusText = "连接已断开（可重试）"
                }
                break
            }
        }
    }

    private func handleBinaryFrame(_ data: Data) {
        guard data.count > 8 else { return }
        let fw = Int(data[0]) << 8 | Int(data[1])
        let fh = Int(data[2]) << 8 | Int(data[3])
        let jpegData = data.subdata(in: 8..<data.count)
        guard let img = UIImage(data: jpegData) else { return }
        if fw > 0 && fh > 0 {
            frameWidth = fw
            frameHeight = fh
        }
        frameImage = img
        fpsCounter += 1
        let now = Date()
        let elapsed = now.timeIntervalSince(lastFpsTick)
        if elapsed >= 1.0 {
            fps = Int(round(Double(fpsCounter) / elapsed))
            fpsCounter = 0
            lastFpsTick = now
        }
    }

    private func handleTextFrame(_ text: String) {
        guard let raw = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
              (obj["type"] as? String) == "pong",
              let t = obj["t"] as? Int,
              let sent = pingSentAt.removeValue(forKey: t) else {
            return
        }
        rttMs = max(1, Int(round(Date().timeIntervalSince(sent) * 1000.0)))
    }

    private func sendJSON(_ dict: [String: Any]) {
        guard let task = wsTask,
              let data = try? JSONSerialization.data(withJSONObject: dict),
              let str = String(data: data, encoding: .utf8) else {
            return
        }
        task.send(.string(str)) { _ in }
    }

    func sendPing() {
        let seq = pingSeq
        pingSeq += 1
        pingSentAt[seq] = Date()
        sendJSON(["type": "ping", "t": seq])
    }

    func updateConfig(monitor: Int? = nil, preset: RemoteQualityPreset? = nil) {
        if let m = monitor { activeMonitor = m }
        if let p = preset { qualityPreset = p }
        sendJSON([
            "type": "config",
            "monitor": activeMonitor,
            "max_w": qualityPreset.maxW,
            "quality": qualityPreset.quality,
            "fps": qualityPreset.fps
        ])
    }

    func sendMouseMove(nx: Double, ny: Double) {
        sendJSON([
            "type": "mouse_move",
            "nx": max(0.0, min(1.0, nx)),
            "ny": max(0.0, min(1.0, ny))
        ])
    }

    func sendMouseRel(dx: Double, dy: Double) {
        sendJSON(["type": "mouse_rel", "dx": dx, "dy": dy])
    }

    func sendMouseBtn(_ button: String = "left", action: String = "click") {
        sendJSON(["type": "mouse_btn", "button": button, "action": action])
    }

    func sendWheel(dy: Double) {
        sendJSON(["type": "wheel", "dy": dy])
    }

    func sendText(_ text: String) {
        guard !text.isEmpty else { return }
        sendJSON(["type": "text", "text": text])
    }

    func sendKeys(_ keys: [String]) {
        sendJSON(["type": "key", "keys": keys])
    }
}

struct RemotePCView: View {
    @ObservedObject var nasClient: NASClient
    @Binding var isFullscreen: Bool

    @StateObject private var session = RemoteSessionManager()
    @State private var pcStatus: RemotePCStatusResponse?
    @State private var snapshotImage: UIImage?
    @State private var isLoadingStatus = false
    @State private var loginPassword = ""
    @State private var loginError: String?
    @State private var toastMessage: String?
    @State private var toastIsError = false
    @State private var selectedMonitor = 0
    @State private var selectedPreset: RemoteQualityPreset = .balanced
    @State private var inputMode: RemoteInputMode = .trackpad
    @State private var isLandscapeRotated = false
    @State private var showKeyboardSheet = false
    @State private var keyboardText = ""
    @State private var clipboardDraft = ""
    @State private var pendingPowerAction: (action: String, title: String, message: String)?

    var body: some View {
        ZStack {
            if isFullscreen {
                fullscreenControlView
            } else {
                NavigationStack {
                    ZStack {
                        BLEPalette.background.ignoresSafeArea()
                        if !nasClient.isAuthenticated {
                            loginGateView
                        } else {
                            dashboardScrollView
                        }
                    }
                    .navigationTitle("远程控制")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill((pcStatus?.agent_ready == true) ? Color.green : Color.orange)
                                    .frame(width: 8, height: 8)
                                Text((pcStatus?.agent_ready == true) ? "公司电脑在线" : "离线/待唤醒")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(BLEPalette.labelGray)
                            }
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            if nasClient.isAuthenticated {
                                Button {
                                    Task { await refreshDashboard() }
                                } label: {
                                    Image(systemName: "arrow.clockwise")
                                }
                            }
                        }
                    }
                }
            }

            if let toast = toastMessage {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(toastIsError ? Color.red.opacity(0.9) : BLEPalette.accentBlue.opacity(0.92))
                        .clipShape(Capsule())
                        .padding(.bottom, isFullscreen ? 68 : 18)
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .task {
            if nasClient.isAuthenticated && !isFullscreen {
                await refreshDashboard()
            }
        }
        .onChange(of: isFullscreen) { _, full in
            if !full {
                session.disconnect()
                Task { await refreshDashboard() }
            }
        }
        .alert(
            pendingPowerAction?.title ?? "确认操作",
            isPresented: Binding(
                get: { pendingPowerAction != nil },
                set: { if !$0 { pendingPowerAction = nil } }
            ),
            presenting: pendingPowerAction
        ) { item in
            Button("取消", role: .cancel) {}
            Button("确认执行", role: item.action == "shutdown" || item.action == "restart" ? .destructive : nil) {
                Task { await performPower(item.action) }
            }
        } message: { item in
            Text(item.message)
        }
        .sheet(isPresented: $showKeyboardSheet) {
            keyboardInputSheet
        }
    }

    // MARK: - Login Gate
    private var loginGateView: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 46))
                    .foregroundStyle(BLEPalette.accentBlue)
                    .padding(.top, 28)

                Text("登录以远程控制公司电脑")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)

                Text("与「个人云」共用同一个安全账号，通过香橙派私有转发，手机无需安装 VPN。")
                    .font(.caption)
                    .foregroundStyle(BLEPalette.labelGray)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)

                VStack(alignment: .leading, spacing: 10) {
                    Text("服务器地址：\(nasClient.normalizedBaseURL)")
                        .font(.caption2)
                        .foregroundStyle(BLEPalette.labelGray)
                    SecureField("请输入个人云访问密码", text: $loginPassword)
                        .textFieldStyle(.roundedBorder)
                    if let err = loginError {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                    Button {
                        Task {
                            loginError = nil
                            do {
                                try await nasClient.login(password: loginPassword)
                                loginPassword = ""
                                await refreshDashboard()
                            } catch {
                                loginError = error.localizedDescription
                            }
                        }
                    } label: {
                        Text(nasClient.isBusy ? "登录中..." : "登录并检测电脑")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(BLEPalette.accentBlue)
                    .disabled(loginPassword.isEmpty || nasClient.isBusy)
                }
                .padding(16)
                .background(BLEPalette.sectionCard)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .padding(.horizontal, 16)
            }
        }
    }

    // MARK: - Dashboard View
    private var dashboardScrollView: some View {
        ScrollView {
            VStack(spacing: 14) {
                hostStatusCard
                powerControlCard
                clipboardCard
                externalAppsCard
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .refreshable {
            await refreshDashboard()
        }
    }

    private var hostStatusCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("公司电脑 · office-pc")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text(pcStatus?.message ?? (isLoadingStatus ? "检测中..." : "点击右上角刷新状态"))
                        .font(.caption)
                        .foregroundStyle(BLEPalette.labelGray)
                }
                Spacer()
                if !nasClient.activeTransferRoute.isEmpty {
                    Text(nasClient.activeTransferRoute)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(BLEPalette.accentBlue.opacity(0.2))
                        .foregroundStyle(BLEPalette.accentBlue)
                        .clipShape(Capsule())
                }
            }

            if let img = snapshotImage {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 200)
                    .background(Color.black)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .onTapGesture {
                        enterFullscreen()
                    }
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color.black.opacity(0.45))
                        .frame(height: 130)
                    VStack(spacing: 6) {
                        Image(systemName: pcStatus?.agent_ready == true ? "photo" : "moon.zzz.fill")
                            .font(.title2)
                            .foregroundStyle(BLEPalette.labelGray)
                        Text(pcStatus?.agent_ready == true ? "暂无预览帧，点击下方直接控屏" : "电脑当前离线或未启动代理")
                            .font(.caption)
                            .foregroundStyle(BLEPalette.labelGray)
                    }
                }
            }

            if let monitors = pcStatus?.monitors, monitors.count > 1 {
                HStack(spacing: 8) {
                    ForEach(monitors) { mon in
                        chipButton(
                            title: mon.primary ? "主屏 \(mon.index + 1)" : "副屏 \(mon.index + 1)",
                            selected: selectedMonitor == mon.index
                        ) {
                            selectedMonitor = mon.index
                            Task { await loadSnapshot() }
                        }
                    }
                    chipButton(title: "双屏全景", selected: selectedMonitor == -1) {
                        selectedMonitor = -1
                        Task { await loadSnapshot() }
                    }
                }
            }

            HStack(spacing: 8) {
                ForEach(RemoteQualityPreset.allCases) { p in
                    chipButton(title: p.rawValue, selected: selectedPreset == p) {
                        selectedPreset = p
                    }
                }
            }

            Button {
                enterFullscreen()
            } label: {
                HStack {
                    Image(systemName: "play.rectangle.fill")
                    Text("进入远程控屏")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(BLEPalette.accentBlue)
            .disabled(pcStatus?.agent_ready != true)
        }
        .padding(14)
        .background(BLEPalette.sectionCard)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var powerControlCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("电源与远程开机")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                powerTile(title: "WOL 开机", icon: "power.circle.fill", tint: .green) {
                    Task { await wakeOfficePC() }
                }
                powerTile(title: "锁屏", icon: "lock.fill", tint: BLEPalette.accentBlue) {
                    pendingPowerAction = ("lock", "锁定公司电脑", "立即锁定 Windows 桌面？")
                }
                powerTile(title: "休眠", icon: "moon.fill", tint: .purple) {
                    pendingPowerAction = ("sleep", "休眠公司电脑", "休眠后可用 WOL 一键唤醒。")
                }
                powerTile(title: "重启", icon: "arrow.clockwise.circle.fill", tint: .orange) {
                    pendingPowerAction = ("restart", "重启公司电脑", "确认在 5 秒后重启公司电脑？")
                }
                powerTile(title: "关机", icon: "power", tint: .red) {
                    pendingPowerAction = ("shutdown", "关闭公司电脑", "确认在 5 秒后关机？之后可通过 WOL 唤醒。")
                }
                powerTile(title: "刷新预览", icon: "camera.viewfinder", tint: .teal) {
                    Task { await refreshDashboard() }
                }
            }
        }
        .padding(14)
        .background(BLEPalette.sectionCard)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var clipboardCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("跨设备剪贴板")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)

            TextField("输入或粘贴要发到公司电脑的文字...", text: $clipboardDraft)
                .textFieldStyle(.roundedBorder)

            HStack(spacing: 8) {
                Button("发送手机剪贴板") {
                    let clip = UIPasteboard.general.string ?? clipboardDraft
                    clipboardDraft = clip
                    Task { await pushClipboard(clip, paste: false) }
                }
                .buttonStyle(.bordered)
                .font(.caption)

                Button("发送并 Ctrl+V") {
                    Task { await pushClipboard(clipboardDraft, paste: true) }
                }
                .buttonStyle(.borderedProminent)
                .tint(BLEPalette.accentBlue)
                .font(.caption)
                .disabled(clipboardDraft.isEmpty)

                Button("拉取电脑") {
                    Task { await pullClipboard() }
                }
                .buttonStyle(.bordered)
                .font(.caption)
            }
        }
        .padding(14)
        .background(BLEPalette.sectionCard)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var externalAppsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("高帧率串流快捷入口")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
            Text("公司 Wi-Fi 局域网推荐用 Moonlight 直连 Apollo（60fps 虚拟屏防窥）；弱网备选网易 UU 远程。")
                .font(.caption2)
                .foregroundStyle(BLEPalette.labelGray)

            HStack(spacing: 10) {
                Button {
                    openExternalURL("moonlight://", fallbackName: "Moonlight")
                } label: {
                    Label("打开 Moonlight", systemImage: "gamecontroller.fill")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.bordered)

                Button {
                    openExternalURL("uuremote://", fallbackName: "网易 UU 远程")
                } label: {
                    Label("打开 UU 远程", systemImage: "display")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(14)
        .background(BLEPalette.sectionCard)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    // MARK: - Fullscreen Remote Canvas
    private var fullscreenControlView: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()

                RemoteCanvasView(
                    image: session.frameImage,
                    frameWidth: session.frameWidth,
                    frameHeight: session.frameHeight,
                    inputMode: inputMode,
                    isLandscapeRotated: isLandscapeRotated,
                    onMoveRel: { dx, dy in session.sendMouseRel(dx: dx, dy: dy) },
                    onMoveNorm: { nx, ny in session.sendMouseMove(nx: nx, ny: ny) },
                    onMouseBtn: { btn, act in session.sendMouseBtn(btn, action: act) },
                    onWheel: { dy in session.sendWheel(dy: dy) }
                )
                .frame(width: geo.size.width, height: geo.size.height)

                VStack {
                    topOverlayBar
                    Spacer()
                    bottomShortcutBar
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)

                if !session.isConnected {
                    VStack(spacing: 10) {
                        ProgressView().tint(.white)
                        Text(session.statusText)
                            .font(.caption)
                            .foregroundStyle(.white)
                        if !session.isConnecting {
                            Button("重新连接") {
                                session.connect(using: nasClient, monitor: selectedMonitor, preset: selectedPreset)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(BLEPalette.accentBlue)
                        }
                    }
                    .padding(16)
                    .background(Color.black.opacity(0.75))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
        }
        .statusBarHidden(true)
    }

    private var topOverlayBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button {
                    isFullscreen = false
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.caption.weight(.bold))
                        .padding(8)
                        .background(Color.black.opacity(0.65))
                        .foregroundStyle(.white)
                        .clipShape(Circle())
                }

                HStack(spacing: 6) {
                    Circle()
                        .fill(session.isConnected ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)
                    Text("\(session.fps) FPS")
                        .font(.caption2.monospacedDigit())
                    if let rtt = session.rttMs {
                        Text("\(rtt)ms")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(BLEPalette.labelGray)
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.65))
                .clipShape(Capsule())

                // Monitor switcher
                Menu {
                    if let mons = pcStatus?.monitors, !mons.isEmpty {
                        ForEach(mons) { m in
                            Button(m.primary ? "主屏 \(m.index + 1)" : "副屏 \(m.index + 1)") {
                                selectedMonitor = m.index
                                session.updateConfig(monitor: m.index)
                            }
                        }
                        Button("双屏全景") {
                            selectedMonitor = -1
                            session.updateConfig(monitor: -1)
                        }
                    } else {
                        Button("主屏 1") { selectedMonitor = 0; session.updateConfig(monitor: 0) }
                        Button("副屏 2") { selectedMonitor = 1; session.updateConfig(monitor: 1) }
                        Button("双屏全景") { selectedMonitor = -1; session.updateConfig(monitor: -1) }
                    }
                } label: {
                    overlayPill(label: selectedMonitor == -1 ? "双屏" : "屏\(selectedMonitor + 1)", icon: "display")
                }

                // Quality switcher
                Menu {
                    ForEach(RemoteQualityPreset.allCases) { p in
                        Button("\(p.rawValue) (\(p.maxW)p/\(p.fps)fps)") {
                            selectedPreset = p
                            session.updateConfig(preset: p)
                        }
                    }
                } label: {
                    overlayPill(label: selectedPreset.rawValue, icon: "slider.horizontal.3")
                }

                Button {
                    inputMode = (inputMode == .trackpad) ? .touch : .trackpad
                } label: {
                    overlayPill(label: inputMode.rawValue, icon: inputMode == .trackpad ? "hand.draw" : "hand.tap")
                }

                Button {
                    isLandscapeRotated.toggle()
                } label: {
                    overlayPill(label: isLandscapeRotated ? "竖回" : "横屏", icon: "rotate.right")
                }

                Button {
                    showKeyboardSheet = true
                } label: {
                    overlayPill(label: "键盘", icon: "keyboard")
                }
            }
        }
    }

    private var bottomShortcutBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                keyPill("左键") { session.sendMouseBtn("left", action: "click") }
                keyPill("右键") { session.sendMouseBtn("right", action: "click") }
                keyPill("双击") { session.sendMouseBtn("left", action: "double") }
                keyPill("上滚") { session.sendWheel(dy: 2.0) }
                keyPill("下滚") { session.sendWheel(dy: -2.0) }
                keyPill("Esc") { session.sendKeys(["esc"]) }
                keyPill("Win") { session.sendKeys(["win"]) }
                keyPill("Alt+Tab") { session.sendKeys(["alt", "tab"]) }
                keyPill("Ctrl+C") { session.sendKeys(["ctrl", "c"]) }
                keyPill("Ctrl+V") { session.sendKeys(["ctrl", "v"]) }
                keyPill("Ctrl+A") { session.sendKeys(["ctrl", "a"]) }
                keyPill("Ctrl+Z") { session.sendKeys(["ctrl", "z"]) }
                keyPill("回车") { session.sendKeys(["enter"]) }
                keyPill("退格") { session.sendKeys(["backspace"]) }
                keyPill("↑") { session.sendKeys(["up"]) }
                keyPill("↓") { session.sendKeys(["down"]) }
                keyPill("←") { session.sendKeys(["left"]) }
                keyPill("→") { session.sendKeys(["right"]) }
                keyPill("任务管理器") { session.sendKeys(["ctrl", "shift", "esc"]) }
                keyPill("锁屏") {
                    pendingPowerAction = ("lock", "锁定公司电脑", "立即锁定 Windows 桌面？")
                }
            }
        }
    }

    private var keyboardInputSheet: some View {
        NavigationStack {
            VStack(spacing: 14) {
                Text("支持中文、英文、标点与换行直接输入到公司电脑当前光标位置。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                TextEditor(text: $keyboardText)
                    .frame(minHeight: 110)
                    .padding(8)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.gray.opacity(0.35)))

                HStack(spacing: 10) {
                    Button("发送文字") {
                        session.sendText(keyboardText)
                        keyboardText = ""
                        showKeyboardSheet = false
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(keyboardText.isEmpty)

                    Button("发送并回车") {
                        session.sendText(keyboardText)
                        session.sendKeys(["enter"])
                        keyboardText = ""
                        showKeyboardSheet = false
                    }
                    .buttonStyle(.bordered)
                    .disabled(keyboardText.isEmpty)
                }
                Spacer()
            }
            .padding(16)
            .navigationTitle("远程键盘输入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { showKeyboardSheet = false }
                }
            }
        }
        .presentationDetents([.medium])
    }

    // MARK: - Small UI Helpers
    private func chipButton(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.medium))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background(selected ? BLEPalette.accentBlue : Color.white.opacity(0.08))
                .foregroundStyle(.white)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    private func powerTile(title: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(tint)
                Text(title)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.white)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(Color.white.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
    }

    private func overlayPill(label: String, icon: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.caption2)
            Text(label).font(.caption2.weight(.medium))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.65))
        .clipShape(Capsule())
    }

    private func keyPill(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.black.opacity(0.72))
                .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 1))
                .clipShape(Capsule())
        }
    }

    // MARK: - Actions
    private func showToast(_ msg: String, error: Bool = false) {
        withAnimation {
            toastMessage = msg
            toastIsError = error
        }
        Task {
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            if toastMessage == msg {
                withAnimation { toastMessage = nil }
            }
        }
    }

    private func enterFullscreen() {
        isFullscreen = true
        session.connect(using: nasClient, monitor: selectedMonitor, preset: selectedPreset)
    }

    private func refreshDashboard() async {
        isLoadingStatus = true
        defer { isLoadingStatus = false }
        do {
            let st = try await nasClient.fetchRemotePCStatus()
            pcStatus = st
            if st.agent_ready {
                await loadSnapshot()
            } else {
                snapshotImage = nil
            }
        } catch {
            showToast(error.localizedDescription, error: true)
        }
    }

    private func loadSnapshot() async {
        do {
            let data = try await nasClient.fetchRemoteSnapshot(monitor: selectedMonitor, maxW: 960, quality: 55)
            snapshotImage = UIImage(data: data)
        } catch {
            snapshotImage = nil
        }
    }

    private func wakeOfficePC() async {
        do {
            let msg = try await nasClient.wakeWOLDevice(id: "office-pc")
            showToast(msg)
        } catch {
            showToast(error.localizedDescription, error: true)
        }
    }

    private func performPower(_ action: String) async {
        do {
            let resp = try await nasClient.sendRemotePower(action: action)
            showToast(resp.message ?? "指令已发送")
            if action == "sleep" || action == "restart" || action == "shutdown" {
                isFullscreen = false
            }
        } catch {
            showToast(error.localizedDescription, error: true)
        }
    }

    private func pushClipboard(_ text: String, paste: Bool) async {
        guard !text.isEmpty else {
            showToast("剪贴板为空", error: true)
            return
        }
        do {
            let ok = try await nasClient.pushRemoteClipboard(text: text, paste: paste)
            showToast(ok ? (paste ? "已发送到电脑并粘贴" : "已同步到电脑剪贴板") : "发送失败", error: !ok)
        } catch {
            showToast(error.localizedDescription, error: true)
        }
    }

    private func pullClipboard() async {
        do {
            let text = try await nasClient.fetchRemoteClipboard()
            clipboardDraft = text
            if !text.isEmpty {
                UIPasteboard.general.string = text
                showToast("已拉取并复制到手机剪贴板")
            } else {
                showToast("电脑剪贴板为空")
            }
        } catch {
            showToast(error.localizedDescription, error: true)
        }
    }

    private func openExternalURL(_ urlString: String, fallbackName: String) {
        guard let url = URL(string: urlString), UIApplication.shared.canOpenURL(url) else {
            showToast("未检测到 \(fallbackName)，请先在 App Store 安装", error: true)
            return
        }
        UIApplication.shared.open(url)
    }
}

// MARK: - Interactive Remote Canvas
private struct RemoteCanvasView: View {
    let image: UIImage?
    let frameWidth: Int
    let frameHeight: Int
    let inputMode: RemoteInputMode
    let isLandscapeRotated: Bool
    let onMoveRel: (Double, Double) -> Void
    let onMoveNorm: (Double, Double) -> Void
    let onMouseBtn: (String, String) -> Void
    let onWheel: (Double) -> Void

    @State private var lastDrag: CGPoint?
    @State private var zoomScale: CGFloat = 1.0
    @State private var baseZoom: CGFloat = 1.0
    @State private var panOffset: CGSize = .zero
    @State private var basePan: CGSize = .zero

    var body: some View {
        GeometryReader { geo in
            let containerW = isLandscapeRotated ? geo.size.height : geo.size.width
            let containerH = isLandscapeRotated ? geo.size.width : geo.size.height
            let aspect = CGFloat(max(1, frameWidth)) / CGFloat(max(1, frameHeight))
            let fitW = min(containerW, containerH * aspect)
            let fitH = fitW / aspect

            ZStack {
                Color.black
                if let img = image {
                    Image(uiImage: img)
                        .resizable()
                        .frame(width: fitW, height: fitH)
                        .scaleEffect(zoomScale)
                        .offset(panOffset)
                        .contentShape(Rectangle())
                        .gesture(inputMode == .trackpad ? trackpadGesture : touchPanGesture)
                        .simultaneousGesture(
                            MagnificationGesture()
                                .onChanged { val in
                                    zoomScale = max(1.0, min(4.0, baseZoom * val))
                                }
                                .onEnded { _ in
                                    baseZoom = zoomScale
                                    if zoomScale <= 1.02 {
                                        zoomScale = 1.0
                                        baseZoom = 1.0
                                        panOffset = .zero
                                        basePan = .zero
                                    }
                                }
                        )
                        .onTapGesture(count: 2) {
                            onMouseBtn("left", "double")
                        }
                        .onTapGesture(count: 1) { location in
                            if inputMode == .touch {
                                let nx = Double(max(0, min(1, location.x / max(1, fitW))))
                                let ny = Double(max(0, min(1, location.y / max(1, fitH))))
                                onMoveNorm(nx, ny)
                            }
                            onMouseBtn("left", "click")
                        }
                }
            }
            .frame(width: containerW, height: containerH)
            .rotationEffect(isLandscapeRotated ? .degrees(90) : .zero)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .onChange(of: inputMode) { _, mode in
            if mode == .trackpad {
                zoomScale = 1.0
                baseZoom = 1.0
                panOffset = .zero
                basePan = .zero
            }
        }
    }

    private var trackpadGesture: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { val in
                if let prev = lastDrag {
                    let dx = Double(val.location.x - prev.x) * 1.6
                    let dy = Double(val.location.y - prev.y) * 1.6
                    if abs(dx) > 0.2 || abs(dy) > 0.2 {
                        onMoveRel(dx, dy)
                    }
                }
                lastDrag = val.location
            }
            .onEnded { _ in
                lastDrag = nil
            }
    }

    private var touchPanGesture: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { val in
                if zoomScale > 1.02 {
                    panOffset = CGSize(
                        width: basePan.width + val.translation.width,
                        height: basePan.height + val.translation.height
                    )
                } else {
                    if let prev = lastDrag {
                        let dy = Double(val.location.y - prev.y) / 18.0
                        if abs(dy) > 0.15 {
                            onWheel(dy)
                        }
                    }
                    lastDrag = val.location
                }
            }
            .onEnded { _ in
                basePan = panOffset
                lastDrag = nil
            }
    }
}
