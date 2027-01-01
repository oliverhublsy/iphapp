import CoreGraphics
import Foundation
import Photos

enum PhotoVisibility: String, Codable, CaseIterable, Identifiable {
    case family
    case `private`

    var id: String { rawValue }

    var title: String {
        switch self {
        case .family: return "全家共享"
        case .private: return "仅自己私密"
        }
    }

    var shortTitle: String {
        switch self {
        case .family: return "全家"
        case .private: return "私密"
        }
    }
}

enum GalleryScope: String, CaseIterable, Identifiable {
    case all
    case family
    case mine
    case privateVault

    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: return "全库"
        case .family: return "全家"
        case .mine: return "我的"
        case .privateVault: return "私密"
        }
    }

    var apiValue: String {
        switch self {
        case .all: return "all"
        case .family: return "family"
        case .mine: return "mine"
        case .privateVault: return "private"
        }
    }
}

/// 仿 iOS 相册六档缩放密度：缩小最高支持 18 列全景鸟瞰，放大每行 3 张大图
enum GridDensity: Int, CaseIterable, Identifiable {
    case ultra18 = 18
    case macro13 = 13
    case dense9 = 9
    case compact7 = 7
    case month5 = 5
    case standard3 = 3

    var id: Int { rawValue }
    var columns: Int { rawValue }

    var label: String {
        switch self {
        case .ultra18: return "18列 全景"
        case .macro13: return "13列 极密"
        case .dense9: return "9列 鸟瞰"
        case .compact7: return "7列 紧凑"
        case .month5: return "5列 月览"
        case .standard3: return "3列 标准"
        }
    }

    var shortLabel: String { "\(rawValue)列" }

    var spacing: CGFloat {
        switch self {
        case .ultra18: return 0.5
        case .macro13: return 1.0
        case .dense9: return 1.5
        case .compact7: return 2.0
        case .month5: return 2.5
        case .standard3: return 3.0
        }
    }

    var usesMicroThumb: Bool { rawValue >= 7 }

    var nextDenser: GridDensity {
        switch self {
        case .standard3: return .month5
        case .month5: return .compact7
        case .compact7: return .dense9
        case .dense9: return .macro13
        case .macro13: return .ultra18
        case .ultra18: return .ultra18
        }
    }

    var nextLarger: GridDensity {
        switch self {
        case .ultra18: return .macro13
        case .macro13: return .dense9
        case .dense9: return .compact7
        case .compact7: return .month5
        case .month5: return .standard3
        case .standard3: return .standard3
        }
    }
}

struct ServerPolicy: Codable, Hashable {
    let allow_delete: Bool
    let allow_edit: Bool
    let allow_download: Bool

    static let readOnlyDefault = ServerPolicy(allow_delete: false, allow_edit: false, allow_download: true)
}

struct FamilyUser: Codable, Identifiable, Hashable {
    let id: Int
    let username: String
    let display_name: String
    let role: String
    let avatar_color: String
    let is_active: Bool
    let quota_bytes: Int64
    let created_at: Double
    let last_login_at: Double
    let total_count: Int?
    let shared_count: Int?
    let private_count: Int?
    let used_bytes: Int64?
    let last_upload_at: String?

    var isSuperAdmin: Bool { role == "super_admin" }

    enum CodingKeys: String, CodingKey {
        case id, username, display_name, role, avatar_color, is_active, quota_bytes
        case created_at, last_login_at, total_count, shared_count, private_count, used_bytes, last_upload_at
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(Int.self, forKey: .id)) ?? 0
        username = (try? c.decode(String.self, forKey: .username)) ?? ""
        display_name = (try? c.decode(String.self, forKey: .display_name)) ?? username
        role = (try? c.decode(String.self, forKey: .role)) ?? "member"
        avatar_color = (try? c.decode(String.self, forKey: .avatar_color)) ?? "#4D82FC"
        is_active = (try? c.decode(Bool.self, forKey: .is_active)) ?? true
        quota_bytes = (try? c.decode(Int64.self, forKey: .quota_bytes)) ?? 0
        created_at = (try? c.decode(Double.self, forKey: .created_at)) ?? 0
        last_login_at = (try? c.decode(Double.self, forKey: .last_login_at)) ?? 0
        total_count = try? c.decode(Int.self, forKey: .total_count)
        shared_count = try? c.decode(Int.self, forKey: .shared_count)
        private_count = try? c.decode(Int.self, forKey: .private_count)
        used_bytes = try? c.decode(Int64.self, forKey: .used_bytes)
        last_upload_at = try? c.decode(String.self, forKey: .last_upload_at)
    }
}

struct DiskCapacity: Codable, Hashable {
    let total_bytes: Int64
    let used_bytes: Int64
    let available_bytes: Int64
}

struct StorageSummary: Codable, Hashable {
    let hostname: String
    let ip: String
    let port: Int
    let disk: DiskCapacity
    let online: Bool
}

struct AuthLoginResponse: Codable {
    let ok: Bool
    let token: String
    let user: FamilyUser
    let policy: ServerPolicy?
}

struct AuthMeResponse: Codable {
    let ok: Bool
    let user: FamilyUser
    let policy: ServerPolicy?
    let storage: StorageSummary?
}

struct UsersListResponse: Codable {
    let users: [FamilyUser]
    let is_super_admin: Bool
}

struct PhotoExifSummary: Codable, Hashable {
    var make: String = ""
    var model: String = ""
    var lens: String = ""
    var focalLength: String = ""
    var aperture: String = ""
    var shutterSpeed: String = ""
    var iso: String = ""
    var colorSpace: String = ""
    var timezone: String = ""

    var compactLine: String {
        var parts: [String] = []
        if !model.isEmpty { parts.append(model) }
        if !focalLength.isEmpty { parts.append(focalLength) }
        if !aperture.isEmpty { parts.append(aperture) }
        if !shutterSpeed.isEmpty { parts.append(shutterSpeed) }
        if !iso.isEmpty { parts.append("ISO \(iso)") }
        return parts.joined(separator: " · ")
    }

    var jsonString: String {
        let enc = JSONEncoder()
        guard let data = try? enc.encode(self), let s = String(data: data, encoding: .utf8) else {
            return ""
        }
        return s
    }

    static func decode(from json: String) -> PhotoExifSummary? {
        guard !json.isEmpty, let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(PhotoExifSummary.self, from: data)
    }
}

struct RemotePhotoItem: Codable, Identifiable, Hashable {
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
    let is_live_photo: Bool
    let live_video_rel_path: String
    let live_video_size: Int64
    let live_video_sha256: String
    let owner_user_id: Int
    let visibility: String
    let latitude: Double?
    let longitude: Double?
    let altitude: Double?
    let location_name: String
    let camera_make: String
    let camera_model: String
    let lens_model: String
    let exif_json: String
    let owner_name: String
    let owner_username: String
    let owner_avatar_color: String
    let owner_role: String

    var isLivePhoto: Bool {
        is_live_photo || !live_video_rel_path.isEmpty
    }

    var isVideo: Bool {
        media_type == "video"
    }

    var isPrivate: Bool {
        visibility == "private"
    }

    var hasLocation: Bool {
        guard let lat = latitude, let lon = longitude else { return false }
        return abs(lat) > 0.0001 || abs(lon) > 0.0001
    }

    var parsedExif: PhotoExifSummary? {
        PhotoExifSummary.decode(from: exif_json)
    }

    var totalBytes: Int64 {
        size + live_video_size
    }

    enum CodingKeys: String, CodingKey {
        case id, asset_id, sha256, rel_path, orig_name, mime_type, media_type
        case size, width, height, duration, taken_at, uploaded_at, device_name, thumb_rel_path
        case is_live_photo, live_video_rel_path, live_video_size, live_video_sha256
        case owner_user_id, visibility, latitude, longitude, altitude
        case location_name, camera_make, camera_model, lens_model, exif_json
        case owner_name, owner_username, owner_avatar_color, owner_role
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        asset_id = (try? c.decode(String.self, forKey: .asset_id)) ?? ""
        sha256 = (try? c.decode(String.self, forKey: .sha256)) ?? ""
        rel_path = (try? c.decode(String.self, forKey: .rel_path)) ?? ""
        orig_name = (try? c.decode(String.self, forKey: .orig_name)) ?? ""
        mime_type = (try? c.decode(String.self, forKey: .mime_type)) ?? "image/jpeg"
        media_type = (try? c.decode(String.self, forKey: .media_type)) ?? "image"
        size = (try? c.decode(Int64.self, forKey: .size)) ?? 0
        width = (try? c.decode(Int.self, forKey: .width)) ?? 0
        height = (try? c.decode(Int.self, forKey: .height)) ?? 0
        duration = (try? c.decode(Double.self, forKey: .duration)) ?? 0
        taken_at = (try? c.decode(String.self, forKey: .taken_at)) ?? ""
        uploaded_at = (try? c.decode(String.self, forKey: .uploaded_at)) ?? ""
        device_name = (try? c.decode(String.self, forKey: .device_name)) ?? ""
        thumb_rel_path = (try? c.decode(String.self, forKey: .thumb_rel_path)) ?? ""
        if let bv = try? c.decode(Bool.self, forKey: .is_live_photo) {
            is_live_photo = bv
        } else if let iv = try? c.decode(Int.self, forKey: .is_live_photo) {
            is_live_photo = iv != 0
        } else {
            is_live_photo = false
        }
        live_video_rel_path = (try? c.decode(String.self, forKey: .live_video_rel_path)) ?? ""
        live_video_size = (try? c.decode(Int64.self, forKey: .live_video_size)) ?? 0
        live_video_sha256 = (try? c.decode(String.self, forKey: .live_video_sha256)) ?? ""
        owner_user_id = (try? c.decode(Int.self, forKey: .owner_user_id)) ?? 1
        visibility = (try? c.decode(String.self, forKey: .visibility)) ?? "family"
        latitude = try? c.decode(Double.self, forKey: .latitude)
        longitude = try? c.decode(Double.self, forKey: .longitude)
        altitude = try? c.decode(Double.self, forKey: .altitude)
        location_name = (try? c.decode(String.self, forKey: .location_name)) ?? ""
        camera_make = (try? c.decode(String.self, forKey: .camera_make)) ?? ""
        camera_model = (try? c.decode(String.self, forKey: .camera_model)) ?? ""
        lens_model = (try? c.decode(String.self, forKey: .lens_model)) ?? ""
        exif_json = (try? c.decode(String.self, forKey: .exif_json)) ?? ""
        owner_name = (try? c.decode(String.self, forKey: .owner_name)) ?? "超级管理员"
        owner_username = (try? c.decode(String.self, forKey: .owner_username)) ?? "admin"
        owner_avatar_color = (try? c.decode(String.self, forKey: .owner_avatar_color)) ?? "#FF9F0A"
        owner_role = (try? c.decode(String.self, forKey: .owner_role)) ?? "super_admin"
    }
}

struct PhotoListV2Response: Codable {
    let items: [RemotePhotoItem]
    let page: Int
    let limit: Int
    let filtered_total: Int
    let total_count: Int
    let image_count: Int
    let video_count: Int
    let total_bytes: Int64
    let private_count: Int
    let months: [String]
    let storage_online: Bool?
    let storage_warning: String?
}

struct PhotoCheckItemPayload: Codable {
    let asset_id: String
    let orig_name: String
    let size: Int64
}

struct PhotoCheckResponse: Codable {
    let backed_up_asset_ids: [String]
    let backed_up_hashes: [String]
    let matched_count: Int
}

struct PhotoUploadV2Response: Codable {
    let status: String
    let verified: Bool
    let sha256: String
    let size: Int64
    let photo: RemotePhotoItem
}

struct VisibilityUpdateResponse: Codable {
    let ok: Bool
    let photo: RemotePhotoItem
}

struct PhoneAlbumInfo: Identifiable {
    let id: String              // PHAssetCollection.localIdentifier
    let title: String
    let count: Int
    let isSmartAlbum: Bool
    let coverAsset: PHAsset?
    let collection: PHAssetCollection
}

struct LocalPhotoAsset: Identifiable {
    let id: String              // PHAsset.localIdentifier
    let asset: PHAsset
    let origName: String
    let estimatedSize: Int64
    let isVideo: Bool
    let isLivePhoto: Bool
    let creationDate: Date?
    var isBackedUp: Bool
}
