import CoreLocation
import Foundation
import Photos
import SwiftUI
import UIKit

/// 线程安全传输取消句柄：暂停同步时可立即切断所有并发 URLSession / PhotoKit 导出 / 地理编码
final class ActiveTransferHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var activeTasks: Set<URLSessionTask> = []
    private var activePhotoRequestIDs: Set<PHAssetResourceDataRequestID> = []
    private var activeGeocoders: Set<CLGeocoder> = []

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func addTask(_ task: URLSessionTask) {
        let shouldCancelNow: Bool
        lock.lock()
        shouldCancelNow = cancelled
        if !shouldCancelNow {
            activeTasks.insert(task)
        }
        lock.unlock()
        if shouldCancelNow {
            task.cancel()
        }
    }

    func removeTask(_ task: URLSessionTask) {
        lock.lock()
        activeTasks.remove(task)
        lock.unlock()
    }

    func addPhotoRequestID(_ reqID: PHAssetResourceDataRequestID) {
        let shouldCancelNow: Bool
        lock.lock()
        shouldCancelNow = cancelled
        if !shouldCancelNow {
            activePhotoRequestIDs.insert(reqID)
        }
        lock.unlock()
        if shouldCancelNow {
            PHAssetResourceManager.default().cancelDataRequest(reqID)
        }
    }

    func removePhotoRequestID(_ reqID: PHAssetResourceDataRequestID) {
        lock.lock()
        activePhotoRequestIDs.remove(reqID)
        lock.unlock()
    }

    func addGeocoder(_ geocoder: CLGeocoder) {
        let shouldCancelNow: Bool
        lock.lock()
        shouldCancelNow = cancelled
        if !shouldCancelNow {
            activeGeocoders.insert(geocoder)
        }
        lock.unlock()
        if shouldCancelNow {
            geocoder.cancelGeocode()
        }
    }

    func removeGeocoder(_ geocoder: CLGeocoder) {
        lock.lock()
        activeGeocoders.remove(geocoder)
        lock.unlock()
    }

    func cancelAll() {
        lock.lock()
        cancelled = true
        let tasks = Array(activeTasks)
        let reqIDs = Array(activePhotoRequestIDs)
        let geos = Array(activeGeocoders)
        activeTasks.removeAll()
        activePhotoRequestIDs.removeAll()
        activeGeocoders.removeAll()
        lock.unlock()

        for task in tasks {
            task.cancel()
        }
        for reqID in reqIDs {
            PHAssetResourceManager.default().cancelDataRequest(reqID)
        }
        for geo in geos {
            geo.cancelGeocode()
        }
    }
}

private final class ChunkProgressTracker: @unchecked Sendable {
    private let lock = NSLock()
    private let startedAt: Date
    private var completedBytes: Int64
    private var sessionUploadedBytes: Int64 = 0

    init(initialCompletedBytes: Int64) {
        self.startedAt = Date()
        self.completedBytes = max(0, initialCompletedBytes)
    }

    func addCompleted(delta: Int64, countedInSession: Bool) -> (done: Int64, speed: Double) {
        lock.lock()
        let safeDelta = max(0, delta)
        completedBytes += safeDelta
        if countedInSession {
            sessionUploadedBytes += safeDelta
        }
        let done = completedBytes
        let elapsed = max(0.05, Date().timeIntervalSince(startedAt))
        let speed = Double(sessionUploadedBytes) / elapsed
        lock.unlock()
        return (done, speed)
    }
}

private struct ChunkDescriptor: Sendable {
    let index: Int
    let offset: Int64
    let length: Int
}

private struct ChunkInitPayload: Encodable {
    let orig_name: String
    let asset_id: String
    let media_type: String
    let taken_at: String
    let width: Int
    let height: Int
    let duration: Double
    let size: Int64
    let sha256: String
    let visibility: String
    let device_name: String
    let latitude: Double?
    let longitude: Double?
    let altitude: Double?
    let location_name: String
    let camera_make: String
    let camera_model: String
    let lens_model: String
    let exif_json: String
    let live_video_name: String
    let live_video_size: Int64
    let live_video_sha256: String
    let thumb_b64: String?
}

private struct ChunkInitResponse: Decodable {
    let status: String
    let upload_id: String?
    let received_bytes: Int64?
    let live_received_bytes: Int64?
    let received_chunks: [Int]?
    let live_received_chunks: [Int]?
    let thumb_received: Bool?
    let verified: Bool?
    let sha256: String?
    let size: Int64?
    let photo: RemotePhotoItem?
}

private struct ChunkAckResponse: Decodable {
    let ok: Bool
    let part: String
    let received_bytes: Int64
    let index: Int?
    let written: Int64?
}

enum PhotoAPIError: LocalizedError {
    case invalidURL
    case unauthorized
    case forbidden(String)
    case serverError(String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "服务器地址格式无效"
        case .unauthorized: return "登录已过期，请重新登录"
        case .forbidden(let msg): return msg
        case .serverError(let msg): return msg
        case .invalidResponse: return "服务器响应异常"
        }
    }
}

/// 家庭相册只读客户端（不包含任何删除或编辑 NAS 原文件的接口）
@MainActor
final class PhotoAPIClient: ObservableObject {
    static let shared = PhotoAPIClient()

    static let publicDomainURL = "https://nas.op0527.asia"
    static let mdnsDefaultURL = "http://orangepizero3.local:8090"

    private static let urlKey = "xiaoo_photo_server_url_v1"
    private static let lastLanURLKey = "xiaoo_photo_last_lan_url_v1"
    private static let tokenKey = "xiaoo_photo_token_v1"
    private static let userKey = "xiaoo_photo_user_v1"

    @Published var serverURL: String {
        didSet {
            UserDefaults.standard.set(serverURL, forKey: Self.urlKey)
            invalidateRouteCache()
        }
    }
    @Published var token: String {
        didSet {
            UserDefaults.standard.set(token, forKey: Self.tokenKey)
            isAuthenticated = !token.isEmpty
        }
    }
    @Published var currentUser: FamilyUser? {
        didSet {
            if let user = currentUser, let data = try? JSONEncoder().encode(user) {
                UserDefaults.standard.set(data, forKey: Self.userKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.userKey)
            }
        }
    }
    @Published var isAuthenticated: Bool
    @Published var isBusy: Bool = false
    @Published var isProbingLAN: Bool = false
    @Published var policy: ServerPolicy = .readOnlyDefault
    @Published var storageSummary: StorageSummary? {
        didSet {
            if let st = storageSummary, !st.ip.isEmpty, Self.isPrivateHost(st.ip) {
                lastKnownLanURL = "http://\(st.ip):\(st.port)"
            }
        }
    }
    @Published var activeTransferRoute: String = ""
    @Published var lastError: String?

    private var lastKnownLanURL: String? {
        get { UserDefaults.standard.string(forKey: Self.lastLanURLKey) }
        set {
            if let newValue, !newValue.isEmpty {
                UserDefaults.standard.set(newValue, forKey: Self.lastLanURLKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.lastLanURLKey)
            }
        }
    }

    private let session: URLSession
    private let lanSession: URLSession
    private let transferSession: URLSession
    private let probeSession: URLSession
    private var cachedFastBaseURL: String?
    private var cachedFastCheckedAt: Date = .distantPast

    init() {
        let savedURL = UserDefaults.standard.string(forKey: Self.urlKey) ?? Self.publicDomainURL
        let savedToken = UserDefaults.standard.string(forKey: Self.tokenKey) ?? ""
        self.serverURL = savedURL.isEmpty ? Self.publicDomainURL : savedURL
        self.token = savedToken
        self.isAuthenticated = !savedToken.isEmpty
        if let data = UserDefaults.standard.data(forKey: Self.userKey),
           let decoded = try? JSONDecoder().decode(FamilyUser.self, from: data) {
            self.currentUser = decoded
        } else {
            self.currentUser = nil
        }

        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 600
        self.session = URLSession(configuration: cfg)

        let lanCfg = URLSessionConfiguration.default
        lanCfg.timeoutIntervalForRequest = 4.5
        lanCfg.timeoutIntervalForResource = 15
        lanCfg.waitsForConnectivity = false
        self.lanSession = URLSession(configuration: lanCfg)

        let transferCfg = URLSessionConfiguration.default
        transferCfg.timeoutIntervalForRequest = 180
        transferCfg.timeoutIntervalForResource = 1800
        transferCfg.waitsForConnectivity = true
        transferCfg.httpMaximumConnectionsPerHost = 8
        self.transferSession = URLSession(configuration: transferCfg)

        let probeCfg = URLSessionConfiguration.ephemeral
        probeCfg.timeoutIntervalForRequest = 2.2
        probeCfg.timeoutIntervalForResource = 2.5
        probeCfg.waitsForConnectivity = false
        self.probeSession = URLSession(configuration: probeCfg)
    }

    var isSuperAdmin: Bool {
        currentUser?.isSuperAdmin == true
    }

    var normalizedBaseURL: String {
        serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private func invalidateRouteCache() {
        cachedFastBaseURL = nil
        cachedFastCheckedAt = .distantPast
    }

    private static func isPrivateHost(_ host: String) -> Bool {
        let h = host.lowercased()
        return h.hasPrefix("192.168.") || h.hasPrefix("10.") || h.hasPrefix("172.")
            || h.hasSuffix(".local") || h == "localhost" || h == "127.0.0.1"
    }

    private func collectLANCandidates(includeConfigured: Bool = true) -> [String] {
        var candidates: [String] = []
        func appendUnique(_ url: String?) {
            guard let raw = url?.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/")),
                  !raw.isEmpty,
                  let host = URL(string: raw)?.host,
                  Self.isPrivateHost(host),
                  !candidates.contains(raw) else { return }
            candidates.append(raw)
        }
        if includeConfigured {
            appendUnique(normalizedBaseURL)
        }
        if let st = storageSummary, !st.ip.isEmpty {
            appendUnique("http://\(st.ip):\(st.port)")
        }
        appendUnique(Self.mdnsDefaultURL)
        appendUnique(lastKnownLanURL)
        return candidates
    }

    private func probeLANCandidates(_ candidates: [String]) async -> String? {
        guard !candidates.isEmpty else { return nil }
        let probeSess = self.probeSession
        return await withTaskGroup(of: String?.self) { group in
            for cand in candidates {
                group.addTask {
                    guard let healthURL = URL(string: "\(cand)/api/v1/health") else { return nil }
                    var req = URLRequest(url: healthURL)
                    req.timeoutInterval = 2.2
                    if let (data, resp) = try? await probeSess.data(for: req),
                       let http = resp as? HTTPURLResponse,
                       http.statusCode == 200,
                       let text = String(data: data, encoding: .utf8),
                       text.contains("xiaoo-nas") {
                        return cand
                    }
                    return nil
                }
            }
            for await result in group {
                if let hit = result {
                    group.cancelAll()
                    return hit
                }
            }
            return nil
        }
    }

    /// 主动探测当前 Wi-Fi 下的香橙派（先尝试从公网拉取实时内网 IP，再并发探测 mDNS 与缓存 IP）
    func detectAndApplyLAN() async -> (foundURL: String?, message: String) {
        isProbingLAN = true
        defer { isProbingLAN = false }

        var candidates = collectLANCandidates(includeConfigured: false)

        if isAuthenticated && storageSummary == nil {
            if let meURL = URL(string: "\(Self.publicDomainURL)/api/v2/auth/me") {
                var req = URLRequest(url: meURL)
                req.timeoutInterval = 4.0
                req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                if let (data, resp) = try? await probeSession.data(for: req),
                   let http = resp as? HTTPURLResponse,
                   (200...299).contains(http.statusCode),
                   let decoded = try? JSONDecoder().decode(AuthMeResponse.self, from: data),
                   let st = decoded.storage {
                    self.storageSummary = st
                    if !st.ip.isEmpty && Self.isPrivateHost(st.ip) {
                        let live = "http://\(st.ip):\(st.port)"
                        candidates.removeAll { $0 == live }
                        candidates.insert(live, at: 0)
                    }
                }
            }
        }

        if let hit = await probeLANCandidates(candidates) {
            lastKnownLanURL = hit
            serverURL = hit
            cachedFastBaseURL = hit
            cachedFastCheckedAt = Date()
            activeTransferRoute = "局域网直连"
            return (hit, "已发现并切换至局域网直连：\(hit)")
        }

        serverURL = Self.publicDomainURL
        cachedFastBaseURL = Self.publicDomainURL
        cachedFastCheckedAt = Date()
        activeTransferRoute = "公网域名"
        return (nil, "当前 Wi-Fi 未探测到香橙派，已自动切回公网域名")
    }

    func resolveFastBaseURL(forceRefresh: Bool = false) async -> String {
        let configured = normalizedBaseURL
        let configuredIsLAN = URL(string: configured)?.host.map(Self.isPrivateHost) ?? false
        let fallbackBase = configuredIsLAN ? Self.publicDomainURL : configured

        if !forceRefresh,
           let cached = cachedFastBaseURL,
           Date().timeIntervalSince(cachedFastCheckedAt) < 60 {
            let isLAN = URL(string: cached)?.host.map(Self.isPrivateHost) ?? false
            activeTransferRoute = isLAN ? "局域网直连" : "公网域名"
            return cached
        }

        let candidates = collectLANCandidates(includeConfigured: true)
        if let hit = await probeLANCandidates(candidates) {
            lastKnownLanURL = hit
            cachedFastBaseURL = hit
            cachedFastCheckedAt = Date()
            activeTransferRoute = "局域网直连"
            return hit
        }

        cachedFastBaseURL = fallbackBase
        cachedFastCheckedAt = Date()
        activeTransferRoute = "公网域名"
        return fallbackBase
    }

    private func encodeQuery(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=#?")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    func tokenizedURL(_ pathAndQuery: String, baseURLOverride: String? = nil) -> URL? {
        let base = baseURLOverride ?? cachedFastBaseURL ?? normalizedBaseURL
        let sep = pathAndQuery.contains("?") ? "&" : "?"
        return URL(string: "\(base)\(pathAndQuery)\(sep)token=\(encodeQuery(token))")
    }

    func publicTokenizedURL(_ pathAndQuery: String) -> URL? {
        tokenizedURL(pathAndQuery, baseURLOverride: Self.publicDomainURL)
    }

    private func isNetworkFailure(_ error: Error) -> Bool {
        guard let urlErr = error as? URLError else { return false }
        switch urlErr.code {
        case .timedOut, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed,
             .networkConnectionLost, .notConnectedToInternet, .cannotLoadFromNetwork,
             .secureConnectionFailed:
            return true
        default:
            return false
        }
    }

    private func executeHTTP(
        baseURL: String,
        method: String,
        path: String,
        body: Data? = nil,
        contentType: String? = nil,
        requireAuth: Bool = true,
        useSession: URLSession
    ) async throws -> Data {
        guard let url = URL(string: "\(baseURL)\(path)") else {
            throw PhotoAPIError.invalidURL
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        if requireAuth && !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let contentType {
            req.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        req.httpBody = body

        let (data, response) = try await useSession.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw PhotoAPIError.invalidResponse
        }
        if http.statusCode == 401 {
            if requireAuth {
                token = ""
                currentUser = nil
            }
            throw PhotoAPIError.unauthorized
        }
        if http.statusCode == 403 {
            let msg = parseError(data) ?? "无权执行此操作"
            throw PhotoAPIError.forbidden(msg)
        }
        if !(200...299).contains(http.statusCode) {
            throw PhotoAPIError.serverError(parseError(data) ?? "服务器返回状态码 \(http.statusCode)")
        }
        return data
    }

    private func send(
        method: String,
        path: String,
        body: Data? = nil,
        contentType: String? = nil,
        requireAuth: Bool = true
    ) async throws -> Data {
        let configured = normalizedBaseURL
        let configuredIsLAN = URL(string: configured)?.host.map(Self.isPrivateHost) ?? false

        if configuredIsLAN {
            if cachedFastBaseURL == Self.publicDomainURL,
               Date().timeIntervalSince(cachedFastCheckedAt) < 30 {
                return try await executeHTTP(
                    baseURL: Self.publicDomainURL,
                    method: method,
                    path: path,
                    body: body,
                    contentType: contentType,
                    requireAuth: requireAuth,
                    useSession: session
                )
            }
            do {
                let data = try await executeHTTP(
                    baseURL: configured,
                    method: method,
                    path: path,
                    body: body,
                    contentType: contentType,
                    requireAuth: requireAuth,
                    useSession: lanSession
                )
                cachedFastBaseURL = configured
                cachedFastCheckedAt = Date()
                activeTransferRoute = "局域网直连"
                lastKnownLanURL = configured
                return data
            } catch {
                guard isNetworkFailure(error) else { throw error }
                let data = try await executeHTTP(
                    baseURL: Self.publicDomainURL,
                    method: method,
                    path: path,
                    body: body,
                    contentType: contentType,
                    requireAuth: requireAuth,
                    useSession: session
                )
                cachedFastBaseURL = Self.publicDomainURL
                cachedFastCheckedAt = Date()
                activeTransferRoute = "公网域名"
                return data
            }
        }

        if let fast = cachedFastBaseURL,
           fast != configured,
           URL(string: fast)?.host.map(Self.isPrivateHost) == true,
           Date().timeIntervalSince(cachedFastCheckedAt) < 60 {
            do {
                return try await executeHTTP(
                    baseURL: fast,
                    method: method,
                    path: path,
                    body: body,
                    contentType: contentType,
                    requireAuth: requireAuth,
                    useSession: lanSession
                )
            } catch {
                guard isNetworkFailure(error) else { throw error }
                cachedFastBaseURL = configured
                cachedFastCheckedAt = Date()
                activeTransferRoute = "公网域名"
            }
        }

        return try await executeHTTP(
            baseURL: configured,
            method: method,
            path: path,
            body: body,
            contentType: contentType,
            requireAuth: requireAuth,
            useSession: session
        )
    }

    private func parseError(_ data: Data) -> String? {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let err = obj["error"] as? String {
            return err
        }
        return nil
    }

    // MARK: - Auth
    func login(username: String, password: String) async throws {
        isBusy = true
        defer { isBusy = false }
        let payload: [String: String] = [
            "username": username.trimmingCharacters(in: .whitespacesAndNewlines),
            "password": password,
            "device_name": UIDevice.current.name
        ]
        let body = try JSONSerialization.data(withJSONObject: payload)
        let data = try await send(
            method: "POST",
            path: "/api/v2/auth/login",
            body: body,
            contentType: "application/json",
            requireAuth: false
        )
        let resp = try JSONDecoder().decode(AuthLoginResponse.self, from: data)
        self.token = resp.token
        self.currentUser = resp.user
        self.policy = resp.policy ?? .readOnlyDefault
        Task { await refreshProfile() }
    }

    /// 立即退出登录（0ms 清空本地状态并切回登录页，后台静默吊销 Token）
    func logout() {
        let oldToken = token
        let primaryBase = cachedFastBaseURL ?? normalizedBaseURL
        let fallbackBase = Self.publicDomainURL

        PhotoThumbLoader.shared.clearMemory()
        token = ""
        currentUser = nil
        storageSummary = nil
        activeTransferRoute = ""
        lastError = nil
        invalidateRouteCache()

        guard !oldToken.isEmpty else { return }
        Task.detached(priority: .utility) {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 4.0
            cfg.timeoutIntervalForResource = 6.0
            cfg.waitsForConnectivity = false
            let revokeSession = URLSession(configuration: cfg)
            defer { revokeSession.finishTasksAndInvalidate() }

            var targets: [String] = []
            if !primaryBase.isEmpty { targets.append(primaryBase) }
            if fallbackBase != primaryBase { targets.append(fallbackBase) }

            for base in targets {
                guard let url = URL(string: "\(base)/api/v2/auth/logout") else { continue }
                var req = URLRequest(url: url)
                req.httpMethod = "POST"
                req.setValue("Bearer \(oldToken)", forHTTPHeaderField: "Authorization")
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.httpBody = Data("{}".utf8)
                if let (_, resp) = try? await revokeSession.data(for: req),
                   let http = resp as? HTTPURLResponse,
                   (200...299).contains(http.statusCode) {
                    break
                }
            }
        }
    }

    func refreshProfile() async {
        guard isAuthenticated else { return }
        do {
            let data = try await send(method: "GET", path: "/api/v2/auth/me")
            let resp = try JSONDecoder().decode(AuthMeResponse.self, from: data)
            self.currentUser = resp.user
            self.policy = resp.policy ?? .readOnlyDefault
            self.storageSummary = resp.storage
            _ = await resolveFastBaseURL(forceRefresh: true)
        } catch {
            lastError = error.localizedDescription
        }
    }

    func changeOwnPassword(oldPassword: String, newPassword: String) async throws {
        let body = try JSONSerialization.data(withJSONObject: [
            "old_password": oldPassword,
            "new_password": newPassword
        ])
        _ = try await send(
            method: "POST",
            path: "/api/v2/auth/password",
            body: body,
            contentType: "application/json"
        )
    }

    // MARK: - Family Members
    func listUsers() async throws -> UsersListResponse {
        let data = try await send(method: "GET", path: "/api/v2/users")
        return try JSONDecoder().decode(UsersListResponse.self, from: data)
    }

    func createUser(
        username: String,
        displayName: String,
        password: String,
        avatarColor: String,
        quotaGB: Int
    ) async throws -> FamilyUser {
        let quotaBytes = Int64(max(0, quotaGB)) * 1024 * 1024 * 1024
        let payload: [String: Any] = [
            "username": username,
            "display_name": displayName,
            "password": password,
            "avatar_color": avatarColor,
            "quota_bytes": quotaBytes
        ]
        let body = try JSONSerialization.data(withJSONObject: payload)
        let data = try await send(method: "POST", path: "/api/v2/users", body: body, contentType: "application/json")
        struct Resp: Codable { let ok: Bool; let user: FamilyUser }
        return try JSONDecoder().decode(Resp.self, from: data).user
    }

    func updateUser(
        userId: Int,
        displayName: String,
        avatarColor: String,
        quotaGB: Int,
        isActive: Bool,
        newPassword: String?
    ) async throws -> FamilyUser {
        var dict: [String: Any] = [
            "display_name": displayName,
            "avatar_color": avatarColor,
            "quota_bytes": Int64(max(0, quotaGB)) * 1024 * 1024 * 1024,
            "is_active": isActive
        ]
        if let np = newPassword, !np.isEmpty {
            dict["new_password"] = np
        }
        let body = try JSONSerialization.data(withJSONObject: dict)
        let data = try await send(method: "PUT", path: "/api/v2/users/\(userId)", body: body, contentType: "application/json")
        struct Resp: Codable { let ok: Bool; let user: FamilyUser }
        return try JSONDecoder().decode(Resp.self, from: data).user
    }

    // MARK: - Photos v2 (Read-Only Archive: Upload + Download + Visibility Tag)
    func listPhotos(
        scope: GalleryScope,
        ownerId: Int? = nil,
        allPrivate: Bool = false,
        page: Int = 1,
        limit: Int = 120
    ) async throws -> PhotoListV2Response {
        var parts = [
            "scope=\(scope.apiValue)",
            "page=\(page)",
            "limit=\(limit)"
        ]
        if let ownerId {
            parts.append("owner_id=\(ownerId)")
        }
        if allPrivate {
            parts.append("all_private=1")
        }
        let path = "/api/v2/photos/list?" + parts.joined(separator: "&")
        let data = try await send(method: "GET", path: path)
        return try JSONDecoder().decode(PhotoListV2Response.self, from: data)
    }

    func checkExistingPhotos(items: [PhotoCheckItemPayload]) async throws -> PhotoCheckResponse {
        struct CheckPayload: Encodable {
            let items: [PhotoCheckItemPayload]
        }
        let body = try JSONEncoder().encode(CheckPayload(items: items))
        let data = try await send(method: "POST", path: "/api/v2/photos/check", body: body, contentType: "application/json")
        return try JSONDecoder().decode(PhotoCheckResponse.self, from: data)
    }

    func updatePhotoVisibility(photoId: Int, visibility: PhotoVisibility) async throws -> RemotePhotoItem {
        let body = try JSONSerialization.data(withJSONObject: ["visibility": visibility.rawValue])
        let data = try await send(
            method: "POST",
            path: "/api/v2/photos/\(photoId)/visibility",
            body: body,
            contentType: "application/json"
        )
        return try JSONDecoder().decode(VisibilityUpdateResponse.self, from: data).photo
    }

    private nonisolated static func parseErrorMessage(_ data: Data) -> String? {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let err = obj["error"] as? String {
            return err
        }
        return nil
    }

    private nonisolated static func isRetryableErrorStatic(_ error: Error) -> Bool {
        if error is CancellationError { return false }
        if let urlErr = error as? URLError {
            switch urlErr.code {
            case .cancelled: return false
            case .timedOut, .networkConnectionLost, .cannotConnectToHost,
                 .cannotFindHost, .dnsLookupFailed, .notConnectedToInternet,
                 .secureConnectionFailed, .cannotLoadFromNetwork:
                return true
            default:
                return false
            }
        }
        return false
    }

    private nonisolated static func isRetryableHTTPStatusStatic(_ code: Int) -> Bool {
        switch code {
        case 408, 429, 500, 502, 503, 504, 520, 521, 522, 523, 524:
            return true
        default:
            return false
        }
    }

    private nonisolated static func performCancellableRequest(
        sessionRef: URLSession,
        _ request: URLRequest,
        bodyData: Data? = nil,
        handle: ActiveTransferHandle?
    ) async throws -> (Data, HTTPURLResponse) {
        if handle?.isCancelled == true || Task.isCancelled {
            throw CancellationError()
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<(Data, HTTPURLResponse), Error>) in
                var createdTask: URLSessionTask?
                let completion: (Data?, URLResponse?, Error?) -> Void = { data, response, error in
                    if let createdTask {
                        handle?.removeTask(createdTask)
                    }
                    if let error {
                        if let uErr = error as? URLError, uErr.code == .cancelled {
                            cont.resume(throwing: CancellationError())
                        } else {
                            cont.resume(throwing: error)
                        }
                        return
                    }
                    guard let http = response as? HTTPURLResponse else {
                        cont.resume(throwing: PhotoAPIError.invalidResponse)
                        return
                    }
                    cont.resume(returning: (data ?? Data(), http))
                }
                let task: URLSessionTask
                if let bodyData {
                    task = sessionRef.uploadTask(with: request, from: bodyData, completionHandler: completion)
                } else {
                    task = sessionRef.dataTask(with: request, completionHandler: completion)
                }
                createdTask = task
                handle?.addTask(task)
                if handle?.isCancelled == true || Task.isCancelled {
                    task.cancel()
                    return
                }
                task.resume()
            }
        } onCancel: {
            handle?.cancelAll()
        }
    }

    private nonisolated static func performWithRetryStatic(
        sessionRef: URLSession,
        makeRequest: @Sendable (_ attempt: Int) -> URLRequest,
        bodyData: Data? = nil,
        maxAttempts: Int = 4,
        handle: ActiveTransferHandle?
    ) async throws -> (Data, HTTPURLResponse) {
        var lastErr: Error = PhotoAPIError.invalidResponse
        for attempt in 1...maxAttempts {
            if handle?.isCancelled == true || Task.isCancelled {
                throw CancellationError()
            }
            var req = makeRequest(attempt)
            if attempt > 1 {
                req.setValue("close", forHTTPHeaderField: "Connection")
            }
            do {
                let (data, http) = try await performCancellableRequest(
                    sessionRef: sessionRef,
                    req,
                    bodyData: bodyData,
                    handle: handle
                )
                if http.statusCode == 401 {
                    throw PhotoAPIError.unauthorized
                }
                if isRetryableHTTPStatusStatic(http.statusCode) && attempt < maxAttempts {
                    lastErr = PhotoAPIError.serverError(parseErrorMessage(data) ?? "服务器暂时繁忙 (\(http.statusCode))")
                    let waitNs = UInt64(min(8, attempt * 2)) * 1_000_000_000
                    try await Task.sleep(nanoseconds: waitNs)
                    continue
                }
                return (data, http)
            } catch {
                if error is CancellationError || handle?.isCancelled == true || Task.isCancelled {
                    throw CancellationError()
                }
                if let apiErr = error as? PhotoAPIError, case .unauthorized = apiErr {
                    throw apiErr
                }
                lastErr = error
                if isRetryableErrorStatic(error) && attempt < maxAttempts {
                    let waitNs = UInt64(min(8, attempt * 2)) * 1_000_000_000
                    try await Task.sleep(nanoseconds: waitNs)
                    continue
                }
                throw error
            }
        }
        throw lastErr
    }

    /// 多通道并发分片断点续传（公网 1MB×4 通道，局域网 8MB×2 通道，内联缩略图，自动重试 + 秒传去重 + 毫秒级取消）
    func uploadPhotoChunked(
        fileURL: URL,
        origName: String,
        assetID: String,
        mediaType: String,
        takenAtISO: String,
        width: Int,
        height: Int,
        duration: Double,
        sha256: String,
        visibility: PhotoVisibility,
        latitude: Double?,
        longitude: Double?,
        altitude: Double?,
        locationName: String,
        exif: PhotoExifSummary?,
        thumbJPEGData: Data?,
        liveVideoFileURL: URL?,
        liveVideoOrigName: String?,
        liveVideoSHA256: String?,
        handle: ActiveTransferHandle?,
        concurrencyOverride: Int? = nil,
        onProgress: @escaping @MainActor @Sendable (Int64, Int64, Double) -> Void
    ) async throws -> PhotoUploadV2Response {
        let baseURL = await resolveFastBaseURL()
        let isLAN = URL(string: baseURL)?.host.map(Self.isPrivateHost) ?? false
        let chunkSize = isLAN ? (8 * 1024 * 1024) : (1 * 1024 * 1024)
        let maxStreams = max(1, min(8, concurrencyOverride ?? (isLAN ? 2 : 4)))
        let sessionRef = self.transferSession
        let authToken = self.token
        let deviceName = UIDevice.current.name

        let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let fileSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        var liveSize: Int64 = 0
        if let lvURL = liveVideoFileURL, FileManager.default.fileExists(atPath: lvURL.path) {
            let lvAttrs = try? FileManager.default.attributesOfItem(atPath: lvURL.path)
            liveSize = (lvAttrs?[.size] as? NSNumber)?.int64Value ?? 0
        }
        let totalTransferBytes = max(1, fileSize + liveSize)
        await onProgress(0, totalTransferBytes, 0)

        let inlineThumbB64: String? = {
            guard let td = thumbJPEGData, !td.isEmpty, td.count <= 250_000 else { return nil }
            return td.base64EncodedString()
        }()

        let initPayload = ChunkInitPayload(
            orig_name: origName,
            asset_id: assetID,
            media_type: mediaType,
            taken_at: takenAtISO,
            width: width,
            height: height,
            duration: duration,
            size: fileSize,
            sha256: sha256,
            visibility: visibility.rawValue,
            device_name: deviceName,
            latitude: latitude,
            longitude: longitude,
            altitude: altitude,
            location_name: locationName,
            camera_make: exif?.make ?? "",
            camera_model: exif?.model ?? "",
            lens_model: exif?.lens ?? "",
            exif_json: exif?.jsonString ?? "",
            live_video_name: (liveSize > 0 ? (liveVideoOrigName ?? "live.MOV") : ""),
            live_video_size: liveSize,
            live_video_sha256: (liveSize > 0 ? (liveVideoSHA256 ?? "") : ""),
            thumb_b64: inlineThumbB64
        )
        let initBody = try JSONEncoder().encode(initPayload)

        let initData: Data
        let initHTTP: HTTPURLResponse
        do {
            (initData, initHTTP) = try await Self.performWithRetryStatic(
                sessionRef: sessionRef,
                makeRequest: { _ in
                    var req = URLRequest(url: URL(string: "\(baseURL)/api/v2/photos/upload/init")!)
                    req.httpMethod = "POST"
                    req.timeoutInterval = 35
                    req.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
                    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    return req
                },
                bodyData: initBody,
                handle: handle
            )
        } catch PhotoAPIError.unauthorized {
            token = ""
            currentUser = nil
            throw PhotoAPIError.unauthorized
        }
        guard (200...299).contains(initHTTP.statusCode) else {
            throw PhotoAPIError.serverError(parseError(initData) ?? "初始化上传失败 (\(initHTTP.statusCode))")
        }
        let initResp = try JSONDecoder().decode(ChunkInitResponse.self, from: initData)

        // 秒传去重直接完成
        if initResp.status == "duplicate", let photo = initResp.photo {
            await onProgress(totalTransferBytes, totalTransferBytes, 0)
            return PhotoUploadV2Response(
                status: "duplicate",
                verified: initResp.verified ?? true,
                sha256: initResp.sha256 ?? sha256,
                size: initResp.size ?? fileSize,
                photo: photo
            )
        }

        guard let uploadID = initResp.upload_id, !uploadID.isEmpty else {
            throw PhotoAPIError.invalidResponse
        }

        let mainDoneSet = Set(initResp.received_chunks ?? [])
        let liveDoneSet = Set(initResp.live_received_chunks ?? [])
        let thumbAlreadyDone = initResp.thumb_received ?? false

        func buildDescriptors(totalSize: Int64) -> [ChunkDescriptor] {
            guard totalSize > 0 else { return [] }
            var list: [ChunkDescriptor] = []
            var offset: Int64 = 0
            var idx = 0
            while offset < totalSize {
                let len = Int(min(Int64(chunkSize), totalSize - offset))
                list.append(ChunkDescriptor(index: idx, offset: offset, length: len))
                offset += Int64(len)
                idx += 1
            }
            return list
        }

        let mainDescs = buildDescriptors(totalSize: fileSize)
        let liveDescs = buildDescriptors(totalSize: liveSize)
        let mainSkippedBytes = mainDescs.filter { mainDoneSet.contains($0.index) }.reduce(Int64(0)) { $0 + Int64($1.length) }
        let liveSkippedBytes = liveDescs.filter { liveDoneSet.contains($0.index) }.reduce(Int64(0)) { $0 + Int64($1.length) }
        let tracker = ChunkProgressTracker(initialCompletedBytes: mainSkippedBytes + liveSkippedBytes)

        await onProgress(min(totalTransferBytes, mainSkippedBytes + liveSkippedBytes), totalTransferBytes, 0)

        func uploadPartConcurrent(
            partName: String,
            localURL: URL,
            descriptors: [ChunkDescriptor],
            completedIndices: Set<Int>
        ) async throws {
            let pending = descriptors.filter { !completedIndices.contains($0.index) }
            guard !pending.isEmpty else { return }

            let streamCount = min(maxStreams, pending.count)
            do {
                try await withThrowingTaskGroup(of: Void.self) { group in
                    var nextIndex = 0

                    func enqueueNext() {
                        guard nextIndex < pending.count else { return }
                        let desc = pending[nextIndex]
                        nextIndex += 1
                        group.addTask {
                            if handle?.isCancelled == true || Task.isCancelled {
                                throw CancellationError()
                            }
                            let chunkData: Data = try {
                                let fh = try FileHandle(forReadingFrom: localURL)
                                defer { try? fh.close() }
                                try fh.seek(toOffset: UInt64(desc.offset))
                                return try fh.read(upToCount: desc.length) ?? Data()
                            }()
                            guard chunkData.count == desc.length else {
                                throw PhotoAPIError.serverError("读取本地文件分片失败")
                            }

                            let (ackData, ackHTTP) = try await Self.performWithRetryStatic(
                                sessionRef: sessionRef,
                                makeRequest: { _ in
                                    let url = URL(string: "\(baseURL)/api/v2/photos/upload/\(uploadID)/chunk?part=\(partName)&index=\(desc.index)&offset=\(desc.offset)")!
                                    var req = URLRequest(url: url)
                                    req.httpMethod = "PUT"
                                    req.timeoutInterval = isLAN ? 60 : 75
                                    req.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
                                    req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
                                    return req
                                },
                                bodyData: chunkData,
                                maxAttempts: 4,
                                handle: handle
                            )
                            guard (200...299).contains(ackHTTP.statusCode) else {
                                throw PhotoAPIError.serverError(Self.parseErrorMessage(ackData) ?? "分片上传失败 (\(ackHTTP.statusCode))")
                            }
                            _ = try JSONDecoder().decode(ChunkAckResponse.self, from: ackData)
                            let snap = tracker.addCompleted(delta: Int64(desc.length), countedInSession: true)
                            await onProgress(min(totalTransferBytes, snap.done), totalTransferBytes, snap.speed)
                        }
                    }

                    for _ in 0..<streamCount {
                        enqueueNext()
                    }
                    while try await group.next() != nil {
                        if handle?.isCancelled == true || Task.isCancelled {
                            group.cancelAll()
                            throw CancellationError()
                        }
                        enqueueNext()
                    }
                }
            } catch PhotoAPIError.unauthorized {
                token = ""
                currentUser = nil
                throw PhotoAPIError.unauthorized
            }
        }

        // 1. 并发上传主原文件分片
        try await uploadPartConcurrent(
            partName: "file",
            localURL: fileURL,
            descriptors: mainDescs,
            completedIndices: mainDoneSet
        )

        // 2. 仅在 init 未内联缩略图时补传缩略图（可选，失败不阻塞归档）
        if !thumbAlreadyDone && inlineThumbB64 == nil, let thumbData = thumbJPEGData, !thumbData.isEmpty {
            _ = try? await Self.performWithRetryStatic(
                sessionRef: sessionRef,
                makeRequest: { _ in
                    let url = URL(string: "\(baseURL)/api/v2/photos/upload/\(uploadID)/chunk?part=thumb&offset=0")!
                    var req = URLRequest(url: url)
                    req.httpMethod = "PUT"
                    req.timeoutInterval = 30
                    req.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
                    req.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
                    return req
                },
                bodyData: thumbData,
                maxAttempts: 2,
                handle: handle
            )
        }

        // 3. 并发上传实况配对视频分片
        if let lvURL = liveVideoFileURL, liveSize > 0 {
            try await uploadPartConcurrent(
                partName: "live_video",
                localURL: lvURL,
                descriptors: liveDescs,
                completedIndices: liveDoneSet
            )
        }

        // 4. 通知服务端校验 SHA-256 并原子归档（只读 0o444）
        let compData: Data
        let compHTTP: HTTPURLResponse
        do {
            (compData, compHTTP) = try await Self.performWithRetryStatic(
                sessionRef: sessionRef,
                makeRequest: { _ in
                    let url = URL(string: "\(baseURL)/api/v2/photos/upload/\(uploadID)/complete")!
                    var req = URLRequest(url: url)
                    req.httpMethod = "POST"
                    req.timeoutInterval = 90
                    req.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
                    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    return req
                },
                bodyData: Data("{}".utf8),
                maxAttempts: 3,
                handle: handle
            )
        } catch PhotoAPIError.unauthorized {
            token = ""
            currentUser = nil
            throw PhotoAPIError.unauthorized
        }
        guard (200...299).contains(compHTTP.statusCode) else {
            throw PhotoAPIError.serverError(parseError(compData) ?? "完成校验失败 (\(compHTTP.statusCode))")
        }
        await onProgress(totalTransferBytes, totalTransferBytes, 0)
        return try JSONDecoder().decode(PhotoUploadV2Response.self, from: compData)
    }

    func downloadToTemp(path: String, origName: String) async throws -> URL {
        let base = await resolveFastBaseURL()
        guard let url = tokenizedURL(path, baseURLOverride: base) else {
            throw PhotoAPIError.invalidURL
        }
        let (tmpURL, response) = try await transferSession.download(from: url)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw PhotoAPIError.serverError("原件下载失败")
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("xph_dl_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safeName = origName.isEmpty ? "photo.jpg" : origName
        let dest = dir.appendingPathComponent(safeName)
        if FileManager.default.fileExists(atPath: dest.path) {
            try FileManager.default.removeItem(at: dest)
        }
        try FileManager.default.moveItem(at: tmpURL, to: dest)
        return dest
    }

    private static func guessMimeType(filename: String, isVideo: Bool) -> String {
        let ext = (filename as NSString).pathExtension.lowercased()
        switch ext {
        case "heic": return "image/heic"
        case "heif": return "image/heif"
        case "png": return "image/png"
        case "webp": return "image/webp"
        case "gif": return "image/gif"
        case "dng": return "image/x-adobe-dng"
        case "mov": return "video/quicktime"
        case "mp4", "m4v": return "video/mp4"
        default: return isVideo ? "video/quicktime" : "image/jpeg"
        }
    }
}

// MARK: - 高速双层缩略图缓存（支撑 18 列极密网格丝滑滑动 + 公网兜底）
final class PhotoThumbLoader {
    static let shared = PhotoThumbLoader()

    private let memory = NSCache<NSString, UIImage>()
    private let diskDir: URL
    private let session: URLSession

    private init() {
        memory.countLimit = 2400
        memory.totalCostLimit = 140 * 1024 * 1024
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        diskDir = caches.appendingPathComponent("XiaoOPhotoThumbs", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskDir, withIntermediateDirectories: true)

        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 8
        cfg.httpMaximumConnectionsPerHost = 8
        session = URLSession(configuration: cfg)
    }

    func clearMemory() {
        memory.removeAllObjects()
    }

    func cachedImage(photoId: Int, micro: Bool) -> UIImage? {
        let key = "\(photoId)_\(micro ? "m" : "g")" as NSString
        return memory.object(forKey: key)
    }

    private func fetchDecodedImage(from url: URL, micro: Bool) async -> (UIImage, Data)? {
        do {
            let (data, resp) = try await session.data(from: url)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let rawImg = UIImage(data: data) else {
                return nil
            }
            let img = micro ? (rawImg.preparingThumbnail(of: CGSize(width: 96, height: 96)) ?? rawImg) : rawImg
            return (img, data)
        } catch {
            return nil
        }
    }

    func loadImage(url: URL, fallbackURL: URL? = nil, photoId: Int, micro: Bool) async -> UIImage? {
        let keyStr = "\(photoId)_\(micro ? "m" : "g")"
        let key = keyStr as NSString
        if let hit = memory.object(forKey: key) {
            return hit
        }

        let fileURL = diskDir.appendingPathComponent("\(keyStr).jpg")
        if let diskData = try? Data(contentsOf: fileURL),
           let rawImg = UIImage(data: diskData) {
            let img = micro ? (rawImg.preparingThumbnail(of: CGSize(width: 96, height: 96)) ?? rawImg) : rawImg
            memory.setObject(img, forKey: key, cost: diskData.count)
            return img
        }

        var loaded = await fetchDecodedImage(from: url, micro: micro)
        if loaded == nil, let fb = fallbackURL, fb != url {
            loaded = await fetchDecodedImage(from: fb, micro: micro)
        }
        guard let (img, data) = loaded else { return nil }
        memory.setObject(img, forKey: key, cost: data.count)
        try? data.write(to: fileURL, options: .atomic)
        return img
    }
}
