import Foundation
import SwiftUI
import UIKit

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
    static let lanDefaultURL = "http://192.168.0.2:8090"
    static let mdnsDefaultURL = "http://orangepizero3.local:8090"

    private static let urlKey = "xiaoo_photo_server_url_v1"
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
    @Published var policy: ServerPolicy = .readOnlyDefault
    @Published var storageSummary: StorageSummary?
    @Published var activeTransferRoute: String = ""
    @Published var lastError: String?

    private let session: URLSession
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

        let transferCfg = URLSessionConfiguration.default
        transferCfg.timeoutIntervalForRequest = 180
        transferCfg.timeoutIntervalForResource = 1800
        transferCfg.waitsForConnectivity = true
        transferCfg.httpMaximumConnectionsPerHost = 2
        self.transferSession = URLSession(configuration: transferCfg)

        let probeCfg = URLSessionConfiguration.ephemeral
        probeCfg.timeoutIntervalForRequest = 1.4
        probeCfg.timeoutIntervalForResource = 2.0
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

    func resolveFastBaseURL(forceRefresh: Bool = false) async -> String {
        let configured = normalizedBaseURL
        if let host = URL(string: configured)?.host, Self.isPrivateHost(host) {
            activeTransferRoute = "局域网直连"
            return configured
        }
        if !forceRefresh,
           let cached = cachedFastBaseURL,
           Date().timeIntervalSince(cachedFastCheckedAt) < 60 {
            let isLAN = URL(string: cached)?.host.map(Self.isPrivateHost) ?? false
            activeTransferRoute = isLAN ? "局域网直连" : "公网域名"
            return cached
        }

        var candidates: [String] = []
        if let st = storageSummary, Self.isPrivateHost(st.ip) {
            candidates.append("http://\(st.ip):\(st.port)")
        }
        if !candidates.contains(Self.lanDefaultURL) {
            candidates.append(Self.lanDefaultURL)
        }
        for cand in candidates {
            guard let healthURL = URL(string: "\(cand)/api/v1/health") else { continue }
            var req = URLRequest(url: healthURL)
            req.timeoutInterval = 1.4
            if let (data, resp) = try? await probeSession.data(for: req),
               let http = resp as? HTTPURLResponse,
               http.statusCode == 200,
               let text = String(data: data, encoding: .utf8),
               text.contains("xiaoo-nas") {
                cachedFastBaseURL = cand
                cachedFastCheckedAt = Date()
                activeTransferRoute = "局域网直连"
                return cand
            }
        }
        cachedFastBaseURL = configured
        cachedFastCheckedAt = Date()
        activeTransferRoute = "公网域名"
        return configured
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

    private func send(
        method: String,
        path: String,
        body: Data? = nil,
        contentType: String? = nil,
        requireAuth: Bool = true
    ) async throws -> Data {
        guard let url = URL(string: "\(normalizedBaseURL)\(path)") else {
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

        let (data, response) = try await session.data(for: req)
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

    func logout() async {
        if !token.isEmpty {
            _ = try? await send(method: "POST", path: "/api/v2/auth/logout")
        }
        PhotoThumbLoader.shared.clearMemory()
        token = ""
        currentUser = nil
        storageSummary = nil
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

    func uploadPhotoFile(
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
        liveVideoSHA256: String?
    ) async throws -> PhotoUploadV2Response {
        let boundary = "XiaoOPhoto-\(UUID().uuidString)"
        let multipartURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("xph_mp_\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: multipartURL) }

        FileManager.default.createFile(atPath: multipartURL.path, contents: nil)
        let outHandle = try FileHandle(forWritingTo: multipartURL)
        defer { try? outHandle.close() }

        func appendTextField(_ name: String, _ value: String) throws {
            var block = "--\(boundary)\r\n"
            block += "Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n"
            block += "\(value)\r\n"
            if let data = block.data(using: .utf8) {
                try outHandle.write(contentsOf: data)
            }
        }

        func appendFileField(fieldName: String, filename: String, contentType: String, fileURL: URL) throws {
            let safeName = filename.replacingOccurrences(of: "\"", with: "_")
            var header = "--\(boundary)\r\n"
            header += "Content-Disposition: form-data; name=\"\(fieldName)\"; filename=\"\(safeName)\"\r\n"
            header += "Content-Type: \(contentType)\r\n\r\n"
            if let data = header.data(using: .utf8) {
                try outHandle.write(contentsOf: data)
            }
            let inHandle = try FileHandle(forReadingFrom: fileURL)
            defer { try? inHandle.close() }
            while true {
                let chunk = try inHandle.read(upToCount: 262_144) ?? Data()
                if chunk.isEmpty { break }
                try outHandle.write(contentsOf: chunk)
            }
            if let end = "\r\n".data(using: .utf8) {
                try outHandle.write(contentsOf: end)
            }
        }

        try appendTextField("orig_name", origName)
        try appendTextField("asset_id", assetID)
        try appendTextField("media_type", mediaType)
        try appendTextField("taken_at", takenAtISO)
        try appendTextField("width", "\(width)")
        try appendTextField("height", "\(height)")
        try appendTextField("duration", String(format: "%.2f", duration))
        try appendTextField("sha256", sha256)
        try appendTextField("device_name", UIDevice.current.name)
        try appendTextField("visibility", visibility.rawValue)

        if let lat = latitude, let lon = longitude {
            try appendTextField("latitude", String(format: "%.7f", lat))
            try appendTextField("longitude", String(format: "%.7f", lon))
        }
        if let alt = altitude {
            try appendTextField("altitude", String(format: "%.2f", alt))
        }
        if !locationName.isEmpty {
            try appendTextField("location_name", locationName)
        }
        if let exif {
            if !exif.make.isEmpty { try appendTextField("camera_make", exif.make) }
            if !exif.model.isEmpty { try appendTextField("camera_model", exif.model) }
            if !exif.lens.isEmpty { try appendTextField("lens_model", exif.lens) }
            let js = exif.jsonString
            if !js.isEmpty { try appendTextField("exif_json", js) }
        }
        if let lvSHA = liveVideoSHA256, !lvSHA.isEmpty {
            try appendTextField("live_video_sha256", lvSHA)
        }
        if let lvName = liveVideoOrigName, !lvName.isEmpty {
            try appendTextField("live_video_name", lvName)
        }

        if let thumbData = thumbJPEGData, !thumbData.isEmpty {
            var header = "--\(boundary)\r\n"
            header += "Content-Disposition: form-data; name=\"thumb\"; filename=\"thumb.jpg\"\r\n"
            header += "Content-Type: image/jpeg\r\n\r\n"
            if let data = header.data(using: .utf8) {
                try outHandle.write(contentsOf: data)
            }
            try outHandle.write(contentsOf: thumbData)
            if let end = "\r\n".data(using: .utf8) {
                try outHandle.write(contentsOf: end)
            }
        }

        let mainMime = Self.guessMimeType(filename: origName, isVideo: mediaType == "video")
        try appendFileField(fieldName: "file", filename: origName, contentType: mainMime, fileURL: fileURL)

        if let lvURL = liveVideoFileURL, FileManager.default.fileExists(atPath: lvURL.path) {
            let lvName = liveVideoOrigName ?? "live.MOV"
            try appendFileField(fieldName: "live_video", filename: lvName, contentType: "video/quicktime", fileURL: lvURL)
        }

        if let closing = "--\(boundary)--\r\n".data(using: .utf8) {
            try outHandle.write(contentsOf: closing)
        }

        let base = await resolveFastBaseURL()
        do {
            return try await performMultipartUpload(baseURL: base, boundary: boundary, bodyFileURL: multipartURL)
        } catch {
            if base != normalizedBaseURL {
                activeTransferRoute = "公网域名"
                return try await performMultipartUpload(baseURL: normalizedBaseURL, boundary: boundary, bodyFileURL: multipartURL)
            }
            throw error
        }
    }

    private func performMultipartUpload(
        baseURL: String,
        boundary: String,
        bodyFileURL: URL
    ) async throws -> PhotoUploadV2Response {
        guard let url = URL(string: "\(baseURL)/api/v2/photos/upload") else {
            throw PhotoAPIError.invalidURL
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        let (data, response) = try await transferSession.upload(for: req, fromFile: bodyFileURL)
        guard let http = response as? HTTPURLResponse else {
            throw PhotoAPIError.invalidResponse
        }
        if http.statusCode == 401 {
            token = ""
            currentUser = nil
            throw PhotoAPIError.unauthorized
        }
        if !(200...299).contains(http.statusCode) {
            throw PhotoAPIError.serverError(parseError(data) ?? "上传失败 (\(http.statusCode))")
        }
        return try JSONDecoder().decode(PhotoUploadV2Response.self, from: data)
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

// MARK: - 高速双层缩略图缓存（支撑 9 列极密网格丝滑滑动）
final class PhotoThumbLoader {
    static let shared = PhotoThumbLoader()

    private let memory = NSCache<NSString, UIImage>()
    private let diskDir: URL
    private let session: URLSession

    private init() {
        memory.countLimit = 900
        memory.totalCostLimit = 96 * 1024 * 1024
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        diskDir = caches.appendingPathComponent("XiaoOPhotoThumbs", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskDir, withIntermediateDirectories: true)

        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        cfg.httpMaximumConnectionsPerHost = 6
        session = URLSession(configuration: cfg)
    }

    func clearMemory() {
        memory.removeAllObjects()
    }

    func cachedImage(photoId: Int, micro: Bool) -> UIImage? {
        let key = "\(photoId)_\(micro ? "m" : "g")" as NSString
        return memory.object(forKey: key)
    }

    func loadImage(url: URL, photoId: Int, micro: Bool) async -> UIImage? {
        let keyStr = "\(photoId)_\(micro ? "m" : "g")"
        let key = keyStr as NSString
        if let hit = memory.object(forKey: key) {
            return hit
        }

        let fileURL = diskDir.appendingPathComponent("\(keyStr).jpg")
        if let diskData = try? Data(contentsOf: fileURL),
           let img = UIImage(data: diskData) {
            memory.setObject(img, forKey: key, cost: diskData.count)
            return img
        }

        do {
            let (data, resp) = try await session.data(from: url)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let img = UIImage(data: data) else {
                return nil
            }
            memory.setObject(img, forKey: key, cost: data.count)
            try? data.write(to: fileURL, options: .atomic)
            return img
        } catch {
            return nil
        }
    }
}
