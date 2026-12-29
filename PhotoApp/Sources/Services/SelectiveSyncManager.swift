import AVFoundation
import CoreLocation
import CryptoKit
import Foundation
import ImageIO
import Photos
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private struct PickedMovieFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let dest = FileManager.default.temporaryDirectory
                .appendingPathComponent("xph_pick_\(UUID().uuidString).\(ext)")
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: received.file, to: dest)
            return Self(url: dest)
        }
    }
}

/// 可选择手机相册同步管理器 + 完整实况/EXIF/GPS 提取与无损下载
@MainActor
final class SelectiveSyncManager: ObservableObject {
    private static let selectedAlbumsKey = "xiaoo_photo_selected_album_ids_v1"
    private static let defaultVisKey = "xiaoo_photo_default_visibility_v1"
    private static let includeVideosKey = "xiaoo_photo_include_videos_v1"

    @Published var authStatus: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published var phoneAlbums: [PhoneAlbumInfo] = []
    @Published var selectedAlbumIDs: Set<String> = [] {
        didSet {
            UserDefaults.standard.set(Array(selectedAlbumIDs), forKey: Self.selectedAlbumsKey)
        }
    }
    @Published var defaultVisibility: PhotoVisibility = .family {
        didSet {
            UserDefaults.standard.set(defaultVisibility.rawValue, forKey: Self.defaultVisKey)
        }
    }
    @Published var includeVideos: Bool = true {
        didSet {
            UserDefaults.standard.set(includeVideos, forKey: Self.includeVideosKey)
        }
    }

    @Published var isScanning: Bool = false
    @Published var isSyncing: Bool = false
    @Published var isPausing: Bool = false
    @Published var isCleaning: Bool = false

    @Published var scannedItems: [LocalPhotoAsset] = []
    @Published var backedUpAssetIDs: Set<String> = []
    @Published var progressCurrent: Int = 0
    @Published var progressTotal: Int = 0
    @Published var fileUploadedBytes: Int64 = 0
    @Published var fileTotalBytes: Int64 = 0
    @Published var transferSpeedBytesPerSec: Double = 0
    @Published var currentFileName: String = ""
    @Published var statusMessage: String = "勾选需要同步的手机相册，点击“扫描对比”即可开始"
    @Published var lastError: String?

    private var cancelRequested = false
    private var activeHandle: ActiveTransferHandle?
    private var activeSyncTask: Task<Void, Never>?
    private var activeFileProgress: [String: (done: Int64, total: Int64, speed: Double)] = [:]
    private var geocodeCache: [String: String] = [:]

    init() {
        if let rawVis = UserDefaults.standard.string(forKey: Self.defaultVisKey),
           let v = PhotoVisibility(rawValue: rawVis) {
            self.defaultVisibility = v
        }
        if UserDefaults.standard.object(forKey: Self.includeVideosKey) != nil {
            self.includeVideos = UserDefaults.standard.bool(forKey: Self.includeVideosKey)
        }
        if let saved = UserDefaults.standard.array(forKey: Self.selectedAlbumsKey) as? [String] {
            self.selectedAlbumIDs = Set(saved)
        }
    }

    var pendingItems: [LocalPhotoAsset] {
        scannedItems.filter { !backedUpAssetIDs.contains($0.id) }
    }

    var backedUpItems: [LocalPhotoAsset] {
        scannedItems.filter { backedUpAssetIDs.contains($0.id) }
    }

    var releasableBytes: Int64 {
        backedUpItems.reduce(0) { $0 + $1.estimatedSize }
    }

    func requestPermissionAndLoadAlbums() async {
        let cur = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if cur == .notDetermined {
            authStatus = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        } else {
            authStatus = cur
        }
        guard authStatus == .authorized || authStatus == .limited else {
            statusMessage = "请在系统设置 → 隐私与安全性 → 照片 中允许 XiaoO 相册访问"
            return
        }
        await loadPhoneAlbums()
    }

    func loadPhoneAlbums() async {
        let includeVid = includeVideos
        let albums: [PhoneAlbumInfo] = await Task.detached(priority: .userInitiated) {
            var list: [PhoneAlbumInfo] = []
            let fetchOpts = PHFetchOptions()
            fetchOpts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            if includeVid {
                fetchOpts.predicate = NSPredicate(
                    format: "mediaType == %d OR mediaType == %d",
                    PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue
                )
            } else {
                fetchOpts.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
            }

            // 常用系统智能相簿
            let smartSubtypes: [PHAssetCollectionSubtype] = [
                .smartAlbumUserLibrary,
                .smartAlbumFavorites,
                .smartAlbumLivePhotos,
                .smartAlbumDepthEffect,
                .smartAlbumSelfPortraits,
                .smartAlbumVideos,
                .smartAlbumScreenshots
            ]
            for subtype in smartSubtypes {
                let cols = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: subtype, options: nil)
                cols.enumerateObjects { col, _, _ in
                    let assets = PHAsset.fetchAssets(in: col, options: fetchOpts)
                    guard assets.count > 0 else { return }
                    list.append(
                        PhoneAlbumInfo(
                            id: col.localIdentifier,
                            title: col.localizedTitle ?? "相簿",
                            count: assets.count,
                            isSmartAlbum: true,
                            coverAsset: assets.firstObject,
                            collection: col
                        )
                    )
                }
            }

            // 用户自建相簿
            let userCols = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
            userCols.enumerateObjects { col, _, _ in
                let assets = PHAsset.fetchAssets(in: col, options: fetchOpts)
                guard assets.count > 0 else { return }
                list.append(
                    PhoneAlbumInfo(
                        id: col.localIdentifier,
                        title: col.localizedTitle ?? "自建相簿",
                        count: assets.count,
                        isSmartAlbum: false,
                        coverAsset: assets.firstObject,
                        collection: col
                    )
                )
            }
            return list
        }.value

        self.phoneAlbums = albums
        if selectedAlbumIDs.isEmpty, let recent = albums.first {
            selectedAlbumIDs.insert(recent.id)
        }
    }

    func toggleAlbum(_ albumId: String) {
        if selectedAlbumIDs.contains(albumId) {
            selectedAlbumIDs.remove(albumId)
        } else {
            selectedAlbumIDs.insert(albumId)
        }
    }

    func scanSelectedAlbums(client: PhotoAPIClient) async {
        if authStatus != .authorized && authStatus != .limited {
            await requestPermissionAndLoadAlbums()
            guard authStatus == .authorized || authStatus == .limited else { return }
        }
        if phoneAlbums.isEmpty {
            await loadPhoneAlbums()
        }
        let chosenCollections = phoneAlbums.filter { selectedAlbumIDs.contains($0.id) }.map(\.collection)
        guard !chosenCollections.isEmpty else {
            statusMessage = "请至少勾选一个要同步的手机相册"
            return
        }

        isScanning = true
        lastError = nil
        statusMessage = "正在扫描已勾选的 \(chosenCollections.count) 个相册..."
        defer { isScanning = false }

        let includeVid = includeVideos
        let scanned: [LocalPhotoAsset] = await Task.detached(priority: .userInitiated) {
            var seenIDs = Set<String>()
            var result: [LocalPhotoAsset] = []
            let opts = PHFetchOptions()
            opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            if includeVid {
                opts.predicate = NSPredicate(
                    format: "mediaType == %d OR mediaType == %d",
                    PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue
                )
            } else {
                opts.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
            }

            for col in chosenCollections {
                let assets = PHAsset.fetchAssets(in: col, options: opts)
                assets.enumerateObjects { asset, _, _ in
                    guard !seenIDs.contains(asset.localIdentifier) else { return }
                    seenIDs.insert(asset.localIdentifier)
                    let resources = PHAssetResource.assetResources(for: asset)
                    let isVid = (asset.mediaType == .video)
                    let primary = Self.pickPrimaryResource(from: resources, isVideo: isVid)
                    let preferFull = (primary?.type == .fullSizePhoto)
                    let pairedVid = isVid ? nil : Self.pickPairedVideoResource(from: resources, preferFullSize: preferFull)
                    let isLive = !isVid && (pairedVid != nil || asset.mediaSubtypes.contains(.photoLive))
                    let fname = primary?.originalFilename ?? (isVid ? "video.mov" : "photo.jpg")
                    let pSize = (primary?.value(forKey: "fileSize") as? NSNumber)?.int64Value ?? 0
                    let lvSize = (pairedVid?.value(forKey: "fileSize") as? NSNumber)?.int64Value ?? 0
                    result.append(
                        LocalPhotoAsset(
                            id: asset.localIdentifier,
                            asset: asset,
                            origName: fname,
                            estimatedSize: pSize + lvSize,
                            isVideo: isVid,
                            isLivePhoto: isLive,
                            creationDate: asset.creationDate,
                            isBackedUp: false
                        )
                    )
                }
            }
            result.sort { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
            return result
        }.value

        var verified = Set<String>()
        if client.isAuthenticated && !scanned.isEmpty {
            statusMessage = "正在与家庭 NAS 比对已归档清单（\(scanned.count) 项）..."
            let chunkSize = 250
            for start in stride(from: 0, to: scanned.count, by: chunkSize) {
                let end = min(start + chunkSize, scanned.count)
                let slice = scanned[start..<end].map {
                    PhotoCheckItemPayload(asset_id: $0.id, orig_name: $0.origName, size: $0.estimatedSize)
                }
                do {
                    let resp = try await client.checkExistingPhotos(items: slice)
                    for aid in resp.backed_up_asset_ids {
                        verified.insert(aid)
                    }
                } catch {
                    lastError = error.localizedDescription
                    break
                }
            }
        }

        backedUpAssetIDs = verified
        scannedItems = scanned.map { item in
            var copy = item
            copy.isBackedUp = verified.contains(item.id)
            return copy
        }
        statusMessage = "扫描完成：共 \(scanned.count) 项 · 已同步 \(backedUpItems.count) 项 · 待同步 \(pendingItems.count) 项"
    }

    func startIncrementalSync(client: PhotoAPIClient) async {
        guard client.isAuthenticated, !isSyncing else { return }
        if scannedItems.isEmpty {
            await scanSelectedAlbums(client: client)
        }
        let queue = pendingItems
        guard !queue.isEmpty else {
            statusMessage = "所选相册已全部同步至家庭 NAS，无需重复上传"
            return
        }
        await runQueue(queue, client: client)
    }

    func cancelSync() {
        guard isSyncing else { return }
        cancelRequested = true
        isPausing = true
        statusMessage = "正在立即暂停..."
        activeHandle?.cancelAll()
        activeSyncTask?.cancel()
    }

    private func resetFileProgress() {
        activeFileProgress.removeAll()
        fileUploadedBytes = 0
        fileTotalBytes = 0
        transferSpeedBytesPerSec = 0
    }

    private func updateFileProgress(key: String, done: Int64, total: Int64, speed: Double) {
        activeFileProgress[key] = (done: done, total: total, speed: speed)
        var sumDone: Int64 = 0
        var sumTotal: Int64 = 0
        var sumSpeed: Double = 0
        for entry in activeFileProgress.values {
            sumDone += entry.done
            sumTotal += entry.total
            sumSpeed += entry.speed
        }
        fileUploadedBytes = sumDone
        fileTotalBytes = sumTotal
        if sumSpeed > 0 {
            transferSpeedBytesPerSec = sumSpeed
        }
    }

    private func clearFileProgress(key: String) {
        activeFileProgress.removeValue(forKey: key)
    }

    private func runQueue(_ queue: [LocalPhotoAsset], client: PhotoAPIClient) async {
        let handle = ActiveTransferHandle()
        activeHandle = handle
        cancelRequested = false
        isSyncing = true
        isPausing = false
        lastError = nil
        progressCurrent = 0
        progressTotal = queue.count
        resetFileProgress()
        UIApplication.shared.isIdleTimerDisabled = true

        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                self.isSyncing = false
                self.isPausing = false
                self.currentFileName = ""
                self.activeHandle = nil
                self.activeSyncTask = nil
                self.resetFileProgress()
                UIApplication.shared.isIdleTimerDisabled = false
            }

            _ = await client.resolveFastBaseURL()
            let isPublicRoute = client.activeTransferRoute.contains("公网")
            let smallThreshold: Int64 = 6 * 1024 * 1024

            var uploaded = 0
            var dup = 0
            var failed = 0
            let targetVis = self.defaultVisibility
            var idx = 0

            while idx < queue.count {
                if self.cancelRequested || handle.isCancelled || Task.isCancelled {
                    self.statusMessage = "已暂停：完成 \(uploaded + dup) 项，剩余 \(queue.count - idx) 项（下次同步自动断点续传）"
                    return
                }

                let first = queue[idx]
                let canPairSmall = isPublicRoute
                    && first.estimatedSize > 0
                    && first.estimatedSize < smallThreshold
                    && idx + 1 < queue.count
                    && queue[idx + 1].estimatedSize > 0
                    && queue[idx + 1].estimatedSize < smallThreshold

                if canPairSmall {
                    let second = queue[idx + 1]
                    self.progressCurrent = min(queue.count, idx + 2)
                    self.currentFileName = "\(first.origName) 等 2 项"
                    self.resetFileProgress()
                    self.statusMessage = "正在双文件流水线并发同步 (\(idx + 1)-\(idx + 2)/\(self.progressTotal))..."

                    let outcomes: [UploadOutcome] = await withTaskGroup(of: (Int, UploadOutcome).self) { group in
                        group.addTask {
                            let res = await self.uploadSingleAsset(
                                first,
                                visibility: targetVis,
                                client: client,
                                handle: handle,
                                concurrencyOverride: 2
                            )
                            return (0, res)
                        }
                        group.addTask {
                            let res = await self.uploadSingleAsset(
                                second,
                                visibility: targetVis,
                                client: client,
                                handle: handle,
                                concurrencyOverride: 2
                            )
                            return (1, res)
                        }
                        var results: [UploadOutcome] = []
                        for await (_, outcome) in group {
                            results.append(outcome)
                        }
                        return results
                    }

                    var sawCancel = false
                    var completedInPair = 0
                    for out in outcomes {
                        switch out {
                        case .uploaded:
                            uploaded += 1
                            completedInPair += 1
                        case .duplicate:
                            dup += 1
                            completedInPair += 1
                        case .cancelled:
                            sawCancel = true
                        case .failed:
                            failed += 1
                        }
                    }
                    if sawCancel {
                        self.lastError = nil
                        let remaining = max(0, queue.count - (idx + completedInPair))
                        self.statusMessage = "已暂停：完成 \(uploaded + dup) 项，剩余 \(remaining) 项（下次同步自动断点续传）"
                        return
                    }
                    idx += 2
                } else {
                    self.progressCurrent = idx + 1
                    self.currentFileName = first.origName
                    self.resetFileProgress()
                    self.statusMessage = "正在并发分片同步 (\(self.progressCurrent)/\(self.progressTotal)) · \(first.origName)"
                    let outcome = await self.uploadSingleAsset(
                        first,
                        visibility: targetVis,
                        client: client,
                        handle: handle,
                        concurrencyOverride: nil
                    )
                    switch outcome {
                    case .uploaded: uploaded += 1
                    case .duplicate: dup += 1
                    case .cancelled:
                        self.lastError = nil
                        self.statusMessage = "已暂停：完成 \(uploaded + dup) 项，剩余 \(queue.count - idx) 项（下次同步自动断点续传）"
                        return
                    case .failed: failed += 1
                    }
                    idx += 1
                }
            }
            self.statusMessage = "同步完成：新增 \(uploaded) · 去重 \(dup)\(failed > 0 ? " · 失败 \(failed)" : "")"
        }
        activeSyncTask = task
        await task.value
    }

    func uploadPickedPhotos(_ pickerItems: [PhotosPickerItem], client: PhotoAPIClient) async {
        guard client.isAuthenticated, !isSyncing, !pickerItems.isEmpty else { return }
        let handle = ActiveTransferHandle()
        activeHandle = handle
        cancelRequested = false
        isSyncing = true
        isPausing = false
        lastError = nil
        progressCurrent = 0
        progressTotal = pickerItems.count
        resetFileProgress()
        UIApplication.shared.isIdleTimerDisabled = true

        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                self.isSyncing = false
                self.isPausing = false
                self.currentFileName = ""
                self.activeHandle = nil
                self.activeSyncTask = nil
                self.resetFileProgress()
                UIApplication.shared.isIdleTimerDisabled = false
            }

            var uploaded = 0
            var dup = 0
            var failed = 0
            let targetVis = self.defaultVisibility

            for (idx, pick) in pickerItems.enumerated() {
                if self.cancelRequested || handle.isCancelled || Task.isCancelled {
                    self.statusMessage = "已暂停挑图上传：完成 \(uploaded + dup) 项，剩余 \(pickerItems.count - idx) 项"
                    return
                }
                self.progressCurrent = idx + 1
                self.currentFileName = "所选项目 \(self.progressCurrent)"
                self.resetFileProgress()
                self.statusMessage = "正在无损分片上传 (\(self.progressCurrent)/\(self.progressTotal))..."

                if let localID = pick.itemIdentifier,
                   let asset = PHAsset.fetchAssets(withLocalIdentifiers: [localID], options: nil).firstObject {
                    let resources = PHAssetResource.assetResources(for: asset)
                    let isVid = asset.mediaType == .video
                    let primary = Self.pickPrimaryResource(from: resources, isVideo: isVid)
                    let preferFull = primary?.type == .fullSizePhoto
                    let paired = isVid ? nil : Self.pickPairedVideoResource(from: resources, preferFullSize: preferFull)
                    let item = LocalPhotoAsset(
                        id: asset.localIdentifier,
                        asset: asset,
                        origName: primary?.originalFilename ?? (isVid ? "video.mov" : "photo.jpg"),
                        estimatedSize: 0,
                        isVideo: isVid,
                        isLivePhoto: !isVid && (paired != nil || asset.mediaSubtypes.contains(.photoLive)),
                        creationDate: asset.creationDate,
                        isBackedUp: false
                    )
                    let outcome = await self.uploadSingleAsset(item, visibility: targetVis, client: client, handle: handle)
                    switch outcome {
                    case .uploaded: uploaded += 1
                    case .duplicate: dup += 1
                    case .cancelled:
                        self.lastError = nil
                        self.statusMessage = "已暂停挑图上传：完成 \(uploaded + dup) 项，剩余 \(pickerItems.count - idx) 项"
                        return
                    case .failed: failed += 1
                    }
                } else {
                    if let movie = try? await pick.loadTransferable(type: PickedMovieFile.self) {
                        defer { try? FileManager.default.removeItem(at: movie.url) }
                        do {
                            let sha = try Self.streamingSHA256(fileURL: movie.url)
                            let iso = ISO8601DateFormatter().string(from: Date())
                            let thumb = Self.generateVideoThumbnail(from: AVURLAsset(url: movie.url))
                            let resp = try await client.uploadPhotoChunked(
                                fileURL: movie.url,
                                origName: movie.url.lastPathComponent,
                                assetID: pick.itemIdentifier ?? "",
                                mediaType: "video",
                                takenAtISO: iso,
                                width: 0, height: 0, duration: 0,
                                sha256: sha,
                                visibility: targetVis,
                                latitude: nil, longitude: nil, altitude: nil, locationName: "",
                                exif: nil,
                                thumbJPEGData: thumb,
                                liveVideoFileURL: nil, liveVideoOrigName: nil, liveVideoSHA256: nil,
                                handle: handle,
                                onProgress: { [weak self] done, total, speed in
                                    self?.fileUploadedBytes = done
                                    self?.fileTotalBytes = total
                                    self?.transferSpeedBytesPerSec = speed
                                }
                            )
                            if resp.verified { uploaded += 1 } else { failed += 1 }
                        } catch is CancellationError {
                            self.lastError = nil
                            self.statusMessage = "已暂停挑图上传：完成 \(uploaded + dup) 项，剩余 \(pickerItems.count - idx) 项"
                            return
                        } catch {
                            self.lastError = error.localizedDescription
                            failed += 1
                        }
                    } else if let data = try? await pick.loadTransferable(type: Data.self) {
                        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("xph_raw_\(UUID().uuidString).jpg")
                        defer { try? FileManager.default.removeItem(at: tempURL) }
                        do {
                            try data.write(to: tempURL)
                            let sha = try Self.streamingSHA256(fileURL: tempURL)
                            let exif = Self.extractExif(from: tempURL, fallbackDate: Date())
                            let thumb = UIImage(data: data).flatMap { Self.resizedJPEG(from: $0, maxSide: 480) }
                            let iso = ISO8601DateFormatter().string(from: Date())
                            let resp = try await client.uploadPhotoChunked(
                                fileURL: tempURL,
                                origName: "photo_\(idx + 1).jpg",
                                assetID: pick.itemIdentifier ?? "",
                                mediaType: "image",
                                takenAtISO: iso,
                                width: 0, height: 0, duration: 0,
                                sha256: sha,
                                visibility: targetVis,
                                latitude: nil, longitude: nil, altitude: nil, locationName: "",
                                exif: exif,
                                thumbJPEGData: thumb,
                                liveVideoFileURL: nil, liveVideoOrigName: nil, liveVideoSHA256: nil,
                                handle: handle,
                                onProgress: { [weak self] done, total, speed in
                                    self?.fileUploadedBytes = done
                                    self?.fileTotalBytes = total
                                    self?.transferSpeedBytesPerSec = speed
                                }
                            )
                            if resp.verified { uploaded += 1 } else { failed += 1 }
                        } catch is CancellationError {
                            self.lastError = nil
                            self.statusMessage = "已暂停挑图上传：完成 \(uploaded + dup) 项，剩余 \(pickerItems.count - idx) 项"
                            return
                        } catch {
                            self.lastError = error.localizedDescription
                            failed += 1
                        }
                    } else {
                        failed += 1
                    }
                }
            }
            self.statusMessage = "挑图上传完成：新增 \(uploaded) · 去重 \(dup)\(failed > 0 ? " · 失败 \(failed)" : "")"
        }
        activeSyncTask = task
        await task.value
    }

    private enum UploadOutcome { case uploaded, duplicate, cancelled, failed }

    private func uploadSingleAsset(
        _ item: LocalPhotoAsset,
        visibility: PhotoVisibility,
        client: PhotoAPIClient,
        handle: ActiveTransferHandle,
        concurrencyOverride: Int? = nil
    ) async -> UploadOutcome {
        let progressKey = item.id
        defer { self.clearFileProgress(key: progressKey) }
        do {
            if handle.isCancelled || Task.isCancelled { return .cancelled }
            let exportedURL = try await Self.exportOriginalAssetToTemp(asset: item.asset, origName: item.origName, handle: handle)
            defer { try? FileManager.default.removeItem(at: exportedURL) }

            if handle.isCancelled || Task.isCancelled { return .cancelled }
            let localSHA = try Self.streamingSHA256(fileURL: exportedURL)
            let isoFormatter = ISO8601DateFormatter()
            isoFormatter.formatOptions = [.withInternetDateTime]
            isoFormatter.timeZone = TimeZone.current
            let takenISO = isoFormatter.string(from: item.creationDate ?? Date())

            let thumbData = await Self.generateThumbnail(for: item.asset)

            let resources = PHAssetResource.assetResources(for: item.asset)
            let primary = Self.pickPrimaryResource(from: resources, isVideo: item.isVideo)
            let preferFull = primary?.type == .fullSizePhoto

            var liveURL: URL?
            var liveName: String?
            var liveSHA: String?
            if !item.isVideo && item.isLivePhoto, !handle.isCancelled, !Task.isCancelled,
               let paired = try? await Self.exportPairedLiveVideo(asset: item.asset, preferFullSize: preferFull, handle: handle) {
                liveURL = paired.url
                liveName = paired.origName
                liveSHA = try? Self.streamingSHA256(fileURL: paired.url)
            }
            defer {
                if let lv = liveURL { try? FileManager.default.removeItem(at: lv) }
            }

            if handle.isCancelled || Task.isCancelled { return .cancelled }
            let exif = item.isVideo ? nil : Self.extractExif(from: exportedURL, fallbackDate: item.creationDate)
            let loc = item.asset.location
            let lat = loc?.coordinate.latitude
            let lon = loc?.coordinate.longitude
            let alt = loc?.altitude
            let placeName = await reverseGeocodeCached(location: loc, handle: handle)

            if handle.isCancelled || Task.isCancelled { return .cancelled }
            let resp = try await client.uploadPhotoChunked(
                fileURL: exportedURL,
                origName: item.origName,
                assetID: item.id,
                mediaType: item.isVideo ? "video" : "image",
                takenAtISO: takenISO,
                width: item.asset.pixelWidth,
                height: item.asset.pixelHeight,
                duration: item.asset.duration,
                sha256: localSHA,
                visibility: visibility,
                latitude: lat,
                longitude: lon,
                altitude: alt,
                locationName: placeName,
                exif: exif,
                thumbJPEGData: thumbData,
                liveVideoFileURL: liveURL,
                liveVideoOrigName: liveName,
                liveVideoSHA256: liveSHA,
                handle: handle,
                concurrencyOverride: concurrencyOverride,
                onProgress: { [weak self] done, total, speed in
                    self?.updateFileProgress(key: progressKey, done: done, total: total, speed: speed)
                }
            )

            if resp.verified && resp.sha256.lowercased() == localSHA.lowercased() {
                backedUpAssetIDs.insert(item.id)
                if let pos = scannedItems.firstIndex(where: { $0.id == item.id }) {
                    scannedItems[pos].isBackedUp = true
                }
                return resp.status == "duplicate" ? .duplicate : .uploaded
            }
            lastError = "\(item.origName) SHA-256 校验未通过"
            return .failed
        } catch is CancellationError {
            return .cancelled
        } catch {
            if let uErr = error as? URLError, uErr.code == .cancelled {
                return .cancelled
            }
            if handle.isCancelled || Task.isCancelled {
                return .cancelled
            }
            lastError = "\(item.origName): \(error.localizedDescription)"
            return .failed
        }
    }

    /// 仅清理已通过 SHA-256 核验的手机本地照片（绝不删除 NAS 原件）
    func cleanBackedUpLocalPhotos(_ items: [LocalPhotoAsset], client: PhotoAPIClient) async throws -> Int {
        let verified = items.filter { backedUpAssetIDs.contains($0.id) }.map(\.asset)
        guard !verified.isEmpty else { return 0 }
        isCleaning = true
        defer { isCleaning = false }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets(verified as NSArray)
        }
        await scanSelectedAlbums(client: client)
        return verified.count
    }

    private func reverseGeocodeCached(location: CLLocation?, handle: ActiveTransferHandle) async -> String {
        guard let location, !handle.isCancelled, !Task.isCancelled else { return "" }
        let key = String(format: "%.2f,%.2f", location.coordinate.latitude, location.coordinate.longitude)
        if let hit = geocodeCache[key] { return hit }
        let geocoder = CLGeocoder()
        handle.addGeocoder(geocoder)
        defer { handle.removeGeocoder(geocoder) }

        let place: String = await withTaskGroup(of: String.self) { group in
            group.addTask {
                await withCheckedContinuation { cont in
                    geocoder.reverseGeocodeLocation(location) { placemarks, _ in
                        guard let pm = placemarks?.first else {
                            cont.resume(returning: "")
                            return
                        }
                        let parts = [pm.administrativeArea, pm.locality, pm.subLocality, pm.name]
                            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                            .filter { !$0.isEmpty }
                        var dedup: [String] = []
                        for p in parts where !dedup.contains(p) { dedup.append(p) }
                        cont.resume(returning: dedup.prefix(3).joined(separator: " · "))
                    }
                }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                geocoder.cancelGeocode()
                return ""
            }
            let first = await group.next() ?? ""
            group.cancelAll()
            return first
        }
        if !place.isEmpty {
            geocodeCache[key] = place
        }
        return place
    }

    // MARK: - Helpers
    nonisolated private static func pickPrimaryResource(from resources: [PHAssetResource], isVideo: Bool) -> PHAssetResource? {
        if isVideo {
            return resources.first(where: { $0.type == .fullSizeVideo })
                ?? resources.first(where: { $0.type == .video })
                ?? resources.first
        }
        return resources.first(where: { $0.type == .fullSizePhoto })
            ?? resources.first(where: { $0.type == .photo })
            ?? resources.first
    }

    nonisolated private static func pickPairedVideoResource(from resources: [PHAssetResource], preferFullSize: Bool) -> PHAssetResource? {
        if preferFullSize {
            return resources.first(where: { $0.type == .fullSizePairedVideo })
                ?? resources.first(where: { $0.type == .pairedVideo })
        }
        return resources.first(where: { $0.type == .pairedVideo })
            ?? resources.first(where: { $0.type == .fullSizePairedVideo })
    }

    nonisolated private static func streamResourceToFile(
        resource: PHAssetResource,
        to tempURL: URL,
        handle: ActiveTransferHandle
    ) async throws {
        FileManager.default.createFile(atPath: tempURL.path, contents: nil)
        let outHandle = try FileHandle(forWritingTo: tempURL)
        let opts = PHAssetResourceRequestOptions()
        opts.isNetworkAccessAllowed = true

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            var writeError: Error?
            var finished = false
            var createdReqID: PHAssetResourceDataRequestID?
            let stateLock = NSLock()
            func finishOnce(_ result: Result<Void, Error>) {
                stateLock.lock()
                if finished {
                    stateLock.unlock()
                    return
                }
                finished = true
                let reqToRemove = createdReqID
                stateLock.unlock()
                try? outHandle.close()
                if let reqToRemove {
                    handle.removePhotoRequestID(reqToRemove)
                }
                switch result {
                case .success:
                    cont.resume(returning: ())
                case .failure(let err):
                    try? FileManager.default.removeItem(at: tempURL)
                    cont.resume(throwing: err)
                }
            }

            let reqID = PHAssetResourceManager.default().requestData(
                for: resource,
                options: opts,
                dataReceivedHandler: { chunk in
                    stateLock.lock()
                    if finished || writeError != nil || handle.isCancelled {
                        stateLock.unlock()
                        return
                    }
                    do {
                        try outHandle.write(contentsOf: chunk)
                    } catch {
                        writeError = error
                    }
                    stateLock.unlock()
                },
                completionHandler: { error in
                    stateLock.lock()
                    let localErr = writeError
                    stateLock.unlock()
                    if handle.isCancelled {
                        finishOnce(.failure(CancellationError()))
                    } else if let localErr {
                        finishOnce(.failure(localErr))
                    } else if let error {
                        finishOnce(.failure(error))
                    } else {
                        finishOnce(.success(()))
                    }
                }
            )
            stateLock.lock()
            createdReqID = reqID
            let alreadyDone = finished
            stateLock.unlock()
            if !alreadyDone {
                handle.addPhotoRequestID(reqID)
            }
        }
    }

    nonisolated private static func exportOriginalAssetToTemp(
        asset: PHAsset,
        origName: String,
        handle: ActiveTransferHandle
    ) async throws -> URL {
        let resources = PHAssetResource.assetResources(for: asset)
        guard let resource = pickPrimaryResource(from: resources, isVideo: asset.mediaType == .video) else {
            throw NSError(domain: "XiaoOPhoto", code: -1, userInfo: [NSLocalizedDescriptionKey: "未找到可用原件"])
        }
        let ext = (origName as NSString).pathExtension
        let safeExt = ext.isEmpty ? (asset.mediaType == .video ? "mov" : "jpg") : ext
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("xph_orig_\(UUID().uuidString).\(safeExt)")
        try await streamResourceToFile(resource: resource, to: tempURL, handle: handle)
        return tempURL
    }

    nonisolated private static func exportPairedLiveVideo(
        asset: PHAsset,
        preferFullSize: Bool,
        handle: ActiveTransferHandle
    ) async throws -> (url: URL, origName: String)? {
        let resources = PHAssetResource.assetResources(for: asset)
        guard let res = pickPairedVideoResource(from: resources, preferFullSize: preferFullSize) else { return nil }
        let name = res.originalFilename.isEmpty ? "live.MOV" : res.originalFilename
        let ext = (name as NSString).pathExtension
        let safeExt = ext.isEmpty ? "mov" : ext
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("xph_lv_\(UUID().uuidString).\(safeExt)")
        try await streamResourceToFile(resource: res, to: tempURL, handle: handle)
        return (tempURL, name)
    }

    nonisolated private static func extractExif(from fileURL: URL, fallbackDate: Date?) -> PhotoExifSummary {
        var summary = PhotoExifSummary()
        summary.timezone = TimeZone.current.abbreviation() ?? ""
        guard let src = CGImageSourceCreateWithURL(fileURL as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any] else {
            return summary
        }
        if let cs = props[kCGImagePropertyColorModel as String] as? String {
            summary.colorSpace = cs
        }
        if let profile = props[kCGImagePropertyProfileName as String] as? String {
            summary.colorSpace = profile
        }
        if let tiff = props[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
            summary.make = (tiff[kCGImagePropertyTIFFMake as String] as? String) ?? ""
            summary.model = (tiff[kCGImagePropertyTIFFModel as String] as? String) ?? ""
        }
        if let exif = props[kCGImagePropertyExifDictionary as String] as? [String: Any] {
            summary.lens = (exif[kCGImagePropertyExifLensModel as String] as? String) ?? ""
            if let f = exif[kCGImagePropertyExifFocalLenIn35mmFilm as String] as? NSNumber {
                summary.focalLength = "\(f.intValue)mm"
            } else if let f = exif[kCGImagePropertyExifFocalLength as String] as? NSNumber {
                summary.focalLength = String(format: "%.0fmm", f.doubleValue)
            }
            if let fn = exif[kCGImagePropertyExifFNumber as String] as? NSNumber {
                summary.aperture = String(format: "f/%.2g", fn.doubleValue)
            }
            if let exp = exif[kCGImagePropertyExifExposureTime as String] as? NSNumber, exp.doubleValue > 0 {
                if exp.doubleValue < 1.0 {
                    summary.shutterSpeed = "1/\(Int((1.0 / exp.doubleValue).rounded()))s"
                } else {
                    summary.shutterSpeed = String(format: "%.1fs", exp.doubleValue)
                }
            }
            if let isos = exif[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber], let first = isos.first {
                summary.iso = "\(first.intValue)"
            }
        }
        return summary
    }

    nonisolated private static func streamingSHA256(fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 262_144) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    nonisolated private static func generateThumbnail(for asset: PHAsset) async -> Data? {
        await withCheckedContinuation { cont in
            let opts = PHImageRequestOptions()
            opts.deliveryMode = .highQualityFormat
            opts.resizeMode = .fast
            opts.isNetworkAccessAllowed = true
            var resumed = false
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: 480, height: 480),
                contentMode: .aspectFit,
                options: opts
            ) { img, info in
                if resumed { return }
                let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                let cancelled = (info?[PHImageCancelledKey] as? Bool) ?? false
                let hasErr = info?[PHImageErrorKey] != nil
                if degraded && !cancelled && !hasErr { return }
                resumed = true
                cont.resume(returning: img?.jpegData(compressionQuality: 0.80))
            }
        }
    }

    nonisolated private static func resizedJPEG(from image: UIImage, maxSide: CGFloat) -> Data? {
        let sz = image.size
        guard sz.width > 0, sz.height > 0 else { return image.jpegData(compressionQuality: 0.80) }
        let ratio = min(1.0, maxSide / max(sz.width, sz.height))
        let target = CGSize(width: max(1, (sz.width * ratio).rounded()), height: max(1, (sz.height * ratio).rounded()))
        let renderer = UIGraphicsImageRenderer(size: target)
        return renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: target)) }.jpegData(compressionQuality: 0.80)
    }

    nonisolated private static func generateVideoThumbnail(from asset: AVAsset) -> Data? {
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 480, height: 480)
        if let cg = try? gen.copyCGImage(at: .zero, actualTime: nil) {
            return UIImage(cgImage: cg).jpegData(compressionQuality: 0.80)
        }
        return nil
    }
}

// MARK: - 无损下载回 iPhone 相册（保留实况 + GPS 定位 + 拍摄时间 + EXIF）
enum LosslessDownloader {
    static func saveToPhotoLibrary(photo: RemotePhotoItem, client: PhotoAPIClient) async throws -> String {
        let auth = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if auth == .notDetermined {
            let granted = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard granted == .authorized || granted == .limited else {
                throw PhotoAPIError.forbidden("请允许 XiaoO 相册写入您的 iPhone 相册")
            }
        } else if auth == .denied || auth == .restricted {
            throw PhotoAPIError.forbidden("请在系统设置中允许 XiaoO 相册添加照片")
        }

        let createdDate = photoParseISODate(photo.taken_at)
        let restoredLocation: CLLocation? = {
            guard let lat = photo.latitude, let lon = photo.longitude,
                  abs(lat) > 0.0001 || abs(lon) > 0.0001 else { return nil }
            let coord = CLLocationCoordinate2D(latitude: lat, longitude: lon)
            if let alt = photo.altitude {
                return CLLocation(
                    coordinate: coord,
                    altitude: alt,
                    horizontalAccuracy: 10,
                    verticalAccuracy: 10,
                    timestamp: createdDate ?? Date()
                )
            }
            return CLLocation(latitude: lat, longitude: lon)
        }()

        if photo.isLivePhoto {
            let imgURL = try await client.downloadToTemp(
                path: "/api/v2/photos/\(photo.id)/raw?download=1",
                origName: photo.orig_name
            )
            let lvURL = try await client.downloadToTemp(
                path: "/api/v2/photos/\(photo.id)/live?download=1",
                origName: "\((photo.orig_name as NSString).deletingPathExtension).MOV"
            )
            defer {
                try? FileManager.default.removeItem(at: imgURL.deletingLastPathComponent())
                try? FileManager.default.removeItem(at: lvURL.deletingLastPathComponent())
            }
            let pOpts = PHAssetResourceCreationOptions()
            pOpts.originalFilename = photo.orig_name
            pOpts.shouldMoveFile = false

            let vOpts = PHAssetResourceCreationOptions()
            vOpts.originalFilename = lvURL.lastPathComponent
            vOpts.shouldMoveFile = false

            try await PHPhotoLibrary.shared().performChanges {
                let req = PHAssetCreationRequest.forAsset()
                req.addResource(with: .photo, fileURL: imgURL, options: pOpts)
                req.addResource(with: .pairedVideo, fileURL: lvURL, options: vOpts)
                if let createdDate { req.creationDate = createdDate }
                if let restoredLocation { req.location = restoredLocation }
            }
            return "已无损存回实况图（保留配对视频、时间与定位）"
        } else if photo.isVideo {
            let vURL = try await client.downloadToTemp(
                path: "/api/v2/photos/\(photo.id)/raw?download=1",
                origName: photo.orig_name
            )
            defer { try? FileManager.default.removeItem(at: vURL.deletingLastPathComponent()) }
            let opts = PHAssetResourceCreationOptions()
            opts.originalFilename = photo.orig_name
            opts.shouldMoveFile = false

            try await PHPhotoLibrary.shared().performChanges {
                let req = PHAssetCreationRequest.forAsset()
                req.addResource(with: .video, fileURL: vURL, options: opts)
                if let createdDate { req.creationDate = createdDate }
                if let restoredLocation { req.location = restoredLocation }
            }
            return "已无损存回原视频（保留拍摄时间与定位）"
        } else {
            let imgURL = try await client.downloadToTemp(
                path: "/api/v2/photos/\(photo.id)/raw?download=1",
                origName: photo.orig_name
            )
            defer { try? FileManager.default.removeItem(at: imgURL.deletingLastPathComponent()) }
            let opts = PHAssetResourceCreationOptions()
            opts.originalFilename = photo.orig_name
            opts.shouldMoveFile = false

            try await PHPhotoLibrary.shared().performChanges {
                let req = PHAssetCreationRequest.forAsset()
                req.addResource(with: .photo, fileURL: imgURL, options: opts)
                if let createdDate { req.creationDate = createdDate }
                if let restoredLocation { req.location = restoredLocation }
            }
            return "已无损存回原图（保留 EXIF、时间与定位）"
        }
    }
}
