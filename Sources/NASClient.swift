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

    static let publicDomainURL = "https://nas.op0527.asia"
    static let lanDefaultURL = "http://192.168.0.25:8090"
    static let mdnsDefaultURL = "http://orangepizero3.local:8090"

    private static let urlKey = "xiaoo_nas_server_url_v1"
    private static let tokenKey = "xiaoo_nas_token_v1"
    private static let migratedDomainKey = "xiaoo_nas_migrated_public_domain_v1"

    private let session: URLSession

    init() {
        var initialURL = UserDefaults.standard.string(forKey: Self.urlKey) ?? Self.publicDomainURL
        if !UserDefaults.standard.bool(forKey: Self.migratedDomainKey) {
            UserDefaults.standard.set(true, forKey: Self.migratedDomainKey)
            if initialURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || initialURL == Self.lanDefaultURL {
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

    func tokenizedURL(_ pathAndQuery: String) -> URL? {
        let sep = pathAndQuery.contains("?") ? "&" : "?"
        let q = token.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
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
        } catch {
            self.isOnline = false
            self.lastError = error.localizedDescription
        }
    }

    // MARK: - Docs API
    func listDocs(path: String = "") async throws -> [NASDocItem] {
        let q = path.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let data = try await send(method: "GET", path: "/api/v1/docs/list?path=\(q)")
        return try JSONDecoder().decode(NASDocListResponse.self, from: data).items
    }

    func searchDocs(query: String) async throws -> [NASDocItem] {
        let q = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let data = try await send(method: "GET", path: "/api/v1/docs/search?q=\(q)")
        return try JSONDecoder().decode(NASDocListResponse.self, from: data).items
    }

    func previewDoc(relPath: String) async throws -> NASDocPreview {
        let q = relPath.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let data = try await send(method: "GET", path: "/api/v1/docs/preview?path=\(q)")
        return try JSONDecoder().decode(NASDocPreview.self, from: data)
    }

    func saveDocText(relPath: String, content: String) async throws {
        let q = relPath.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let body = Data(content.utf8)
        _ = try await send(
            method: "PUT",
            path: "/api/v1/docs/file?path=\(q)",
            body: body,
            contentType: "text/plain; charset=utf-8"
        )
    }

    func uploadDocFile(fileURL: URL, targetDir: String, customFileName: String? = nil) async throws {
        let fileName = customFileName ?? fileURL.lastPathComponent
        let rel = targetDir.isEmpty ? fileName : "\(targetDir)/\(fileName)"
        let q = rel.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let url = try makeURL("/api/v1/docs/file?path=\(q)")
        var req = URLRequest(url: url)
        req.httpMethod = "PUT"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")

        let (data, response) = try await session.upload(for: req, fromFile: fileURL)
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
        let q = relPath.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        _ = try await send(method: "DELETE", path: "/api/v1/docs/file?path=\(q)")
    }

    func downloadDocToTemp(relPath: String, fileName: String) async throws -> URL {
        let q = relPath.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let data = try await send(method: "GET", path: "/api/v1/docs/raw?path=\(q)")
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("xiaoo_nas_preview", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        let dest = tmpDir.appendingPathComponent(fileName)
        try data.write(to: dest, options: .atomic)
        return dest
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

    /// 流式构造 multipart 临时文件并上传（避免大视频加载进内存导致 OOM）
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
        thumbJPEGData: Data?
    ) async throws -> NASPhotoUploadResponse {
        let boundary = "XiaoONASBoundary-\(UUID().uuidString)"
        let multipartFile = FileManager.default.temporaryDirectory.appendingPathComponent("nas_mp_\(UUID().uuidString).tmp")
        FileManager.default.createFile(atPath: multipartFile.path, contents: nil)
        defer {
            try? FileManager.default.removeItem(at: multipartFile)
        }

        let handle = try FileHandle(forWritingTo: multipartFile)
        defer {
            try? handle.close()
        }

        func appendField(_ name: String, _ value: String) throws {
            var s = "--\(boundary)\r\n"
            s += "Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n"
            s += "\(value)\r\n"
            try handle.write(contentsOf: Data(s.utf8))
        }

        try appendField("asset_id", assetID)
        try appendField("orig_name", origName)
        try appendField("media_type", mediaType)
        try appendField("taken_at", takenAtISO)
        try appendField("width", "\(width)")
        try appendField("height", "\(height)")
        try appendField("duration", String(format: "%.2f", duration))
        try appendField("sha256", sha256)
        try appendField("device_name", UIDevice.current.name)

        if let thumbData = thumbJPEGData, !thumbData.isEmpty {
            var thHeader = "--\(boundary)\r\n"
            thHeader += "Content-Disposition: form-data; name=\"thumb\"; filename=\"thumb.jpg\"\r\n"
            thHeader += "Content-Type: image/jpeg\r\n\r\n"
            try handle.write(contentsOf: Data(thHeader.utf8))
            try handle.write(contentsOf: thumbData)
            try handle.write(contentsOf: Data("\r\n".utf8))
        }

        let safeFileName = origName.replacingOccurrences(of: "\"", with: "_")
        var fHeader = "--\(boundary)\r\n"
        fHeader += "Content-Disposition: form-data; name=\"file\"; filename=\"\(safeFileName)\"\r\n"
        fHeader += "Content-Type: application/octet-stream\r\n\r\n"
        try handle.write(contentsOf: Data(fHeader.utf8))

        let reader = try FileHandle(forReadingFrom: fileURL)
        defer { try? reader.close() }
        while true {
            let chunk = try reader.read(upToCount: 262_144) ?? Data()
            if chunk.isEmpty { break }
            try handle.write(contentsOf: chunk)
        }
        try handle.write(contentsOf: Data("\r\n--\(boundary)--\r\n".utf8))
        try handle.synchronize()

        let url = try makeURL("/api/v1/photos/upload")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        let (data, response) = try await session.upload(for: req, fromFile: multipartFile)
        guard let http = response as? HTTPURLResponse else { throw NASClientError.invalidResponse }
        if http.statusCode == 401 {
            token = ""
            throw NASClientError.unauthorized
        }
        if !(200...299).contains(http.statusCode) {
            throw NASClientError.serverError(parseServerError(data) ?? "照片上传失败 (\(http.statusCode))")
        }
        return try JSONDecoder().decode(NASPhotoUploadResponse.self, from: data)
    }

    // MARK: - XiaoO App Backups on NAS
    func listAppBackups() async throws -> [NASBackupItem] {
        let data = try await send(method: "GET", path: "/api/v1/backups/xiaoo")
        return try JSONDecoder().decode(NASBackupListResponse.self, from: data).items
    }

    func uploadAppBackup(from fileURL: URL) async throws -> NASBackupItem {
        let dataBody = try Data(contentsOf: fileURL)
        let q = fileURL.lastPathComponent.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "XiaoO_Backup.json"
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
        let q = name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let data = try await send(method: "GET", path: "/api/v1/backups/xiaoo/raw?name=\(q)")
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try data.write(to: dest, options: .atomic)
        return dest
    }
}
