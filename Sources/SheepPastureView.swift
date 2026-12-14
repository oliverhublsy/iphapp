import Foundation
import QuartzCore
import SwiftUI
import UIKit

// MARK: - SwiftUI 桥接视图：全屏可交互自主意识小羊牧场背景
struct SheepPastureBackgroundView: UIViewRepresentable {
    func makeUIView(context: Context) -> SheepPastureStageView {
        SheepPastureStageView()
    }

    func updateUIView(_ uiView: SheepPastureStageView, context: Context) {}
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
    let normalizedPos: CGPoint
    let radius: CGFloat
    let isSakura: Bool
    var swayAngle: CGFloat = 0
    var swayVel: CGFloat = 0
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

// MARK: - 60Hz CADisplayLink 驱动的俯视微缩黏土风牧场舞台
final class SheepPastureStageView: UIView {
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0
    private var elapsedTime: CGFloat = 0

    // 静态手绘地形离屏缓存（避免每帧重绘复杂草地与花朵，丝滑省电）
    private var terrainCache: UIImage?
    private var cachedSize: CGSize = .zero

    // 场景实体
    private var sheepList: [SheepAgent] = []
    private var grassTufts: [GrassTuft] = []
    private var trees: [PastureTree] = []
    private var clouds: [PastureCloud] = []
    private var particles: [PastureParticle] = []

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

    // 触感反馈器
    private let lightImpact = UIImpactFeedbackGenerator(style: .light)
    private let mediumImpact = UIImpactFeedbackGenerator(style: .medium)
    private let heavyImpact = UIImpactFeedbackGenerator(style: .heavy)
    private let selectionFeedback = UISelectionFeedbackGenerator()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(red: 0.45, green: 0.67, blue: 0.24, alpha: 1)
        isMultipleTouchEnabled = false
        setupTreesAndClouds()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            startLoop()
        } else {
            stopLoop()
        }
    }

    deinit {
        stopLoop()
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
        if bounds.size != cachedSize {
            let previousSize = cachedSize
            cachedSize = bounds.size
            terrainCache = renderStaticTerrain(size: bounds.size)
            if sheepList.isEmpty {
                spawnInitialSheep(in: bounds.size)
                spawnInitialGrass(in: bounds.size)
            } else if previousSize.width > 0 && previousSize.height > 0 {
                // 屏幕尺寸变化时按比例平滑映射小羊坐标
                let sx = bounds.width / previousSize.width
                let sy = bounds.height / previousSize.height
                for sheep in sheepList {
                    sheep.pos = CGPoint(x: sheep.pos.x * sx, y: sheep.pos.y * sy)
                }
            }
        }
    }

    // MARK: - 地形几何定义（精准呼应参考视频：左侧蜿蜒天蓝小溪 + 偏右奶油土路 + 右下金黄麦田 + 蓬松树群 + 粉红樱花树）
    private func streamCenterX(at y: CGFloat, in size: CGSize) -> CGFloat {
        let t = y / max(size.height, 1)
        let base = size.width * 0.19
        let wave1 = sin(t * CGFloat.pi * 2.15 + 0.4) * size.width * 0.055
        let wave2 = cos(t * CGFloat.pi * 1.1) * size.width * 0.02
        return base + wave1 + wave2
    }

    private func streamHalfWidth(in size: CGSize) -> CGFloat {
        max(18, size.width * 0.055)
    }

    private func isInStream(_ pt: CGPoint, in size: CGSize, margin: CGFloat = 0) -> Bool {
        let cx = streamCenterX(at: pt.y, in: size)
        return abs(pt.x - cx) <= (streamHalfWidth(in: size) + margin)
    }

    private func roadCenterX(at y: CGFloat, in size: CGSize) -> CGFloat {
        let t = y / max(size.height, 1)
        let base = size.width * 0.65
        let curve = sin(t * CGFloat.pi * 1.25 - 0.5) * size.width * 0.055 + (t - 0.5) * size.width * 0.05
        return base + curve
    }

    private func roadHalfWidth(in size: CGSize) -> CGFloat {
        max(11, size.width * 0.032)
    }

    private func playableBounds(in size: CGSize) -> CGRect {
        let topInset = max(108, safeAreaInsets.top + 86)
        let bottomInset = max(92, safeAreaInsets.bottom + 76)
        return CGRect(
            x: 24,
            y: topInset,
            width: max(60, size.width - 48),
            height: max(120, size.height - topInset - bottomInset)
        )
    }

    private func setupTreesAndClouds() {
        trees = [
            PastureTree(normalizedPos: CGPoint(x: 0.10, y: 0.18), radius: 24, isSakura: false),
            PastureTree(normalizedPos: CGPoint(x: 0.31, y: 0.15), radius: 18, isSakura: false),
            PastureTree(normalizedPos: CGPoint(x: 0.57, y: 0.16), radius: 17, isSakura: false),
            PastureTree(normalizedPos: CGPoint(x: 0.90, y: 0.19), radius: 24, isSakura: false),
            PastureTree(normalizedPos: CGPoint(x: 0.09, y: 0.67), radius: 24, isSakura: true),   // 左下角标志性粉红樱花树
            PastureTree(normalizedPos: CGPoint(x: 0.25, y: 0.81), radius: 20, isSakura: false),
            PastureTree(normalizedPos: CGPoint(x: 0.93, y: 0.77), radius: 25, isSakura: false)
        ]

        clouds = [
            PastureCloud(x: 240, yRatio: 0.14, scale: 1.05, speed: 7.5),
            PastureCloud(x: 50, yRatio: 0.34, scale: 0.78, speed: 5.2)
        ]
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

        sheepList = []
        for idx in 0..<normalizedSpots.count {
            let p = normalizedSpots[idx]
            let pos = CGPoint(x: size.width * p.x, y: size.height * p.y)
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
        grassTufts = [
            GrassTuft(pos: CGPoint(x: size.width * 0.42, y: size.height * 0.52), amount: 1.0, growProgress: 1.0),
            GrassTuft(pos: CGPoint(x: size.width * 0.77, y: size.height * 0.39), amount: 1.0, growProgress: 1.0)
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

        updateClouds(dt: dt)
        updateTrees(dt: dt)
        updateGrass(dt: dt)
        updateSheepAI(dt: dt)
        updateParticles(dt: dt)

        if screenShakeAmount > 0.05 {
            screenShakeAmount *= pow(0.06, dt)
        } else {
            screenShakeAmount = 0
        }

        setNeedsDisplay()
    }

    private func updateClouds(dt: CGFloat) {
        guard bounds.width > 0 else { return }
        for i in clouds.indices {
            clouds[i].x += clouds[i].speed * dt
            if clouds[i].x > bounds.width + 90 {
                clouds[i].x = -90
            }
        }
    }

    private func updateTrees(dt: CGFloat) {
        for i in trees.indices {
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
        let area = playableBounds(in: bounds.size)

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
                    sheep.targetPos = randomLandPoint(in: bounds.size)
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
                let target = sheep.targetPos ?? randomStreamBathPoint(near: sheep.pos, in: bounds.size)
                sheep.targetPos = target
                let arrived = moveSheep(sheep, toward: target, speed: 46.0, dt: dt)
                if arrived || isInStream(sheep.pos, in: bounds.size, margin: -4) {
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
                    sheep.targetPos = randomLandPoint(in: bounds.size)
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
                    // 猛撞到目标点！爆出冲击波 + 强震反馈 + 小羊弹回晕乎乎冒星星
                    heavyImpact.impactOccurred()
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
                        lightImpact.impactOccurred()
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

    private func chooseNextAutonomousState(for sheep: SheepAgent) {
        sheep.stateTimer = 0
        sheep.fightPartnerID = nil

        // 1. 特别脏 -> 去左侧小溪洗澡
        let bathThreshold: CGFloat = sheep.personality == .neat ? 0.52 : 0.30
        if sheep.cleanliness < bathThreshold {
            sheep.state = .goingToBath
            sheep.targetPos = randomStreamBathPoint(near: sheep.pos, in: bounds.size)
            sheep.stateDuration = 12.0
            return
        }

        // 2. 特别困 -> 原地或树荫边睡觉打呼噜
        let sleepThreshold: CGFloat = sheep.personality == .sleepy ? 0.48 : 0.28
        if sheep.energy < sleepThreshold && !isInStream(sheep.pos, in: bounds.size, margin: 6) {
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
        if sheep.hunger > hungerThreshold && !isInStream(sheep.pos, in: bounds.size, margin: 6) {
            sheep.state = .grazing
            sheep.stateDuration = CGFloat.random(in: 4.5...7.5)
            return
        }

        // 5. 否则按性格概率随机挑一个生动动作
        let roll = CGFloat.random(in: 0...1)
        if roll < 0.14 && !isInStream(sheep.pos, in: bounds.size, margin: 6) {
            sheep.state = .sleeping
            sheep.stateDuration = CGFloat.random(in: 7.5...12.0)
        } else if roll < 0.38 && !isInStream(sheep.pos, in: bounds.size, margin: 6) {
            sheep.state = .grazing
            sheep.stateDuration = CGFloat.random(in: 4.0...7.0)
        } else if roll < 0.46 {
            sheep.state = .goingToBath
            sheep.targetPos = randomStreamBathPoint(near: sheep.pos, in: bounds.size)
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
                sheep.targetPos = randomLandPoint(in: bounds.size)
                sheep.stateDuration = CGFloat.random(in: 3.5...7.0)
            }
        } else {
            sheep.state = .wandering
            sheep.targetPos = randomLandPoint(in: bounds.size)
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

        let stepDist = min(dist, speed * dt)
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

    // MARK: - 触摸交互（不渲染手，直接触摸即互动！）
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        let pt = touch.location(in: self)
        activeTouchID = ObjectIdentifier(touch)
        touchStartPoint = pt
        touchCurrentPoint = pt
        lastTouchPoint = pt
        touchStartTime = CACurrentMediaTime()
        didMoveSignificantly = false
        petAccumulatedDistance = 0
        grabbedSheep = nil
        pettingSheep = nil

        // 如果按在某只小羊身上，准备识别是「轻戳 / 温柔抚摸 / 拎起来拖走」
        if let hit = sheepHitTest(at: pt) {
            pettingSheep = hit
            lightImpact.prepare()
            mediumImpact.prepare()
            heavyImpact.prepare()
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first, ObjectIdentifier(touch) == activeTouchID else { return }
        let pt = touch.location(in: self)
        let stepDist = hypot(pt.x - lastTouchPoint.x, pt.y - lastTouchPoint.y)
        let totalDist = hypot(pt.x - touchStartPoint.x, pt.y - touchStartPoint.y)
        touchCurrentPoint = pt
        lastTouchPoint = pt

        if totalDist > 10 {
            didMoveSignificantly = true
        }

        // 1. 已经拎起小羊 -> 跟随手指拖走
        if let grabbed = grabbedSheep {
            let area = playableBounds(in: bounds.size)
            grabbed.pos = CGPoint(
                x: min(max(pt.x, area.minX), area.maxX),
                y: min(max(pt.y, area.minY), area.maxY)
            )
            grabbed.jumpHeight = 22.0
            return
        }

        // 2. 在小羊附近来回轻搓抚摸 vs 拖出范围拎起小羊
        if let target = pettingSheep {
            let distFromSheep = hypot(pt.x - target.pos.x, pt.y - target.pos.y)
            let holdTime = CACurrentMediaTime() - touchStartTime

            if distFromSheep > 44 && holdTime > 0.16 {
                // 拖离原位 -> 拎起小羊！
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

            // 在小羊身上小幅度来回抚摸（温柔顺毛！）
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
        } else if isInStream(pt, in: bounds.size, margin: 4) && stepDist > 12 {
            // 手指划过小溪 -> 漾起清澈水波与水花
            if Int(elapsedTime * 20) % 2 == 0 {
                spawnParticle(.ripple, at: pt, count: 1)
                spawnParticle(.waterSplash, at: pt, count: 2)
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first, ObjectIdentifier(touch) == activeTouchID else { return }
        let pt = touch.location(in: self)
        defer { resetTouchState() }

        // 1. 放下被拎起的小羊
        if let grabbed = grabbedSheep {
            releaseGrabbedSheep(grabbed, at: pt)
            return
        }

        // 2. 轻戳（Tap）判定
        if !didMoveSignificantly {
            handleTap(at: pt)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let grabbed = grabbedSheep {
            releaseGrabbedSheep(grabbed, at: grabbed.pos)
        }
        resetTouchState()
    }

    private func resetTouchState() {
        activeTouchID = nil
        grabbedSheep = nil
        pettingSheep = nil
        didMoveSignificantly = false
        petAccumulatedDistance = 0
    }

    private func releaseGrabbedSheep(_ sheep: SheepAgent, at pt: CGPoint) {
        sheep.jumpVel = 40
        sheep.squashX = 1.20
        sheep.squashY = 0.82
        lightImpact.impactOccurred()

        // 扔进小溪 -> 扑通开始洗澡！
        if isInStream(sheep.pos, in: bounds.size, margin: 6) {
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
        sheep.targetPos = randomLandPoint(in: bounds.size)
    }

    private func handleTap(at pt: CGPoint) {
        // 1. 戳中某只小羊！
        if let sheep = sheepHitTest(at: pt) {
            pokeSheep(sheep, tapPoint: pt)
            return
        }

        // 2. 轻点某棵树（摇晃树冠 + 掉落樱花瓣/嫩叶）
        for i in trees.indices {
            let treeCenter = CGPoint(x: bounds.width * trees[i].normalizedPos.x, y: bounds.height * trees[i].normalizedPos.y)
            if hypot(pt.x - treeCenter.x, pt.y - treeCenter.y) <= trees[i].radius + 14 {
                trees[i].swayVel += (pt.x < treeCenter.x ? 1.0 : -1.0) * 5.8
                lightImpact.impactOccurred()
                spawnParticle(trees[i].isSakura ? .sakuraPetal : .leaf, at: treeCenter, count: 10)
                return
            }
        }

        // 3. 轻点小溪水面 -> 激起水波与水花，吸引附近一只小羊来洗澡
        if isInStream(pt, in: bounds.size, margin: 6) {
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
        let area = playableBounds(in: bounds.size)
        if area.contains(pt) {
            lightImpact.impactOccurred()
            let tuft = GrassTuft(pos: pt, amount: 1.0, growProgress: 0.05)
            grassTufts.append(tuft)
            if grassTufts.count > 10 {
                grassTufts.removeFirst()
            }
            spawnParticle(.grassChip, at: pt, count: 4)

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
        let area = playableBounds(in: bounds.size)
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

    // MARK: - 静态微缩黏土牧场地形离屏渲染（完美还原视频配色与纹理）
    private func renderStaticTerrain(size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = UIScreen.main.scale
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)

        return renderer.image { ctx in
            let cg = ctx.cgContext
            let w = size.width
            let h = size.height

            // 1. 温暖阳光基底草坪渐变
            let bgColors = [
                UIColor(red: 0.54, green: 0.74, blue: 0.29, alpha: 1).cgColor,
                UIColor(red: 0.47, green: 0.68, blue: 0.24, alpha: 1).cgColor,
                UIColor(red: 0.43, green: 0.64, blue: 0.22, alpha: 1).cgColor
            ] as CFArray
            if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: bgColors, locations: [0, 0.55, 1]) {
                cg.drawLinearGradient(grad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: w, y: h), options: [])
            }

            // 2. 分块明暗草坪田块（呼应参考视频里层次丰富的绿色农田色块）
            let patch1 = UIBezierPath()
            patch1.move(to: CGPoint(x: w * 0.20, y: 0))
            patch1.addLine(to: CGPoint(x: w * 0.60, y: 0))
            patch1.addQuadCurve(to: CGPoint(x: w * 0.62, y: h * 0.45), controlPoint: CGPoint(x: w * 0.68, y: h * 0.24))
            patch1.addQuadCurve(to: CGPoint(x: w * 0.18, y: h * 0.40), controlPoint: CGPoint(x: w * 0.42, y: h * 0.47))
            patch1.close()
            UIColor(red: 0.58, green: 0.77, blue: 0.30, alpha: 0.75).setFill()
            patch1.fill()

            let patch2 = UIBezierPath()
            patch2.move(to: CGPoint(x: w * 0.64, y: h * 0.38))
            patch2.addLine(to: CGPoint(x: w, y: h * 0.32))
            patch2.addLine(to: CGPoint(x: w, y: h * 0.70))
            patch2.addQuadCurve(to: CGPoint(x: w * 0.64, y: h * 0.66), controlPoint: CGPoint(x: w * 0.80, y: h * 0.64))
            patch2.close()
            UIColor(red: 0.56, green: 0.75, blue: 0.28, alpha: 0.72).setFill()
            patch2.fill()

            // 3. 右下角温暖金黄麦田（精准还原参考图右下角）
            let wheatPath = UIBezierPath()
            wheatPath.move(to: CGPoint(x: w * 0.62, y: h * 0.66))
            wheatPath.addQuadCurve(to: CGPoint(x: w * 0.82, y: h * 0.72), controlPoint: CGPoint(x: w * 0.73, y: h * 0.67))
            wheatPath.addLine(to: CGPoint(x: w, y: h * 0.86))
            wheatPath.addLine(to: CGPoint(x: w, y: h))
            wheatPath.addLine(to: CGPoint(x: w * 0.54, y: h))
            wheatPath.close()
            cg.saveGState()
            wheatPath.addClip()
            let wheatColors = [
                UIColor(red: 0.84, green: 0.72, blue: 0.33, alpha: 1).cgColor,
                UIColor(red: 0.77, green: 0.63, blue: 0.26, alpha: 1).cgColor
            ] as CFArray
            if let wGrad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: wheatColors, locations: [0, 1]) {
                cg.drawLinearGradient(wGrad, start: CGPoint(x: w * 0.6, y: h * 0.66), end: CGPoint(x: w, y: h), options: [])
            }
            // 麦田细密金穗质感笔触
            cg.setStrokeColor(UIColor(red: 0.93, green: 0.84, blue: 0.48, alpha: 0.35).cgColor)
            cg.setLineWidth(1.2)
            for idx in 0..<90 {
                let fx = w * (0.55 + CGFloat((idx * 37) % 45) / 100.0)
                let fy = h * (0.67 + CGFloat((idx * 53) % 33) / 100.0)
                cg.move(to: CGPoint(x: fx, y: fy))
                cg.addLine(to: CGPoint(x: fx + 4, y: fy - 3))
            }
            cg.strokePath()
            cg.restoreGState()

            // 4. 深绿色树篱田埂划分线（呼应参考图中自然弯曲的深绿边界线）
            drawHedgeLine(in: cg, from: CGPoint(x: w * 0.22, y: h * 0.26), control: CGPoint(x: w * 0.44, y: h * 0.22), to: CGPoint(x: w * 0.63, y: h * 0.30))
            drawHedgeLine(in: cg, from: CGPoint(x: w * 0.20, y: h * 0.44), control: CGPoint(x: w * 0.42, y: h * 0.41), to: CGPoint(x: w * 0.63, y: h * 0.48))
            drawHedgeLine(in: cg, from: CGPoint(x: w * 0.39, y: h * 0.42), control: CGPoint(x: w * 0.37, y: h * 0.60), to: CGPoint(x: w * 0.34, y: h * 0.78))
            drawHedgeLine(in: cg, from: CGPoint(x: w * 0.14, y: h * 0.70), control: CGPoint(x: w * 0.34, y: h * 0.75), to: CGPoint(x: w * 0.56, y: h * 0.86))
            drawHedgeLine(in: cg, from: CGPoint(x: w * 0.66, y: h * 0.36), control: CGPoint(x: w * 0.82, y: h * 0.34), to: CGPoint(x: w, y: h * 0.41))
            drawHedgeLine(in: cg, from: CGPoint(x: w * 0.66, y: h * 0.56), control: CGPoint(x: w * 0.80, y: h * 0.55), to: CGPoint(x: w, y: h * 0.50))
            drawHedgeLine(in: cg, from: CGPoint(x: w * 0.74, y: h * 0.16), control: CGPoint(x: w * 0.78, y: h * 0.34), to: CGPoint(x: w * 0.82, y: h * 0.54))

            // 5. 细腻草坪颗粒与零星小白花/小黄花（治愈系绘本氛围）
            for idx in 0..<240 {
                let fx = CGFloat((idx * 97 + 19) % 1000) / 1000.0 * w
                let fy = CGFloat((idx * 173 + 41) % 1000) / 1000.0 * h
                if isInStream(CGPoint(x: fx, y: fy), in: size, margin: 12) { continue }
                if abs(fx - roadCenterX(at: fy, in: size)) < roadHalfWidth(in: size) + 8 { continue }
                if idx % 7 == 0 {
                    // 碎野花
                    let flowerColor = (idx % 14 == 0)
                        ? UIColor(red: 1.0, green: 0.97, blue: 0.74, alpha: 0.82)
                        : UIColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.75)
                    cg.setFillColor(flowerColor.cgColor)
                    cg.fillEllipse(in: CGRect(x: fx, y: fy, width: 2.6, height: 2.6))
                } else {
                    // 柔和草丛深浅斑点
                    let shade = (idx % 2 == 0)
                        ? UIColor(red: 0.36, green: 0.56, blue: 0.16, alpha: 0.20)
                        : UIColor(red: 0.68, green: 0.84, blue: 0.38, alpha: 0.22)
                    cg.setFillColor(shade.cgColor)
                    cg.fillEllipse(in: CGRect(x: fx, y: fy, width: 4.5, height: 3.0))
                }
            }

            // 6. 左侧蜿蜒天蓝色小溪（河床阴影 -> 柔和岸边 -> 澄澈蓝溪水）
            let streamPath = buildStreamCenterPath(in: size)
            cg.saveGState()
            cg.setLineCap(.round)
            cg.setLineJoin(.round)

            // 深草岸影
            cg.addPath(streamPath.cgPath)
            cg.setStrokeColor(UIColor(red: 0.30, green: 0.48, blue: 0.16, alpha: 0.55).cgColor)
            cg.setLineWidth(streamHalfWidth(in: size) * 2.45)
            cg.strokePath()

            // 浅泥沙岸缘
            cg.addPath(streamPath.cgPath)
            cg.setStrokeColor(UIColor(red: 0.76, green: 0.74, blue: 0.58, alpha: 0.65).cgColor)
            cg.setLineWidth(streamHalfWidth(in: size) * 2.15)
            cg.strokePath()

            // 主溪水深天蓝
            cg.addPath(streamPath.cgPath)
            cg.setStrokeColor(UIColor(red: 0.20, green: 0.46, blue: 0.88, alpha: 1.0).cgColor)
            cg.setLineWidth(streamHalfWidth(in: size) * 1.92)
            cg.strokePath()

            // 中心明亮水带
            cg.addPath(streamPath.cgPath)
            cg.setStrokeColor(UIColor(red: 0.36, green: 0.66, blue: 0.98, alpha: 0.92).cgColor)
            cg.setLineWidth(streamHalfWidth(in: size) * 1.18)
            cg.strokePath()
            cg.restoreGState()

            // 7. 偏右奶油米黄乡间小路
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

            // 8. 顶部与底部极轻微自然柔光暗角，确保顶部天气卡片和底部倒计时在阳光草地上清晰协调
            let topVignette = [
                UIColor(red: 0.08, green: 0.14, blue: 0.06, alpha: 0.34).cgColor,
                UIColor.clear.cgColor
            ] as CFArray
            if let vGrad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: topVignette, locations: [0, 1]) {
                cg.drawLinearGradient(vGrad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: 125), options: [])
            }
            let bottomVignette = [
                UIColor.clear.cgColor,
                UIColor(red: 0.06, green: 0.10, blue: 0.04, alpha: 0.42).cgColor
            ] as CFArray
            if let bGrad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: bottomVignette, locations: [0, 1]) {
                cg.drawLinearGradient(bGrad, start: CGPoint(x: 0, y: h - 120), end: CGPoint(x: 0, y: h), options: [])
            }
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
        let steps = 36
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
        let steps = 28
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

    // MARK: - 实时动态层绘制（60Hz）
    override func draw(_ rect: CGRect) {
        guard let cg = UIGraphicsGetCurrentContext() else { return }

        cg.saveGState()
        // 愤怒冲撞时的微小屏幕震动
        if screenShakeAmount > 0.1 {
            let sx = CGFloat.random(in: -screenShakeAmount...screenShakeAmount)
            let sy = CGFloat.random(in: -screenShakeAmount...screenShakeAmount)
            cg.translateBy(x: sx, y: sy)
        }

        // 1. 静态微缩牧场底图
        if let terrainCache {
            terrainCache.draw(in: bounds)
        }

        // 2. 流动的小溪动态水波高光
        drawFlowingStreamHighlights(in: cg)

        // 3. 玩家种出的可食用嫩草丛
        drawGrassTufts(in: cg)

        // 4. 地面层粒子（水波涟漪、冲击波、脚下尘土）
        drawParticles(in: cg, foreground: false)

        // 5. 按 Y 坐标从远到近绘制 9 只自主小羊
        let sortedSheep = sheepList.sorted { $0.pos.y < $1.pos.y }
        for sheep in sortedSheep {
            drawSheep(sheep, in: cg)
        }

        // 6. 牧场四周立体黏土风绿树 & 粉红樱花树
        drawTrees(in: cg)

        // 7. 天空慢悠悠飘过的蓬松奶油白云与地面投影
        drawClouds(in: cg)

        // 8. 前景情绪与特效粒子（Zzz、爱心、怒气、喷气、泡泡、水花、火花、星星、樱花瓣）
        drawParticles(in: cg, foreground: true)

        cg.restoreGState()
    }

    private func drawFlowingStreamHighlights(in cg: CGContext) {
        cg.saveGState()
        cg.setLineCap(.round)
        let h = bounds.height
        let flowSpeed: CGFloat = 34.0
        let phase = (elapsedTime * flowSpeed).truncatingRemainder(dividingBy: 56.0)

        for i in -1..<Int(h / 56.0) + 2 {
            let yStart = CGFloat(i) * 56.0 + phase
            let yEnd = yStart + 24.0
            let x1 = streamCenterX(at: yStart, in: bounds.size) - 3
            let x2 = streamCenterX(at: yEnd, in: bounds.size) - 3
            cg.setStrokeColor(UIColor.white.withAlphaComponent(0.38).cgColor)
            cg.setLineWidth(2.0)
            cg.move(to: CGPoint(x: x1, y: yStart))
            cg.addLine(to: CGPoint(x: x2, y: yEnd))
            cg.strokePath()

            let y2Start = yStart + 26.0
            let y2End = y2Start + 15.0
            let bx1 = streamCenterX(at: y2Start, in: bounds.size) + 5
            let bx2 = streamCenterX(at: y2End, in: bounds.size) + 5
            cg.setStrokeColor(UIColor.white.withAlphaComponent(0.26).cgColor)
            cg.setLineWidth(1.5)
            cg.move(to: CGPoint(x: bx1, y: y2Start))
            cg.addLine(to: CGPoint(x: bx2, y: y2End))
            cg.strokePath()
        }
        cg.restoreGState()
    }

    private func drawGrassTufts(in cg: CGContext) {
        for tuft in grassTufts {
            let scale = tuft.growProgress * (0.45 + 0.55 * tuft.amount)
            let sway = sin(elapsedTime * 2.8 + tuft.seed) * 2.2
            cg.saveGState()
            cg.translateBy(x: tuft.pos.x, y: tuft.pos.y)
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

    /// 精绘微缩黏土风白绵羊（多团蓬松羊毛 + 黑脸动态表情 + 小短腿 + 泥点/脸红）
    private func drawSheep(_ sheep: SheepAgent, in cg: CGContext) {
        let s = sheep.baseScale
        let facingLeft = cos(sheep.facingAngle) < 0
        let dirSign: CGFloat = facingLeft ? -1.0 : 1.0
        let isSleeping = (sheep.state == .sleeping)
        let isBathing = (sheep.state == .bathing)

        // 1. 地面柔和椭圆投影（跳起或被拎起时缩小变淡）
        let heightFactor = max(0.45, 1.0 - sheep.jumpHeight / 65.0)
        cg.saveGState()
        cg.setFillColor(UIColor.black.withAlphaComponent(0.22 * heightFactor).cgColor)
        let shadowW = 34.0 * s * heightFactor
        let shadowH = 15.0 * s * heightFactor
        cg.fillEllipse(in: CGRect(
            x: sheep.pos.x - shadowW / 2,
            y: sheep.pos.y + 6 * s - shadowH / 2,
            width: shadowW,
            height: shadowH
        ))
        cg.restoreGState()

        cg.saveGState()
        let breathScale = isSleeping ? (1.0 + sin(sheep.breathPhase) * 0.045) : (1.0 + sin(sheep.breathPhase) * 0.015)
        let verticalOffset = sheep.jumpHeight + (isBathing ? -3.0 : 0.0)
        cg.translateBy(x: sheep.pos.x, y: sheep.pos.y - verticalOffset)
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

    /// 绘制定点立体黏土风绿树 & 左下角粉红樱花树
    private func drawTrees(in cg: CGContext) {
        for tree in trees {
            let center = CGPoint(x: bounds.width * tree.normalizedPos.x, y: bounds.height * tree.normalizedPos.y)
            let r = tree.radius

            // 地面暖暗投影
            cg.setFillColor(UIColor(red: 0.14, green: 0.26, blue: 0.08, alpha: 0.30).cgColor)
            cg.fillEllipse(in: CGRect(x: center.x - r * 0.9, y: center.y + r * 0.25, width: r * 2.0, height: r * 1.15))

            cg.saveGState()
            cg.translateBy(x: center.x, y: center.y + r * 0.3)
            cg.rotate(by: tree.swayAngle * 0.15)
            cg.translateBy(x: 0, y: -r * 0.3)

            // 小树干
            cg.setFillColor(UIColor(red: 0.44, green: 0.30, blue: 0.19, alpha: 1).cgColor)
            cg.fill(CGRect(x: -r * 0.18, y: r * 0.1, width: r * 0.36, height: r * 0.52))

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
            cg.restoreGState()
        }
    }

    /// 绘制慢悠悠飘过的 3D 奶油白云及地面投影
    private func drawClouds(in cg: CGContext) {
        for cloud in clouds {
            let cy = bounds.height * cloud.yRatio
            let s = cloud.scale

            // 地面移动软云影
            cg.saveGState()
            cg.translateBy(x: cloud.x + 14 * s, y: cy + 44 * s)
            cg.scaleBy(x: s, y: s * 0.65)
            cg.setFillColor(UIColor(red: 0.16, green: 0.28, blue: 0.10, alpha: 0.12).cgColor)
            cg.fillEllipse(in: CGRect(x: -36, y: -14, width: 72, height: 28))
            cg.restoreGState()

            // 蓬松奶油白云主体
            cg.saveGState()
            cg.translateBy(x: cloud.x, y: cy)
            cg.scaleBy(x: s, y: s)

            let puffs: [(x: CGFloat, y: CGFloat, r: CGFloat)] = [
                (-22, 4, 16),
                (22, 5, 15),
                (-8, -4, 19),
                (10, -2, 18),
                (0, 6, 17)
            ]
            // 底部淡紫灰暖影（还原参考图顶部白云）
            cg.setFillColor(UIColor(red: 0.85, green: 0.84, blue: 0.92, alpha: 0.85).cgColor)
            for p in puffs {
                cg.fillEllipse(in: CGRect(x: p.x - p.r, y: p.y - p.r + 3, width: p.r * 2, height: p.r * 2))
            }
            cg.setFillColor(UIColor(red: 1.0, green: 0.99, blue: 0.98, alpha: 0.92).cgColor)
            for p in puffs {
                cg.fillEllipse(in: CGRect(x: p.x - p.r * 0.94, y: p.y - p.r * 0.94, width: p.r * 1.88, height: p.r * 1.88))
            }
            cg.restoreGState()
        }
    }

    private func drawParticles(in cg: CGContext, foreground: Bool) {
        for p in particles {
            let isGround = (p.kind == .ripple || p.kind == .shockwave || p.kind == .dust)
            if isGround == foreground { continue }

            let progress = min(1.0, p.age / max(p.life, 0.01))
            let alpha = max(0.0, 1.0 - pow(progress, 1.6))

            cg.saveGState()
            cg.setAlpha(alpha)

            switch p.kind {
            case .zzz:
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: p.size, weight: .bold),
                    .foregroundColor: p.color.withAlphaComponent(alpha)
                ]
                ("z" as NSString).draw(at: p.pos, withAttributes: attrs)

            case .angerMark:
                let s = p.size * (0.8 + 0.35 * sin(progress * CGFloat.pi))
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: s, weight: .heavy),
                    .foregroundColor: p.color.withAlphaComponent(alpha)
                ]
                ("💢" as NSString).draw(at: CGPoint(x: p.pos.x - s * 0.5, y: p.pos.y - s * 0.5), withAttributes: attrs)

            case .heart:
                let s = p.size * (0.7 + 0.35 * (1.0 - progress))
                cg.translateBy(x: p.pos.x, y: p.pos.y)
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
                let r = p.size * 0.5 * (0.7 + 0.4 * progress)
                cg.setFillColor(p.color.withAlphaComponent(0.32).cgColor)
                cg.fillEllipse(in: CGRect(x: p.pos.x - r, y: p.pos.y - r, width: r * 2, height: r * 2))
                cg.setStrokeColor(UIColor.white.withAlphaComponent(0.85).cgColor)
                cg.setLineWidth(1.1)
                cg.strokeEllipse(in: CGRect(x: p.pos.x - r, y: p.pos.y - r, width: r * 2, height: r * 2))
                cg.setFillColor(UIColor.white.withAlphaComponent(0.9).cgColor)
                cg.fillEllipse(in: CGRect(x: p.pos.x - r * 0.45, y: p.pos.y - r * 0.5, width: r * 0.42, height: r * 0.35))

            case .steam, .dust:
                let r = p.size * (0.6 + 0.7 * progress) * 0.5
                cg.setFillColor(p.color.withAlphaComponent(0.72).cgColor)
                cg.fillEllipse(in: CGRect(x: p.pos.x - r, y: p.pos.y - r, width: r * 2, height: r * 2))

            case .waterSplash:
                let r = p.size * 0.5
                cg.setFillColor(p.color.cgColor)
                cg.fillEllipse(in: CGRect(x: p.pos.x - r, y: p.pos.y - r, width: r * 2, height: r * 2))

            case .grassChip, .sakuraPetal, .leaf:
                cg.translateBy(x: p.pos.x, y: p.pos.y)
                cg.rotate(by: p.rotation)
                cg.setFillColor(p.color.cgColor)
                cg.fillEllipse(in: CGRect(x: -p.size * 0.5, y: -p.size * 0.32, width: p.size, height: p.size * 0.64))

            case .spark:
                cg.translateBy(x: p.pos.x, y: p.pos.y)
                cg.setFillColor(p.color.cgColor)
                let r = p.size * (1.0 - progress * 0.5) * 0.5
                cg.fillEllipse(in: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))

            case .star:
                cg.translateBy(x: p.pos.x, y: p.pos.y)
                cg.rotate(by: p.rotation)
                cg.setFillColor(p.color.cgColor)
                let r = p.size * 0.5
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
                let r = p.size + progress * 22.0
                cg.setStrokeColor(p.color.withAlphaComponent(0.65 * alpha).cgColor)
                cg.setLineWidth(1.5)
                cg.strokeEllipse(in: CGRect(x: p.pos.x - r, y: p.pos.y - r * 0.65, width: r * 2, height: r * 1.3))

            case .shockwave:
                let r = p.size + progress * 34.0
                cg.setStrokeColor(p.color.withAlphaComponent(0.85 * alpha).cgColor)
                cg.setLineWidth(2.6 * (1.0 - progress * 0.6))
                cg.strokeEllipse(in: CGRect(x: p.pos.x - r, y: p.pos.y - r, width: r * 2, height: r * 2))
            }

            cg.restoreGState()
        }
    }
}
