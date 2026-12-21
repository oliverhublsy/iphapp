import AVFoundation
import CryptoKit
import Foundation
import Photos
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private struct PickedVideoFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { video in
            SentTransferredFile(video.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let dest = FileManager.default.temporaryDirectory
                .appendingPathComponent("xiaoo_picked_vid_\(UUID().uuidString).\(ext)")
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: received.file, to: dest)
            return Self(url: dest)
        }
    }
}

struct LocalPhotoItem: Identifiable {
    let id: String              // PHAsset.localIdentifier
    let asset: PHAsset
    let origName: String
    let estimatedSize: Int64
    let isVideo: Bool
    let isLivePhoto: Bool
    let creationDate: Date?
    var isBackedUp: Bool
}

@MainActor
final class PhotoBackupManager: ObservableObject {
    @Published var authStatus: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published var includeVideos: Bool = true
    @Published var isScanning: Bool = false
    @Published var isBackingUp: Bool = false
    @Published var isDeleting: Bool = false

    @Published var allLocalItems: [LocalPhotoItem] = []
    @Published var backedUpAssetIDs: Set<String> = []
    @Published var progressCurrent: Int = 0
    @Published var progressTotal: Int = 0
    @Published var currentFileName: String = ""
    @Published var statusMessage: String = "点击“扫描对比”查看手机与香橙派 NAS 备份差异"
    @Published var lastError: String?

    private var cancelRequested = false

    var pendingItems: [LocalPhotoItem] {
        allLocalItems.filter { !backedUpAssetIDs.contains($0.id) }
    }

    var backedUpItems: [LocalPhotoItem] {
        allLocalItems.filter { backedUpAssetIDs.contains($0.id) }
    }

    var releasableBytes: Int64 {
        backedUpItems.reduce(0) { $0 + $1.estimatedSize }
    }

    var pendingBytes: Int64 {
        pendingItems.reduce(0) { $0 + $1.estimatedSize }
    }

    func requestPermissionAndScan(client: NASClient) async {
        let current = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if current == .notDetermined {
            let granted = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            authStatus = granted
        } else {
            authStatus = current
        }

        guard authStatus == .authorized || authStatus == .limited else {
            statusMessage = "请在 iPhone 设置 → 隐私与安全性 → 照片 中允许 XiaoO 访问相册"
            return
        }
        await scanLocalLibrary(client: client)
    }

    func scanLocalLibrary(client: NASClient) async {
        isScanning = true
        lastError = nil
        statusMessage = "正在扫描 iPhone 相册..."
        defer { isScanning = false }

        let includeVid = includeVideos
        let scanned: [LocalPhotoItem] = await Task.detached(priority: .userInitiated) {
            let opts = PHFetchOptions()
            opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            if !includeVid {
                opts.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
            } else {
                opts.predicate = NSPredicate(
                    format: "mediaType == %d OR mediaType == %d",
                    PHAssetMediaType.image.rawValue,
                    PHAssetMediaType.video.rawValue
                )
            }
            let fetchResult = PHAsset.fetchAssets(with: opts)
            var list: [LocalPhotoItem] = []
            list.reserveCapacity(fetchResult.count)
            fetchResult.enumerateObjects { asset, _, _ in
                let resources = PHAssetResource.assetResources(for: asset)
                let isVid = (asset.mediaType == .video)
                let primary = Self.pickPrimaryResource(from: resources, isVideo: isVid)
                let preferFull = (primary?.type == .fullSizePhoto)
                let pairedVid = isVid ? nil : Self.pickPairedVideoResource(from: resources, preferFullSize: preferFull)
                let isLive = !isVid && (pairedVid != nil || asset.mediaSubtypes.contains(.photoLive))
                let fname = primary?.originalFilename ?? (isVid ? "video.mov" : "photo.jpg")
                let primarySize = (primary?.value(forKey: "fileSize") as? NSNumber)?.int64Value ?? 0
                let pairedSize = (pairedVid?.value(forKey: "fileSize") as? NSNumber)?.int64Value ?? 0
                list.append(
                    LocalPhotoItem(
                        id: asset.localIdentifier,
                        asset: asset,
                        origName: fname,
                        estimatedSize: primarySize + pairedSize,
                        isVideo: isVid,
                        isLivePhoto: isLive,
                        creationDate: asset.creationDate,
                        isBackedUp: false
                    )
                )
            }
            return list
        }.value

        var verifiedSet = Set<String>()
        if client.isAuthenticated && !scanned.isEmpty {
            statusMessage = "正在与香橙派 NAS 比对已备份清单 (\(scanned.count) 项)..."
            let chunkSize = 300
            for start in stride(from: 0, to: scanned.count, by: chunkSize) {
                let end = min(start + chunkSize, scanned.count)
                let checkSlice = scanned[start..<end].map {
                    NASPhotoCheckItem(asset_id: $0.id, orig_name: $0.origName, size: $0.estimatedSize)
                }
                do {
                    let resp = try await client.checkExistingPhotos(items: checkSlice)
                    for aid in resp.backed_up_asset_ids {
                        verifiedSet.insert(aid)
                    }
                } catch {
                    lastError = error.localizedDescription
                    break
                }
            }
        }

        backedUpAssetIDs = verifiedSet
        allLocalItems = scanned.map { item in
            var copy = item
            copy.isBackedUp = verifiedSet.contains(item.id)
            return copy
        }

        let pendCount = pendingItems.count
        let doneCount = backedUpItems.count
        if !client.isAuthenticated {
            statusMessage = "本地共 \(scanned.count) 项，登录香橙派 NAS 后即可自动去重比对"
        } else {
            statusMessage = "扫描完成：共 \(scanned.count) 项 · 已备份 \(doneCount) 项 · 待备份 \(pendCount) 项"
        }
    }

    func startIncrementalBackup(client: NASClient) async {
        guard client.isAuthenticated else {
            lastError = "请先连接并登录香橙派个人服务器"
            return
        }
        guard !isBackingUp else { return }
        if allLocalItems.isEmpty {
            await requestPermissionAndScan(client: client)
        }
        let queue = pendingItems
        guard !queue.isEmpty else {
            statusMessage = "所有照片均已备份到香橙派 NAS，无需重复上传"
            return
        }
        await runBackupQueue(queue, client: client, modeTitle: "备份")
    }

    func backupSelectedItems(_ items: [LocalPhotoItem], client: NASClient) async {
        guard client.isAuthenticated else {
            lastError = "请先连接并登录香橙派个人服务器"
            return
        }
        guard !isBackingUp else { return }
        guard !items.isEmpty else {
            statusMessage = "请先选择要上传的照片或视频"
            return
        }
        await runBackupQueue(items, client: client, modeTitle: "自选上传")
    }

    func uploadPickedPhotos(_ pickerItems: [PhotosPickerItem], client: NASClient) async {
        guard client.isAuthenticated else {
            lastError = "请先连接并登录香橙派个人服务器"
            return
        }
        guard !isBackingUp, !pickerItems.isEmpty else { return }

        cancelRequested = false
        isBackingUp = true
        lastError = nil
        progressCurrent = 0
        progressTotal = pickerItems.count
        UIApplication.shared.isIdleTimerDisabled = true
        defer {
            isBackingUp = false
            currentFileName = ""
            UIApplication.shared.isIdleTimerDisabled = false
        }

        var uploadedCount = 0
        var dupCount = 0
        var failedCount = 0

        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime]

        for (idx, pickerItem) in pickerItems.enumerated() {
            if cancelRequested {
                statusMessage = "已暂停自选上传：成功 \(uploadedCount + dupCount) 项，剩余 \(pickerItems.count - idx) 项"
                return
            }

            progressCurrent = idx + 1
            currentFileName = "所选项目 \(progressCurrent)"
            statusMessage = "正在自选上传 (\(progressCurrent)/\(progressTotal))..."

            // 路径 A：优先通过 itemIdentifier 读取原始 PHAsset（100% 无损原文件）
            if let localID = pickerItem.itemIdentifier,
               let asset = PHAsset.fetchAssets(withLocalIdentifiers: [localID], options: nil).firstObject {
                let resources = PHAssetResource.assetResources(for: asset)
                let isVid = (asset.mediaType == .video)
                let primary = Self.pickPrimaryResource(from: resources, isVideo: isVid)
                let preferFull = (primary?.type == .fullSizePhoto)
                let pairedVid = isVid ? nil : Self.pickPairedVideoResource(from: resources, preferFullSize: preferFull)
                let isLive = !isVid && (pairedVid != nil || asset.mediaSubtypes.contains(.photoLive))
                let fname = primary?.originalFilename ?? (isVid ? "video.mov" : "photo.jpg")
                let primarySize = (primary?.value(forKey: "fileSize") as? NSNumber)?.int64Value ?? 0
                let pairedSize = (pairedVid?.value(forKey: "fileSize") as? NSNumber)?.int64Value ?? 0
                let localItem = LocalPhotoItem(
                    id: asset.localIdentifier,
                    asset: asset,
                    origName: fname,
                    estimatedSize: primarySize + pairedSize,
                    isVideo: isVid,
                    isLivePhoto: isLive,
                    creationDate: asset.creationDate,
                    isBackedUp: backedUpAssetIDs.contains(asset.localIdentifier)
                )
                currentFileName = fname
                statusMessage = "正在自选上传 (\(progressCurrent)/\(progressTotal)): \(fname)"

                switch await uploadSingleLocalItem(localItem, client: client, isoFormatter: isoFormatter) {
                case .uploaded:
                    uploadedCount += 1
                case .duplicate:
                    dupCount += 1
                case .failed:
                    failedCount += 1
                }
                continue
            }

            // 路径 B：无完整 PHAsset 权限时，回退至 Transferable 导出并流式上传
            do {
                let isVideo = pickerItem.supportedContentTypes.contains {
                    $0.conforms(to: .movie) || $0.conforms(to: .video)
                }

                let tempURL: URL
                let origName: String
                let width: Int
                let height: Int
                let duration: Double
                let thumbData: Data?
                let mediaType: String

                if isVideo {
                    guard let pickedVideo = try await pickerItem.loadTransferable(type: PickedVideoFile.self) else {
                        failedCount += 1
                        lastError = "第 \(progressCurrent) 项视频读取失败"
                        continue
                    }
                    tempURL = pickedVideo.url
                    let ext = tempURL.pathExtension.isEmpty ? "mov" : tempURL.pathExtension
                    origName = "picked_\(Int(Date().timeIntervalSince1970))_\(idx).\(ext)"
                    mediaType = "video"

                    let avAsset = AVURLAsset(url: tempURL)
                    let cmDur = (try? await avAsset.load(.duration)) ?? .zero
                    duration = cmDur.seconds.isFinite && cmDur.seconds > 0 ? cmDur.seconds : 0
                    if let track = try? await avAsset.loadTracks(withMediaType: .video).first,
                       let natural = try? await track.load(.naturalSize) {
                        width = Int(abs(natural.width).rounded())
                        height = Int(abs(natural.height).rounded())
                    } else {
                        width = 0
                        height = 0
                    }
                    thumbData = Self.generateVideoThumbnail(from: avAsset)
                } else {
                    guard let data = try await pickerItem.loadTransferable(type: Data.self) else {
                        failedCount += 1
                        lastError = "第 \(progressCurrent) 项图片读取失败"
                        continue
                    }
                    let preferredExt = pickerItem.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
                    let safeExt = preferredExt.isEmpty ? "jpg" : preferredExt
                    origName = "picked_\(Int(Date().timeIntervalSince1970))_\(idx).\(safeExt)"
                    tempURL = FileManager.default.temporaryDirectory
                        .appendingPathComponent("xiaoo_picked_img_\(UUID().uuidString).\(safeExt)")
                    try data.write(to: tempURL, options: .atomic)
                    mediaType = "image"
                    duration = 0

                    if let uiImage = UIImage(data: data) {
                        width = Int((uiImage.size.width * uiImage.scale).rounded())
                        height = Int((uiImage.size.height * uiImage.scale).rounded())
                        thumbData = Self.resizedJPEGThumbnail(from: uiImage, maxSide: 480)
                    } else {
                        width = 0
                        height = 0
                        thumbData = nil
                    }
                }
                defer { try? FileManager.default.removeItem(at: tempURL) }

                currentFileName = origName
                statusMessage = "正在自选上传 (\(progressCurrent)/\(progressTotal)): \(origName)"

                let localSHA = try Self.streamingSHA256(fileURL: tempURL)
                let assetID = pickerItem.itemIdentifier ?? "picker_\(localSHA.prefix(16))"
                let takenISO = isoFormatter.string(from: Date())

                let resp = try await client.uploadPhotoFile(
                    fileURL: tempURL,
                    origName: origName,
                    assetID: assetID,
                    mediaType: mediaType,
                    takenAtISO: takenISO,
                    width: width,
                    height: height,
                    duration: duration,
                    sha256: localSHA,
                    thumbJPEGData: thumbData
                )

                if resp.verified && resp.sha256.lowercased() == localSHA.lowercased() {
                    if let realID = pickerItem.itemIdentifier {
                        backedUpAssetIDs.insert(realID)
                        if let pos = allLocalItems.firstIndex(where: { $0.id == realID }) {
                            allLocalItems[pos].isBackedUp = true
                        }
                    }
                    if resp.status == "duplicate" {
                        dupCount += 1
                    } else {
                        uploadedCount += 1
                    }
                } else {
                    failedCount += 1
                    lastError = "\(origName) 校验未通过"
                }
            } catch {
                failedCount += 1
                lastError = "第 \(progressCurrent) 项: \(error.localizedDescription)"
            }
        }

        statusMessage = "自选上传结束：新上传 \(uploadedCount) 项 · 秒传去重 \(dupCount) 项 · 失败 \(failedCount) 项"
    }

    private enum SingleUploadOutcome {
        case uploaded
        case duplicate
        case failed
    }

    private func runBackupQueue(_ queue: [LocalPhotoItem], client: NASClient, modeTitle: String) async {
        cancelRequested = false
        isBackingUp = true
        lastError = nil
        progressCurrent = 0
        progressTotal = queue.count
        UIApplication.shared.isIdleTimerDisabled = true
        defer {
            isBackingUp = false
            currentFileName = ""
            UIApplication.shared.isIdleTimerDisabled = false
        }

        var uploadedCount = 0
        var dupCount = 0
        var failedCount = 0

        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime]

        for (idx, item) in queue.enumerated() {
            if cancelRequested {
                statusMessage = "已暂停\(modeTitle)：成功 \(uploadedCount + dupCount) 项，剩余 \(queue.count - idx) 项"
                return
            }
            progressCurrent = idx + 1
            currentFileName = item.origName
            statusMessage = "正在\(modeTitle) (\(progressCurrent)/\(progressTotal)): \(item.origName)"

            switch await uploadSingleLocalItem(item, client: client, isoFormatter: isoFormatter) {
            case .uploaded:
                uploadedCount += 1
            case .duplicate:
                dupCount += 1
            case .failed:
                failedCount += 1
            }
        }

        statusMessage = "\(modeTitle)结束：新上传 \(uploadedCount) 项 · 秒传去重 \(dupCount) 项 · 失败 \(failedCount) 项"
    }

    private func uploadSingleLocalItem(
        _ item: LocalPhotoItem,
        client: NASClient,
        isoFormatter: ISO8601DateFormatter
    ) async -> SingleUploadOutcome {
        do {
            let resources = PHAssetResource.assetResources(for: item.asset)
            let primary = Self.pickPrimaryResource(from: resources, isVideo: item.isVideo)
            let preferFullSize = (primary?.type == .fullSizePhoto)

            let exportedURL = try await Self.exportOriginalAssetToTemp(asset: item.asset, origName: item.origName)
            defer { try? FileManager.default.removeItem(at: exportedURL) }

            let localSHA = try Self.streamingSHA256(fileURL: exportedURL)
            let thumbData = await Self.generateJPEGThumbnail(for: item.asset)
            let takenISO = item.creationDate.map { isoFormatter.string(from: $0) } ?? isoFormatter.string(from: Date())

            var liveVideoURL: URL?
            var liveVideoName: String?
            var liveVideoSHA: String?
            if !item.isVideo && item.isLivePhoto,
               let paired = try? await Self.exportPairedLiveVideoToTemp(asset: item.asset, preferFullSize: preferFullSize) {
                liveVideoURL = paired.url
                liveVideoName = paired.origName
                liveVideoSHA = try? Self.streamingSHA256(fileURL: paired.url)
            }
            defer {
                if let lvURL = liveVideoURL {
                    try? FileManager.default.removeItem(at: lvURL)
                }
            }

            let resp = try await client.uploadPhotoFile(
                fileURL: exportedURL,
                origName: item.origName,
                assetID: item.id,
                mediaType: item.isVideo ? "video" : "image",
                takenAtISO: takenISO,
                width: item.asset.pixelWidth,
                height: item.asset.pixelHeight,
                duration: item.asset.duration,
                sha256: localSHA,
                thumbJPEGData: thumbData,
                liveVideoFileURL: liveVideoURL,
                liveVideoOrigName: liveVideoName,
                liveVideoSHA256: liveVideoSHA
            )

            if resp.verified && resp.sha256.lowercased() == localSHA.lowercased() {
                backedUpAssetIDs.insert(item.id)
                if let pos = allLocalItems.firstIndex(where: { $0.id == item.id }) {
                    allLocalItems[pos].isBackedUp = true
                }
                return resp.status == "duplicate" ? .duplicate : .uploaded
            } else {
                lastError = "\(item.origName) 校验未通过"
                return .failed
            }
        } catch {
            lastError = "\(item.origName): \(error.localizedDescription)"
            return .failed
        }
    }

    func cancelBackup() {
        cancelRequested = true
    }

    /// 仅允许删除经过 NAS SHA-256 校验确认已安全备份的资产（移入 iPhone「最近删除」30 天可恢复）
    func deleteBackedUpAssets(_ items: [LocalPhotoItem], client: NASClient) async throws -> Int {
        let verifiedAssets = items.filter { backedUpAssetIDs.contains($0.id) }.map(\.asset)
        guard !verifiedAssets.isEmpty else { return 0 }

        isDeleting = true
        defer { isDeleting = false }

        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets(verifiedAssets as NSArray)
        }
        await scanLocalLibrary(client: client)
        return verifiedAssets.count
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

    nonisolated private static func pickPairedVideoResource(
        from resources: [PHAssetResource],
        preferFullSize: Bool
    ) -> PHAssetResource? {
        if preferFullSize {
            return resources.first(where: { $0.type == .fullSizePairedVideo })
                ?? resources.first(where: { $0.type == .pairedVideo })
        }
        return resources.first(where: { $0.type == .pairedVideo })
            ?? resources.first(where: { $0.type == .fullSizePairedVideo })
    }

    nonisolated private static func exportPairedLiveVideoToTemp(
        asset: PHAsset,
        preferFullSize: Bool
    ) async throws -> (url: URL, origName: String)? {
        let resources = PHAssetResource.assetResources(for: asset)
        guard let resource = pickPairedVideoResource(from: resources, preferFullSize: preferFullSize) else {
            return nil
        }
        let origName = resource.originalFilename.isEmpty ? "live.MOV" : resource.originalFilename
        let ext = (origName as NSString).pathExtension
        let safeExt = ext.isEmpty ? "mov" : ext
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("xiaoo_lv_\(UUID().uuidString).\(safeExt)")

        let opts = PHAssetResourceRequestOptions()
        opts.isNetworkAccessAllowed = true

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            PHAssetResourceManager.default().writeData(for: resource, toFile: tempURL, options: opts) { error in
                if let error {
                    cont.resume(throwing: error)
                } else {
                    cont.resume(returning: ())
                }
            }
        }
        return (tempURL, origName)
    }

    nonisolated private static func exportOriginalAssetToTemp(asset: PHAsset, origName: String) async throws -> URL {
        let resources = PHAssetResource.assetResources(for: asset)
        guard let resource = pickPrimaryResource(from: resources, isVideo: asset.mediaType == .video) else {
            throw NSError(domain: "XiaoOPhotoBackup", code: -1, userInfo: [NSLocalizedDescriptionKey: "未找到可用原文件资源"])
        }
        let ext = (origName as NSString).pathExtension
        let safeExt = ext.isEmpty ? (asset.mediaType == .video ? "mov" : "jpg") : ext
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("xiaoo_ph_\(UUID().uuidString).\(safeExt)")

        let opts = PHAssetResourceRequestOptions()
        opts.isNetworkAccessAllowed = true

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            PHAssetResourceManager.default().writeData(for: resource, toFile: tempURL, options: opts) { error in
                if let error {
                    cont.resume(throwing: error)
                } else {
                    cont.resume(returning: ())
                }
            }
        }
        return tempURL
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
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    nonisolated private static func generateJPEGThumbnail(for asset: PHAsset) async -> Data? {
        await withCheckedContinuation { cont in
            let opts = PHImageRequestOptions()
            opts.deliveryMode = .highQualityFormat
            opts.resizeMode = .fast
            opts.isNetworkAccessAllowed = true
            opts.isSynchronous = false

            var resumed = false
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: 480, height: 480),
                contentMode: .aspectFit,
                options: opts
            ) { image, info in
                if resumed { return }
                let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                let cancelled = (info?[PHImageCancelledKey] as? Bool) ?? false
                let hasError = info?[PHImageErrorKey] != nil
                if isDegraded && !cancelled && !hasError {
                    return
                }
                resumed = true
                cont.resume(returning: image?.jpegData(compressionQuality: 0.78))
            }
        }
    }

    nonisolated private static func resizedJPEGThumbnail(from image: UIImage, maxSide: CGFloat) -> Data? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return image.jpegData(compressionQuality: 0.78) }
        let ratio = min(1.0, maxSide / max(size.width, size.height))
        let target = CGSize(width: max(1, (size.width * ratio).rounded()), height: max(1, (size.height * ratio).rounded()))
        let renderer = UIGraphicsImageRenderer(size: target)
        let scaled = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return scaled.jpegData(compressionQuality: 0.78)
    }

    nonisolated private static func generateVideoThumbnail(from asset: AVAsset) -> Data? {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 480, height: 480)
        if let cgImg = try? generator.copyCGImage(at: .zero, actualTime: nil) {
            return UIImage(cgImage: cgImg).jpegData(compressionQuality: 0.78)
        }
        return nil
    }
}
