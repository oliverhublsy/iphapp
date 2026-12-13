import SwiftUI
import MapKit

/// 热力轨迹地图覆盖层
final class TrackHeatmapOverlay: NSObject, MKOverlay {
    let segments: [HeatSegment]
    let theme: HeatmapTheme
    let boundingMapRect: MKMapRect
    let coordinate: CLLocationCoordinate2D

    init(segments: [HeatSegment], theme: HeatmapTheme) {
        self.segments = segments
        self.theme = theme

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
            // 向外扩一点边距，防止高热度外发光在边缘被裁切
            let expanded = unionRect.insetBy(dx: -8000, dy: -8000)
            self.boundingMapRect = expanded
            self.coordinate = MKMapPoint(x: expanded.midX, y: expanded.midY).coordinate
        }
        super.init()
    }
}

/// 热力轨迹自定义渲染器（参考 erik/hotpot：同一段路走过次数越多，颜色越深越亮、线宽越粗、发光越强）
final class TrackHeatmapRenderer: MKOverlayRenderer {
    private let heatOverlay: TrackHeatmapOverlay

    init(overlay: TrackHeatmapOverlay) {
        self.heatOverlay = overlay
        super.init(overlay: overlay)
    }

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        let segments = heatOverlay.segments
        guard !segments.isEmpty else { return }

        // 1 屏幕 pt 对应的 mapRect 像素宽度
        let ptScale = 1.0 / max(zoomScale, 1e-6)
        let theme = heatOverlay.theme

        context.saveGState()
        context.setLineCap(.round)
        context.setLineJoin(.round)

        // 第一遍：外层柔光晕（Glow），重复走过的路线散发更浓郁的夜光晕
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
            let glowWidth = CGFloat(5.0 + heatNorm * 9.5) * ptScale
            let glowAlpha = CGFloat(0.16 + heatNorm * 0.24)
            let color = theme.uiColor(forHeat: seg.heatCount).withAlphaComponent(glowAlpha)

            context.setStrokeColor(color.cgColor)
            context.setLineWidth(glowWidth)
            context.beginPath()
            context.move(to: p1)
            context.addLine(to: p2)
            context.strokePath()
        }

        // 第二遍：核心高饱和轨迹线（经过次数越多，线条越粗、颜色越炽热深邃）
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
            let coreAlpha = CGFloat(0.72 + heatNorm * 0.28)
            let color = theme.uiColor(forHeat: seg.heatCount).withAlphaComponent(coreAlpha)

            context.setStrokeColor(color.cgColor)
            context.setLineWidth(coreWidth)
            context.beginPath()
            context.move(to: p1)
            context.addLine(to: p2)
            context.strokePath()
        }

        context.restoreGState()
    }
}

/// 原生暗黑可交互轨迹热力图（支持单指移动、双指缩放、实时显示当前所在位置）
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

        // 暗黑静谧路网风格（类 CartoDB DarkMatter），隐藏杂乱商铺标注突出热力轨迹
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

        // 首次拿到用户位置时自动定位到当前位置（之后允许用户自由拖动缩放，不强行抢回镜头）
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

        // 用户手动点「回到当前位置」按钮时平滑飞回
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

        // 轨迹或配色有更新时刷新热力图层
        if coordinator.lastRenderVersion != trackManager.renderVersion {
            coordinator.lastRenderVersion = trackManager.renderVersion
            mapView.removeOverlays(mapView.overlays)
            if !trackManager.heatSegments.isEmpty {
                let overlay = TrackHeatmapOverlay(
                    segments: trackManager.heatSegments,
                    theme: trackManager.theme
                )
                mapView.addOverlay(overlay, level: .aboveRoads)
            }
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var hasCenteredOnce = false
        var lastRecenterTrigger = 0
        var lastRenderVersion = -1

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let heatOverlay = overlay as? TrackHeatmapOverlay {
                return TrackHeatmapRenderer(overlay: heatOverlay)
            }
            return MKOverlayRenderer(overlay: overlay)
        }
    }
}
