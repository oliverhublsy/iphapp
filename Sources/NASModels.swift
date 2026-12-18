import Foundation

struct NASDiskInfo: Codable {
    let name: String
    let path: String
    let size_bytes: Int64
    let model: String
    let tran: String
    let fstype: String
    let mountpoint: String
}

struct NASStorageCapacity: Codable {
    let total_bytes: Int64
    let used_bytes: Int64
    let available_bytes: Int64
}

struct NASLibraryCounts: Codable {
    let docs: Int
    let docs_bytes: Int64
    let photos: Int
    let photos_bytes: Int64
}

struct NASMemoryInfo: Codable {
    let total_mb: Int
    let used_mb: Int
    let available_mb: Int
}

struct NASServicesStatus: Codable {
    let nas: Bool
    let samba: Bool
    let syncthing: Bool
    let casaos: Bool
    let cpolar: Bool
}

struct NASSystemStatus: Codable {
    let hostname: String
    let ip: String
    let port: Int
    let public_url: String?
    let uptime_seconds: Int
    let cpu_percent: Double
    let cpu_temp_c: Double
    let memory: NASMemoryInfo
    let storage_root: String
    let storage_real_path: String
    let storage_backend: String
    let disk: NASStorageCapacity
    let counts: NASLibraryCounts
    let services: NASServicesStatus
    let samba_user: String
    let syncthing_port: Int
    let external_disks: [NASDiskInfo]
}

struct NASDocItem: Codable, Identifiable, Hashable {
    var id: String { rel_path }
    let name: String
    let rel_path: String
    let is_dir: Bool
    let size: Int64
    let mtime: Double
    let ext: String
    let matched_in: String?
}

struct NASDocListResponse: Codable {
    let path: String?
    let items: [NASDocItem]
}

struct NASDocPreview: Codable {
    let rel_path: String
    let name: String
    let kind: String
    let size: Int64
    let mtime: Double
    let html: String?
    let raw_text: String?
    let raw_url: String
}

struct NASPhotoItem: Codable, Identifiable, Hashable {
    let id: Int
    let asset_id: String
    let sha256: String
    let rel_path: String
    let orig_name: String
    let mime_type: String
    let media_type: String
    let size: Int64
    let width: Int
    let height: Int
    let duration: Double
    let taken_at: String
    let uploaded_at: String
    let device_name: String
    let thumb_rel_path: String
}

struct NASPhotoListResponse: Codable {
    let items: [NASPhotoItem]
    let page: Int
    let limit: Int
    let filtered_total: Int
    let total_count: Int
    let image_count: Int
    let video_count: Int
    let total_bytes: Int64
    let months: [String]
}

struct NASPhotoCheckItem: Codable {
    let asset_id: String
    let orig_name: String
    let size: Int64
}

struct NASPhotoCheckResponse: Codable {
    let backed_up_asset_ids: [String]
    let backed_up_hashes: [String]
    let matched_count: Int
}

struct NASPhotoUploadResponse: Codable {
    let status: String
    let verified: Bool
    let sha256: String
    let size: Int64
    let photo: NASPhotoItem
}

struct NASBackupItem: Codable, Identifiable, Hashable {
    var id: String { name }
    let name: String
    let size: Int64
    let mtime: Double
}

struct NASBackupListResponse: Codable {
    let items: [NASBackupItem]
}

enum NASSubTab: String, CaseIterable, Identifiable {
    case overview = "总览"
    case photos = "相册 NAS"
    case docs = "文档中心"

    var id: String { rawValue }
}

func nasFormatBytes(_ bytes: Int64) -> String {
    let b = Double(max(0, bytes))
    if b < 1024 { return "\(Int(b)) B" }
    if b < 1024 * 1024 { return String(format: "%.1f KB", b / 1024) }
    if b < 1024 * 1024 * 1024 { return String(format: "%.1f MB", b / (1024 * 1024)) }
    return String(format: "%.2f GB", b / (1024 * 1024 * 1024))
}
