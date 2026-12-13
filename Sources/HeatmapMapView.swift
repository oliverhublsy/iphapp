import SwiftUI
import MapKit

/// 简约模式下的纯黑全球遮罩层（有路网矢量时 100% 纯黑遮住建筑/标注；加载中用极暗黑纱兜底不黑屏）
final class MinimalBlackBackdropOverlay: NSObject, MKOverlay {
    let alpha: CGFloat
    let boundingMapRect: MKMapRect = MKMapRect.world
    let coordinate: CLLocationCoordinate2D = CLLocationCoordinate2D(latitude: 0, longitude: 0)

    init(alpha: CGFloat) {
        self.alpha = alpha
        super.init()
    }
}

final class MinimalBlackBackdropRenderer: MKOverlayRenderer {
    private let backdrop: MinimalBlackBackdropOverlay

    init(overlay: MinimalBlackBackdropOverlay) {
        self.backdrop = overlay
        super.init(overlay: overlay)
    }

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        let drawRect = rect(for: mapRect)
        context.setFillColor(UIColor.black.withAlphaComponent(backdrop.alpha).cgColor)
        context.fill(drawRect)
    }
}

/// 简约模式下的未走过道路矢量层（用极浅灰色细线勾勒真实城市道路，无建筑无文字）
final class MinimalRoadNetworkOverlay: NSObject, MKOverlay {
    struct PreparedRoad {
        let tier: Int
        let points: [MKMapPoint]
        let bounds: MKMapRect
    }

    let preparedRoads: [PreparedRoad]
    let boundingMapRect: MKMapRect = MKMapRect.world
    let coordinate: CLLocationCoordinate2D = CLLocationCoordinate2D(latitude: 0, longitude: 0)

    init(roads: [MinimalRoadWay]) {
        self.preparedRoads = roads.compactMap { way in
            guard way.coords.count >= 2 else { return nil }
            let pts = way.coords.map {
                MKMapPoint(CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon))
            }
            var minX = Double.greatestFiniteMagnitude
            var minY = Double.greatestFiniteMagnitude
            var maxX = -Double.greatestFiniteMagnitude
            var maxY = -Double.greatestFiniteMagnitude
            for p in pts {
                if p.x < minX { minX = p.x }
                if p.y < minY { minY = p.y }
                if p.x > maxX { maxX = p.x }
                if p.y > maxY { maxY = p.y }
            }
            let bounds = MKMapRect(
                x: minX - 200,
                y: minY - 200,
                width: max(maxX - minX, 1) + 400,
                height: max(maxY - minY, 1) + 400
            )
            return PreparedRoad(tier: way.tier, points: pts, bounds: bounds)
        }
        super.init()
    }
}

final class MinimalRoadNetworkRenderer: MKOverlayRenderer {
    private let roadOverlay: MinimalRoadNetworkOverlay

    init(overlay: MinimalRoadNetworkOverlay) {
        self.roadOverlay = overlay
        super.init(overlay: overlay)
    }

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        let roads = roadOverlay.preparedRoads
        guard !roads.isEmpty else { return }

        let ptScale = 1.0 / max(zoomScale, 1e-6)
        // 极远视角时隐藏最细的社区小道，保持画面干净利落
        let hideTinyStreets = zoomScale < 0.012

        context.saveGState()
        context.setLineCap(.round)
        context.setLineJoin(.round)

        for road in roads {
            if hideTinyStreets && road.tier == 2 { continue }
            if !mapRect.intersects(road.bounds) { continue }

            let alpha: CGFloat
            let widthPt: CGFloat
            switch road.tier {
            case 0:
                // 主干道 / 高速：略清晰一点的浅灰
                alpha = 0.24
                widthPt = 1.75
            case 1:
                // 次干道 / 支路：柔和浅灰
                alpha = 0.15
                widthPt = 1.15
            default:
                // 社区街道 / 步行道：极浅灰
                alpha = 0.09
                widthPt = 0.75
            }

            context.setStrokeColor(UIColor.white.withAlphaComponent(alpha).cgColor)
            context.setLineWidth(widthPt * ptScale)
            context.beginPath()
            for (idx, mp) in road.points.enumerated() {
                let cgPt = point(for: mp)
                if idx == 0 {
                    context.move(to: cgPt)
                } else {
                    context.addLine(to: cgPt)
                }
            }
            context.strokePath()
        }

        context.restoreGState()
    }
}

/// 热力轨迹地图覆盖层（走过的路）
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
/// - 简约模式：在纯黑底+极浅灰路网上，用纯净发光白色高亮显示已走过的路（越常走越粗越亮白）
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
            let glowWidth = CGFloat((isMinimalWhite ? 5.0 : 5.0) + heatNorm * (isMinimalWhite ? 8.0 : 9.5)) * ptScale
            let glowAlpha = CGFloat((isMinimalWhite ? 0.18 : 0.16) + heatNorm * 0.26)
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
            let coreWidth = CGFloat(2.2 + heatNorm * 4.4) * ptScale
            let coreAlpha = CGFloat((isMinimalWhite ? 0.78 : 0.72) + heatNorm * (isMinimalWhite ? 0.22 : 0.28))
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

/// 原生暗黑可交互轨迹热力图
/// - 地图风：暗黑静谧路网底图 + erik/hotpot 彩色发光热力轨迹
/// - 简约风：纯黑背景 + 极浅灰色未走过真实道路 + 纯白高亮已走过轨迹（无建筑/文字）
struct HeatmapMapView: UIViewRepresentable {
    @ObservedObject var trackManager: TrackManager
    @ObservedObject var roadManager: MinimalRoadNetworkManager
    @Binding var recenterTrigger: Int
    var isFullscreen: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(trackManager: trackManager, roadManager: roadManager)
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

            if trackManager.mapStyle == .minimalLines {
                roadManager.fetchRoadsIfNeeded(
                    around: displayCoord,
                    spanLatDelta: region.span.latitudeDelta
                )
            }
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

        // 当用户切到简约风时，立刻按当前地图视野拉取极浅灰道路线网
        if coordinator.lastStyle != trackManager.mapStyle && trackManager.mapStyle == .minimalLines {
            let center = mapView.region.center
            if abs(center.latitude) > 0.01 || abs(center.longitude) > 0.01 {
                roadManager.fetchRoadsIfNeeded(
                    around: center,
                    spanLatDelta: mapView.region.span.latitudeDelta
                )
            }
        }

        // 轨迹、配色、简约路网数据或背景风格变化时刷新覆盖层
        if coordinator.lastRenderVersion != trackManager.renderVersion
            || coordinator.lastStyle != trackManager.mapStyle
            || coordinator.lastRoadsVersion != roadManager.roadsVersion {
            coordinator.lastRenderVersion = trackManager.renderVersion
            coordinator.lastStyle = trackManager.mapStyle
            coordinator.lastRoadsVersion = roadManager.roadsVersion

            mapView.removeOverlays(mapView.overlays)

            let isMinimal = (trackManager.mapStyle == .minimalLines)
            if isMinimal {
                let hasVectorRoads = !roadManager.roads.isEmpty
                // 有矢量路网时用 100% 纯黑彻底隐去建筑和标注；拉取中/离线时用 0.72 暗黑纱兜底不黑屏
                let blackBackdrop = MinimalBlackBackdropOverlay(alpha: hasVectorRoads ? 1.0 : 0.72)
                mapView.addOverlay(blackBackdrop, level: .aboveLabels)

                // 中层：极浅灰色未走过真实道路线网
                if hasVectorRoads {
                    let roadOverlay = MinimalRoadNetworkOverlay(roads: roadManager.roads)
                    mapView.addOverlay(roadOverlay, level: .aboveLabels)
                }

                // 顶层：纯净白色已走过足迹轨迹（越常走越粗越亮白）
                if !trackManager.heatSegments.isEmpty {
                    let lineOverlay = TrackHeatmapOverlay(
                        segments: trackManager.heatSegments,
                        theme: trackManager.theme,
                        isMinimalWhite: true
                    )
                    mapView.addOverlay(lineOverlay, level: .aboveLabels)
                }
            } else {
                // 地图风：暗黑静谧底图 + erik/hotpot 彩色发光热力轨迹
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
        let trackManager: TrackManager
        let roadManager: MinimalRoadNetworkManager

        var hasCenteredOnce = false
        var lastRecenterTrigger = 0
        var lastRenderVersion = -1
        var lastRoadsVersion = -1
        var lastStyle: MapBackdropStyle? = nil

        init(trackManager: TrackManager, roadManager: MinimalRoadNetworkManager) {
            self.trackManager = trackManager
            self.roadManager = roadManager
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            guard trackManager.mapStyle == .minimalLines else { return }
            let center = mapView.region.center
            guard abs(center.latitude) > 0.01 || abs(center.longitude) > 0.01 else { return }
            roadManager.fetchRoadsIfNeeded(
                around: center,
                spanLatDelta: mapView.region.span.latitudeDelta
            )
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let blackOverlay = overlay as? MinimalBlackBackdropOverlay {
                return MinimalBlackBackdropRenderer(overlay: blackOverlay)
            }
            if let roadOverlay = overlay as? MinimalRoadNetworkOverlay {
                return MinimalRoadNetworkRenderer(overlay: roadOverlay)
            }
            if let heatOverlay = overlay as? TrackHeatmapOverlay {
                return TrackHeatmapRenderer(overlay: heatOverlay)
            }
            return MKOverlayRenderer(overlay: overlay)
        }
    }
}
