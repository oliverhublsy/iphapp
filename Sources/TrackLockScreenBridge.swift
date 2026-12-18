import ActivityKit
import Foundation
import UIKit
import UserNotifications

/// 锁屏展示与远程控制桥接：
/// 1) 优先使用 iOS 原生 Live Activity（锁屏常驻实时卡片 + 灵动岛 + 直接点击暂停/继续/停止）
/// 2) 若在 SideStore 中移除了 App Extensions 或系统关闭了实时活动，自动降级为可交互锁屏通知（长按即可后台暂停/继续/停止）
final class TrackLockScreenBridge: NSObject {
    static let shared = TrackLockScreenBridge()

    private enum NotificationID {
        static let status = "xiaoo.track.lockscreen.status"
        static let categoryRecording = "XIAOO_TRACK_RECORDING"
        static let categoryPaused = "XIAOO_TRACK_PAUSED"
        static let actionPause = "XIAOO_TRACK_ACTION_PAUSE"
        static let actionResume = "XIAOO_TRACK_ACTION_RESUME"
        static let actionStop = "XIAOO_TRACK_ACTION_STOP"
    }

    private var currentActivity: Activity<TrackActivityAttributes>?
    private var lastLiveActivityPushDate: Date = .distantPast
    private var lastFallbackNotificationDate: Date = .distantPast
    private var hasPostedFallbackNotification: Bool = false
    private var hasConfiguredNotifications: Bool = false

    var onPauseRequested: (() -> Void)?
    var onResumeRequested: (() -> Void)?
    var onStopRequested: (() -> Void)?
    var onLiveActivityStateChanged: ((Bool) -> Void)?

    private override init() {
        super.init()
    }

    /// 在应用启动早期注册通知类别与代理，确保锁屏点击通知按钮可在后台立即生效
    func configure() {
        guard !hasConfiguredNotifications else { return }
        hasConfiguredNotifications = true

        let center = UNUserNotificationCenter.current()
        center.delegate = self

        let pauseAction = UNNotificationAction(
            identifier: NotificationID.actionPause,
            title: "暂停记录",
            options: []
        )
        let resumeAction = UNNotificationAction(
            identifier: NotificationID.actionResume,
            title: "继续记录",
            options: []
        )
        let stopAction = UNNotificationAction(
            identifier: NotificationID.actionStop,
            title: "停止记录",
            options: [.destructive]
        )

        let recordingCategory = UNNotificationCategory(
            identifier: NotificationID.categoryRecording,
            actions: [pauseAction, stopAction],
            intentIdentifiers: [],
            options: []
        )
        let pausedCategory = UNNotificationCategory(
            identifier: NotificationID.categoryPaused,
            actions: [resumeAction, stopAction],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([recordingCategory, pausedCategory])

        // 接管上一次未关闭的 Live Activity（例如系统重启或从后台恢复）
        if let existing = Activity<TrackActivityAttributes>.activities.first {
            currentActivity = existing
            notifyLiveActivityActive(true)
        }
    }

    /// 请求通知权限（仅在 Live Activity 不可用或需要锁屏备用卡片时调用）
    func requestNotificationPermissionIfNeeded() {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            if settings.authorizationStatus == .notDetermined {
                center.requestAuthorization(options: [.alert, .badge]) { _, _ in }
            }
        }
    }

    /// 同步锁屏展示状态（记录中 / 已暂停）
    func syncActiveState(_ state: TrackActivityAttributes.ContentState, force: Bool) {
        configure()

        let now = Date()
        let authInfo = ActivityAuthorizationInfo()

        // 1. 优先尝试原生 Live Activity（锁屏卡片 + 灵动岛）
        if authInfo.areActivitiesEnabled {
            if let existing = currentActivity ?? Activity<TrackActivityAttributes>.activities.first {
                currentActivity = existing
                notifyLiveActivityActive(true)
                clearFallbackNotification()

                if force || now.timeIntervalSince(lastLiveActivityPushDate) >= 4.0 {
                    lastLiveActivityPushDate = now
                    let content = ActivityContent(state: state, staleDate: nil)
                    Task {
                        await existing.update(content)
                    }
                }
                return
            }

            // Activity.request 仅允许在 App 处于前台激活时创建；若当前在前台则立即创建
            if UIApplication.shared.applicationState != .background {
                let attributes = TrackActivityAttributes(sessionTitle: "XiaoO 足迹")
                let content = ActivityContent(state: state, staleDate: nil)
                do {
                    let activity = try Activity<TrackActivityAttributes>.request(
                        attributes: attributes,
                        content: content,
                        pushType: nil
                    )
                    currentActivity = activity
                    lastLiveActivityPushDate = now
                    notifyLiveActivityActive(true)
                    clearFallbackNotification()
                    return
                } catch {
                    // 例如在 SideStore 安装时移除了 App Extension，会在这里捕获并自动降级为可交互锁屏通知
                    notifyLiveActivityActive(false)
                }
            }
        } else {
            notifyLiveActivityActive(false)
        }

        // 2. 自动降级方案：可交互锁屏通知（100% 兼容免费 Apple ID / 无扩展安装）
        postOrUpdateFallbackNotification(state: state, force: force)
    }

    /// 停止轨迹记录时彻底关闭所有锁屏卡片与备用通知
    func endAll(finalState: TrackActivityAttributes.ContentState) {
        configure()
        clearFallbackNotification()

        let activities = Activity<TrackActivityAttributes>.activities
        currentActivity = nil
        notifyLiveActivityActive(false)

        guard !activities.isEmpty else { return }
        let finalContent = ActivityContent(state: finalState, staleDate: nil)
        Task {
            for activity in activities {
                await activity.end(finalContent, dismissalPolicy: .immediate)
            }
        }
    }

    private func postOrUpdateFallbackNotification(state: TrackActivityAttributes.ContentState, force: Bool) {
        let now = Date()
        if !force && now.timeIntervalSince(lastFallbackNotificationDate) < 15.0 {
            return
        }
        lastFallbackNotificationDate = now

        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { [weak self] settings in
            guard let self else { return }
            if settings.authorizationStatus == .notDetermined {
                center.requestAuthorization(options: [.alert, .badge]) { granted, _ in
                    if granted {
                        DispatchQueue.main.async {
                            self.deliverFallbackNotification(state: state)
                        }
                    }
                }
            } else if settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional {
                DispatchQueue.main.async {
                    self.deliverFallbackNotification(state: state)
                }
            }
        }
    }

    private func deliverFallbackNotification(state: TrackActivityAttributes.ContentState) {
        let content = UNMutableNotificationContent()
        content.title = state.isPaused ? "XiaoO 轨迹已暂停" : "XiaoO 轨迹记录中"

        let elapsedSec: Int
        if state.isPaused {
            elapsedSec = state.pausedElapsedSeconds
        } else {
            elapsedSec = max(0, Int(Date().timeIntervalSince(state.timerStartDate)))
        }
        let distText = TrackMetricsFormatter.formatDistance(state.distanceMeters)
        let durText = TrackMetricsFormatter.formatDuration(elapsedSec)
        let totalText = TrackMetricsFormatter.formatDistance(state.totalDistanceMeters)

        content.body = "本次 \(distText) · 用时 \(durText) · \(state.pointCount) 点（累计 \(totalText)）· 长按可暂停/继续/停止"
        content.sound = nil
        content.categoryIdentifier = state.isPaused ? NotificationID.categoryPaused : NotificationID.categoryRecording
        content.interruptionLevel = hasPostedFallbackNotification ? .passive : .active
        hasPostedFallbackNotification = true

        let request = UNNotificationRequest(
            identifier: NotificationID.status,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }

    private func clearFallbackNotification() {
        hasPostedFallbackNotification = false
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [NotificationID.status])
        center.removeDeliveredNotifications(withIdentifiers: [NotificationID.status])
    }

    private func notifyLiveActivityActive(_ active: Bool) {
        DispatchQueue.main.async { [weak self] in
            self?.onLiveActivityStateChanged?(active)
        }
    }
}

// MARK: - UNUserNotificationCenterDelegate
extension TrackLockScreenBridge: UNUserNotificationCenterDelegate {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        // 前台不弹出横幅打扰用户，保留在通知中心 / 锁屏列表
        if notification.request.identifier == NotificationID.status {
            completionHandler([.list])
        } else {
            completionHandler([.banner, .list])
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        switch response.actionIdentifier {
        case NotificationID.actionPause:
            DispatchQueue.main.async { [weak self] in
                self?.onPauseRequested?()
            }
        case NotificationID.actionResume:
            DispatchQueue.main.async { [weak self] in
                self?.onResumeRequested?()
            }
        case NotificationID.actionStop:
            DispatchQueue.main.async { [weak self] in
                self?.onStopRequested?()
            }
        default:
            break
        }
        completionHandler()
    }
}
