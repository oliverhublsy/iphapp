import SwiftUI

enum AppTab: Hashable {
    case home
    case bluetooth
    case track
    case nas
    case quiz
}

struct ContentView: View {
    @StateObject private var bluetoothManager = BluetoothManager()
    @StateObject private var weatherManager = WeatherManager()
    @ObservedObject private var trackManager = TrackManager.shared
    @StateObject private var roadManager = MinimalRoadNetworkManager()
    @StateObject private var ambientAudio = PastureAmbientAudioEngine()
    @StateObject private var lanBridge = LANBridgeServer()
    @ObservedObject private var nasClient = NASClient.shared
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var photoBackup = PhotoBackupManager()

    @State private var selectedTab: AppTab = .home
    @State private var isTrackFullscreen = false

    var body: some View {
        // 使用系统原生 TabView，配合 Xcode 26 / iOS 26 SDK 编译后，
        // 在 iOS 26 设备上自动呈现系统级液态玻璃悬浮 Tab 栏与滑动透镜边缘文字折射效果。
        TabView(selection: $selectedTab) {
            HomeView(
                weatherManager: weatherManager,
                bluetoothManager: bluetoothManager,
                trackManager: trackManager,
                ambientAudio: ambientAudio,
                lanBridge: lanBridge
            )
            .tabItem {
                Label("首页", systemImage: "house.fill")
            }
            .tag(AppTab.home)

            BluetoothRootView(manager: bluetoothManager, lanBridge: lanBridge)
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

            NASRootView(
                nasClient: nasClient,
                photoBackup: photoBackup,
                bluetoothManager: bluetoothManager,
                trackManager: trackManager
            )
            .tabItem {
                Label("个人云", systemImage: "server.rack")
            }
            .tag(AppTab.nas)

            QuizRootView()
                .tabItem {
                    Label("刷题", systemImage: "book.closed.fill")
                }
                .tag(AppTab.quiz)
        }
        .tint(BLEPalette.accentBlue)
        .preferredColorScheme(.dark)
        .onAppear {
            lanBridge.bluetoothManager = bluetoothManager
            weatherManager.fetchOnceOnLaunch()
            trackManager.startIfNeeded()
            ambientAudio.updateWeather(weatherManager.snapshot?.kind ?? .clearDay)
        }
        .onChange(of: weatherManager.snapshot?.kind) { _, newKind in
            ambientAudio.updateWeather(newKind ?? .clearDay)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active {
                Task { await nasClient.syncTrackBackups() }
            }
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
        .onOpenURL { url in
            if url.scheme == "xiaoo" && url.host == "track" {
                selectedTab = .track
            }
        }
    }
}

#Preview {
    ContentView()
}
