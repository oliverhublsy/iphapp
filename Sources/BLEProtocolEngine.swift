import Foundation
import SwiftUI
import UIKit

// MARK: - 1. 发包自动校验码模式（CRC16 / Sum8 / XOR8）

enum BLEChecksumMode: String, Codable, CaseIterable, Identifiable {
    case none
    case crc16ModbusLE
    case crc16ModbusBE
    case crc16CCITT
    case sum8
    case xor8

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .none: return "无校验"
        case .crc16ModbusLE: return "CRC16-Modbus(低前)"
        case .crc16ModbusBE: return "CRC16-Modbus(高前)"
        case .crc16CCITT: return "CRC16-CCITT"
        case .sum8: return "累加和 Sum8"
        case .xor8: return "异或 XOR8"
        }
    }

    var shortBadge: String {
        switch self {
        case .none: return ""
        case .crc16ModbusLE: return "CRC16-LE"
        case .crc16ModbusBE: return "CRC16-BE"
        case .crc16CCITT: return "CCITT"
        case .sum8: return "SUM8"
        case .xor8: return "XOR8"
        }
    }

    /// 计算附加在帧尾的校验字节
    func checksumBytes(for data: Data) -> Data {
        guard !data.isEmpty else { return Data() }
        switch self {
        case .none:
            return Data()
        case .crc16ModbusLE:
            let crc = Self.crc16Modbus(data)
            return Data([UInt8(crc & 0xFF), UInt8((crc >> 8) & 0xFF)])
        case .crc16ModbusBE:
            let crc = Self.crc16Modbus(data)
            return Data([UInt8((crc >> 8) & 0xFF), UInt8(crc & 0xFF)])
        case .crc16CCITT:
            let crc = Self.crc16CCITT(data)
            return Data([UInt8((crc >> 8) & 0xFF), UInt8(crc & 0xFF)])
        case .sum8:
            var sum: UInt32 = 0
            for byte in data {
                sum = (sum + UInt32(byte)) & 0xFF
            }
            return Data([UInt8(sum)])
        case .xor8:
            var acc: UInt8 = 0
            for byte in data {
                acc ^= byte
            }
            return Data([acc])
        }
    }

    /// 返回追加校验尾字节后的完整发送帧
    func apply(to data: Data) -> Data {
        guard self != .none, !data.isEmpty else { return data }
        var result = data
        result.append(checksumBytes(for: data))
        return result
    }

    private static func crc16Modbus(_ data: Data) -> UInt16 {
        var crc: UInt16 = 0xFFFF
        for byte in data {
            crc ^= UInt16(byte)
            for _ in 0..<8 {
                if (crc & 0x0001) != 0 {
                    crc = (crc >> 1) ^ 0xA001
                } else {
                    crc >>= 1
                }
            }
        }
        return crc
    }

    private static func crc16CCITT(_ data: Data) -> UInt16 {
        var crc: UInt16 = 0xFFFF
        for byte in data {
            crc ^= UInt16(byte) << 8
            for _ in 0..<8 {
                if (crc & 0x8000) != 0 {
                    crc = (crc << 1) ^ 0x1021
                } else {
                    crc <<= 1
                }
            }
        }
        return crc
    }
}

// MARK: - 2. 收包协议解码规则模型

enum BLEDecodeValueType: String, Codable, CaseIterable, Identifiable {
    case uint8
    case int8
    case uint16LE
    case uint16BE
    case int16LE
    case int16BE
    case uint32LE
    case float32LE
    case ascii

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .uint8: return "UInt8 (1B)"
        case .int8: return "Int8 (1B)"
        case .uint16LE: return "UInt16 小端 (2B)"
        case .uint16BE: return "UInt16 大端 (2B)"
        case .int16LE: return "Int16 小端 (2B)"
        case .int16BE: return "Int16 大端 (2B)"
        case .uint32LE: return "UInt32 小端 (4B)"
        case .float32LE: return "Float32 小端 (4B)"
        case .ascii: return "ASCII 文本"
        }
    }

    var fixedByteWidth: Int? {
        switch self {
        case .uint8, .int8: return 1
        case .uint16LE, .uint16BE, .int16LE, .int16BE: return 2
        case .uint32LE, .float32LE: return 4
        case .ascii: return nil
        }
    }
}

struct BLEDecodeRule: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var headerHex: String
    var byteOffset: Int
    var byteLength: Int
    var valueType: BLEDecodeValueType
    var scale: Double
    var offset: Double
    var unit: String
    var decimals: Int
    var isEnabled: Bool

    init(
        id: UUID = UUID(),
        name: String,
        headerHex: String = "",
        byteOffset: Int = 0,
        byteLength: Int = 2,
        valueType: BLEDecodeValueType = .uint16LE,
        scale: Double = 1.0,
        offset: Double = 0.0,
        unit: String = "",
        decimals: Int = 2,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.name = name
        self.headerHex = headerHex
        self.byteOffset = byteOffset
        self.byteLength = byteLength
        self.valueType = valueType
        self.scale = scale
        self.offset = offset
        self.unit = unit
        self.decimals = decimals
        self.isEnabled = isEnabled
    }
}

struct BLEDecodedField: Identifiable, Equatable {
    let id: UUID
    let name: String
    let formattedValue: String
    let unit: String
    let rawHex: String
}

enum BLEProtocolDecoder {
    static func decode(data: Data, rules: [BLEDecodeRule]) -> [BLEDecodedField] {
        guard !data.isEmpty else { return [] }
        let bytes = [UInt8](data)
        var results: [BLEDecodedField] = []

        for rule in rules where rule.isEnabled {
            let trimmedHeader = rule.headerHex.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedHeader.isEmpty {
                guard let headerData = BLEFormatting.data(fromHex: trimmedHeader),
                      data.starts(with: headerData) else {
                    continue
                }
            }

            let width = rule.valueType.fixedByteWidth ?? max(1, rule.byteLength)
            guard rule.byteOffset >= 0, rule.byteOffset + width <= bytes.count else {
                continue
            }

            let slice = Array(bytes[rule.byteOffset..<(rule.byteOffset + width)])
            let rawHex = slice.map { String(format: "%02X", $0) }.joined(separator: " ")

            if rule.valueType == .ascii {
                let text = String(bytes: slice, encoding: .utf8)?
                    .trimmingCharacters(in: .controlCharacters.union(.whitespacesAndNewlines)) ?? ""
                results.append(BLEDecodedField(
                    id: rule.id,
                    name: rule.name,
                    formattedValue: text.isEmpty ? rawHex : text,
                    unit: rule.unit,
                    rawHex: rawHex
                ))
                continue
            }

            let numericRaw: Double
            switch rule.valueType {
            case .uint8:
                numericRaw = Double(slice[0])
            case .int8:
                numericRaw = Double(Int8(bitPattern: slice[0]))
            case .uint16LE:
                numericRaw = Double(UInt16(slice[0]) | (UInt16(slice[1]) << 8))
            case .uint16BE:
                numericRaw = Double((UInt16(slice[0]) << 8) | UInt16(slice[1]))
            case .int16LE:
                let u = UInt16(slice[0]) | (UInt16(slice[1]) << 8)
                numericRaw = Double(Int16(bitPattern: u))
            case .int16BE:
                let u = (UInt16(slice[0]) << 8) | UInt16(slice[1])
                numericRaw = Double(Int16(bitPattern: u))
            case .uint32LE:
                let u = UInt32(slice[0])
                    | (UInt32(slice[1]) << 8)
                    | (UInt32(slice[2]) << 16)
                    | (UInt32(slice[3]) << 24)
                numericRaw = Double(u)
            case .float32LE:
                let bits = UInt32(slice[0])
                    | (UInt32(slice[1]) << 8)
                    | (UInt32(slice[2]) << 16)
                    | (UInt32(slice[3]) << 24)
                let f = Float32(bitPattern: bits)
                guard f.isFinite else { continue }
                numericRaw = Double(f)
            case .ascii:
                continue
            }

            let computed = numericRaw * rule.scale + rule.offset
            let clampedDecimals = max(0, min(4, rule.decimals))
            let formatted = String(format: "%.\(clampedDecimals)f", computed)
            results.append(BLEDecodedField(
                id: rule.id,
                name: rule.name,
                formattedValue: formatted,
                unit: rule.unit,
                rawHex: rawHex
            ))
        }

        return results
    }
}

// MARK: - 3. 协议解码规则管理弹窗

struct BLEDecodeRulesSheet: View {
    @ObservedObject var manager: BluetoothManager
    @Environment(\.dismiss) private var dismiss

    @State private var showAddRule = false
    @State private var editingRule: BLEDecodeRule? = nil

    var body: some View {
        NavigationStack {
            ZStack {
                BLEPalette.background.ignoresSafeArea()

                if manager.decodeRules.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "waveform.path.ecg.rectangle")
                            .font(.system(size: 36))
                            .foregroundStyle(BLEPalette.labelGray)
                        Text("暂无收包协议解码规则")
                            .font(.headline)
                            .foregroundStyle(.white)
                        Text("配置字节偏移、数据类型与缩放系数后，收到 Notify/Read 数据会自动解码显示为直观仪表盘。")
                            .font(.footnote)
                            .foregroundStyle(BLEPalette.labelGray)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 28)

                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            manager.addSampleDecodeRules()
                        } label: {
                            Text("一键加载示例模板（电压 / 温度）")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                                .background(BLEPalette.accentBlue)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 4)
                    }
                } else {
                    ScrollView {
                        VStack(spacing: 10) {
                            ForEach(manager.decodeRules) { rule in
                                ruleRow(rule)
                            }
                        }
                        .padding(14)
                    }
                }
            }
            .navigationTitle("收包协议解码模板")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showAddRule = true
                    } label: {
                        Image(systemName: "plus")
                            .fontWeight(.semibold)
                    }
                }
            }
            .sheet(isPresented: $showAddRule) {
                BLEDecodeRuleEditorSheet(existing: nil) { newRule in
                    manager.addDecodeRule(newRule)
                }
            }
            .sheet(item: $editingRule) { rule in
                BLEDecodeRuleEditorSheet(existing: rule) { updated in
                    manager.updateDecodeRule(updated)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func ruleRow(_ rule: BLEDecodeRule) -> some View {
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(
                get: { rule.isEnabled },
                set: { _ in manager.toggleDecodeRule(rule.id) }
            ))
            .labelsHidden()
            .tint(BLEPalette.accentBlue)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(rule.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    if !rule.unit.isEmpty {
                        Text(rule.unit)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(BLEPalette.accentBlue)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(BLEPalette.accentBlue.opacity(0.18))
                            .clipShape(Capsule())
                    }
                }
                let headerText = rule.headerHex.isEmpty ? "任意帧头" : "帧头 \(rule.headerHex)"
                Text("\(headerText) · 偏移[\(rule.byteOffset)] · \(rule.valueType.displayName) · ×\(String(format: "%g", rule.scale))")
                    .font(.caption2.monospaced())
                    .foregroundStyle(BLEPalette.labelGray)
                    .lineLimit(2)
            }

            Spacer(minLength: 4)

            Button {
                editingRule = rule
            } label: {
                Image(systemName: "pencil")
                    .font(.caption)
                    .foregroundStyle(BLEPalette.accentBlue)
                    .frame(width: 28, height: 28)
                    .background(BLEPalette.accentBlue.opacity(0.14))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)

            Button {
                manager.deleteDecodeRule(rule.id)
            } label: {
                Image(systemName: "trash")
                    .font(.caption)
                    .foregroundStyle(Color.red.opacity(0.9))
                    .frame(width: 28, height: 28)
                    .background(Color.red.opacity(0.14))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(BLEPalette.sectionCard)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct BLEDecodeRuleEditorSheet: View {
    let existing: BLEDecodeRule?
    let onSave: (BLEDecodeRule) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String = ""
    @State private var headerHex: String = ""
    @State private var byteOffsetText: String = "2"
    @State private var byteLengthText: String = "4"
    @State private var valueType: BLEDecodeValueType = .uint16LE
    @State private var scaleText: String = "0.01"
    @State private var offsetText: String = "0"
    @State private var unit: String = "V"
    @State private var decimals: Int = 2
    @State private var errorText: String? = nil

    var body: some View {
        NavigationStack {
            Form {
                Section("基本字段") {
                    TextField("字段名称（如：电池电压）", text: $name)
                    TextField("可选帧头过滤 HEX（如 AA 55，留空匹配所有）", text: $headerHex)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    TextField("单位（如 V / °C / mA / %）", text: $unit)
                }

                Section("字节解析规则") {
                    Picker("数据类型", selection: $valueType) {
                        ForEach(BLEDecodeValueType.allCases) { t in
                            Text(t.displayName).tag(t)
                        }
                    }

                    HStack {
                        Text("起始字节偏移 (0起)")
                        Spacer()
                        TextField("0", text: $byteOffsetText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 80)
                    }

                    if valueType == .ascii {
                        HStack {
                            Text("ASCII 字节长度")
                            Spacer()
                            TextField("4", text: $byteLengthText)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 80)
                        }
                    } else {
                        HStack {
                            Text("缩放系数 (×)")
                            Spacer()
                            TextField("0.01", text: $scaleText)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 90)
                        }
                        HStack {
                            Text("偏移量 (+)")
                            Spacer()
                            TextField("0", text: $offsetText)
                                .keyboardType(.numbersAndPunctuation)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 90)
                        }
                        Stepper("保留小数：\(decimals) 位", value: $decimals, in: 0...4)
                    }
                }

                if let errorText {
                    Section {
                        Text(errorText)
                            .foregroundStyle(.red)
                            .font(.caption)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(BLEPalette.background)
            .navigationTitle(existing == nil ? "新增解码规则" : "编辑解码规则")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") { save() }
                        .fontWeight(.semibold)
                }
            }
            .onAppear {
                if let r = existing {
                    name = r.name
                    headerHex = r.headerHex
                    byteOffsetText = "\(r.byteOffset)"
                    byteLengthText = "\(r.byteLength)"
                    valueType = r.valueType
                    scaleText = String(format: "%g", r.scale)
                    offsetText = String(format: "%g", r.offset)
                    unit = r.unit
                    decimals = r.decimals
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func save() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            errorText = "请填写字段名称"
            return
        }
        let trimmedHeader = headerHex.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedHeader.isEmpty && BLEFormatting.data(fromHex: trimmedHeader) == nil {
            errorText = "帧头 HEX 格式无效"
            return
        }
        guard let byteOffset = Int(byteOffsetText), byteOffset >= 0 else {
            errorText = "起始字节偏移需为 >= 0 的整数"
            return
        }
        let byteLen = max(1, Int(byteLengthText) ?? 2)
        let scale = Double(scaleText) ?? 1.0
        let offset = Double(offsetText) ?? 0.0

        let rule = BLEDecodeRule(
            id: existing?.id ?? UUID(),
            name: trimmedName,
            headerHex: trimmedHeader,
            byteOffset: byteOffset,
            byteLength: byteLen,
            valueType: valueType,
            scale: scale,
            offset: offset,
            unit: unit.trimmingCharacters(in: .whitespacesAndNewlines),
            decimals: decimals,
            isEnabled: existing?.isEnabled ?? true
        )
        onSave(rule)
        dismiss()
    }
}
