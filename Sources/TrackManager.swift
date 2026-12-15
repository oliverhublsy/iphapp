import Foundation
import CoreLocation
import SwiftUI
import UIKit

/// 单个轨迹点（标准 WGS-84 坐标）
struct TrackPoint: Codable, Equatable {
    let lat: Double
    let lon: Double
    let timestamp: TimeInterval
}

/// 单条轨迹段（例如一次通勤/步行，或导入的一段 GPX）
struct TrackSession: Identifiable, Codable, Equatable {
    let id: UUID
    var startedAt: Date
    var points: [TrackPoint]

    init(id: UUID = UUID(), startedAt: Date = Date(), points: [TrackPoint] = []) {
        self.id = id
        self.startedAt = startedAt
        self.points = points
    }
}

/// 渲染用的热度线段（记录同一段路被走过的叠加次数）
struct HeatSegment {
    let start: CLLocationCoordinate2D
    let end: CLLocationCoordinate2D
    let heatCount: Int
}

/// 地图背景显示风格
enum MapBackdropStyle: String, CaseIterable, Identifiable, Codable {
    case detailedMap    // 当前暗黑地图风格（街道、路网、建筑等 + 彩色热力轨迹）
    case minimalLines   // 简约风格（纯黑底，隐藏建筑/地名，仅保留白色轨迹线路与当前位置）

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .detailedMap: return "地图风"
        case .minimalLines: return "简约风"
        }
    }

    var systemImage: String {
        switch self {
        case .detailedMap: return "map.fill"
        case .minimalLines: return "scribble.variable"
        }
    }
}

/// 直接参考 erik/hotpot (src/raster.rs) 的 4 套暗黑热力图配色方案
enum HeatmapTheme: String, CaseIterable, Identifiable, Codable {
    case orange
    case ember
    case glacier
    case blueRed

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .orange: return "熔岩橙"
        case .ember: return "烈焰紫"
        case .glacier: return "冰川蓝"
        case .blueRed: return "霓虹红"
        }
    }

    var previewColor: Color {
        switch self {
        case .orange: return Color(red: 0.99, green: 0.48, blue: 0.16)
        case .ember: return Color(red: 0.86, green: 0.15, blue: 0.47)
        case .glacier: return Color(red: 0.22, green: 0.74, blue: 0.97)
        case .blueRed: return Color(red: 0.99, green: 0.27, blue: 0.42)
        }
    }

    /// 根据同一段路走过的次数（heatCount），按 erik/hotpot 色带插值输出高饱和发光颜色
    func uiColor(forHeat count: Int) -> UIColor {
        // 使用对数压缩，让 1 次、3 次、10 次、30+ 次都有明显视觉阶梯
        let t = min(1.0, max(0.0, log(Double(max(1, count))) / log(25.0)))
        switch self {
        case .orange:
            // hotpot ORANGE: #FC4A1A -> #F7B733 -> #FDEDCE
            return interpolate(
                t: t,
                stops: [
                    (0.0, (0.88, 0.24, 0.08)),
                    (0.45, (0.99, 0.46, 0.12)),
                    (0.80, (0.97, 0.75, 0.22)),
                    (1.0, (1.00, 0.94, 0.82))
                ]
            )
        case .ember:
            // hotpot EMBER: #7C1D6F -> #DB2777 -> #FB923C -> #FEF08A
            return interpolate(
                t: t,
                stops: [
                    (0.0, (0.49, 0.11, 0.44)),
                    (0.40, (0.86, 0.15, 0.47)),
                    (0.75, (0.98, 0.57, 0.24)),
                    (1.0, (1.00, 0.94, 0.54))
                ]
            )
        case .glacier:
            // hotpot GLACIER: #1E40AF -> #38BDF8 -> #A5F3FC -> #F0FDFF
            return interpolate(
                t: t,
                stops: [
                    (0.0, (0.12, 0.28, 0.72)),
                    (0.42, (0.22, 0.74, 0.97)),
                    (0.78, (0.65, 0.95, 0.99)),
                    (1.0, (0.94, 0.99, 1.00))
                ]
            )
        case .blueRed:
            // hotpot BLUE_RED: #3F5EFB -> #FC466B -> #FFFFFF
            return interpolate(
                t: t,
                stops: [
                    (0.0, (0.25, 0.37, 0.98)),
                    (0.55, (0.99, 0.27, 0.42)),
                    (1.0, (1.00, 0.92, 0.95))
                ]
            )
        }
    }

    private func interpolate(t: Double, stops: [(Double, (Double, Double, Double))]) -> UIColor {
        guard let first = stops.first, let last = stops.last else { return .orange }
        if t <= first.0 {
            return UIColor(red: first.1.0, green: first.1.1, blue: first.1.2, alpha: 1)
        }
        if t >= last.0 {
            return UIColor(red: last.1.0, green: last.1.1, blue: last.1.2, alpha: 1)
        }
        for i in 0..<(stops.count - 1) {
            let a = stops[i]
            let b = stops[i + 1]
            if t >= a.0 && t <= b.0 {
                let frac = (t - a.0) / max(b.0 - a.0, 0.0001)
                let r = a.1.0 + (b.1.0 - a.1.0) * frac
                let g = a.1.1 + (b.1.1 - a.1.1) * frac
                let bl = a.1.2 + (b.1.2 - a.1.2) * frac
                return UIColor(red: r, green: g, blue: bl, alpha: 1)
            }
        }
        return .orange
    }
}

/// 个人足迹记录、GPX 导入、空间热度统计与持久化管理器
final class TrackManager: NSObject, ObservableObject {
    @Published var sessions: [TrackSession] = []
    @Published var heatSegments: [HeatSegment] = []
    @Published var renderVersion: Int = 0
    @Published var currentLocation: CLLocation?
    @Published var isRecording: Bool = true
    @Published var totalDistanceMeters: Double = 0
    @Published var totalPointCount: Int = 0
    @Published var statusToast: String?

    @AppStorage("heatmap_theme_v1") var themeRawValue: String = HeatmapTheme.orange.rawValue
    @AppStorage("map_backdrop_style_v1") var mapStyleRawValue: String = MapBackdropStyle.detailedMap.rawValue

    var theme: HeatmapTheme {
        get { HeatmapTheme(rawValue: themeRawValue) ?? .orange }
        set {
            themeRawValue = newValue.rawValue
            renderVersion += 1
            objectWillChange.send()
        }
    }

    var mapStyle: MapBackdropStyle {
        get { MapBackdropStyle(rawValue: mapStyleRawValue) ?? .detailedMap }
        set {
            mapStyleRawValue = newValue.rawValue
            renderVersion += 1
            objectWillChange.send()
        }
    }

    private let locationManager = CLLocationManager()
    private var activeSessionID: UUID?
    private var lastRecordedLocation: CLLocation?
    private var lastSaveTime: Date = .distantPast

    private var storageURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return docs.appendingPathComponent("xiaoo_tracks_v1.json")
    }

    override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.distanceFilter = 10 // 每移动 10 米记录一个点，既平滑又省电
        locationManager.activityType = .fitness
        locationManager.pausesLocationUpdatesAutomatically = true
        loadTracks()
    }

    /// 进入首页时启动位置展示与足迹记录
    func startIfNeeded() {
        switch locationManager.authorizationStatus {
        case .notDetermined:
            locationManager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            if isRecording {
                enableTracking()
            } else {
                locationManager.requestLocation()
            }
        default:
            break
        }
    }

    func toggleRecording() {
        isRecording.toggle()
        if isRecording {
            enableTracking()
            showToast("已开始记录轨迹")
        } else {
            locationManager.stopUpdatingLocation()
            activeSessionID = nil
            saveTracks(force: true)
            showToast("已暂停记录")
        }
    }

    func cycleTheme() {
        let all = HeatmapTheme.allCases
        let currentIdx = all.firstIndex(of: theme) ?? 0
        let next = all[(currentIdx + 1) % all.count]
        theme = next
        showToast("配色：\(next.displayName)")
    }

    func toggleMapStyle() {
        let next: MapBackdropStyle = (mapStyle == .detailedMap) ? .minimalLines : .detailedMap
        mapStyle = next
        showToast(next == .minimalLines ? "已切换为简约白线风格" : "已切换为暗黑地图风格")
    }

    func clearAllTracks() {
        sessions = []
        activeSessionID = nil
        lastRecordedLocation = nil
        rebuildHeatmap()
        saveTracks(force: true)
        showToast("已清空历史轨迹")
    }

    func applyBackup(
        sessions importedSessions: [TrackSession],
        theme importedTheme: HeatmapTheme?,
        mapStyle importedMapStyle: MapBackdropStyle?,
        merge: Bool
    ) {
        if merge {
            let existingIDs = Set(sessions.map(\.id))
            let newSessions = importedSessions.filter { !existingIDs.contains($0.id) }
            sessions.append(contentsOf: newSessions)
        } else {
            sessions = importedSessions
            activeSessionID = nil
            lastRecordedLocation = nil
        }
        if let importedTheme {
            theme = importedTheme
        }
        if let importedMapStyle {
            mapStyle = importedMapStyle
        }
        rebuildHeatmap()
        saveTracks(force: true)
    }

    /// 导入标准 GPX 文件（参考 erik/derive）
    func importGPX(from url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing { url.stopAccessingSecurityScopedResource() }
        }

        guard let data = try? Data(contentsOf: url) else {
            showToast("读取 GPX 文件失败")
            return
        }

        let imported = GPXTrackParser.parse(data: data)
        guard !imported.isEmpty else {
            showToast("未在文件中找到有效轨迹点")
            return
        }

        let addedPoints = imported.reduce(0) { $0 + $1.points.count }
        sessions.append(contentsOf: imported)
        rebuildHeatmap()
        saveTracks(force: true)
        showToast("已导入 \(imported.count) 段轨迹（\(addedPoints) 点）")
    }

    private func enableTracking() {
        if locationManager.authorizationStatus == .authorizedAlways {
            locationManager.allowsBackgroundLocationUpdates = true
        }
        locationManager.startUpdatingLocation()
    }

    private func appendLocation(_ loc: CLLocation) {
        // 过滤明显漂移点（精度太差或无效）
        guard loc.horizontalAccuracy > 0, loc.horizontalAccuracy <= 65 else { return }

        if let prev = lastRecordedLocation {
            let dist = loc.distance(from: prev)
            if dist < 8 { return }
            // 如果相邻两点距离过大（超过 800 米，比如地铁出来或换了城市），自动断开新建一段轨迹，避免画穿城直线
            if dist > 800 {
                activeSessionID = nil
            }
        }

        let point = TrackPoint(
            lat: loc.coordinate.latitude,
            lon: loc.coordinate.longitude,
            timestamp: loc.timestamp.timeIntervalSince1970
        )

        if let sid = activeSessionID, let idx = sessions.firstIndex(where: { $0.id == sid }) {
            sessions[idx].points.append(point)
        } else {
            let newSession = TrackSession(startedAt: loc.timestamp, points: [point])
            activeSessionID = newSession.id
            sessions.append(newSession)
        }

        lastRecordedLocation = loc
        rebuildHeatmap()
        saveTracks(force: false)
    }

    /// 空间网格热度统计：统计同一路段经过次数，走得越多 heatCount 越高（越粗越亮）
    private func rebuildHeatmap() {
        struct SegmentKey: Hashable {
            let ax: Int
            let ay: Int
            let bx: Int
            let by: Int
        }

        // 约 22 米网格量化，使同一条马路来回多次走过能精准叠加热度
        let gridScale = 4500.0
        var counts: [SegmentKey: Int] = [:]
        var rawSegments: [(CLLocationCoordinate2D, CLLocationCoordinate2D, SegmentKey)] = []

        var distanceSum: Double = 0
        var pointSum = 0

        for session in sessions {
            let pts = session.points
            pointSum += pts.count
            guard pts.count >= 2 else { continue }

            for i in 0..<(pts.count - 1) {
                let p1 = pts[i]
                let p2 = pts[i + 1]

                let l1 = CLLocation(latitude: p1.lat, longitude: p1.lon)
                let l2 = CLLocation(latitude: p2.lat, longitude: p2.lon)
                let d = l1.distance(from: l2)
                if d > 1500 { continue } // 忽略异常断层跳点
                distanceSum += d

                // 转换为适配 Apple 中国底图的坐标（海外不变，中国大陆自动 WGS-84 -> GCJ-02 对齐道路）
                let c1 = ChinaCoordConverter.toMapDisplayCoordinate(lat: p1.lat, lon: p1.lon)
                let c2 = ChinaCoordConverter.toMapDisplayCoordinate(lat: p2.lat, lon: p2.lon)

                let x1 = Int((c1.latitude * gridScale).rounded())
                let y1 = Int((c1.longitude * gridScale).rounded())
                let x2 = Int((c2.latitude * gridScale).rounded())
                let y2 = Int((c2.longitude * gridScale).rounded())

                // 无向边键：往返同一段路也累加同一热度
                let key: SegmentKey
                if (x1 < x2) || (x1 == x2 && y1 <= y2) {
                    key = SegmentKey(ax: x1, ay: y1, bx: x2, by: y2)
                } else {
                    key = SegmentKey(ax: x2, ay: y2, bx: x1, by: y1)
                }
                counts[key, default: 0] += 1
                rawSegments.append((c1, c2, key))
            }
        }

        // 按热度从小到大排序，渲染时高热度发光粗线覆盖在最上层
        let built = rawSegments.map { seg in
            HeatSegment(start: seg.0, end: seg.1, heatCount: counts[seg.2] ?? 1)
        }.sorted { $0.heatCount < $1.heatCount }

        heatSegments = built
        totalDistanceMeters = distanceSum
        totalPointCount = pointSum
        renderVersion += 1
    }

    private func loadTracks() {
        guard let data = try? Data(contentsOf: storageURL),
              let decoded = try? JSONDecoder().decode([TrackSession].self, from: data) else {
            return
        }
        sessions = decoded
        rebuildHeatmap()
    }

    private func saveTracks(force: Bool) {
        let now = Date()
        if !force && now.timeIntervalSince(lastSaveTime) < 12 {
            return
        }
        lastSaveTime = now
        let snapshot = sessions
        let url = storageURL
        DispatchQueue.global(qos: .utility).async {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    private func showToast(_ text: String) {
        withAnimation(.easeOut(duration: 0.2)) {
            statusToast = text
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
            if self?.statusToast == text {
                withAnimation(.easeOut(duration: 0.25)) {
                    self?.statusToast = nil
                }
            }
        }
    }
}

// MARK: - CLLocationManagerDelegate
extension TrackManager: CLLocationManagerDelegate {
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            if isRecording {
                enableTracking()
            } else {
                manager.requestLocation()
            }
        default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        for loc in locations {
            currentLocation = loc
            if isRecording {
                appendLocation(loc)
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // 定位偶发失败静默处理
    }
}

// MARK: - 轻量 GPX 解析器（兼容运动手表/行者/Strava/两步路导出的标准 .gpx）
private final class GPXTrackParser: NSObject, XMLParserDelegate {
    private var sessions: [TrackSession] = []
    private var currentPoints: [TrackPoint] = []
    private var currentLat: Double?
    private var currentLon: Double?

    static func parse(data: Data) -> [TrackSession] {
        let parser = GPXTrackParser()
        let xml = XMLParser(data: data)
        xml.delegate = parser
        xml.parse()
        if !parser.currentPoints.isEmpty {
            parser.sessions.append(TrackSession(startedAt: Date(), points: parser.currentPoints))
        }
        return parser.sessions
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let tag = elementName.lowercased()
        if tag == "trkseg" {
            if !currentPoints.isEmpty {
                sessions.append(TrackSession(startedAt: Date(), points: currentPoints))
                currentPoints = []
            }
        } else if tag == "trkpt" || tag == "rtept" {
            if let latStr = attributeDict["lat"], let lonStr = attributeDict["lon"],
               let lat = Double(latStr), let lon = Double(lonStr) {
                currentLat = lat
                currentLon = lon
            }
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let tag = elementName.lowercased()
        if tag == "trkpt" || tag == "rtept" {
            if let lat = currentLat, let lon = currentLon {
                currentPoints.append(TrackPoint(lat: lat, lon: lon, timestamp: Date().timeIntervalSince1970))
            }
            currentLat = nil
            currentLon = nil
        } else if tag == "trkseg" {
            if !currentPoints.isEmpty {
                sessions.append(TrackSession(startedAt: Date(), points: currentPoints))
                currentPoints = []
            }
        }
    }
}

// MARK: - 中国大陆 WGS-84 -> GCJ-02 坐标转换（让轨迹线与 Apple 中国底图道路精准贴合）
enum ChinaCoordConverter {
    static func toMapDisplayCoordinate(lat: Double, lon: Double) -> CLLocationCoordinate2D {
        if isOutOfChina(lat: lat, lon: lon) {
            return CLLocationCoordinate2D(latitude: lat, longitude: lon)
        }
        var dLat = transformLat(x: lon - 105.0, y: lat - 35.0)
        var dLon = transformLon(x: lon - 105.0, y: lat - 35.0)
        let radLat = lat / 180.0 * .pi
        var magic = sin(radLat)
        magic = 1 - 0.00669342162296594323 * magic * magic
        let sqrtMagic = sqrt(magic)
        let a = 6378245.0
        let ee = 0.00669342162296594323
        dLat = (dLat * 180.0) / ((a * (1 - ee)) / (magic * sqrtMagic) * .pi)
        dLon = (dLon * 180.0) / (a / sqrtMagic * cos(radLat) * .pi)
        return CLLocationCoordinate2D(latitude: lat + dLat, longitude: lon + dLon)
    }

    private static func isOutOfChina(lat: Double, lon: Double) -> Bool {
        lon < 72.004 || lon > 137.8347 || lat < 0.8293 || lat > 55.8271
    }

    private static func transformLat(x: Double, y: Double) -> Double {
        var ret = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * .pi) + 20.0 * sin(2.0 * x * .pi)) * 2.0 / 3.0
        ret += (20.0 * sin(y * .pi) + 40.0 * sin(y / 3.0 * .pi)) * 2.0 / 3.0
        ret += (160.0 * sin(y / 12.0 * .pi) + 320.0 * sin(y * .pi / 30.0)) * 2.0 / 3.0
        return ret
    }

    private static func transformLon(x: Double, y: Double) -> Double {
        var ret = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * .pi) + 20.0 * sin(2.0 * x * .pi)) * 2.0 / 3.0
        ret += (20.0 * sin(x * .pi) + 40.0 * sin(x / 3.0 * .pi)) * 2.0 / 3.0
        ret += (150.0 * sin(x / 12.0 * .pi) + 300.0 * sin(x / 30.0 * .pi)) * 2.0 / 3.0
        return ret
    }
}
