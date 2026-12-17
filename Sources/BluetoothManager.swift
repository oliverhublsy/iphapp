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

/// 常用发送数据包模型（持久化保存，支持自动附加 CRC/Checksum）
struct SavedBLEPacket: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var payload: String
    var isHex: Bool
    var checksumMode: BLEChecksumMode

    init(
        id: UUID = UUID(),
        name: String,
        payload: String,
        isHex: Bool,
        checksumMode: BLEChecksumMode = .none
    ) {
        self.id = id
        self.name = name
        self.payload = payload
        self.isHex = isHex
        self.checksumMode = checksumMode
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, payload, isHex, checksumMode
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        payload = try c.decode(String.self, forKey: .payload)
        isHex = try c.decode(Bool.self, forKey: .isHex)
        checksumMode = (try? c.decode(BLEChecksumMode.self, forKey: .checksumMode)) ?? .none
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
    @Published var decodeRules: [BLEDecodeRule] = []
    @Published var scheduledPacketIDs: [UUID] = []
    @Published var isScheduledSending: Bool = false
    @Published var scheduledTargetCharacteristicUUID: CBUUID? = nil
    @Published var scheduledActivePacketID: UUID? = nil
    @Published var scheduledSentCount: Int = 0
    @Published var scheduledCurrentStep: Int = 0
    @Published var scheduledTotalInQueue: Int = 0
    @Published var scheduledStartDate: Date? = nil
    @Published var scheduledStatusText: String = ""
    @Published var lastErrorMessage: String?

    @AppStorage("ble_filter_unnamed") var filterUnnamed: Bool = false
    @AppStorage("ble_auto_chunk_write") var autoChunkWrite: Bool = true
    @AppStorage("ble_scheduled_interval_ms") var scheduledIntervalMs: Int = 1000
    @AppStorage("ble_scheduled_loop") var scheduledLoopEnabled: Bool = true

    private let savedPacketsStorageKey = "ble_saved_packets_v1"
    private let scheduledIDsStorageKey = "ble_scheduled_packet_ids_v1"
    private let decodeRulesStorageKey = "ble_decode_rules_v1"
    private var central: CBCentralManager?
    private var rssiTimer: Timer?

    // 定时按顺序发包内部调度状态
    private var scheduleTimer: Timer?
    private var scheduleStartTimer: Timer?
    private var scheduleCountdownTimer: Timer?
    private var scheduleTargetCharacteristic: CBCharacteristic?
    private var scheduleNextIndex: Int = 0
    private var scheduleActiveIntervalSeconds: TimeInterval = 1.0
    private var scheduleActiveLoop: Bool = true

    override init() {
        super.init()
        loadSavedPackets()
        loadScheduledPacketIDs()
        loadDecodeRules()
    }

    // MARK: - 常用数据包增删与持久化
    func addSavedPacket(name: String, payload: String, isHex: Bool, checksumMode: BLEChecksumMode = .none) {
        let trimmedPayload = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPayload.isEmpty else { return }
        let packet = SavedBLEPacket(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            payload: trimmedPayload,
            isHex: isHex,
            checksumMode: checksumMode
        )
        savedPackets.insert(packet, at: 0)
        persistSavedPackets()
    }

    func updateSavedPacket(id: UUID, name: String, payload: String, isHex: Bool, checksumMode: BLEChecksumMode = .none) {
        let trimmedPayload = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPayload.isEmpty,
              let idx = savedPackets.firstIndex(where: { $0.id == id }) else { return }
        savedPackets[idx].name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        savedPackets[idx].payload = trimmedPayload
        savedPackets[idx].isHex = isHex
        savedPackets[idx].checksumMode = checksumMode
        persistSavedPackets()
    }

    // MARK: - 收包协议解码规则增删与持久化
    func addDecodeRule(_ rule: BLEDecodeRule) {
        decodeRules.append(rule)
        persistDecodeRules()
    }

    func updateDecodeRule(_ rule: BLEDecodeRule) {
        if let idx = decodeRules.firstIndex(where: { $0.id == rule.id }) {
            decodeRules[idx] = rule
            persistDecodeRules()
        }
    }

    func deleteDecodeRule(_ id: UUID) {
        decodeRules.removeAll { $0.id == id }
        persistDecodeRules()
    }

    func toggleDecodeRule(_ id: UUID) {
        if let idx = decodeRules.firstIndex(where: { $0.id == id }) {
            decodeRules[idx].isEnabled.toggle()
            persistDecodeRules()
        }
    }

    func addSampleDecodeRules() {
        let samples: [BLEDecodeRule] = [
            BLEDecodeRule(name: "电池电压", headerHex: "", byteOffset: 0, valueType: .uint16LE, scale: 0.01, offset: 0, unit: "V", decimals: 2),
            BLEDecodeRule(name: "设备温度", headerHex: "", byteOffset: 2, valueType: .int16LE, scale: 0.1, offset: 0, unit: "°C", decimals: 1)
        ]
        decodeRules.append(contentsOf: samples)
        persistDecodeRules()
    }

    func applyBackup(
        savedPackets importedPackets: [SavedBLEPacket],
        scheduledPacketIDs importedScheduledIDs: [UUID],
        scheduledIntervalMs importedIntervalMs: Int?,
        scheduledLoopEnabled importedLoop: Bool?,
        decodeRules importedDecodeRules: [BLEDecodeRule]? = nil,
        merge: Bool
    ) {
        if merge {
            let existingIDs = Set(savedPackets.map(\.id))
            let newPackets = importedPackets.filter { !existingIDs.contains($0.id) }
            savedPackets.append(contentsOf: newPackets)
            for id in importedScheduledIDs where !scheduledPacketIDs.contains(id) {
                if savedPackets.contains(where: { $0.id == id }) {
                    scheduledPacketIDs.append(id)
                }
            }
            if let importedDecodeRules {
                let existingRuleIDs = Set(decodeRules.map(\.id))
                decodeRules.append(contentsOf: importedDecodeRules.filter { !existingRuleIDs.contains($0.id) })
            }
        } else {
            savedPackets = importedPackets
            let validIDs = Set(savedPackets.map(\.id))
            scheduledPacketIDs = importedScheduledIDs.filter { validIDs.contains($0) }
            if let importedDecodeRules {
                decodeRules = importedDecodeRules
            }
        }
        if let importedIntervalMs, importedIntervalMs >= 50 {
            scheduledIntervalMs = importedIntervalMs
        }
        if let importedLoop {
            scheduledLoopEnabled = importedLoop
        }
        persistSavedPackets()
        persistScheduledPacketIDs()
        persistDecodeRules()
    }

    func deleteSavedPacket(_ packet: SavedBLEPacket) {
        savedPackets.removeAll { $0.id == packet.id }
        scheduledPacketIDs.removeAll { $0 == packet.id }
        persistSavedPackets()
        persistScheduledPacketIDs()
        if isScheduledSending && scheduledPacketsQueue.isEmpty {
            stopScheduledSending(reason: "已勾选队列为空，定时发送已停止")
        }
    }

    // MARK: - 定时发送队列勾选与顺序管理
    var scheduledPacketsQueue: [SavedBLEPacket] {
        let map = Dictionary(uniqueKeysWithValues: savedPackets.map { ($0.id, $0) })
        return scheduledPacketIDs.compactMap { map[$0] }
    }

    func isPacketScheduled(_ id: UUID) -> Bool {
        scheduledPacketIDs.contains(id)
    }

    func scheduledOrder(for id: UUID) -> Int? {
        guard let idx = scheduledPacketIDs.firstIndex(of: id) else { return nil }
        return idx + 1
    }

    func toggleScheduledPacket(_ id: UUID) {
        if let idx = scheduledPacketIDs.firstIndex(of: id) {
            scheduledPacketIDs.remove(at: idx)
        } else {
            scheduledPacketIDs.append(id)
        }
        persistScheduledPacketIDs()
        if isScheduledSending && scheduledPacketsQueue.isEmpty {
            stopScheduledSending(reason: "已取消全部勾选，定时发送已停止")
        }
    }

    func selectAllSavedPacketsForSchedule() {
        scheduledPacketIDs = savedPackets.map(\.id)
        persistScheduledPacketIDs()
    }

    func clearScheduledPackets() {
        scheduledPacketIDs.removeAll()
        persistScheduledPacketIDs()
        if isScheduledSending {
            stopScheduledSending(reason: "已清空勾选，定时发送已停止")
        }
    }

    func moveScheduledPacket(_ id: UUID, offset: Int) {
        guard let idx = scheduledPacketIDs.firstIndex(of: id) else { return }
        let target = idx + offset
        guard target >= 0 && target < scheduledPacketIDs.count else { return }
        scheduledPacketIDs.swapAt(idx, target)
        persistScheduledPacketIDs()
    }

    /// 启动定时按顺序发送数据包（返回 nil 表示成功，否则返回错误原因）
    @discardableResult
    func startScheduledSending(
        to characteristic: CBCharacteristic,
        intervalMs: Int,
        loop: Bool,
        startAt: Date? = nil
    ) -> String? {
        guard connectedPeripheral != nil else {
            return "蓝牙设备未连接"
        }

        let queue = scheduledPacketsQueue
        guard !queue.isEmpty else {
            return "请先在常用数据包中勾选要发送的数据包"
        }

        let clampedMs = max(50, min(intervalMs, 3_600_000))
        for packet in queue {
            guard Self.encodePacket(packet) != nil else {
                return "数据包「\(packet.displayTitle)」格式不正确，无法发送"
            }
        }

        stopScheduledSending(reason: nil)

        scheduledIntervalMs = clampedMs
        scheduledLoopEnabled = loop
        scheduleTargetCharacteristic = characteristic
        scheduledTargetCharacteristicUUID = characteristic.uuid
        scheduleActiveIntervalSeconds = Double(clampedMs) / 1000.0
        scheduleActiveLoop = loop
        scheduleNextIndex = 0
        scheduledSentCount = 0
        scheduledCurrentStep = 0
        scheduledTotalInQueue = queue.count
        scheduledActivePacketID = nil
        isScheduledSending = true

        if let startAt, startAt.timeIntervalSinceNow > 0.5 {
            scheduledStartDate = startAt
            updateWaitingStatusText(until: startAt)
            let timeStr = startAt.formatted(date: .omitted, time: .standard)
            appendLog(for: characteristic.uuid, direction: .info, text: "已预约 \(timeStr) 按序定时发送（\(queue.count) 包，间隔 \(Self.formatInterval(ms: clampedMs))）")

            scheduleCountdownTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                guard let self, let target = self.scheduledStartDate else { return }
                self.updateWaitingStatusText(until: target)
            }

            let delay = max(0.1, startAt.timeIntervalSinceNow)
            scheduleStartTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
                self?.beginIntervalDispatchLoop()
            }
        } else {
            scheduledStartDate = nil
            appendLog(for: characteristic.uuid, direction: .info, text: "开始按序定时发送（\(queue.count) 包，间隔 \(Self.formatInterval(ms: clampedMs))，\(loop ? "循环" : "单轮")）")
            beginIntervalDispatchLoop()
        }

        return nil
    }

    func stopScheduledSending(reason: String? = "已停止定时发送") {
        let targetUUID = scheduledTargetCharacteristicUUID
        let wasRunning = isScheduledSending

        scheduleTimer?.invalidate()
        scheduleTimer = nil
        scheduleStartTimer?.invalidate()
        scheduleStartTimer = nil
        scheduleCountdownTimer?.invalidate()
        scheduleCountdownTimer = nil

        scheduleTargetCharacteristic = nil
        scheduledTargetCharacteristicUUID = nil
        scheduledActivePacketID = nil
        scheduledStartDate = nil
        isScheduledSending = false
        scheduledCurrentStep = 0
        scheduledTotalInQueue = 0
        scheduledStatusText = ""

        if wasRunning, let reason, let uuid = targetUUID {
            appendLog(for: uuid, direction: .info, text: reason)
        }
    }

    private func beginIntervalDispatchLoop() {
        scheduleStartTimer?.invalidate()
        scheduleStartTimer = nil
        scheduleCountdownTimer?.invalidate()
        scheduleCountdownTimer = nil
        scheduledStartDate = nil

        guard isScheduledSending else { return }

        // 立即发送第 1 包，之后按设定间隔依次发送下一包
        sendNextScheduledPacket()

        guard isScheduledSending else { return }
        scheduleTimer?.invalidate()
        scheduleTimer = Timer.scheduledTimer(
            withTimeInterval: scheduleActiveIntervalSeconds,
            repeats: true
        ) { [weak self] _ in
            self?.sendNextScheduledPacket()
        }
    }

    private func sendNextScheduledPacket() {
        guard isScheduledSending,
              connectedPeripheral != nil,
              let characteristic = scheduleTargetCharacteristic else {
            stopScheduledSending(reason: "连接已断开，定时发送停止")
            return
        }

        let queue = scheduledPacketsQueue
        guard !queue.isEmpty else {
            stopScheduledSending(reason: "发送队列为空，定时发送停止")
            return
        }

        if scheduleNextIndex >= queue.count {
            if scheduleActiveLoop {
                scheduleNextIndex = 0
            } else {
                let totalSent = scheduledSentCount
                stopScheduledSending(reason: "单轮按序发送完成（共发送 \(totalSent) 包）")
                return
            }
        }

        let packet = queue[scheduleNextIndex]
        if let data = Self.encodePacket(packet) {
            write(data, to: characteristic, isHexDisplay: packet.isHex)
            scheduledSentCount += 1
            scheduledCurrentStep = scheduleNextIndex + 1
            scheduledTotalInQueue = queue.count
            scheduledActivePacketID = packet.id
            scheduledStatusText = "发送中 · 第 \(scheduledCurrentStep)/\(queue.count) 包（\(packet.displayTitle)）· 已发 \(scheduledSentCount) 次"
        } else {
            appendLog(for: characteristic.uuid, direction: .info, text: "跳过无效数据包：\(packet.displayTitle)")
        }

        scheduleNextIndex += 1

        // 单轮模式发完最后一包后立即优雅结束，不空等下一个间隔
        if !scheduleActiveLoop && scheduleNextIndex >= queue.count {
            let totalSent = scheduledSentCount
            scheduleTimer?.invalidate()
            scheduleTimer = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                guard let self, self.isScheduledSending else { return }
                self.stopScheduledSending(reason: "单轮按序发送完成（共发送 \(totalSent) 包）")
            }
        }
    }

    private func updateWaitingStatusText(until target: Date) {
        let remaining = max(0, Int(ceil(target.timeIntervalSinceNow)))
        let h = remaining / 3600
        let m = (remaining % 3600) / 60
        let s = remaining % 60
        let countdown = h > 0
            ? String(format: "%02d:%02d:%02d", h, m, s)
            : String(format: "%02d:%02d", m, s)
        let targetStr = target.formatted(date: .omitted, time: .standard)
        scheduledStatusText = "预约 \(targetStr) 开始（倒计时 \(countdown)）"
    }

    static func encodePacket(_ packet: SavedBLEPacket) -> Data? {
        let baseData: Data?
        if packet.isHex {
            baseData = BLEFormatting.data(fromHex: packet.payload)
        } else {
            let d = packet.payload.data(using: .utf8)
            baseData = (d?.isEmpty == false) ? d : nil
        }
        guard let raw = baseData else { return nil }
        return packet.checksumMode.apply(to: raw)
    }

    static func formatInterval(ms: Int) -> String {
        if ms < 1000 {
            return "\(ms)ms"
        }
        if ms % 1000 == 0 {
            return "\(ms / 1000)秒"
        }
        return String(format: "%.1f秒", Double(ms) / 1000.0)
    }

    private func loadScheduledPacketIDs() {
        guard let data = UserDefaults.standard.data(forKey: scheduledIDsStorageKey),
              let decoded = try? JSONDecoder().decode([UUID].self, from: data) else {
            return
        }
        let validIDs = Set(savedPackets.map(\.id))
        scheduledPacketIDs = decoded.filter { validIDs.contains($0) }
    }

    private func persistScheduledPacketIDs() {
        if let encoded = try? JSONEncoder().encode(scheduledPacketIDs) {
            UserDefaults.standard.set(encoded, forKey: scheduledIDsStorageKey)
        }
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

    private func loadDecodeRules() {
        guard let data = UserDefaults.standard.data(forKey: decodeRulesStorageKey),
              let decoded = try? JSONDecoder().decode([BLEDecodeRule].self, from: data) else {
            return
        }
        decodeRules = decoded
    }

    private func persistDecodeRules() {
        if let encoded = try? JSONEncoder().encode(decodeRules) {
            UserDefaults.standard.set(encoded, forKey: decodeRulesStorageKey)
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
        scheduleTimer?.invalidate()
        scheduleStartTimer?.invalidate()
        scheduleCountdownTimer?.invalidate()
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
        stopScheduledSending(reason: nil)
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
        stopScheduledSending(reason: "设备已断开，定时发送停止")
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
