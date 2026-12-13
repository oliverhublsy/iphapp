import Foundation
import CoreLocation
import MapKit

/// 简约风矢量道路条目（已转换为适配苹果中国底图的坐标）
struct MinimalRoadWay: Codable, Identifiable {
    /// 道路等级：0=主干道/高速，1=次干道/支路，2=社区街道/步行道
    let id: Int64
    let tier: Int
    let coords: [RoadCoord]

    struct RoadCoord: Codable {
        let lat: Double
        let lon: Double
    }
}

/// 负责在「简约风」下按当前视野拉取周边真实矢量道路（无建筑、无标注）并本地缓存
final class MinimalRoadNetworkManager: ObservableObject {
    @Published var roads: [MinimalRoadWay] = []
    @Published var roadsVersion: Int = 0
    @Published var isLoading: Bool = false

    private var roadDict: [Int64: MinimalRoadWay] = [:]
    private var fetchedCenters: [CLLocation] = []
    private var activeTask: Task<Void, Never>?

    private let endpoints = [
        "https://overpass-api.de/api/interpreter",
        "https://overpass.kumi.systems/api/interpreter",
        "https://maps.mail.ru/osm/tools/overpass/api/interpreter"
    ]

    private var cacheURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return docs.appendingPathComponent("xiaoo_minimal_roads_v1.json")
    }

    init() {
        loadCache()
    }

    /// 当用户进入简约风或拖动地图到新区域时，按需静默拉取周边道路线网
    func fetchRoadsIfNeeded(around displayCenter: CLLocationCoordinate2D, spanLatDelta: Double) {
        // 缩放太远（城市/省级全景）时不拉细碎街道，避免超时
        guard spanLatDelta > 0, spanLatDelta <= 0.25 else { return }

        let targetLoc = CLLocation(latitude: displayCenter.latitude, longitude: displayCenter.longitude)
        // 若周边 900 米内已拉取过则直接复用缓存，不重复请求
        if fetchedCenters.contains(where: { $0.distance(from: targetLoc) < 900 }) {
            return
        }
        guard !isLoading else { return }

        fetchedCenters.append(targetLoc)
        isLoading = true

        // 覆盖约 2.2km 半径（略微放宽边界，自动兼容 GCJ-02 与 WGS-84 约 500m 偏移）
        let padLat = min(max(spanLatDelta * 0.85, 0.014), 0.028)
        let padLon = padLat * 1.15
        let south = displayCenter.latitude - padLat
        let north = displayCenter.latitude + padLat
        let west = displayCenter.longitude - padLon
        let east = displayCenter.longitude + padLon

        // 缩得较远时仅拉主干道与次干道，近景时拉含社区道路的完整路网
        let highwayRegex = spanLatDelta > 0.06
            ? "^(motorway|trunk|primary|secondary|tertiary)$"
            : "^(motorway|trunk|primary|secondary|tertiary|unclassified|residential|living_street|pedestrian|service|footway|cycleway)$"

        let query = """
        [out:json][timeout:10];
        way["highway"~"\(highwayRegex)"](\(String(format: "%.5f,%.5f,%.5f,%.5f", south, west, north, east)));
        out geom;
        """

        activeTask?.cancel()
        activeTask = Task { [weak self] in
            guard let self else { return }
            let fetched = await self.requestFromMirrors(query: query)
            await MainActor.run {
                self.isLoading = false
                if let ways = fetched, !ways.isEmpty {
                    self.merge(ways: ways)
                } else {
                    // 失败时移除本次记录，允许下次再试
                    if !self.fetchedCenters.isEmpty {
                        self.fetchedCenters.removeLast()
                    }
                }
            }
        }
    }

    private func requestFromMirrors(query: String) async -> [MinimalRoadWay]? {
        var components = URLComponents()
        components.queryItems = [URLQueryItem(name: "data", value: query)]
        guard let body = components.percentEncodedQuery?.data(using: .utf8) else { return nil }

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 9
        config.timeoutIntervalForResource = 12
        let session = URLSession(configuration: config)

        for endpoint in endpoints {
            if Task.isCancelled { return nil }
            guard let url = URL(string: endpoint) else { continue }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.httpBody = body
            req.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
            req.setValue("XiaoO-iOS/1.0", forHTTPHeaderField: "User-Agent")

            do {
                let (data, response) = try await session.data(for: req)
                guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                    continue
                }
                let decoded = try JSONDecoder().decode(OverpassResponse.self, from: data)
                let parsed: [MinimalRoadWay] = decoded.elements.compactMap { el in
                    guard let geom = el.geometry, geom.count >= 2 else { return nil }
                    let highway = el.tags?["highway"] ?? ""
                    let tier = Self.tier(for: highway)
                    let converted = geom.map { pt -> MinimalRoadWay.RoadCoord in
                        let c = ChinaCoordConverter.toMapDisplayCoordinate(lat: pt.lat, lon: pt.lon)
                        return MinimalRoadWay.RoadCoord(lat: c.latitude, lon: c.longitude)
                    }
                    return MinimalRoadWay(id: el.id, tier: tier, coords: converted)
                }
                if !parsed.isEmpty {
                    return parsed
                }
            } catch {
                continue
            }
        }
        return nil
    }

    private func merge(ways: [MinimalRoadWay]) {
        for way in ways {
            roadDict[way.id] = way
        }
        // 控制上限，保持 120Hz 渲染流畅
        if roadDict.count > 2600 {
            let trimmed = Array(roadDict.values.sorted { $0.tier < $1.tier }.prefix(2400))
            roadDict = Dictionary(uniqueKeysWithValues: trimmed.map { ($0.id, $0) })
        }
        // 按等级从低到高排序，让主干道压在细支路之上
        roads = roadDict.values.sorted { $0.tier > $1.tier }
        roadsVersion += 1
        saveCache()
    }

    private static func tier(for highway: String) -> Int {
        switch highway {
        case "motorway", "trunk", "primary", "motorway_link", "trunk_link", "primary_link":
            return 0
        case "secondary", "tertiary", "secondary_link", "tertiary_link":
            return 1
        default:
            return 2
        }
    }

    private func loadCache() {
        guard let data = try? Data(contentsOf: cacheURL),
              let cached = try? JSONDecoder().decode([MinimalRoadWay].self, from: data) else {
            return
        }
        for w in cached {
            roadDict[w.id] = w
        }
        roads = cached.sorted { $0.tier > $1.tier }
        roadsVersion += 1
    }

    private func saveCache() {
        let snapshot = roads
        let url = cacheURL
        DispatchQueue.global(qos: .utility).async {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }
}

private struct OverpassResponse: Decodable {
    struct Element: Decodable {
        struct Point: Decodable {
            let lat: Double
            let lon: Double
        }
        let id: Int64
        let tags: [String: String]?
        let geometry: [Point]?
    }
    let elements: [Element]
}
