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
                    HStack(spacing: 7) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            Color(red: 0.13, green: 0.18, blue: 0.25),
                                            Color(red: 0.08, green: 0.10, blue: 0.15)
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                            Image(systemName: context.state.isPaused ? "pause.fill" : "point.topleft.down.to.point.bottomright.curvepath.fill")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(context.state.isPaused ? Color.orange : Color.green)
                        }
                        .frame(width: 24, height: 24)
                        .overlay {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke((context.state.isPaused ? Color.orange : Color.green).opacity(0.45), lineWidth: 0.8)
                        }

                        Text(context.state.isPaused ? "已暂停" : "轨迹记录中")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(context.state.isPaused ? Color.orange : Color.green)
                            .lineLimit(1)
                    }
                    .padding(.leading, 4)
                }

                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("\(context.state.pointCount) 点")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(Color.white.opacity(0.9))
                        Text("总 \(TrackMetricsFormatter.formatDistance(context.state.totalDistanceMeters))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(Color.white.opacity(0.55))
                    }
                    .padding(.trailing, 4)
                }

                DynamicIslandExpandedRegion(.center) {
                    HStack(spacing: 18) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("本次里程")
                                .font(.caption2)
                                .foregroundStyle(Color.white.opacity(0.6))
                            Text(TrackMetricsFormatter.formatDistance(context.state.distanceMeters))
                                .font(.title3.weight(.bold).monospacedDigit())
                                .foregroundStyle(.white)
                                .lineLimit(1)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text("记录时长")
                                .font(.caption2)
                                .foregroundStyle(Color.white.opacity(0.6))
                            durationText(for: context.state)
                                .font(.title3.weight(.bold).monospacedDigit())
                                .foregroundStyle(.white)
                                .lineLimit(1)
                        }
                    }
                }

                DynamicIslandExpandedRegion(.bottom) {
                    HStack(spacing: 10) {
                        if context.state.isPaused {
                            Button(intent: ResumeTrackLiveIntent()) {
                                Label("继续记录", systemImage: "play.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.black)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(Color.green)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        } else {
                            Button(intent: PauseTrackLiveIntent()) {
                                Label("暂停记录", systemImage: "pause.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.black)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(Color.orange)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }

                        Button(intent: StopTrackLiveIntent()) {
                            Label("停止", systemImage: "stop.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(width: 92)
                                .padding(.vertical, 8)
                                .background(Color.red.opacity(0.88))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 4)
                }
            } compactLeading: {
                Image(systemName: context.state.isPaused ? "pause.circle.fill" : "figure.walk.circle.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(context.state.isPaused ? Color.orange : Color.green)
            } compactTrailing: {
                if context.state.isPaused {
                    Text("已暂停")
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
                Image(systemName: context.state.isPaused ? "pause.fill" : "location.north.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(context.state.isPaused ? Color.orange : Color.green)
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

/// 仿网易云音乐风格的锁屏播放器式实时轨迹卡片：封面徽章 + 状态标签 + 实时秒表/里程 + 底部暂停/继续/停止控制按钮
private struct TrackLockScreenBannerView: View {
    let context: ActivityViewContext<TrackActivityAttributes>

    private var accentColor: Color {
        context.state.isPaused ? Color.orange : Color.green
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            // 顶部播放器风格抬头：左侧封面徽章 + 标题/总里程副标题 + 右侧 LIVE/PAUSED 胶囊
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.14, green: 0.18, blue: 0.24),
                                    Color(red: 0.08, green: 0.10, blue: 0.14)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Image(systemName: context.state.isPaused ? "pause.circle.fill" : "point.topleft.down.to.point.bottomright.curvepath.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(accentColor)
                }
                .frame(width: 42, height: 42)
                .overlay {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(accentColor.opacity(0.42), lineWidth: 1.0)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(context.state.isPaused ? "XiaoO 足迹已暂停" : "XiaoO 足迹记录中")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text("总计 \(TrackMetricsFormatter.formatDistance(context.state.totalDistanceMeters)) · \(context.state.pointCount) 个采集点")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Color.white.opacity(0.68))
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                HStack(spacing: 5) {
                    Circle()
                        .fill(accentColor)
                        .frame(width: 6, height: 6)
                    Text(context.state.isPaused ? "PAUSED" : "LIVE")
                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                        .foregroundStyle(accentColor)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(accentColor.opacity(0.16))
                .clipShape(Capsule())
                .overlay {
                    Capsule().stroke(accentColor.opacity(0.35), lineWidth: 0.7)
                }
            }

            // 中间歌词/进度栏风格指标区：本次里程 & 记录时长
            HStack(spacing: 14) {
                metricBlock(title: "本次里程") {
                    Text(TrackMetricsFormatter.formatDistance(context.state.distanceMeters))
                        .font(.system(size: 22, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }

                Rectangle()
                    .fill(Color.white.opacity(0.14))
                    .frame(width: 1, height: 28)

                metricBlock(title: "记录时长") {
                    Group {
                        if context.state.isPaused {
                            Text(TrackMetricsFormatter.formatDuration(context.state.pausedElapsedSeconds))
                        } else {
                            Text(context.state.timerStartDate, style: .timer)
                        }
                    }
                    .font(.system(size: 22, weight: .bold).monospacedDigit())
                    .foregroundStyle(accentColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(0.07))
            )

            // 底部播放器控制条：暂停 / 继续 + 停止
            HStack(spacing: 10) {
                if context.state.isPaused {
                    Button(intent: ResumeTrackLiveIntent()) {
                        HStack(spacing: 6) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 13, weight: .bold))
                            Text("继续记录")
                                .font(.system(size: 14, weight: .semibold))
                        }
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .background(Color.green)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                } else {
                    Button(intent: PauseTrackLiveIntent()) {
                        HStack(spacing: 6) {
                            Image(systemName: "pause.fill")
                                .font(.system(size: 13, weight: .bold))
                            Text("暂停记录")
                                .font(.system(size: 14, weight: .semibold))
                        }
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .background(Color.orange)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Button(intent: StopTrackLiveIntent()) {
                    HStack(spacing: 6) {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 13, weight: .bold))
                        Text("停止")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(width: 96, height: 36)
                    .background(Color.red.opacity(0.86))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 13)
    }

    private func metricBlock<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2.weight(.medium))
                .foregroundStyle(Color.white.opacity(0.62))
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
