import Foundation
import AVFoundation
import os
import SwiftUI

/// 纯代码离线实时合成的牧场环境白噪音引擎（零音频素材体积、默认关闭、不打断网易云音乐）
/// - 雨天 / 雷暴：柔和粉红噪音雨声 + 细密雨点滴答 + 雷暴偶发低频远雷
/// - 晴天 / 多云 / 雾 / 雪：潺潺溪水调制声 + 柔和微风沙沙声
final class PastureAmbientAudioEngine: ObservableObject {
    @Published var isEnabled: Bool = false {
        didSet {
            if isEnabled {
                startAudio()
            } else {
                stopAudio()
            }
        }
    }

    @Published var volume: Float = 0.45 {
        didSet {
            let clamped = max(0.05, min(1.0, volume))
            synthState.setVolume(clamped)
        }
    }

    private var audioEngine: AVAudioEngine?
    private var sourceNode: AVAudioSourceNode?
    private let synthState = AmbientSynthState()

    var currentModeLabel: String {
        switch synthState.currentKind {
        case .rain: return "雨滴沙沙"
        case .thunderstorm: return "雷雨轰鸣"
        case .snow: return "静谧雪风"
        default: return "微风溪水"
        }
    }

    func updateWeather(_ kind: WeatherKind) {
        synthState.setWeatherKind(kind)
        objectWillChange.send()
    }

    func toggle() {
        isEnabled.toggle()
    }

    private func startAudio() {
        stopAudio()

        do {
            let session = AVAudioSession.sharedInstance()
            // 使用 .ambient + .mixWithOthers：完全不打断网易云音乐，且尊重静音键
            try session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
        } catch {
            return
        }

        let engine = AVAudioEngine()
        let outputFormat = engine.outputNode.inputFormat(forBus: 0)
        let sampleRate = outputFormat.sampleRate > 0 ? outputFormat.sampleRate : 44_100
        let channelCount = max(1, min(2, Int(outputFormat.channelCount)))
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: AVAudioChannelCount(channelCount)) else {
            return
        }

        synthState.setVolume(volume)
        let state = synthState

        let node = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            let ablPointer = UnsafeMutableAudioBufferListPointer(audioBufferList)
            let dt = Float(1.0 / sampleRate)

            for frame in 0..<Int(frameCount) {
                let (leftSample, rightSample) = state.nextStereoSample(dt: dt)
                if ablPointer.count >= 2 {
                    if let lBuf = ablPointer[0].mData?.assumingMemoryBound(to: Float.self) {
                        lBuf[frame] = leftSample
                    }
                    if let rBuf = ablPointer[1].mData?.assumingMemoryBound(to: Float.self) {
                        rBuf[frame] = rightSample
                    }
                } else if let mono = ablPointer.first?.mData?.assumingMemoryBound(to: Float.self) {
                    mono[frame] = (leftSample + rightSample) * 0.5
                }
            }
            return noErr
        }

        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)

        do {
            try engine.start()
            audioEngine = engine
            sourceNode = node
        } catch {
            engine.stop()
            isEnabled = false
        }
    }

    private func stopAudio() {
        audioEngine?.stop()
        if let node = sourceNode {
            audioEngine?.detach(node)
        }
        sourceNode = nil
        audioEngine = nil
    }

    deinit {
        stopAudio()
    }
}

/// 音频渲染线程安全的轻量 DSP 合成状态（使用 iOS 16+ 原生 OSAllocatedUnfairLock，无内存分配、零并发警告）
private final class AmbientSynthState: @unchecked Sendable {
    private struct SharedParams {
        var weatherKind: WeatherKind = .clearDay
        var targetVolume: Float = 0.45
    }

    private let sharedParams = OSAllocatedUnfairLock(initialState: SharedParams())

    // 音频线程内部滤波状态（无需加锁，仅在音频回调访问）
    private var rngState: UInt32 = 0x1357_9BDF
    private var b0: Float = 0
    private var b1: Float = 0
    private var b2: Float = 0
    private var lowpassL: Float = 0
    private var lowpassR: Float = 0
    private var streamLP: Float = 0
    private var thunderLP: Float = 0
    private var thunderEnv: Float = 0
    private var nextThunderSec: Float = 6.0
    private var timeSec: Float = 0
    private var smoothedVolume: Float = 0

    var currentKind: WeatherKind {
        sharedParams.withLock { $0.weatherKind }
    }

    func setWeatherKind(_ kind: WeatherKind) {
        sharedParams.withLock { $0.weatherKind = kind }
    }

    func setVolume(_ vol: Float) {
        sharedParams.withLock { $0.targetVolume = vol }
    }

    @inline(__always)
    private func nextWhite() -> Float {
        // Xorshift32 极速无锁随机数
        var x = rngState
        x ^= x << 13
        x ^= x >> 17
        x ^= x << 5
        rngState = x
        return (Float(x & 0x00FF_FFFF) / Float(0x0080_0000)) - 1.0
    }

    func nextStereoSample(dt: Float) -> (Float, Float) {
        let params = sharedParams.withLock { $0 }
        let kind = params.weatherKind
        let vol = params.targetVolume

        timeSec += dt
        smoothedVolume += (vol - smoothedVolume) * min(1.0, dt * 6.0)

        let white = nextWhite()
        // Paul Kellet 近似粉红噪音滤波（温暖柔和不刺耳）
        b0 = 0.99765 * b0 + white * 0.0990460
        b1 = 0.96300 * b1 + white * 0.2965164
        b2 = 0.57000 * b2 + white * 1.0526913
        let pink = (b0 + b1 + b2 + white * 0.1848) * 0.14

        var outL: Float = 0
        var outR: Float = 0

        switch kind {
        case .rain, .thunderstorm:
            // 绵密雨幕底噪 + 轻柔空间立体声差
            let rainL = lowpassL + 0.14 * (pink - lowpassL)
            lowpassL = rainL
            let white2 = nextWhite()
            let rainR = lowpassR + 0.14 * ((pink * 0.8 + white2 * 0.08) - lowpassR)
            lowpassR = rainR

            // 偶发清脆小雨滴
            let drop: Float = (abs(white2) > 0.9965) ? (white2 * 0.24) : 0
            outL = rainL * 0.85 + drop
            outR = rainR * 0.85 - drop * 0.7

            if kind == .thunderstorm {
                nextThunderSec -= dt
                if nextThunderSec <= 0 {
                    thunderEnv = 0.75
                    nextThunderSec = 7.0 + abs(white) * 9.0
                }
                if thunderEnv > 0.001 {
                    thunderEnv *= (1.0 - dt * 0.45)
                    thunderLP += 0.008 * (white - thunderLP)
                    let rumble = thunderLP * thunderEnv * 2.8
                    outL += rumble
                    outR += rumble * 0.92
                }
            }

        case .snow:
            // 极安静的冷风拂雪声（低通柔和起伏）
            let windMod: Float = 0.55 + 0.45 * sinf(timeSec * 0.45)
            lowpassL += 0.035 * (pink - lowpassL)
            lowpassR += 0.030 * (pink - lowpassR)
            outL = lowpassL * windMod * 0.65
            outR = lowpassR * (1.1 - windMod * 0.4) * 0.65

        default:
            // 晴天 / 多云 / 雾：柔和微风 + 潺潺小溪流水声
            let breezeMod: Float = 0.55 + 0.45 * sinf(timeSec * 0.38)
            lowpassL += 0.045 * (pink - lowpassL)
            lowpassR += 0.040 * (pink - lowpassR)

            // 小溪冒泡流淌感（带频段调制）
            let brookMod: Float = 0.5 + 0.5 * sinf(timeSec * 2.7 + sinf(timeSec * 1.1))
            streamLP += 0.16 * ((white * 0.11) - streamLP)
            let brook = streamLP * brookMod * 0.55

            outL = lowpassL * breezeMod * 0.62 + brook * 0.9
            outR = lowpassR * (1.05 - breezeMod * 0.3) * 0.62 + brook * 0.55
        }

        let gain = smoothedVolume * 0.55
        return (
            max(-0.95, min(0.95, outL * gain)),
            max(-0.95, min(0.95, outR * gain))
        )
    }
}
