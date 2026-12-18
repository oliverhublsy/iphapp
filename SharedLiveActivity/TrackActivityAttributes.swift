import ActivityKit
import Foundation

/// 锁屏实时活动（Live Activity）与灵动岛共享状态模型
/// 注：同时编译进主 App 与 TrackLiveActivityExtension，无需 App Groups 即可由主 App 直接推送刷新
public struct TrackActivityAttributes: ActivityAttributes, Sendable {
    public struct ContentState: Codable, Hashable, Sendable {
        /// 是否处于暂停状态
        public var isPaused: Bool
        /// 本次轨迹记录已行进距离（米）
        public var distanceMeters: Double
        /// 本次轨迹记录有效采集点数
        public var pointCount: Int
        /// 历史累计总距离（米）
        public var totalDistanceMeters: Double
        /// 记录中用于系统原生锁屏实时秒表计时的等效起点（零后台唤醒耗电）
        public var timerStartDate: Date
        /// 暂停状态下冻结展示的已记录秒数
        public var pausedElapsedSeconds: Int
        /// 当前是否已获得「始终允许」定位权限
        public var isAlwaysAuthorized: Bool

        public init(
            isPaused: Bool,
            distanceMeters: Double,
            pointCount: Int,
            totalDistanceMeters: Double,
            timerStartDate: Date,
            pausedElapsedSeconds: Int,
            isAlwaysAuthorized: Bool
        ) {
            self.isPaused = isPaused
            self.distanceMeters = distanceMeters
            self.pointCount = pointCount
            self.totalDistanceMeters = totalDistanceMeters
            self.timerStartDate = timerStartDate
            self.pausedElapsedSeconds = pausedElapsedSeconds
            self.isAlwaysAuthorized = isAlwaysAuthorized
        }
    }

    public var sessionTitle: String

    public init(sessionTitle: String = "XiaoO 足迹") {
        self.sessionTitle = sessionTitle
    }
}

/// 轨迹距离与时长格式化工具（主 App 与锁屏实时活动共享）
public enum TrackMetricsFormatter {
    public static func formatDistance(_ meters: Double) -> String {
        let clamped = max(0, meters)
        if clamped < 1000 {
            return "\(Int(clamped.rounded())) m"
        }
        return String(format: "%.2f km", clamped / 1000.0)
    }

    public static func formatCompactDistance(_ meters: Double) -> String {
        let clamped = max(0, meters)
        if clamped < 1000 {
            return "\(Int(clamped.rounded()))m"
        }
        return String(format: "%.1fkm", clamped / 1000.0)
    }

    public static func formatDuration(_ seconds: Int) -> String {
        let total = max(0, seconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }
}
