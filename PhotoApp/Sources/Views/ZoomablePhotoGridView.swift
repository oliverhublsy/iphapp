import SwiftUI
import UIKit

/// 基于 UIKit UICollectionView 的高性能仿 iOS 相册网格：
/// - 原生 UIPinchGestureRecognizer 双指捏合在 18 / 13 / 9 / 7 / 5 / 3 列间丝滑缩放
/// - 自动按「年」或「年-月」分组，日期头精准紧贴顶部悬浮控制栏吸顶
/// - 7 列及以上自动切换紧凑微缩略图，上万张照片流畅不卡顿
struct ZoomablePhotoGridView: UIViewControllerRepresentable {
    let photos: [RemotePhotoItem]
    @Binding var density: GridDensity
    let client: PhotoAPIClient
    let onSelectPhoto: (RemotePhotoItem) -> Void
    let onLoadMore: () -> Void
    let onRefresh: () -> Void
    var topInset: CGFloat = 76
    var bottomInset: CGFloat = 64

    func makeUIViewController(context: Context) -> ZoomablePhotoGridViewController {
        let vc = ZoomablePhotoGridViewController()
        vc.client = client
        vc.onSelectPhoto = onSelectPhoto
        vc.onLoadMore = onLoadMore
        vc.onRefresh = onRefresh
        vc.onDensityChanged = { newDensity in
            if density != newDensity {
                density = newDensity
            }
        }
        vc.updateContentInsets(top: topInset, bottom: bottomInset)
        vc.apply(photos: photos, density: density, animated: false)
        return vc
    }

    func updateUIViewController(_ uiViewController: ZoomablePhotoGridViewController, context: Context) {
        uiViewController.client = client
        uiViewController.onSelectPhoto = onSelectPhoto
        uiViewController.onLoadMore = onLoadMore
        uiViewController.onRefresh = onRefresh
        uiViewController.updateContentInsets(top: topInset, bottom: bottomInset)
        uiViewController.apply(photos: photos, density: density, animated: true)
    }
}

private struct PhotoSection {
    let key: String
    let title: String
    let items: [RemotePhotoItem]
}

final class ZoomablePhotoGridViewController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    var client: PhotoAPIClient!
    var onSelectPhoto: ((RemotePhotoItem) -> Void)?
    var onLoadMore: (() -> Void)?
    var onRefresh: (() -> Void)?
    var onDensityChanged: ((GridDensity) -> Void)?

    private var collectionView: UICollectionView!
    private let refreshControl = UIRefreshControl()
    private var sections: [PhotoSection] = []
    private var allPhotos: [RemotePhotoItem] = []
    private var currentDensity: GridDensity = .standard3
    private var lastPhotoCount = -1
    private var lastFirstID = -1
    private var lastLastID = -1
    private var pinchAccumulatedScale: CGFloat = 1.0
    private var lastPinchTriggerTime: TimeInterval = 0
    private var currentTopInset: CGFloat = 76
    private var currentBottomInset: CGFloat = 64
    private var hasAppliedInitialOffset = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        let layout = UICollectionViewFlowLayout()
        layout.sectionHeadersPinToVisibleBounds = true
        layout.minimumInteritemSpacing = currentDensity.spacing
        layout.minimumLineSpacing = currentDensity.spacing

        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .black
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.alwaysBounceVertical = true
        collectionView.showsVerticalScrollIndicator = true
        collectionView.indicatorStyle = .white
        collectionView.dataSource = self
        collectionView.delegate = self

        collectionView.register(PhotoGridCell.self, forCellWithReuseIdentifier: PhotoGridCell.reuseID)
        collectionView.register(
            PhotoSectionHeaderView.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
            withReuseIdentifier: PhotoSectionHeaderView.reuseID
        )

        refreshControl.tintColor = PhotoPalette.uiAccentBlue
        refreshControl.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        pinch.cancelsTouchesInView = false
        collectionView.addGestureRecognizer(pinch)

        view.addSubview(collectionView)
        applyEffectiveInsets()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyEffectiveInsets()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyEffectiveInsets()
    }

    private func applyEffectiveInsets() {
        guard isViewLoaded else { return }
        let effTop = view.safeAreaInsets.top + currentTopInset
        let effBottom = view.safeAreaInsets.bottom + currentBottomInset
        let target = UIEdgeInsets(top: effTop, left: 0, bottom: effBottom, right: 0)
        let changed = collectionView.contentInset != target
        if changed {
            collectionView.contentInset = target
            collectionView.scrollIndicatorInsets = target
        }
        if !hasAppliedInitialOffset && effTop > 0 {
            hasAppliedInitialOffset = true
            collectionView.contentOffset = CGPoint(x: 0, y: -effTop)
        }
    }

    func updateContentInsets(top: CGFloat, bottom: CGFloat) {
        let changed = abs(currentTopInset - top) > 0.5 || abs(currentBottomInset - bottom) > 0.5
        currentTopInset = top
        currentBottomInset = bottom
        if changed {
            applyEffectiveInsets()
        }
    }

    func apply(photos: [RemotePhotoItem], density: GridDensity, animated: Bool) {
        let densityChanged = density != currentDensity
        let firstID = photos.first?.id ?? -1
        let lastID = photos.last?.id ?? -1
        let dataChanged = photos.count != lastPhotoCount || firstID != lastFirstID || lastID != lastLastID
            || photos.map(\.visibility) != allPhotos.map(\.visibility)

        guard densityChanged || dataChanged || sections.isEmpty else { return }
        let oldSectionKeys = sections.map(\.key)
        allPhotos = photos
        currentDensity = density
        lastPhotoCount = photos.count
        lastFirstID = firstID
        lastLastID = lastID
        rebuildSections()
        let sectionsUnchanged = (oldSectionKeys == sections.map(\.key))

        guard isViewLoaded else { return }
        if refreshControl.isRefreshing && dataChanged {
            refreshControl.endRefreshing()
        }

        if let flow = collectionView.collectionViewLayout as? UICollectionViewFlowLayout {
            flow.minimumInteritemSpacing = currentDensity.spacing
            flow.minimumLineSpacing = currentDensity.spacing
        }

        if animated && densityChanged && !dataChanged && sectionsUnchanged {
            UIView.animate(
                withDuration: 0.28,
                delay: 0,
                usingSpringWithDamping: 0.86,
                initialSpringVelocity: 0.3,
                options: [.allowUserInteraction, .beginFromCurrentState]
            ) {
                self.collectionView.collectionViewLayout.invalidateLayout()
                self.collectionView.layoutIfNeeded()
                for cell in self.collectionView.visibleCells {
                    if let pCell = cell as? PhotoGridCell, let ip = self.collectionView.indexPath(for: cell),
                       ip.section < self.sections.count, ip.item < self.sections[ip.section].items.count {
                        let item = self.sections[ip.section].items[ip.item]
                        pCell.updateBadges(for: item, density: self.currentDensity)
                    }
                }
            }
        } else {
            collectionView.reloadData()
        }
    }

    private func rebuildSections() {
        let byYear = currentDensity.columns >= 7
        var orderedKeys: [String] = []
        var grouped: [String: (title: String, items: [RemotePhotoItem])] = [:]
        for item in allPhotos {
            let key: String
            let title: String
            if byYear {
                key = item.taken_at.count >= 4 ? String(item.taken_at.prefix(4)) : "0000"
                title = photoYearTitle(from: item.taken_at)
            } else {
                key = item.taken_at.count >= 7 ? String(item.taken_at.prefix(7)) : "0000-00"
                title = photoMonthTitle(from: item.taken_at)
            }
            if grouped[key] == nil {
                orderedKeys.append(key)
                grouped[key] = (title, [item])
            } else {
                grouped[key]?.items.append(item)
            }
        }
        sections = orderedKeys.compactMap { k in
            guard let entry = grouped[k] else { return nil }
            return PhotoSection(key: k, title: entry.title, items: entry.items)
        }
    }

    @objc private func handleRefresh() {
        onRefresh?()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            if self?.refreshControl.isRefreshing == true {
                self?.refreshControl.endRefreshing()
            }
        }
    }

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .began:
            pinchAccumulatedScale = 1.0
        case .changed:
            let now = CACurrentMediaTime()
            pinchAccumulatedScale *= gesture.scale
            gesture.scale = 1.0
            if now - lastPinchTriggerTime < 0.22 { return }
            if pinchAccumulatedScale < 0.80 {
                let next = currentDensity.nextDenser
                if next != currentDensity {
                    lastPinchTriggerTime = now
                    pinchAccumulatedScale = 1.0
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onDensityChanged?(next)
                }
            } else if pinchAccumulatedScale > 1.24 {
                let next = currentDensity.nextLarger
                if next != currentDensity {
                    lastPinchTriggerTime = now
                    pinchAccumulatedScale = 1.0
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onDensityChanged?(next)
                }
            }
        default:
            pinchAccumulatedScale = 1.0
        }
    }

    // MARK: - DataSource
    func numberOfSections(in collectionView: UICollectionView) -> Int {
        sections.count
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        sections[section].items.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: PhotoGridCell.reuseID, for: indexPath) as! PhotoGridCell
        let item = sections[indexPath.section].items[indexPath.item]
        cell.configure(item: item, density: currentDensity, client: client)
        return cell
    }

    func collectionView(
        _ collectionView: UICollectionView,
        viewForSupplementaryElementOfKind kind: String,
        at indexPath: IndexPath
    ) -> UICollectionReusableView {
        let header = collectionView.dequeueReusableSupplementaryView(
            ofKind: kind,
            withReuseIdentifier: PhotoSectionHeaderView.reuseID,
            for: indexPath
        ) as! PhotoSectionHeaderView
        let sec = sections[indexPath.section]
        header.configure(title: sec.title, count: sec.items.count, dense: currentDensity.columns >= 7)
        return header
    }

    // MARK: - Layout
    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        let cols = CGFloat(currentDensity.columns)
        let sp = currentDensity.spacing
        let sideInset: CGFloat = currentDensity.columns >= 13 ? 0 : (currentDensity.columns >= 7 ? 1 : 3)
        let available = max(1, collectionView.bounds.width - sideInset * 2 - sp * (cols - 1))
        let side = floor(available / cols)
        return CGSize(width: side, height: side)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        insetForSectionAt section: Int
    ) -> UIEdgeInsets {
        let sideInset: CGFloat = currentDensity.columns >= 13 ? 0 : (currentDensity.columns >= 7 ? 1 : 3)
        return UIEdgeInsets(top: 1, left: sideInset, bottom: currentDensity.columns >= 7 ? 6 : 12, right: sideInset)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        referenceSizeForHeaderInSection section: Int
    ) -> CGSize {
        CGSize(width: collectionView.bounds.width, height: 28)
    }

    // MARK: - Delegate
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        let item = sections[indexPath.section].items[indexPath.item]
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onSelectPhoto?(item)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        willDisplay cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        let secIdx = indexPath.section
        let prefetchThreshold = max(36, currentDensity.columns * 6)
        if secIdx == sections.count - 1 && indexPath.item >= max(0, sections[secIdx].items.count - prefetchThreshold) {
            onLoadMore?()
        }
    }
}

// MARK: - 吸顶日期头
private final class PhotoSectionHeaderView: UICollectionReusableView {
    static let reuseID = "PhotoSectionHeaderView"
    private let titleLabel = UILabel()
    private let countLabel = UILabel()
    private let hairline = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor.black.withAlphaComponent(0.88)

        titleLabel.textColor = .white
        titleLabel.font = .systemFont(ofSize: 14, weight: .bold)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        countLabel.textColor = UIColor(red: 0.56, green: 0.58, blue: 0.64, alpha: 1.0)
        countLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        countLabel.translatesAutoresizingMaskIntoConstraints = false

        hairline.backgroundColor = UIColor.white.withAlphaComponent(0.10)
        hairline.translatesAutoresizingMaskIntoConstraints = false

        addSubview(titleLabel)
        addSubview(countLabel)
        addSubview(hairline)
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            countLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            countLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            hairline.leadingAnchor.constraint(equalTo: leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: trailingAnchor),
            hairline.bottomAnchor.constraint(equalTo: bottomAnchor),
            hairline.heightAnchor.constraint(equalToConstant: 0.5)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(title: String, count: Int, dense: Bool) {
        titleLabel.text = title
        titleLabel.font = .systemFont(ofSize: dense ? 14 : 13.5, weight: .bold)
        countLabel.text = dense ? "\(count) 项 · 捏合缩放" : "\(count) 项 · 只读归档"
    }
}

// MARK: - 自适应密度缩略图 Cell
private final class PhotoGridCell: UICollectionViewCell {
    static let reuseID = "PhotoGridCell"

    private let imageView = UIImageView()
    private let liveBadge = UILabel()
    private let privateBadge = UILabel()
    private let privateDot = UIView()
    private let durationBadge = UILabel()
    private let ownerDot = UILabel()

    private var loadTask: Task<Void, Never>?
    private var currentPhotoID: Int = -1

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = UIColor(red: 0.08, green: 0.09, blue: 0.12, alpha: 1.0)
        contentView.clipsToBounds = true

        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.frame = contentView.bounds
        imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        contentView.addSubview(imageView)

        liveBadge.text = "实况"
        liveBadge.font = .systemFont(ofSize: 9, weight: .bold)
        liveBadge.textColor = .white
        liveBadge.backgroundColor = UIColor.black.withAlphaComponent(0.58)
        liveBadge.textAlignment = .center
        liveBadge.layer.cornerRadius = 7
        liveBadge.layer.masksToBounds = true
        liveBadge.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(liveBadge)

        privateBadge.font = .systemFont(ofSize: 9, weight: .bold)
        privateBadge.textColor = .white
        privateBadge.backgroundColor = PhotoPalette.uiViolet.withAlphaComponent(0.90)
        privateBadge.textAlignment = .center
        privateBadge.layer.cornerRadius = 7
        privateBadge.layer.masksToBounds = true
        privateBadge.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(privateBadge)

        privateDot.backgroundColor = PhotoPalette.uiViolet
        privateDot.layer.cornerRadius = 3
        privateDot.layer.borderColor = UIColor.black.cgColor
        privateDot.layer.borderWidth = 1
        privateDot.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(privateDot)

        durationBadge.font = .monospacedDigitSystemFont(ofSize: 9, weight: .bold)
        durationBadge.textColor = .white
        durationBadge.backgroundColor = UIColor.black.withAlphaComponent(0.62)
        durationBadge.textAlignment = .center
        durationBadge.layer.cornerRadius = 6
        durationBadge.layer.masksToBounds = true
        durationBadge.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(durationBadge)

        ownerDot.font = .systemFont(ofSize: 9, weight: .heavy)
        ownerDot.textColor = .white
        ownerDot.textAlignment = .center
        ownerDot.layer.cornerRadius = 9
        ownerDot.layer.borderColor = UIColor.black.withAlphaComponent(0.7).cgColor
        ownerDot.layer.borderWidth = 1.2
        ownerDot.layer.masksToBounds = true
        ownerDot.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(ownerDot)

        NSLayoutConstraint.activate([
            liveBadge.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
            liveBadge.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 4),
            liveBadge.heightAnchor.constraint(equalToConstant: 15),
            liveBadge.widthAnchor.constraint(greaterThanOrEqualToConstant: 28),

            privateBadge.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
            privateBadge.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 4),
            privateBadge.heightAnchor.constraint(equalToConstant: 15),
            privateBadge.widthAnchor.constraint(greaterThanOrEqualToConstant: 32),

            privateDot.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 2),
            privateDot.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -2),
            privateDot.widthAnchor.constraint(equalToConstant: 6),
            privateDot.heightAnchor.constraint(equalToConstant: 6),

            durationBadge.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4),
            durationBadge.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -4),
            durationBadge.heightAnchor.constraint(equalToConstant: 14),
            durationBadge.widthAnchor.constraint(greaterThanOrEqualToConstant: 30),

            ownerDot.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4),
            ownerDot.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 4),
            ownerDot.widthAnchor.constraint(equalToConstant: 18),
            ownerDot.heightAnchor.constraint(equalToConstant: 18)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        loadTask?.cancel()
        loadTask = nil
        currentPhotoID = -1
        imageView.image = nil
    }

    func updateBadges(for item: RemotePhotoItem, density: GridDensity) {
        let cols = density.columns
        contentView.layer.cornerRadius = cols >= 13 ? 0 : (cols >= 7 ? 1 : (cols == 5 ? 2.5 : 4))
        privateBadge.isHidden = !(item.isPrivate && cols <= 5)
        if item.isPrivate && cols <= 5 {
            privateBadge.text = cols == 3 ? " 私密·\(String(item.owner_name.prefix(2))) " : " 密 "
        }
        privateDot.isHidden = !(item.isPrivate && cols >= 7 && cols < 13)
        liveBadge.isHidden = !(item.isLivePhoto && !item.isPrivate && cols <= 3)
        durationBadge.isHidden = !(item.isVideo && cols <= 5)
        if item.isVideo {
            durationBadge.text = " \(photoFormatDuration(item.duration)) "
        }
        ownerDot.isHidden = !(cols <= 3)
        if cols <= 3 {
            ownerDot.text = item.owner_name.isEmpty ? "家" : String(item.owner_name.prefix(1))
            ownerDot.backgroundColor = photoUIColor(fromHex: item.owner_avatar_color)
        }
    }

    func configure(item: RemotePhotoItem, density: GridDensity, client: PhotoAPIClient) {
        currentPhotoID = item.id
        updateBadges(for: item, density: density)
        let micro = density.usesMicroThumb

        if let cached = PhotoThumbLoader.shared.cachedImage(photoId: item.id, micro: micro)
            ?? PhotoThumbLoader.shared.cachedImage(photoId: item.id, micro: false) {
            imageView.image = cached
            return
        }

        let path = micro ? "/api/v2/photos/\(item.id)/thumb?size=micro" : "/api/v2/photos/\(item.id)/thumb"
        guard let url = client.tokenizedURL(path) else { return }
        let fallbackURL = client.publicTokenizedURL(path)
        let targetID = item.id
        loadTask = Task { [weak self] in
            let img = await PhotoThumbLoader.shared.loadImage(
                url: url,
                fallbackURL: fallbackURL,
                photoId: targetID,
                micro: micro
            )
            await MainActor.run {
                guard let self, self.currentPhotoID == targetID, !Task.isCancelled else { return }
                self.imageView.image = img
            }
        }
    }
}
