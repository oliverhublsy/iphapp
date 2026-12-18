import ActivityKit
import AppIntents
import Foundation

/// 锁屏 / 灵动岛交互指令：暂停轨迹记录（在主 App 后台进程直接执行，无需解锁或跳转前台）
@available(iOS 17.0, *)
public struct PauseTrackLiveIntent: LiveActivityIntent {
    public static var title: LocalizedStringResource = "暂停轨迹记录"
    public static var description: IntentDescription? = IntentDescription("暂停当前正在进行的 XiaoO 足迹记录")
    public static var openAppWhenRun: Bool = false

    public init() {}

    public func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        await MainActor.run {
            TrackManager.shared.pauseRecording(fromLockScreen: true)
        }
        #endif
        return .result()
    }
}

/// 锁屏 / 灵动岛交互指令：继续轨迹记录（在主 App 后台进程直接执行）
@available(iOS 17.0, *)
public struct ResumeTrackLiveIntent: LiveActivityIntent {
    public static var title: LocalizedStringResource = "继续轨迹记录"
    public static var description: IntentDescription? = IntentDescription("继续当前已暂停的 XiaoO 足迹记录")
    public static var openAppWhenRun: Bool = false

    public init() {}

    public func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        await MainActor.run {
            TrackManager.shared.resumeRecording(fromLockScreen: true)
        }
        #endif
        return .result()
    }
}

/// 锁屏 / 灵动岛交互指令：停止并保存本次轨迹记录（在主 App 后台进程直接执行）
@available(iOS 17.0, *)
public struct StopTrackLiveIntent: LiveActivityIntent {
    public static var title: LocalizedStringResource = "停止轨迹记录"
    public static var description: IntentDescription? = IntentDescription("结束并保存当前的 XiaoO 足迹记录")
    public static var openAppWhenRun: Bool = false

    public init() {}

    public func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        await MainActor.run {
            TrackManager.shared.stopRecording(fromLockScreen: true)
        }
        #endif
        return .result()
    }
}
