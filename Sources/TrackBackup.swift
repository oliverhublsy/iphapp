import Foundation

/// 单个轨迹点（标准 WGS-84 坐标）
struct TrackPoint: Codable, Equatable {
    let lat: Double
    let lon: Double
    let timestamp: TimeInterval
}

/// 单条轨迹段（例如一次通勤/步行，或导入的一段 GPX）
struct TrackSession: Identifiable, Codable, Equatable {
    let id: UUID
    var startedAt: Date
    var points: [TrackPoint]

    init(id: UUID = UUID(), startedAt: Date = Date(), points: [TrackPoint] = []) {
        self.id = id
        self.startedAt = startedAt
        self.points = points
    }

    static func merging(_ incoming: [TrackSession], into current: [TrackSession]) -> [TrackSession] {
        var result = current
        var indices: [UUID: Int] = [:]
        for index in current.indices { indices[current[index].id] = index }
        for session in incoming {
            if let index = indices[session.id] {
                // 录制中做过手动备份时，同一段可能只有前半程。仅补全，不缩短或替换分叉轨迹。
                let points = result[index].points
                if session.points.count > points.count && session.points.starts(with: points) {
                    result[index] = session
                }
            } else {
                indices[session.id] = result.count
                result.append(session)
            }
        }
        return result
    }
}

/// 每次停止时的完整轨迹快照，单独恢复时不改动蓝牙、牧场和地图设置。
struct TrackBackup: Codable {
    enum Format: String, Codable { case tracksV1 }
    static let filePrefix = "XiaoO_Tracks_"

    let format: Format
    let exportedAt: Date
    let trackSessions: [TrackSession]

    init(sessions: [TrackSession], exportedAt: Date = Date()) {
        self.format = .tracksV1
        self.exportedAt = exportedAt
        self.trackSessions = sessions
    }
}

/// 按 NAS 地址隔离待上传文件，重试沿用原文件名，避免响应丢失后重复创建备份。
struct PendingTrackBackups {
    private let directory: URL

    init(server: String, root: URL) {
        let key = server.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        directory = root.appendingPathComponent("PendingTrackBackups", isDirectory: true)
            .appendingPathComponent(key, isDirectory: true)
    }

    func save(_ backup: TrackBackup) throws {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd_HHmmss_SSS"
        let name = TrackBackup.filePrefix + formatter.string(from: backup.exportedAt) + ".json"
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(backup)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: directory.appendingPathComponent(name), options: .atomic)
    }

    @MainActor
    func uploadPending(using upload: (URL) async throws -> Void) async throws {
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix(TrackBackup.filePrefix) && $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        for file in files {
            try await upload(file)
            try FileManager.default.removeItem(at: file)
        }
    }
}
