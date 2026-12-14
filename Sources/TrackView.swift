import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 轨迹 Tab：承载暗黑个人足迹热力图 / 极简矢量路网与全部轨迹控制工具
struct TrackView: View {
    @ObservedObject var trackManager: TrackManager
    @ObservedObject var roadManager: MinimalRoadNetworkManager
    @Binding var isFullscreen: Bool

    @State private var recenterTrigger = 0
    @State private var showGPXImporter = false
    @State private var showClearConfirm = false

    private var formattedDistance: String {
        let km = trackManager.totalDistanceMeters / 1000.0
        if km < 1.0 {
            return "\(Int(trackManager.totalDistanceMeters)) m"
        }
        return String(format: "%.2f km", km)
    }

    private var gpxContentTypes: [UTType] {
        var list: [UTType] = [.xml]
        if let gpx = UTType(filenameExtension: "gpx") {
            list.insert(gpx, at: 0)
        }
        return list
    }

    var body: some View {
        ZStack {
            // 顶部信息条 + 底部悬浮工具胶囊（中间区域完全透传给底层地图拖动与缩放）
            VStack(spacing: 0) {
                topStatusBar
                    .padding(.horizontal, 14)
                    .padding(.top, 12)

                Spacer()

                bottomToolDock
                    .padding(.horizontal, 12)
                    .padding(.bottom, isFullscreen ? 16 : 14)
            }

            // 轻量操作反馈 Toast
            if let toast = trackManager.statusToast {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial)
                        .clipShape(Capsule())
                        .overlay {
                            Capsule().stroke(Color.white.opacity(0.18), lineWidth: 0.7)
                        }
                        .padding(.bottom, isFullscreen ? 86 : 80)
                }
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            // 底层可交互足迹热力图 / 极简白线地图，铺满全屏
            ZStack {
                HeatmapMapView(
                    trackManager: trackManager,
                    roadManager: roadManager,
                    recenterTrigger: $recenterTrigger,
                    isFullscreen: isFullscreen
                )

                if trackManager.mapStyle == .detailedMap {
                    VStack(spacing: 0) {
                        LinearGradient(
                            colors: [Color.black.opacity(0.55), Color.black.opacity(0.0)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 110)

                        Spacer()

                        LinearGradient(
                            colors: [Color.black.opacity(0.0), Color.black.opacity(0.62)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 110)
                    }
                    .allowsHitTesting(false)
                }
            }
            .ignoresSafeArea()
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.84), value: isFullscreen)
        .onAppear {
            trackManager.startIfNeeded()
        }
        .fileImporter(
            isPresented: $showGPXImporter,
            allowedContentTypes: gpxContentTypes,
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                for url in urls {
                    trackManager.importGPX(from: url)
                }
            }
        }
        .confirmationDialog("确定清空所有已记录的足迹轨迹？", isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("清空轨迹", role: .destructive) {
                trackManager.clearAllTracks()
            }
            Button("取消", role: .cancel) {}
        }
    }

    // MARK: - 顶部轨迹里程状态与全屏切换
    private var topStatusBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Circle()
                    .fill(trackManager.isRecording ? Color.green : Color.gray)
                    .frame(width: 7, height: 7)
                Text(formattedDistance)
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                Text("· \(trackManager.totalPointCount) 点")
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.65))
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(.ultraThinMaterial)
            .clipShape(Capsule())
            .overlay {
                Capsule().stroke(Color.white.opacity(0.18), lineWidth: 0.7)
            }

            Spacer()

            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                isFullscreen.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: isFullscreen
                          ? "arrow.down.right.and.arrow.up.left"
                          : "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 12, weight: .semibold))
                    Text(isFullscreen ? "退出全屏" : "全屏")
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 13)
                .frame(height: 36)
                .background(.ultraThinMaterial)
                .clipShape(Capsule())
                .overlay {
                    Capsule().stroke(Color.white.opacity(0.22), lineWidth: 0.8)
                }
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - 底部悬浮工具胶囊
    private var bottomToolDock: some View {
        HStack(spacing: 2) {
            mapToolButton(
                icon: trackManager.isRecording ? "pause.fill" : "record.circle",
                label: trackManager.isRecording ? "记录中" : "已暂停",
                tint: trackManager.isRecording ? .green : .white
            ) {
                trackManager.toggleRecording()
            }

            mapToolButton(icon: "location.fill", label: "位置", tint: BLEPalette.accentBlue) {
                recenterTrigger += 1
            }

            mapToolButton(
                icon: trackManager.mapStyle.systemImage,
                label: trackManager.mapStyle.displayName,
                tint: .white
            ) {
                trackManager.toggleMapStyle()
            }

            if trackManager.mapStyle == .detailedMap {
                mapToolButton(
                    icon: "flame.fill",
                    label: trackManager.theme.displayName,
                    tint: trackManager.theme.previewColor
                ) {
                    trackManager.cycleTheme()
                }
            }

            mapToolButton(icon: "square.and.arrow.down", label: "GPX", tint: .white) {
                showGPXImporter = true
            }

            if trackManager.totalPointCount > 0 {
                mapToolButton(icon: "trash", label: "清空", tint: Color.white.opacity(0.75)) {
                    showClearConfirm = true
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial)
        .clipShape(Capsule())
        .overlay {
            Capsule().stroke(Color.white.opacity(0.20), lineWidth: 0.8)
        }
        .shadow(color: .black.opacity(0.45), radius: 16, x: 0, y: 6)
    }

    private func mapToolButton(icon: String, label: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tint)
                Text(label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.85))
                    .lineLimit(1)
            }
            .frame(minWidth: 50, minHeight: 42)
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
