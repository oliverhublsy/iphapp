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
    let easytier: Bool?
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
    let is_live_photo: Bool
    let live_video_rel_path: String
    let live_video_size: Int64
    let live_video_sha256: String

    var isLivePhoto: Bool {
        is_live_photo || !live_video_rel_path.isEmpty
    }

    enum CodingKeys: String, CodingKey {
        case id, asset_id, sha256, rel_path, orig_name, mime_type, media_type
        case size, width, height, duration, taken_at, uploaded_at, device_name, thumb_rel_path
        case is_live_photo, live_video_rel_path, live_video_size, live_video_sha256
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
        if let boolVal = try? c.decode(Bool.self, forKey: .is_live_photo) {
            is_live_photo = boolVal
        } else if let intVal = try? c.decode(Int.self, forKey: .is_live_photo) {
            is_live_photo = intVal != 0
        } else {
            is_live_photo = false
        }
        live_video_rel_path = (try? c.decode(String.self, forKey: .live_video_rel_path)) ?? ""
        live_video_size = (try? c.decode(Int64.self, forKey: .live_video_size)) ?? 0
        live_video_sha256 = (try? c.decode(String.self, forKey: .live_video_sha256)) ?? ""
    }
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

private func nasDecodeFlexibleString<K: CodingKey>(
    from container: KeyedDecodingContainer<K>,
    forKey key: K
) -> String {
    if let s = try? container.decode(String.self, forKey: key) {
        return s
    }
    if let d = try? container.decode(Double.self, forKey: key) {
        if d.rounded() == d {
            return String(Int(d))
        }
        return String(format: "%.1f", d)
    }
    if let i = try? container.decode(Int.self, forKey: key) {
        return String(i)
    }
    return ""
}

struct NASEasyTierPeer: Codable, Hashable {
    let ipv4: String
    let hostname: String
    let cost: String
    let lat_ms: String
    let tunnel_proto: String
    let nat_type: String

    enum CodingKeys: String, CodingKey {
        case ipv4, hostname, cost, lat_ms, tunnel_proto, nat_type
    }

    init(
        ipv4: String = "",
        hostname: String = "",
        cost: String = "",
        lat_ms: String = "",
        tunnel_proto: String = "",
        nat_type: String = ""
    ) {
        self.ipv4 = ipv4
        self.hostname = hostname
        self.cost = cost
        self.lat_ms = lat_ms
        self.tunnel_proto = tunnel_proto
        self.nat_type = nat_type
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ipv4 = (try? c.decode(String.self, forKey: .ipv4)) ?? ""
        hostname = (try? c.decode(String.self, forKey: .hostname)) ?? ""
        cost = (try? c.decode(String.self, forKey: .cost)) ?? ""
        lat_ms = nasDecodeFlexibleString(from: c, forKey: .lat_ms)
        tunnel_proto = (try? c.decode(String.self, forKey: .tunnel_proto)) ?? ""
        nat_type = (try? c.decode(String.self, forKey: .nat_type)) ?? ""
    }
}

struct NASEasyTierSummary: Codable, Hashable {
    let running: Bool
    let peers: [NASEasyTierPeer]
}

struct NASWOLDevice: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let mac: String
    let ip: String
    let easytier_ip: String
    let online: Bool
    let mesh_online: Bool
    let mesh_cost: String
    let mesh_lat_ms: String

    enum CodingKeys: String, CodingKey {
        case id, name, mac, ip, easytier_ip, online, mesh_online, mesh_cost, mesh_lat_ms
    }

    init(
        id: String,
        name: String,
        mac: String,
        ip: String = "",
        easytier_ip: String = "",
        online: Bool = false,
        mesh_online: Bool = false,
        mesh_cost: String = "",
        mesh_lat_ms: String = ""
    ) {
        self.id = id
        self.name = name
        self.mac = mac
        self.ip = ip
        self.easytier_ip = easytier_ip
        self.online = online
        self.mesh_online = mesh_online
        self.mesh_cost = mesh_cost
        self.mesh_lat_ms = mesh_lat_ms
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? ""
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        mac = (try? c.decode(String.self, forKey: .mac)) ?? ""
        ip = (try? c.decode(String.self, forKey: .ip)) ?? ""
        easytier_ip = (try? c.decode(String.self, forKey: .easytier_ip)) ?? ""
        online = (try? c.decode(Bool.self, forKey: .online)) ?? false
        mesh_online = (try? c.decode(Bool.self, forKey: .mesh_online)) ?? false
        mesh_cost = (try? c.decode(String.self, forKey: .mesh_cost)) ?? ""
        mesh_lat_ms = nasDecodeFlexibleString(from: c, forKey: .mesh_lat_ms)
    }
}

struct NASWOLDevicesResponse: Codable {
    let devices: [NASWOLDevice]
    let easytier: NASEasyTierSummary?
}

struct NASWOLWakeResponse: Codable {
    let ok: Bool
    let name: String?
    let mac: String?
    let message: String?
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

// MARK: - Office PC Remote Control Models

struct RemoteMonitorInfo: Codable, Identifiable, Hashable {
    let index: Int
    let left: Int
    let top: Int
    let right: Int
    let bottom: Int
    let width: Int
    let height: Int
    let primary: Bool

    var id: Int { index }
}

struct RemoteVirtualBounds: Codable, Hashable {
    let left: Int
    let top: Int
    let right: Int
    let bottom: Int
    let width: Int
    let height: Int
}

struct RemotePCStatusResponse: Codable {
    let online: Bool
    let agent_ready: Bool
    let message: String?
    let hostname: String?
    let monitors: [RemoteMonitorInfo]
    let virtual: RemoteVirtualBounds?
    let active_sessions: Int?

    enum CodingKeys: String, CodingKey {
        case online, agent_ready, message, hostname, monitors, virtual, active_sessions
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        online = (try? c.decode(Bool.self, forKey: .online)) ?? false
        agent_ready = (try? c.decode(Bool.self, forKey: .agent_ready)) ?? false
        message = try? c.decode(String.self, forKey: .message)
        hostname = try? c.decode(String.self, forKey: .hostname)
        monitors = (try? c.decode([RemoteMonitorInfo].self, forKey: .monitors)) ?? []
        virtual = try? c.decode(RemoteVirtualBounds.self, forKey: .virtual)
        active_sessions = try? c.decode(Int.self, forKey: .active_sessions)
    }
}

struct RemotePowerResponse: Codable {
    let ok: Bool
    let message: String?
}

struct RemoteClipboardResponse: Codable {
    let ok: Bool
    let text: String?
    let length: Int?
}
