import SwiftUI

struct ContentView: View {
    @StateObject private var bluetoothManager = BluetoothManager()
    @State private var selectedTab: AppTab = .home
    @State private var isShowingBluetoothDetail = false

    private var shouldHideTabBar: Bool {
        selectedTab == .bluetooth && isShowingBluetoothDetail
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            // 页面主体（保留各自状态，切换无闪烁）
            ZStack {
                if selectedTab == .home {
                    HomeView()
                        .transition(.opacity)
                } else {
                    BluetoothRootView(
                        manager: bluetoothManager,
                        isShowingDetail: $isShowingBluetoothDetail
                    )
                    .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.2), value: selectedTab)

            // 底部悬浮液态玻璃 Tab 栏（首页 / 蓝牙）
            if !shouldHideTabBar {
                LiquidGlassTabBar(
                    selectedTab: $selectedTab,
                    forceDarkAppearance: selectedTab == .bluetooth
                )
                .padding(.bottom, 10)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.82), value: shouldHideTabBar)
    }
}

#Preview {
    ContentView()
}
