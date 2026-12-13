import Foundation
import CoreBluetooth
import SwiftUI

/// 扫描到的 BLE 设备模型
struct DiscoveredPeripheral: Identifiable {
    let id: UUID
    let peripheral: CBPeripheral
    var name: String
    var rssi: Int
    var isConnectable: Bool
    var advertisementData: [String: Any]
    var lastUpdated: Date

    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "N/A" : trimmed
    }

    var isUnnamed: Bool {
        name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var advertisedServiceCount: Int {
        (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID])?.count ?? 0
    }
}

/// 特征值收发日志条目
struct BLELogEntry: Identifiable {
    enum Direction: String {
        case read = "READ"
        case write = "WRITE"
        case notify = "NOTIFY"
        case info = "INFO"
    }

    let id = UUID()
    let timestamp: Date
    let direction: Direction
    let text: String
}

/// 常用发送数据包模型（持久化保存）
struct SavedBLEPacket: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var payload: String
    var isHex: Bool

    init(id: UUID = UUID(), name: String, payload: String, isHex: Bool) {
        self.id = id
        self.name = name
        self.payload = payload
        self.isHex = isHex
    }

    var displayTitle: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? payload : trimmed
    }
}

/// 真实 CoreBluetooth BLE 扫描、连接与调试管理器
final class BluetoothManager: NSObject, ObservableObject {
    @Published var bluetoothState: CBManagerState = .unknown
    @Published var isScanning = false
    @Published var peripherals: [DiscoveredPeripheral] = []

    @Published var connectingPeripheralID: UUID?
    @Published var connectedPeripheral: CBPeripheral?
    @Published var connectedDeviceName: String = ""
    @Published var connectedRSSI: Int = -60
    @Published var connectedAdvertisementData: [String: Any] = [:]

    @Published var services: [CBService] = []
    @Published var characteristicsByService: [CBUUID: [CBCharacteristic]] = [:]
    @Published var characteristicValues: [CBUUID: Data] = [:]
    @Published var notifyingCharacteristics: Set<CBUUID> = []
    @Published var logsByCharacteristic: [CBUUID: [BLELogEntry]] = [:]
    @Published var savedPackets: [SavedBLEPacket] = []
    @Published var lastErrorMessage: String?

    @AppStorage("ble_filter_unnamed") var filterUnnamed: Bool = false
    @AppStorage("ble_auto_chunk_write") var autoChunkWrite: Bool = true

    private let savedPacketsStorageKey = "ble_saved_packets_v1"
    private var central: CBCentralManager?
    private var rssiTimer: Timer?

    override init() {
        super.init()
        loadSavedPackets()
    }

    // MARK: - 常用数据包增删与持久化
    func addSavedPacket(name: String, payload: String, isHex: Bool) {
        let trimmedPayload = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPayload.isEmpty else { return }
        let packet = SavedBLEPacket(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            payload: trimmedPayload,
            isHex: isHex
        )
        savedPackets.insert(packet, at: 0)
        persistSavedPackets()
    }

    func deleteSavedPacket(_ packet: SavedBLEPacket) {
        savedPackets.removeAll { $0.id == packet.id }
        persistSavedPackets()
    }

    private func loadSavedPackets() {
        guard let data = UserDefaults.standard.data(forKey: savedPacketsStorageKey),
              let decoded = try? JSONDecoder().decode([SavedBLEPacket].self, from: data) else {
            return
        }
        savedPackets = decoded
    }

    private func persistSavedPackets() {
        if let encoded = try? JSONEncoder().encode(savedPackets) {
            UserDefaults.standard.set(encoded, forKey: savedPacketsStorageKey)
        }
    }

    /// 首次进入蓝牙页面时再初始化 CoreBluetooth，避免刚打开首页就弹蓝牙权限框
    func activateIfNeeded() {
        if central == nil {
            central = CBCentralManager(delegate: self, queue: .main)
        } else if bluetoothState == .poweredOn && connectedPeripheral == nil && !isScanning {
            startScan(clearExisting: false)
        }
    }

    deinit {
        rssiTimer?.invalidate()
    }

    var stateDescription: String {
        switch bluetoothState {
        case .poweredOn: return "蓝牙已开启"
        case .poweredOff: return "蓝牙未开启"
        case .unauthorized: return "未授权蓝牙权限"
        case .unsupported: return "设备不支持蓝牙"
        case .resetting: return "蓝牙重置中"
        default: return "初始化中"
        }
    }

    // MARK: - 扫描控制
    func startScan(clearExisting: Bool = false) {
        guard bluetoothState == .poweredOn else {
            lastErrorMessage = stateDescription
            return
        }
        if clearExisting {
            peripherals.removeAll()
        }
        lastErrorMessage = nil
        isScanning = true
        central?.scanForPeripherals(
            withServices: nil,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
        )
    }

    func stopScan() {
        central?.stopScan()
        isScanning = false
    }

    func toggleScan() {
        if isScanning {
            stopScan()
        } else {
            startScan(clearExisting: false)
        }
    }

    // MARK: - 连接与断开
    func connect(to item: DiscoveredPeripheral) {
        guard bluetoothState == .poweredOn else { return }
        stopScan()

        if let current = connectedPeripheral, current.identifier != item.id {
            central?.cancelPeripheralConnection(current)
        }

        connectingPeripheralID = item.id
        connectedDeviceName = item.displayName
        connectedRSSI = item.rssi
        connectedAdvertisementData = item.advertisementData
        services = []
        characteristicsByService = [:]
        characteristicValues = [:]
        notifyingCharacteristics = []
        logsByCharacteristic = [:]

        item.peripheral.delegate = self
        central?.connect(item.peripheral, options: nil)
    }

    func disconnect() {
        rssiTimer?.invalidate()
        rssiTimer = nil
        if let peripheral = connectedPeripheral {
            central?.cancelPeripheralConnection(peripheral)
        }
        connectingPeripheralID = nil
        connectedPeripheral = nil
        services = []
        characteristicsByService = [:]
        characteristicValues = [:]
        notifyingCharacteristics = []
    }

    // MARK: - 特征值读写与订阅
    func readValue(for characteristic: CBCharacteristic) {
        guard let peripheral = connectedPeripheral else { return }
        peripheral.readValue(for: characteristic)
    }

    func setNotify(_ enabled: Bool, for characteristic: CBCharacteristic) {
        guard let peripheral = connectedPeripheral else { return }
        peripheral.setNotifyValue(enabled, for: characteristic)
    }

    func write(_ data: Data, to characteristic: CBCharacteristic, isHexDisplay: Bool) {
        guard let peripheral = connectedPeripheral, !data.isEmpty else { return }

        let writeType: CBCharacteristicWriteType = characteristic.properties.contains(.write)
            ? .withResponse
            : .withoutResponse

        let maxLen = max(20, peripheral.maximumWriteValueLength(for: writeType))
        if autoChunkWrite && data.count > maxLen {
            var offset = 0
            while offset < data.count {
                let end = min(offset + maxLen, data.count)
                let chunk = data.subdata(in: offset..<end)
                peripheral.writeValue(chunk, for: characteristic, type: writeType)
                offset = end
            }
        } else {
            peripheral.writeValue(data, for: characteristic, type: writeType)
        }

        let desc = isHexDisplay ? BLEFormatting.hexString(from: data) : (String(data: data, encoding: .utf8) ?? BLEFormatting.hexString(from: data))
        appendLog(for: characteristic.uuid, direction: .write, text: desc)
    }

    private func startRSSIPolling() {
        rssiTimer?.invalidate()
        rssiTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.connectedPeripheral?.readRSSI()
        }
    }

    private func appendLog(for uuid: CBUUID, direction: BLELogEntry.Direction, text: String) {
        var list = logsByCharacteristic[uuid] ?? []
        list.insert(BLELogEntry(timestamp: Date(), direction: direction, text: text), at: 0)
        if list.count > 120 {
            list.removeLast(list.count - 120)
        }
        logsByCharacteristic[uuid] = list
    }
}

// MARK: - CBCentralManagerDelegate
extension BluetoothManager: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        bluetoothState = central.state
        if central.state == .poweredOn {
            startScan(clearExisting: false)
        } else {
            isScanning = false
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let rssiValue = RSSI.intValue == 127 ? -99 : RSSI.intValue
        let advName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let name = advName ?? peripheral.name ?? ""
        let connectable = (advertisementData[CBAdvertisementDataIsConnectable] as? NSNumber)?.boolValue ?? true

        if let index = peripherals.firstIndex(where: { $0.id == peripheral.identifier }) {
            var existing = peripherals[index]
            if !name.isEmpty {
                existing.name = name
            }
            existing.rssi = rssiValue
            existing.isConnectable = connectable
            existing.advertisementData = advertisementData
            existing.lastUpdated = Date()
            peripherals[index] = existing
        } else {
            let item = DiscoveredPeripheral(
                id: peripheral.identifier,
                peripheral: peripheral,
                name: name,
                rssi: rssiValue,
                isConnectable: connectable,
                advertisementData: advertisementData,
                lastUpdated: Date()
            )
            peripherals.append(item)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        connectingPeripheralID = nil
        connectedPeripheral = peripheral
        if let realName = peripheral.name, !realName.isEmpty {
            connectedDeviceName = realName
        }
        peripheral.delegate = self
        peripheral.discoverServices(nil)
        peripheral.readRSSI()
        startRSSIPolling()
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        connectingPeripheralID = nil
        lastErrorMessage = error?.localizedDescription ?? "连接设备失败"
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        rssiTimer?.invalidate()
        rssiTimer = nil
        if connectedPeripheral?.identifier == peripheral.identifier {
            connectedPeripheral = nil
            services = []
            characteristicsByService = [:]
        }
        connectingPeripheralID = nil
    }
}

// MARK: - CBPeripheralDelegate
extension BluetoothManager: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        if error == nil {
            let val = RSSI.intValue
            if val != 127 {
                connectedRSSI = val
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard error == nil, let discovered = peripheral.services else { return }
        services = discovered
        for service in discovered {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard error == nil, let chars = service.characteristics else { return }
        characteristicsByService[service.uuid] = chars

        // 自动读取标准可读特征值（例如 Device Information 中的厂商/型号，连接后直接展示）
        for ch in chars where ch.properties.contains(.read) {
            peripheral.readValue(for: ch)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, let data = characteristic.value else { return }
        characteristicValues[characteristic.uuid] = data
        let direction: BLELogEntry.Direction = characteristic.isNotifying ? .notify : .read
        let readable = BLEFormatting.bestDisplayValue(for: data, uuid: characteristic.uuid)
        appendLog(for: characteristic.uuid, direction: direction, text: readable)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil else {
            appendLog(for: characteristic.uuid, direction: .info, text: "订阅失败: \(error!.localizedDescription)")
            return
        }
        if characteristic.isNotifying {
            notifyingCharacteristics.insert(characteristic.uuid)
            appendLog(for: characteristic.uuid, direction: .info, text: "已开启通知 (Notify)")
        } else {
            notifyingCharacteristics.remove(characteristic.uuid)
            appendLog(for: characteristic.uuid, direction: .info, text: "已关闭通知")
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error {
            appendLog(for: characteristic.uuid, direction: .info, text: "写入失败: \(error.localizedDescription)")
        }
    }
}

// MARK: - BLE 名称与数据格式化工具
enum BLEFormatting {
    private static let knownNames: [String: String] = [
        "1800": "Generic Access",
        "1801": "Generic Attribute",
        "180A": "Device Information",
        "180F": "Battery",
        "1805": "Current Time",
        "180D": "Heart Rate",
        "2A00": "Device Name",
        "2A01": "Appearance",
        "2A19": "Battery Level",
        "2A24": "Model Number String",
        "2A25": "Serial Number String",
        "2A26": "Firmware Revision String",
        "2A27": "Hardware Revision String",
        "2A28": "Software Revision String",
        "2A29": "Manufacturer Name String",
        "D0611E78-BBB4-4591-A5F8-487910AE4366": "Continuity",
        "8667556C-9A37-4C91-84ED-54EE27D90049": "Continuity",
        "7905F431-B5CE-4E99-A40F-4B1E122D00D0": "Apple Notification Center",
        "89D3502B-0F36-433A-8EF4-C502AD55F8DC": "Apple Media"
    ]

    static func serviceName(for uuid: CBUUID) -> String {
        let key = uuid.uuidString.uppercased()
        if let mapped = knownNames[key] { return mapped }
        let desc = uuid.description
        if desc.caseInsensitiveCompare(uuid.uuidString) != .orderedSame {
            return desc
        }
        return "Custom Service"
    }

    static func characteristicName(for uuid: CBUUID) -> String {
        let key = uuid.uuidString.uppercased()
        if let mapped = knownNames[key] { return mapped }
        let desc = uuid.description
        if desc.caseInsensitiveCompare(uuid.uuidString) != .orderedSame {
            return desc
        }
        return "Custom Characteristic"
    }

    static func propertiesLabel(for props: CBCharacteristicProperties) -> String {
        var parts: [String] = []
        if props.contains(.read) { parts.append("Read") }
        if props.contains(.write) || props.contains(.writeWithoutResponse) { parts.append("Write") }
        if props.contains(.notify) { parts.append("Notify") }
        if props.contains(.indicate) { parts.append("Indicate") }
        return parts.isEmpty ? "None" : parts.joined(separator: " & ")
    }

    static func hexString(from data: Data) -> String {
        data.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    static func data(fromHex hex: String) -> Data? {
        let cleaned = hex
            .replacingOccurrences(of: "0x", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: ",", with: "")
        guard !cleaned.isEmpty, cleaned.count % 2 == 0 else { return nil }
        var data = Data(capacity: cleaned.count / 2)
        var idx = cleaned.startIndex
        while idx < cleaned.endIndex {
            let next = cleaned.index(idx, offsetBy: 2)
            guard let byte = UInt8(cleaned[idx..<next], radix: 16) else { return nil }
            data.append(byte)
            idx = next
        }
        return data
    }

    static func bestDisplayValue(for data: Data, uuid: CBUUID) -> String {
        if data.isEmpty { return "" }
        if uuid.uuidString.uppercased() == "2A19", let level = data.first {
            return "\(level)%"
        }
        if let utf8 = String(data: data, encoding: .utf8) {
            let printable = utf8.unicodeScalars.allSatisfy { scalar in
                (scalar.value >= 0x20 && scalar.value != 0x7F) || scalar == "\n" || scalar == "\t"
            }
            if printable && !utf8.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return utf8
            }
        }
        return "0x" + hexString(from: data)
    }

    /// 根据 RSSI 计算 1~4 格信号强度
    static func signalBars(for rssi: Int) -> Int {
        switch rssi {
        case -55...0: return 4
        case -70 ..< -55: return 3
        case -85 ..< -70: return 2
        case -110 ..< -85: return 1
        default: return 0
        }
    }
}
