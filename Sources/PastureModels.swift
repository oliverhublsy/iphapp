import Foundation
import UIKit

extension Notification.Name {
    static let xiaooDidRestoreBackup = Notification.Name("xiaooDidRestoreBackup")
}

// MARK: - 牧场持久化模型（用于重启保留与全局备份导出/导入）

struct SavedPastureTree: Codable, Equatable, Identifiable {
    let id: UUID
    var normalizedX: Double
    var normalizedY: Double
    var radius: Double
    var isSakura: Bool
}

struct SavedGrassTuft: Codable, Equatable, Identifiable {
    let id: UUID
    var normalizedX: Double
    var normalizedY: Double
    var amount: Double
}

struct PastureSnapshot: Codable, Equatable {
    var trees: [SavedPastureTree]
    var grassTufts: [SavedGrassTuft]
}

enum PastureStorage {
    static let storageKey = "xiaoo_pasture_state_v1"

    static func defaultTrees() -> [SavedPastureTree] {
        [
            SavedPastureTree(id: UUID(), normalizedX: 0.10, normalizedY: 0.18, radius: 26, isSakura: false),
            SavedPastureTree(id: UUID(), normalizedX: 0.31, normalizedY: 0.15, radius: 20, isSakura: false),
            SavedPastureTree(id: UUID(), normalizedX: 0.57, normalizedY: 0.16, radius: 19, isSakura: false),
            SavedPastureTree(id: UUID(), normalizedX: 0.88, normalizedY: 0.19, radius: 26, isSakura: false),
            SavedPastureTree(id: UUID(), normalizedX: 0.11, normalizedY: 0.67, radius: 26, isSakura: true),
            SavedPastureTree(id: UUID(), normalizedX: 0.27, normalizedY: 0.82, radius: 22, isSakura: false),
            SavedPastureTree(id: UUID(), normalizedX: 0.90, normalizedY: 0.77, radius: 27, isSakura: false),
            SavedPastureTree(id: UUID(), normalizedX: 0.74, normalizedY: 0.24, radius: 22, isSakura: true)
        ]
    }

    static func load() -> PastureSnapshot? {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(PastureSnapshot.self, from: data) else {
            return nil
        }
        return decoded
    }

    static func save(_ snapshot: PastureSnapshot) {
        if let encoded = try? JSONEncoder().encode(snapshot) {
            UserDefaults.standard.set(encoded, forKey: storageKey)
        }
    }
}

// MARK: - 小黑球牧羊犬（复刻 Grok Bot 动态变形与多彩轨迹表情）

enum BlackBallMood: Equatable {
    case calm           // 悠闲巡逻，圆球眨眼
    case joyful         // 喜：开心蹦跳 + 彩虹拱弧/彩带环绕
    case herding        // 专注牧羊：高速冲刺 + 彩虹彗星拖尾
    case angry          // 怒：劝架/驱赶打架小羊，变形三角/六边形 + 怒眉
    case sad            // 哀：短暂孤单低落，垂眼 + 小泪珠
    case curious        // 乐/好奇：蛋形/六边形 Q 弹变形 + 卫星小圆点
    case sleepy         // 困倦打盹：半眯横眼 + Zzz
    case celebrating    // 被点击触发听歌：炫彩星环旋转 + 欢快弹跳
}

enum BlackBallShape: Equatable {
    case circle
    case egg
    case hexagon
    case triangle
}

struct RainbowTrailSample {
    var pos: CGPoint
    var age: CGFloat
}

final class BlackBallDogAgent {
    var pos: CGPoint
    var vel: CGPoint = .zero
    var targetPos: CGPoint? = nil
    var facingAngle: CGFloat = 0

    var mood: BlackBallMood = .calm
    var shape: BlackBallShape = .circle
    var moodTimer: CGFloat = 0
    var moodDuration: CGFloat = 4.0

    // 自主生理与情绪
    var joy: CGFloat = 0.75
    var energy: CGFloat = 0.85

    // 物理与动画参数
    var baseRadius: CGFloat = 19.5
    var jumpHeight: CGFloat = 0
    var jumpVel: CGFloat = 0
    var squashX: CGFloat = 1.0
    var squashY: CGFloat = 1.0
    var bodyRotation: CGFloat = 0
    var eyeLookOffset: CGPoint = .zero
    var blinkTimer: CGFloat = 2.4
    var isBlinking: Bool = false
    var orbitPhase: CGFloat = 0
    var rainbowArcProgress: CGFloat = 0   // > 0 时头顶跃出彩虹拱弧
    var orbitRingAlpha: CGFloat = 0       // > 0 时周围缠绕炫彩星环
    var trailSamples: [RainbowTrailSample] = []
    var trailCooldown: CGFloat = 0
    var particleCooldown: CGFloat = 0

    // 牧羊犬目标追踪
    var targetSheepID: Int? = nil

    init(pos: CGPoint) {
        self.pos = pos
    }
}

// MARK: - 小黑球 60Hz CoreGraphics 精细渲染器

enum BlackBallRenderer {
    static let rainbowColors: [UIColor] = [
        UIColor(red: 0.25, green: 0.86, blue: 0.56, alpha: 1), // 翠绿
        UIColor(red: 0.24, green: 0.76, blue: 1.00, alpha: 1), // 天蓝
        UIColor(red: 0.62, green: 0.44, blue: 1.00, alpha: 1), // 幻紫
        UIColor(red: 1.00, green: 0.38, blue: 0.68, alpha: 1), // 桃粉
        UIColor(red: 1.00, green: 0.66, blue: 0.24, alpha: 1), // 暖橙
        UIColor(red: 0.98, green: 0.88, blue: 0.28, alpha: 1)  // 明黄
    ]

    static func draw(
        _ dog: BlackBallDogAgent,
        elapsedTime: CGFloat,
        showRainShield: Bool = false,
        project: (CGPoint) -> (point: CGPoint, scale: CGFloat) = { ($0, 1.0) },
        in cg: CGContext
    ) {
        // 1. 冲刺/引导时的彩虹彗星拖尾（还原视频 00:13-00:14）
        drawRainbowCometTrail(dog, project: project, in: cg)

        let projected = project(dog.pos)
        let s = projected.scale
        let r = dog.baseRadius * s
        let jumpPx = dog.jumpHeight * s
        let heightFactor = max(0.45, 1.0 - dog.jumpHeight / 70.0)

        // 2. 地面柔和阴影
        cg.saveGState()
        cg.setFillColor(UIColor.black.withAlphaComponent(0.24 * heightFactor).cgColor)
        let shadowW = r * 2.15 * heightFactor
        let shadowH = r * 0.92 * heightFactor
        cg.fillEllipse(in: CGRect(
            x: projected.point.x - shadowW * 0.5,
            y: projected.point.y + r * 0.65 - shadowH * 0.5,
            width: shadowW,
            height: shadowH
        ))
        cg.restoreGState()

        let center = CGPoint(x: projected.point.x, y: projected.point.y - jumpPx)

        // 3. 后半层炫彩星环（还原视频 00:05-00:06）
        if dog.orbitRingAlpha > 0.02 {
            drawOrbitalRibbons(center: center, radius: r, phase: dog.orbitPhase, alpha: dog.orbitRingAlpha, frontHalf: false, in: cg)
        }

        // 4. 好奇模式微缩卫星小圆点（还原视频 00:08-00:09）
        if dog.mood == .curious {
            let orbitR = r * 1.55
            for idx in 0..<2 {
                let ang = dog.orbitPhase * 1.4 + CGFloat(idx) * CGFloat.pi
                let dotPos = CGPoint(x: center.x + cos(ang) * orbitR, y: center.y + sin(ang) * orbitR * 0.65)
                let dotR: CGFloat = idx == 0 ? 3.8 : 2.6
                cg.setFillColor(UIColor(white: idx == 0 ? 0.16 : 0.45, alpha: 0.85).cgColor)
                cg.fillEllipse(in: CGRect(x: dotPos.x - dotR, y: dotPos.y - dotR, width: dotR * 2, height: dotR * 2))
            }
        }

        // 5. 小黑球主体（丝滑哑光黑 + 动态几何形态）
        cg.saveGState()
        cg.translateBy(x: center.x, y: center.y)
        let breath = 1.0 + sin(elapsedTime * 3.8) * 0.025
        cg.rotate(by: dog.bodyRotation)
        cg.scaleBy(x: dog.squashX * breath, y: dog.squashY / breath)

        let bodyPath = makeSilhouettePath(shape: dog.shape, radius: r)
        cg.setFillColor(UIColor(red: 0.08, green: 0.08, blue: 0.10, alpha: 1).cgColor)
        cg.addPath(bodyPath.cgPath)
        cg.fillPath()

        // 极柔和顶部微弱柔光边（提升暗色物体在草地/夜色上的立体轮廓）
        cg.saveGState()
        cg.addPath(bodyPath.cgPath)
        cg.clip()
        cg.setFillColor(UIColor.white.withAlphaComponent(0.08).cgColor)
        cg.fillEllipse(in: CGRect(x: -r * 0.72, y: -r * 0.96, width: r * 1.44, height: r * 0.78))
        cg.restoreGState()

        // 6. 标志性双白色圆角胶囊眼 & 喜怒哀乐动态表情
        drawEyes(dog, radius: r, elapsedTime: elapsedTime, in: cg)

        cg.restoreGState()

        // 7. 喜悦时头顶跃过的彩虹拱弧（还原视频 00:03）
        if dog.rainbowArcProgress > 0.02 {
            drawRainbowArc(center: center, radius: r, progress: dog.rainbowArcProgress, in: cg)
        }

        // 8. 前半层炫彩星环
        if dog.orbitRingAlpha > 0.02 {
            drawOrbitalRibbons(center: center, radius: r, phase: dog.orbitPhase, alpha: dog.orbitRingAlpha, frontHalf: true, in: cg)
        }

        // 9. 雨天 / 雷暴专属：小黑球头顶自动撑起半透明发光彩虹雨盾！
        if showRainShield {
            drawRainbowRainShield(center: center, radius: r, elapsedTime: elapsedTime, in: cg)
        }
    }

    private static func drawRainbowRainShield(center: CGPoint, radius r: CGFloat, elapsedTime: CGFloat, in cg: CGContext) {
        let domeR = r * 1.55
        let domeCenter = CGPoint(x: center.x, y: center.y - r * 0.25)
        let pulse = 0.78 + 0.22 * sin(elapsedTime * 4.2)

        cg.saveGState()
        // 半透明穹顶能量罩填充
        let fillPath = UIBezierPath(
            arcCenter: domeCenter,
            radius: domeR,
            startAngle: CGFloat.pi * 1.05,
            endAngle: CGFloat.pi * -0.05,
            clockwise: true
        )
        fillPath.close()
        cg.setFillColor(UIColor(red: 0.45, green: 0.84, blue: 1.0, alpha: 0.16 * pulse).cgColor)
        cg.addPath(fillPath.cgPath)
        cg.fillPath()

        // 三层纤细彩虹光弧护盾边缘
        let arcColors: [UIColor] = [
            UIColor(red: 0.30, green: 0.88, blue: 1.00, alpha: 0.85 * pulse),
            UIColor(red: 0.68, green: 0.48, blue: 1.00, alpha: 0.72 * pulse),
            UIColor(red: 1.00, green: 0.48, blue: 0.76, alpha: 0.58 * pulse)
        ]
        cg.setLineCap(.round)
        for (idx, color) in arcColors.enumerated() {
            let rr = domeR - CGFloat(idx) * 2.2
            let arc = UIBezierPath(
                arcCenter: domeCenter,
                radius: rr,
                startAngle: CGFloat.pi * 1.04,
                endAngle: CGFloat.pi * -0.04,
                clockwise: true
            )
            cg.setStrokeColor(color.cgColor)
            cg.setLineWidth(idx == 0 ? 2.4 : 1.6)
            cg.addPath(arc.cgPath)
            cg.strokePath()
        }
        cg.restoreGState()
    }

    private static func makeSilhouettePath(shape: BlackBallShape, radius r: CGFloat) -> UIBezierPath {
        switch shape {
        case .circle:
            return UIBezierPath(ovalIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))

        case .egg:
            // 还原视频 00:01 的圆润竖向蛋形
            let path = UIBezierPath()
            path.move(to: CGPoint(x: 0, y: -r * 1.15))
            path.addCurve(
                to: CGPoint(x: r * 0.94, y: r * 0.25),
                controlPoint1: CGPoint(x: r * 0.72, y: -r * 1.12),
                controlPoint2: CGPoint(x: r * 1.02, y: -r * 0.35)
            )
            path.addCurve(
                to: CGPoint(x: 0, y: r * 1.02),
                controlPoint1: CGPoint(x: r * 0.88, y: r * 0.85),
                controlPoint2: CGPoint(x: r * 0.48, y: r * 1.04)
            )
            path.addCurve(
                to: CGPoint(x: -r * 0.94, y: r * 0.25),
                controlPoint1: CGPoint(x: -r * 0.48, y: r * 1.04),
                controlPoint2: CGPoint(x: -r * 0.88, y: r * 0.85)
            )
            path.addCurve(
                to: CGPoint(x: 0, y: -r * 1.15),
                controlPoint1: CGPoint(x: -r * 1.02, y: -r * 0.35),
                controlPoint2: CGPoint(x: -r * 0.72, y: -r * 1.12)
            )
            path.close()
            return path

        case .hexagon:
            // 还原视频 00:02 的圆角六边形
            return roundedPolygonPath(sides: 6, radius: r * 1.06, cornerRadius: r * 0.30, rotationOffset: -CGFloat.pi / 2)

        case .triangle:
            // 还原视频 00:03-00:04 的圆角三角形
            return roundedPolygonPath(sides: 3, radius: r * 1.24, cornerRadius: r * 0.34, rotationOffset: -CGFloat.pi / 2)
        }
    }

    private static func roundedPolygonPath(sides: Int, radius: CGFloat, cornerRadius: CGFloat, rotationOffset: CGFloat) -> UIBezierPath {
        var vertices: [CGPoint] = []
        for i in 0..<sides {
            let angle = rotationOffset + CGFloat(i) * (CGFloat.pi * 2 / CGFloat(sides))
            vertices.append(CGPoint(x: cos(angle) * radius, y: sin(angle) * radius))
        }
        let path = UIBezierPath()
        for i in 0..<sides {
            let prev = vertices[(i - 1 + sides) % sides]
            let curr = vertices[i]
            let next = vertices[(i + 1) % sides]

            let v1 = CGPoint(x: prev.x - curr.x, y: prev.y - curr.y)
            let v2 = CGPoint(x: next.x - curr.x, y: next.y - curr.y)
            let len1 = max(0.001, hypot(v1.x, v1.y))
            let len2 = max(0.001, hypot(v2.x, v2.y))
            let cr = min(cornerRadius, len1 * 0.4, len2 * 0.4)

            let p1 = CGPoint(x: curr.x + v1.x / len1 * cr, y: curr.y + v1.y / len1 * cr)
            let p2 = CGPoint(x: curr.x + v2.x / len2 * cr, y: curr.y + v2.y / len2 * cr)

            if i == 0 {
                path.move(to: p1)
            } else {
                path.addLine(to: p1)
            }
            path.addQuadCurve(to: p2, controlPoint: curr)
        }
        path.close()
        return path
    }

    private static func drawEyes(_ dog: BlackBallDogAgent, radius r: CGFloat, elapsedTime: CGFloat, in cg: CGContext) {
        let lookX = max(-r * 0.34, min(r * 0.34, dog.eyeLookOffset.x))
        let lookY = max(-r * 0.28, min(r * 0.24, dog.eyeLookOffset.y))
        let eyeSpacing = r * 0.34
        let leftCenter = CGPoint(x: lookX - eyeSpacing * 0.5, y: lookY - r * 0.14)
        let rightCenter = CGPoint(x: lookX + eyeSpacing * 0.5, y: lookY - r * 0.14)

        cg.setFillColor(UIColor.white.cgColor)
        cg.setStrokeColor(UIColor.white.cgColor)
        cg.setLineCap(.round)

        if dog.isBlinking && dog.mood != .angry && dog.mood != .sleepy {
            cg.setLineWidth(2.6)
            for c in [leftCenter, rightCenter] {
                cg.move(to: CGPoint(x: c.x - 3.2, y: c.y))
                cg.addLine(to: CGPoint(x: c.x + 3.2, y: c.y))
                cg.strokePath()
            }
            return
        }

        switch dog.mood {
        case .joyful, .celebrating:
            // 欢快弯曲笑眼 + 轻微倾斜
            cg.setLineWidth(3.0)
            for c in [leftCenter, rightCenter] {
                cg.move(to: CGPoint(x: c.x - 3.6, y: c.y + 1.6))
                cg.addQuadCurve(to: CGPoint(x: c.x + 3.6, y: c.y + 1.6), control: CGPoint(x: c.x, y: c.y - 4.0))
                cg.strokePath()
            }

        case .angry:
            // 倒八字锐利白胶囊眼（劝架/管教调皮小羊时）
            for (idx, c) in [leftCenter, rightCenter].enumerated() {
                cg.saveGState()
                cg.translateBy(x: c.x, y: c.y)
                cg.rotate(by: idx == 0 ? 0.36 : -0.36)
                let rect = CGRect(x: -3.6, y: -2.2, width: 7.2, height: 4.4)
                let pill = UIBezierPath(roundedRect: rect, cornerRadius: 2.2)
                cg.setFillColor(UIColor(red: 1.0, green: 0.86, blue: 0.78, alpha: 1).cgColor)
                cg.addPath(pill.cgPath)
                cg.fillPath()
                cg.restoreGState()
            }

        case .sad:
            // 八字垂眼 + 一滴晶莹蓝泪珠
            for (idx, c) in [leftCenter, rightCenter].enumerated() {
                cg.saveGState()
                cg.translateBy(x: c.x, y: c.y + 1.4)
                cg.rotate(by: idx == 0 ? -0.32 : 0.32)
                let rect = CGRect(x: -3.2, y: -2.0, width: 6.4, height: 4.0)
                let pill = UIBezierPath(roundedRect: rect, cornerRadius: 2.0)
                cg.setFillColor(UIColor.white.withAlphaComponent(0.92).cgColor)
                cg.addPath(pill.cgPath)
                cg.fillPath()
                cg.restoreGState()
            }
            // 小泪珠
            let tearY = rightCenter.y + 5.5 + sin(elapsedTime * 5.0) * 1.2
            cg.setFillColor(UIColor(red: 0.45, green: 0.82, blue: 1.0, alpha: 0.92).cgColor)
            cg.fillEllipse(in: CGRect(x: rightCenter.x + 1.0, y: tearY, width: 3.4, height: 4.4))

        case .sleepy:
            // 温柔微闭横线眼
            cg.setLineWidth(2.4)
            for c in [leftCenter, rightCenter] {
                cg.move(to: CGPoint(x: c.x - 3.2, y: c.y + 0.5))
                cg.addQuadCurve(to: CGPoint(x: c.x + 3.2, y: c.y + 0.5), control: CGPoint(x: c.x, y: c.y + 2.6))
                cg.strokePath()
            }

        case .herding:
            // 专注牧羊：略微前倾拉长的白色胶囊眼（类似视频 00:04 / 00:15）
            let tilt: CGFloat = lookX >= 0 ? -0.22 : 0.22
            for c in [leftCenter, rightCenter] {
                cg.saveGState()
                cg.translateBy(x: c.x, y: c.y)
                cg.rotate(by: tilt)
                let rect = CGRect(x: -2.4, y: -4.8, width: 4.8, height: 9.6)
                let pill = UIBezierPath(roundedRect: rect, cornerRadius: 2.4)
                cg.addPath(pill.cgPath)
                cg.fillPath()
                cg.restoreGState()
            }

        case .calm, .curious:
            // 经典 Grok Bot 倾斜白色双胶囊眼（还原视频 00:00-00:02 & 00:15-00:16）
            let tilt: CGFloat = lookX >= 0 ? -0.24 : 0.24
            let eyeH: CGFloat = dog.mood == .curious ? 9.8 : 8.4
            let eyeW: CGFloat = dog.mood == .curious ? 4.6 : 4.2
            for c in [leftCenter, rightCenter] {
                cg.saveGState()
                cg.translateBy(x: c.x, y: c.y)
                cg.rotate(by: tilt)
                let rect = CGRect(x: -eyeW * 0.5, y: -eyeH * 0.5, width: eyeW, height: eyeH)
                let pill = UIBezierPath(roundedRect: rect, cornerRadius: eyeW * 0.5)
                cg.addPath(pill.cgPath)
                cg.fillPath()
                cg.restoreGState()
            }
        }
    }

    private static func drawRainbowCometTrail(
        _ dog: BlackBallDogAgent,
        project: (CGPoint) -> (point: CGPoint, scale: CGFloat),
        in cg: CGContext
    ) {
        guard dog.trailSamples.count >= 2 else { return }
        let stripes: [(offset: CGFloat, color: UIColor)] = [
            (-5.0, UIColor(red: 0.24, green: 0.86, blue: 0.54, alpha: 1)),
            (-1.6, UIColor(red: 1.00, green: 0.72, blue: 0.22, alpha: 1)),
            (1.8, UIColor(red: 1.00, green: 0.36, blue: 0.64, alpha: 1)),
            (5.0, UIColor(red: 0.32, green: 0.72, blue: 1.00, alpha: 1))
        ]
        cg.saveGState()
        cg.setLineCap(.round)
        cg.setLineJoin(.round)

        for stripe in stripes {
            for i in 1..<dog.trailSamples.count {
                let s0 = project(dog.trailSamples[i - 1].pos)
                let s1 = project(dog.trailSamples[i].pos)
                let p0 = s0.point
                let p1 = s1.point
                let alpha = max(0, 1.0 - dog.trailSamples[i].age / 0.42) * 0.85
                if alpha <= 0.02 { continue }
                let dx = p1.x - p0.x
                let dy = p1.y - p0.y
                let len = max(0.001, hypot(dx, dy))
                let nx = -dy / len
                let ny = dx / len
                let off = stripe.offset * s1.scale
                cg.setStrokeColor(stripe.color.withAlphaComponent(alpha).cgColor)
                cg.setLineWidth((3.2 * alpha + 0.8) * s1.scale)
                cg.move(to: CGPoint(x: p0.x + nx * off, y: p0.y + ny * off))
                cg.addLine(to: CGPoint(x: p1.x + nx * off, y: p1.y + ny * off))
                cg.strokePath()
            }
        }
        cg.restoreGState()
    }

    private static func drawRainbowArc(center: CGPoint, radius r: CGFloat, progress: CGFloat, in cg: CGContext) {
        let arcColors: [UIColor] = [
            UIColor(red: 1.00, green: 0.34, blue: 0.52, alpha: 1),
            UIColor(red: 1.00, green: 0.78, blue: 0.24, alpha: 1),
            UIColor(red: 0.28, green: 0.86, blue: 0.58, alpha: 1),
            UIColor(red: 0.34, green: 0.68, blue: 1.00, alpha: 1)
        ]
        let alpha = sin(min(1.0, progress) * CGFloat.pi)
        guard alpha > 0.02 else { return }

        cg.saveGState()
        cg.setLineCap(.round)
        cg.setLineWidth(2.6)
        for (idx, color) in arcColors.enumerated() {
            let offset = CGFloat(idx) * 2.5
            let start = CGPoint(x: center.x - r * 0.6, y: center.y - r * 0.4 + offset * 0.4)
            let ctrl = CGPoint(x: center.x + r * 0.4, y: center.y - r * 1.95 + offset)
            let end = CGPoint(x: center.x + r * 1.55, y: center.y - r * 0.75 + offset * 0.8)
            cg.setStrokeColor(color.withAlphaComponent(alpha * 0.92).cgColor)
            cg.move(to: start)
            cg.addQuadCurve(to: end, control: ctrl)
            cg.strokePath()
        }
        cg.restoreGState()
    }

    private static func drawOrbitalRibbons(
        center: CGPoint,
        radius r: CGFloat,
        phase: CGFloat,
        alpha: CGFloat,
        frontHalf: Bool,
        in cg: CGContext
    ) {
        let rings: [(tilt: CGFloat, rx: CGFloat, ry: CGFloat, color: UIColor, speed: CGFloat)] = [
            (0.45, r * 1.42, r * 0.52, rainbowColors[1], 1.0),
            (-0.55, r * 1.48, r * 0.48, rainbowColors[2], -1.25),
            (1.18, r * 1.36, r * 0.46, rainbowColors[3], 1.45),
            (-1.12, r * 1.44, r * 0.44, rainbowColors[0], -0.9)
        ]

        cg.saveGState()
        cg.setLineCap(.round)
        cg.setLineWidth(2.6)

        for ring in rings {
            cg.saveGState()
            cg.translateBy(x: center.x, y: center.y)
            cg.rotate(by: ring.tilt + phase * 0.35 * ring.speed)

            let startAngle: CGFloat = frontHalf ? 0 : CGFloat.pi
            let endAngle: CGFloat = frontHalf ? CGFloat.pi : CGFloat.pi * 2
            let path = UIBezierPath()
            let steps = 16
            for step in 0...steps {
                let t = CGFloat(step) / CGFloat(steps)
                let a = startAngle + (endAngle - startAngle) * t
                let pt = CGPoint(x: cos(a) * ring.rx, y: sin(a) * ring.ry)
                if step == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            cg.setStrokeColor(ring.color.withAlphaComponent(alpha * (frontHalf ? 0.92 : 0.48)).cgColor)
            cg.addPath(path.cgPath)
            cg.strokePath()
            cg.restoreGState()
        }
        cg.restoreGState()
    }
}
