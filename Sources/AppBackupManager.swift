import Foundation
import SwiftUI
import UIKit

/// XiaoO 全量配置与数据备份结构（跨更新 / 重装 / 换机一键导出导入）
struct XiaoOBackupPayload: Codable {
    let schemaVersion: Int
    let exportedAt: Date

    // 蓝牙常用数据包、定时发送配置与协议解码模板
    let savedPackets: [SavedBLEPacket]
    let scheduledPacketIDs: [UUID]
    let scheduledIntervalMs: Int
    let scheduledLoopEnabled: Bool
    let decodeRules: [BLEDecodeRule]?

    // 足迹历史轨迹与地图样式偏好
    let trackSessions: [TrackSession]
    let heatmapThemeRaw: String
    let mapBackdropStyleRaw: String

    // 首页倒计时与牧场树木/草丛布局
    let sevenDayOriginTimestamp: Double
    let pasture: PastureSnapshot?

    // 高项离线刷题进度、错题本、收藏与草稿（可选，兼容旧备份）
    let quizProgress: QuizProgressSnapshot?
}

enum AppBackupError: LocalizedError {
    case unreadableFile
    case invalidFormat

    var errorDescription: String? {
        switch self {
        case .unreadableFile:
            return "无法读取所选备份文件，请确认文件存在且已下载到本地。"
        case .invalidFormat:
            return "备份文件格式无效，请选择由 XiaoO 导出的 JSON 备份文件。"
        }
    }
}

enum AppBackupManager {
    /// 生成包含全部配置、蓝牙数据包、足迹轨迹与牧场布局的 JSON 备份文件
    @MainActor
    static func createBackupFileURL(
        bluetooth: BluetoothManager,
        track: TrackManager
    ) throws -> URL {
        let origin = UserDefaults.standard.double(forKey: "seven_day_origin_timestamp")
        let payload = XiaoOBackupPayload(
            schemaVersion: 1,
            exportedAt: Date(),
            savedPackets: bluetooth.savedPackets,
            scheduledPacketIDs: bluetooth.scheduledPacketIDs,
            scheduledIntervalMs: bluetooth.scheduledIntervalMs,
            scheduledLoopEnabled: bluetooth.scheduledLoopEnabled,
            decodeRules: bluetooth.decodeRules,
            trackSessions: track.sessions,
            heatmapThemeRaw: track.theme.rawValue,
            mapBackdropStyleRaw: track.mapStyleRawValue,
            sevenDayOriginTimestamp: origin,
            pasture: PastureStorage.load(),
            quizProgress: QuizProgressStorage.load()
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(payload)

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let fileName = "XiaoO_Backup_\(formatter.string(from: Date())).json"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        try data.write(to: url, options: .atomic)
        return url
    }

    /// 从 JSON 文件恢复轨迹或全部配置与数据（支持合并或覆盖）
    @MainActor
    static func importBackup(
        from url: URL,
        bluetooth: BluetoothManager,
        track: TrackManager,
        merge: Bool
    ) throws -> String {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing { url.stopAccessingSecurityScopedResource() }
        }
        guard let data = try? Data(contentsOf: url) else {
            throw AppBackupError.unreadableFile
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let backup = try? decoder.decode(TrackBackup.self, from: data) {
            track.applyBackup(sessions: backup.trackSessions, theme: nil, mapStyle: nil, merge: merge)
            let points = backup.trackSessions.reduce(0) { $0 + $1.points.count }
            return "已恢复 \(backup.trackSessions.count) 段轨迹（\(points) 点）"
        }

        guard let payload = try? decoder.decode(XiaoOBackupPayload.self, from: data) else {
            throw AppBackupError.invalidFormat
        }

        // 1. 恢复蓝牙常用数据包、定时参数与协议解码模板
        bluetooth.applyBackup(
            savedPackets: payload.savedPackets,
            scheduledPacketIDs: payload.scheduledPacketIDs,
            scheduledIntervalMs: payload.scheduledIntervalMs,
            scheduledLoopEnabled: payload.scheduledLoopEnabled,
            decodeRules: payload.decodeRules,
            merge: merge
        )

        // 2. 恢复足迹轨迹与地图风格
        track.applyBackup(
            sessions: payload.trackSessions,
            theme: HeatmapTheme.fromStoredValue(payload.heatmapThemeRaw),
            mapStyle: MapBackdropStyle(rawValue: payload.mapBackdropStyleRaw),
            merge: merge
        )

        // 3. 恢复 7 天倒计时起点
        if payload.sevenDayOriginTimestamp > 0 {
            UserDefaults.standard.set(payload.sevenDayOriginTimestamp, forKey: "seven_day_origin_timestamp")
        }

        // 4. 恢复牧场树木与草丛布局并通知舞台实时刷新
        if let pasture = payload.pasture {
            PastureStorage.save(pasture)
            NotificationCenter.default.post(name: .xiaooDidRestoreBackup, object: nil)
        }

        // 5. 恢复高项离线刷题进度与草稿
        var quizSummary = ""
        if let incomingQuiz = payload.quizProgress {
            let finalQuiz = merge
                ? QuizProgressStorage.merge(incoming: incomingQuiz, into: QuizProgressStorage.load())
                : incomingQuiz
            QuizProgressStorage.save(finalQuiz)
            NotificationCenter.default.post(name: .xiaooDidRestoreQuizBackup, object: nil)
            quizSummary = "、\(finalQuiz.done.count) 道刷题记录"
        }

        let totalPoints = payload.trackSessions.reduce(0) { $0 + $1.points.count }
        let modeText = merge ? "合并导入" : "覆盖恢复"
        return "\(modeText)成功：\(payload.savedPackets.count) 个蓝牙数据包、\(payload.trackSessions.count) 段轨迹（\(totalPoints) 点）\(quizSummary)及牧场配置"
    }
}

/// 系统分享面板桥接（用于将备份 JSON 保存到「文件」App、iCloud 或隔空投送）
struct BackupShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
