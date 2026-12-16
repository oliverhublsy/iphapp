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

/// 通过高德天气 API 定时（每 1 小时）刷新今日天气的轻量管理器
final class WeatherManager: NSObject, ObservableObject {
    @Published var snapshot: WeatherSnapshot?

    private let amapWeatherURLString = "https://restapi.amap.com/v3/weather/weatherInfo?key=50edbbca1bd86b9289d7401d7589001d&city=330106&extensions=all"
    private let cacheKey = "xiaoo_cached_weather_v1"
    private let refreshInterval: TimeInterval = 3600 // 每间隔 1 小时刷新一次

    private var hasStartedScheduler = false
    private var isFetching = false
    private var lastFetchAt: Date = .distantPast
    private var refreshTimer: Timer?
    private var foregroundObserver: NSObjectProtocol?

    override init() {
        super.init()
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

    /// 启动时调用：立即拉取一次高德天气，并开启每小时自动刷新定时器
    func fetchOnceOnLaunch() {
        guard !hasStartedScheduler else {
            refreshIfIntervalElapsed()
            return
        }
        hasStartedScheduler = true
        fetchWeatherFromAmap()
        startHourlyTimer()
    }

    /// 兼容旧调用入口（高德 API 已指定城市，不再依赖 GPS 坐标，仅按 1 小时间隔检查刷新）
    func fetchWeatherOnceIfNeeded(using location: CLLocation) {
        refreshIfIntervalElapsed()
    }

    private func startHourlyTimer() {
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: refreshInterval, repeats: true) { [weak self] _ in
            self?.fetchWeatherFromAmap()
        }
    }

    private func refreshIfIntervalElapsed() {
        if Date().timeIntervalSince(lastFetchAt) >= refreshInterval || snapshot == nil {
            fetchWeatherFromAmap()
        }
    }

    func fetchWeatherFromAmap() {
        guard !isFetching, let url = URL(string: amapWeatherURLString) else { return }
        isFetching = true

        Task { @MainActor in
            defer { self.isFetching = false }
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
                self.lastFetchAt = now
                withAnimation(.easeOut(duration: 0.35)) {
                    self.snapshot = fresh
                }
                self.saveCachedSnapshot(fresh)
            } catch {
                // 网络失败时静默保留上次缓存，等待下次 1 小时间隔重试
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
