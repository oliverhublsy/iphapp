import SwiftUI

enum AppTab: Hashable {
    case home
    case bluetooth
    case track
}

struct ContentView: View {
    @StateObject private var bluetoothManager = BluetoothManager()
    @StateObject private var weatherManager = WeatherManager()
    @StateObject private var trackManager = TrackManager()
    @StateObject private var roadManager = MinimalRoadNetworkManager()

    @State private var selectedTab: AppTab = .home
    @State private var isTrackFullscreen = false

    var body: some View {
        // 使用系统原生 TabView，配合 Xcode 26 / iOS 26 SDK 编译后，
        // 在 iOS 26 设备上自动呈现系统级液态玻璃悬浮 Tab 栏与滑动透镜边缘文字折射效果。
        TabView(selection: $selectedTab) {
            HomeView(
                weatherManager: weatherManager,
                bluetoothManager: bluetoothManager,
                trackManager: trackManager
            )
            .tabItem {
                Label("首页", systemImage: "house.fill")
            }
            .tag(AppTab.home)

            BluetoothRootView(manager: bluetoothManager)
                .tabItem {
                    Label("蓝牙", systemImage: "dot.radiowaves.left.and.right")
                }
                .tag(AppTab.bluetooth)

            TrackView(
                trackManager: trackManager,
                roadManager: roadManager,
                isFullscreen: $isTrackFullscreen
            )
            .toolbar(isTrackFullscreen ? .hidden : .visible, for: .tabBar)
            .tabItem {
                Label("轨迹", systemImage: "map.fill")
            }
            .tag(AppTab.track)
        }
        .tint(BLEPalette.accentBlue)
        .preferredColorScheme(.dark)
        .onAppear {
            weatherManager.fetchOnceOnLaunch()
            trackManager.startIfNeeded()
        }
        .onChange(of: trackManager.currentLocation) { _, loc in
            if let loc {
                weatherManager.fetchWeatherOnceIfNeeded(using: loc)
            }
        }
        .onChange(of: selectedTab) { _, newTab in
            if newTab != .track && isTrackFullscreen {
                isTrackFullscreen = false
            }
        }
    }
}

#Preview {
    ContentView()
}
