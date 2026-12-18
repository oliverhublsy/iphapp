import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct TrackLiveActivityBundle: WidgetBundle {
    var body: some Widget {
        TrackLiveActivityWidget()
    }
}

struct TrackLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TrackActivityAttributes.self) { context in
            TrackLockScreenBannerView(context: context)
                .activityBackgroundTint(Color(red: 0.08, green: 0.09, blue: 0.13).opacity(0.94))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(URL(string: "xiaoo://track"))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        MiniSheepIcon(size: 24, isPaused: context.state.isPaused, showStatusDot: false)
                        Text(context.state.isPaused ? "已暂停" : "记录中")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(context.state.isPaused ? Color.orange : Color.green)
                            .lineLimit(1)
                    }
                    .padding(.leading, 4)
                }

                DynamicIslandExpandedRegion(.trailing) {
                    Text("\(context.state.pointCount) 点")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Color.white.opacity(0.85))
                        .padding(.trailing, 4)
                }

                DynamicIslandExpandedRegion(.center) {
                    HStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("本次里程")
                                .font(.caption2)
                                .foregroundStyle(Color.white.opacity(0.6))
                            Text(TrackMetricsFormatter.formatDistance(context.state.distanceMeters))
                                .font(.headline.weight(.bold).monospacedDigit())
                                .foregroundStyle(.white)
                                .lineLimit(1)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text("记录时长")
                                .font(.caption2)
                                .foregroundStyle(Color.white.opacity(0.6))
                            durationText(for: context.state)
                                .font(.headline.weight(.bold).monospacedDigit())
                                .foregroundStyle(context.state.isPaused ? Color.orange : Color.green)
                                .lineLimit(1)
                        }
                    }
                }

                DynamicIslandExpandedRegion(.bottom) {
                    HStack(spacing: 10) {
                        if context.state.isPaused {
                            Button(intent: ResumeTrackLiveIntent()) {
                                Label("继续", systemImage: "play.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.black)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 7)
                                    .background(Color.green)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        } else {
                            Button(intent: PauseTrackLiveIntent()) {
                                Label("暂停", systemImage: "pause.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.black)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 7)
                                    .background(Color.orange)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }

                        Button(intent: StopTrackLiveIntent()) {
                            Label("停止", systemImage: "stop.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(width: 88)
                                .padding(.vertical, 7)
                                .background(Color.red.opacity(0.88))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 2)
                }
            } compactLeading: {
                MiniSheepIcon(size: 18, isPaused: context.state.isPaused, showStatusDot: true)
            } compactTrailing: {
                if context.state.isPaused {
                    Text("暂停")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.orange)
                        .lineLimit(1)
                } else if context.state.distanceMeters >= 10 {
                    Text(TrackMetricsFormatter.formatCompactDistance(context.state.distanceMeters))
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .lineLimit(1)
                } else {
                    Text(context.state.timerStartDate, style: .timer)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Color.green)
                        .frame(maxWidth: 44)
                        .multilineTextAlignment(.trailing)
                        .lineLimit(1)
                }
            } minimal: {
                MiniSheepIcon(size: 16, isPaused: context.state.isPaused, showStatusDot: true)
            }
            .widgetURL(URL(string: "xiaoo://track"))
            .keylineTint(context.state.isPaused ? Color.orange : Color.green)
        }
    }

    @ViewBuilder
    private func durationText(for state: TrackActivityAttributes.ContentState) -> some View {
        if state.isPaused {
            Text(TrackMetricsFormatter.formatDuration(state.pausedElapsedSeconds))
        } else {
            Text(state.timerStartDate, style: .timer)
        }
    }
}

/// 纯 SwiftUI 矢量迷你小羊图标（用于灵动岛与锁屏精简卡片）
private struct MiniSheepIcon: View {
    let size: CGFloat
    let isPaused: Bool
    var showStatusDot: Bool = false

    private var woolColor: Color {
        isPaused ? Color(white: 0.88) : Color(red: 0.99, green: 0.98, blue: 0.96)
    }

    private var faceColor: Color {
        Color(red: 0.13, green: 0.12, blue: 0.14)
    }

    private var statusColor: Color {
        isPaused ? Color.orange : Color.green
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ZStack {
                // 小短腿
                Group {
                    Capsule()
                        .fill(faceColor)
                        .frame(width: size * 0.11, height: size * 0.24)
                        .offset(x: -size * 0.18, y: size * 0.28)
                    Capsule()
                        .fill(faceColor)
                        .frame(width: size * 0.11, height: size * 0.24)
                        .offset(x: size * 0.06, y: size * 0.28)
                }

                // 蓬松羊毛云朵身子（5 团叠加）
                Group {
                    Circle().fill(woolColor)
                        .frame(width: size * 0.44, height: size * 0.44)
                        .offset(x: -size * 0.18, y: size * 0.02)
                    Circle().fill(woolColor)
                        .frame(width: size * 0.46, height: size * 0.46)
                        .offset(x: 0, y: -size * 0.06)
                    Circle().fill(woolColor)
                        .frame(width: size * 0.42, height: size * 0.42)
                        .offset(x: -size * 0.06, y: size * 0.10)
                    Circle().fill(woolColor)
                        .frame(width: size * 0.38, height: size * 0.38)
                        .offset(x: -size * 0.24, y: size * 0.10)
                    Circle().fill(woolColor)
                        .frame(width: size * 0.36, height: size * 0.36)
                        .offset(x: size * 0.12, y: size * 0.06)
                }

                // 垂耳
                Capsule()
                    .fill(faceColor)
                    .frame(width: size * 0.14, height: size * 0.08)
                    .rotationEffect(.degrees(-28))
                    .offset(x: size * 0.15, y: -size * 0.10)

                // 圆润小黑脸
                Ellipse()
                    .fill(faceColor)
                    .frame(width: size * 0.34, height: size * 0.30)
                    .offset(x: size * 0.22, y: -size * 0.01)

                // 头顶小撮白色刘海
                Ellipse()
                    .fill(woolColor)
                    .frame(width: size * 0.20, height: size * 0.12)
                    .offset(x: size * 0.21, y: -size * 0.14)

                // 亮白豆豆眼 / 暂停微闭眼
                if isPaused {
                    HStack(spacing: size * 0.06) {
                        Capsule().fill(Color.white.opacity(0.9))
                            .frame(width: size * 0.075, height: max(1.0, size * 0.032))
                        Capsule().fill(Color.white.opacity(0.9))
                            .frame(width: size * 0.075, height: max(1.0, size * 0.032))
                    }
                    .offset(x: size * 0.25, y: -size * 0.02)
                } else {
                    HStack(spacing: size * 0.06) {
                        Circle().fill(Color.white)
                            .frame(width: max(1.6, size * 0.085), height: max(1.6, size * 0.085))
                        Circle().fill(Color.white)
                            .frame(width: max(1.6, size * 0.085), height: max(1.6, size * 0.085))
                    }
                    .offset(x: size * 0.25, y: -size * 0.03)
                }
            }
            .frame(width: size, height: size)

            if showStatusDot {
                Circle()
                    .fill(statusColor)
                    .frame(width: max(4.5, size * 0.26), height: max(4.5, size * 0.26))
                    .overlay {
                        Circle().stroke(Color.black, lineWidth: 1.0)
                    }
                    .offset(x: size * 0.05, y: size * 0.03)
            }
        }
    }
}

/// 极简精短锁屏卡片（单行紧凑播放器风格：小羊头像 + 里程·时长 + 暂停/继续与停止圆钮）
private struct TrackLockScreenBannerView: View {
    let context: ActivityViewContext<TrackActivityAttributes>

    private var accentColor: Color {
        context.state.isPaused ? Color.orange : Color.green
    }

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(accentColor.opacity(0.16))
                MiniSheepIcon(size: 26, isPaused: context.state.isPaused, showStatusDot: false)
            }
            .frame(width: 36, height: 36)
            .overlay {
                Circle().stroke(accentColor.opacity(0.42), lineWidth: 0.8)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(TrackMetricsFormatter.formatDistance(context.state.distanceMeters))
                        .font(.system(size: 16, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    Text("·")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.45))

                    Group {
                        if context.state.isPaused {
                            Text(TrackMetricsFormatter.formatDuration(context.state.pausedElapsedSeconds))
                        } else {
                            Text(context.state.timerStartDate, style: .timer)
                        }
                    }
                    .font(.system(size: 15, weight: .bold).monospacedDigit())
                    .foregroundStyle(accentColor)
                    .frame(maxWidth: 70, alignment: .leading)
                    .lineLimit(1)
                }

                HStack(spacing: 5) {
                    Circle()
                        .fill(accentColor)
                        .frame(width: 6, height: 6)
                    Text(context.state.isPaused ? "已暂停" : "记录中")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.76))
                    Text("· \(context.state.pointCount) 点")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(Color.white.opacity(0.55))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            HStack(spacing: 8) {
                if context.state.isPaused {
                    Button(intent: ResumeTrackLiveIntent()) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(width: 34, height: 34)
                            .background(Color.green)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                } else {
                    Button(intent: PauseTrackLiveIntent()) {
                        Image(systemName: "pause.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(width: 34, height: 34)
                            .background(Color.orange)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }

                Button(intent: StopTrackLiveIntent()) {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Color.red.opacity(0.88))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}
