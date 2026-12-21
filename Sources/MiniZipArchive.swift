import Compression
import Foundation

enum MiniZipError: LocalizedError {
    case invalidArchive
    case unsupportedCompression(UInt16)
    case corruptedEntry(String)
    case decompressionFailed(String)
    case entryTooLarge

    var errorDescription: String? {
        switch self {
        case .invalidArchive:
            return "压缩包格式无效或已损坏"
        case .unsupportedCompression(let method):
            return "不支持的 ZIP 压缩算法 (\(method))"
        case .corruptedEntry(let name):
            return "压缩包条目已损坏：\(name)"
        case .decompressionFailed(let name):
            return "解压失败：\(name)"
        case .entryTooLarge:
            return "文件内容过大，无法打包"
        }
    }
}

/// 纯 Swift + Apple Compression 轻量 ZIP 读写器（支持 .docx / .xlsx 无损解包与回写，零第三方依赖）
struct MiniZipArchive {
    struct Entry {
        var name: String
        var data: Data
        var preferredCompressionMethod: UInt16 = 8
    }

    private(set) var entries: [Entry] = []

    init(entries: [Entry] = []) {
        self.entries = entries
    }

    init(data: Data) throws {
        let bytes = [UInt8](data)
        guard bytes.count >= 22 else {
            throw MiniZipError.invalidArchive
        }

        // 从末尾向前查找 End of Central Directory (0x06054b50)
        let minSearch = max(0, bytes.count - 65_557)
        var eocdOffset: Int?
        var idx = bytes.count - 22
        while idx >= minSearch {
            if Self.readUInt32LE(bytes, at: idx) == 0x0605_4b50 {
                eocdOffset = idx
                break
            }
            if idx == 0 { break }
            idx -= 1
        }
        guard let eocd = eocdOffset else {
            throw MiniZipError.invalidArchive
        }

        let totalEntries = Int(Self.readUInt16LE(bytes, at: eocd + 10))
        let cdOffset = Int(Self.readUInt32LE(bytes, at: eocd + 16))
        guard cdOffset >= 0, cdOffset <= bytes.count else {
            throw MiniZipError.invalidArchive
        }

        var parsed: [Entry] = []
        parsed.reserveCapacity(totalEntries)
        var cursor = cdOffset

        for _ in 0..<totalEntries {
            guard cursor + 46 <= bytes.count else {
                throw MiniZipError.invalidArchive
            }
            let sig = Self.readUInt32LE(bytes, at: cursor)
            guard sig == 0x0201_4b50 else {
                throw MiniZipError.invalidArchive
            }

            let method = Self.readUInt16LE(bytes, at: cursor + 10)
            let compressedSize = Int(Self.readUInt32LE(bytes, at: cursor + 20))
            let uncompressedSize = Int(Self.readUInt32LE(bytes, at: cursor + 24))
            let nameLen = Int(Self.readUInt16LE(bytes, at: cursor + 28))
            let extraLen = Int(Self.readUInt16LE(bytes, at: cursor + 30))
            let commentLen = Int(Self.readUInt16LE(bytes, at: cursor + 32))
            let localOffset = Int(Self.readUInt32LE(bytes, at: cursor + 42))

            let nameStart = cursor + 46
            let nameEnd = nameStart + nameLen
            guard nameEnd <= bytes.count else {
                throw MiniZipError.invalidArchive
            }
            let entryName = String(decoding: bytes[nameStart..<nameEnd], as: UTF8.self)
            cursor = nameEnd + extraLen + commentLen

            // 从本地文件头定位数据起始偏移（同时兼容 data descriptor 情况）
            guard localOffset >= 0, localOffset + 30 <= bytes.count,
                  Self.readUInt32LE(bytes, at: localOffset) == 0x0403_4b50 else {
                throw MiniZipError.corruptedEntry(entryName)
            }
            let localNameLen = Int(Self.readUInt16LE(bytes, at: localOffset + 26))
            let localExtraLen = Int(Self.readUInt16LE(bytes, at: localOffset + 28))
            let dataStart = localOffset + 30 + localNameLen + localExtraLen
            let dataEnd = dataStart + compressedSize
            guard dataEnd <= bytes.count else {
                throw MiniZipError.corruptedEntry(entryName)
            }

            let rawPayload = Array(bytes[dataStart..<dataEnd])
            let payload: Data
            if method == 0 {
                payload = Data(rawPayload)
            } else if method == 8 {
                if uncompressedSize == 0 && rawPayload.isEmpty {
                    payload = Data()
                } else {
                    payload = try Self.inflateRawDeflate(
                        rawPayload,
                        expectedSize: uncompressedSize,
                        entryName: entryName
                    )
                }
            } else {
                throw MiniZipError.unsupportedCompression(method)
            }

            parsed.append(
                Entry(
                    name: entryName,
                    data: payload,
                    preferredCompressionMethod: method == 0 ? 0 : 8
                )
            )
        }

        self.entries = parsed
    }

    func data(for path: String) -> Data? {
        let normalized = Self.normalizePath(path)
        if let exact = entries.first(where: { Self.normalizePath($0.name) == normalized }) {
            return exact.data
        }
        let lower = normalized.lowercased()
        return entries.first(where: { Self.normalizePath($0.name).lowercased() == lower })?.data
    }

    func contains(path: String) -> Bool {
        data(for: path) != nil
    }

    mutating func setData(_ data: Data, for path: String, compressionMethod: UInt16 = 8) {
        let normalized = Self.normalizePath(path)
        if let idx = entries.firstIndex(where: { Self.normalizePath($0.name) == normalized }) {
            entries[idx].data = data
            return
        }
        let lower = normalized.lowercased()
        if let idx = entries.firstIndex(where: { Self.normalizePath($0.name).lowercased() == lower }) {
            entries[idx].data = data
            return
        }
        entries.append(
            Entry(
                name: normalized,
                data: data,
                preferredCompressionMethod: compressionMethod
            )
        )
    }

    mutating func removeEntry(named path: String) {
        let normalized = Self.normalizePath(path).lowercased()
        entries.removeAll { Self.normalizePath($0.name).lowercased() == normalized }
    }

    func encode() throws -> Data {
        var output = Data()
        var centralDir = Data()

        for entry in entries {
            guard entry.data.count <= Int(UInt32.max) else {
                throw MiniZipError.entryTooLarge
            }
            let nameBytes = [UInt8](entry.name.utf8)
            let rawBytes = [UInt8](entry.data)
            let crc = Self.crc32(rawBytes)

            var method: UInt16 = 0
            var compressedBytes: [UInt8] = rawBytes

            if entry.preferredCompressionMethod == 8 && !rawBytes.isEmpty {
                if let deflated = Self.deflateRaw(rawBytes), deflated.count < rawBytes.count {
                    method = 8
                    compressedBytes = deflated
                }
            }

            let localOffset = UInt32(output.count)

            // Local File Header (30 bytes + name)
            Self.appendUInt32LE(&output, 0x0403_4b50)
            Self.appendUInt16LE(&output, 20)                  // version needed
            Self.appendUInt16LE(&output, 0x0800)              // UTF-8 filename flag
            Self.appendUInt16LE(&output, method)              // compression method
            Self.appendUInt16LE(&output, 0)                   // mod time
            Self.appendUInt16LE(&output, 0x5421)              // mod date (2022-01-01)
            Self.appendUInt32LE(&output, crc)
            Self.appendUInt32LE(&output, UInt32(compressedBytes.count))
            Self.appendUInt32LE(&output, UInt32(rawBytes.count))
            Self.appendUInt16LE(&output, UInt16(nameBytes.count))
            Self.appendUInt16LE(&output, 0)                   // extra length
            output.append(contentsOf: nameBytes)
            output.append(contentsOf: compressedBytes)

            // Central Directory File Header (46 bytes + name)
            Self.appendUInt32LE(&centralDir, 0x0201_4b50)
            Self.appendUInt16LE(&centralDir, 20)              // version made by
            Self.appendUInt16LE(&centralDir, 20)              // version needed
            Self.appendUInt16LE(&centralDir, 0x0800)          // UTF-8 filename flag
            Self.appendUInt16LE(&centralDir, method)
            Self.appendUInt16LE(&centralDir, 0)               // mod time
            Self.appendUInt16LE(&centralDir, 0x5421)          // mod date
            Self.appendUInt32LE(&centralDir, crc)
            Self.appendUInt32LE(&centralDir, UInt32(compressedBytes.count))
            Self.appendUInt32LE(&centralDir, UInt32(rawBytes.count))
            Self.appendUInt16LE(&centralDir, UInt16(nameBytes.count))
            Self.appendUInt16LE(&centralDir, 0)               // extra len
            Self.appendUInt16LE(&centralDir, 0)               // comment len
            Self.appendUInt16LE(&centralDir, 0)               // disk number start
            Self.appendUInt16LE(&centralDir, 0)               // internal attrs
            Self.appendUInt32LE(&centralDir, 0)               // external attrs
            Self.appendUInt32LE(&centralDir, localOffset)
            centralDir.append(contentsOf: nameBytes)
        }

        let cdOffset = UInt32(output.count)
        let cdSize = UInt32(centralDir.count)
        output.append(centralDir)

        // End of Central Directory Record (22 bytes)
        Self.appendUInt32LE(&output, 0x0605_4b50)
        Self.appendUInt16LE(&output, 0)                       // disk number
        Self.appendUInt16LE(&output, 0)                       // disk with CD
        Self.appendUInt16LE(&output, UInt16(entries.count))   // entries on disk
        Self.appendUInt16LE(&output, UInt16(entries.count))   // total entries
        Self.appendUInt32LE(&output, cdSize)
        Self.appendUInt32LE(&output, cdOffset)
        Self.appendUInt16LE(&output, 0)                       // comment length

        return output
    }

    private static func normalizePath(_ path: String) -> String {
        var s = path.replacingOccurrences(of: "\\", with: "/")
        while s.hasPrefix("/") {
            s.removeFirst()
        }
        return s
    }

    private static func inflateRawDeflate(
        _ compressed: [UInt8],
        expectedSize: Int,
        entryName: String
    ) throws -> Data {
        var bufferSize = max(expectedSize + 64, max(compressed.count * 4, 4096))
        let maxBufferSize = 128 * 1024 * 1024

        while bufferSize <= maxBufferSize {
            var dst = [UInt8](repeating: 0, count: bufferSize)
            let decodedCount = compressed.withUnsafeBufferPointer { srcPtr in
                dst.withUnsafeMutableBufferPointer { dstPtr -> Int in
                    guard let srcBase = srcPtr.baseAddress, let dstBase = dstPtr.baseAddress else {
                        return 0
                    }
                    return compression_decode_buffer(
                        dstBase,
                        dstPtr.count,
                        srcBase,
                        srcPtr.count,
                        nil,
                        COMPRESSION_ZLIB
                    )
                }
            }
            if decodedCount > 0 {
                if decodedCount < bufferSize || expectedSize == 0 || decodedCount == expectedSize {
                    return Data(dst[0..<decodedCount])
                }
            }
            if decodedCount == 0 && expectedSize > 0 && bufferSize > expectedSize * 2 && bufferSize > 1_048_576 {
                break
            }
            bufferSize *= 2
        }

        throw MiniZipError.decompressionFailed(entryName)
    }

    private static func deflateRaw(_ raw: [UInt8]) -> [UInt8]? {
        let capacity = raw.count + 512
        var dst = [UInt8](repeating: 0, count: capacity)
        let encodedCount = raw.withUnsafeBufferPointer { srcPtr in
            dst.withUnsafeMutableBufferPointer { dstPtr -> Int in
                guard let srcBase = srcPtr.baseAddress, let dstBase = dstPtr.baseAddress else {
                    return 0
                }
                return compression_encode_buffer(
                    dstBase,
                    dstPtr.count,
                    srcBase,
                    srcPtr.count,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
        }
        guard encodedCount > 0 else { return nil }
        return Array(dst[0..<encodedCount])
    }

    // MARK: - Little-endian safe byte helpers (no unaligned pointer loads)
    private static func readUInt16LE(_ bytes: [UInt8], at offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private static func readUInt32LE(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }

    private static func appendUInt16LE(_ data: inout Data, _ value: UInt16) {
        data.append(UInt8(value & 0xff))
        data.append(UInt8((value >> 8) & 0xff))
    }

    private static func appendUInt32LE(_ data: inout Data, _ value: UInt32) {
        data.append(UInt8(value & 0xff))
        data.append(UInt8((value >> 8) & 0xff))
        data.append(UInt8((value >> 16) & 0xff))
        data.append(UInt8((value >> 24) & 0xff))
    }

    // MARK: - IEEE 802.3 CRC-32
    private static let crcTable: [UInt32] = {
        (0..<256).map { i -> UInt32 in
            var c = UInt32(i)
            for _ in 0..<8 {
                if (c & 1) != 0 {
                    c = 0xedb8_8320 ^ (c >> 1)
                } else {
                    c >>= 1
                }
            }
            return c
        }
    }()

    private static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xffff_ffff
        for b in bytes {
            let index = Int((crc ^ UInt32(b)) & 0xff)
            crc = crcTable[index] ^ (crc >> 8)
        }
        return crc ^ 0xffff_ffff
    }
}
