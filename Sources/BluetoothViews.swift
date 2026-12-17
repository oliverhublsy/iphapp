import SwiftUI
import CoreBluetooth
import UIKit

/// 蓝牙与首页共用的深色设计色板（1:1 复刻投屏截图视觉）
enum BLEPalette {
    static let background = Color.black
    static let sectionCard = Color(red: 0.11, green: 0.118, blue: 0.15)
    static let innerCard = Color(red: 0.025, green: 0.028, blue: 0.036)
    static let accentBlue = Color(red: 0.30, green: 0.51, blue: 0.99)
    static let labelGray = Color(red: 0.54, green: 0.56, blue: 0.62)
    static let mutedBar = Color.white.opacity(0.18)
}

/// 统一收起系统软键盘
private func dismissSystemKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

/// 蓝牙 Tab 根视图（使用原生 NavigationStack + Toolbar，在 iOS 26 自动呈现原生液态玻璃按钮与返回动效）
struct BluetoothRootView: View {
    @ObservedObject var manager: BluetoothManager
    @ObservedObject var lanBridge: LANBridgeServer
    @State private var searchText = ""
    @State private var showServices = false
    @State private var showPacketsManager = false

    var body: some View {
        NavigationStack {
            BluetoothScanView(manager: manager, searchText: $searchText)
                .navigationTitle("蓝牙设备")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            dismissSystemKeyboard()
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            showPacketsManager = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "tray.full.fill")
                                    .font(.subheadline)
                                Text("数据包")
                                    .font(.subheadline.weight(.medium))
                                if !manager.savedPackets.isEmpty {
                                    Text("\(manager.savedPackets.count)")
                                        .font(.caption2.weight(.bold).monospacedDigit())
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(BLEPalette.accentBlue.opacity(0.25))
                                        .foregroundStyle(BLEPalette.accentBlue)
                                        .clipShape(Capsule())
                                }
                            }
                        }
                    }

                    ToolbarItemGroup(placement: .topBarTrailing) {
                        if manager.isScanning {
                            ProgressView()
                                .tint(BLEPalette.accentBlue)
                        }

                        Button {
                            dismissSystemKeyboard()
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            withAnimation(.easeOut(duration: 0.2)) {
                                manager.filterUnnamed.toggle()
                            }
                        } label: {
                            Image(systemName: manager.filterUnnamed ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                                .foregroundStyle(manager.filterUnnamed ? BLEPalette.accentBlue : .white)
                        }

                        Button {
                            dismissSystemKeyboard()
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            manager.toggleScan()
                        } label: {
                            Text(manager.isScanning ? "停止" : "扫描")
                                .fontWeight(.semibold)
                        }
                    }
                }
                .sheet(isPresented: $showPacketsManager) {
                    SavedPacketsManagerSheet(manager: manager, lanBridge: lanBridge)
                }
                .navigationDestination(isPresented: $showServices) {
                    BluetoothServicesView(manager: manager) {
                        manager.disconnect()
                        showServices = false
                    }
                }
        }
        .onAppear {
            manager.activateIfNeeded()
        }
        .onDisappear {
            dismissSystemKeyboard()
            if manager.connectedPeripheral == nil {
                manager.stopScan()
            }
        }
        .onChange(of: manager.connectedPeripheral != nil) { _, connected in
            if connected {
                dismissSystemKeyboard()
            }
            showServices = connected
        }
        .onChange(of: showServices) { _, showing in
            if !showing && manager.connectedPeripheral != nil {
                manager.disconnect()
            }
        }
    }
}

// MARK: - 1. 蓝牙设备扫描主界面
struct BluetoothScanView: View {
    @ObservedObject var manager: BluetoothManager
    @Binding var searchText: String
    @FocusState private var isSearchFocused: Bool

    private var filteredPeripherals: [DiscoveredPeripheral] {
        manager.peripherals
            .filter { item in
                if manager.filterUnnamed && item.isUnnamed { return false }
                let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
                if query.isEmpty { return true }
                return item.displayName.localizedCaseInsensitiveContains(query)
                    || item.id.uuidString.localizedCaseInsensitiveContains(query)
            }
            .sorted { $0.rssi > $1.rssi }
    }

    var body: some View {
        ZStack {
            BLEPalette.background
                .ignoresSafeArea()
                .onTapGesture {
                    hideSearchKeyboard()
                }

            VStack(spacing: 0) {
                // 搜索栏 + 取消/设备计数
                HStack(spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.subheadline)
                            .foregroundStyle(BLEPalette.labelGray)
                        TextField("搜索设备名称或 UUID", text: $searchText)
                            .font(.subheadline)
                            .foregroundStyle(.white)
                            .focused($isSearchFocused)
                            .submitLabel(.search)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .onSubmit {
                                hideSearchKeyboard()
                            }
                        if !searchText.isEmpty {
                            Button {
                                searchText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(BLEPalette.labelGray)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 38)
                    .background(BLEPalette.sectionCard)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                    if isSearchFocused {
                        Button("取消") {
                            hideSearchKeyboard()
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(BLEPalette.accentBlue)
                        .buttonStyle(.plain)
                        .transition(.opacity.combined(with: .move(edge: .trailing)))
                    } else {
                        Text("\(filteredPeripherals.count) 台")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(BLEPalette.labelGray)
                            .onTapGesture {
                                hideSearchKeyboard()
                            }
                    }
                }
                .animation(.easeOut(duration: 0.2), value: isSearchFocused)
                .padding(.horizontal, 14)
                .padding(.top, 8)
                .padding(.bottom, 12)

                // 蓝牙状态异常提示
                if manager.bluetoothState != .poweredOn {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(manager.stateDescription)
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.9))
                        Spacer()
                    }
                    .padding(12)
                    .background(Color.orange.opacity(0.16))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
                    .onTapGesture {
                        hideSearchKeyboard()
                    }
                }

                // 设备列表（点击列表任意处或轻轻滑动，立即收起键盘且不阻挡按钮点击）
                ScrollView {
                    LazyVStack(spacing: 10) {
                        if filteredPeripherals.isEmpty {
                            VStack(spacing: 10) {
                                Image(systemName: "dot.radiowaves.left.and.right")
                                    .font(.system(size: 34))
                                    .foregroundStyle(BLEPalette.labelGray)
                                Text(manager.isScanning ? "正在扫描附近蓝牙设备..." : "暂无设备，下拉或点击扫描")
                                    .font(.footnote)
                                    .foregroundStyle(BLEPalette.labelGray)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 72)
                        } else {
                            ForEach(filteredPeripherals) { item in
                                peripheralRow(item)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 2)
                    .padding(.bottom, 24)
                    .frame(maxWidth: .infinity, minHeight: 360, alignment: .top)
                }
                .scrollDismissesKeyboard(.immediately)
                .contentShape(Rectangle())
                .simultaneousGesture(
                    TapGesture().onEnded {
                        if isSearchFocused {
                            hideSearchKeyboard()
                        }
                    }
                )
                .refreshable {
                    hideSearchKeyboard()
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    manager.startScan(clearExisting: true)
                }
            }
        }
        .onDisappear {
            isSearchFocused = false
        }
    }

    private func hideSearchKeyboard() {
        isSearchFocused = false
        dismissSystemKeyboard()
    }

    private func peripheralRow(_ item: DiscoveredPeripheral) -> some View {
        let isConnecting = manager.connectingPeripheralID == item.id

        return HStack(spacing: 12) {
            // 左侧：4 格信号条 + dBm 数值
            VStack(spacing: 5) {
                SignalStrengthBars(rssi: item.rssi)
                Text("\(item.rssi)")
                    .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(BLEPalette.labelGray)
            }
            .frame(width: 40)

            // 中间：设备名称 + UUID + 广播服务数
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(item.displayName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(item.isUnnamed ? BLEPalette.labelGray : .white)
                        .lineLimit(1)

                    if item.advertisedServiceCount > 0 {
                        Text("\(item.advertisedServiceCount) 服务")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(BLEPalette.accentBlue)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(BLEPalette.accentBlue.opacity(0.14))
                            .clipShape(Capsule())
                    }
                }

                Text(item.id.uuidString)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(BLEPalette.labelGray)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 8)

            // 右侧：连接按钮
            Button {
                hideSearchKeyboard()
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                manager.connect(to: item)
            } label: {
                Group {
                    if isConnecting {
                        ProgressView()
                            .tint(BLEPalette.accentBlue)
                            .scaleEffect(0.8)
                    } else {
                        Text(item.isConnectable ? "连接" : "不可连")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(item.isConnectable ? BLEPalette.accentBlue : BLEPalette.labelGray)
                    }
                }
                .frame(minWidth: 56, minHeight: 30)
                .padding(.horizontal, 8)
                .background(
                    Capsule()
                        .stroke(
                            item.isConnectable ? BLEPalette.accentBlue.opacity(0.85) : BLEPalette.mutedBar,
                            lineWidth: 1
                        )
                )
            }
            .buttonStyle(.plain)
            .disabled(!item.isConnectable || isConnecting)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .background(BLEPalette.sectionCard)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

// MARK: - 2. 连接后 Services 详情页面（1:1 复刻投屏截图 + 原生 iOS 26 液态玻璃导航按钮）
struct BluetoothServicesView: View {
    @ObservedObject var manager: BluetoothManager
    let onDisconnect: () -> Void

    @State private var showAdvSheet = false

    var body: some View {
        ZStack {
            BLEPalette.background.ignoresSafeArea()

            ScrollView {
                VStack(spacing: 12) {
                    // 「设备详情」标题行 + 右侧蓝色描边胶囊「广播数据 >」
                    HStack {
                        Text("设备详情")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                        Spacer()
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            showAdvSheet = true
                        } label: {
                            HStack(spacing: 2) {
                                Text("广播数据")
                                    .font(.system(size: 13, weight: .medium))
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .foregroundStyle(BLEPalette.accentBlue)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(
                                Capsule()
                                    .stroke(BLEPalette.accentBlue.opacity(0.85), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)

                    // 设备详情深灰蓝信息块
                    VStack(alignment: .leading, spacing: 8) {
                        detailLine("名称:", value: manager.connectedDeviceName)
                        detailLine("服务数量:", value: "\(manager.services.count)")
                        HStack(spacing: 6) {
                            Text("信号强度:")
                                .font(.system(size: 14))
                                .foregroundStyle(BLEPalette.labelGray)
                            Text("\(manager.connectedRSSI) dBm")
                                .font(.system(size: 14, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.white)
                            SignalStrengthBars(rssi: manager.connectedRSSI)
                                .padding(.leading, 4)
                        }
                        HStack(alignment: .top, spacing: 6) {
                            Text("UUID:")
                                .font(.system(size: 14))
                                .foregroundStyle(BLEPalette.labelGray)
                            Text(manager.connectedPeripheral?.identifier.uuidString ?? "-")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(.white)
                                .textSelection(.enabled)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .background(BLEPalette.sectionCard)

                    // 若有后台跨通道定时发送任务正在运行，顶部展示状态条与快捷停止入口
                    if manager.isScheduledSending {
                        ActiveScheduledSendBanner(manager: manager)
                            .padding(.horizontal, 14)
                    }

                    // Services 列表分组块
                    if manager.services.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView().tint(BLEPalette.accentBlue)
                            Text("正在发现服务与特征值...")
                                .font(.footnote)
                                .foregroundStyle(BLEPalette.labelGray)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 36)
                    } else {
                        ForEach(manager.services, id: \.uuid) { service in
                            serviceSection(service)
                        }
                    }
                }
                .padding(.bottom, 32)
            }
        }
        .navigationTitle("Services")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onDisconnect()
                } label: {
                    Image(systemName: "chevron.left")
                        .fontWeight(.semibold)
                }
            }

            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    onDisconnect()
                } label: {
                    Text("断开连接")
                }
            }
        }
        .sheet(isPresented: $showAdvSheet) {
            AdvertisementDataSheet(
                deviceName: manager.connectedDeviceName,
                data: manager.connectedAdvertisementData
            )
        }
    }

    private func detailLine(_ label: String, value: String) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 14))
                .foregroundStyle(BLEPalette.labelGray)
            Text(value)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
        }
    }

    private func serviceSection(_ service: CBService) -> some View {
        let chars = manager.characteristicsByService[service.uuid] ?? []
        let serviceTitle = BLEFormatting.serviceName(for: service.uuid)

        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(serviceTitle), \(chars.count) Characteristics")
                    .font(.system(size: 14))
                    .foregroundStyle(BLEPalette.labelGray)
                Text("UUID:\(service.uuid.uuidString)")
                    .font(.system(size: 13))
                    .foregroundStyle(BLEPalette.labelGray)
            }

            ForEach(chars, id: \.uuid) { ch in
                NavigationLink {
                    CharacteristicDetailView(manager: manager, characteristic: ch)
                } label: {
                    characteristicCardLabel(ch)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 14)
        .background(BLEPalette.sectionCard)
    }

    private func characteristicCardLabel(_ ch: CBCharacteristic) -> some View {
        let chTitle = BLEFormatting.characteristicName(for: ch.uuid)
        let propLabel = BLEFormatting.propertiesLabel(for: ch.properties)
        let valueData = manager.characteristicValues[ch.uuid]
        let valueText = valueData.map { BLEFormatting.bestDisplayValue(for: $0, uuid: ch.uuid) }

        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                Text(chTitle)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)

                Text(ch.uuid.uuidString)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white.opacity(0.92))

                if let valueText, !valueText.isEmpty {
                    Text(valueText)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                }

                Text(propLabel)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(BLEPalette.accentBlue)
                    .padding(.top, 1)
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(BLEPalette.labelGray)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(BLEPalette.innerCard)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - 3. 特征值读写、常用数据包管理与通知调试页
struct CharacteristicDetailView: View {
    @ObservedObject var manager: BluetoothManager
    let characteristic: CBCharacteristic

    @State private var inputText = ""
    @State private var isHexMode = true
    @State private var checksumMode: BLEChecksumMode = .none
    @State private var inputFeedback: (text: String, isError: Bool)? = nil
    @State private var showAddPacketSheet = false
    @State private var showDecodeRulesSheet = false
    @FocusState private var isInputFocused: Bool

    // 定时按序发送配置状态
    @State private var intervalInputText = "1"
    @State private var useMillisecondsUnit = false
    @State private var loopScheduledSend = true
    @State private var enableScheduledStartTime = false
    @State private var scheduledStartTime = Date().addingTimeInterval(60)
    @State private var scheduleFeedback: (text: String, isError: Bool)? = nil
    @FocusState private var isIntervalFocused: Bool

    private var isThisCharacteristicScheduled: Bool {
        manager.isScheduledSending && manager.scheduledTargetCharacteristicUUID == characteristic.uuid
    }

    private var isNotifying: Bool {
        manager.notifyingCharacteristics.contains(characteristic.uuid) || characteristic.isNotifying
    }

    private var canRead: Bool { characteristic.properties.contains(.read) }
    private var canWrite: Bool {
        characteristic.properties.contains(.write) || characteristic.properties.contains(.writeWithoutResponse)
    }
    private var canNotify: Bool {
        characteristic.properties.contains(.notify) || characteristic.properties.contains(.indicate)
    }

    var body: some View {
        ZStack {
            BLEPalette.background.ignoresSafeArea()

            ScrollView {
                VStack(spacing: 12) {
                    // 当在其他通道（如 FFF1）开启了定时发送、切到当前通道（如 FFF2）查看接收数据时，保持持续运行并展示状态条
                    if manager.isScheduledSending && !isThisCharacteristicScheduled {
                        ActiveScheduledSendBanner(manager: manager)
                    }

                    // 特征值基本信息 + 读取/监听按钮
                    VStack(alignment: .leading, spacing: 10) {
                        Text("UUID: \(characteristic.uuid.uuidString)")
                            .font(.caption.monospaced())
                            .foregroundStyle(BLEPalette.labelGray)
                        Text("属性: \(BLEFormatting.propertiesLabel(for: characteristic.properties))")
                            .font(.caption)
                            .foregroundStyle(BLEPalette.accentBlue)

                        if let data = manager.characteristicValues[characteristic.uuid] {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("最新值")
                                    .font(.caption)
                                    .foregroundStyle(BLEPalette.labelGray)
                                Text(BLEFormatting.bestDisplayValue(for: data, uuid: characteristic.uuid))
                                    .font(.system(size: 15, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.white)
                                Text("HEX: \(BLEFormatting.hexString(from: data))")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(BLEPalette.labelGray)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(BLEPalette.innerCard)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }

                        HStack(spacing: 10) {
                            if canRead {
                                Button {
                                    isInputFocused = false
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    manager.readValue(for: characteristic)
                                } label: {
                                    Text("读取 (Read)")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 38)
                                        .background(BLEPalette.accentBlue)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }

                            if canNotify {
                                Button {
                                    isInputFocused = false
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    manager.setNotify(!isNotifying, for: characteristic)
                                } label: {
                                    Text(isNotifying ? "停止监听" : "监听通知")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(isNotifying ? .white : BLEPalette.accentBlue)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 38)
                                        .background(isNotifying ? Color.green.opacity(0.75) : BLEPalette.accentBlue.opacity(0.16))
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(14)
                    .background(BLEPalette.sectionCard)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                    // 收包协议解码仪表盘（按配置规则自动把 HEX 翻译为直观读数）
                    decodedProtocolDashboardSection

                    // 写入数据 + 常用数据包 + 定时按序发送模块
                    if canWrite {
                        writeDataSection
                        savedPacketsSection
                        scheduledSendSection
                    }

                    // 收发日志区
                    VStack(alignment: .leading, spacing: 8) {
                        Text("收发日志")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)

                        let logs = manager.logsByCharacteristic[characteristic.uuid] ?? []
                        if logs.isEmpty {
                            Text("暂无数据记录")
                                .font(.caption)
                                .foregroundStyle(BLEPalette.labelGray)
                                .padding(.vertical, 12)
                        } else {
                            ForEach(logs) { entry in
                                HStack(alignment: .top, spacing: 8) {
                                    Text(entry.direction.rawValue)
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                        .foregroundStyle(entry.direction == .write ? .orange : BLEPalette.accentBlue)
                                        .frame(width: 46, alignment: .leading)
                                    Text(entry.text)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.white)
                                    Spacer()
                                    Text(entry.timestamp.formatted(date: .omitted, time: .standard))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(BLEPalette.labelGray)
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
                .padding(.horizontal, 14)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.immediately)
            .simultaneousGesture(
                TapGesture().onEnded {
                    if isInputFocused || isIntervalFocused {
                        isInputFocused = false
                        isIntervalFocused = false
                        dismissSystemKeyboard()
                    }
                }
            )
        }
        .navigationTitle(BLEFormatting.characteristicName(for: characteristic.uuid))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .onAppear {
            syncScheduleControlsFromManager()
        }
        // 注意：离开当前通道（如从 FFF1 切换到 FFF2 查看接收数据）不停止定时发送，
        // 仅在手动点击停止或蓝牙断开连接时才停止定时发送任务。
        .sheet(isPresented: $showAddPacketSheet) {
            AddSavedPacketSheet(
                initialPayload: inputText,
                initialIsHex: isHexMode
            ) { name, payload, isHex in
                withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                    manager.addSavedPacket(name: name, payload: payload, isHex: isHex, checksumMode: checksumMode)
                }
                showFeedback("已添加到常用数据包", isError: false)
            }
        }
        .sheet(isPresented: $showDecodeRulesSheet) {
            BLEDecodeRulesSheet(manager: manager)
        }
    }

    // MARK: - 收包协议实时解码仪表盘
    private var decodedProtocolDashboardSection: some View {
        let latestData = manager.characteristicValues[characteristic.uuid]
        let decodedFields = latestData.map { BLEProtocolDecoder.decode(data: $0, rules: manager.decodeRules) } ?? []

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(BLEPalette.accentBlue)
                    Text("协议解码仪表盘")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                }
                Spacer()
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    showDecodeRulesSheet = true
                } label: {
                    Text(manager.decodeRules.isEmpty ? "配置模板" : "模板 (\(manager.decodeRules.count))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BLEPalette.accentBlue)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(BLEPalette.accentBlue.opacity(0.16))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }

            if manager.decodeRules.isEmpty {
                Text("配置字节偏移、类型与缩放系数，自动把收到的 HEX 翻译为直观数值（如电压、温度、电量）。")
                    .font(.caption)
                    .foregroundStyle(BLEPalette.labelGray)
            } else if decodedFields.isEmpty {
                Text(latestData == nil ? "等待设备上报数据后自动解析..." : "当前最新帧未命中已启用的解码规则（请检查帧头或长度）。")
                    .font(.caption)
                    .foregroundStyle(BLEPalette.labelGray)
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(decodedFields) { field in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(field.name)
                                .font(.caption2)
                                .foregroundStyle(BLEPalette.labelGray)
                                .lineLimit(1)
                            HStack(alignment: .firstTextBaseline, spacing: 3) {
                                Text(field.formattedValue)
                                    .font(.system(size: 18, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                                if !field.unit.isEmpty {
                                    Text(field.unit)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(BLEPalette.accentBlue)
                                }
                            }
                            Text("RAW: \(field.rawHex)")
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(BLEPalette.labelGray.opacity(0.85))
                                .lineLimit(1)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(BLEPalette.innerCard)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            }
        }
        .padding(14)
        .background(BLEPalette.sectionCard)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - 写入数据卡片
    private var writeDataSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("写入数据")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Spacer()
                Picker("", selection: $isHexMode) {
                    Text("HEX").tag(true)
                    Text("UTF-8").tag(false)
                }
                .pickerStyle(.segmented)
                .frame(width: 130)
            }

            HStack(spacing: 8) {
                TextField(isHexMode ? "例如：A1 B2 03 FF" : "输入要发送的文本", text: $inputText)
                    .font(.subheadline.monospaced())
                    .foregroundStyle(.white)
                    .focused($isInputFocused)
                    .submitLabel(.done)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onSubmit {
                        isInputFocused = false
                    }

                if !inputText.isEmpty {
                    Button {
                        inputText = ""
                        inputFeedback = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(BLEPalette.labelGray)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(10)
            .background(BLEPalette.innerCard)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            // 自动校验码选择 + 拼接帧尾实时预览
            HStack(spacing: 8) {
                Text("自动校验码")
                    .font(.caption)
                    .foregroundStyle(BLEPalette.labelGray)
                Spacer()
                Picker("校验码", selection: $checksumMode) {
                    ForEach(BLEChecksumMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.menu)
                .tint(checksumMode == .none ? BLEPalette.labelGray : Color.orange)
            }

            if checksumMode != .none, let previewData = currentResolvedSendData() {
                let tailHex = BLEFormatting.hexString(from: checksumMode.checksumBytes(for: currentRawInputData() ?? Data()))
                VStack(alignment: .leading, spacing: 2) {
                    Text("自动追加 \(checksumMode.shortBadge)：\(tailHex)")
                        .font(.caption2.weight(.semibold).monospaced())
                        .foregroundStyle(Color.orange)
                    Text("完整帧：\(BLEFormatting.hexString(from: previewData))")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.white.opacity(0.82))
                        .lineLimit(2)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            if let feedback = inputFeedback {
                Text(feedback.text)
                    .font(.caption)
                    .foregroundStyle(feedback.isError ? .orange : BLEPalette.accentBlue)
            }

            HStack(spacing: 10) {
                Button {
                    saveCurrentInputAsPacket()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "bookmark.fill")
                            .font(.caption)
                        Text("存为常用")
                            .font(.subheadline.weight(.medium))
                    }
                    .foregroundStyle(BLEPalette.accentBlue)
                    .padding(.horizontal, 14)
                    .frame(height: 38)
                    .background(BLEPalette.accentBlue.opacity(0.16))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    isInputFocused = false
                    dismissSystemKeyboard()
                    sendData()
                } label: {
                    Text("发送")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 38)
                        .background(BLEPalette.accentBlue)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(BLEPalette.sectionCard)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - 常用数据包卡片（支持勾选顺序、添加、点击一键填入、删除）
    private var savedPacketsSection: some View {
        let allSelected = !manager.savedPackets.isEmpty
            && manager.scheduledPacketsQueue.count == manager.savedPackets.count

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("常用数据包")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                if !manager.savedPackets.isEmpty {
                    Text("\(manager.savedPackets.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(BLEPalette.labelGray)
                }
                Spacer()
                if !manager.savedPackets.isEmpty {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation(.easeOut(duration: 0.18)) {
                            if allSelected {
                                manager.clearScheduledPackets()
                            } else {
                                manager.selectAllSavedPacketsForSchedule()
                            }
                        }
                    } label: {
                        Text(allSelected ? "取消全选" : "全选")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(BLEPalette.labelGray)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    isInputFocused = false
                    isIntervalFocused = false
                    dismissSystemKeyboard()
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    showAddPacketSheet = true
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .bold))
                        Text("添加")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundStyle(BLEPalette.accentBlue)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        Capsule()
                            .stroke(BLEPalette.accentBlue.opacity(0.85), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            }

            if manager.savedPackets.isEmpty {
                Text("暂无常用数据包，点击右上角「+ 添加」或输入后点「存为常用」")
                    .font(.caption)
                    .foregroundStyle(BLEPalette.labelGray)
                    .padding(.vertical, 6)
            } else {
                Text("勾选左侧圆圈即可按勾选顺序加入下方定时发送队列")
                    .font(.caption2)
                    .foregroundStyle(BLEPalette.labelGray)

                VStack(spacing: 8) {
                    ForEach(manager.savedPackets) { packet in
                        savedPacketRow(packet)
                    }
                }
            }
        }
        .padding(14)
        .background(BLEPalette.sectionCard)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func savedPacketRow(_ packet: SavedBLEPacket) -> some View {
        let isSelected = inputText == packet.payload && isHexMode == packet.isHex
        let orderNumber = manager.scheduledOrder(for: packet.id)
        let isActiveSending = isThisCharacteristicScheduled && manager.scheduledActivePacketID == packet.id

        return HStack(spacing: 10) {
            // 左侧勾选框（勾选后直接显示发送顺序序号 1, 2, 3...）
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) {
                    manager.toggleScheduledPacket(packet.id)
                }
            } label: {
                ZStack {
                    if let orderNumber {
                        Circle()
                            .fill(isActiveSending ? Color.green : BLEPalette.accentBlue)
                        Text("\(orderNumber)")
                            .font(.system(size: 12, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white)
                    } else {
                        Circle()
                            .stroke(BLEPalette.labelGray.opacity(0.65), lineWidth: 1.5)
                    }
                }
                .frame(width: 22, height: 22)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                isInputFocused = false
                isIntervalFocused = false
                dismissSystemKeyboard()
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(.easeOut(duration: 0.18)) {
                    isHexMode = packet.isHex
                    inputText = packet.payload
                    checksumMode = packet.checksumMode
                }
                showFeedback("已填入「\(packet.displayTitle)」，点击发送即可", isError: false)
            } label: {
                HStack(spacing: 10) {
                    VStack(spacing: 3) {
                        Text(packet.isHex ? "HEX" : "UTF-8")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(packet.isHex ? BLEPalette.accentBlue : .green)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background((packet.isHex ? BLEPalette.accentBlue : Color.green).opacity(0.15))
                            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        if packet.checksumMode != .none {
                            Text(packet.checksumMode.shortBadge)
                                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(Color.orange)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1.5)
                                .background(Color.orange.opacity(0.16))
                                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        }
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        if !packet.name.isEmpty {
                            Text(packet.name)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                        }
                        Text(packet.payload)
                            .font(.system(size: packet.name.isEmpty ? 13.5 : 12, design: .monospaced))
                            .foregroundStyle(packet.name.isEmpty ? .white : BLEPalette.labelGray)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 删除常用数据包按钮
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                    manager.deleteSavedPacket(packet)
                }
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 13))
                    .foregroundStyle(BLEPalette.labelGray)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .background(BLEPalette.innerCard)
        .overlay {
            if isActiveSending {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(Color.green.opacity(0.90), lineWidth: 1.4)
            } else if isSelected {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(BLEPalette.accentBlue.opacity(0.75), lineWidth: 1)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    // MARK: - 定时按序发送控制卡片
    private var scheduledSendSection: some View {
        let queue = manager.scheduledPacketsQueue
        let quickPresets: [(label: String, ms: Int)] = [
            ("200ms", 200),
            ("500ms", 500),
            ("1秒", 1000),
            ("2秒", 2000),
            ("5秒", 5000)
        ]

        return VStack(alignment: .leading, spacing: 12) {
            // 标题 + 运行状态徽章
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "timer")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(BLEPalette.accentBlue)
                    Text("定时按序发送")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                }

                Spacer()

                if isThisCharacteristicScheduled {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(manager.scheduledStartDate != nil ? Color.orange : Color.green)
                            .frame(width: 7, height: 7)
                        Text(manager.scheduledStartDate != nil ? "预约等待" : "发送中")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(manager.scheduledStartDate != nil ? Color.orange : Color.green)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background((manager.scheduledStartDate != nil ? Color.orange : Color.green).opacity(0.16))
                    .clipShape(Capsule())
                } else {
                    Text("已勾选 \(queue.count) 包")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(queue.isEmpty ? BLEPalette.labelGray : BLEPalette.accentBlue)
                }
            }

            // 已勾选队列顺序预览与微调（可上移/下移调整发送先后顺序）
            if !queue.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("发送顺序（可调整先后）")
                        .font(.caption)
                        .foregroundStyle(BLEPalette.labelGray)

                    ForEach(Array(queue.enumerated()), id: \.element.id) { index, packet in
                        let isCurrent = isThisCharacteristicScheduled && manager.scheduledActivePacketID == packet.id
                        HStack(spacing: 8) {
                            Text("\(index + 1)")
                                .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(.white)
                                .frame(width: 20, height: 20)
                                .background(isCurrent ? Color.green : BLEPalette.accentBlue)
                                .clipShape(Circle())

                            Text(packet.displayTitle)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.white)
                                .lineLimit(1)

                            Spacer(minLength: 4)

                            if queue.count > 1 {
                                HStack(spacing: 4) {
                                    Button {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        withAnimation(.easeOut(duration: 0.18)) {
                                            manager.moveScheduledPacket(packet.id, offset: -1)
                                        }
                                    } label: {
                                        Image(systemName: "chevron.up")
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(index == 0 ? BLEPalette.labelGray.opacity(0.35) : Color.white.opacity(0.8))
                                            .frame(width: 26, height: 24)
                                            .background(Color.white.opacity(0.06))
                                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(index == 0 || isThisCharacteristicScheduled)

                                    Button {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        withAnimation(.easeOut(duration: 0.18)) {
                                            manager.moveScheduledPacket(packet.id, offset: 1)
                                        }
                                    } label: {
                                        Image(systemName: "chevron.down")
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(index == queue.count - 1 ? BLEPalette.labelGray.opacity(0.35) : Color.white.opacity(0.8))
                                            .frame(width: 26, height: 24)
                                            .background(Color.white.opacity(0.06))
                                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(index == queue.count - 1 || isThisCharacteristicScheduled)
                                }
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(BLEPalette.innerCard)
                        .overlay {
                            if isCurrent {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .stroke(Color.green.opacity(0.85), lineWidth: 1)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                }
            }

            // 发送间隔设定（快捷预设 + 自定义精确输入）
            VStack(alignment: .leading, spacing: 8) {
                Text("发送间隔时间")
                    .font(.caption)
                    .foregroundStyle(BLEPalette.labelGray)

                HStack(spacing: 6) {
                    ForEach(quickPresets, id: \.ms) { preset in
                        let selected = currentParsedIntervalMs() == preset.ms
                        Button {
                            isIntervalFocused = false
                            dismissSystemKeyboard()
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            applyIntervalPreset(ms: preset.ms)
                        } label: {
                            Text(preset.label)
                                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(selected ? Color.white : BLEPalette.labelGray)
                                .frame(maxWidth: .infinity)
                                .frame(height: 30)
                                .background(selected ? BLEPalette.accentBlue : BLEPalette.innerCard)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(isThisCharacteristicScheduled)
                    }
                }

                HStack(spacing: 8) {
                    TextField(useMillisecondsUnit ? "例如：1000" : "例如：1.5", text: $intervalInputText)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.white)
                        .keyboardType(.decimalPad)
                        .focused($isIntervalFocused)
                        .padding(.horizontal, 10)
                        .frame(height: 36)
                        .background(BLEPalette.innerCard)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .disabled(isThisCharacteristicScheduled)

                    Picker("", selection: $useMillisecondsUnit) {
                        Text("秒").tag(false)
                        Text("ms").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 110)
                    .disabled(isThisCharacteristicScheduled)
                }
            }

            // 循环发送 & 预约定时开始开关
            VStack(spacing: 8) {
                Toggle(isOn: $loopScheduledSend) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("循环按序发送")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.white)
                        Text(loopScheduledSend ? "发完最后一包后自动回到第 1 包循环" : "按顺序发完一轮后自动停止")
                            .font(.caption2)
                            .foregroundStyle(BLEPalette.labelGray)
                    }
                }
                .tint(BLEPalette.accentBlue)
                .disabled(isThisCharacteristicScheduled)

                Divider()
                    .background(Color.white.opacity(0.08))

                Toggle(isOn: $enableScheduledStartTime) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("指定开始时间")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.white)
                        Text(enableScheduledStartTime ? "到达设定时刻后自动开始按序发送" : "点击下方按钮立即开始")
                            .font(.caption2)
                            .foregroundStyle(BLEPalette.labelGray)
                    }
                }
                .tint(BLEPalette.accentBlue)
                .disabled(isThisCharacteristicScheduled)
                .onChange(of: enableScheduledStartTime) { _, enabled in
                    if enabled && scheduledStartTime <= Date() {
                        scheduledStartTime = Date().addingTimeInterval(60)
                    }
                }

                if enableScheduledStartTime {
                    HStack {
                        Text("开始时刻")
                            .font(.caption)
                            .foregroundStyle(BLEPalette.labelGray)
                        Spacer()
                        DatePicker(
                            "",
                            selection: $scheduledStartTime,
                            displayedComponents: [.hourAndMinute]
                        )
                        .labelsHidden()
                        .datePickerStyle(.compact)
                        .tint(BLEPalette.accentBlue)
                        .disabled(isThisCharacteristicScheduled)
                    }
                    .padding(.top, 2)
                }
            }
            .padding(11)
            .background(BLEPalette.innerCard)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))

            // 实时运行状态或校验提示
            if isThisCharacteristicScheduled && !manager.scheduledStatusText.isEmpty {
                HStack(spacing: 8) {
                    ProgressView()
                        .tint(manager.scheduledStartDate != nil ? Color.orange : Color.green)
                        .scaleEffect(0.75)
                    Text(manager.scheduledStatusText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.9))
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background((manager.scheduledStartDate != nil ? Color.orange : Color.green).opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            } else if let feedback = scheduleFeedback {
                Text(feedback.text)
                    .font(.caption)
                    .foregroundStyle(feedback.isError ? Color.orange : BLEPalette.accentBlue)
            }

            // 开始 / 停止按钮
            Button {
                isInputFocused = false
                isIntervalFocused = false
                dismissSystemKeyboard()
                toggleScheduledSending()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isThisCharacteristicScheduled ? "stop.fill" : "play.fill")
                        .font(.caption.weight(.bold))
                    Text(
                        isThisCharacteristicScheduled
                            ? "停止定时发送"
                            : (enableScheduledStartTime
                               ? "启动预约定时发送（\(queue.count) 包）"
                               : "开始定时发送（\(queue.count) 包）")
                    )
                    .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 40)
                .background(
                    isThisCharacteristicScheduled
                        ? Color.red.opacity(0.85)
                        : (queue.isEmpty ? BLEPalette.accentBlue.opacity(0.38) : BLEPalette.accentBlue)
                )
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(BLEPalette.sectionCard)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func syncScheduleControlsFromManager() {
        let ms = max(50, manager.scheduledIntervalMs)
        if ms < 1000 {
            useMillisecondsUnit = true
            intervalInputText = "\(ms)"
        } else {
            useMillisecondsUnit = false
            if ms % 1000 == 0 {
                intervalInputText = "\(ms / 1000)"
            } else {
                intervalInputText = String(format: "%.2g", Double(ms) / 1000.0)
            }
        }
        loopScheduledSend = manager.scheduledLoopEnabled
    }

    private func applyIntervalPreset(ms: Int) {
        if ms < 1000 {
            useMillisecondsUnit = true
            intervalInputText = "\(ms)"
        } else {
            useMillisecondsUnit = false
            intervalInputText = "\(ms / 1000)"
        }
        scheduleFeedback = nil
    }

    private func currentParsedIntervalMs() -> Int? {
        let trimmed = intervalInputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Double(trimmed), value > 0 else { return nil }
        let ms = useMillisecondsUnit ? Int(round(value)) : Int(round(value * 1000.0))
        return ms
    }

    private func resolvedScheduledStartDate() -> Date? {
        guard enableScheduledStartTime else { return nil }
        let cal = Calendar.current
        let comps = cal.dateComponents([.hour, .minute], from: scheduledStartTime)
        let now = Date()
        guard let todayTarget = cal.date(
            bySettingHour: comps.hour ?? 0,
            minute: comps.minute ?? 0,
            second: 0,
            of: now
        ) else {
            return nil
        }
        // 如果设定的时分早于或等于当前时间，自动顺延到明天同一时刻
        if todayTarget <= now {
            return cal.date(byAdding: .day, value: 1, to: todayTarget)
        }
        return todayTarget
    }

    private func toggleScheduledSending() {
        if isThisCharacteristicScheduled {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            manager.stopScheduledSending(reason: "已手动停止定时发送")
            scheduleFeedback = ("已停止定时发送", false)
            return
        }

        guard let ms = currentParsedIntervalMs(), ms >= 50 else {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            scheduleFeedback = ("请输入有效间隔时间（最小 50ms / 0.05秒）", true)
            return
        }

        let startDate = resolvedScheduledStartDate()
        if let err = manager.startScheduledSending(
            to: characteristic,
            intervalMs: ms,
            loop: loopScheduledSend,
            startAt: startDate
        ) {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            scheduleFeedback = (err, true)
        } else {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            scheduleFeedback = nil
        }
    }

    private func saveCurrentInputAsPacket() {
        let trimmed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            showFeedback("请先输入数据包内容，或点下方「+ 添加」", isError: true)
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            return
        }
        if isHexMode && BLEFormatting.data(fromHex: trimmed) == nil {
            showFeedback("HEX 格式不正确（需为偶数位 0-9 / A-F）", isError: true)
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
            manager.addSavedPacket(name: "", payload: trimmed, isHex: isHexMode, checksumMode: checksumMode)
        }
        showFeedback("已保存到常用数据包", isError: false)
    }

    private func currentRawInputData() -> Data? {
        if isHexMode {
            return BLEFormatting.data(fromHex: inputText)
        }
        let d = inputText.data(using: .utf8)
        return (d?.isEmpty == false) ? d : nil
    }

    private func currentResolvedSendData() -> Data? {
        guard let raw = currentRawInputData(), !raw.isEmpty else { return nil }
        return checksumMode.apply(to: raw)
    }

    private func sendData() {
        guard let finalPayload = currentResolvedSendData(), !finalPayload.isEmpty else {
            showFeedback(isHexMode ? "HEX 格式不正确（需为偶数位 0-9 / A-F）" : "请输入要发送的文本", isError: true)
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        manager.write(finalPayload, to: characteristic, isHexDisplay: isHexMode || checksumMode != .none)
        let suffix = checksumMode == .none ? "" : "（含 \(checksumMode.shortBadge)）"
        showFeedback("已发送 \(finalPayload.count) 字节\(suffix)", isError: false)
    }

    private func showFeedback(_ text: String, isError: Bool) {
        withAnimation(.easeOut(duration: 0.18)) {
            inputFeedback = (text, isError)
        }
    }
}

// MARK: - 添加常用数据包弹窗
struct AddSavedPacketSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var name: String = ""
    @State private var payload: String
    @State private var isHex: Bool
    @State private var errorMessage: String?

    let onSave: (String, String, Bool) -> Void

    init(initialPayload: String = "", initialIsHex: Bool = true, onSave: @escaping (String, String, Bool) -> Void) {
        _payload = State(initialValue: initialPayload)
        _isHex = State(initialValue: initialIsHex)
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            ZStack {
                BLEPalette.background.ignoresSafeArea()

                Form {
                    Section("备注名称（选填）") {
                        TextField("例如：开机指令 / 查询状态", text: $name)
                            .foregroundStyle(.white)
                            .listRowBackground(BLEPalette.sectionCard)
                    }

                    Section("数据格式与内容") {
                        Picker("格式", selection: $isHex) {
                            Text("HEX").tag(true)
                            Text("UTF-8").tag(false)
                        }
                        .pickerStyle(.segmented)
                        .listRowBackground(BLEPalette.sectionCard)

                        TextField(isHex ? "例如：A1 B2 03 FF" : "输入文本内容", text: $payload)
                            .font(.subheadline.monospaced())
                            .foregroundStyle(.white)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .listRowBackground(BLEPalette.sectionCard)
                    }

                    if let errorMessage {
                        Section {
                            Text(errorMessage)
                                .font(.footnote)
                                .foregroundStyle(.orange)
                                .listRowBackground(Color.clear)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .scrollDismissesKeyboard(.immediately)
            }
            .navigationTitle("添加常用数据包")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        save()
                    }
                    .fontWeight(.semibold)
                }
            }
            .preferredColorScheme(.dark)
        }
        .presentationDetents([.medium])
    }

    private func save() {
        let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "请输入数据包内容"
            return
        }
        if isHex && BLEFormatting.data(fromHex: trimmed) == nil {
            errorMessage = "HEX 格式不正确，请输入偶数位十六进制字符（如 A1 B2 03）"
            return
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        onSave(name, trimmed, isHex)
        dismiss()
    }
}

// MARK: - 广播数据弹窗（对应截图右上角「广播数据 >」）
struct AdvertisementDataSheet: View {
    let deviceName: String
    let data: [String: Any]
    @Environment(\.dismiss) private var dismiss

    private var entries: [(key: String, value: String)] {
        data.keys.sorted().map { key in
            let raw = data[key]
            let formatted: String
            if let d = raw as? Data {
                formatted = "0x" + BLEFormatting.hexString(from: d)
            } else if let uuids = raw as? [CBUUID] {
                formatted = uuids.map(\.uuidString).joined(separator: ", ")
            } else if let dict = raw as? [CBUUID: Data] {
                formatted = dict.map { "\($0.key.uuidString): 0x\(BLEFormatting.hexString(from: $0.value))" }.joined(separator: "\n")
            } else {
                formatted = "\(raw ?? "-")"
            }
            return (key, formatted)
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                BLEPalette.background.ignoresSafeArea()
                List {
                    Section("设备") {
                        Text(deviceName)
                            .foregroundStyle(.white)
                            .listRowBackground(BLEPalette.sectionCard)
                    }
                    Section("广播字段") {
                        if entries.isEmpty {
                            Text("无广播数据")
                                .foregroundStyle(BLEPalette.labelGray)
                                .listRowBackground(BLEPalette.sectionCard)
                        } else {
                            ForEach(entries, id: \.key) { item in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.key)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(BLEPalette.accentBlue)
                                    Text(item.value)
                                        .font(.footnote.monospaced())
                                        .foregroundStyle(.white)
                                }
                                .listRowBackground(BLEPalette.sectionCard)
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("广播数据")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .preferredColorScheme(.dark)
        }
    }
}

// MARK: - 4 格阶梯信号强度图标（1:1 复刻截图里的蓝色信号条）
struct SignalStrengthBars: View {
    let rssi: Int

    var body: some View {
        let activeBars = BLEFormatting.signalBars(for: rssi)
        HStack(alignment: .bottom, spacing: 2.2) {
            ForEach(0..<4, id: \.self) { index in
                RoundedRectangle(cornerRadius: 1.2, style: .continuous)
                    .fill(index < activeBars ? BLEPalette.accentBlue : BLEPalette.mutedBar)
                    .frame(width: 3, height: CGFloat(5 + index * 3))
            }
        }
        .frame(height: 15, alignment: .bottom)
    }
}
