import SwiftUI

enum AppTab: Hashable {
    case home
    case bluetooth
}

struct ContentView: View {
    @StateObject private var bluetoothManager = BluetoothManager()
    @StateObject private var weatherManager = WeatherManager()
    @State private var selectedTab: AppTab = .home

    var body: some View {
        // 使用系统原生 TabView，配合 Xcode 26 / iOS 26 SDK 编译后，
        // 在 iOS 26 设备上自动呈现系统级液态玻璃悬浮 Tab 栏与滑动透镜边缘文字折射效果。
        TabView(selection: $selectedTab) {
            HomeView(weatherManager: weatherManager)
                .tabItem {
                    Label("首页", systemImage: "house.fill")
                }
                .tag(AppTab.home)

            BluetoothRootView(manager: bluetoothManager)
                .tabItem {
                    Label("蓝牙", systemImage: "dot.radiowaves.left.and.right")
                }
                .tag(AppTab.bluetooth)
        }
        .tint(BLEPalette.accentBlue)
        .preferredColorScheme(.dark)
    }
}

#Preview {
    ContentView()
}
