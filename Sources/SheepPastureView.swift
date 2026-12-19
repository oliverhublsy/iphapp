import Foundation
import QuartzCore
import SwiftUI
import UIKit

// MARK: - SwiftUI 桥接视图：全屏可交互自主意识小羊牧场背景（同步实时天气 + 小黑球牧羊犬 + 双指2.5D调角 + 摇一摇/视差）
struct SheepPastureBackgroundView: UIViewRepresentable {
    var weatherKind: WeatherKind
    var tiltParallaxEnabled: Bool = true
    var onBlackBallTap: () -> Void

    func makeUIView(context: Context) -> SheepPastureStageView {
        let view = SheepPastureStageView()
        view.weatherKind = weatherKind
        view.tiltParallaxEnabled = tiltParallaxEnabled
        view.onBlackBallTap = onBlackBallTap
        return view
    }

    func updateUIView(_ uiView: SheepPastureStageView, context: Context) {
        if uiView.weatherKind != weatherKind {
            uiView.weatherKind = weatherKind
        }
        if uiView.tiltParallaxEnabled != tiltParallaxEnabled {
            uiView.tiltParallaxEnabled = tiltParallaxEnabled
        }
        uiView.onBlackBallTap = onBlackBallTap
    }
}

// MARK: - 小羊行为状态与情绪模型
private enum SheepState: Equatable {
    case wandering          // 悠闲散步
    case grazing            // 低头吃草
    case sleeping           // 蜷缩打呼噜睡觉
    case goingToBath        // 屁颠屁颠走向小溪
    case bathing            // 在小溪里搓澡冒泡泡
    case fightPrepare       // 两羊对峙后退刨地蓄力
    case fightCharge        // 两羊低头猛冲对顶
    case startled           // 被戳惊跳弹起
    case angryWindup        // 暴怒低头刨蹄喷气蓄力
    case angryCharge        // 愤怒朝手指猛撞
    case dizzy              // 撞完头晕转圈冒星星
    case happy              // 开心蹦跳 / 享受抚摸
    case grabbed            // 被手指拎在半空四腿乱蹬
}

private enum SheepPersonality {
    case gentle     // 温顺爱撒娇
    case feisty     // 暴脾气爱打架爱顶人
    case sleepy     // 嗜睡小懒羊
    case foodie     // 贪吃小馋羊
    case neat       // 爱干净常洗澡
}

private final class SheepAgent {
    let id: Int
    let personality: SheepPersonality
    let baseScale: CGFloat
    let woolTint: UIColor

    var pos: CGPoint
    var vel: CGPoint = .zero
    var facingAngle: CGFloat = 0
    var facingLeft: Bool = false
    var targetPos: CGPoint? = nil

    var state: SheepState = .wandering
    var stateTimer: CGFloat = 0
    var stateDuration: CGFloat = 3.0

    // 自主意识生理/情绪值（0.0 ~ 1.0）
    var hunger: CGFloat = 0.25          // 越高越饿
    var energy: CGFloat = 0.78          // 越低越困
    var cleanliness: CGFloat = 0.85     // 越低越脏（会冒泥点并想去洗澡）
    var annoyance: CGFloat = 0.0        // 被戳烦躁值
    var angerFlush: CGFloat = 0.0       // 脸红/发怒视觉强度

    // 动画参数
    var walkPhase: CGFloat = 0
    var breathPhase: CGFloat = 0
    var jumpHeight: CGFloat = 0
    var jumpVel: CGFloat = 0
    var squashX: CGFloat = 1.0
    var squashY: CGFloat = 1.0
    var blinkTimer: CGFloat = 2.0
    var isBlinking: Bool = false
    var particleCooldown: CGFloat = 0
    var headBob: CGFloat = 0

    // 交互 / 打架关联
    var chargeTarget: CGPoint = .zero
    var fightPartnerID: Int? = nil
    var targetGrassID: UUID? = nil
    var petCooldown: CGFloat = 0

    init(id: Int, pos: CGPoint, personality: SheepPersonality, baseScale: CGFloat, woolTint: UIColor) {
        self.id = id
        self.pos = pos
        self.personality = personality
        self.baseScale = baseScale
        self.woolTint = woolTint
        self.facingAngle = CGFloat.random(in: 0...(CGFloat.pi * 2))
        self.facingLeft = cos(self.facingAngle) < 0
        self.breathPhase = CGFloat.random(in: 0...(CGFloat.pi * 2))
        self.walkPhase = CGFloat.random(in: 0...(CGFloat.pi * 2))
        self.hunger = CGFloat.random(in: 0.15...0.55)
        self.energy = CGFloat.random(in: 0.45...0.95)
        self.cleanliness = CGFloat.random(in: 0.55...1.0)
        self.blinkTimer = CGFloat.random(in: 1.5...4.5)
    }
}

// MARK: - 场景动态物体与粒子模型
private struct GrassTuft {
    let id = UUID()
    let pos: CGPoint
    var amount: CGFloat = 1.0   // 1.0 茂盛 -> 被啃到 0 消失
    var growProgress: CGFloat = 0.0
    let seed: CGFloat = CGFloat.random(in: 0...10)
}

private struct PastureTree {
    let id: UUID
    let normalizedPos: CGPoint
    let radius: CGFloat
    let isSakura: Bool
    var swayAngle: CGFloat = 0
    var swayVel: CGFloat = 0
    var growProgress: CGFloat = 1.0
    var tapCount: Int = 0
    var lastTapTime: CFTimeInterval = 0
    var snowCoverage: CGFloat = 0.0   // 树冠积雪厚度（0.0 ~ 1.0），摇晃/轻点会抖落并缓缓重新积攒
}

private struct SnowGroundPatch {
    let normalizedPos: CGPoint
    let rx: CGFloat
    let ry: CGFloat
    let rotation: CGFloat
    let threshold: CGFloat
}

private struct FallingSnowClump {
    var pos: CGPoint          // 地面世界坐标
    var altitude: CGFloat     // 离地高度
    var vel: CGPoint          // 水平飘落速度
    var velZ: CGFloat         // 垂直速度
    let radius: CGFloat
}

private struct FallenSnowPile {
    let pos: CGPoint
    let radius: CGFloat
    var age: CGFloat = 0
    let holdDuration: CGFloat
    let meltDuration: CGFloat
    let seed: CGFloat
}

private struct PastureSnowman {
    let id = UUID()
    let pos: CGPoint
    let scale: CGFloat
    let scarfColor: UIColor
    let hasTopHat: Bool
    let facingRight: Bool
    var buildProgress: CGFloat = 0.0
    var meltProgress: CGFloat = 0.0
    var swayAngle: CGFloat = 0
    var swayVel: CGFloat = 0
}

private struct WeatherDrop {
    var x: CGFloat
    var y: CGFloat
    var speed: CGFloat
    var length: CGFloat
    var drift: CGFloat
    var phase: CGFloat
}

private struct PastureCloud {
    var x: CGFloat
    let yRatio: CGFloat
    let scale: CGFloat
    let speed: CGFloat
}

private enum ParticleKind {
    case zzz
    case heart
    case angerMark
    case steam
    case grassChip
    case bubble
    case waterSplash
    case spark
    case star
    case sakuraPetal
    case leaf
    case ripple
    case shockwave
    case dust
    case snowPuff
}

private struct PastureParticle {
    var kind: ParticleKind
    var pos: CGPoint
    var vel: CGPoint
    var age: CGFloat = 0
    var life: CGFloat
    var size: CGFloat
    var rotation: CGFloat = 0
    var rotSpeed: CGFloat = 0
    var color: UIColor
}

/// 前景透明画布（叠加在 3D 透视地形层之上，负责绘制所有立体直立的小羊、小黑球、树木、粒子与天气层）
private final class PastureForegroundCanvasView: UIView {
    var drawHandler: ((CGContext, CGRect) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ rect: CGRect) {
        guard let cg = UIGraphicsGetCurrentContext() else { return }
        drawHandler?(cg, rect)
    }
}

// MARK: - 60Hz CADisplayLink 驱动的 2.5D 可调俯角微缩黏土风牧场舞台
final class SheepPastureStageView: UIView {
    var weatherKind: WeatherKind = .clearDay {
        didSet {
            if oldValue != weatherKind {
                configureWeatherState()
            }
        }
    }
    var tiltParallaxEnabled: Bool = true
    var onBlackBallTap: (() -> Void)?

    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0
    private var elapsedTime: CGFloat = 0

    // CoreMotion 摇一摇与微倾视差状态
    private let motionController = PastureMotionController()
    private var targetParallaxYawDeg: CGFloat = 0
    private var targetParallaxPitchDeg: CGFloat = 0
    private var parallaxYawDeg: CGFloat = 0
    private var parallaxPitchDeg: CGFloat = 0

    // 两层无穿帮 2.5D 舞台：GPU 3D 无限草场地形层 (z=1500) -> 立体直立前景绘制层 (z=4000)
    // zPosition 留足安全间距，彻底杜绝 Core Animation 3D 倾斜时与背景/前景发生 Z 轴相交分层！
    private let terrainLayer = CALayer()
    private let foregroundCanvas = PastureForegroundCanvasView()

    // 静态手绘无限草场离屏缓存
    private var terrainCache: UIImage?
    private var cachedBoundsSize: CGSize = .zero
    private var worldSize: CGSize = .zero

    // 双指视角俯仰角 & 偏航角状态（真 2.5D 无限草场俯视角度变换）
    private var cameraPitchDeg: CGFloat = 15.0       // 0° = 垂直正俯视, 45° = 立体斜视无限草场
    private var cameraYawDeg: CGFloat = 0.0          // -180° ~ +180° 全周顺滑旋转
    private var pitchVelocity: CGFloat = 0
    private var yawVelocity: CGFloat = 0
    private var angleHudAlpha: CGFloat = 0
    private var isTiltingCamera = false
    private var lastAppliedPitchRad: CGFloat = .nan
    private var lastAppliedYawRad: CGFloat = .nan
    private var lastAppliedShake: CGFloat = -1
    private var lastPanMidpoint: CGPoint = .zero
    private var lastPanTimestamp: CFTimeInterval = 0
    private var activeTouches: Set<UITouch> = []

    // 场景实体
    private var sheepList: [SheepAgent] = []
    private var blackBallDog: BlackBallDogAgent?
    private var grassTufts: [GrassTuft] = []
    private var trees: [PastureTree] = []
    private var clouds: [PastureCloud] = []
    private var particles: [PastureParticle] = []

    // 实时天气动态粒子（雨滴 / 雪花 / 闪电 / 雾气）
    private var weatherDrops: [WeatherDrop] = []
    private var lightningAlpha: CGFloat = 0
    private var nextLightningTimer: CGFloat = 4.0

    // 冬季积雪生态系统（草场渐进积雪 / 树冠抖落雪块 / 地面滞留融化雪堆 / 长时积雪自动出现雪人）
    private var groundSnowDepth: CGFloat = 0.0
    private var snowPatches: [SnowGroundPatch] = []
    private var fallingSnowClumps: [FallingSnowClump] = []
    private var fallenSnowPiles: [FallenSnowPile] = []
    private var snowmen: [PastureSnowman] = []
    private var snowmanSpawnCooldown: CGFloat = 18.0

    // 触摸交互状态（无手图形，直接以触摸点代表用户的手）
    private var activeTouchID: ObjectIdentifier?
    private var touchStartPoint: CGPoint = .zero
    private var touchCurrentPoint: CGPoint = .zero
    private var touchStartTime: CFTimeInterval = 0
    private var grabbedSheep: SheepAgent? = nil
    private var pettingSheep: SheepAgent? = nil
    private var petAccumulatedDistance: CGFloat = 0
    private var lastTouchPoint: CGPoint = .zero
    private var didMoveSignificantly = false
    private var screenShakeAmount: CGFloat = 0

    // 长按空地种树状态（方案 A：轻点种草，长按 0.45s 种树）
    private var pendingTreePlantWorldPoint: CGPoint? = nil
    private var longPressStartTime: CFTimeInterval = 0
    private var didPlantTreeDuringHold = false
    private let treePlantHoldDuration: CFTimeInterval = 0.45

    // 触感反馈器
    private let lightImpact = UIImpactFeedbackGenerator(style: .light)
    private let mediumImpact = UIImpactFeedbackGenerator(style: .medium)
    private let heavyImpact = UIImpactFeedbackGenerator(style: .heavy)
    private let selectionFeedback = UISelectionFeedbackGenerator()

    private var backupObserver: NSObjectProtocol?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(red: 0.45, green: 0.67, blue: 0.24, alpha: 1)
        clipsToBounds = true
        isMultipleTouchEnabled = true

        terrainLayer.zPosition = 1500
        terrainLayer.contentsGravity = .resize
        layer.addSublayer(terrainLayer)

        foregroundCanvas.layer.zPosition = 4000
        foregroundCanvas.drawHandler = { [weak self] cg, rect in
            self?.drawForegroundScene(in: cg, rect: rect)
        }
        addSubview(foregroundCanvas)

        setupTreesAndClouds()
        configureWeatherState()

        motionController.onTiltChanged = { [weak self] gx, gy in
            guard let self else { return }
            if self.tiltParallaxEnabled && !self.isTiltingCamera {
                self.targetParallaxYawDeg = -gx * 5.5
                self.targetParallaxPitchDeg = gy * 4.5
            } else {
                self.targetParallaxYawDeg = 0
                self.targetParallaxPitchDeg = 0
            }
        }
        motionController.onShake = { [weak self] impulse in
            self?.triggerShakeEarthquake(impulse: impulse)
        }

        backupObserver = NotificationCenter.default.addObserver(
            forName: .xiaooDidRestoreBackup,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.reloadPersistedPasture()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            startLoop()
            motionController.start()
        } else {
            stopLoop()
            motionController.stop()
        }
    }

    deinit {
        stopLoop()
        motionController.stop()
        if let backupObserver {
            NotificationCenter.default.removeObserver(backupObserver)
        }
    }

    private func startLoop() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        if #available(iOS 15.0, *) {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        }
        link.add(to: .main, forMode: .common)
        displayLink = link
        lastTimestamp = 0
    }

    private func stopLoop() {
        displayLink?.invalidate()
        displayLink = nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 10, bounds.height > 10 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        foregroundCanvas.frame = bounds
        CATransaction.commit()

        if bounds.size != cachedBoundsSize {
            let previousWorld = worldSize
            cachedBoundsSize = bounds.size
            // 无限大草场正方形画布（2.6 倍最长边）：保证在任意 0°~45° 俯角和 360° 旋转下，屏幕四角永远全部落在草场内部，绝不露边、绝不出现蓝色天空分层！
            let extent = max(bounds.width, bounds.height) * 2.6
            worldSize = CGSize(width: extent, height: extent)
            terrainCache = renderStaticTerrain(size: worldSize)

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            terrainLayer.contents = terrainCache?.cgImage
            terrainLayer.contentsScale = terrainCache?.scale ?? 1.0
            terrainLayer.bounds = CGRect(origin: .zero, size: worldSize)
            terrainLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
            CATransaction.commit()
            lastAppliedPitchRad = .nan
            applyTerrainPerspectiveTransform()

            if sheepList.isEmpty {
                spawnInitialSheep(in: worldSize)
                spawnInitialBlackBall(in: worldSize)
                loadOrSpawnPastureProps(in: worldSize)
                configureWeatherState()
            } else if previousWorld.width > 0 && previousWorld.height > 0 {
                let sx = worldSize.width / previousWorld.width
                let sy = worldSize.height / previousWorld.height
                for sheep in sheepList {
                    sheep.pos = CGPoint(x: sheep.pos.x * sx, y: sheep.pos.y * sy)
                }
                if let dog = blackBallDog {
                    dog.pos = CGPoint(x: dog.pos.x * sx, y: dog.pos.y * sy)
                }
            }
        }
    }

    private var perspectiveDistance: CGFloat {
        max(bounds.height * 1.70, 1150)
    }

    private var pitchRadians: CGFloat {
        let combined = min(45.0, max(0.0, cameraPitchDeg + parallaxPitchDeg))
        return combined * CGFloat.pi / 180.0
    }

    private var yawRadians: CGFloat {
        (cameraYawDeg + parallaxYawDeg) * CGFloat.pi / 180.0
    }

    /// 居中核心牧场区域（与屏幕比例一致，四周向外无限延伸为无边草场）
    private func coreMeadowRect(in size: CGSize) -> CGRect {
        let mw = max(bounds.width, 360) * 1.12
        let mh = max(bounds.height, 740) * 1.12
        return CGRect(
            x: (size.width - mw) * 0.5,
            y: (size.height - mh) * 0.5,
            width: mw,
            height: mh
        )
    }

    private func treeWorldCenter(for tree: PastureTree, in size: CGSize) -> CGPoint {
        let meadow = coreMeadowRect(in: size)
        return CGPoint(
            x: meadow.minX + meadow.width * tree.normalizedPos.x,
            y: meadow.minY + meadow.height * tree.normalizedPos.y
        )
    }

    private func normalizedYaw(_ deg: CGFloat) -> CGFloat {
        var a = deg.truncatingRemainder(dividingBy: 360.0)
        if a > 180.0 { a -= 360.0 }
        if a <= -180.0 { a += 360.0 }
        return a
    }

    private func applyTerrainPerspectiveTransform() {
        let curPitch = pitchRadians
        let curYaw = yawRadians
        let isShaking = screenShakeAmount > 0.1
        if !isShaking &&
           lastAppliedShake == 0 &&
           abs(curPitch - lastAppliedPitchRad) < 0.0001 &&
           abs(curYaw - lastAppliedYawRad) < 0.0001 {
            return
        }

        lastAppliedPitchRad = curPitch
        lastAppliedYawRad = curYaw
        lastAppliedShake = isShaking ? screenShakeAmount : 0

        let d = perspectiveDistance
        var t = CATransform3DIdentity
        t.m34 = -1.0 / d
        // 屏幕震动叠加
        let shakeX = isShaking ? CGFloat.random(in: -screenShakeAmount...screenShakeAmount) : 0
        let shakeY = isShaking ? CGFloat.random(in: -screenShakeAmount...screenShakeAmount) : 0
        t = CATransform3DTranslate(t, shakeX, shakeY, 0)
        t = CATransform3DRotate(t, curPitch, 1, 0, 0)
        t = CATransform3DRotate(t, curYaw, 0, 0, 1)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        terrainLayer.transform = t
        CATransaction.commit()
    }

    /// 将牧场世界坐标投影为 2.5D 透视屏幕坐标与景深缩放比例（与 terrainLayer.transform 严格一一对应）
    private func projectToScreen(_ worldPt: CGPoint) -> (point: CGPoint, scale: CGFloat) {
        let size = activeWorldSize()
        let dx = worldPt.x - size.width * 0.5
        let dy = worldPt.y - size.height * 0.5
        let cy = cos(yawRadians)
        let sy = sin(yawRadians)
        let rx = dx * cy - dy * sy
        let ry = dx * sy + dy * cy

        let cp = cos(pitchRadians)
        let sp = sin(pitchRadians)
        let d = perspectiveDistance
        let z = ry * sp
        let persp = d / max(200.0, d - z)
        let screenX = bounds.midX + rx * persp
        let screenY = bounds.midY + ry * cp * persp
        return (CGPoint(x: screenX, y: screenY), persp)
    }

    /// 精确逆投影：将任意俯仰/偏航角下的屏幕触摸点还原为地面世界坐标
    private func screenToWorld(_ screenPt: CGPoint) -> CGPoint {
        let size = activeWorldSize()
        let ux = screenPt.x - bounds.midX
        let uy = screenPt.y - bounds.midY
        let cp = cos(pitchRadians)
        let sp = sin(pitchRadians)
        let d = perspectiveDistance

        let ry = (uy * d) / max(100.0, cp * d + uy * sp)
        let persp = d / max(200.0, d - ry * sp)
        let rx = ux / persp

        let cy = cos(yawRadians)
        let sy = sin(yawRadians)
        let dx = rx * cy + ry * sy
        let dy = -rx * sy + ry * cy
        return CGPoint(x: size.width * 0.5 + dx, y: size.height * 0.5 + dy)
    }

    private func activeWorldSize() -> CGSize {
        (worldSize.width > 10 && worldSize.height > 10) ? worldSize : bounds.size
    }

    // MARK: - 无限草场地形几何定义（核心牧场四周无缝向外无限延展：左侧蜿蜒小溪 + 偏右奶油土路 + 右下金黄麦田）
    private func streamCenterX(at y: CGFloat, in size: CGSize) -> CGFloat {
        let meadow = coreMeadowRect(in: size)
        let t = (y - meadow.minY) / max(meadow.height, 1)
        let base = meadow.minX + meadow.width * 0.19
        let wave1 = sin(t * CGFloat.pi * 2.15 + 0.4) * meadow.width * 0.055
        let wave2 = cos(t * CGFloat.pi * 1.1) * meadow.width * 0.02
        return base + wave1 + wave2
    }

    private func streamHalfWidth(in size: CGSize) -> CGFloat {
        let meadow = coreMeadowRect(in: size)
        return max(18, meadow.width * 0.055)
    }

    private func isInStream(_ pt: CGPoint, in size: CGSize, margin: CGFloat = 0) -> Bool {
        let cx = streamCenterX(at: pt.y, in: size)
        return abs(pt.x - cx) <= (streamHalfWidth(in: size) + margin)
    }

    private func roadCenterX(at y: CGFloat, in size: CGSize) -> CGFloat {
        let meadow = coreMeadowRect(in: size)
        let t = (y - meadow.minY) / max(meadow.height, 1)
        let base = meadow.minX + meadow.width * 0.65
        let curve = sin(t * CGFloat.pi * 1.25 - 0.5) * meadow.width * 0.055 + sin(t * 0.7) * meadow.width * 0.04
        return base + curve
    }

    private func roadHalfWidth(in size: CGSize) -> CGFloat {
        let meadow = coreMeadowRect(in: size)
        return max(11, meadow.width * 0.032)
    }

    private func playableBounds(in size: CGSize) -> CGRect {
        let meadow = coreMeadowRect(in: size)
        let expanded = meadow.insetBy(dx: -80, dy: -80)
        return CGRect(
            x: max(40, expanded.minX),
            y: max(40, expanded.minY),
            width: min(size.width - 80, expanded.width),
            height: min(size.height - 80, expanded.height)
        )
    }

    private func setupTreesAndClouds() {
        let savedTrees = PastureStorage.load()?.trees ?? PastureStorage.defaultTrees()
        trees = savedTrees.map {
            PastureTree(
                id: $0.id,
                normalizedPos: CGPoint(x: $0.normalizedX, y: $0.normalizedY),
                radius: CGFloat($0.radius),
                isSakura: $0.isSakura
            )
        }

        clouds = [
            PastureCloud(x: 240, yRatio: 0.14, scale: 1.05, speed: 7.5),
            PastureCloud(x: 50, yRatio: 0.34, scale: 0.78, speed: 5.2),
            PastureCloud(x: 420, yRatio: 0.56, scale: 0.92, speed: 6.2),
            PastureCloud(x: 160, yRatio: 0.76, scale: 0.84, speed: 4.8)
        ]

        setupSnowPatches()
    }

    private func setupSnowPatches() {
        let specs: [(x: CGFloat, y: CGFloat, rx: CGFloat, ry: CGFloat, rot: CGFloat, thr: CGFloat)] = [
            (0.08, 0.14, 78, 52, -0.18, 0.04),
            (0.36, 0.12, 86, 56, 0.12, 0.07),
            (0.62, 0.14, 92, 58, -0.09, 0.10),
            (0.89, 0.16, 84, 54, 0.22, 0.06),
            (0.42, 0.28, 76, 48, 0.08, 0.14),
            (0.76, 0.30, 88, 58, -0.15, 0.18),
            (0.07, 0.38, 62, 44, 0.16, 0.21),
            (0.50, 0.43, 96, 62, -0.12, 0.24),
            (0.88, 0.46, 82, 55, 0.19, 0.28),
            (0.34, 0.56, 78, 50, 0.24, 0.31),
            (0.61, 0.59, 90, 56, -0.14, 0.35),
            (0.08, 0.64, 68, 48, -0.20, 0.38),
            (0.85, 0.68, 94, 62, 0.10, 0.41),
            (0.45, 0.74, 86, 54, -0.08, 0.44),
            (0.72, 0.80, 92, 58, 0.15, 0.47),
            (0.28, 0.85, 76, 48, -0.16, 0.50),
            (0.90, 0.88, 84, 52, 0.11, 0.53),
            (0.52, 0.90, 88, 56, -0.05, 0.55)
        ]
        snowPatches = specs.map {
            SnowGroundPatch(
                normalizedPos: CGPoint(x: $0.x, y: $0.y),
                rx: $0.rx,
                ry: $0.ry,
                rotation: $0.rot,
                threshold: $0.thr
            )
        }
    }

    private func spawnInitialBlackBall(in size: CGSize) {
        let meadow = coreMeadowRect(in: size)
        blackBallDog = BlackBallDogAgent(pos: CGPoint(x: meadow.minX + meadow.width * 0.50, y: meadow.minY + meadow.height * 0.48))
    }

    private func loadOrSpawnPastureProps(in size: CGSize) {
        let meadow = coreMeadowRect(in: size)
        if let saved = PastureStorage.load() {
            trees = saved.trees.map {
                PastureTree(
                    id: $0.id,
                    normalizedPos: CGPoint(x: $0.normalizedX, y: $0.normalizedY),
                    radius: CGFloat($0.radius),
                    isSakura: $0.isSakura
                )
            }
            grassTufts = saved.grassTufts.map {
                GrassTuft(
                    pos: CGPoint(x: meadow.minX + meadow.width * CGFloat($0.normalizedX), y: meadow.minY + meadow.height * CGFloat($0.normalizedY)),
                    amount: CGFloat($0.amount),
                    growProgress: 1.0
                )
            }
        } else {
            spawnInitialGrass(in: size)
            persistPastureProps()
        }
    }

    private func reloadPersistedPasture() {
        let size = activeWorldSize()
        guard size.width > 10, size.height > 10 else { return }
        loadOrSpawnPastureProps(in: size)
    }

    private func persistPastureProps() {
        let size = activeWorldSize()
        guard size.width > 10, size.height > 10 else { return }
        let meadow = coreMeadowRect(in: size)
        let savedTrees = trees.map {
            SavedPastureTree(
                id: $0.id,
                normalizedX: Double($0.normalizedPos.x),
                normalizedY: Double($0.normalizedPos.y),
                radius: Double($0.radius),
                isSakura: $0.isSakura
            )
        }
        let savedGrass = grassTufts.map {
            SavedGrassTuft(
                id: $0.id,
                normalizedX: Double(($0.pos.x - meadow.minX) / max(meadow.width, 1)),
                normalizedY: Double(($0.pos.y - meadow.minY) / max(meadow.height, 1)),
                amount: Double($0.amount)
            )
        }
        PastureStorage.save(PastureSnapshot(trees: savedTrees, grassTufts: savedGrass))
    }

    private func configureWeatherState() {
        let w = max(bounds.width, 390)
        let h = max(bounds.height, 844)
        weatherDrops.removeAll()
        lightningAlpha = 0

        switch weatherKind {
        case .rain:
            for _ in 0..<75 {
                weatherDrops.append(WeatherDrop(
                    x: CGFloat.random(in: 0...w),
                    y: CGFloat.random(in: 0...h),
                    speed: CGFloat.random(in: 420...620),
                    length: CGFloat.random(in: 12...20),
                    drift: -65,
                    phase: CGFloat.random(in: 0...6)
                ))
            }
        case .thunderstorm:
            for _ in 0..<110 {
                weatherDrops.append(WeatherDrop(
                    x: CGFloat.random(in: 0...w),
                    y: CGFloat.random(in: 0...h),
                    speed: CGFloat.random(in: 520...760),
                    length: CGFloat.random(in: 16...26),
                    drift: -105,
                    phase: CGFloat.random(in: 0...6)
                ))
            }
            nextLightningTimer = CGFloat.random(in: 2.5...5.5)
        case .snow:
            for _ in 0..<68 {
                weatherDrops.append(WeatherDrop(
                    x: CGFloat.random(in: 0...w),
                    y: CGFloat.random(in: 0...h),
                    speed: CGFloat.random(in: 36...78),
                    length: CGFloat.random(in: 3.0...6.2),
                    drift: CGFloat.random(in: -18...18),
                    phase: CGFloat.random(in: 0...(CGFloat.pi * 2))
                ))
            }
            if groundSnowDepth < 0.12 {
                groundSnowDepth = 0.12
            }
            for i in trees.indices where trees[i].snowCoverage < 0.45 {
                trees[i].snowCoverage = CGFloat.random(in: 0.55...0.85)
            }
            if snowmen.isEmpty {
                snowmanSpawnCooldown = 16.0
            }
        default:
            break
        }
    }

    private func spawnInitialSheep(in size: CGSize) {
        let personalities: [SheepPersonality] = [
            .sleepy, .foodie, .feisty, .gentle, .neat,
            .feisty, .foodie, .sleepy, .gentle
        ]
        let normalizedSpots: [CGPoint] = [
            CGPoint(x: 0.45, y: 0.34),
            CGPoint(x: 0.36, y: 0.46),
            CGPoint(x: 0.54, y: 0.44),
            CGPoint(x: 0.68, y: 0.32),
            CGPoint(x: 0.34, y: 0.61),
            CGPoint(x: 0.52, y: 0.60),
            CGPoint(x: 0.63, y: 0.69),
            CGPoint(x: 0.82, y: 0.48),
            CGPoint(x: 0.79, y: 0.62)
        ]
        let woolTints: [UIColor] = [
            UIColor(red: 1.00, green: 0.99, blue: 0.97, alpha: 1),
            UIColor(red: 0.99, green: 0.97, blue: 0.96, alpha: 1),
            UIColor(red: 0.98, green: 0.98, blue: 1.00, alpha: 1),
            UIColor(red: 1.00, green: 0.98, blue: 0.95, alpha: 1),
            UIColor(red: 0.99, green: 0.99, blue: 0.98, alpha: 1)
        ]

        let meadow = coreMeadowRect(in: size)
        sheepList = []
        for idx in 0..<normalizedSpots.count {
            let p = normalizedSpots[idx]
            let pos = CGPoint(x: meadow.minX + meadow.width * p.x, y: meadow.minY + meadow.height * p.y)
            let scale: CGFloat = (idx == 4 || idx == 8) ? 0.86 : CGFloat.random(in: 0.96...1.12)
            let sheep = SheepAgent(
                id: idx,
                pos: pos,
                personality: personalities[idx],
                baseScale: scale,
                woolTint: woolTints[idx % woolTints.count]
            )
            // 初始让两只直接进入睡觉、两只吃草，打开首页立刻生机勃勃且马上就能戳睡着的羊！
            if idx == 0 || idx == 7 {
                sheep.state = .sleeping
                sheep.energy = 0.25
                sheep.stateDuration = 11.0
            } else if idx == 1 || idx == 6 {
                sheep.state = .grazing
                sheep.stateDuration = 7.0
            } else if idx == 4 {
                sheep.cleanliness = 0.22
                sheep.state = .goingToBath
                sheep.stateDuration = 10.0
                sheep.targetPos = randomStreamBathPoint(near: sheep.pos, in: size)
            } else {
                sheep.state = .wandering
                sheep.targetPos = randomLandPoint(in: size)
                sheep.stateDuration = CGFloat.random(in: 3.5...7.0)
            }
            sheepList.append(sheep)
        }
    }

    private func spawnInitialGrass(in size: CGSize) {
        let meadow = coreMeadowRect(in: size)
        grassTufts = [
            GrassTuft(pos: CGPoint(x: meadow.minX + meadow.width * 0.42, y: meadow.minY + meadow.height * 0.52), amount: 1.0, growProgress: 1.0),
            GrassTuft(pos: CGPoint(x: meadow.minX + meadow.width * 0.77, y: meadow.minY + meadow.height * 0.39), amount: 1.0, growProgress: 1.0)
        ]
    }

    // MARK: - 主循环更新（60Hz）
    @objc private func step(_ link: CADisplayLink) {
        if lastTimestamp == 0 {
            lastTimestamp = link.timestamp
            return
        }
        let dt = CGFloat(min(0.05, max(0.001, link.timestamp - lastTimestamp)))
        lastTimestamp = link.timestamp
        elapsedTime += dt

        updateCameraInertia(dt: dt)
        updateLongPressTreePlanting()
        updateClouds(dt: dt)
        updateTrees(dt: dt)
        updateGrass(dt: dt)
        updateSheepAI(dt: dt)
        updateBlackBallAI(dt: dt)
        updateWeather(dt: dt)
        updateSnowSystem(dt: dt)
        updateParticles(dt: dt)

        if screenShakeAmount > 0.05 {
            screenShakeAmount *= pow(0.06, dt)
        } else {
            screenShakeAmount = 0
        }

        applyTerrainPerspectiveTransform()
        foregroundCanvas.setNeedsDisplay()
    }

    private func updateCameraInertia(dt: CGFloat) {
        // 平滑插值手机握持微倾视差（极克制、不晕眩）
        let targetP: CGFloat = (tiltParallaxEnabled && !isTiltingCamera) ? targetParallaxPitchDeg : 0
        let targetY: CGFloat = (tiltParallaxEnabled && !isTiltingCamera) ? targetParallaxYawDeg : 0
        parallaxPitchDeg += (targetP - parallaxPitchDeg) * min(1.0, dt * 6.5)
        parallaxYawDeg += (targetY - parallaxYawDeg) * min(1.0, dt * 6.5)
        if (!tiltParallaxEnabled || isTiltingCamera) {
            if abs(parallaxPitchDeg) < 0.01 { parallaxPitchDeg = 0 }
            if abs(parallaxYawDeg) < 0.01 { parallaxYawDeg = 0 }
        }

        if isTiltingCamera {
            angleHudAlpha = min(1.0, angleHudAlpha + dt * 6.0)
            return
        }

        if abs(pitchVelocity) > 0.5 || abs(yawVelocity) > 0.5 {
            cameraPitchDeg = min(45.0, max(0.0, cameraPitchDeg + pitchVelocity * dt))
            cameraYawDeg = normalizedYaw(cameraYawDeg + yawVelocity * dt)
            let decay = pow(0.03, dt)
            pitchVelocity *= decay
            yawVelocity *= decay
            angleHudAlpha = min(1.0, angleHudAlpha + dt * 4.0)
        } else {
            pitchVelocity = 0
            yawVelocity = 0
            if angleHudAlpha > 0 {
                angleHudAlpha = max(0, angleHudAlpha - dt * 1.1)
            }
        }
    }

    private func updateLongPressTreePlanting() {
        guard let worldPt = pendingTreePlantWorldPoint, !didPlantTreeDuringHold else { return }
        let held = CACurrentMediaTime() - longPressStartTime
        if held >= treePlantHoldDuration {
            didPlantTreeDuringHold = true
            pendingTreePlantWorldPoint = nil
            plantTree(at: worldPt)
        }
    }

    /// 摇一摇手机触发「牧场大震动」：小羊弹飞滚团 + 小黑球炫彩翻滚 + 全部树木掉满屏樱花瓣/嫩叶 + CoreHaptics 闷震
    private func triggerShakeEarthquake(impulse: CGPoint) {
        let size = activeWorldSize()
        guard size.width > 10, size.height > 10 else { return }

        PastureHapticEngine.shared.playShakeRumble()
        screenShakeAmount = 8.5

        let dirX = abs(impulse.x) > 0.15 ? impulse.x : CGFloat.random(in: -1...1)
        let dirY = abs(impulse.y) > 0.15 ? impulse.y : CGFloat.random(in: -1...1)
        let normLen = max(0.2, hypot(dirX, dirY))
        let nx = dirX / normLen
        let ny = dirY / normLen

        for sheep in sheepList where sheep.state != .grabbed {
            sheep.fightPartnerID = nil
            sheep.jumpVel = CGFloat.random(in: 120...185)
            sheep.squashX = 0.78
            sheep.squashY = 1.24
            sheep.vel = CGPoint(
                x: nx * CGFloat.random(in: 55...115) + CGFloat.random(in: -25...25),
                y: ny * CGFloat.random(in: 55...115) + CGFloat.random(in: -25...25)
            )
            sheep.state = .dizzy
            sheep.stateTimer = 0
            sheep.stateDuration = CGFloat.random(in: 1.5...2.3)
            spawnParticle(.dust, at: sheep.pos, count: 3)
        }

        if let dog = blackBallDog {
            dog.mood = .celebrating
            dog.shape = Bool.random() ? .hexagon : .triangle
            dog.moodTimer = 0
            dog.moodDuration = 2.4
            dog.jumpVel = 165
            dog.rainbowArcProgress = 0.04
            spawnParticle(.star, at: CGPoint(x: dog.pos.x, y: dog.pos.y - 24), count: 8)
            spawnParticle(.shockwave, at: dog.pos, count: 1)
        }

        for i in trees.indices {
            trees[i].swayVel += (nx >= 0 ? 1.0 : -1.0) * CGFloat.random(in: 7.0...11.5)
            let center = treeWorldCenter(for: trees[i], in: size)
            spawnParticle(trees[i].isSakura ? .sakuraPetal : .leaf, at: center, count: 6)
            shedSnowFromTree(at: i, impulseX: nx, impulseY: ny, fractionRange: 0.65...0.92)
        }

        for i in snowmen.indices {
            snowmen[i].swayVel += (nx >= 0 ? 1.0 : -1.0) * CGFloat.random(in: 5.5...8.5)
            spawnParticle(.snowPuff, at: CGPoint(x: snowmen[i].pos.x, y: snowmen[i].pos.y - 18 * snowmen[i].scale), count: 3)
        }
    }

    // MARK: - 冬季积雪生态系统更新（草场积雪 / 树冠抖雪 / 地面滞留雪堆 / 自动堆雪人）
    private func updateSnowSystem(dt: CGFloat) {
        let size = activeWorldSize()
        let area = playableBounds(in: size)

        if weatherKind == .snow {
            groundSnowDepth = min(1.0, groundSnowDepth + dt * 0.014)
            for i in trees.indices {
                trees[i].snowCoverage = min(1.0, trees[i].snowCoverage + dt * 0.032)
            }
        } else {
            groundSnowDepth = max(0.0, groundSnowDepth - dt * 0.045)
            for i in trees.indices {
                trees[i].snowCoverage = max(0.0, trees[i].snowCoverage - dt * 0.05)
            }
        }

        // 1. 更新空中掉落的雪块，落地后化作滞留雪堆（落入小溪则溅起水花融化）
        if !fallingSnowClumps.isEmpty {
            var remaining: [FallingSnowClump] = []
            remaining.reserveCapacity(fallingSnowClumps.count)
            for var clump in fallingSnowClumps {
                clump.pos.x += clump.vel.x * dt
                clump.pos.y += clump.vel.y * dt
                clump.velZ -= 360.0 * dt
                clump.altitude += clump.velZ * dt

                if clump.altitude <= 0 {
                    if isInStream(clump.pos, in: size, margin: 2) {
                        spawnParticle(.waterSplash, at: clump.pos, count: 4)
                        spawnParticle(.ripple, at: clump.pos, count: 1)
                    } else {
                        let clampedPos = CGPoint(
                            x: min(max(clump.pos.x, area.minX), area.maxX),
                            y: min(max(clump.pos.y, area.minY), area.maxY)
                        )
                        spawnParticle(.snowPuff, at: clampedPos, count: 2)
                        let hold: CGFloat = (weatherKind == .snow)
                            ? CGFloat.random(in: 24.0...40.0)
                            : CGFloat.random(in: 12.0...20.0)
                        fallenSnowPiles.append(FallenSnowPile(
                            pos: clampedPos,
                            radius: clump.radius * CGFloat.random(in: 1.15...1.45),
                            age: 0,
                            holdDuration: hold,
                            meltDuration: 6.5,
                            seed: CGFloat.random(in: 0...10)
                        ))
                        if fallenSnowPiles.count > 65 {
                            fallenSnowPiles.removeFirst(fallenSnowPiles.count - 65)
                        }
                    }
                } else {
                    remaining.append(clump)
                }
            }
            fallingSnowClumps = remaining
        }

        // 2. 地面滞留雪堆缓慢融化
        if !fallenSnowPiles.isEmpty {
            let ageRate: CGFloat = (weatherKind == .snow) ? 1.0 : 2.2
            for i in fallenSnowPiles.indices {
                fallenSnowPiles[i].age += dt * ageRate
            }
            fallenSnowPiles.removeAll { $0.age >= ($0.holdDuration + $0.meltDuration) }
        }

        // 3. 长时间积雪后在空草地逐渐出现雪人；放晴后缓缓融化
        for i in snowmen.indices {
            let acc = -90.0 * snowmen[i].swayAngle - 7.0 * snowmen[i].swayVel
            snowmen[i].swayVel += acc * dt
            snowmen[i].swayAngle += snowmen[i].swayVel * dt
            if abs(snowmen[i].swayAngle) < 0.001 && abs(snowmen[i].swayVel) < 0.001 {
                snowmen[i].swayAngle = 0
                snowmen[i].swayVel = 0
            }

            if weatherKind == .snow {
                snowmen[i].buildProgress = min(1.0, snowmen[i].buildProgress + dt * 0.45)
                snowmen[i].meltProgress = max(0.0, snowmen[i].meltProgress - dt * 0.25)
            } else {
                snowmen[i].meltProgress = min(1.0, snowmen[i].meltProgress + dt * 0.08)
            }
        }
        snowmen.removeAll { $0.meltProgress >= 1.0 }

        if weatherKind == .snow && groundSnowDepth >= 0.36 && snowmen.count < 4 {
            snowmanSpawnCooldown -= dt
            if snowmanSpawnCooldown <= 0 {
                spawnSnowman(in: size)
                snowmanSpawnCooldown = CGFloat.random(in: 18.0...28.0)
            }
        }
    }

    private func shedSnowFromTree(
        at index: Int,
        impulseX: CGFloat,
        impulseY: CGFloat,
        fractionRange: ClosedRange<CGFloat>
    ) {
        guard trees.indices.contains(index) else { return }
        let coverage = trees[index].snowCoverage
        guard coverage > 0.12 else { return }

        let size = activeWorldSize()
        let tree = trees[index]
        let center = treeWorldCenter(for: tree, in: size)
        let shed = coverage * CGFloat.random(in: fractionRange)
        trees[index].snowCoverage = max(0.0, coverage - shed)

        let desiredCount = max(3, Int((shed * 8.0).rounded()))
        let availableSlots = max(0, 45 - fallingSnowClumps.count)
        let spawnCount = min(desiredCount, availableSlots)

        for _ in 0..<spawnCount {
            let offsetX = CGFloat.random(in: -tree.radius * 0.65...tree.radius * 0.65)
            let offsetY = CGFloat.random(in: -tree.radius * 0.28...tree.radius * 0.28)
            let startPos = CGPoint(x: center.x + offsetX, y: center.y + offsetY)
            fallingSnowClumps.append(FallingSnowClump(
                pos: startPos,
                altitude: tree.radius * CGFloat.random(in: 0.75...1.25),
                vel: CGPoint(
                    x: impulseX * CGFloat.random(in: 18...52) + CGFloat.random(in: -22...22),
                    y: impulseY * CGFloat.random(in: 10...30) + CGFloat.random(in: 8...26)
                ),
                velZ: CGFloat.random(in: 25...85),
                radius: CGFloat.random(in: 4.5...8.2)
            ))
        }

        spawnParticle(.snowPuff, at: CGPoint(x: center.x, y: center.y - tree.radius * 0.35), count: 5)
        if weatherKind == .snow {
            groundSnowDepth = min(1.0, groundSnowDepth + shed * 0.018)
        }
    }

    private func spawnSnowman(in size: CGSize) {
        let meadow = coreMeadowRect(in: size).insetBy(dx: 42, dy: 42)
        guard meadow.width > 80, meadow.height > 80 else { return }

        var chosenPos: CGPoint?
        for _ in 0..<24 {
            let candidate = CGPoint(
                x: CGFloat.random(in: meadow.minX...meadow.maxX),
                y: CGFloat.random(in: meadow.minY...meadow.maxY)
            )
            if isInStream(candidate, in: size, margin: 28) { continue }
            let nearTree = trees.contains { tree in
                let tc = treeWorldCenter(for: tree, in: size)
                return hypot(candidate.x - tc.x, candidate.y - tc.y) < (tree.radius + 36)
            }
            if nearTree { continue }
            let nearSnowman = snowmen.contains { sm in
                hypot(candidate.x - sm.pos.x, candidate.y - sm.pos.y) < 90
            }
            if nearSnowman { continue }
            chosenPos = candidate
            break
        }

        guard let pos = chosenPos else { return }
        let scarfPalette: [UIColor] = [
            UIColor(red: 0.90, green: 0.25, blue: 0.28, alpha: 1),
            UIColor(red: 0.24, green: 0.62, blue: 0.95, alpha: 1),
            UIColor(red: 0.95, green: 0.72, blue: 0.20, alpha: 1),
            UIColor(red: 0.22, green: 0.70, blue: 0.44, alpha: 1)
        ]
        let snowman = PastureSnowman(
            pos: pos,
            scale: CGFloat.random(in: 0.88...1.12),
            scarfColor: scarfPalette.randomElement() ?? .red,
            hasTopHat: Bool.random(),
            facingRight: Bool.random(),
            buildProgress: 0.05
        )
        snowmen.append(snowman)
        spawnParticle(.snowPuff, at: pos, count: 6)
        spawnParticle(.star, at: CGPoint(x: pos.x, y: pos.y - 26), count: 3)
    }

    private func updateClouds(dt: CGFloat) {
        let meadow = coreMeadowRect(in: activeWorldSize())
        guard meadow.width > 0 else { return }
        let speedMultiplier: CGFloat = (weatherKind == .thunderstorm || weatherKind == .rain) ? 1.85 : 1.0
        for i in clouds.indices {
            clouds[i].x += clouds[i].speed * speedMultiplier * dt
            if clouds[i].x > meadow.width + 140 {
                clouds[i].x = -140
            }
        }
    }

    private func updateTrees(dt: CGFloat) {
        let now = CACurrentMediaTime()
        for i in trees.indices {
            if trees[i].growProgress < 1.0 {
                trees[i].growProgress = min(1.0, trees[i].growProgress + dt * 3.6)
            }
            if trees[i].tapCount > 0 && now - trees[i].lastTapTime > 4.0 {
                trees[i].tapCount = 0
            }
            let springK: CGFloat = 110.0
            let damping: CGFloat = 7.5
            let acc = -springK * trees[i].swayAngle - damping * trees[i].swayVel
            trees[i].swayVel += acc * dt
            trees[i].swayAngle += trees[i].swayVel * dt
            if abs(trees[i].swayAngle) < 0.001 && abs(trees[i].swayVel) < 0.001 {
                trees[i].swayAngle = 0
                trees[i].swayVel = 0
            }
        }
    }

    private func updateWeather(dt: CGFloat) {
        let w = max(bounds.width, 1)
        let h = max(bounds.height, 1)

        if weatherKind == .thunderstorm {
            if lightningAlpha > 0.01 {
                lightningAlpha = max(0, lightningAlpha - dt * 2.8)
            }
            nextLightningTimer -= dt
            if nextLightningTimer <= 0 {
                lightningAlpha = CGFloat.random(in: 0.42...0.70)
                nextLightningTimer = CGFloat.random(in: 4.5...9.5)
            }
        } else {
            lightningAlpha = 0
        }

        guard !weatherDrops.isEmpty else { return }
        for i in weatherDrops.indices {
            if weatherKind == .snow {
                weatherDrops[i].y += weatherDrops[i].speed * dt
                weatherDrops[i].x += (weatherDrops[i].drift + sin(elapsedTime * 2.1 + weatherDrops[i].phase) * 18) * dt
            } else {
                weatherDrops[i].y += weatherDrops[i].speed * dt
                weatherDrops[i].x += weatherDrops[i].drift * dt
            }
            if weatherDrops[i].y > h + 20 {
                weatherDrops[i].y = -CGFloat.random(in: 10...40)
                weatherDrops[i].x = CGFloat.random(in: -40...(w + 80))
                if (weatherKind == .rain || weatherKind == .thunderstorm) && Int.random(in: 0..<18) == 0 {
                    let worldDrop = screenToWorld(CGPoint(x: CGFloat.random(in: 20...(w - 20)), y: CGFloat.random(in: 60...(h - 60))))
                    spawnParticle(.ripple, at: worldDrop, count: 1)
                }
            }
            if weatherDrops[i].x < -60 {
                weatherDrops[i].x = w + 40
            } else if weatherDrops[i].x > w + 90 {
                weatherDrops[i].x = -30
            }
        }
    }

    // MARK: - 小黑球牧羊犬自主意识 & 牧羊 AI
    private func updateBlackBallAI(dt: CGFloat) {
        guard let dog = blackBallDog else { return }
        let size = activeWorldSize()
        let area = playableBounds(in: size)

        dog.moodTimer += dt
        dog.orbitPhase += dt * 3.2
        dog.particleCooldown = max(0, dog.particleCooldown - dt)
        dog.trailCooldown = max(0, dog.trailCooldown - dt)

        // 挤压回弹与旋转回正
        dog.squashX += (1.0 - dog.squashX) * min(1, dt * 10)
        dog.squashY += (1.0 - dog.squashY) * min(1, dt * 10)
        if dog.mood != .celebrating && dog.mood != .curious {
            dog.bodyRotation *= pow(0.05, dt)
        }

        // 自然眨眼
        dog.blinkTimer -= dt
        if dog.blinkTimer <= 0 {
            if dog.isBlinking {
                dog.isBlinking = false
                dog.blinkTimer = CGFloat.random(in: 2.0...4.8)
            } else {
                dog.isBlinking = true
                dog.blinkTimer = 0.13
            }
        }

        // 垂直跳跃物理
        if dog.jumpHeight > 0 || dog.jumpVel > 0 {
            dog.jumpVel -= 410 * dt
            dog.jumpHeight += dog.jumpVel * dt
            if dog.jumpHeight <= 0 {
                dog.jumpHeight = 0
                dog.jumpVel = 0
                dog.squashX = 1.22
                dog.squashY = 0.80
            }
        }

        // 彩虹拱弧 & 炫彩星环衰减
        if dog.rainbowArcProgress > 0 {
            dog.rainbowArcProgress += dt * 0.85
            if dog.rainbowArcProgress >= 1.0 {
                dog.rainbowArcProgress = 0
            }
        }
        let targetRingAlpha: CGFloat = (dog.mood == .celebrating || dog.mood == .joyful) ? 1.0 : 0.0
        dog.orbitRingAlpha += (targetRingAlpha - dog.orbitRingAlpha) * min(1, dt * 6.0)

        // 彩虹拖尾采样更新
        for i in dog.trailSamples.indices {
            dog.trailSamples[i].age += dt
        }
        dog.trailSamples.removeAll { $0.age > 0.42 }

        // 1. 高优先级牧羊犬职责：发现打架小羊 -> 立刻生气冲去劝架！
        if dog.mood != .celebrating {
            if let fighter = sheepList.first(where: { $0.state == .fightPrepare || $0.state == .fightCharge }) {
                if dog.mood != .angry {
                    dog.mood = .angry
                    dog.shape = .triangle
                    dog.moodTimer = 0
                    dog.moodDuration = 3.5
                    dog.targetSheepID = fighter.id
                    dog.jumpVel = 120
                    spawnParticle(.angerMark, at: CGPoint(x: dog.pos.x, y: dog.pos.y - 26), count: 1)
                }
            }
        }

        // 计算羊群中心点
        let flockCenter: CGPoint = {
            guard !sheepList.isEmpty else { return CGPoint(x: size.width * 0.5, y: size.height * 0.5) }
            let sum = sheepList.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.pos.x, y: $0.y + $1.pos.y) }
            return CGPoint(x: sum.x / CGFloat(sheepList.count), y: sum.y / CGFloat(sheepList.count))
        }()

        switch dog.mood {
        case .celebrating:
            dog.bodyRotation += dt * 4.5
            if dog.jumpHeight == 0 && dog.moodTimer < 1.2 {
                dog.jumpVel = 135
            }
            if dog.moodTimer >= dog.moodDuration {
                chooseNextBlackBallMood(dog, flockCenter: flockCenter, size: size)
            }

        case .angry:
            // 冲去劝架两只打架的小羊
            if let fighter = sheepList.first(where: { $0.state == .fightPrepare || $0.state == .fightCharge }) {
                let arrived = moveBlackBall(dog, toward: fighter.pos, speed: 190, emitTrail: true, dt: dt)
                if arrived || hypot(fighter.pos.x - dog.pos.x, fighter.pos.y - dog.pos.y) < 34 {
                    // 强力劝架！把打架小羊劝开并恢复和平
                    for s in sheepList where s.state == .fightPrepare || s.state == .fightCharge {
                        s.state = .wandering
                        s.fightPartnerID = nil
                        s.stateTimer = 0
                        s.stateDuration = 4.0
                        s.targetPos = CGPoint(
                            x: min(max(flockCenter.x + CGFloat.random(in: -90...90), area.minX), area.maxX),
                            y: min(max(flockCenter.y + CGFloat.random(in: -90...90), area.minY), area.maxY)
                        )
                        s.jumpVel = 100
                    }
                    spawnParticle(.shockwave, at: dog.pos, count: 1)
                    spawnParticle(.spark, at: dog.pos, count: 8)
                    dog.mood = .joyful
                    dog.shape = .circle
                    dog.moodTimer = 0
                    dog.moodDuration = 2.6
                    dog.rainbowArcProgress = 0.04
                    dog.jumpVel = 130
                }
            } else {
                chooseNextBlackBallMood(dog, flockCenter: flockCenter, size: size)
            }

        case .herding:
            // 引导走散或饿肚子的小羊
            if let sid = dog.targetSheepID,
               let targetSheep = sheepList.first(where: { $0.id == sid }),
               targetSheep.state != .grabbed {
                // 绕到小羊外侧轻推它朝羊群中心移动
                let dx = targetSheep.pos.x - flockCenter.x
                let dy = targetSheep.pos.y - flockCenter.y
                let dist = max(1, hypot(dx, dy))
                let flankTarget = CGPoint(
                    x: min(max(targetSheep.pos.x + (dx / dist) * 28, area.minX), area.maxX),
                    y: min(max(targetSheep.pos.y + (dy / dist) * 28, area.minY), area.maxY)
                )
                let arrived = moveBlackBall(dog, toward: flankTarget, speed: 158, emitTrail: true, dt: dt)
                if arrived || hypot(targetSheep.pos.x - dog.pos.x, targetSheep.pos.y - dog.pos.y) < 38 {
                    // 指导小羊回到羊群中心或最近的青草旁
                    if let grass = nearestGrassTuft(to: targetSheep.pos, maxDistance: 240), targetSheep.hunger > 0.35 {
                        targetSheep.targetPos = grass.pos
                        targetSheep.targetGrassID = grass.id
                    } else {
                        targetSheep.targetPos = CGPoint(
                            x: min(max(flockCenter.x + CGFloat.random(in: -70...70), area.minX), area.maxX),
                            y: min(max(flockCenter.y + CGFloat.random(in: -70...70), area.minY), area.maxY)
                        )
                    }
                    targetSheep.state = .wandering
                    targetSheep.stateTimer = 0
                    targetSheep.stateDuration = 5.0
                    targetSheep.jumpVel = 85
                    spawnParticle(.star, at: CGPoint(x: dog.pos.x, y: dog.pos.y - 22), count: 3)

                    dog.targetSheepID = nil
                    dog.mood = .joyful
                    dog.shape = .egg
                    dog.moodTimer = 0
                    dog.moodDuration = 2.4
                    dog.rainbowArcProgress = 0.04
                    dog.jumpVel = 115
                } else if dog.moodTimer >= dog.moodDuration {
                    dog.targetSheepID = nil
                    chooseNextBlackBallMood(dog, flockCenter: flockCenter, size: size)
                }
            } else {
                dog.targetSheepID = nil
                chooseNextBlackBallMood(dog, flockCenter: flockCenter, size: size)
            }

        case .joyful:
            if dog.jumpHeight == 0 && Int(dog.moodTimer * 6) % 5 == 0 {
                dog.jumpVel = 110
            }
            if dog.particleCooldown <= 0 {
                dog.particleCooldown = 0.55
                spawnParticle(.star, at: CGPoint(x: dog.pos.x, y: dog.pos.y - 24), count: 1)
            }
            if dog.moodTimer >= dog.moodDuration {
                chooseNextBlackBallMood(dog, flockCenter: flockCenter, size: size)
            }

        case .curious:
            dog.bodyRotation = sin(elapsedTime * 3.5) * 0.22
            if dog.moodTimer >= dog.moodDuration {
                chooseNextBlackBallMood(dog, flockCenter: flockCenter, size: size)
            }

        case .sad:
            dog.squashX = 0.92
            dog.squashY = 0.92
            if dog.moodTimer >= dog.moodDuration {
                chooseNextBlackBallMood(dog, flockCenter: flockCenter, size: size)
            }

        case .sleepy:
            if dog.particleCooldown <= 0 {
                dog.particleCooldown = 1.35
                spawnParticle(.zzz, at: CGPoint(x: dog.pos.x + 12, y: dog.pos.y - 20), count: 1)
            }
            if dog.moodTimer >= dog.moodDuration {
                dog.jumpVel = 95
                chooseNextBlackBallMood(dog, flockCenter: flockCenter, size: size)
            }

        case .calm:
            if let target = dog.targetPos {
                let arrived = moveBlackBall(dog, toward: target, speed: 68, emitTrail: false, dt: dt)
                if arrived || dog.moodTimer >= dog.moodDuration {
                    chooseNextBlackBallMood(dog, flockCenter: flockCenter, size: size)
                }
            } else {
                chooseNextBlackBallMood(dog, flockCenter: flockCenter, size: size)
            }
        }

        dog.pos.x = min(max(dog.pos.x, area.minX), area.maxX)
        dog.pos.y = min(max(dog.pos.y, area.minY), area.maxY)
    }

    private func chooseNextBlackBallMood(_ dog: BlackBallDogAgent, flockCenter: CGPoint, size: CGSize) {
        let area = playableBounds(in: size)
        dog.moodTimer = 0
        dog.bodyRotation = 0

        // 1. 优先检查是否有走散太远的小羊（牧羊犬巡逻职责）
        if let stray = sheepList
            .filter({ $0.state == .wandering || $0.state == .grazing })
            .max(by: { hypot($0.pos.x - flockCenter.x, $0.pos.y - flockCenter.y) < hypot($1.pos.x - flockCenter.x, $1.pos.y - flockCenter.y) }),
           hypot(stray.pos.x - flockCenter.x, stray.pos.y - flockCenter.y) > 175 {
            dog.mood = .herding
            dog.shape = .circle
            dog.targetSheepID = stray.id
            dog.moodDuration = 6.5
            return
        }

        // 2. 自主情绪轮换（喜、乐/好奇、哀、困、悠闲巡护）
        let roll = CGFloat.random(in: 0...1)
        if roll < 0.20 {
            dog.mood = .joyful
            dog.shape = Bool.random() ? .triangle : .circle
            dog.rainbowArcProgress = 0.04
            dog.jumpVel = 120
            dog.moodDuration = CGFloat.random(in: 2.6...4.0)
        } else if roll < 0.38 {
            dog.mood = .curious
            dog.shape = Bool.random() ? .hexagon : .egg
            dog.moodDuration = CGFloat.random(in: 3.0...4.8)
        } else if roll < 0.48 {
            dog.mood = .sad
            dog.shape = .circle
            dog.moodDuration = CGFloat.random(in: 2.8...4.2)
        } else if roll < 0.58 {
            dog.mood = .sleepy
            dog.shape = .circle
            dog.moodDuration = CGFloat.random(in: 4.5...7.0)
        } else {
            dog.mood = .calm
            dog.shape = .circle
            let patrolAngle = CGFloat.random(in: 0...(CGFloat.pi * 2))
            let patrolDist = CGFloat.random(in: 55...140)
            dog.targetPos = CGPoint(
                x: min(max(flockCenter.x + cos(patrolAngle) * patrolDist, area.minX), area.maxX),
                y: min(max(flockCenter.y + sin(patrolAngle) * patrolDist, area.minY), area.maxY)
            )
            dog.moodDuration = CGFloat.random(in: 3.5...6.0)
        }
    }

    private func moveBlackBall(_ dog: BlackBallDogAgent, toward target: CGPoint, speed: CGFloat, emitTrail: Bool, dt: CGFloat) -> Bool {
        let dx = target.x - dog.pos.x
        let dy = target.y - dog.pos.y
        let dist = hypot(dx, dy)
        if dist <= 8.0 {
            dog.vel = .zero
            dog.eyeLookOffset = CGPoint(x: dog.eyeLookOffset.x * 0.85, y: dog.eyeLookOffset.y * 0.85)
            return true
        }
        let nx = dx / dist
        let ny = dy / dist
        let weatherSpeedScale: CGFloat = weatherKind == .snow ? 0.72 : 1.0
        let stepDist = min(dist, speed * weatherSpeedScale * dt)
        dog.pos.x += nx * stepDist
        dog.pos.y += ny * stepDist
        dog.facingAngle = atan2(ny, nx)
        dog.eyeLookOffset = CGPoint(x: nx * 5.2, y: ny * 3.6)

        if emitTrail && dog.trailCooldown <= 0 {
            dog.trailCooldown = 0.022
            dog.trailSamples.append(RainbowTrailSample(pos: CGPoint(x: dog.pos.x, y: dog.pos.y - dog.jumpHeight), age: 0))
            if dog.trailSamples.count > 26 {
                dog.trailSamples.removeFirst()
            }
        }
        return dist - stepDist <= 8.0
    }

    private func updateGrass(dt: CGFloat) {
        for i in grassTufts.indices {
            if grassTufts[i].growProgress < 1.0 {
                grassTufts[i].growProgress = min(1.0, grassTufts[i].growProgress + dt * 3.8)
            }
        }
        grassTufts.removeAll { $0.amount <= 0.05 }
    }

    // MARK: - 小羊自主意识 AI 状态机
    private func updateSheepAI(dt: CGFloat) {
        let size = activeWorldSize()
        let area = playableBounds(in: size)

        for sheep in sheepList {
            sheep.stateTimer += dt
            sheep.breathPhase += dt * (sheep.state == .sleeping ? 2.1 : 3.6)
            sheep.particleCooldown = max(0, sheep.particleCooldown - dt)
            sheep.petCooldown = max(0, sheep.petCooldown - dt)

            // 挤压拉伸自然回弹
            sheep.squashX += (1.0 - sheep.squashX) * min(1, dt * 11)
            sheep.squashY += (1.0 - sheep.squashY) * min(1, dt * 11)

            // 怒气退红与烦躁自然衰减
            let targetFlush: CGFloat = (sheep.state == .angryWindup || sheep.state == .angryCharge || sheep.state == .fightCharge) ? 1.0 : 0.0
            sheep.angerFlush += (targetFlush - sheep.angerFlush) * min(1, dt * 6)
            if sheep.state != .angryWindup && sheep.state != .angryCharge && sheep.state != .startled {
                sheep.annoyance = max(0, sheep.annoyance - dt * 0.14)
            }

            // 自然眨眼
            sheep.blinkTimer -= dt
            if sheep.blinkTimer <= 0 {
                if sheep.isBlinking {
                    sheep.isBlinking = false
                    sheep.blinkTimer = CGFloat.random(in: 2.2...5.0)
                } else {
                    sheep.isBlinking = true
                    sheep.blinkTimer = 0.13
                }
            }

            // 垂直跳跃物理
            if sheep.jumpHeight > 0 || sheep.jumpVel > 0 {
                sheep.jumpVel -= 380 * dt
                sheep.jumpHeight += sheep.jumpVel * dt
                if sheep.jumpHeight <= 0 {
                    sheep.jumpHeight = 0
                    sheep.jumpVel = 0
                    sheep.squashX = 1.18
                    sheep.squashY = 0.84
                }
            }

            // 生理需求随时间自然演变（不同性格速率不同）
            if sheep.state != .grabbed {
                let hungerRate: CGFloat = sheep.personality == .foodie ? 0.022 : 0.013
                let tireRate: CGFloat = sheep.personality == .sleepy ? 0.020 : 0.011
                let dirtyRate: CGFloat = sheep.personality == .neat ? 0.018 : 0.009

                if sheep.state != .grazing {
                    sheep.hunger = min(1.0, sheep.hunger + hungerRate * dt)
                }
                if sheep.state != .sleeping {
                    sheep.energy = max(0.0, sheep.energy - tireRate * dt)
                }
                if sheep.state != .bathing {
                    sheep.cleanliness = max(0.0, sheep.cleanliness - dirtyRate * dt)
                }
            }

            // 各行为状态执行
            switch sheep.state {
            case .grabbed:
                sheep.walkPhase += dt * 22.0
                sheep.headBob = sin(sheep.walkPhase) * 2.0

            case .wandering:
                if let target = sheep.targetPos {
                    let arrived = moveSheep(sheep, toward: target, speed: 34.0, dt: dt)
                    if arrived || sheep.stateTimer >= sheep.stateDuration {
                        chooseNextAutonomousState(for: sheep)
                    }
                } else {
                    sheep.targetPos = randomLandPoint(in: size)
                }

            case .grazing:
                sheep.vel = .zero
                sheep.hunger = max(0.0, sheep.hunger - 0.12 * dt)
                sheep.energy = min(1.0, sheep.energy + 0.03 * dt)
                sheep.headBob = abs(sin(elapsedTime * 6.5 + CGFloat(sheep.id))) * 3.5

                // 如果正在啃玩家种的草丛，消耗草丛
                if let grassID = sheep.targetGrassID,
                   let idx = grassTufts.firstIndex(where: { $0.id == grassID }) {
                    grassTufts[idx].amount = max(0, grassTufts[idx].amount - dt * 0.28)
                    if grassTufts[idx].amount <= 0.06 {
                        sheep.targetGrassID = nil
                    }
                }

                if sheep.particleCooldown <= 0 {
                    sheep.particleCooldown = CGFloat.random(in: 0.45...0.85)
                    let mouthPos = headPoint(for: sheep)
                    spawnParticle(.grassChip, at: mouthPos, count: 2)
                }

                if sheep.hunger <= 0.08 || sheep.stateTimer >= sheep.stateDuration {
                    sheep.targetGrassID = nil
                    chooseNextAutonomousState(for: sheep)
                }

            case .sleeping:
                sheep.vel = .zero
                sheep.energy = min(1.0, sheep.energy + 0.075 * dt)
                sheep.headBob = 0
                if sheep.particleCooldown <= 0 {
                    sheep.particleCooldown = 1.25
                    let zPos = CGPoint(x: sheep.pos.x + 10, y: sheep.pos.y - 16 * sheep.baseScale)
                    spawnParticle(.zzz, at: zPos, count: 1)
                }
                if sheep.energy >= 0.98 || sheep.stateTimer >= sheep.stateDuration {
                    sheep.jumpVel = 95
                    chooseNextAutonomousState(for: sheep)
                }

            case .goingToBath:
                let target = sheep.targetPos ?? randomStreamBathPoint(near: sheep.pos, in: size)
                sheep.targetPos = target
                let arrived = moveSheep(sheep, toward: target, speed: 46.0, dt: dt)
                if arrived || isInStream(sheep.pos, in: size, margin: -4) {
                    sheep.state = .bathing
                    sheep.stateTimer = 0
                    sheep.stateDuration = CGFloat.random(in: 5.5...8.5)
                    sheep.jumpVel = 85
                    spawnParticle(.waterSplash, at: sheep.pos, count: 8)
                    spawnParticle(.ripple, at: sheep.pos, count: 1)
                } else if sheep.stateTimer > 12.0 {
                    chooseNextAutonomousState(for: sheep)
                }

            case .bathing:
                sheep.vel = .zero
                sheep.cleanliness = min(1.0, sheep.cleanliness + 0.16 * dt)
                sheep.energy = min(1.0, sheep.energy + 0.04 * dt)
                sheep.walkPhase += dt * 7.5
                sheep.facingAngle += sin(elapsedTime * 4.5 + CGFloat(sheep.id)) * dt * 0.9

                if sheep.particleCooldown <= 0 {
                    sheep.particleCooldown = CGFloat.random(in: 0.28...0.52)
                    spawnParticle(.bubble, at: CGPoint(x: sheep.pos.x + CGFloat.random(in: -10...10), y: sheep.pos.y - 6), count: 2)
                    if Bool.random() {
                        spawnParticle(.ripple, at: sheep.pos, count: 1)
                    }
                }

                if sheep.cleanliness >= 0.99 || sheep.stateTimer >= sheep.stateDuration {
                    // 洗完澡抖抖毛，开心地跑回草坪
                    spawnParticle(.waterSplash, at: sheep.pos, count: 10)
                    spawnParticle(.star, at: CGPoint(x: sheep.pos.x, y: sheep.pos.y - 12), count: 4)
                    sheep.jumpVel = 110
                    sheep.state = .wandering
                    sheep.stateTimer = 0
                    sheep.stateDuration = 4.5
                    sheep.targetPos = randomLandPoint(in: size)
                }

            case .startled:
                sheep.vel = .zero
                if sheep.stateTimer >= 0.34 {
                    sheep.state = .angryWindup
                    sheep.stateTimer = 0
                    sheep.stateDuration = 0.52
                    facePoint(sheep, target: sheep.chargeTarget)
                    spawnParticle(.angerMark, at: CGPoint(x: sheep.pos.x, y: sheep.pos.y - 24 * sheep.baseScale), count: 1)
                }

            case .angryWindup:
                sheep.vel = .zero
                facePoint(sheep, target: sheep.chargeTarget)
                sheep.walkPhase += dt * 20.0
                sheep.squashX = 1.14
                sheep.squashY = 0.88
                if sheep.particleCooldown <= 0 {
                    sheep.particleCooldown = 0.14
                    spawnParticle(.steam, at: headPoint(for: sheep), count: 2)
                    spawnParticle(.dust, at: CGPoint(x: sheep.pos.x, y: sheep.pos.y + 8), count: 1)
                }
                if sheep.stateTimer >= sheep.stateDuration {
                    sheep.state = .angryCharge
                    sheep.stateTimer = 0
                    sheep.stateDuration = 1.1
                    sheep.jumpVel = 90
                    mediumImpact.impactOccurred()
                }

            case .angryCharge:
                let arrived = moveSheep(sheep, toward: sheep.chargeTarget, speed: 225.0, dt: dt)
                if sheep.particleCooldown <= 0 {
                    sheep.particleCooldown = 0.08
                    spawnParticle(.dust, at: sheep.pos, count: 2)
                }
                if arrived || sheep.stateTimer >= sheep.stateDuration {
                    // 猛撞到目标点！爆出冲击波 + CoreHaptics 闷震反馈 + 小羊弹回晕乎乎冒星星
                    PastureHapticEngine.shared.playThud(intensity: 0.92)
                    screenShakeAmount = 5.5
                    spawnParticle(.shockwave, at: sheep.pos, count: 1)
                    spawnParticle(.spark, at: headPoint(for: sheep), count: 10)

                    // 反向弹退
                    let backAngle = sheep.facingAngle + CGFloat.pi
                    sheep.vel = CGPoint(x: cos(backAngle) * 75, y: sin(backAngle) * 75)
                    sheep.jumpVel = 125
                    sheep.squashX = 0.78
                    sheep.squashY = 1.24
                    sheep.state = .dizzy
                    sheep.stateTimer = 0
                    sheep.stateDuration = 2.4
                    sheep.annoyance = 0.2
                }

            case .dizzy:
                sheep.pos.x += sheep.vel.x * dt
                sheep.pos.y += sheep.vel.y * dt
                sheep.vel.x *= pow(0.06, dt)
                sheep.vel.y *= pow(0.06, dt)
                if sheep.particleCooldown <= 0 {
                    sheep.particleCooldown = 0.35
                    spawnParticle(.star, at: CGPoint(x: sheep.pos.x, y: sheep.pos.y - 20 * sheep.baseScale), count: 1)
                }
                if sheep.stateTimer >= sheep.stateDuration {
                    chooseNextAutonomousState(for: sheep)
                }

            case .happy:
                sheep.vel = .zero
                sheep.headBob = abs(sin(elapsedTime * 8.0)) * 2.5
                if sheep.jumpHeight == 0 && sheep.stateTimer < 0.8 && Int(sheep.stateTimer * 10) % 4 == 0 {
                    sheep.jumpVel = 105
                }
                if sheep.particleCooldown <= 0 {
                    sheep.particleCooldown = 0.45
                    spawnParticle(.heart, at: CGPoint(x: sheep.pos.x, y: sheep.pos.y - 20 * sheep.baseScale), count: 1)
                }
                if sheep.stateTimer >= sheep.stateDuration {
                    chooseNextAutonomousState(for: sheep)
                }

            case .fightPrepare:
                guard let partnerID = sheep.fightPartnerID,
                      let partner = sheepList.first(where: { $0.id == partnerID }),
                      (partner.state == .fightPrepare || partner.state == .fightCharge) else {
                    sheep.fightPartnerID = nil
                    chooseNextAutonomousState(for: sheep)
                    continue
                }
                facePoint(sheep, target: partner.pos)
                // 稍微后退蓄力
                let awayAngle = sheep.facingAngle + CGFloat.pi
                let dist = hypot(partner.pos.x - sheep.pos.x, partner.pos.y - sheep.pos.y)
                if dist < 66 {
                    sheep.pos.x += cos(awayAngle) * 32 * dt
                    sheep.pos.y += sin(awayAngle) * 32 * dt
                }
                sheep.walkPhase += dt * 16.0
                if sheep.particleCooldown <= 0 {
                    sheep.particleCooldown = 0.24
                    spawnParticle(.dust, at: sheep.pos, count: 1)
                }
                if sheep.stateTimer >= sheep.stateDuration {
                    sheep.state = .fightCharge
                    sheep.stateTimer = 0
                    sheep.stateDuration = 0.9
                    sheep.chargeTarget = CGPoint(
                        x: (sheep.pos.x + partner.pos.x) * 0.5,
                        y: (sheep.pos.y + partner.pos.y) * 0.5
                    )
                }

            case .fightCharge:
                guard let partnerID = sheep.fightPartnerID,
                      let partner = sheepList.first(where: { $0.id == partnerID }) else {
                    sheep.fightPartnerID = nil
                    chooseNextAutonomousState(for: sheep)
                    continue
                }
                _ = moveSheep(sheep, toward: partner.pos, speed: 175.0, dt: dt)
                let dist = hypot(partner.pos.x - sheep.pos.x, partner.pos.y - sheep.pos.y)
                if dist <= 28.0 || sheep.stateTimer >= sheep.stateDuration {
                    // 两羊脑门碰撞！
                    let mid = CGPoint(x: (sheep.pos.x + partner.pos.x) * 0.5, y: (sheep.pos.y + partner.pos.y) * 0.5)
                    if sheep.id < partner.id {
                        PastureHapticEngine.shared.playThud(intensity: 0.65)
                        spawnParticle(.spark, at: mid, count: 8)
                        spawnParticle(.shockwave, at: mid, count: 1)
                    }
                    let away = atan2(sheep.pos.y - partner.pos.y, sheep.pos.x - partner.pos.x)
                    sheep.vel = CGPoint(x: cos(away) * 85, y: sin(away) * 85)
                    sheep.jumpVel = 115
                    sheep.squashX = 0.80
                    sheep.squashY = 1.22
                    sheep.fightPartnerID = nil
                    sheep.state = .dizzy
                    sheep.stateTimer = 0
                    sheep.stateDuration = 1.6
                }
            }

            // 保持小羊在屏幕牧场范围内
            if sheep.state != .grabbed {
                sheep.pos.x = min(max(sheep.pos.x, area.minX), area.maxX)
                sheep.pos.y = min(max(sheep.pos.y, area.minY), area.maxY)
            }
        }

        // 小羊之间柔和排斥（避免重叠成一团）+ 偶发两羊擦肩打架
        resolveSheepSeparationAndFights(dt: dt)
    }

    private func resolveSheepSeparationAndFights(dt: CGFloat) {
        let count = sheepList.count
        for i in 0..<count {
            for j in (i + 1)..<count {
                let a = sheepList[i]
                let b = sheepList[j]
                if a.state == .grabbed || b.state == .grabbed { continue }
                if a.state == .fightCharge || b.state == .fightCharge { continue }

                let dx = b.pos.x - a.pos.x
                let dy = b.pos.y - a.pos.y
                let dist = hypot(dx, dy)
                let minDist: CGFloat = 28.0 * (a.baseScale + b.baseScale) * 0.5

                if dist > 0.01 && dist < minDist {
                    let push = (minDist - dist) * 0.5 * min(1, dt * 8.0)
                    let nx = dx / dist
                    let ny = dy / dist
                    a.pos.x -= nx * push
                    a.pos.y -= ny * push
                    b.pos.x += nx * push
                    b.pos.y += ny * push

                    // 两个醒着闲逛的羊靠很近时，有小概率触发搞笑对顶打架！
                    if a.state == .wandering && b.state == .wandering {
                        let fightChance: CGFloat = (a.personality == .feisty || b.personality == .feisty) ? 0.018 : 0.004
                        if CGFloat.random(in: 0...1) < fightChance {
                            triggerFight(between: a, and: b)
                        }
                    }
                }
            }
        }
    }

    private func triggerFight(between a: SheepAgent, and b: SheepAgent) {
        a.state = .fightPrepare
        a.stateTimer = 0
        a.stateDuration = 0.72
        a.fightPartnerID = b.id

        b.state = .fightPrepare
        b.stateTimer = 0
        b.stateDuration = 0.72
        b.fightPartnerID = a.id

        spawnParticle(.angerMark, at: CGPoint(x: a.pos.x, y: a.pos.y - 22 * a.baseScale), count: 1)
        spawnParticle(.angerMark, at: CGPoint(x: b.pos.x, y: b.pos.y - 22 * b.baseScale), count: 1)
    }

    private func nearestTreeShelter(for sheep: SheepAgent, in size: CGSize) -> (treeCenter: CGPoint, treeRadius: CGFloat, targetPoint: CGPoint)? {
        guard !trees.isEmpty else { return nil }
        let sorted = trees.sorted { a, b in
            let pa = treeWorldCenter(for: a, in: size)
            let pb = treeWorldCenter(for: b, in: size)
            return hypot(pa.x - sheep.pos.x, pa.y - sheep.pos.y) < hypot(pb.x - sheep.pos.x, pb.y - sheep.pos.y)
        }
        let nearby = sorted.filter { tree in
            let c = treeWorldCenter(for: tree, in: size)
            return hypot(c.x - sheep.pos.x, c.y - sheep.pos.y) <= 260.0
        }
        let chosen: PastureTree
        if nearby.count >= 2 {
            chosen = nearby[sheep.id % min(2, nearby.count)]
        } else if let nearest = sorted.first {
            let nc = treeWorldCenter(for: nearest, in: size)
            guard hypot(nc.x - sheep.pos.x, nc.y - sheep.pos.y) <= 380.0 else { return nil }
            chosen = nearest
        } else {
            return nil
        }

        let center = treeWorldCenter(for: chosen, in: size)
        let area = playableBounds(in: size)
        let slotAngle = CGFloat(sheep.id) * 1.37 + 0.45
        let ringR = chosen.radius * CGFloat.random(in: 0.55...0.95)
        var pt = CGPoint(
            x: min(max(center.x + cos(slotAngle) * ringR, area.minX), area.maxX),
            y: min(max(center.y + max(4.0, sin(slotAngle) * ringR * 0.55 + chosen.radius * 0.28), area.minY), area.maxY)
        )
        if isInStream(pt, in: size, margin: 10) {
            let streamX = streamCenterX(at: pt.y, in: size)
            let safeOffset = streamHalfWidth(in: size) + 14.0
            pt.x = (center.x >= streamX)
                ? min(area.maxX, streamX + safeOffset)
                : max(area.minX, streamX - safeOffset)
        }
        return (center, chosen.radius, pt)
    }

    private func chooseNextAutonomousState(for sheep: SheepAgent) {
        let size = activeWorldSize()
        sheep.stateTimer = 0
        sheep.fightPartnerID = nil

        // 0. 雨天 / 雷暴专属行为：就近分散到树冠底下躲雨避湿（避免扎堆朝顶部冲）
        if (weatherKind == .rain || weatherKind == .thunderstorm),
           let shelter = nearestTreeShelter(for: sheep, in: size) {
            let distToTreeCenter = hypot(shelter.treeCenter.x - sheep.pos.x, shelter.treeCenter.y - sheep.pos.y)
            let shelterRadius = max(58.0, shelter.treeRadius + 32.0)
            if distToTreeCenter <= shelterRadius && !isInStream(sheep.pos, in: size, margin: 6) {
                sheep.state = CGFloat.random(in: 0...1) < 0.65 ? .sleeping : .grazing
                sheep.stateDuration = CGFloat.random(in: 7.0...12.0)
                return
            } else if distToTreeCenter > shelterRadius && CGFloat.random(in: 0...1) < 0.48 {
                sheep.state = .wandering
                sheep.targetPos = shelter.targetPoint
                sheep.stateDuration = 7.0
                return
            }
        }

        // 0.5 下雪天专属行为：小羊缩成一团取暖，更喜欢靠拢羊群中心
        if weatherKind == .snow && !sheepList.isEmpty && CGFloat.random(in: 0...1) < 0.52 {
            let sum = sheepList.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.pos.x, y: $0.y + $1.pos.y) }
            let center = CGPoint(x: sum.x / CGFloat(sheepList.count), y: sum.y / CGFloat(sheepList.count))
            let distToFlock = hypot(center.x - sheep.pos.x, center.y - sheep.pos.y)
            if distToFlock > 52 {
                sheep.state = .wandering
                sheep.targetPos = CGPoint(
                    x: center.x + CGFloat.random(in: -32...32),
                    y: center.y + CGFloat.random(in: -32...32)
                )
                sheep.stateDuration = 5.5
                return
            }
        }

        // 1. 特别脏 -> 去左侧小溪洗澡（雷暴/下雪天不下水）
        let bathThreshold: CGFloat = sheep.personality == .neat ? 0.52 : 0.30
        if sheep.cleanliness < bathThreshold && weatherKind != .thunderstorm && weatherKind != .snow {
            sheep.state = .goingToBath
            sheep.targetPos = randomStreamBathPoint(near: sheep.pos, in: size)
            sheep.stateDuration = 12.0
            return
        }

        // 2. 特别困 -> 原地或树荫边睡觉打呼噜
        let sleepThreshold: CGFloat = sheep.personality == .sleepy ? 0.48 : 0.28
        if sheep.energy < sleepThreshold && !isInStream(sheep.pos, in: size, margin: 6) {
            sheep.state = .sleeping
            sheep.stateDuration = CGFloat.random(in: 8.5...14.0)
            return
        }

        // 3. 附近有玩家种的鲜草且有点饿 -> 奔向鲜草吃草
        if sheep.hunger > 0.30, let grass = nearestGrassTuft(to: sheep.pos, maxDistance: 170) {
            let d = hypot(grass.pos.x - sheep.pos.x, grass.pos.y - sheep.pos.y)
            if d < 22 {
                sheep.state = .grazing
                sheep.targetGrassID = grass.id
                sheep.stateDuration = CGFloat.random(in: 5.0...8.5)
            } else {
                sheep.state = .wandering
                sheep.targetPos = grass.pos
                sheep.targetGrassID = grass.id
                sheep.stateDuration = 6.0
            }
            return
        }

        // 4. 饿了 -> 就地低头吃草
        let hungerThreshold: CGFloat = sheep.personality == .foodie ? 0.42 : 0.62
        if sheep.hunger > hungerThreshold && !isInStream(sheep.pos, in: size, margin: 6) {
            sheep.state = .grazing
            sheep.stateDuration = CGFloat.random(in: 4.5...7.5)
            return
        }

        // 5. 否则按性格概率随机挑一个生动动作
        let roll = CGFloat.random(in: 0...1)
        if roll < 0.14 && !isInStream(sheep.pos, in: size, margin: 6) {
            sheep.state = .sleeping
            sheep.stateDuration = CGFloat.random(in: 7.5...12.0)
        } else if roll < 0.38 && !isInStream(sheep.pos, in: size, margin: 6) {
            sheep.state = .grazing
            sheep.stateDuration = CGFloat.random(in: 4.0...7.0)
        } else if roll < 0.46 {
            sheep.state = .goingToBath
            sheep.targetPos = randomStreamBathPoint(near: sheep.pos, in: size)
            sheep.stateDuration = 11.0
        } else if roll < 0.54 {
            // 找一只空闲伙伴来场偶发打架
            if let partner = sheepList.first(where: {
                $0.id != sheep.id && $0.state == .wandering
                && hypot($0.pos.x - sheep.pos.x, $0.pos.y - sheep.pos.y) < 110
            }) {
                triggerFight(between: sheep, and: partner)
            } else {
                sheep.state = .wandering
                sheep.targetPos = randomLandPoint(in: size)
                sheep.stateDuration = CGFloat.random(in: 3.5...7.0)
            }
        } else {
            sheep.state = .wandering
            sheep.targetPos = randomLandPoint(in: size)
            sheep.stateDuration = CGFloat.random(in: 3.5...7.0)
        }
    }

    private func moveSheep(_ sheep: SheepAgent, toward target: CGPoint, speed: CGFloat, dt: CGFloat) -> Bool {
        let dx = target.x - sheep.pos.x
        let dy = target.y - sheep.pos.y
        let dist = hypot(dx, dy)
        if dist <= 6.0 {
            sheep.vel = .zero
            return true
        }

        let desiredAngle = atan2(dy, dx)
        sheep.facingAngle = lerpAngle(from: sheep.facingAngle, to: desiredAngle, factor: min(1.0, dt * 10.0))

        let weatherSpeedScale: CGFloat = weatherKind == .snow ? 0.72 : 1.0
        let stepDist = min(dist, speed * weatherSpeedScale * dt)
        sheep.pos.x += (dx / dist) * stepDist
        sheep.pos.y += (dy / dist) * stepDist
        sheep.walkPhase += dt * (speed * 0.24)
        // 小碎步轻微颠簸
        if sheep.jumpHeight == 0 {
            sheep.headBob = abs(sin(sheep.walkPhase)) * 1.8
        }
        return dist - stepDist <= 6.0
    }

    private func facePoint(_ sheep: SheepAgent, target: CGPoint) {
        let angle = atan2(target.y - sheep.pos.y, target.x - sheep.pos.x)
        sheep.facingAngle = angle
    }

    private func lerpAngle(from: CGFloat, to: CGFloat, factor: CGFloat) -> CGFloat {
        var diff = (to - from).truncatingRemainder(dividingBy: CGFloat.pi * 2)
        if diff > CGFloat.pi { diff -= CGFloat.pi * 2 }
        if diff < -CGFloat.pi { diff += CGFloat.pi * 2 }
        return from + diff * factor
    }

    private func headPoint(for sheep: SheepAgent) -> CGPoint {
        let offset = 16.0 * sheep.baseScale
        return CGPoint(
            x: sheep.pos.x + cos(sheep.facingAngle) * offset,
            y: sheep.pos.y + sin(sheep.facingAngle) * offset - sheep.jumpHeight
        )
    }

    private func randomLandPoint(in size: CGSize) -> CGPoint {
        let area = playableBounds(in: size)
        for _ in 0..<12 {
            let pt = CGPoint(
                x: CGFloat.random(in: area.minX...area.maxX),
                y: CGFloat.random(in: area.minY...area.maxY)
            )
            if !isInStream(pt, in: size, margin: 14) {
                return pt
            }
        }
        return CGPoint(x: area.midX, y: area.midY)
    }

    private func randomStreamBathPoint(near pos: CGPoint, in size: CGSize) -> CGPoint {
        let area = playableBounds(in: size)
        let y = min(max(pos.y + CGFloat.random(in: -60...60), area.minY + 18), area.maxY - 18)
        let x = streamCenterX(at: y, in: size) + CGFloat.random(in: -4...4)
        return CGPoint(x: x, y: y)
    }

    private func nearestGrassTuft(to pos: CGPoint, maxDistance: CGFloat) -> GrassTuft? {
        var best: GrassTuft?
        var bestDist = maxDistance
        for tuft in grassTufts where tuft.amount > 0.2 {
            let d = hypot(tuft.pos.x - pos.x, tuft.pos.y - pos.y)
            if d < bestDist {
                bestDist = d
                best = tuft
            }
        }
        return best
    }

    // MARK: - 触摸交互（单指互动 + 双指拖动改变俯视角度 + 长按空地种树 + 点树5下删树 + 点小黑球听歌）
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        activeTouches.formUnion(touches)

        // 双指及以上：进入 2.5D 视角俯仰/偏航角调节模式（上下拖改俯角，左右拖旋转视角）
        if activeTouches.count >= 2 {
            cancelSingleTouchInteraction()
            isTiltingCamera = true
            pitchVelocity = 0
            yawVelocity = 0
            lastPanMidpoint = midpointOfActiveTouches()
            lastPanTimestamp = CACurrentMediaTime()
            return
        }

        guard let touch = touches.first else { return }
        let screenPt = touch.location(in: self)
        let worldPt = screenToWorld(screenPt)
        activeTouchID = ObjectIdentifier(touch)
        touchStartPoint = screenPt
        touchCurrentPoint = screenPt
        lastTouchPoint = screenPt
        touchStartTime = CACurrentMediaTime()
        didMoveSignificantly = false
        didPlantTreeDuringHold = false
        petAccumulatedDistance = 0
        grabbedSheep = nil
        pettingSheep = nil
        pendingTreePlantWorldPoint = nil

        lightImpact.prepare()
        mediumImpact.prepare()
        heavyImpact.prepare()

        // 如果按在某只小羊身上，准备识别是「轻戳 / 温柔抚摸 / 拎起来拖走」
        if let hit = sheepHitTest(at: worldPt) {
            pettingSheep = hit
            return
        }

        // 如果按在小黑球、树木或小溪以外的空草地，启动长按种树倒计时（0.45s）
        let size = activeWorldSize()
        let onDog = blackBallHitTest(at: worldPt)
        let onTree = treeHitIndex(at: worldPt) != nil
        let inStream = isInStream(worldPt, in: size, margin: 10)
        if !onDog && !onTree && !inStream && playableBounds(in: size).contains(worldPt) {
            pendingTreePlantWorldPoint = worldPt
            longPressStartTime = CACurrentMediaTime()
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if isTiltingCamera {
            let now = CACurrentMediaTime()
            let mid = midpointOfActiveTouches()
            let dx = mid.x - lastPanMidpoint.x
            let dy = mid.y - lastPanMidpoint.y
            let dt = max(0.004, now - lastPanTimestamp)

            // 双指上推 -> 增大俯角（0° 垂直正俯视 ~ 45° 立体斜视无限草场）；下滑 -> 回到垂直俯视
            let deltaPitch = -dy * 0.22
            // 双指往右拖 -> 视角同步往右转（保持手势方向与视角方向一致），全周 360° 无边界顺滑旋转
            let deltaYaw = -dx * 0.22

            cameraPitchDeg = min(45.0, max(0.0, cameraPitchDeg + deltaPitch))
            cameraYawDeg = normalizedYaw(cameraYawDeg + deltaYaw)
            pitchVelocity = deltaPitch / CGFloat(dt) * 0.32
            yawVelocity = deltaYaw / CGFloat(dt) * 0.32

            lastPanMidpoint = mid
            lastPanTimestamp = now
            return
        }

        guard let touch = touches.first, ObjectIdentifier(touch) == activeTouchID else { return }
        let screenPt = touch.location(in: self)
        let worldPt = screenToWorld(screenPt)
        let stepDist = hypot(screenPt.x - lastTouchPoint.x, screenPt.y - lastTouchPoint.y)
        let totalDist = hypot(screenPt.x - touchStartPoint.x, screenPt.y - touchStartPoint.y)
        touchCurrentPoint = screenPt
        lastTouchPoint = screenPt

        if totalDist > 10 {
            didMoveSignificantly = true
            pendingTreePlantWorldPoint = nil
        }

        // 1. 已经拎起小羊 -> 跟随手指拖走
        if let grabbed = grabbedSheep {
            let area = playableBounds(in: activeWorldSize())
            grabbed.pos = CGPoint(
                x: min(max(worldPt.x, area.minX), area.maxX),
                y: min(max(worldPt.y, area.minY), area.maxY)
            )
            grabbed.jumpHeight = 22.0
            return
        }

        // 2. 在小羊附近来回轻搓抚摸 vs 拖出范围拎起小羊
        if let target = pettingSheep {
            let distFromSheep = hypot(worldPt.x - target.pos.x, worldPt.y - target.pos.y)
            let holdTime = CACurrentMediaTime() - touchStartTime

            if distFromSheep > 44 && holdTime > 0.16 {
                grabbedSheep = target
                pettingSheep = nil
                target.state = .grabbed
                target.stateTimer = 0
                target.fightPartnerID = nil
                target.jumpHeight = 22.0
                target.squashX = 0.88
                target.squashY = 1.16
                mediumImpact.impactOccurred()
                return
            }

            petAccumulatedDistance += stepDist
            if petAccumulatedDistance > 26 && target.petCooldown <= 0 {
                petAccumulatedDistance = 0
                target.petCooldown = 0.28
                if target.state != .sleeping {
                    target.state = .happy
                    target.stateTimer = 0
                    target.stateDuration = 2.2
                    target.annoyance = max(0, target.annoyance - 0.5)
                    target.squashX = 1.12
                    target.squashY = 0.90
                    selectionFeedback.selectionChanged()
                    spawnParticle(.heart, at: CGPoint(x: target.pos.x, y: target.pos.y - 22 * target.baseScale), count: 2)
                }
            }
        } else if isInStream(worldPt, in: activeWorldSize(), margin: 4) && stepDist > 12 {
            if Int(elapsedTime * 20) % 2 == 0 {
                spawnParticle(.ripple, at: worldPt, count: 1)
                spawnParticle(.waterSplash, at: worldPt, count: 2)
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        activeTouches.subtract(touches)

        if isTiltingCamera {
            if activeTouches.count < 2 {
                isTiltingCamera = false
            }
            if activeTouches.isEmpty {
                resetTouchState()
            }
            return
        }

        guard let touch = touches.first, ObjectIdentifier(touch) == activeTouchID else { return }
        let worldPt = screenToWorld(touch.location(in: self))
        let alreadyPlantedTree = didPlantTreeDuringHold
        defer { resetTouchState() }

        if let grabbed = grabbedSheep {
            releaseGrabbedSheep(grabbed, at: worldPt)
            return
        }

        if !didMoveSignificantly && !alreadyPlantedTree {
            handleTap(at: worldPt)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        activeTouches.subtract(touches)
        if let grabbed = grabbedSheep {
            releaseGrabbedSheep(grabbed, at: grabbed.pos)
        }
        isTiltingCamera = false
        resetTouchState()
    }

    private func midpointOfActiveTouches() -> CGPoint {
        guard !activeTouches.isEmpty else { return .zero }
        var sx: CGFloat = 0
        var sy: CGFloat = 0
        for t in activeTouches {
            let p = t.location(in: self)
            sx += p.x
            sy += p.y
        }
        let c = CGFloat(activeTouches.count)
        return CGPoint(x: sx / c, y: sy / c)
    }

    private func cancelSingleTouchInteraction() {
        if let grabbed = grabbedSheep {
            releaseGrabbedSheep(grabbed, at: grabbed.pos)
        }
        activeTouchID = nil
        grabbedSheep = nil
        pettingSheep = nil
        pendingTreePlantWorldPoint = nil
        didPlantTreeDuringHold = false
        didMoveSignificantly = false
        petAccumulatedDistance = 0
    }

    private func resetTouchState() {
        activeTouchID = nil
        grabbedSheep = nil
        pettingSheep = nil
        pendingTreePlantWorldPoint = nil
        didPlantTreeDuringHold = false
        didMoveSignificantly = false
        petAccumulatedDistance = 0
    }

    private func releaseGrabbedSheep(_ sheep: SheepAgent, at pt: CGPoint) {
        let size = activeWorldSize()
        sheep.jumpVel = 40
        sheep.squashX = 1.20
        sheep.squashY = 0.82
        lightImpact.impactOccurred()

        // 扔进小溪 -> 扑通开始洗澡！
        if isInStream(sheep.pos, in: size, margin: 6) {
            sheep.state = .bathing
            sheep.stateTimer = 0
            sheep.stateDuration = 6.5
            spawnParticle(.waterSplash, at: sheep.pos, count: 12)
            spawnParticle(.bubble, at: sheep.pos, count: 5)
            spawnParticle(.ripple, at: sheep.pos, count: 1)
            return
        }

        // 扔到另一只小羊脸上 -> 立刻触发两羊打架！
        if let other = sheepList.first(where: {
            $0.id != sheep.id && $0.state != .sleeping && $0.state != .grabbed
            && hypot($0.pos.x - sheep.pos.x, $0.pos.y - sheep.pos.y) < 46
        }) {
            triggerFight(between: sheep, and: other)
            return
        }

        // 扔在草地上 -> 落灰并恢复自主行动
        spawnParticle(.dust, at: sheep.pos, count: 5)
        sheep.state = .wandering
        sheep.stateTimer = 0
        sheep.stateDuration = 3.5
        sheep.targetPos = randomLandPoint(in: size)
    }

    private func blackBallHitTest(at worldPt: CGPoint) -> Bool {
        guard let dog = blackBallDog else { return false }
        let visualCenter = CGPoint(x: dog.pos.x, y: dog.pos.y - dog.jumpHeight)
        return hypot(worldPt.x - visualCenter.x, worldPt.y - visualCenter.y) <= dog.baseRadius + 14
    }

    private func treeHitIndex(at worldPt: CGPoint) -> Int? {
        let size = activeWorldSize()
        for i in trees.indices.reversed() {
            let treeCenter = treeWorldCenter(for: trees[i], in: size)
            if hypot(worldPt.x - treeCenter.x, worldPt.y - treeCenter.y) <= trees[i].radius + 14 {
                return i
            }
        }
        return nil
    }

    private func plantTree(at worldPt: CGPoint) {
        let size = activeWorldSize()
        guard size.width > 10, size.height > 10 else { return }
        let meadow = coreMeadowRect(in: size)
        let isSakura = Int.random(in: 0..<4) == 0
        let radius = CGFloat.random(in: 20...27)
        let norm = CGPoint(
            x: (worldPt.x - meadow.minX) / max(meadow.width, 1),
            y: (worldPt.y - meadow.minY) / max(meadow.height, 1)
        )
        let newTree = PastureTree(
            id: UUID(),
            normalizedPos: norm,
            radius: radius,
            isSakura: isSakura,
            swayAngle: 0,
            swayVel: 5.5,
            growProgress: 0.05
        )
        trees.append(newTree)
        if trees.count > 28 {
            trees.removeFirst()
        }
        mediumImpact.impactOccurred()
        spawnParticle(isSakura ? .sakuraPetal : .leaf, at: worldPt, count: 12)
        spawnParticle(.dust, at: worldPt, count: 5)
        persistPastureProps()
    }

    private func handleTap(at pt: CGPoint) {
        let size = activeWorldSize()

        // 0. 点中小黑球牧羊犬 -> 炫彩星环庆祝 + CoreHaptics 清脆双震并触发跳转网易云播放音乐！
        if blackBallHitTest(at: pt), let dog = blackBallDog {
            PastureHapticEngine.shared.playBounce()
            dog.mood = .celebrating
            dog.shape = .circle
            dog.moodTimer = 0
            dog.moodDuration = 2.6
            dog.jumpVel = 155
            dog.squashX = 0.84
            dog.squashY = 1.20
            dog.rainbowArcProgress = 0.04
            spawnParticle(.star, at: CGPoint(x: dog.pos.x, y: dog.pos.y - 22), count: 8)
            spawnParticle(.shockwave, at: dog.pos, count: 1)
            onBlackBallTap?()
            return
        }

        // 1. 戳中某只小羊！
        if let sheep = sheepHitTest(at: pt) {
            pokeSheep(sheep, tapPoint: pt)
            return
        }

        // 2. 轻点某棵树：摇晃掉叶；连续点满 5 下删除这棵树！
        if let i = treeHitIndex(at: pt) {
            let treeCenter = treeWorldCenter(for: trees[i], in: size)
            let now = CACurrentMediaTime()
            if now - trees[i].lastTapTime > 4.0 {
                trees[i].tapCount = 1
            } else {
                trees[i].tapCount += 1
            }
            trees[i].lastTapTime = now

            if trees[i].tapCount >= 5 {
                let wasSakura = trees[i].isSakura
                trees.remove(at: i)
                heavyImpact.impactOccurred()
                spawnParticle(wasSakura ? .sakuraPetal : .leaf, at: treeCenter, count: 18)
                spawnParticle(.dust, at: treeCenter, count: 8)
                spawnParticle(.shockwave, at: treeCenter, count: 1)
                persistPastureProps()
            } else {
                trees[i].swayVel += (pt.x < treeCenter.x ? 1.0 : -1.0) * (5.8 + CGFloat(trees[i].tapCount) * 1.4)
                PastureHapticEngine.shared.playLeafRustle()
                spawnParticle(trees[i].isSakura ? .sakuraPetal : .leaf, at: treeCenter, count: 10)
                if trees[i].snowCoverage > 0.18 {
                    shedSnowFromTree(
                        at: i,
                        impulseX: pt.x < treeCenter.x ? 0.6 : -0.6,
                        impulseY: 0.3,
                        fractionRange: 0.30...0.48
                    )
                }
            }
            return
        }

        // 2.5 轻点雪人 -> Q 弹摇晃抖落雪花并冒小星星
        if let smIdx = snowmen.indices.first(where: { idx in
            let sm = snowmen[idx]
            return hypot(pt.x - sm.pos.x, pt.y - (sm.pos.y - 12 * sm.scale)) < 26 * sm.scale
        }) {
            lightImpact.impactOccurred()
            snowmen[smIdx].swayVel += (pt.x < snowmen[smIdx].pos.x ? 1.0 : -1.0) * 6.5
            spawnParticle(.snowPuff, at: CGPoint(x: snowmen[smIdx].pos.x, y: snowmen[smIdx].pos.y - 18 * snowmen[smIdx].scale), count: 5)
            spawnParticle(.star, at: CGPoint(x: snowmen[smIdx].pos.x, y: snowmen[smIdx].pos.y - 26 * snowmen[smIdx].scale), count: 2)
            return
        }

        // 3. 轻点小溪水面 -> 激起水波与水花，吸引附近一只小羊来洗澡
        if isInStream(pt, in: size, margin: 6) {
            lightImpact.impactOccurred()
            spawnParticle(.ripple, at: pt, count: 1)
            spawnParticle(.waterSplash, at: pt, count: 7)
            if let candidate = sheepList
                .filter({ $0.state == .wandering || $0.state == .grazing })
                .min(by: { hypot($0.pos.x - pt.x, $0.pos.y - pt.y) < hypot($1.pos.x - pt.x, $1.pos.y - pt.y) }) {
                candidate.state = .goingToBath
                candidate.stateTimer = 0
                candidate.stateDuration = 10.0
                candidate.targetPos = pt
            }
            return
        }

        // 4. 轻点草坪空地 -> 长出一丛鲜嫩青草，召唤附近小羊跑来抢吃！
        let area = playableBounds(in: size)
        if area.contains(pt) {
            lightImpact.impactOccurred()
            let tuft = GrassTuft(pos: pt, amount: 1.0, growProgress: 0.05)
            grassTufts.append(tuft)
            if grassTufts.count > 16 {
                grassTufts.removeFirst()
            }
            spawnParticle(.grassChip, at: pt, count: 4)
            persistPastureProps()

            // 最多吸引附近 2 只空闲小羊屁颠屁颠跑过来吃草
            let nearby = sheepList
                .filter { $0.state == .wandering || $0.state == .happy }
                .sorted { hypot($0.pos.x - pt.x, $0.pos.y - pt.y) < hypot($1.pos.x - pt.x, $1.pos.y - pt.y) }
            for sheep in nearby.prefix(2) {
                sheep.targetPos = CGPoint(x: pt.x + CGFloat.random(in: -14...14), y: pt.y + CGFloat.random(in: -12...12))
                sheep.targetGrassID = tuft.id
                sheep.state = .wandering
                sheep.stateTimer = 0
                sheep.stateDuration = 6.0
                sheep.hunger = max(sheep.hunger, 0.55)
            }
        }
    }

    /// 戳小羊后的丰富情绪反应（睡觉被戳必暴怒冲撞！）
    private func pokeSheep(_ sheep: SheepAgent, tapPoint: CGPoint) {
        switch sheep.state {
        case .sleeping:
            // 核心亮点：睡觉被戳醒 -> 惊跳暴怒，喷白气低头朝你手指位置猛烈冲撞！
            mediumImpact.impactOccurred()
            sheep.state = .startled
            sheep.stateTimer = 0
            sheep.jumpVel = 165
            sheep.squashX = 0.80
            sheep.squashY = 1.25
            sheep.annoyance = 1.0
            sheep.chargeTarget = computeChargeTarget(from: sheep.pos, toward: tapPoint)
            spawnParticle(.angerMark, at: CGPoint(x: sheep.pos.x, y: sheep.pos.y - 24 * sheep.baseScale), count: 1)

        case .bathing:
            // 洗澡被戳 -> 溅起漫天泡泡和清凉水花，开心甩水
            lightImpact.impactOccurred()
            sheep.jumpVel = 115
            spawnParticle(.waterSplash, at: sheep.pos, count: 10)
            spawnParticle(.bubble, at: CGPoint(x: sheep.pos.x, y: sheep.pos.y - 10), count: 6)

        case .angryWindup, .angryCharge:
            // 正在生气时再戳 -> 怒气加倍冲更猛
            mediumImpact.impactOccurred()
            sheep.chargeTarget = computeChargeTarget(from: sheep.pos, toward: tapPoint)
            spawnParticle(.steam, at: headPoint(for: sheep), count: 3)

        default:
            // 醒着时被戳：第 1 次蹦起撒娇/好奇，连戳烦了就会暴怒朝你冲撞！
            sheep.annoyance += (sheep.personality == .feisty ? 0.65 : 0.45)
            if sheep.annoyance >= 0.95 {
                mediumImpact.impactOccurred()
                sheep.state = .startled
                sheep.stateTimer = 0
                sheep.jumpVel = 155
                sheep.chargeTarget = computeChargeTarget(from: sheep.pos, toward: tapPoint)
                spawnParticle(.angerMark, at: CGPoint(x: sheep.pos.x, y: sheep.pos.y - 24 * sheep.baseScale), count: 1)
            } else {
                lightImpact.impactOccurred()
                sheep.state = .happy
                sheep.stateTimer = 0
                sheep.stateDuration = 1.4
                sheep.jumpVel = 130
                sheep.squashX = 1.15
                sheep.squashY = 0.86
                spawnParticle(.heart, at: CGPoint(x: sheep.pos.x, y: sheep.pos.y - 20 * sheep.baseScale), count: 2)
            }
        }
    }

    /// 让暴怒小羊先冲向戳它的位置（如果点得太贴近小羊，往屏幕前方/下方再冲出一段，冲撞感超强！）
    private func computeChargeTarget(from sheepPos: CGPoint, toward tapPoint: CGPoint) -> CGPoint {
        let area = playableBounds(in: activeWorldSize())
        var dx = tapPoint.x - sheepPos.x
        var dy = tapPoint.y - sheepPos.y
        var dist = hypot(dx, dy)
        if dist < 14 {
            // 直接戳在正背上时，默认朝屏幕下方（面向用户）猛冲！
            dx = CGFloat.random(in: -0.4...0.4)
            dy = 1.0
            dist = hypot(dx, dy)
        }
        let chargeDist: CGFloat = 95.0
        let tx = min(max(sheepPos.x + (dx / dist) * chargeDist, area.minX), area.maxX)
        let ty = min(max(sheepPos.y + (dy / dist) * chargeDist, area.minY), area.maxY)
        return CGPoint(x: tx, y: ty)
    }

    private func sheepHitTest(at pt: CGPoint) -> SheepAgent? {
        // 按渲染从前到后（Y 从大到小）优先命中前景小羊
        let ordered = sheepList.sorted { $0.pos.y > $1.pos.y }
        return ordered.first { sheep in
            let visualCenter = CGPoint(x: sheep.pos.x, y: sheep.pos.y - sheep.jumpHeight)
            let hitR = 26.0 * sheep.baseScale
            return hypot(pt.x - visualCenter.x, pt.y - visualCenter.y) <= hitR
        }
    }

    // MARK: - 粒子生成与物理更新
    private func spawnParticle(_ kind: ParticleKind, at pos: CGPoint, count: Int) {
        if particles.count > 160 {
            particles.removeFirst(min(count, particles.count))
        }
        for _ in 0..<count {
            switch kind {
            case .zzz:
                particles.append(PastureParticle(
                    kind: .zzz,
                    pos: pos,
                    vel: CGPoint(x: CGFloat.random(in: 5...12), y: CGFloat.random(in: -22 ... -14)),
                    life: 1.6,
                    size: CGFloat.random(in: 11...15),
                    color: UIColor(red: 0.92, green: 0.97, blue: 1.0, alpha: 1)
                ))
            case .heart:
                particles.append(PastureParticle(
                    kind: .heart,
                    pos: CGPoint(x: pos.x + CGFloat.random(in: -8...8), y: pos.y),
                    vel: CGPoint(x: CGFloat.random(in: -14...14), y: CGFloat.random(in: -34 ... -20)),
                    life: 1.15,
                    size: CGFloat.random(in: 10...14),
                    color: UIColor(red: 1.0, green: 0.36, blue: 0.56, alpha: 1)
                ))
            case .angerMark:
                particles.append(PastureParticle(
                    kind: .angerMark,
                    pos: pos,
                    vel: CGPoint(x: 0, y: -14),
                    life: 0.95,
                    size: 16,
                    color: UIColor(red: 0.96, green: 0.22, blue: 0.20, alpha: 1)
                ))
            case .steam:
                particles.append(PastureParticle(
                    kind: .steam,
                    pos: pos,
                    vel: CGPoint(x: CGFloat.random(in: -26...26), y: CGFloat.random(in: -24 ... -8)),
                    life: 0.55,
                    size: CGFloat.random(in: 5...9),
                    color: UIColor.white
                ))
            case .grassChip:
                particles.append(PastureParticle(
                    kind: .grassChip,
                    pos: pos,
                    vel: CGPoint(x: CGFloat.random(in: -35...35), y: CGFloat.random(in: -45 ... -18)),
                    life: 0.55,
                    size: CGFloat.random(in: 3.5...5.5),
                    rotation: CGFloat.random(in: 0...6),
                    rotSpeed: CGFloat.random(in: -8...8),
                    color: UIColor(red: 0.32, green: 0.68, blue: 0.18, alpha: 1)
                ))
            case .bubble:
                let tints: [UIColor] = [
                    UIColor(red: 0.72, green: 0.93, blue: 1.0, alpha: 1),
                    UIColor(red: 0.96, green: 0.80, blue: 1.0, alpha: 1),
                    UIColor(red: 0.82, green: 1.0, blue: 0.92, alpha: 1)
                ]
                particles.append(PastureParticle(
                    kind: .bubble,
                    pos: pos,
                    vel: CGPoint(x: CGFloat.random(in: -14...14), y: CGFloat.random(in: -32 ... -16)),
                    life: CGFloat.random(in: 0.9...1.5),
                    size: CGFloat.random(in: 5...10),
                    color: tints.randomElement() ?? .white
                ))
            case .waterSplash:
                particles.append(PastureParticle(
                    kind: .waterSplash,
                    pos: pos,
                    vel: CGPoint(x: CGFloat.random(in: -55...55), y: CGFloat.random(in: -75 ... -28)),
                    life: 0.55,
                    size: CGFloat.random(in: 3...5.5),
                    color: UIColor(red: 0.80, green: 0.95, blue: 1.0, alpha: 1)
                ))
            case .spark:
                let angle = CGFloat.random(in: 0...(CGFloat.pi * 2))
                let spd = CGFloat.random(in: 55...120)
                particles.append(PastureParticle(
                    kind: .spark,
                    pos: pos,
                    vel: CGPoint(x: cos(angle) * spd, y: sin(angle) * spd),
                    life: 0.45,
                    size: CGFloat.random(in: 4...7),
                    color: Bool.random()
                        ? UIColor(red: 1.0, green: 0.86, blue: 0.24, alpha: 1)
                        : UIColor(red: 1.0, green: 0.48, blue: 0.18, alpha: 1)
                ))
            case .star:
                particles.append(PastureParticle(
                    kind: .star,
                    pos: CGPoint(x: pos.x + CGFloat.random(in: -12...12), y: pos.y + CGFloat.random(in: -6...6)),
                    vel: CGPoint(x: CGFloat.random(in: -18...18), y: CGFloat.random(in: -22 ... -8)),
                    life: 0.75,
                    size: CGFloat.random(in: 7...10),
                    rotation: CGFloat.random(in: 0...6),
                    rotSpeed: CGFloat.random(in: -6...6),
                    color: UIColor(red: 1.0, green: 0.90, blue: 0.30, alpha: 1)
                ))
            case .sakuraPetal:
                particles.append(PastureParticle(
                    kind: .sakuraPetal,
                    pos: CGPoint(x: pos.x + CGFloat.random(in: -20...20), y: pos.y + CGFloat.random(in: -14...14)),
                    vel: CGPoint(x: CGFloat.random(in: -22...30), y: CGFloat.random(in: 14...32)),
                    life: CGFloat.random(in: 1.6...2.6),
                    size: CGFloat.random(in: 4.5...7.0),
                    rotation: CGFloat.random(in: 0...6),
                    rotSpeed: CGFloat.random(in: -4...4),
                    color: UIColor(red: 0.98, green: 0.70, blue: 0.82, alpha: 1)
                ))
            case .leaf:
                particles.append(PastureParticle(
                    kind: .leaf,
                    pos: CGPoint(x: pos.x + CGFloat.random(in: -20...20), y: pos.y + CGFloat.random(in: -14...14)),
                    vel: CGPoint(x: CGFloat.random(in: -22...26), y: CGFloat.random(in: 14...30)),
                    life: CGFloat.random(in: 1.4...2.2),
                    size: CGFloat.random(in: 4.5...7.0),
                    rotation: CGFloat.random(in: 0...6),
                    rotSpeed: CGFloat.random(in: -4...4),
                    color: UIColor(red: 0.42, green: 0.76, blue: 0.24, alpha: 1)
                ))
            case .ripple:
                particles.append(PastureParticle(
                    kind: .ripple,
                    pos: pos,
                    vel: .zero,
                    life: 0.95,
                    size: 10,
                    color: UIColor.white
                ))
            case .shockwave:
                particles.append(PastureParticle(
                    kind: .shockwave,
                    pos: pos,
                    vel: .zero,
                    life: 0.42,
                    size: 14,
                    color: UIColor(red: 1.0, green: 0.94, blue: 0.72, alpha: 1)
                ))
            case .dust:
                particles.append(PastureParticle(
                    kind: .dust,
                    pos: CGPoint(x: pos.x + CGFloat.random(in: -6...6), y: pos.y + CGFloat.random(in: -4...4)),
                    vel: CGPoint(x: CGFloat.random(in: -18...18), y: CGFloat.random(in: -12...6)),
                    life: 0.48,
                    size: CGFloat.random(in: 4.5...8.0),
                    color: UIColor(red: 0.92, green: 0.88, blue: 0.76, alpha: 1)
                ))
            case .snowPuff:
                particles.append(PastureParticle(
                    kind: .snowPuff,
                    pos: CGPoint(x: pos.x + CGFloat.random(in: -14...14), y: pos.y + CGFloat.random(in: -10...8)),
                    vel: CGPoint(x: CGFloat.random(in: -24...24), y: CGFloat.random(in: -18...10)),
                    life: CGFloat.random(in: 0.65...1.15),
                    size: CGFloat.random(in: 5.5...10.5),
                    color: UIColor(red: 0.96, green: 0.98, blue: 1.0, alpha: 1)
                ))
            }
        }
    }

    private func updateParticles(dt: CGFloat) {
        for i in particles.indices {
            particles[i].age += dt
            particles[i].pos.x += particles[i].vel.x * dt
            particles[i].pos.y += particles[i].vel.y * dt
            particles[i].rotation += particles[i].rotSpeed * dt

            switch particles[i].kind {
            case .grassChip, .waterSplash:
                particles[i].vel.y += 170 * dt
            case .snowPuff:
                particles[i].vel.y += 95 * dt
                particles[i].pos.x += sin(particles[i].age * 4.0) * 8 * dt
            case .sakuraPetal, .leaf:
                particles[i].pos.x += sin(particles[i].age * 4.5 + particles[i].rotation) * 14 * dt
            case .bubble:
                particles[i].pos.x += sin(particles[i].age * 6.0) * 10 * dt
            case .spark:
                particles[i].vel.x *= pow(0.12, dt)
                particles[i].vel.y *= pow(0.12, dt)
            default:
                break
            }
        }
        particles.removeAll { $0.age >= $0.life }
    }

    // MARK: - 无限延伸微缩黏土牧场地形离屏渲染（全视角无边草场，绝不露边、无天空分层）
    private func renderStaticTerrain(size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        // 无限大草场使用 1.25x 安全分辨率，既清晰顺滑又严控内存占用
        format.scale = min(UIScreen.main.scale, 1.25)
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)

        return renderer.image { ctx in
            let cg = ctx.cgContext
            let w = size.width
            let h = size.height
            let meadow = coreMeadowRect(in: size)
            let mx = meadow.minX
            let my = meadow.minY
            let mw = meadow.width
            let mh = meadow.height

            // 1. 无边温暖阳光基底草坪渐变（铺满整个 2.6× 无限草场）
            let bgColors = [
                UIColor(red: 0.53, green: 0.73, blue: 0.28, alpha: 1).cgColor,
                UIColor(red: 0.47, green: 0.68, blue: 0.24, alpha: 1).cgColor,
                UIColor(red: 0.44, green: 0.65, blue: 0.22, alpha: 1).cgColor
            ] as CFArray
            if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: bgColors, locations: [0, 0.52, 1]) {
                cg.drawLinearGradient(grad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: w, y: h), options: [])
            }

            // 2. 四周延展的大面积自然明暗草场田块（无论旋转或大俯角都望不到边际）
            let outerPatches: [(rect: CGRect, color: UIColor)] = [
                (CGRect(x: mx - mw * 0.85, y: my - mh * 0.55, width: mw * 1.15, height: mh * 0.95), UIColor(red: 0.56, green: 0.75, blue: 0.29, alpha: 0.62)),
                (CGRect(x: mx + mw * 0.55, y: my - mh * 0.70, width: mw * 1.25, height: mh * 0.98), UIColor(red: 0.43, green: 0.64, blue: 0.21, alpha: 0.55)),
                (CGRect(x: mx - mw * 0.90, y: my + mh * 0.55, width: mw * 1.10, height: mh * 0.95), UIColor(red: 0.44, green: 0.65, blue: 0.22, alpha: 0.58)),
                (CGRect(x: mx + mw * 0.45, y: my + mh * 0.75, width: mw * 1.30, height: mh * 0.95), UIColor(red: 0.55, green: 0.74, blue: 0.28, alpha: 0.62)),
                (CGRect(x: mx - mw * 0.20, y: my - mh * 0.92, width: mw * 1.20, height: mh * 0.85), UIColor(red: 0.57, green: 0.76, blue: 0.30, alpha: 0.56))
            ]
            for op in outerPatches {
                let p = UIBezierPath(roundedRect: op.rect, cornerRadius: 90)
                op.color.setFill()
                p.fill()
            }

            // 3. 核心牧场分块明暗草坪田块
            let patch1 = UIBezierPath()
            patch1.move(to: CGPoint(x: mx + mw * 0.20, y: my - mh * 0.25))
            patch1.addLine(to: CGPoint(x: mx + mw * 0.60, y: my - mh * 0.25))
            patch1.addQuadCurve(to: CGPoint(x: mx + mw * 0.62, y: my + mh * 0.45), controlPoint: CGPoint(x: mx + mw * 0.68, y: my + mh * 0.24))
            patch1.addQuadCurve(to: CGPoint(x: mx + mw * 0.18, y: my + mh * 0.40), controlPoint: CGPoint(x: mx + mw * 0.42, y: my + mh * 0.47))
            patch1.close()
            UIColor(red: 0.58, green: 0.77, blue: 0.30, alpha: 0.75).setFill()
            patch1.fill()

            let patch2 = UIBezierPath()
            patch2.move(to: CGPoint(x: mx + mw * 0.64, y: my + mh * 0.38))
            patch2.addLine(to: CGPoint(x: mx + mw * 1.45, y: my + mh * 0.30))
            patch2.addLine(to: CGPoint(x: mx + mw * 1.45, y: my + mh * 0.72))
            patch2.addQuadCurve(to: CGPoint(x: mx + mw * 0.64, y: my + mh * 0.66), controlPoint: CGPoint(x: mx + mw * 0.85, y: my + mh * 0.64))
            patch2.close()
            UIColor(red: 0.56, green: 0.75, blue: 0.28, alpha: 0.72).setFill()
            patch2.fill()

            // 4. 右下角温暖金黄麦田（顺着边缘自然延伸）
            let wheatPath = UIBezierPath()
            wheatPath.move(to: CGPoint(x: mx + mw * 0.62, y: my + mh * 0.66))
            wheatPath.addQuadCurve(to: CGPoint(x: mx + mw * 0.90, y: my + mh * 0.72), controlPoint: CGPoint(x: mx + mw * 0.76, y: my + mh * 0.67))
            wheatPath.addLine(to: CGPoint(x: mx + mw * 1.40, y: my + mh * 0.92))
            wheatPath.addLine(to: CGPoint(x: mx + mw * 1.35, y: my + mh * 1.35))
            wheatPath.addLine(to: CGPoint(x: mx + mw * 0.54, y: my + mh * 1.28))
            wheatPath.close()
            cg.saveGState()
            wheatPath.addClip()
            let wheatColors = [
                UIColor(red: 0.84, green: 0.72, blue: 0.33, alpha: 1).cgColor,
                UIColor(red: 0.77, green: 0.63, blue: 0.26, alpha: 1).cgColor
            ] as CFArray
            if let wGrad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: wheatColors, locations: [0, 1]) {
                cg.drawLinearGradient(wGrad, start: CGPoint(x: mx + mw * 0.6, y: my + mh * 0.66), end: CGPoint(x: mx + mw * 1.3, y: my + mh * 1.3), options: [])
            }
            cg.setStrokeColor(UIColor(red: 0.93, green: 0.84, blue: 0.48, alpha: 0.35).cgColor)
            cg.setLineWidth(1.2)
            for idx in 0..<120 {
                let fx = mx + mw * (0.55 + CGFloat((idx * 37) % 80) / 100.0)
                let fy = my + mh * (0.67 + CGFloat((idx * 53) % 60) / 100.0)
                cg.move(to: CGPoint(x: fx, y: fy))
                cg.addLine(to: CGPoint(x: fx + 4, y: fy - 3))
            }
            cg.strokePath()
            cg.restoreGState()

            // 5. 深绿色树篱田埂划分线（核心牧场 + 外围延展田埂）
            drawHedgeLine(in: cg, from: CGPoint(x: mx + mw * 0.22, y: my + mh * 0.26), control: CGPoint(x: mx + mw * 0.44, y: my + mh * 0.22), to: CGPoint(x: mx + mw * 0.63, y: my + mh * 0.30))
            drawHedgeLine(in: cg, from: CGPoint(x: mx + mw * 0.20, y: my + mh * 0.44), control: CGPoint(x: mx + mw * 0.42, y: my + mh * 0.41), to: CGPoint(x: mx + mw * 0.63, y: my + mh * 0.48))
            drawHedgeLine(in: cg, from: CGPoint(x: mx + mw * 0.39, y: my + mh * 0.42), control: CGPoint(x: mx + mw * 0.37, y: my + mh * 0.60), to: CGPoint(x: mx + mw * 0.34, y: my + mh * 0.78))
            drawHedgeLine(in: cg, from: CGPoint(x: mx + mw * 0.14, y: my + mh * 0.70), control: CGPoint(x: mx + mw * 0.34, y: my + mh * 0.75), to: CGPoint(x: mx + mw * 0.56, y: my + mh * 0.86))
            drawHedgeLine(in: cg, from: CGPoint(x: mx + mw * 0.66, y: my + mh * 0.36), control: CGPoint(x: mx + mw * 0.96, y: my + mh * 0.34), to: CGPoint(x: mx + mw * 1.40, y: my + mh * 0.42))
            drawHedgeLine(in: cg, from: CGPoint(x: mx + mw * 0.66, y: my + mh * 0.56), control: CGPoint(x: mx + mw * 0.96, y: my + mh * 0.55), to: CGPoint(x: mx + mw * 1.40, y: my + mh * 0.50))
            drawHedgeLine(in: cg, from: CGPoint(x: mx + mw * 0.74, y: my - mh * 0.20), control: CGPoint(x: mx + mw * 0.78, y: my + mh * 0.16), to: CGPoint(x: mx + mw * 0.82, y: my + mh * 0.54))
            drawHedgeLine(in: cg, from: CGPoint(x: mx - mw * 0.55, y: my + mh * 0.32), control: CGPoint(x: mx - mw * 0.18, y: my + mh * 0.28), to: CGPoint(x: mx + mw * 0.12, y: my + mh * 0.36))
            drawHedgeLine(in: cg, from: CGPoint(x: mx + mw * 0.24, y: my - mh * 0.12), control: CGPoint(x: mx + mw * 0.48, y: my - mh * 0.18), to: CGPoint(x: mx + mw * 0.66, y: my - mh * 0.08))

            // 6. 覆盖整个无限草场的细腻草坪斑点与零星野花
            for idx in 0..<720 {
                let fx = CGFloat((idx * 197 + 31) % 2000) / 2000.0 * w
                let fy = CGFloat((idx * 353 + 73) % 2000) / 2000.0 * h
                if isInStream(CGPoint(x: fx, y: fy), in: size, margin: 12) { continue }
                if abs(fx - roadCenterX(at: fy, in: size)) < roadHalfWidth(in: size) + 8 { continue }
                if idx % 7 == 0 {
                    let flowerColor = (idx % 14 == 0)
                        ? UIColor(red: 1.0, green: 0.97, blue: 0.74, alpha: 0.82)
                        : UIColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.75)
                    cg.setFillColor(flowerColor.cgColor)
                    cg.fillEllipse(in: CGRect(x: fx, y: fy, width: 2.8, height: 2.8))
                } else {
                    let shade = (idx % 2 == 0)
                        ? UIColor(red: 0.36, green: 0.56, blue: 0.16, alpha: 0.20)
                        : UIColor(red: 0.68, green: 0.84, blue: 0.38, alpha: 0.22)
                    cg.setFillColor(shade.cgColor)
                    cg.fillEllipse(in: CGRect(x: fx, y: fy, width: 5.0, height: 3.4))
                }
            }

            // 7. 贯穿整个无限草场南北的蜿蜒天蓝色小溪
            let streamPath = buildStreamCenterPath(in: size)
            cg.saveGState()
            cg.setLineCap(.round)
            cg.setLineJoin(.round)

            cg.addPath(streamPath.cgPath)
            cg.setStrokeColor(UIColor(red: 0.30, green: 0.48, blue: 0.16, alpha: 0.55).cgColor)
            cg.setLineWidth(streamHalfWidth(in: size) * 2.45)
            cg.strokePath()

            cg.addPath(streamPath.cgPath)
            cg.setStrokeColor(UIColor(red: 0.76, green: 0.74, blue: 0.58, alpha: 0.65).cgColor)
            cg.setLineWidth(streamHalfWidth(in: size) * 2.15)
            cg.strokePath()

            cg.addPath(streamPath.cgPath)
            cg.setStrokeColor(UIColor(red: 0.20, green: 0.46, blue: 0.88, alpha: 1.0).cgColor)
            cg.setLineWidth(streamHalfWidth(in: size) * 1.92)
            cg.strokePath()

            cg.addPath(streamPath.cgPath)
            cg.setStrokeColor(UIColor(red: 0.36, green: 0.66, blue: 0.98, alpha: 0.92).cgColor)
            cg.setLineWidth(streamHalfWidth(in: size) * 1.18)
            cg.strokePath()
            cg.restoreGState()

            // 8. 贯穿南北的偏右奶油米黄乡间小路
            let roadPath = buildRoadCenterPath(in: size)
            cg.saveGState()
            cg.setLineCap(.round)
            cg.setLineJoin(.round)

            cg.addPath(roadPath.cgPath)
            cg.setStrokeColor(UIColor(red: 0.40, green: 0.52, blue: 0.20, alpha: 0.40).cgColor)
            cg.setLineWidth(roadHalfWidth(in: size) * 2.30)
            cg.strokePath()

            cg.addPath(roadPath.cgPath)
            cg.setStrokeColor(UIColor(red: 0.90, green: 0.82, blue: 0.62, alpha: 1.0).cgColor)
            cg.setLineWidth(roadHalfWidth(in: size) * 1.95)
            cg.strokePath()

            cg.addPath(roadPath.cgPath)
            cg.setStrokeColor(UIColor(red: 0.96, green: 0.90, blue: 0.74, alpha: 0.85).cgColor)
            cg.setLineWidth(roadHalfWidth(in: size) * 1.15)
            cg.strokePath()
            cg.restoreGState()
        }
    }

    private func drawHedgeLine(in cg: CGContext, from p0: CGPoint, control: CGPoint, to p1: CGPoint) {
        let path = UIBezierPath()
        path.move(to: p0)
        path.addQuadCurve(to: p1, controlPoint: control)
        cg.saveGState()
        cg.setLineCap(.round)
        // 树篱阴影
        cg.addPath(path.cgPath)
        cg.setStrokeColor(UIColor(red: 0.20, green: 0.36, blue: 0.11, alpha: 0.34).cgColor)
        cg.setLineWidth(9.5)
        cg.strokePath()
        // 树篱主体
        cg.addPath(path.cgPath)
        cg.setStrokeColor(UIColor(red: 0.26, green: 0.46, blue: 0.15, alpha: 0.72).cgColor)
        cg.setLineWidth(5.0)
        cg.strokePath()
        cg.restoreGState()
    }

    private func buildStreamCenterPath(in size: CGSize) -> UIBezierPath {
        let path = UIBezierPath()
        let steps = 72
        for i in 0...steps {
            let y = -16 + (size.height + 32) * (CGFloat(i) / CGFloat(steps))
            let x = streamCenterX(at: y, in: size)
            if i == 0 {
                path.move(to: CGPoint(x: x, y: y))
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }
        return path
    }

    private func buildRoadCenterPath(in size: CGSize) -> UIBezierPath {
        let path = UIBezierPath()
        let steps = 60
        for i in 0...steps {
            let y = -16 + (size.height + 32) * (CGFloat(i) / CGFloat(steps))
            let x = roadCenterX(at: y, in: size)
            if i == 0 {
                path.move(to: CGPoint(x: x, y: y))
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }
        return path
    }

    // MARK: - 实时动态层绘制（60Hz，叠加在 3D 透视地形之上，按景深排序绘制直立立体物体）
    private func drawForegroundScene(in cg: CGContext, rect: CGRect) {
        cg.saveGState()
        // 愤怒冲撞时的微小屏幕震动
        if screenShakeAmount > 0.1 {
            let sx = CGFloat.random(in: -screenShakeAmount...screenShakeAmount)
            let sy = CGFloat.random(in: -screenShakeAmount...screenShakeAmount)
            cg.translateBy(x: sx, y: sy)
        }

        // 0. 冬季草场渐进积雪底层（随下雪慢慢铺满草坪，保持小溪清澈流动）
        if groundSnowDepth > 0.01 {
            drawGroundSnowLayer(in: cg)
        }

        // 1. 流动的小溪动态水波高光（投影到 3D 地面）
        drawFlowingStreamHighlights(in: cg)

        // 1.5 树冠抖落后滞留在地面上的立体小雪堆（保留一段时间再缓慢融化）
        if !fallenSnowPiles.isEmpty {
            drawFallenSnowPiles(in: cg)
        }

        // 2. 玩家种出的可食用嫩草丛（2.5D 透视直立）
        drawGrassTufts(in: cg)

        // 3. 地面层粒子（水波涟漪、冲击波、脚下尘土）
        drawParticles(in: cg, foreground: false)

        // 4. 统一按 2.5D 投影后的屏幕 Y（远到近景深）排序绘制小羊、小黑球、雪人与树木！
        enum DepthActor {
            case sheep(SheepAgent, CGPoint, CGFloat)
            case dog(BlackBallDogAgent, CGPoint, CGFloat)
            case tree(PastureTree, CGPoint, CGFloat)
            case snowman(PastureSnowman, CGPoint, CGFloat)

            var sortY: CGFloat {
                switch self {
                case .sheep(_, let p, _): return p.y
                case .dog(_, let p, _): return p.y
                case .snowman(_, let p, _): return p.y + 2
                case .tree(_, let p, _): return p.y + 4
                }
            }
        }

        let size = activeWorldSize()
        var actors: [DepthActor] = []
        actors.reserveCapacity(sheepList.count + trees.count + snowmen.count + 1)

        for sheep in sheepList {
            let proj = projectToScreen(sheep.pos)
            actors.append(.sheep(sheep, proj.point, proj.scale))
        }
        if let dog = blackBallDog {
            let proj = projectToScreen(dog.pos)
            actors.append(.dog(dog, proj.point, proj.scale))
        }
        for tree in trees {
            let worldCenter = treeWorldCenter(for: tree, in: size)
            let proj = projectToScreen(worldCenter)
            actors.append(.tree(tree, proj.point, proj.scale))
        }
        for sm in snowmen {
            let proj = projectToScreen(sm.pos)
            actors.append(.snowman(sm, proj.point, proj.scale))
        }

        actors.sort { $0.sortY < $1.sortY }
        let isRaining = (weatherKind == .rain || weatherKind == .thunderstorm)
        for actor in actors {
            switch actor {
            case .sheep(let sheep, let pt, let scale):
                drawSheep(sheep, at: pt, perspectiveScale: scale, in: cg)
            case .dog(let dog, _, _):
                BlackBallRenderer.draw(
                    dog,
                    elapsedTime: elapsedTime,
                    showRainShield: isRaining,
                    project: { self.projectToScreen($0) },
                    in: cg
                )
            case .tree(let tree, let pt, let scale):
                drawSingleTree(tree, at: pt, perspectiveScale: scale, in: cg)
            case .snowman(let sm, let pt, let scale):
                drawSnowman(sm, at: pt, perspectiveScale: scale, in: cg)
            }
        }

        // 4.5 正在从树冠抖落至地面的立体雪块
        if !fallingSnowClumps.isEmpty {
            drawFallingSnowClumps(in: cg)
        }

        // 5. 长按空地种树进度环
        drawLongPressPlantIndicator(in: cg)

        // 6. 天空慢悠悠飘过的蓬松白云与地面投影
        drawClouds(in: cg)

        // 7. 前景情绪与特效粒子（Zzz、爱心、怒气、喷气、泡泡、水花、火花、星星、樱花瓣）
        drawParticles(in: cg, foreground: true)

        // 8. 实时天气氛围层（夜色/星光/雾气/雨丝/雷电/飞雪）
        drawWeatherAtmosphere(in: cg)

        // 9. 双指调节俯角时的轻量化角度提示胶囊（松手后自动淡出）
        drawAngleHUD(in: cg)

        cg.restoreGState()
    }

    private func drawFlowingStreamHighlights(in cg: CGContext) {
        let size = activeWorldSize()
        cg.saveGState()
        cg.setLineCap(.round)
        let h = size.height
        let flowSpeed: CGFloat = 34.0
        let phase = (elapsedTime * flowSpeed).truncatingRemainder(dividingBy: 56.0)

        for i in -1..<Int(h / 56.0) + 2 {
            let yStart = CGFloat(i) * 56.0 + phase
            let yEnd = yStart + 24.0
            let p1 = projectToScreen(CGPoint(x: streamCenterX(at: yStart, in: size) - 3, y: yStart))
            let p2 = projectToScreen(CGPoint(x: streamCenterX(at: yEnd, in: size) - 3, y: yEnd))
            cg.setStrokeColor(UIColor.white.withAlphaComponent(0.38).cgColor)
            cg.setLineWidth(2.0 * p1.scale)
            cg.move(to: p1.point)
            cg.addLine(to: p2.point)
            cg.strokePath()

            let y2Start = yStart + 26.0
            let y2End = y2Start + 15.0
            let b1 = projectToScreen(CGPoint(x: streamCenterX(at: y2Start, in: size) + 5, y: y2Start))
            let b2 = projectToScreen(CGPoint(x: streamCenterX(at: y2End, in: size) + 5, y: y2End))
            cg.setStrokeColor(UIColor.white.withAlphaComponent(0.26).cgColor)
            cg.setLineWidth(1.5 * b1.scale)
            cg.move(to: b1.point)
            cg.addLine(to: b2.point)
            cg.strokePath()
        }
        cg.restoreGState()
    }

    private func drawGrassTufts(in cg: CGContext) {
        for tuft in grassTufts {
            let proj = projectToScreen(tuft.pos)
            let scale = tuft.growProgress * (0.45 + 0.55 * tuft.amount) * proj.scale
            let sway = sin(elapsedTime * 2.8 + tuft.seed) * 2.2
            cg.saveGState()
            cg.translateBy(x: proj.point.x, y: proj.point.y)
            cg.scaleBy(x: scale, y: scale)

            // 底部草影
            cg.setFillColor(UIColor(red: 0.22, green: 0.38, blue: 0.10, alpha: 0.28).cgColor)
            cg.fillEllipse(in: CGRect(x: -10, y: -3, width: 20, height: 8))

            // 三片 Q 弹嫩草叶
            let blades: [(dx: CGFloat, tipX: CGFloat, tipY: CGFloat, color: UIColor)] = [
                (-4, -9 + sway, -13, UIColor(red: 0.26, green: 0.64, blue: 0.16, alpha: 1)),
                (0, 1 + sway, -17, UIColor(red: 0.38, green: 0.78, blue: 0.22, alpha: 1)),
                (4, 9 + sway, -12, UIColor(red: 0.30, green: 0.70, blue: 0.18, alpha: 1))
            ]
            cg.setLineCap(.round)
            cg.setLineWidth(3.0)
            for b in blades {
                cg.setStrokeColor(b.color.cgColor)
                cg.move(to: CGPoint(x: b.dx, y: 0))
                cg.addQuadCurve(to: CGPoint(x: b.tipX, y: b.tipY), control: CGPoint(x: b.dx, y: b.tipY * 0.5))
                cg.strokePath()
            }
            cg.restoreGState()
        }
    }

    /// 精绘微缩黏土风白绵羊（多团蓬松羊毛 + 黑脸动态表情 + 小短腿 + 泥点/脸红，随 2.5D 俯角直立缩放）
    private func drawSheep(_ sheep: SheepAgent, at screenPos: CGPoint, perspectiveScale: CGFloat, in cg: CGContext) {
        let s = sheep.baseScale * perspectiveScale
        let visualAngle = sheep.facingAngle + yawRadians
        let cosVal = cos(visualAngle)
        if cosVal < -0.22 {
            sheep.facingLeft = true
        } else if cosVal > 0.22 {
            sheep.facingLeft = false
        }
        let dirSign: CGFloat = sheep.facingLeft ? -1.0 : 1.0
        let isSleeping = (sheep.state == .sleeping)
        let isBathing = (sheep.state == .bathing)

        // 1. 地面柔和椭圆投影（跳起或被拎起时缩小变淡）
        let heightFactor = max(0.45, 1.0 - sheep.jumpHeight / 65.0)
        cg.saveGState()
        cg.setFillColor(UIColor.black.withAlphaComponent(0.22 * heightFactor).cgColor)
        let shadowW = 34.0 * s * heightFactor
        let shadowH = 15.0 * s * heightFactor * max(0.55, cos(pitchRadians))
        cg.fillEllipse(in: CGRect(
            x: screenPos.x - shadowW / 2,
            y: screenPos.y + 6 * s - shadowH / 2,
            width: shadowW,
            height: shadowH
        ))
        cg.restoreGState()

        cg.saveGState()
        let breathScale = isSleeping ? (1.0 + sin(sheep.breathPhase) * 0.045) : (1.0 + sin(sheep.breathPhase) * 0.015)
        let verticalOffset = (sheep.jumpHeight + (isBathing ? -3.0 : 0.0)) * perspectiveScale
        // 下雪天仅在原地站立吃草时轻微打哆嗦，行走时保持丝滑
        let isWalking = (sheep.state == .wandering || sheep.state == .goingToBath || sheep.state == .angryCharge || sheep.state == .fightCharge)
        let shiverX: CGFloat = (weatherKind == .snow && !isSleeping && !isWalking) ? sin(elapsedTime * 18.0 + CGFloat(sheep.id) * 1.7) * 0.6 * perspectiveScale : 0
        cg.translateBy(x: screenPos.x + shiverX, y: screenPos.y - verticalOffset)
        cg.scaleBy(x: s * sheep.squashX * breathScale, y: s * sheep.squashY / breathScale)

        // 2. 四只小黑短腿（洗澡泡水里时只露出上半身，睡觉时收在肚子下面）
        if !isSleeping && !isBathing {
            let legSwing = sin(sheep.walkPhase) * 4.0
            let legPositions: [(x: CGFloat, swing: CGFloat)] = [
                (-9, legSwing),
                (-4, -legSwing),
                (5, -legSwing),
                (10, legSwing)
            ]
            cg.setStrokeColor(UIColor(red: 0.18, green: 0.15, blue: 0.15, alpha: 1).cgColor)
            cg.setLineWidth(3.4)
            cg.setLineCap(.round)
            for leg in legPositions {
                cg.move(to: CGPoint(x: leg.x, y: 4))
                cg.addLine(to: CGPoint(x: leg.x + leg.swing * 0.5, y: 12.5))
                cg.strokePath()
            }
        }

        // 3. 小绒球尾巴
        let tailWag = (sheep.state == .happy) ? sin(elapsedTime * 22.0) * 2.5 : 0
        cg.setFillColor(UIColor(red: 0.94, green: 0.92, blue: 0.89, alpha: 1).cgColor)
        cg.fillEllipse(in: CGRect(x: -dirSign * 16 - 4.5, y: -2 + tailWag, width: 9, height: 8))

        // 4. 蓬松多团奶白羊毛身体（暗部底影 + 亮白顶光，营造柔和黏土立体感）
        let puffs: [(x: CGFloat, y: CGFloat, r: CGFloat)] = [
            (-10, -1, 10.5),
            (10, -1, 10.5),
            (-6, -8, 10.5),
            (6, -8, 10.5),
            (0, -10, 11.0),
            (-5, 3, 9.5),
            (5, 3, 9.5),
            (0, -1, 12.0)
        ]

        // 暗面暖灰底团
        let shadowWool = UIColor(red: 0.86, green: 0.83, blue: 0.79, alpha: 1)
        cg.setFillColor(shadowWool.cgColor)
        for p in puffs {
            cg.fillEllipse(in: CGRect(x: p.x - p.r, y: p.y - p.r + 1.8, width: p.r * 2, height: p.r * 2))
        }

        // 亮面奶白主绒团（发怒时透出淡淡暖红）
        let mainWool: UIColor
        if sheep.angerFlush > 0.05 {
            mainWool = UIColor(
                red: 1.0,
                green: 0.98 - sheep.angerFlush * 0.14,
                blue: 0.96 - sheep.angerFlush * 0.18,
                alpha: 1
            )
        } else {
            mainWool = sheep.woolTint
        }
        cg.setFillColor(mainWool.cgColor)
        for p in puffs {
            cg.fillEllipse(in: CGRect(x: p.x - p.r * 0.95, y: p.y - p.r * 0.95, width: p.r * 1.9, height: p.r * 1.9))
        }

        // 顶部柔和阳光高光绒团
        cg.setFillColor(UIColor.white.withAlphaComponent(0.55).cgColor)
        cg.fillEllipse(in: CGRect(x: -7, y: -16, width: 14, height: 9))

        // 清洁度低时在背上画几颗可爱的小泥点（去小溪洗完澡就会变雪白！）
        if sheep.cleanliness < 0.45 {
            let dirtAlpha = (0.45 - sheep.cleanliness) / 0.45 * 0.65
            cg.setFillColor(UIColor(red: 0.54, green: 0.41, blue: 0.26, alpha: dirtAlpha).cgColor)
            cg.fillEllipse(in: CGRect(x: -5, y: -8, width: 5, height: 3.5))
            cg.fillEllipse(in: CGRect(x: 3, y: -4, width: 4, height: 3))
            cg.fillEllipse(in: CGRect(x: -2, y: 1, width: 3.5, height: 2.5))
        }

        // 5. 圆润黑脸、小黑耳与动态表情
        let headX = dirSign * (isSleeping ? 11.5 : 14.5)
        let headY: CGFloat = (sheep.state == .grazing ? 3.5 : (isSleeping ? 2.5 : -2.5)) + sheep.headBob

        cg.saveGState()
        cg.translateBy(x: headX, y: headY)

        // 两侧耷拉小黑耳（暴怒或受惊时竖起来！）
        let earAngle: CGFloat = (sheep.angerFlush > 0.3 || sheep.state == .startled) ? -0.55 : 0.45
        let faceColor = UIColor(red: 0.17, green: 0.15, blue: 0.16, alpha: 1)
        cg.setFillColor(faceColor.cgColor)

        cg.saveGState()
        cg.translateBy(x: -dirSign * 4, y: -4)
        cg.rotate(by: -dirSign * earAngle)
        cg.fillEllipse(in: CGRect(x: -5, y: -2.2, width: 8.5, height: 4.4))
        cg.restoreGState()

        cg.saveGState()
        cg.translateBy(x: dirSign * 2, y: -5)
        cg.rotate(by: dirSign * earAngle)
        cg.fillEllipse(in: CGRect(x: -3.5, y: -2.2, width: 8.5, height: 4.4))
        cg.restoreGState()

        // 黑脸主体
        cg.setFillColor(faceColor.cgColor)
        cg.fillEllipse(in: CGRect(x: -7.5, y: -6.5, width: 15, height: 13.5))

        // 头顶一小撮蓬松刘海白毛
        cg.setFillColor(mainWool.cgColor)
        cg.fillEllipse(in: CGRect(x: -5.5, y: -9.0, width: 9.5, height: 6.2))

        // 动态眼睛与表情
        drawSheepFaceExpression(sheep, dirSign: dirSign, in: cg)

        cg.restoreGState()

        // 如果正在小溪洗澡，底部叠加一圈半透明水波环包裹下半身
        if isBathing {
            cg.setStrokeColor(UIColor.white.withAlphaComponent(0.65).cgColor)
            cg.setLineWidth(1.6)
            let waveR = 17.0 + sin(elapsedTime * 6.0 + CGFloat(sheep.id)) * 1.6
            cg.strokeEllipse(in: CGRect(x: -waveR, y: 2, width: waveR * 2, height: 9))
        }

        cg.restoreGState()
    }

    private func drawSheepFaceExpression(_ sheep: SheepAgent, dirSign: CGFloat, in cg: CGContext) {
        let eyeOffsetX = dirSign * 1.5
        let leftEye = CGPoint(x: eyeOffsetX - 3.0, y: -1.0)
        let rightEye = CGPoint(x: eyeOffsetX + 3.0, y: -1.0)

        switch sheep.state {
        case .sleeping:
            // 温柔闭眼小弧线
            cg.setStrokeColor(UIColor.white.withAlphaComponent(0.85).cgColor)
            cg.setLineWidth(1.3)
            cg.setLineCap(.round)
            for eye in [leftEye, rightEye] {
                cg.move(to: CGPoint(x: eye.x - 1.8, y: eye.y))
                cg.addQuadCurve(to: CGPoint(x: eye.x + 1.8, y: eye.y), control: CGPoint(x: eye.x, y: eye.y + 2.0))
                cg.strokePath()
            }

        case .happy:
            // 眯眯笑眼 + 粉红小腮红
            cg.setStrokeColor(UIColor.white.cgColor)
            cg.setLineWidth(1.4)
            cg.setLineCap(.round)
            for eye in [leftEye, rightEye] {
                cg.move(to: CGPoint(x: eye.x - 1.8, y: eye.y + 0.8))
                cg.addQuadCurve(to: CGPoint(x: eye.x + 1.8, y: eye.y + 0.8), control: CGPoint(x: eye.x, y: eye.y - 1.8))
                cg.strokePath()
            }
            cg.setFillColor(UIColor(red: 1.0, green: 0.52, blue: 0.65, alpha: 0.72).cgColor)
            cg.fillEllipse(in: CGRect(x: leftEye.x - 2.6, y: leftEye.y + 2.2, width: 3.4, height: 2.0))
            cg.fillEllipse(in: CGRect(x: rightEye.x - 0.8, y: rightEye.y + 2.2, width: 3.4, height: 2.0))

        case .angryWindup, .angryCharge, .fightPrepare, .fightCharge:
            // 暴怒发红圆眼 + 倒八字白怒眉！
            for eye in [leftEye, rightEye] {
                cg.setFillColor(UIColor(red: 1.0, green: 0.34, blue: 0.28, alpha: 1).cgColor)
                cg.fillEllipse(in: CGRect(x: eye.x - 1.9, y: eye.y - 1.6, width: 3.8, height: 3.2))
                cg.setFillColor(UIColor.white.cgColor)
                cg.fillEllipse(in: CGRect(x: eye.x - 0.7, y: eye.y - 0.7, width: 1.4, height: 1.4))
            }
            cg.setStrokeColor(UIColor.white.cgColor)
            cg.setLineWidth(1.5)
            cg.setLineCap(.round)
            cg.move(to: CGPoint(x: leftEye.x - 2.2, y: leftEye.y - 3.2))
            cg.addLine(to: CGPoint(x: leftEye.x + 1.8, y: leftEye.y - 1.5))
            cg.move(to: CGPoint(x: rightEye.x + 2.2, y: rightEye.y - 3.2))
            cg.addLine(to: CGPoint(x: rightEye.x - 1.8, y: rightEye.y - 1.5))
            cg.strokePath()

        case .dizzy:
            // 晕乎乎白圈眼
            cg.setStrokeColor(UIColor.white.cgColor)
            cg.setLineWidth(1.2)
            for eye in [leftEye, rightEye] {
                cg.strokeEllipse(in: CGRect(x: eye.x - 1.8, y: eye.y - 1.8, width: 3.6, height: 3.6))
            }

        case .startled, .grabbed:
            // 惊吓瞪大白眼珠
            for eye in [leftEye, rightEye] {
                cg.setFillColor(UIColor.white.cgColor)
                cg.fillEllipse(in: CGRect(x: eye.x - 2.2, y: eye.y - 2.2, width: 4.4, height: 4.4))
                cg.setFillColor(UIColor.black.cgColor)
                cg.fillEllipse(in: CGRect(x: eye.x - 0.8, y: eye.y - 0.8, width: 1.6, height: 1.6))
            }

        default:
            // 正常圆溜溜小眼睛（支持眨眼）
            if sheep.isBlinking {
                cg.setStrokeColor(UIColor.white.cgColor)
                cg.setLineWidth(1.2)
                for eye in [leftEye, rightEye] {
                    cg.move(to: CGPoint(x: eye.x - 1.6, y: eye.y))
                    cg.addLine(to: CGPoint(x: eye.x + 1.6, y: eye.y))
                    cg.strokePath()
                }
            } else {
                for eye in [leftEye, rightEye] {
                    cg.setFillColor(UIColor.white.cgColor)
                    cg.fillEllipse(in: CGRect(x: eye.x - 1.7, y: eye.y - 1.7, width: 3.4, height: 3.4))
                    cg.setFillColor(UIColor.black.cgColor)
                    cg.fillEllipse(in: CGRect(x: eye.x - 0.8 + dirSign * 0.3, y: eye.y - 0.8, width: 1.6, height: 1.6))
                }
            }
        }
    }

    /// 绘制草场渐进积雪层（随下雪时长由淡霜铺成厚实冬日雪野）
    private func drawGroundSnowLayer(in cg: CGContext) {
        let size = activeWorldSize()
        let meadow = coreMeadowRect(in: size)
        let pitchFlatten = max(0.45, cos(pitchRadians))

        cg.saveGState()
        // 整片草场轻柔白霜覆盖
        cg.setFillColor(UIColor(red: 0.94, green: 0.97, blue: 1.0, alpha: 0.44 * groundSnowDepth).cgColor)
        cg.fill(bounds)

        // 自然分散的厚雪斑块，按阈值渐次浮现长大
        for patch in snowPatches {
            let progress = max(0.0, min(1.0, (groundSnowDepth - patch.threshold) / 0.28))
            if progress <= 0.01 { continue }

            let worldPt = CGPoint(
                x: meadow.minX + meadow.width * patch.normalizedPos.x,
                y: meadow.minY + meadow.height * patch.normalizedPos.y
            )
            let proj = projectToScreen(worldPt)
            let ps = proj.scale
            let grow = 0.45 + 0.55 * progress
            let rx = patch.rx * grow * ps
            let ry = patch.ry * grow * ps * pitchFlatten

            cg.saveGState()
            cg.translateBy(x: proj.point.x, y: proj.point.y)
            cg.rotate(by: patch.rotation)
            // 外圈冰蓝柔边
            cg.setFillColor(UIColor(red: 0.86, green: 0.93, blue: 1.0, alpha: 0.34 * progress).cgColor)
            cg.fillEllipse(in: CGRect(x: -rx * 1.12, y: -ry * 1.12, width: rx * 2.24, height: ry * 2.24))
            // 内圈蓬松白雪
            cg.setFillColor(UIColor(red: 0.97, green: 0.99, blue: 1.0, alpha: 0.62 * progress).cgColor)
            cg.fillEllipse(in: CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2))
            cg.restoreGState()
        }
        cg.restoreGState()
    }

    /// 绘制从树冠抖落并滞留在地面上的立体黏土小雪堆（过一段时间后再缓慢融化消失）
    private func drawFallenSnowPiles(in cg: CGContext) {
        let pitchFlatten = max(0.48, cos(pitchRadians))
        cg.saveGState()
        for pile in fallenSnowPiles {
            let meltScale: CGFloat
            if pile.age <= pile.holdDuration {
                meltScale = 1.0
            } else {
                let t = min(1.0, (pile.age - pile.holdDuration) / max(0.1, pile.meltDuration))
                meltScale = max(0.0, 1.0 - t)
            }
            if meltScale <= 0.02 { continue }

            let proj = projectToScreen(pile.pos)
            let ps = proj.scale
            let r = pile.radius * ps * (0.35 + 0.65 * meltScale)
            let alpha = min(1.0, meltScale * 1.35)

            cg.saveGState()
            cg.setAlpha(alpha)
            // 底部微冷阴影
            cg.setFillColor(UIColor(red: 0.42, green: 0.56, blue: 0.68, alpha: 0.24).cgColor)
            cg.fillEllipse(in: CGRect(
                x: proj.point.x - r * 1.25,
                y: proj.point.y - r * 0.45 * pitchFlatten,
                width: r * 2.5,
                height: r * 1.25 * pitchFlatten
            ))
            // 三团黏土风小雪丘
            cg.setFillColor(UIColor(red: 0.91, green: 0.96, blue: 1.0, alpha: 0.96).cgColor)
            cg.fillEllipse(in: CGRect(x: proj.point.x - r * 1.15, y: proj.point.y - r * 0.70, width: r * 1.30, height: r * 0.92))
            cg.fillEllipse(in: CGRect(x: proj.point.x - r * 0.15, y: proj.point.y - r * 0.62, width: r * 1.28, height: r * 0.86))
            cg.setFillColor(UIColor(red: 0.99, green: 0.995, blue: 1.0, alpha: 0.98).cgColor)
            cg.fillEllipse(in: CGRect(x: proj.point.x - r * 0.68, y: proj.point.y - r * 0.96, width: r * 1.36, height: r * 1.02))
            cg.restoreGState()
        }
        cg.restoreGState()
    }

    /// 绘制正在从树冠抖落、飞向地面的立体雪块及对应地面投影
    private func drawFallingSnowClumps(in cg: CGContext) {
        let pitchFlatten = max(0.45, cos(pitchRadians))
        cg.saveGState()
        for clump in fallingSnowClumps {
            let proj = projectToScreen(clump.pos)
            let ps = proj.scale
            let r = clump.radius * ps
            let heightFactor = max(0.35, 1.0 - clump.altitude / 75.0)

            // 地面投影
            cg.setFillColor(UIColor(red: 0.25, green: 0.36, blue: 0.45, alpha: 0.20 * heightFactor).cgColor)
            cg.fillEllipse(in: CGRect(
                x: proj.point.x - r * 0.9 * heightFactor,
                y: proj.point.y - r * 0.45 * pitchFlatten * heightFactor,
                width: r * 1.8 * heightFactor,
                height: r * 0.9 * pitchFlatten * heightFactor
            ))

            // 空中雪块
            let airY = proj.point.y - clump.altitude * ps
            cg.setFillColor(UIColor(red: 0.89, green: 0.95, blue: 1.0, alpha: 0.92).cgColor)
            cg.fillEllipse(in: CGRect(x: proj.point.x - r, y: airY - r * 0.82, width: r * 2.0, height: r * 1.64))
            cg.setFillColor(UIColor.white.withAlphaComponent(0.98).cgColor)
            cg.fillEllipse(in: CGRect(x: proj.point.x - r * 0.82, y: airY - r * 0.95, width: r * 1.55, height: r * 1.32))
        }
        cg.restoreGState()
    }

    /// 绘制随长时间积雪自动出现的立体黏土风小雪人（围巾 + 胡萝卜鼻子 + 树枝手臂 + 礼帽/毛线帽）
    private func drawSnowman(_ sm: PastureSnowman, at center: CGPoint, perspectiveScale: CGFloat, in cg: CGContext) {
        let lifeScale = max(0.01, sm.buildProgress * (1.0 - sm.meltProgress))
        let s = sm.scale * perspectiveScale * lifeScale
        let dirSign: CGFloat = sm.facingRight ? 1.0 : -1.0
        let pitchFlatten = max(0.50, cos(pitchRadians))

        cg.saveGState()
        cg.setAlpha(max(0.0, min(1.0, lifeScale * 1.2)))

        // 地面柔和冷灰阴影
        cg.setFillColor(UIColor(red: 0.25, green: 0.36, blue: 0.48, alpha: 0.26).cgColor)
        cg.fillEllipse(in: CGRect(
            x: center.x - 18 * s,
            y: center.y - 4 * s,
            width: 36 * s,
            height: 16 * s * pitchFlatten
        ))

        cg.translateBy(x: center.x, y: center.y + 4 * s)
        cg.rotate(by: sm.swayAngle * 0.14)
        cg.translateBy(x: 0, y: -4 * s)

        // 树枝小手臂
        cg.setStrokeColor(UIColor(red: 0.42, green: 0.28, blue: 0.17, alpha: 1).cgColor)
        cg.setLineWidth(max(1.2, 2.2 * s))
        cg.setLineCap(.round)
        cg.move(to: CGPoint(x: -11 * s, y: -12 * s))
        cg.addLine(to: CGPoint(x: -23 * s, y: -20 * s))
        cg.move(to: CGPoint(x: -18 * s, y: -17 * s))
        cg.addLine(to: CGPoint(x: -21 * s, y: -23 * s))
        cg.move(to: CGPoint(x: 11 * s, y: -12 * s))
        cg.addLine(to: CGPoint(x: 23 * s, y: -19 * s))
        cg.move(to: CGPoint(x: 18 * s, y: -16 * s))
        cg.addLine(to: CGPoint(x: 22 * s, y: -22 * s))
        cg.strokePath()

        // 下层大雪球（带柔和冷蓝底部阴影）
        cg.setFillColor(UIColor(red: 0.85, green: 0.91, blue: 0.97, alpha: 1).cgColor)
        cg.fillEllipse(in: CGRect(x: -15 * s, y: -19 * s, width: 30 * s, height: 26 * s))
        cg.setFillColor(UIColor(red: 0.98, green: 0.99, blue: 1.0, alpha: 1).cgColor)
        cg.fillEllipse(in: CGRect(x: -14 * s, y: -20 * s, width: 28 * s, height: 24 * s))

        // 两颗煤球纽扣
        cg.setFillColor(UIColor(red: 0.18, green: 0.18, blue: 0.22, alpha: 1).cgColor)
        cg.fillEllipse(in: CGRect(x: -2.0 * s, y: -12 * s, width: 4.0 * s, height: 4.0 * s))
        cg.fillEllipse(in: CGRect(x: -2.0 * s, y: -5.5 * s, width: 4.0 * s, height: 4.0 * s))

        // 彩色小围巾与垂下的围巾尾
        cg.setFillColor(sm.scarfColor.cgColor)
        let scarfRect = CGRect(x: -11 * s, y: -23 * s, width: 22 * s, height: 6.2 * s)
        let scarfPath = UIBezierPath(roundedRect: scarfRect, cornerRadius: 3.1 * s)
        cg.addPath(scarfPath.cgPath)
        cg.fillPath()
        let tailRect = CGRect(x: dirSign * 4 * s - 2.6 * s, y: -19 * s, width: 5.2 * s, height: 11 * s)
        let tailPath = UIBezierPath(roundedRect: tailRect, cornerRadius: 2.2 * s)
        cg.addPath(tailPath.cgPath)
        cg.fillPath()

        // 上层圆脑袋
        cg.setFillColor(UIColor(red: 0.86, green: 0.92, blue: 0.98, alpha: 1).cgColor)
        cg.fillEllipse(in: CGRect(x: -11 * s, y: -38 * s, width: 22 * s, height: 20 * s))
        cg.setFillColor(UIColor(red: 0.99, green: 0.995, blue: 1.0, alpha: 1).cgColor)
        cg.fillEllipse(in: CGRect(x: -10.2 * s, y: -39 * s, width: 20.4 * s, height: 18.5 * s))

        // 煤球眼睛与微笑
        let eyeCenterX = dirSign * 1.6 * s
        cg.setFillColor(UIColor(red: 0.14, green: 0.14, blue: 0.18, alpha: 1).cgColor)
        cg.fillEllipse(in: CGRect(x: eyeCenterX - 4.6 * s, y: -31.5 * s, width: 2.8 * s, height: 2.8 * s))
        cg.fillEllipse(in: CGRect(x: eyeCenterX + 1.8 * s, y: -31.5 * s, width: 2.8 * s, height: 2.8 * s))

        // 胡萝卜小鼻子
        cg.setFillColor(UIColor(red: 0.98, green: 0.50, blue: 0.14, alpha: 1).cgColor)
        cg.beginPath()
        cg.move(to: CGPoint(x: eyeCenterX, y: -28.6 * s))
        cg.addLine(to: CGPoint(x: eyeCenterX + dirSign * 7.8 * s, y: -26.8 * s))
        cg.addLine(to: CGPoint(x: eyeCenterX, y: -25.4 * s))
        cg.closePath()
        cg.fillPath()

        // 帽子：经典礼帽 / 暖萌毛线球帽
        if sm.hasTopHat {
            cg.setFillColor(UIColor(red: 0.18, green: 0.18, blue: 0.22, alpha: 1).cgColor)
            cg.fill(CGRect(x: -11.5 * s, y: -40.5 * s, width: 23 * s, height: 3.4 * s))
            cg.fill(CGRect(x: -7.5 * s, y: -50.5 * s, width: 15 * s, height: 11 * s))
            cg.setFillColor(sm.scarfColor.cgColor)
            cg.fill(CGRect(x: -7.5 * s, y: -43.0 * s, width: 15 * s, height: 2.6 * s))
        } else {
            cg.setFillColor(sm.scarfColor.cgColor)
            let hat = UIBezierPath(
                arcCenter: CGPoint(x: 0, y: -36.5 * s),
                radius: 9.8 * s,
                startAngle: CGFloat.pi,
                endAngle: 0,
                clockwise: true
            )
            hat.close()
            cg.addPath(hat.cgPath)
            cg.fillPath()
            cg.setFillColor(UIColor.white.cgColor)
            let brim = UIBezierPath(roundedRect: CGRect(x: -10.5 * s, y: -39.2 * s, width: 21 * s, height: 4.0 * s), cornerRadius: 2.0 * s)
            cg.addPath(brim.cgPath)
            cg.fillPath()
            cg.fillEllipse(in: CGRect(x: -3.2 * s, y: -49.2 * s, width: 6.4 * s, height: 6.4 * s))
        }

        cg.restoreGState()
    }

    /// 绘制单棵立体黏土风绿树 / 粉红樱花树（随俯角增高展现更立体的树干与冠层）
    private func drawSingleTree(_ tree: PastureTree, at center: CGPoint, perspectiveScale: CGFloat, in cg: CGContext) {
        let r = tree.radius * max(0.08, tree.growProgress) * perspectiveScale
        let tiltLift = sin(pitchRadians)

        // 地面暖暗投影
        cg.setFillColor(UIColor(red: 0.14, green: 0.26, blue: 0.08, alpha: 0.30).cgColor)
        cg.fillEllipse(in: CGRect(
            x: center.x - r * 0.9,
            y: center.y + r * 0.20,
            width: r * 2.0,
            height: r * 1.15 * max(0.48, cos(pitchRadians))
        ))

        cg.saveGState()
        cg.translateBy(x: center.x, y: center.y + r * 0.3)
        cg.rotate(by: tree.swayAngle * 0.15)
        cg.translateBy(x: 0, y: -r * (0.30 + 0.36 * tiltLift))

        // 小树干（倾斜视角下自然露出更长的立体树干）
        let trunkH = r * (0.52 + 0.56 * tiltLift)
        cg.setFillColor(UIColor(red: 0.44, green: 0.30, blue: 0.19, alpha: 1).cgColor)
        cg.fill(CGRect(x: -r * 0.18, y: r * 0.08, width: r * 0.36, height: trunkH))

        let darkColor = tree.isSakura
            ? UIColor(red: 0.72, green: 0.36, blue: 0.54, alpha: 1)
            : UIColor(red: 0.25, green: 0.50, blue: 0.14, alpha: 1)
        let midColor = tree.isSakura
            ? UIColor(red: 0.87, green: 0.51, blue: 0.68, alpha: 1)
            : UIColor(red: 0.38, green: 0.67, blue: 0.21, alpha: 1)
        let lightColor = tree.isSakura
            ? UIColor(red: 0.96, green: 0.68, blue: 0.80, alpha: 1)
            : UIColor(red: 0.53, green: 0.80, blue: 0.30, alpha: 1)

        // 多团蓬松黏土球形树冠
        let clusters: [(dx: CGFloat, dy: CGFloat, cr: CGFloat, color: UIColor)] = [
            (-r * 0.42, r * 0.06, r * 0.58, darkColor),
            (r * 0.42, r * 0.08, r * 0.56, darkColor),
            (0, r * 0.14, r * 0.62, darkColor),
            (-r * 0.34, -r * 0.16, r * 0.56, midColor),
            (r * 0.32, -r * 0.12, r * 0.54, midColor),
            (0, -r * 0.32, r * 0.60, midColor),
            (-r * 0.16, -r * 0.40, r * 0.40, lightColor),
            (r * 0.18, -r * 0.24, r * 0.32, lightColor)
        ]
        for c in clusters {
            cg.setFillColor(c.color.cgColor)
            cg.fillEllipse(in: CGRect(x: c.dx - c.cr, y: c.dy - c.cr, width: c.cr * 2, height: c.cr * 2))
        }

        // 动态树冠积雪（按 tree.snowCoverage 缩放，抖落后明显变薄，持续下雪慢慢重新积攒）
        if tree.snowCoverage > 0.04 {
            let cov = tree.snowCoverage
            let capScale = 0.55 + 0.45 * cov
            let capAlpha = min(0.92, 0.25 + cov * 0.68)
            cg.setFillColor(UIColor(red: 0.88, green: 0.94, blue: 1.0, alpha: capAlpha * 0.72).cgColor)
            cg.fillEllipse(in: CGRect(
                x: -r * 0.48 * capScale,
                y: -r * 0.69,
                width: r * 0.92 * capScale,
                height: r * 0.50 * capScale
            ))
            cg.setFillColor(UIColor.white.withAlphaComponent(capAlpha).cgColor)
            cg.fillEllipse(in: CGRect(
                x: -r * 0.46 * capScale,
                y: -r * 0.68,
                width: r * 0.86 * capScale,
                height: r * 0.46 * capScale
            ))
            if cov > 0.30 {
                cg.fillEllipse(in: CGRect(
                    x: -r * 0.04 * capScale,
                    y: -r * 0.54,
                    width: r * 0.56 * capScale,
                    height: r * 0.34 * capScale
                ))
            }
        }

        cg.restoreGState()

        // 点击 1~4 下时在树顶显示小巧删除进度胶囊（点满 5 下删除）
        if tree.tapCount > 0 && tree.tapCount < 5 {
            let badgeText = "\(tree.tapCount)/5" as NSString
            let badgeRect = CGRect(x: center.x - 16, y: center.y - r * (1.1 + 0.4 * tiltLift) - 20, width: 32, height: 16)
            let pill = UIBezierPath(roundedRect: badgeRect, cornerRadius: 8)
            cg.setFillColor(UIColor.black.withAlphaComponent(0.55).cgColor)
            cg.addPath(pill.cgPath)
            cg.fillPath()
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .bold),
                .foregroundColor: UIColor.white
            ]
            let textSize = badgeText.size(withAttributes: attrs)
            badgeText.draw(
                at: CGPoint(x: badgeRect.midX - textSize.width * 0.5, y: badgeRect.midY - textSize.height * 0.5),
                withAttributes: attrs
            )
        }
    }

    private func drawLongPressPlantIndicator(in cg: CGContext) {
        guard let worldPt = pendingTreePlantWorldPoint, !didPlantTreeDuringHold else { return }
        let held = CACurrentMediaTime() - longPressStartTime
        guard held > 0.08 else { return }
        let progress = CGFloat(min(1.0, (held - 0.08) / max(0.05, treePlantHoldDuration - 0.08)))
        let screenPt = projectToScreen(worldPt).point
        let radius: CGFloat = 20.0
        cg.saveGState()
        cg.setStrokeColor(UIColor.white.withAlphaComponent(0.30).cgColor)
        cg.setLineWidth(3.0)
        cg.strokeEllipse(in: CGRect(x: screenPt.x - radius, y: screenPt.y - radius, width: radius * 2, height: radius * 2))

        let arc = UIBezierPath(
            arcCenter: screenPt,
            radius: radius,
            startAngle: -CGFloat.pi / 2,
            endAngle: -CGFloat.pi / 2 + CGFloat.pi * 2 * progress,
            clockwise: true
        )
        cg.setStrokeColor(UIColor(red: 0.45, green: 0.92, blue: 0.36, alpha: 0.95).cgColor)
        cg.setLineWidth(3.4)
        cg.setLineCap(.round)
        cg.addPath(arc.cgPath)
        cg.strokePath()
        cg.restoreGState()
    }

    /// 绘制慢悠悠飘过的 3D 奶油白云及地面投影（按天气自动调整云色，云层悬浮在高空）
    private func drawClouds(in cg: CGContext) {
        let size = activeWorldSize()
        let isStorm = (weatherKind == .rain || weatherKind == .thunderstorm)
        let isNight = (weatherKind == .clearNight)
        let cloudShadow = isStorm
            ? UIColor(red: 0.52, green: 0.56, blue: 0.64, alpha: 0.85)
            : (isNight ? UIColor(red: 0.25, green: 0.30, blue: 0.44, alpha: 0.62) : UIColor(red: 0.85, green: 0.84, blue: 0.92, alpha: 0.85))
        let cloudMain = isStorm
            ? UIColor(red: 0.72, green: 0.76, blue: 0.83, alpha: 0.92)
            : (isNight ? UIColor(red: 0.42, green: 0.48, blue: 0.65, alpha: 0.68) : UIColor(red: 1.0, green: 0.99, blue: 0.98, alpha: 0.92))

        let meadow = coreMeadowRect(in: size)
        let visibleCount = (weatherKind == .clearDay || weatherKind == .clearNight || weatherKind == .unknown) ? min(2, clouds.count) : clouds.count
        for idx in 0..<visibleCount {
            let cloud = clouds[idx]
            let proj = projectToScreen(CGPoint(x: meadow.minX + cloud.x, y: meadow.minY + meadow.height * cloud.yRatio))
            let s = cloud.scale * proj.scale
            let skyLift = sin(pitchRadians) * 55 * proj.scale

            // 地面移动软云影
            cg.saveGState()
            cg.translateBy(x: proj.point.x + 14 * s, y: proj.point.y + 44 * s * max(0.5, cos(pitchRadians)))
            cg.scaleBy(x: s, y: s * 0.65 * max(0.5, cos(pitchRadians)))
            cg.setFillColor(UIColor(red: 0.16, green: 0.28, blue: 0.10, alpha: 0.12).cgColor)
            cg.fillEllipse(in: CGRect(x: -36, y: -14, width: 72, height: 28))
            cg.restoreGState()

            // 蓬松白云主体
            cg.saveGState()
            cg.translateBy(x: proj.point.x, y: proj.point.y - skyLift)
            cg.scaleBy(x: s, y: s)

            let puffs: [(x: CGFloat, y: CGFloat, r: CGFloat)] = [
                (-22, 4, 16),
                (22, 5, 15),
                (-8, -4, 19),
                (10, -2, 18),
                (0, 6, 17)
            ]
            cg.setFillColor(cloudShadow.cgColor)
            for p in puffs {
                cg.fillEllipse(in: CGRect(x: p.x - p.r, y: p.y - p.r + 3, width: p.r * 2, height: p.r * 2))
            }
            cg.setFillColor(cloudMain.cgColor)
            for p in puffs {
                cg.fillEllipse(in: CGRect(x: p.x - p.r * 0.94, y: p.y - p.r * 0.94, width: p.r * 1.88, height: p.r * 1.88))
            }
            cg.restoreGState()
        }
    }

    private func drawAngleHUD(in cg: CGContext) {
        guard angleHudAlpha > 0.02 else { return }
        let pitchInt = Int(cameraPitchDeg.rounded())
        let yawInt = Int(cameraYawDeg.rounded())
        let yawStr = yawInt == 0 ? "0°" : (yawInt > 0 ? "+\(yawInt)°" : "\(yawInt)°")
        let label = "俯角 \(pitchInt)° · 旋转 \(yawStr)" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: UIColor.white.withAlphaComponent(angleHudAlpha)
        ]
        let textSize = label.size(withAttributes: attrs)
        let pillW = textSize.width + 24
        let pillH: CGFloat = 26
        let pillRect = CGRect(x: bounds.midX - pillW * 0.5, y: max(62, safeAreaInsets.top + 14), width: pillW, height: pillH)
        let pill = UIBezierPath(roundedRect: pillRect, cornerRadius: pillH * 0.5)
        cg.saveGState()
        cg.setFillColor(UIColor.black.withAlphaComponent(0.45 * angleHudAlpha).cgColor)
        cg.addPath(pill.cgPath)
        cg.fillPath()
        label.draw(
            at: CGPoint(x: pillRect.midX - textSize.width * 0.5, y: pillRect.midY - textSize.height * 0.5),
            withAttributes: attrs
        )
        cg.restoreGState()
    }

    /// 实时同步今日天气的屏幕氛围渲染（夜空星点、多云、薄雾、雨丝、雷电、飘雪）
    private func drawWeatherAtmosphere(in cg: CGContext) {
        let w = bounds.width
        let h = bounds.height

        switch weatherKind {
        case .clearDay, .unknown:
            // 顶部极轻柔暖阳微光
            let sunGlow = [
                UIColor(red: 1.0, green: 0.96, blue: 0.76, alpha: 0.14).cgColor,
                UIColor.clear.cgColor
            ] as CFArray
            if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: sunGlow, locations: [0, 1]) {
                cg.drawRadialGradient(
                    grad,
                    startCenter: CGPoint(x: w * 0.85, y: 40),
                    startRadius: 10,
                    endCenter: CGPoint(x: w * 0.85, y: 40),
                    endRadius: w * 0.65,
                    options: []
                )
            }

        case .clearNight:
            // 宁静月夜滤镜 + 顶部闪烁星点
            cg.setFillColor(UIColor(red: 0.04, green: 0.08, blue: 0.22, alpha: 0.44).cgColor)
            cg.fill(bounds)
            for idx in 0..<26 {
                let sx = CGFloat((idx * 137 + 29) % 1000) / 1000.0 * w
                let sy = CGFloat((idx * 89 + 17) % 420) / 1000.0 * h
                let twinkle = 0.35 + 0.65 * abs(sin(elapsedTime * 1.8 + CGFloat(idx)))
                let r: CGFloat = idx % 4 == 0 ? 1.8 : 1.1
                cg.setFillColor(UIColor.white.withAlphaComponent(twinkle * 0.85).cgColor)
                cg.fillEllipse(in: CGRect(x: sx - r, y: sy - r, width: r * 2, height: r * 2))
            }

        case .cloudy:
            cg.setFillColor(UIColor(red: 0.16, green: 0.22, blue: 0.30, alpha: 0.16).cgColor)
            cg.fill(bounds)

        case .fog:
            cg.setFillColor(UIColor(red: 0.86, green: 0.90, blue: 0.92, alpha: 0.24).cgColor)
            cg.fill(bounds)
            for idx in 0..<4 {
                let fy = h * (0.18 + CGFloat(idx) * 0.22)
                let shift = sin(elapsedTime * 0.4 + CGFloat(idx) * 1.4) * 45
                cg.setFillColor(UIColor.white.withAlphaComponent(0.16).cgColor)
                cg.fillEllipse(in: CGRect(x: -60 + shift, y: fy - 42, width: w + 120, height: 84))
            }

        case .rain:
            cg.setFillColor(UIColor(red: 0.08, green: 0.15, blue: 0.26, alpha: 0.24).cgColor)
            cg.fill(bounds)
            cg.saveGState()
            cg.setStrokeColor(UIColor(red: 0.78, green: 0.90, blue: 1.0, alpha: 0.56).cgColor)
            cg.setLineWidth(1.3)
            cg.setLineCap(.round)
            for d in weatherDrops {
                cg.move(to: CGPoint(x: d.x, y: d.y))
                cg.addLine(to: CGPoint(x: d.x + d.drift * 0.035, y: d.y + d.length))
            }
            cg.strokePath()
            cg.restoreGState()

        case .thunderstorm:
            cg.setFillColor(UIColor(red: 0.06, green: 0.10, blue: 0.20, alpha: 0.38).cgColor)
            cg.fill(bounds)
            cg.saveGState()
            cg.setStrokeColor(UIColor(red: 0.82, green: 0.92, blue: 1.0, alpha: 0.66).cgColor)
            cg.setLineWidth(1.5)
            cg.setLineCap(.round)
            for d in weatherDrops {
                cg.move(to: CGPoint(x: d.x, y: d.y))
                cg.addLine(to: CGPoint(x: d.x + d.drift * 0.04, y: d.y + d.length))
            }
            cg.strokePath()
            cg.restoreGState()
            if lightningAlpha > 0.02 {
                cg.setFillColor(UIColor.white.withAlphaComponent(lightningAlpha).cgColor)
                cg.fill(bounds)
            }

        case .snow:
            cg.setFillColor(UIColor(red: 0.84, green: 0.92, blue: 0.98, alpha: 0.16).cgColor)
            cg.fill(bounds)
            for d in weatherDrops {
                let r = d.length * 0.5
                cg.setFillColor(UIColor.white.withAlphaComponent(0.84).cgColor)
                cg.fillEllipse(in: CGRect(x: d.x - r, y: d.y - r, width: r * 2, height: r * 2))
            }
        }
    }

    private func drawParticles(in cg: CGContext, foreground: Bool) {
        let pitchFlatten = max(0.45, cos(pitchRadians))
        for p in particles {
            let isGround = (p.kind == .ripple || p.kind == .shockwave || p.kind == .dust)
            if isGround == foreground { continue }

            let proj = projectToScreen(p.pos)
            let pos = proj.point
            let ps = proj.scale
            let sz = p.size * ps

            let progress = min(1.0, p.age / max(p.life, 0.01))
            let alpha = max(0.0, 1.0 - pow(progress, 1.6))

            cg.saveGState()
            cg.setAlpha(alpha)

            switch p.kind {
            case .zzz:
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: sz, weight: .bold),
                    .foregroundColor: p.color.withAlphaComponent(alpha)
                ]
                ("z" as NSString).draw(at: pos, withAttributes: attrs)

            case .angerMark:
                let s = sz * (0.8 + 0.35 * sin(progress * CGFloat.pi))
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: s, weight: .heavy),
                    .foregroundColor: p.color.withAlphaComponent(alpha)
                ]
                ("💢" as NSString).draw(at: CGPoint(x: pos.x - s * 0.5, y: pos.y - s * 0.5), withAttributes: attrs)

            case .heart:
                let s = sz * (0.7 + 0.35 * (1.0 - progress))
                cg.translateBy(x: pos.x, y: pos.y)
                cg.setFillColor(p.color.cgColor)
                let path = UIBezierPath()
                path.move(to: CGPoint(x: 0, y: s * 0.35))
                path.addCurve(to: CGPoint(x: -s * 0.55, y: -s * 0.15), controlPoint1: CGPoint(x: -s * 0.5, y: s * 0.15), controlPoint2: CGPoint(x: -s * 0.65, y: -s * 0.05))
                path.addArc(withCenter: CGPoint(x: -s * 0.27, y: -s * 0.22), radius: s * 0.28, startAngle: CGFloat.pi, endAngle: 0, clockwise: true)
                path.addArc(withCenter: CGPoint(x: s * 0.27, y: -s * 0.22), radius: s * 0.28, startAngle: CGFloat.pi, endAngle: 0, clockwise: true)
                path.addCurve(to: CGPoint(x: 0, y: s * 0.35), controlPoint1: CGPoint(x: s * 0.65, y: -s * 0.05), controlPoint2: CGPoint(x: s * 0.5, y: s * 0.15))
                cg.addPath(path.cgPath)
                cg.fillPath()

            case .bubble:
                let r = sz * 0.5 * (0.7 + 0.4 * progress)
                cg.setFillColor(p.color.withAlphaComponent(0.32).cgColor)
                cg.fillEllipse(in: CGRect(x: pos.x - r, y: pos.y - r, width: r * 2, height: r * 2))
                cg.setStrokeColor(UIColor.white.withAlphaComponent(0.85).cgColor)
                cg.setLineWidth(1.1)
                cg.strokeEllipse(in: CGRect(x: pos.x - r, y: pos.y - r, width: r * 2, height: r * 2))
                cg.setFillColor(UIColor.white.withAlphaComponent(0.9).cgColor)
                cg.fillEllipse(in: CGRect(x: pos.x - r * 0.45, y: pos.y - r * 0.5, width: r * 0.42, height: r * 0.35))

            case .steam, .dust:
                let r = sz * (0.6 + 0.7 * progress) * 0.5
                cg.setFillColor(p.color.withAlphaComponent(0.72).cgColor)
                cg.fillEllipse(in: CGRect(x: pos.x - r, y: pos.y - r, width: r * 2, height: r * 2))

            case .snowPuff:
                let r = sz * (0.65 + 0.45 * progress) * 0.5
                cg.setFillColor(p.color.withAlphaComponent(0.88).cgColor)
                cg.fillEllipse(in: CGRect(x: pos.x - r, y: pos.y - r, width: r * 2, height: r * 2))

            case .waterSplash:
                let r = sz * 0.5
                cg.setFillColor(p.color.cgColor)
                cg.fillEllipse(in: CGRect(x: pos.x - r, y: pos.y - r, width: r * 2, height: r * 2))

            case .grassChip, .sakuraPetal, .leaf:
                cg.translateBy(x: pos.x, y: pos.y)
                cg.rotate(by: p.rotation)
                cg.setFillColor(p.color.cgColor)
                cg.fillEllipse(in: CGRect(x: -sz * 0.5, y: -sz * 0.32, width: sz, height: sz * 0.64))

            case .spark:
                cg.translateBy(x: pos.x, y: pos.y)
                cg.setFillColor(p.color.cgColor)
                let r = sz * (1.0 - progress * 0.5) * 0.5
                cg.fillEllipse(in: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))

            case .star:
                cg.translateBy(x: pos.x, y: pos.y)
                cg.rotate(by: p.rotation)
                cg.setFillColor(p.color.cgColor)
                let r = sz * 0.5
                let starPath = UIBezierPath()
                for idx in 0..<8 {
                    let angle = CGFloat(idx) * CGFloat.pi / 4.0
                    let rad = (idx % 2 == 0) ? r : r * 0.38
                    let pt = CGPoint(x: cos(angle) * rad, y: sin(angle) * rad)
                    if idx == 0 { starPath.move(to: pt) } else { starPath.addLine(to: pt) }
                }
                starPath.close()
                cg.addPath(starPath.cgPath)
                cg.fillPath()

            case .ripple:
                let r = (p.size + progress * 22.0) * ps
                cg.setStrokeColor(p.color.withAlphaComponent(0.65 * alpha).cgColor)
                cg.setLineWidth(1.5 * ps)
                cg.strokeEllipse(in: CGRect(x: pos.x - r, y: pos.y - r * 0.65 * pitchFlatten, width: r * 2, height: r * 1.3 * pitchFlatten))

            case .shockwave:
                let r = (p.size + progress * 34.0) * ps
                cg.setStrokeColor(p.color.withAlphaComponent(0.85 * alpha).cgColor)
                cg.setLineWidth(2.6 * (1.0 - progress * 0.6) * ps)
                cg.strokeEllipse(in: CGRect(x: pos.x - r, y: pos.y - r * pitchFlatten, width: r * 2, height: r * 2 * pitchFlatten))
            }

            cg.restoreGState()
        }
    }
}
