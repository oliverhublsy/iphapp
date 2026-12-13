import SwiftUI
import MapKit

/// 简约模式下的纯黑全球遮罩层（盖住所有建筑、水系、地名标注，只保留纯黑底 + 白色轨迹线路 + 当前位置蓝点）
final class MinimalBlackBackdropOverlay: NSObject, MKOverlay {
    let boundingMapRect: MKMapRect = MKMapRect.world
    let coordinate: CLLocationCoordinate2D = CLLocationCoordinate2D(latitude: 0, longitude: 0)
}

final class MinimalBlackBackdropRenderer: MKOverlayRenderer {
    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        let drawRect = rect(for: mapRect)
        context.setFillColor(UIColor.black.cgColor)
        context.fill(drawRect)
    }
}

/// 热力轨迹地图覆盖层
final class TrackHeatmapOverlay: NSObject, MKOverlay {
    let segments: [HeatSegment]
    let theme: HeatmapTheme
    let isMinimalWhite: Bool
    let boundingMapRect: MKMapRect
    let coordinate: CLLocationCoordinate2D

    init(segments: [HeatSegment], theme: HeatmapTheme, isMinimalWhite: Bool) {
        self.segments = segments
        self.theme = theme
        self.isMinimalWhite = isMinimalWhite

        if segments.isEmpty {
            self.boundingMapRect = MKMapRect.world
            self.coordinate = CLLocationCoordinate2D(latitude: 31.23, longitude: 121.47)
        } else {
            var unionRect = MKMapRect.null
            for seg in segments {
                let p1 = MKMapPoint(seg.start)
                let p2 = MKMapPoint(seg.end)
                let segRect = MKMapRect(
                    x: min(p1.x, p2.x),
                    y: min(p1.y, p2.y),
                    width: max(abs(p1.x - p2.x), 1),
                    height: max(abs(p1.y - p2.y), 1)
                )
                unionRect = unionRect.union(segRect)
            }
            let expanded = unionRect.insetBy(dx: -8000, dy: -8000)
            self.boundingMapRect = expanded
            self.coordinate = MKMapPoint(x: expanded.midX, y: expanded.midY).coordinate
        }
        super.init()
    }
}

/// 热力轨迹自定义渲染器
/// - 地图模式：使用 erik/hotpot 发光色带（走得越多越粗越炽热）
/// - 简约模式：纯黑底上仅保留纯净白色轨迹线路（走得越多越粗越亮白）
final class TrackHeatmapRenderer: MKOverlayRenderer {
    private let heatOverlay: TrackHeatmapOverlay

    init(overlay: TrackHeatmapOverlay) {
        self.heatOverlay = overlay
        super.init(overlay: overlay)
    }

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        let segments = heatOverlay.segments
        guard !segments.isEmpty else { return }

        let ptScale = 1.0 / max(zoomScale, 1e-6)
        let theme = heatOverlay.theme
        let isMinimalWhite = heatOverlay.isMinimalWhite

        context.saveGState()
        context.setLineCap(.round)
        context.setLineJoin(.round)

        // 第一遍：柔光外晕
        for seg in segments {
            let mp1 = MKMapPoint(seg.start)
            let mp2 = MKMapPoint(seg.end)
            let segRect = MKMapRect(
                x: min(mp1.x, mp2.x) - 500,
                y: min(mp1.y, mp2.y) - 500,
                width: abs(mp1.x - mp2.x) + 1000,
                height: abs(mp1.y - mp2.y) + 1000
            )
            if !mapRect.intersects(segRect) { continue }

            let p1 = point(for: mp1)
            let p2 = point(for: mp2)

            let heatNorm = min(1.0, log(Double(max(1, seg.heatCount))) / log(25.0))
            let glowWidth = CGFloat((isMinimalWhite ? 4.5 : 5.0) + heatNorm * (isMinimalWhite ? 7.5 : 9.5)) * ptScale
            let glowAlpha = CGFloat((isMinimalWhite ? 0.14 : 0.16) + heatNorm * 0.24)
            let baseColor = isMinimalWhite ? UIColor.white : theme.uiColor(forHeat: seg.heatCount)

            context.setStrokeColor(baseColor.withAlphaComponent(glowAlpha).cgColor)
            context.setLineWidth(glowWidth)
            context.beginPath()
            context.move(to: p1)
            context.addLine(to: p2)
            context.strokePath()
        }

        // 第二遍：核心线路（同一段路经过次数越多，线宽越粗、颜色越实越亮）
        for seg in segments {
            let mp1 = MKMapPoint(seg.start)
            let mp2 = MKMapPoint(seg.end)
            let segRect = MKMapRect(
                x: min(mp1.x, mp2.x) - 500,
                y: min(mp1.y, mp2.y) - 500,
                width: abs(mp1.x - mp2.x) + 1000,
                height: abs(mp1.y - mp2.y) + 1000
            )
            if !mapRect.intersects(segRect) { continue }

            let p1 = point(for: mp1)
            let p2 = point(for: mp2)

            let heatNorm = min(1.0, log(Double(max(1, seg.heatCount))) / log(25.0))
            let coreWidth = CGFloat(2.0 + heatNorm * 4.4) * ptScale
            let coreAlpha = CGFloat((isMinimalWhite ? 0.62 : 0.72) + heatNorm * (isMinimalWhite ? 0.38 : 0.28))
            let baseColor = isMinimalWhite ? UIColor.white : theme.uiColor(forHeat: seg.heatCount)

            context.setStrokeColor(baseColor.withAlphaComponent(coreAlpha).cgColor)
            context.setLineWidth(coreWidth)
            context.beginPath()
            context.move(to: p1)
            context.addLine(to: p2)
            context.strokePath()
        }

        context.restoreGState()
    }
}

/// 原生暗黑可交互轨迹热力图（支持「暗黑地图风」与「极简纯黑+白色线路风」两种背景）
struct HeatmapMapView: UIViewRepresentable {
    @ObservedObject var trackManager: TrackManager
    @Binding var recenterTrigger: Int
    var isFullscreen: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> MKMapView {
        let mapView = MKMapView(frame: .zero)
        mapView.delegate = context.coordinator
        mapView.overrideUserInterfaceStyle = .dark
        mapView.backgroundColor = .black

        let config = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        config.pointOfInterestFilter = .excludingAll
        config.showsTraffic = false
        mapView.preferredConfiguration = config

        mapView.isScrollEnabled = true
        mapView.isZoomEnabled = true
        mapView.isRotateEnabled = true
        mapView.isPitchEnabled = false
        mapView.showsUserLocation = true
        mapView.showsCompass = false
        mapView.showsScale = false

        return mapView
    }

    func updateUIView(_ mapView: MKMapView, context: Context) {
        let coordinator = context.coordinator

        // 首次拿到用户位置时自动定位到当前位置
        if !coordinator.hasCenteredOnce, let loc = trackManager.currentLocation {
            coordinator.hasCenteredOnce = true
            let displayCoord = ChinaCoordConverter.toMapDisplayCoordinate(
                lat: loc.coordinate.latitude,
                lon: loc.coordinate.longitude
            )
            let region = MKCoordinateRegion(
                center: displayCoord,
                latitudinalMeters: 1600,
                longitudinalMeters: 1600
            )
            mapView.setRegion(region, animated: false)
        }

        // 用户点「当前位置」时平滑飞回
        if coordinator.lastRecenterTrigger != recenterTrigger {
            coordinator.lastRecenterTrigger = recenterTrigger
            let targetCoord: CLLocationCoordinate2D?
            if let userCoord = mapView.userLocation.location?.coordinate {
                targetCoord = userCoord
            } else if let loc = trackManager.currentLocation {
                targetCoord = ChinaCoordConverter.toMapDisplayCoordinate(
                    lat: loc.coordinate.latitude,
                    lon: loc.coordinate.longitude
                )
            } else {
                targetCoord = nil
            }
            if let coord = targetCoord {
                let region = MKCoordinateRegion(
                    center: coord,
                    latitudinalMeters: 1200,
                    longitudinalMeters: 1200
                )
                mapView.setRegion(region, animated: true)
            }
        }

        // 轨迹、配色或背景风格变化时刷新图层
        if coordinator.lastRenderVersion != trackManager.renderVersion
            || coordinator.lastStyle != trackManager.mapStyle {
            coordinator.lastRenderVersion = trackManager.renderVersion
            coordinator.lastStyle = trackManager.mapStyle

            mapView.removeOverlays(mapView.overlays)

            let isMinimal = (trackManager.mapStyle == .minimalLines)
            if isMinimal {
                // 简约风格：先盖一层纯黑底遮住所有建筑/文字/地名，再叠加纯净白色轨迹线（用户当前位置蓝点仍在最顶层）
                let blackBackdrop = MinimalBlackBackdropOverlay()
                mapView.addOverlay(blackBackdrop, level: .aboveLabels)

                if !trackManager.heatSegments.isEmpty {
                    let lineOverlay = TrackHeatmapOverlay(
                        segments: trackManager.heatSegments,
                        theme: trackManager.theme,
                        isMinimalWhite: true
                    )
                    mapView.addOverlay(lineOverlay, level: .aboveLabels)
                }
            } else {
                // 地图风格：保留暗黑地图底图 + 彩色热力轨迹
                if !trackManager.heatSegments.isEmpty {
                    let heatOverlay = TrackHeatmapOverlay(
                        segments: trackManager.heatSegments,
                        theme: trackManager.theme,
                        isMinimalWhite: false
                    )
                    mapView.addOverlay(heatOverlay, level: .aboveRoads)
                }
            }
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var hasCenteredOnce = false
        var lastRecenterTrigger = 0
        var lastRenderVersion = -1
        var lastStyle: MapBackdropStyle? = nil

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let blackOverlay = overlay as? MinimalBlackBackdropOverlay {
                return MinimalBlackBackdropRenderer(overlay: blackOverlay)
            }
            if let heatOverlay = overlay as? TrackHeatmapOverlay {
                return TrackHeatmapRenderer(overlay: heatOverlay)
            }
            return MKOverlayRenderer(overlay: overlay)
        }
    }
}
