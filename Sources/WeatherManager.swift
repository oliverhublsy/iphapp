import Foundation
import CoreLocation
import SwiftUI
import UIKit

/// 天气视觉类别
enum WeatherKind: String, Codable, Equatable {
    case clearDay
    case clearNight
    case cloudy
    case fog
    case rain
    case snow
    case thunderstorm
    case unknown

    /// 将 WMO 标准天气码映射为视觉类别（兼容历史调用）
    static func from(wmoCode: Int, isDay: Bool) -> WeatherKind {
        switch wmoCode {
        case 0, 1:
            return isDay ? .clearDay : .clearNight
        case 2, 3:
            return .cloudy
        case 45, 48:
            return .fog
        case 51, 53, 55, 56, 57, 61, 63, 65, 66, 67, 80, 81, 82:
            return .rain
        case 71, 73, 75, 77, 85, 86:
            return .snow
        case 95, 96, 99:
            return .thunderstorm
        default:
            return isDay ? .clearDay : .clearNight
        }
    }

    /// 将高德天气中文描述映射为牧场视觉类别
    static func from(amapWeather text: String, isDay: Bool) -> WeatherKind {
        if text.contains("雷") {
            return .thunderstorm
        }
        if text.contains("雪") || text.contains("冰雹") || text.contains("冻") {
            return .snow
        }
        if text.contains("雨") {
            return .rain
        }
        if text.contains("雾") || text.contains("霾") || text.contains("沙") || text.contains("尘") {
            return .fog
        }
        if text.contains("云") || text.contains("阴") {
            return .cloudy
        }
        if text.contains("晴") {
            return isDay ? .clearDay : .clearNight
        }
        return isDay ? .clearDay : .clearNight
    }
}

/// 缓存的天气快照
struct WeatherSnapshot: Codable, Equatable {
    let temperatureCelsius: Double
    let kind: WeatherKind
    let updatedAt: Date

    var formattedTemperature: String {
        "\(Int(temperatureCelsius.rounded()))°C"
    }
}

/// 依赖 GPS 定位获取当前所在行政区（adcode），再通过高德天气 API 每 1 小时刷新对应位置天气
final class WeatherManager: NSObject, ObservableObject {
    @Published var snapshot: WeatherSnapshot?

    private let amapKey = "50edbbca1bd86b9289d7401d7589001d"
    private let defaultFallbackAdcode = "330106"
    private let cacheKey = "xiaoo_cached_weather_v1"
    private let adcodeCacheKey = "xiaoo_last_amap_adcode_v1"
    private let refreshInterval: TimeInterval = 3600 // 每间隔 1 小时刷新一次

    private let locationManager = CLLocationManager()
    private var hasStartedScheduler = false
    private var hasFetchedFreshThisLaunch = false
    private var isWaitingForAuthorization = false
    private var isFetching = false
    private var lastFetchAt: Date = .distantPast
    private var latestLocation: CLLocation?
    private var refreshTimer: Timer?
    private var foregroundObserver: NSObjectProtocol?

    override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyKilometer
        loadCachedSnapshot()
        if let cached = snapshot {
            lastFetchAt = cached.updatedAt
        }
        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshIfIntervalElapsed()
        }
    }

    deinit {
        refreshTimer?.invalidate()
        if let foregroundObserver {
            NotificationCenter.default.removeObserver(foregroundObserver)
        }
    }

    /// 启动时调用：请求单次 GPS 定位拉取当前位置的高德天气，并开启每 1 小时自动刷新
    func fetchOnceOnLaunch() {
        guard !hasStartedScheduler else {
            refreshIfIntervalElapsed()
            return
        }
        hasStartedScheduler = true
        requestLocationAndRefresh()
        startHourlyTimer()
    }

    /// 复用轨迹模块已获取的最新 GPS 坐标：记录最新位置，并在首次启动或超过 1 小时时刷新高德天气
    func fetchWeatherOnceIfNeeded(using location: CLLocation) {
        latestLocation = location
        if !hasFetchedFreshThisLaunch || Date().timeIntervalSince(lastFetchAt) >= refreshInterval {
            fetchWeather(for: location)
        }
    }

    private func startHourlyTimer() {
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: refreshInterval, repeats: true) { [weak self] _ in
            self?.requestLocationAndRefresh()
        }
    }

    private func refreshIfIntervalElapsed() {
        if !hasFetchedFreshThisLaunch || Date().timeIntervalSince(lastFetchAt) >= refreshInterval || snapshot == nil {
            requestLocationAndRefresh()
        }
    }

    /// 先尝试获取当前 GPS 位置，再反地理编码出高德 adcode 拉取对应位置天气；无定位权限时回退到上次 adcode
    private func requestLocationAndRefresh() {
        switch locationManager.authorizationStatus {
        case .notDetermined:
            isWaitingForAuthorization = true
            locationManager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            locationManager.requestLocation()
        case .denied, .restricted:
            fetchWeatherFromAmap(adcode: storedFallbackAdcode())
        @unknown default:
            fetchWeatherFromAmap(adcode: storedFallbackAdcode())
        }
    }

    private func storedFallbackAdcode() -> String {
        let saved = UserDefaults.standard.string(forKey: adcodeCacheKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return saved.isEmpty ? defaultFallbackAdcode : saved
    }

    private func fetchWeather(for location: CLLocation) {
        guard !isFetching else { return }
        isFetching = true

        let gcj = Self.wgs84ToGcj02(
            lat: location.coordinate.latitude,
            lon: location.coordinate.longitude
        )

        Task { @MainActor in
            defer { self.isFetching = false }
            let resolvedAdcode = await self.resolveAdcode(lon: gcj.lon, lat: gcj.lat) ?? self.storedFallbackAdcode()
            UserDefaults.standard.set(resolvedAdcode, forKey: self.adcodeCacheKey)
            await self.performAmapWeatherFetch(adcode: resolvedAdcode)
        }
    }

    private func fetchWeatherFromAmap(adcode: String) {
        guard !isFetching else { return }
        isFetching = true

        Task { @MainActor in
            defer { self.isFetching = false }
            await self.performAmapWeatherFetch(adcode: adcode)
        }
    }

    /// 调用高德逆地理编码 API，将当前 GPS 经纬度解析为所在区县的 adcode（如 330106）
    private func resolveAdcode(lon: Double, lat: Double) async -> String? {
        let urlString = String(
            format: "https://restapi.amap.com/v3/geocode/regeo?key=%@&location=%.6f,%.6f",
            amapKey,
            lon,
            lat
        )
        guard let url = URL(string: urlString) else { return nil }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            let decoded = try JSONDecoder().decode(AmapRegeoResponse.self, from: data)
            guard decoded.status == "1",
                  let adcode = decoded.regeocode?.addressComponent?.adcode,
                  !adcode.isEmpty else {
                return nil
            }
            return adcode
        } catch {
            return nil
        }
    }

    /// 调用高德天气预报 API（extensions=all）获取对应 adcode 的今日天气与温度
    @MainActor
    private func performAmapWeatherFetch(adcode: String) async {
        let urlString = "https://restapi.amap.com/v3/weather/weatherInfo?key=\(amapKey)&city=\(adcode)&extensions=all"
        guard let url = URL(string: urlString) else { return }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return
            }
            let decoded = try JSONDecoder().decode(AmapWeatherResponse.self, from: data)
            guard decoded.status == "1",
                  let today = decoded.forecasts?.first?.casts.first else {
                return
            }

            let hour = Calendar.current.component(.hour, from: Date())
            let isDay = (hour >= 6 && hour < 18)
            let weatherText = isDay ? today.dayweather : today.nightweather
            let rawTemp = isDay
                ? (today.daytemp_float ?? today.daytemp)
                : (today.nighttemp_float ?? today.nighttemp)
            let tempValue = Double(rawTemp) ?? Double(today.daytemp) ?? 0.0

            let kind = WeatherKind.from(amapWeather: weatherText, isDay: isDay)
            let now = Date()
            let fresh = WeatherSnapshot(
                temperatureCelsius: tempValue,
                kind: kind,
                updatedAt: now
            )
            self.hasFetchedFreshThisLaunch = true
            self.lastFetchAt = now
            withAnimation(.easeOut(duration: 0.35)) {
                self.snapshot = fresh
            }
            self.saveCachedSnapshot(fresh)
        } catch {
            // 网络失败时静默保留上次缓存，等待下次 1 小时间隔重试
        }
    }

    private func loadCachedSnapshot() {
        guard let data = UserDefaults.standard.data(forKey: cacheKey),
              let cached = try? JSONDecoder().decode(WeatherSnapshot.self, from: data) else {
            return
        }
        snapshot = cached
    }

    private func saveCachedSnapshot(_ item: WeatherSnapshot) {
        if let encoded = try? JSONEncoder().encode(item) {
            UserDefaults.standard.set(encoded, forKey: cacheKey)
        }
    }

    // MARK: - WGS-84 (iOS GPS) -> GCJ-02 (高德坐标) 轻量转换，确保跨区边界定位精准
    private static func wgs84ToGcj02(lat: Double, lon: Double) -> (lat: Double, lon: Double) {
        if lon < 72.004 || lon > 137.8347 || lat < 0.8293 || lat > 55.8271 {
            return (lat, lon)
        }
        let a = 6378245.0
        let ee = 0.00669342162296594323
        let pi = Double.pi

        let x = lon - 105.0
        let y = lat - 35.0

        var dLat = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * sqrt(abs(x))
        dLat += (20.0 * sin(6.0 * x * pi) + 20.0 * sin(2.0 * x * pi)) * 2.0 / 3.0
        dLat += (20.0 * sin(y * pi) + 40.0 * sin(y / 3.0 * pi)) * 2.0 / 3.0
        dLat += (160.0 * sin(y / 12.0 * pi) + 320.0 * sin(y * pi / 30.0)) * 2.0 / 3.0

        var dLon = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * sqrt(abs(x))
        dLon += (20.0 * sin(6.0 * x * pi) + 20.0 * sin(2.0 * x * pi)) * 2.0 / 3.0
        dLon += (20.0 * sin(x * pi) + 40.0 * sin(x / 3.0 * pi)) * 2.0 / 3.0
        dLon += (150.0 * sin(x / 12.0 * pi) + 300.0 * sin(x / 30.0 * pi)) * 2.0 / 3.0

        let radLat = lat / 180.0 * pi
        var magic = sin(radLat)
        magic = 1.0 - ee * magic * magic
        let sqrtMagic = sqrt(magic)
        dLat = (dLat * 180.0) / ((a * (1.0 - ee)) / (magic * sqrtMagic) * pi)
        dLon = (dLon * 180.0) / (a / sqrtMagic * cos(radLat) * pi)
        return (lat + dLat, lon + dLon)
    }
}

// MARK: - CLLocationManagerDelegate
extension WeatherManager: CLLocationManagerDelegate {
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard isWaitingForAuthorization else { return }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            isWaitingForAuthorization = false
            manager.requestLocation()
        case .denied, .restricted:
            isWaitingForAuthorization = false
            fetchWeatherFromAmap(adcode: storedFallbackAdcode())
        default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        latestLocation = loc
        fetchWeather(for: loc)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // 单次定位失败时优先复用轨迹模块最近坐标，否则回退上次已知 adcode
        if let loc = latestLocation {
            fetchWeather(for: loc)
        } else {
            fetchWeatherFromAmap(adcode: storedFallbackAdcode())
        }
    }
}

// MARK: - 高德逆地理编码 API 响应模型（兼容境外返回空数组 [] 的情况）
private struct AmapRegeoResponse: Decodable {
    struct Regeocode: Decodable {
        let addressComponent: AddressComponent?
    }

    struct AddressComponent: Decodable {
        let adcode: String?

        private enum CodingKeys: String, CodingKey {
            case adcode
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            adcode = try? container.decode(String.self, forKey: .adcode)
        }
    }

    let status: String
    let regeocode: Regeocode?
}

// MARK: - 高德天气预报 API（extensions=all）响应模型
private struct AmapWeatherResponse: Decodable {
    struct Forecast: Decodable {
        let city: String?
        let adcode: String?
        let reporttime: String?
        let casts: [Cast]
    }

    struct Cast: Decodable {
        let date: String
        let week: String
        let dayweather: String
        let nightweather: String
        let daytemp: String
        let nighttemp: String
        let daytemp_float: String?
        let nighttemp_float: String?
    }

    let status: String
    let forecasts: [Forecast]?
}
