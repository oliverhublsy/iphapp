import Foundation
import CoreHaptics
import CoreMotion
import QuartzCore
import UIKit

// MARK: - CoreHaptics 细腻物理震感引擎（不支持硬件或后台恢复时自动优雅降级）

final class PastureHapticEngine {
    static let shared = PastureHapticEngine()

    private var engine: CHHapticEngine?
    private let supportsHaptics: Bool
    private let fallbackLight = UIImpactFeedbackGenerator(style: .light)
    private let fallbackMedium = UIImpactFeedbackGenerator(style: .medium)
    private let fallbackHeavy = UIImpactFeedbackGenerator(style: .heavy)

    private init() {
        supportsHaptics = CHHapticEngine.capabilitiesForHardware().supportsHaptics
        prepareEngineIfNeeded()
    }

    private func prepareEngineIfNeeded() {
        guard supportsHaptics else { return }
        if engine != nil { return }
        do {
            let newEngine = try CHHapticEngine()
            newEngine.isAutoShutdownEnabled = true
            newEngine.resetHandler = { [weak self] in
                try? self?.engine?.start()
            }
            newEngine.stoppedHandler = { _ in }
            try newEngine.start()
            engine = newEngine
        } catch {
            engine = nil
        }
    }

    /// 小羊冲撞/重重落地时的低频闷震
    func playThud(intensity: Float = 0.85) {
        guard supportsHaptics else {
            fallbackHeavy.impactOccurred()
            return
        }
        prepareEngineIfNeeded()
        guard let engine else {
            fallbackHeavy.impactOccurred()
            return
        }
        let clamped = max(0.2, min(1.0, intensity))
        let events: [CHHapticEvent] = [
            CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: clamped),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.22)
                ],
                relativeTime: 0
            ),
            CHHapticEvent(
                eventType: .hapticContinuous,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: clamped * 0.55),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.14)
                ],
                relativeTime: 0.02,
                duration: 0.14
            )
        ]
        play(events: events, on: engine)
    }

    /// 小黑球弹跳/点击/劝架时的清脆 Q 弹双连震感
    func playBounce() {
        guard supportsHaptics else {
            fallbackMedium.impactOccurred()
            return
        }
        prepareEngineIfNeeded()
        guard let engine else {
            fallbackMedium.impactOccurred()
            return
        }
        let events: [CHHapticEvent] = [
            CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.72),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.78)
                ],
                relativeTime: 0
            ),
            CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.45),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.88)
                ],
                relativeTime: 0.09
            )
        ]
        play(events: events, on: engine)
    }

    /// 摇晃树冠/飘落樱花瓣时的细密沙沙震感
    func playLeafRustle() {
        guard supportsHaptics else {
            fallbackLight.impactOccurred()
            return
        }
        prepareEngineIfNeeded()
        guard let engine else {
            fallbackLight.impactOccurred()
            return
        }
        let events: [CHHapticEvent] = [
            CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.36),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.65)
                ],
                relativeTime: 0
            ),
            CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.28),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.55)
                ],
                relativeTime: 0.06
            ),
            CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.22),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.45)
                ],
                relativeTime: 0.13
            )
        ]
        play(events: events, on: engine)
    }

    /// 摇一摇手机触发「牧场大地震」的连续滚动闷震
    func playShakeRumble() {
        guard supportsHaptics else {
            fallbackHeavy.impactOccurred()
            return
        }
        prepareEngineIfNeeded()
        guard let engine else {
            fallbackHeavy.impactOccurred()
            return
        }
        let events: [CHHapticEvent] = [
            CHHapticEvent(
                eventType: .hapticContinuous,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.82),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.28)
                ],
                relativeTime: 0,
                duration: 0.28
            ),
            CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.68),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.50)
                ],
                relativeTime: 0.14
            ),
            CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.42),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.35)
                ],
                relativeTime: 0.26
            )
        ]
        play(events: events, on: engine)
    }

    private func play(events: [CHHapticEvent], on engine: CHHapticEngine) {
        do {
            try engine.start()
            let pattern = try CHHapticPattern(events: events, parameters: [])
            let player = try engine.makePlayer(with: pattern)
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            // 引擎在后台或被打断时静默忽略
        }
    }
}

// MARK: - CoreMotion 摇一摇 & 盒景轻倾视差传感器控制器

final class PastureMotionController {
    private let motionManager = CMMotionManager()
    private let motionQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "xiaoo.pasture.motion"
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .userInteractive
        return q
    }()
    private var lastShakeTime: CFTimeInterval = 0
    private var smoothedGX: CGFloat = 0
    private var smoothedGY: CGFloat = 0
    private var lastDispatchedGX: CGFloat = 0
    private var lastDispatchedGY: CGFloat = 0
    private var isRunning = false

    var onShake: ((CGPoint) -> Void)?
    var onTiltChanged: ((CGFloat, CGFloat) -> Void)?

    func start() {
        guard !isRunning, motionManager.isDeviceMotionAvailable else { return }
        isRunning = true
        motionManager.deviceMotionUpdateInterval = 1.0 / 30.0
        motionManager.startDeviceMotionUpdates(to: motionQueue) { [weak self] motion, _ in
            guard let self, let motion else { return }

            // 1. 低通平滑 + 死区过滤握持微倾，杜绝传感器噪声引起前景/地形层抽搐
            let rawGX = CGFloat(max(-1.0, min(1.0, motion.gravity.x)))
            let rawGY = CGFloat(max(-1.0, min(1.0, (motion.gravity.y + 0.65) * 1.4)))
            let alpha: CGFloat = 0.08
            self.smoothedGX += (rawGX - self.smoothedGX) * alpha
            self.smoothedGY += (rawGY - self.smoothedGY) * alpha

            if abs(self.smoothedGX - self.lastDispatchedGX) > 0.025 ||
               abs(self.smoothedGY - self.lastDispatchedGY) > 0.025 {
                let gxOut = self.smoothedGX
                let gyOut = self.smoothedGY
                self.lastDispatchedGX = gxOut
                self.lastDispatchedGY = gyOut
                DispatchQueue.main.async { [weak self] in
                    self?.onTiltChanged?(gxOut, gyOut)
                }
            }

            // 2. 摇一摇检测（瞬时用户加速度模长超过 1.85G 且间隔 > 0.7s）
            let ua = motion.userAcceleration
            let mag = sqrt(ua.x * ua.x + ua.y * ua.y + ua.z * ua.z)
            let now = CACurrentMediaTime()
            if mag > 1.85 && (now - self.lastShakeTime) > 0.70 {
                self.lastShakeTime = now
                let impulse = CGPoint(x: CGFloat(ua.x), y: CGFloat(-ua.y))
                DispatchQueue.main.async { [weak self] in
                    self?.onShake?(impulse)
                }
            }
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        motionManager.stopDeviceMotionUpdates()
    }

    deinit {
        stop()
    }
}
