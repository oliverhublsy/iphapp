import SwiftUI
import UIKit

/// 1:1 对齐 XiaoO 主应用 OLED 深色与 iOS 26 液态玻璃色板
enum PhotoPalette {
    static let background = Color.black
    static let sectionCard = Color(red: 0.11, green: 0.118, blue: 0.15)      // #1C1E26
    static let innerCard = Color(red: 0.025, green: 0.028, blue: 0.036)     // #060709
    static let accentBlue = Color(red: 0.30, green: 0.51, blue: 0.99)       // #4D82FC
    static let labelGray = Color(red: 0.54, green: 0.56, blue: 0.62)        // #8A8F9E
    static let mutedBar = Color.white.opacity(0.18)

    static let green = Color(red: 0.20, green: 0.78, blue: 0.35)            // #34C759 直连 / 已备份
    static let amber = Color(red: 1.00, green: 0.62, blue: 0.04)            // #FF9F0A 超级管理员
    static let violet = Color(red: 0.75, green: 0.35, blue: 0.95)           // #BF5AF2 私密空间
    static let cyan = Color(red: 0.22, green: 0.74, blue: 0.97)             // #38BDF8 只读防删盾牌
    static let danger = Color(red: 1.00, green: 0.32, blue: 0.32)

    static let uiSectionCard = UIColor(red: 0.11, green: 0.118, blue: 0.15, alpha: 1.0)
    static let uiAccentBlue = UIColor(red: 0.30, green: 0.51, blue: 0.99, alpha: 1.0)
    static let uiViolet = UIColor(red: 0.75, green: 0.35, blue: 0.95, alpha: 1.0)
    static let uiAmber = UIColor(red: 1.00, green: 0.62, blue: 0.04, alpha: 1.0)
}

// MARK: - 液态玻璃卡片与胶囊修饰器
struct LiquidGlassCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 20
    var tint: Color? = nil
    var borderOpacity: Double = 0.20

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        (tint ?? PhotoPalette.sectionCard).opacity(tint == nil ? 0.52 : 0.26),
                                        Color(red: 0.07, green: 0.08, blue: 0.11).opacity(0.62)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    }
            }
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(borderOpacity * 1.35),
                                Color.white.opacity(borderOpacity * 0.45)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.85
                    )
            }
            .shadow(color: Color.black.opacity(0.45), radius: 16, x: 0, y: 8)
    }
}

struct LiquidGlassCapsuleModifier: ViewModifier {
    var tint: Color? = nil
    var borderColor: Color? = nil

    func body(content: Content) -> some View {
        content
            .background {
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay {
                        Capsule(style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        (tint ?? Color(red: 0.18, green: 0.20, blue: 0.26)).opacity(tint == nil ? 0.55 : 0.42),
                                        Color(red: 0.07, green: 0.08, blue: 0.11).opacity(0.62)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                    }
            }
            .overlay {
                Capsule(style: .continuous)
                    .stroke(borderColor ?? Color.white.opacity(0.24), lineWidth: 0.8)
            }
            .shadow(color: Color.black.opacity(0.42), radius: 12, x: 0, y: 5)
    }
}

extension View {
    func liquidGlassCard(cornerRadius: CGFloat = 20, tint: Color? = nil, borderOpacity: Double = 0.20) -> some View {
        modifier(LiquidGlassCardModifier(cornerRadius: cornerRadius, tint: tint, borderOpacity: borderOpacity))
    }

    func liquidGlassCapsule(tint: Color? = nil, borderColor: Color? = nil) -> some View {
        modifier(LiquidGlassCapsuleModifier(tint: tint, borderColor: borderColor))
    }
}

// MARK: - 通用背景光晕（对齐 OLED + 液态玻璃折射）
struct AmbientOLEDBackground: View {
    var accent: Color = PhotoPalette.accentBlue

    var body: some View {
        ZStack {
            PhotoPalette.background
            RadialGradient(
                colors: [accent.opacity(0.20), Color.clear],
                center: UnitPoint(x: 0.18, y: 0.06),
                startRadius: 10,
                endRadius: 320
            )
            RadialGradient(
                colors: [PhotoPalette.violet.opacity(0.14), Color.clear],
                center: UnitPoint(x: 0.88, y: 0.12),
                startRadius: 10,
                endRadius: 280
            )
            RadialGradient(
                colors: [PhotoPalette.accentBlue.opacity(0.08), Color.clear],
                center: UnitPoint(x: 0.5, y: 0.96),
                startRadius: 10,
                endRadius: 320
            )
        }
        .ignoresSafeArea()
    }
}

// MARK: - 成员头像圆环
struct AvatarCircleView: View {
    let name: String
    let hexColor: String
    var size: CGFloat = 34

    var body: some View {
        let letter = name.isEmpty ? "家" : String(name.prefix(1))
        let color = photoColor(fromHex: hexColor)
        Text(letter)
            .font(.system(size: size * 0.44, weight: .bold))
            .foregroundStyle(Color.white)
            .frame(width: size, height: size)
            .background(color)
            .clipShape(Circle())
            .overlay {
                Circle().stroke(Color.white.opacity(0.25), lineWidth: 0.7)
            }
            .shadow(color: color.opacity(0.35), radius: 5, x: 0, y: 2)
    }
}

// MARK: - 通用工具函数
func photoColor(fromHex hex: String) -> Color {
    let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: "#", with: "")
    guard cleaned.count == 6, let val = UInt64(cleaned, radix: 16) else {
        return PhotoPalette.accentBlue
    }
    let r = Double((val >> 16) & 0xFF) / 255.0
    let g = Double((val >> 8) & 0xFF) / 255.0
    let b = Double(val & 0xFF) / 255.0
    return Color(red: r, green: g, blue: b)
}

func photoUIColor(fromHex hex: String) -> UIColor {
    let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: "#", with: "")
    guard cleaned.count == 6, let val = UInt64(cleaned, radix: 16) else {
        return PhotoPalette.uiAccentBlue
    }
    let r = CGFloat((val >> 16) & 0xFF) / 255.0
    let g = CGFloat((val >> 8) & 0xFF) / 255.0
    let b = CGFloat(val & 0xFF) / 255.0
    return UIColor(red: r, green: g, blue: b, alpha: 1.0)
}

func photoFormatBytes(_ bytes: Int64) -> String {
    let b = Double(max(0, bytes))
    if b < 1024 { return "\(Int(b)) B" }
    if b < 1024 * 1024 { return String(format: "%.1f KB", b / 1024) }
    if b < 1024 * 1024 * 1024 { return String(format: "%.1f MB", b / (1024 * 1024)) }
    if b < 1024 * 1024 * 1024 * 1024 { return String(format: "%.2f GB", b / (1024 * 1024 * 1024)) }
    return String(format: "%.2f TB", b / (1024 * 1024 * 1024 * 1024))
}

func photoFormatDuration(_ seconds: Double) -> String {
    let total = max(0, Int(seconds.rounded()))
    let mins = total / 60
    let secs = total % 60
    return String(format: "%d:%02d", mins, secs)
}

func photoParseISODate(_ raw: String) -> Date? {
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if s.isEmpty { return nil }
    let isoFrac = ISO8601DateFormatter()
    isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let d = isoFrac.date(from: s) { return d }

    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime]
    if let d = iso.date(from: s) { return d }

    let fmts = ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd", "yyyy/MM/dd HH:mm:ss"]
    let df = DateFormatter()
    df.locale = Locale(identifier: "en_US_POSIX")
    for fmt in fmts {
        df.dateFormat = fmt
        if let d = df.date(from: s) { return d }
    }
    return nil
}

func photoDisplayDateString(_ raw: String) -> String {
    guard let date = photoParseISODate(raw) else { return raw }
    let df = DateFormatter()
    df.locale = Locale(identifier: "zh_CN")
    df.dateFormat = "yyyy年M月d日 HH:mm:ss"
    return df.string(from: date)
}

func photoMonthTitle(from raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.count >= 7 {
        let prefix = String(trimmed.prefix(7))
        let parts = prefix.split(separator: "-")
        if parts.count == 2, let y = Int(parts[0]), let m = Int(parts[1]) {
            return "\(y)年\(m)月"
        }
    }
    return "更早照片"
}

func photoYearTitle(from raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.count >= 4, let y = Int(trimmed.prefix(4)) {
        return "\(y) 年"
    }
    return "更早"
}
