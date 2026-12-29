import SwiftUI

enum PhotoAppTab: Hashable {
    case gallery
    case sync
    case members
    case profile
}

struct ContentView: View {
    @ObservedObject private var client = PhotoAPIClient.shared
    @StateObject private var syncManager = SelectiveSyncManager()
    @State private var selectedTab: PhotoAppTab = .gallery

    var body: some View {
        Group {
            if !client.isAuthenticated {
                LoginView(client: client)
            } else {
                // 原生 SwiftUI TabView，使用 Xcode 26 / iOS 26 SDK 编译后自动呈现系统级液态玻璃悬浮 Tab 栏
                TabView(selection: $selectedTab) {
                    GalleryTabView(client: client)
                        .tabItem {
                            Label("图库", systemImage: "photo.on.rectangle.angled")
                        }
                        .tag(PhotoAppTab.gallery)

                    SyncTabView(client: client, syncManager: syncManager)
                        .tabItem {
                            Label("同步", systemImage: "icloud.and.arrow.up")
                        }
                        .tag(PhotoAppTab.sync)

                    MembersTabView(client: client)
                        .tabItem {
                            Label("成员", systemImage: "person.2.fill")
                        }
                        .tag(PhotoAppTab.members)

                    ProfileSecurityTabView(client: client)
                        .tabItem {
                            Label("我的", systemImage: "lock.shield.fill")
                        }
                        .tag(PhotoAppTab.profile)
                }
                .tint(PhotoPalette.accentBlue)
                .task {
                    await client.refreshProfile()
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
