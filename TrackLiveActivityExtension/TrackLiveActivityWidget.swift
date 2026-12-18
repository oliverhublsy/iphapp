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
                .activityBackgroundTint(Color(red: 0.08, green: 0.09, blue: 0.12).opacity(0.92))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(context.state.isPaused ? Color.orange : Color.green)
                            .frame(width: 8, height: 8)
                        Text(context.state.isPaused ? "已暂停" : "记录中")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(context.state.isPaused ? Color.orange : Color.green)
                    }
                    .padding(.leading, 4)
                }

                DynamicIslandExpandedRegion(.trailing) {
                    Text("\(context.state.pointCount) 点")
                        .font(.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(Color.white.opacity(0.75))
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
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text("记录时长")
                                .font(.caption2)
                                .foregroundStyle(Color.white.opacity(0.6))
                            durationText(for: context.state)
                                .font(.headline.weight(.bold).monospacedDigit())
                                .foregroundStyle(.white)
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
                                    .padding(.vertical, 8)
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
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(Color.red.opacity(0.88))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 4)
                }
            } compactLeading: {
                Image(systemName: context.state.isPaused ? "pause.circle.fill" : "location.north.circle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(context.state.isPaused ? Color.orange : Color.green)
            } compactTrailing: {
                Text(TrackMetricsFormatter.formatCompactDistance(context.state.distanceMeters))
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white)
            } minimal: {
                Image(systemName: context.state.isPaused ? "pause.fill" : "figure.walk")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(context.state.isPaused ? Color.orange : Color.green)
            }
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

private struct TrackLockScreenBannerView: View {
    let context: ActivityViewContext<TrackActivityAttributes>

    private var accentColor: Color {
        context.state.isPaused ? Color.orange : Color.green
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 顶部状态栏：XiaoO 标题 + 状态胶囊 + 历史总里程
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(accentColor)
                        .frame(width: 8, height: 8)
                    Text(context.state.isPaused ? "XiaoO 轨迹已暂停" : "XiaoO 轨迹记录中")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                }

                Spacer()

                Text("总计 \(TrackMetricsFormatter.formatDistance(context.state.totalDistanceMeters))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.68))
            }

            // 中间实时指标：本次里程 / 记录时长 / 轨迹点数
            HStack(spacing: 12) {
                metricBlock(title: "本次里程") {
                    Text(TrackMetricsFormatter.formatDistance(context.state.distanceMeters))
                        .font(.system(size: 20, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }

                metricBlock(title: "记录时长") {
                    Group {
                        if context.state.isPaused {
                            Text(TrackMetricsFormatter.formatDuration(context.state.pausedElapsedSeconds))
                        } else {
                            Text(context.state.timerStartDate, style: .timer)
                        }
                    }
                    .font(.system(size: 20, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                }

                metricBlock(title: "轨迹点数") {
                    Text("\(context.state.pointCount)")
                        .font(.system(size: 20, weight: .bold).monospacedDigit())
                        .foregroundStyle(accentColor)
                        .lineLimit(1)
                }
            }

            // 底部锁屏直接交互按钮：暂停/继续 + 停止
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
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    private func metricBlock<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2.weight(.medium))
                .foregroundStyle(Color.white.opacity(0.62))
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
