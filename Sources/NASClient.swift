import Foundation
import SwiftUI
import UIKit

enum NASClientError: LocalizedError {
    case invalidURL
    case unauthorized
    case serverError(String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "服务器地址格式无效"
        case .unauthorized:
            return "未登录或密码已更改，请重新验证密码"
        case .serverError(let msg):
            return msg
        case .invalidResponse:
            return "服务器响应格式异常"
        }
    }
}

@MainActor
final class NASClient: ObservableObject {
    @Published var serverURL: String {
        didSet {
            UserDefaults.standard.set(serverURL, forKey: Self.urlKey)
            invalidateTransferRouteCache()
        }
    }
    @Published var token: String {
        didSet {
            UserDefaults.standard.set(token, forKey: Self.tokenKey)
            isAuthenticated = !token.isEmpty
        }
    }
    @Published var isAuthenticated: Bool
    @Published var isOnline: Bool = false
    @Published var isBusy: Bool = false
    @Published var status: NASSystemStatus?
    @Published var lastError: String?
    @Published var wolDevices: [NASWOLDevice] = []
    @Published var easyTierStatus: NASEasyTierSummary?
    @Published var wolError: String?
    @Published var activeTransferRoute: String = ""

    static let publicDomainURL = "https://nas.op0527.asia"
    static let lanDefaultURL = "http://192.168.0.2:8090"
    static let mdnsDefaultURL = "http://orangepizero3.local:8090"

    private static let urlKey = "xiaoo_nas_server_url_v1"
    private static let tokenKey = "xiaoo_nas_token_v1"
    private static let migratedDomainKey = "xiaoo_nas_migrated_public_domain_v1"

    private let session: URLSession
    private let transferSession: URLSession
    private let probeSession: URLSession
    private var cachedFastTransferBaseURL: String?
    private var cachedFastTransferCheckedAt: Date = .distantPast

    init() {
        var initialURL = UserDefaults.standard.string(forKey: Self.urlKey) ?? Self.publicDomainURL
        if !UserDefaults.standard.bool(forKey: Self.migratedDomainKey) {
            UserDefaults.standard.set(true, forKey: Self.migratedDomainKey)
            if initialURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || initialURL == Self.lanDefaultURL || initialURL == "http://192.168.0.25:8090" {
                initialURL = Self.publicDomainURL
                UserDefaults.standard.set(initialURL, forKey: Self.urlKey)
            }
        }
        let savedToken = UserDefaults.standard.string(forKey: Self.tokenKey) ?? ""
        self.serverURL = initialURL
        self.token = savedToken
        self.isAuthenticated = !savedToken.isEmpty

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
        probeCfg.timeoutIntervalForRequest = 1.5
        probeCfg.timeoutIntervalForResource = 2.0
        probeCfg.waitsForConnectivity = false
        self.probeSession = URLSession(configuration: probeCfg)
    }

    var normalizedBaseURL: String {
        serverURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    func makeURL(_ pathAndQuery: String) throws -> URL {
        guard let url = URL(string: "\(normalizedBaseURL)\(pathAndQuery)") else {
            throw NASClientError.invalidURL
        }
        return url
    }

    private func makeTransferURL(_ pathAndQuery: String, baseURL: String) throws -> URL {
        guard let url = URL(string: "\(baseURL)\(pathAndQuery)") else {
            throw NASClientError.invalidURL
        }
        return url
    }

    private func invalidateTransferRouteCache() {
        cachedFastTransferBaseURL = nil
        cachedFastTransferCheckedAt = .distantPast
    }

    private static func isPrivateOrLocalHost(_ host: String) -> Bool {
        let h = host.lowercased()
        return h.hasPrefix("192.168.")
            || h.hasPrefix("10.")
            || h.hasPrefix("172.")
            || h.hasSuffix(".local")
            || h == "localhost"
            || h == "127.0.0.1"
    }

    private func resolveFastTransferBaseURL(forceRefresh: Bool = false) async -> String {
        let configured = normalizedBaseURL
        if let host = URL(string: configured)?.host, Self.isPrivateOrLocalHost(host) {
            activeTransferRoute = "局域网直连"
            return configured
        }

        if !forceRefresh,
           let cached = cachedFastTransferBaseURL,
           Date().timeIntervalSince(cachedFastTransferCheckedAt) < 60 {
            let isLAN = URL(string: cached)?.host.map(Self.isPrivateOrLocalHost) ?? false
            activeTransferRoute = isLAN ? "局域网直连" : "公网域名"
            return cached
        }

        var candidates: [String] = []
        if let st = status, Self.isPrivateOrLocalHost(st.ip) {
            candidates.append("http://\(st.ip):\(st.port)")
        }
        if !candidates.contains(Self.lanDefaultURL) {
            candidates.append(Self.lanDefaultURL)
        }

        for cand in candidates {
            guard let healthURL = URL(string: "\(cand)/api/v1/health") else { continue }
            var req = URLRequest(url: healthURL)
            req.timeoutInterval = 1.5
            if let (data, resp) = try? await probeSession.data(for: req),
               let http = resp as? HTTPURLResponse,
               http.statusCode == 200,
               let text = String(data: data, encoding: .utf8),
               text.contains("xiaoo-nas") {
                cachedFastTransferBaseURL = cand
                cachedFastTransferCheckedAt = Date()
                activeTransferRoute = "局域网直连"
                return cand
            }
        }

        cachedFastTransferBaseURL = configured
        cachedFastTransferCheckedAt = Date()
        activeTransferRoute = "公网域名"
        return configured
    }

    private func isTransientUploadError(_ error: Error) -> Bool {
        if let urlErr = error as? URLError {
            switch urlErr.code {
            case .timedOut, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed:
                return true
            default:
                return false
            }
        }
        return false
    }

    private func encodeQueryValue(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=#?")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    func tokenizedURL(_ pathAndQuery: String) -> URL? {
        let sep = pathAndQuery.contains("?") ? "&" : "?"
        let q = encodeQueryValue(token)
        return URL(string: "\(normalizedBaseURL)\(pathAndQuery)\(sep)token=\(q)")
    }

    private func send(
        method: String,
        path: String,
        body: Data? = nil,
        contentType: String? = nil,
        extraHeaders: [String: String] = [:],
        requireAuth: Bool = true
    ) async throws -> Data {
        let url = try makeURL(path)
        var req = URLRequest(url: url)
        req.httpMethod = method
        if requireAuth && !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let contentType {
            req.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        for (k, v) in extraHeaders {
            req.setValue(v, forHTTPHeaderField: k)
        }
        req.httpBody = body

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw NASClientError.invalidResponse
        }
        if http.statusCode == 401 {
            if requireAuth {
                token = ""
                isOnline = false
            }
            throw NASClientError.unauthorized
        }
        if !(200...299).contains(http.statusCode) {
            let msg = parseServerError(data) ?? "服务器返回状态码 \(http.statusCode)"
            throw NASClientError.serverError(msg)
        }
        return data
    }

    private func parseServerError(_ data: Data) -> String? {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let err = obj["error"] as? String {
            return err
        }
        return String(data: data, encoding: .utf8)
    }

    // MARK: - Auth & Status
    func login(password: String) async throws {
        isBusy = true
        defer { isBusy = false }
        let payload: [String: String] = [
            "password": password,
            "device_name": UIDevice.current.name
        ]
        let body = try JSONSerialization.data(withJSONObject: payload)
        let data = try await send(
            method: "POST",
            path: "/api/v1/auth/login",
            body: body,
            contentType: "application/json",
            requireAuth: false
        )
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tok = obj["token"] as? String else {
            throw NASClientError.invalidResponse
        }
        token = tok
        lastError = nil
        await refreshStatus()
    }

    func logout() async {
        if !token.isEmpty {
            _ = try? await send(method: "POST", path: "/api/v1/auth/logout")
        }
        token = ""
        status = nil
        wolDevices = []
        easyTierStatus = nil
        wolError = nil
        activeTransferRoute = ""
        invalidateTransferRouteCache()
        isOnline = false
    }

    func refreshStatus() async {
        guard !token.isEmpty else {
            isOnline = false
            return
        }
        do {
            let data = try await send(method: "GET", path: "/api/v1/system/status")
            let decoded = try JSONDecoder().decode(NASSystemStatus.self, from: data)
            self.status = decoded
            self.isOnline = true
            self.lastError = nil
            await refreshWOLDevices()
        } catch {
            self.isOnline = false
            self.lastError = error.localizedDescription
        }
    }

    // MARK: - Wake-on-LAN & EasyTier API
    func refreshWOLDevices() async {
        guard !token.isEmpty else {
            wolDevices = []
            easyTierStatus = nil
            return
        }
        do {
            let data = try await send(method: "GET", path: "/api/v1/wol/devices")
            let decoded = try JSONDecoder().decode(NASWOLDevicesResponse.self, from: data)
            wolDevices = decoded.devices
            easyTierStatus = decoded.easytier
            wolError = nil
        } catch {
            wolError = error.localizedDescription
        }
    }

    func wakeWOLDevice(id: String) async throws -> String {
        let body = try JSONSerialization.data(withJSONObject: ["id": id])
        let data = try await send(
            method: "POST",
            path: "/api/v1/wol/wake",
            body: body,
            contentType: "application/json"
        )
        let resp = try JSONDecoder().decode(NASWOLWakeResponse.self, from: data)
        return resp.message ?? "已发送 WOL 魔术包"
    }

    func upsertWOLDevice(
        id: String?,
        name: String,
        mac: String,
        ip: String,
        easytierIP: String
    ) async throws {
        var payload: [String: String] = [
            "name": name,
            "mac": mac,
            "ip": ip,
            "easytier_ip": easytierIP
        ]
        if let id, !id.isEmpty {
            payload["id"] = id
        }
        let body = try JSONSerialization.data(withJSONObject: payload)
        _ = try await send(
            method: "POST",
            path: "/api/v1/wol/devices",
            body: body,
            contentType: "application/json"
        )
        await refreshWOLDevices()
    }

    func deleteWOLDevice(id: String) async throws {
        let q = encodeQueryValue(id)
        _ = try await send(method: "DELETE", path: "/api/v1/wol/devices?id=\(q)")
        await refreshWOLDevices()
    }

    // MARK: - Docs API
    func listDocs(path: String = "") async throws -> [NASDocItem] {
        let q = encodeQueryValue(path)
        let data = try await send(method: "GET", path: "/api/v1/docs/list?path=\(q)")
        return try JSONDecoder().decode(NASDocListResponse.self, from: data).items
    }

    func searchDocs(query: String) async throws -> [NASDocItem] {
        let q = encodeQueryValue(query)
        let data = try await send(method: "GET", path: "/api/v1/docs/search?q=\(q)")
        return try JSONDecoder().decode(NASDocListResponse.self, from: data).items
    }

    func previewDoc(relPath: String) async throws -> NASDocPreview {
        let q = encodeQueryValue(relPath)
        let data = try await send(method: "GET", path: "/api/v1/docs/preview?path=\(q)")
        return try JSONDecoder().decode(NASDocPreview.self, from: data)
    }

    func saveDocText(relPath: String, content: String) async throws {
        try await saveDocData(
            relPath: relPath,
            data: Data(content.utf8),
            contentType: "text/plain; charset=utf-8"
        )
    }

    func downloadDocData(relPath: String) async throws -> Data {
        let q = encodeQueryValue(relPath)
        return try await send(method: "GET", path: "/api/v1/docs/raw?path=\(q)")
    }

    func saveDocData(
        relPath: String,
        data: Data,
        contentType: String = "application/octet-stream"
    ) async throws {
        let q = encodeQueryValue(relPath)
        _ = try await send(
            method: "PUT",
            path: "/api/v1/docs/file?path=\(q)",
            body: data,
            contentType: contentType
        )
    }

    func uploadDocFile(fileURL: URL, targetDir: String, customFileName: String? = nil) async throws {
        let fileName = customFileName ?? fileURL.lastPathComponent
        let rel = targetDir.isEmpty ? fileName : "\(targetDir)/\(fileName)"
        let q = encodeQueryValue(rel)
        let baseURL = await resolveFastTransferBaseURL()
        let url = try makeTransferURL("/api/v1/docs/file?path=\(q)", baseURL: baseURL)
        var req = URLRequest(url: url)
        req.httpMethod = "PUT"
        req.timeoutInterval = 180
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")

        let (data, response) = try await transferSession.upload(for: req, fromFile: fileURL)
        guard let http = response as? HTTPURLResponse else { throw NASClientError.invalidResponse }
        if http.statusCode == 401 {
            token = ""
            throw NASClientError.unauthorized
        }
        if !(200...299).contains(http.statusCode) {
            throw NASClientError.serverError(parseServerError(data) ?? "上传文档失败 (\(http.statusCode))")
        }
    }

    func createDocFolder(relPath: String) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["path": relPath])
        _ = try await send(method: "POST", path: "/api/v1/docs/mkdir", body: body, contentType: "application/json")
    }

    func deleteDoc(relPath: String) async throws {
        let q = encodeQueryValue(relPath)
        _ = try await send(method: "DELETE", path: "/api/v1/docs/file?path=\(q)")
    }

    func downloadDocToTemp(relPath: String, fileName: String) async throws -> URL {
        let data = try await downloadDocData(relPath: relPath)
        let safeHash = String(format: "%08llx", Self.stableFNV1aHash(relPath))
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("xiaoo_nas_preview", isDirectory: true)
            .appendingPathComponent(safeHash, isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        let dest = tmpDir.appendingPathComponent(fileName)
        try data.write(to: dest, options: .atomic)
        return dest
    }

    private static func stableFNV1aHash(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x100000001b3
        }
        return hash
    }

    // MARK: - Photos API
    func checkExistingPhotos(items: [NASPhotoCheckItem]) async throws -> NASPhotoCheckResponse {
        let payload = ["items": items]
        let body = try JSONEncoder().encode(payload)
        let data = try await send(method: "POST", path: "/api/v1/photos/check", body: body, contentType: "application/json")
        return try JSONDecoder().decode(NASPhotoCheckResponse.self, from: data)
    }

    func listPhotos(page: Int = 1, limit: Int = 60, month: String = "", mediaType: String = "all") async throws -> NASPhotoListResponse {
        let m = month.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let t = mediaType.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "all"
        let data = try await send(method: "GET", path: "/api/v1/photos/list?page=\(page)&limit=\(limit)&month=\(m)&type=\(t)")
        return try JSONDecoder().decode(NASPhotoListResponse.self, from: data)
    }

    func deleteRemotePhoto(photoID: Int) async throws {
        _ = try await send(method: "DELETE", path: "/api/v1/photos/\(photoID)")
    }

    func downloadPhotoRawData(photoID: Int) async throws -> Data {
        try await send(method: "GET", path: "/api/v1/photos/\(photoID)/raw")
    }

    private func streamDownloadToTemp(path: String, fileName: String) async throws -> URL {
        let baseURL = await resolveFastTransferBaseURL()
        let url = try makeTransferURL(path, baseURL: baseURL)
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 180
        if !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (tempDownloadedURL, response) = try await transferSession.download(for: req)
        guard let http = response as? HTTPURLResponse else {
            try? FileManager.default.removeItem(at: tempDownloadedURL)
            throw NASClientError.invalidResponse
        }
        if http.statusCode == 401 {
            try? FileManager.default.removeItem(at: tempDownloadedURL)
            token = ""
            isOnline = false
            throw NASClientError.unauthorized
        }
        guard (200...299).contains(http.statusCode) else {
            let errData = (try? Data(contentsOf: tempDownloadedURL)) ?? Data()
            try? FileManager.default.removeItem(at: tempDownloadedURL)
            throw NASClientError.serverError(parseServerError(errData) ?? "下载失败 (\(http.statusCode))")
        }
        let ext = (fileName as NSString).pathExtension
        let safeExt = ext.isEmpty ? "bin" : ext
        let destDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("xiaoo_photo_restore", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
        let dest = destDir.appendingPathComponent(fileName.isEmpty ? "media.\(safeExt)" : fileName)
        try FileManager.default.moveItem(at: tempDownloadedURL, to: dest)
        return dest
    }

    func downloadPhotoRawToTemp(photoID: Int, origName: String) async throws -> URL {
        try await streamDownloadToTemp(path: "/api/v1/photos/\(photoID)/raw", fileName: origName)
    }

    func downloadLiveVideoToTemp(photoID: Int, origName: String) async throws -> URL {
        let stem = (origName as NSString).deletingPathExtension
        let lvName = "\(stem.isEmpty ? "live_\(photoID)" : stem).MOV"
        return try await streamDownloadToTemp(path: "/api/v1/photos/\(photoID)/live", fileName: lvName)
    }

    nonisolated private static func buildPhotoMultipartFile(
        boundary: String,
        fileURL: URL,
        origName: String,
        assetID: String,
        mediaType: String,
        takenAtISO: String,
        width: Int,
        height: Int,
        duration: Double,
        sha256: String,
        deviceName: String,
        thumbJPEGData: Data?,
        liveVideoFileURL: URL?,
        liveVideoOrigName: String?,
        liveVideoSHA256: String?
    ) throws -> (url: URL, size: Int64) {
        let multipartFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("nas_mp_\(UUID().uuidString).tmp")
        FileManager.default.createFile(atPath: multipartFile.path, contents: nil)

        do {
            let handle = try FileHandle(forWritingTo: multipartFile)
            var didClose = false
            defer {
                if !didClose {
                    try? handle.close()
                }
            }

            func appendField(_ name: String, _ value: String) throws {
                var s = "--\(boundary)\r\n"
                s += "Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n"
                s += "\(value)\r\n"
                try handle.write(contentsOf: Data(s.utf8))
            }

            func streamFilePart(fieldName: String, fileName: String, contentType: String, sourceURL: URL) throws {
                let safeName = fileName.replacingOccurrences(of: "\"", with: "_")
                var header = "--\(boundary)\r\n"
                header += "Content-Disposition: form-data; name=\"\(fieldName)\"; filename=\"\(safeName)\"\r\n"
                header += "Content-Type: \(contentType)\r\n\r\n"
                try handle.write(contentsOf: Data(header.utf8))

                let reader = try FileHandle(forReadingFrom: sourceURL)
                defer { try? reader.close() }
                while true {
                    let chunk = try reader.read(upToCount: 262_144) ?? Data()
                    if chunk.isEmpty { break }
                    try handle.write(contentsOf: chunk)
                }
                try handle.write(contentsOf: Data("\r\n".utf8))
            }

            try appendField("asset_id", assetID)
            try appendField("orig_name", origName)
            try appendField("media_type", mediaType)
            try appendField("taken_at", takenAtISO)
            try appendField("width", "\(width)")
            try appendField("height", "\(height)")
            try appendField("duration", String(format: "%.2f", duration))
            try appendField("sha256", sha256)
            try appendField("device_name", deviceName)

            if let lvSHA = liveVideoSHA256, !lvSHA.isEmpty {
                try appendField("live_video_sha256", lvSHA)
            }
            if let lvName = liveVideoOrigName, !lvName.isEmpty {
                try appendField("live_video_name", lvName)
            }

            if let thumbData = thumbJPEGData, !thumbData.isEmpty {
                var thHeader = "--\(boundary)\r\n"
                thHeader += "Content-Disposition: form-data; name=\"thumb\"; filename=\"thumb.jpg\"\r\n"
                thHeader += "Content-Type: image/jpeg\r\n\r\n"
                try handle.write(contentsOf: Data(thHeader.utf8))
                try handle.write(contentsOf: thumbData)
                try handle.write(contentsOf: Data("\r\n".utf8))
            }

            try streamFilePart(
                fieldName: "file",
                fileName: origName,
                contentType: "application/octet-stream",
                sourceURL: fileURL
            )

            if let liveVideoFileURL {
                let lvName = liveVideoOrigName ?? "live.mov"
                try streamFilePart(
                    fieldName: "live_video",
                    fileName: lvName,
                    contentType: "video/quicktime",
                    sourceURL: liveVideoFileURL
                )
            }

            try handle.write(contentsOf: Data("--\(boundary)--\r\n".utf8))
            try handle.synchronize()
            try handle.close()
            didClose = true

            let attrs = try FileManager.default.attributesOfItem(atPath: multipartFile.path)
            let totalSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            return (multipartFile, totalSize)
        } catch {
            try? FileManager.default.removeItem(at: multipartFile)
            throw error
        }
    }

    /// 后台线程构造 multipart 临时文件并上传（180s 超时 + 局域网直连优先 + 瞬态超时自动重试）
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
        thumbJPEGData: Data?,
        liveVideoFileURL: URL? = nil,
        liveVideoOrigName: String? = nil,
        liveVideoSHA256: String? = nil
    ) async throws -> NASPhotoUploadResponse {
        let boundary = "XiaoONASBoundary-\(UUID().uuidString)"
        let deviceName = UIDevice.current.name
        let authToken = token

        let built = try await Task.detached(priority: .utility) {
            try Self.buildPhotoMultipartFile(
                boundary: boundary,
                fileURL: fileURL,
                origName: origName,
                assetID: assetID,
                mediaType: mediaType,
                takenAtISO: takenAtISO,
                width: width,
                height: height,
                duration: duration,
                sha256: sha256,
                deviceName: deviceName,
                thumbJPEGData: thumbJPEGData,
                liveVideoFileURL: liveVideoFileURL,
                liveVideoOrigName: liveVideoOrigName,
                liveVideoSHA256: liveVideoSHA256
            )
        }.value
        let multipartFile = built.url
        let multipartSize = built.size
        defer {
            try? FileManager.default.removeItem(at: multipartFile)
        }

        let maxAttempts = 2
        var lastErr: Error?

        for attempt in 1...maxAttempts {
            let baseURL: String
            if attempt == 1 {
                baseURL = await resolveFastTransferBaseURL()
            } else {
                invalidateTransferRouteCache()
                baseURL = normalizedBaseURL
                activeTransferRoute = URL(string: baseURL)?.host.map(Self.isPrivateOrLocalHost) == true ? "局域网直连" : "公网域名"
            }

            let url = try makeTransferURL("/api/v1/photos/upload", baseURL: baseURL)
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = 180
            req.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
            req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            if multipartSize > 0 {
                req.setValue("\(multipartSize)", forHTTPHeaderField: "Content-Length")
            }

            do {
                let (data, response) = try await transferSession.upload(for: req, fromFile: multipartFile)
                guard let http = response as? HTTPURLResponse else {
                    throw NASClientError.invalidResponse
                }
                if http.statusCode == 401 {
                    token = ""
                    throw NASClientError.unauthorized
                }
                if (http.statusCode == 502 || http.statusCode == 503 || http.statusCode == 504), attempt < maxAttempts {
                    lastErr = NASClientError.serverError("网关暂忙 (\(http.statusCode))")
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    continue
                }
                if !(200...299).contains(http.statusCode) {
                    throw NASClientError.serverError(parseServerError(data) ?? "照片上传失败 (\(http.statusCode))")
                }
                return try JSONDecoder().decode(NASPhotoUploadResponse.self, from: data)
            } catch {
                if error is NASClientError {
                    throw error
                }
                lastErr = error
                if attempt < maxAttempts && isTransientUploadError(error) {
                    invalidateTransferRouteCache()
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    continue
                }
                throw error
            }
        }

        throw lastErr ?? NASClientError.invalidResponse
    }

    // MARK: - XiaoO App Backups on NAS
    func listAppBackups() async throws -> [NASBackupItem] {
        let data = try await send(method: "GET", path: "/api/v1/backups/xiaoo")
        return try JSONDecoder().decode(NASBackupListResponse.self, from: data).items
    }

    func uploadAppBackup(from fileURL: URL) async throws -> NASBackupItem {
        let dataBody = try Data(contentsOf: fileURL)
        let q = encodeQueryValue(fileURL.lastPathComponent)
        let resData = try await send(
            method: "POST",
            path: "/api/v1/backups/xiaoo?name=\(q)",
            body: dataBody,
            contentType: "application/json"
        )
        struct Resp: Codable { let ok: Bool; let backup: NASBackupItem }
        return try JSONDecoder().decode(Resp.self, from: resData).backup
    }

    func downloadAppBackupToTemp(name: String) async throws -> URL {
        let q = encodeQueryValue(name)
        let data = try await send(method: "GET", path: "/api/v1/backups/xiaoo/raw?name=\(q)")
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try data.write(to: dest, options: .atomic)
        return dest
    }

    // MARK: - Office PC Remote Control Proxy API
    func resolveBestBaseURL(forceRefresh: Bool = false) async -> String {
        await resolveFastTransferBaseURL(forceRefresh: forceRefresh)
    }

    func fetchRemotePCStatus() async throws -> RemotePCStatusResponse {
        let data = try await send(method: "GET", path: "/api/v1/remote/status")
        return try JSONDecoder().decode(RemotePCStatusResponse.self, from: data)
    }

    func fetchRemoteSnapshot(monitor: Int = 0, maxW: Int = 960, quality: Int = 55) async throws -> Data {
        try await send(
            method: "GET",
            path: "/api/v1/remote/snapshot?monitor=\(monitor)&max_w=\(maxW)&quality=\(quality)"
        )
    }

    func sendRemotePower(action: String) async throws -> RemotePowerResponse {
        let body = try JSONSerialization.data(withJSONObject: ["action": action])
        let data = try await send(
            method: "POST",
            path: "/api/v1/remote/power",
            body: body,
            contentType: "application/json"
        )
        return try JSONDecoder().decode(RemotePowerResponse.self, from: data)
    }

    func fetchRemoteClipboard() async throws -> String {
        let data = try await send(method: "GET", path: "/api/v1/remote/clipboard")
        let decoded = try JSONDecoder().decode(RemoteClipboardResponse.self, from: data)
        return decoded.text ?? ""
    }

    func pushRemoteClipboard(text: String, paste: Bool = false) async throws -> Bool {
        let body = try JSONSerialization.data(withJSONObject: ["text": text, "paste": paste])
        let data = try await send(
            method: "POST",
            path: "/api/v1/remote/clipboard",
            body: body,
            contentType: "application/json"
        )
        let decoded = try JSONDecoder().decode(RemoteClipboardResponse.self, from: data)
        return decoded.ok
    }

    func makeRemoteWebSocketURL(
        baseURL: String,
        monitor: Int,
        maxW: Int,
        quality: Int,
        fps: Int
    ) -> URL? {
        guard !token.isEmpty else { return nil }
        var wsBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if wsBase.lowercased().hasPrefix("https://") {
            wsBase = "wss://" + wsBase.dropFirst(8)
        } else if wsBase.lowercased().hasPrefix("http://") {
            wsBase = "ws://" + wsBase.dropFirst(7)
        } else {
            return nil
        }
        let encodedTok = encodeQueryValue(token)
        return URL(string: "\(wsBase)/api/v1/remote/ws?token=\(encodedTok)&monitor=\(monitor)&max_w=\(maxW)&quality=\(quality)&fps=\(fps)")
    }
}
