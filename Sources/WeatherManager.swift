import Foundation
import CoreLocation
import SwiftUI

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

    /// 将 WMO 标准天气码映射为视觉类别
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

/// 仅在每次打开 App 时读取一次定位并拉取当前天气的轻量管理器（不持续占用 GPS）
final class WeatherManager: NSObject, ObservableObject {
    @Published var snapshot: WeatherSnapshot?

    private let locationManager = CLLocationManager()
    private let cacheKey = "xiaoo_cached_weather_v1"

    /// 保证本次 App 启动只读取一次定位与天气
    private var hasRequestedThisLaunch = false
    private var hasFetchedFreshWeatherThisLaunch = false
    private var isWaitingForAuthorization = false

    override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyKilometer
        loadCachedSnapshot()
    }

    /// 每次打开软件调用一次：申请权限并执行单次定位（requestLocation 拿完即停）
    func fetchOnceOnLaunch() {
        guard !hasRequestedThisLaunch else { return }
        hasRequestedThisLaunch = true

        switch locationManager.authorizationStatus {
        case .notDetermined:
            isWaitingForAuthorization = true
            locationManager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            locationManager.requestLocation()
        case .denied, .restricted:
            break
        @unknown default:
            break
        }
    }

    /// 复用地图已获取的定位坐标，确保本次启动必拉一次实时天气（避免两个定位器竞态）
    func fetchWeatherOnceIfNeeded(using location: CLLocation) {
        guard !hasFetchedFreshWeatherThisLaunch else { return }
        hasFetchedFreshWeatherThisLaunch = true
        fetchWeather(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
    }

    private func fetchWeather(latitude: Double, longitude: Double) {
        hasFetchedFreshWeatherThisLaunch = true
        let urlString = String(
            format: "https://api.open-meteo.com/v1/forecast?latitude=%.4f&longitude=%.4f&current=temperature_2m,weather_code,is_day&timezone=auto",
            latitude,
            longitude
        )
        guard let url = URL(string: urlString) else { return }

        Task {
            do {
                let (data, response) = try await URLSession.shared.data(from: url)
                guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                    return
                }
                let decoded = try JSONDecoder().decode(OpenMeteoResponse.self, from: data)
                let kind = WeatherKind.from(
                    wmoCode: decoded.current.weather_code,
                    isDay: decoded.current.is_day == 1
                )
                let fresh = WeatherSnapshot(
                    temperatureCelsius: decoded.current.temperature_2m,
                    kind: kind,
                    updatedAt: Date()
                )
                await MainActor.run {
                    withAnimation(.easeOut(duration: 0.35)) {
                        self.snapshot = fresh
                    }
                    self.saveCachedSnapshot(fresh)
                }
            } catch {
                // 网络失败时静默保留上次缓存或默认卡片背景，不影响主按钮使用
            }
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
        default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        fetchWeather(latitude: loc.coordinate.latitude, longitude: loc.coordinate.longitude)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // 单次定位偶发失败时保持默认样式或缓存，不弹窗打扰用户
    }
}

// MARK: - Open-Meteo 响应模型
private struct OpenMeteoResponse: Decodable {
    struct Current: Decodable {
        let temperature_2m: Double
        let weather_code: Int
        let is_day: Int
    }
    let current: Current
}
