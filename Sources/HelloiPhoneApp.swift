import SwiftUI

@main
struct HelloiPhoneApp: App {
    init() {
        // 尽早初始化 TrackManager 单例与锁屏交互通知代理，
        // 确保在后台或锁屏被系统唤醒响应按钮时可立即生效
        _ = TrackManager.shared
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
