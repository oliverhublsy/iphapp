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

/// 蓝牙 Tab 根视图（使用原生 NavigationStack + Toolbar，在 iOS 26 自动呈现原生液态玻璃按钮与返回动效）
struct BluetoothRootView: View {
    @ObservedObject var manager: BluetoothManager
    @State private var searchText = ""
    @State private var showServices = false

    var body: some View {
        NavigationStack {
            BluetoothScanView(manager: manager, searchText: $searchText)
                .navigationTitle("蓝牙设备")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        if manager.isScanning {
                            ProgressView()
                                .tint(BLEPalette.accentBlue)
                        }
                    }

                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            withAnimation(.easeOut(duration: 0.2)) {
                                manager.filterUnnamed.toggle()
                            }
                        } label: {
                            Image(systemName: manager.filterUnnamed ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                                .foregroundStyle(manager.filterUnnamed ? BLEPalette.accentBlue : .white)
                        }

                        Button {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            manager.toggleScan()
                        } label: {
                            Text(manager.isScanning ? "停止" : "扫描")
                                .fontWeight(.semibold)
                        }
                    }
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
            if manager.connectedPeripheral == nil {
                manager.stopScan()
            }
        }
        .onChange(of: manager.connectedPeripheral != nil) { _, connected in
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
            BLEPalette.background.ignoresSafeArea()

            VStack(spacing: 0) {
                // 搜索栏 + 设备计数
                HStack(spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.subheadline)
                            .foregroundStyle(BLEPalette.labelGray)
                        TextField("搜索设备名称或 UUID", text: $searchText)
                            .font(.subheadline)
                            .foregroundStyle(.white)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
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

                    Text("\(filteredPeripherals.count) 台")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(BLEPalette.labelGray)
                }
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
                }

                // 设备列表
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
                }
                .refreshable {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    manager.startScan(clearExisting: true)
                }
            }
        }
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

// MARK: - 3. 特征值读写与通知调试页
struct CharacteristicDetailView: View {
    @ObservedObject var manager: BluetoothManager
    let characteristic: CBCharacteristic

    @State private var inputText = ""
    @State private var isHexMode = true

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

                    if canWrite {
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

                            TextField(isHexMode ? "例如：A1 B2 03 FF" : "输入要发送的文本", text: $inputText)
                                .font(.subheadline.monospaced())
                                .foregroundStyle(.white)
                                .padding(10)
                                .background(BLEPalette.innerCard)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)

                            Button {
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
                        .padding(14)
                        .background(BLEPalette.sectionCard)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }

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
        }
        .navigationTitle(BLEFormatting.characteristicName(for: characteristic.uuid))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
    }

    private func sendData() {
        let payload: Data?
        if isHexMode {
            payload = BLEFormatting.data(fromHex: inputText)
        } else {
            payload = inputText.data(using: .utf8)
        }
        guard let payload, !payload.isEmpty else {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        manager.write(payload, to: characteristic, isHexDisplay: isHexMode)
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
