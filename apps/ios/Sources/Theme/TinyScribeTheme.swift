import SwiftUI
import UIKit

// MARK: - 2.0 Warm Paper Visual System
//
// Warm paper canvas (#F5F1EC / #121110) + crisp white/charcoal cards (#FFFFFF / #1D1B19)
// with subtle warm borders and ultra-light paper elevation + single high-recognition
// vermilion accent (#E0463A / #FF564A). No gradients, no rainbow pills, no cold gray fog.

enum TSTheme {
    private static func dyn(_ light: UInt32, _ dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        Color(UIColor { t in
            t.userInterfaceStyle == .dark
                ? UIColor(tsHex: dark, alpha: darkAlpha)
                : UIColor(tsHex: light, alpha: lightAlpha)
        })
    }

    // MARK: Warm Paper Surfaces
    /// 主画布：浅色温润暖纸 #F5F1EC，深色暖炭黑 #121110
    static let canvas          = dyn(0xF5F1EC, 0x121110)
    /// 详情页阅读画布：浅色柔和暖纸白 #FAF8F5，深色暖炭黑 #121110
    static let readingCanvas   = dyn(0xFAF8F5, 0x121110)
    /// 卡片表面：浅色纯白 #FFFFFF，深色暖炭卡片 #1D1B19
    static let surface         = dyn(0xFFFFFF, 0x1D1B19)
    /// 浮层/弹出表面：浅色纯白 #FFFFFF，深色 #282522
    static let surfaceElevated = dyn(0xFFFFFF, 0x282522)
    /// 轻填充（胶囊、搜索框、次级底）：浅色暖石 #ECE6DF，深色 #2A2724
    static let fill            = dyn(0xECE6DF, 0x2A2724)

    /// 卡片柔和暖灰描边：浅色 rgba(44,36,28,0.08)，深色 rgba(255,248,240,0.09)
    static let cardBorder = Color(UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(red: 255 / 255, green: 248 / 255, blue: 240 / 255, alpha: 0.09)
            : UIColor(red: 44 / 255, green: 36 / 255, blue: 28 / 255, alpha: 0.08)
    })

    /// 分割线：暖调发丝线
    static let separator = Color(UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(red: 255 / 255, green: 248 / 255, blue: 240 / 255, alpha: 0.12)
            : UIColor(red: 44 / 255, green: 36 / 255, blue: 28 / 255, alpha: 0.10)
    })

    /// 纸感卡片极轻投影色（仅浅色模式生效）
    static let paperShadowColor = Color(red: 44 / 255, green: 36 / 255, blue: 28 / 255).opacity(0.05)

    // MARK: Warm Ink Text Hierarchy
    /// 主文字：浅色暖炭墨 #1C1917，深色暖纸白 #F5F2EE
    static let inkPrimary    = dyn(0x1C1917, 0xF5F2EE)
    /// 次级文字：浅色暖灰 #78716C，深色暖石灰 #A8A29E
    static let inkSecondary  = dyn(0x78716C, 0xA8A29E)
    /// 三级文字：浅色 #A8A29E，深色 #78716C
    static let inkTertiary   = dyn(0xA8A29E, 0x78716C)
    /// 四级文字/禁用态：浅色 #D6D3D1，深色 #44403C
    static let inkQuaternary = dyn(0xD6D3D1, 0x44403C)

    // MARK: Single High-Recognition Accent (Warm Vermilion)
    /// 录音与主强调朱红：浅色 #E0463A，深色 #FF564A
    static let record     = dyn(0xE0463A, 0xFF564A)
    /// 2.0 统一主强调色（与朱红同源，消除冷色割裂感）
    static let accent     = dyn(0xE0463A, 0xFF564A)
    static let accentSoft = Color(UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(tsHex: 0xFF564A, alpha: 0.16)
            : UIColor(tsHex: 0xE0463A, alpha: 0.10)
    })
    static let recordSoft = accentSoft
    /// 删除等破坏性操作
    static let destructive = dyn(0xD9382C, 0xFF453A)

    // MARK: 2.0 Semantic Aliases
    static var canvasBackground: Color { canvas }
    static var background: Color { canvas }
    static var cardBackground: Color { surface }
    static var primaryAccent: Color { record }

    // MARK: Speaker Dots (low saturation, 6pt dots only)
    static let speakerDots: [Color] = [
        dyn(0xC98B7B, 0xD9A294), // 陶土
        dyn(0x7F9BBF, 0x9DB4D2), // 灰蓝
        dyn(0x8FA98C, 0xA8BFA5), // 鼠尾草
        dyn(0xB9A06E, 0xCDB78A), // 麦秆
        dyn(0xA08FB5, 0xB6A8C8), // 灰紫
        dyn(0x7FA8A3, 0x9BBFBA), // 灰青
    ]

    /// 说话人圆点颜色，超过 6 人循环使用。
    static func speakerDot(at index: Int) -> Color {
        let count = speakerDots.count
        return speakerDots[((index % count) + count) % count]
    }

    // MARK: Radii (12 / 16 / 22)
    static let radiusSmall: CGFloat = 12
    static let radiusMedium: CGFloat = 16
    static let radiusLarge: CGFloat = 22

    // MARK: Spacing
    static let pageMargin: CGFloat = 20
    static let cardPadding: CGFloat = 16
    static let cardGap: CGFloat = 12

    // MARK: Floating Layer Shadow (only for floating layers)
    static let floatingShadowOpacity: Double = 0.08
    static let floatingShadowRadius: CGFloat = 16
    static let floatingShadowY: CGFloat = 6

    // MARK: - Compatibility Aliases (legacy 1.4.x / 1.5.x names)

    /// legacy → `record`
    static var recordRed: Color { record }
    /// legacy → `record`
    static var recordRedBright: Color { record }
    /// legacy → `accent`
    static var aiIndigo: Color { accent }
    /// legacy → `accent`
    static var aiViolet: Color { accent }
    /// legacy → neutral `inkSecondary`
    static var privacyGreen: Color { inkSecondary }
    /// legacy → neutral `inkTertiary`
    static var warmAmber: Color { inkTertiary }
    /// legacy → neutral `inkTertiary`
    static var amberAccent: Color { inkTertiary }
    /// legacy → `surface`
    static var surfaceBottom: Color { surface }
    /// legacy → `fill`
    static var surfaceSecondary: Color { fill }
    /// legacy → `cardBorder`
    static var border: Color { cardBorder }
    /// legacy → `readingCanvas`
    static var studioCanvas: Color { readingCanvas }
    /// legacy → `surface`
    static var studioCard: Color { surface }
    /// legacy → `cardBorder`
    static var studioBorder: Color { cardBorder }
    /// legacy → `speakerDots`
    static var speakerPalette: [Color] { speakerDots }

    /// legacy gradient → solid `record`
    static var recordGradient: LinearGradient {
        LinearGradient(colors: [record, record], startPoint: .top, endPoint: .bottom)
    }

    /// legacy gradient → solid `accent`
    static var aiGradient: LinearGradient {
        LinearGradient(colors: [accent, accent], startPoint: .top, endPoint: .bottom)
    }

    /// legacy gradient → solid `surface`
    static var cardSurfaceGradient: LinearGradient {
        LinearGradient(colors: [surface, surface], startPoint: .top, endPoint: .bottom)
    }
}

// MARK: - Design Token Shorthands (2.0 Cross-Track Compatibility)

enum TSColor {
    static var canvasBackground: Color { TSTheme.canvas }
    static var background: Color { TSTheme.canvas }
    static var readingCanvas: Color { TSTheme.readingCanvas }
    static var surface: Color { TSTheme.surface }
    static var cardBackground: Color { TSTheme.surface }
    static var surfaceElevated: Color { TSTheme.surfaceElevated }
    static var fill: Color { TSTheme.fill }
    static var cardBorder: Color { TSTheme.cardBorder }
    static var separator: Color { TSTheme.separator }
    static var inkPrimary: Color { TSTheme.inkPrimary }
    static var inkSecondary: Color { TSTheme.inkSecondary }
    static var inkTertiary: Color { TSTheme.inkTertiary }
    static var inkQuaternary: Color { TSTheme.inkQuaternary }
    static var record: Color { TSTheme.record }
    static var accent: Color { TSTheme.accent }
    static var accentSoft: Color { TSTheme.accentSoft }
    static var destructive: Color { TSTheme.destructive }
}

enum TSFont {
    static let pageTitle: Font = .system(size: 28, weight: .bold)
    static let sectionTitle: Font = .system(size: 17, weight: .semibold)
    static let cardTitle: Font = .system(size: 16, weight: .semibold)
    static let body: Font = .system(size: 15, weight: .regular)
    static let readingBody: Font = .system(size: 16, weight: .regular)
    static let caption: Font = .system(size: 13, weight: .regular)
    static let micro: Font = .system(size: 11, weight: .medium)
}

enum TSSpacing {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 20
    static let xxl: CGFloat = 28
    static let pageMargin: CGFloat = TSTheme.pageMargin
    static let cardPadding: CGFloat = TSTheme.cardPadding
    static let cardGap: CGFloat = TSTheme.cardGap
}

extension UIColor {
    fileprivate convenience init(tsHex hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}

// MARK: - Paper Card Modifier (2.0)

struct TSPaperCardModifier: ViewModifier {
    var cornerRadius: CGFloat = TSTheme.radiusMedium
    var padding: CGFloat = TSTheme.cardPadding

    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(TSTheme.surface, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(TSTheme.cardBorder, lineWidth: 0.6)
            )
            .shadow(
                color: scheme == .dark ? .clear : TSTheme.paperShadowColor,
                radius: 6,
                x: 0,
                y: 2
            )
    }
}

// MARK: - Card Modifier (upgraded to 2.0 warm paper layering)

struct TSCardModifier: ViewModifier {
    var cornerRadius: CGFloat = TSTheme.radiusMedium
    var padding: CGFloat = TSTheme.cardPadding
    /// legacy: colored borders are no longer drawn; kept for source compatibility.
    var accentBorder: Color? = nil

    func body(content: Content) -> some View {
        content.modifier(TSPaperCardModifier(cornerRadius: cornerRadius, padding: padding))
    }
}

extension View {
    /// 2.0 暖纸卡片：暖白/深炭表面 + 柔和暖灰描边 + 浅色极轻纸感投影。
    func tsPaperCard(
        cornerRadius: CGFloat = TSTheme.radiusMedium,
        padding: CGFloat = TSTheme.cardPadding
    ) -> some View {
        modifier(TSPaperCardModifier(cornerRadius: cornerRadius, padding: padding))
    }

    func tsCardStyle(
        cornerRadius: CGFloat = TSTheme.radiusMedium,
        padding: CGFloat = TSTheme.cardPadding,
        accentBorder: Color? = nil
    ) -> some View {
        modifier(TSCardModifier(cornerRadius: cornerRadius, padding: padding, accentBorder: accentBorder))
    }

    /// 规范卡片（与 tsPaperCard 对齐）。
    func tsSurfaceCard(
        cornerRadius: CGFloat = TSTheme.radiusMedium,
        padding: CGFloat = TSTheme.cardPadding
    ) -> some View {
        modifier(TSPaperCardModifier(cornerRadius: cornerRadius, padding: padding))
    }

    /// 悬浮层（底部操作栏、气泡、菜单）专用的轻投影；深色模式不投影。
    func tsFloatingShadow() -> some View {
        modifier(TSFloatingShadowModifier())
    }
}

private struct TSFloatingShadowModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content.shadow(
            color: scheme == .dark ? .clear : Color(red: 44 / 255, green: 36 / 255, blue: 28 / 255).opacity(TSTheme.floatingShadowOpacity),
            radius: TSTheme.floatingShadowRadius,
            x: 0,
            y: TSTheme.floatingShadowY
        )
    }
}

// MARK: - Badge Pill (neutral warm stone)

struct TSBadge: View {
    let text: String
    var systemImage: String? = nil
    /// legacy parameter: badges remain calm neutral warm stone.
    var tint: Color = TSTheme.inkSecondary

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 10, weight: .medium))
            }
            Text(text)
                .font(.caption2.weight(.medium))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .foregroundStyle(TSTheme.inkSecondary)
        .background(TSTheme.fill, in: Capsule())
    }
}

// MARK: - Primary Button Style (solid vermilion / warm ink)

struct TSGradientButtonStyle: ButtonStyle {
    var gradient: LinearGradient = TSTheme.aiGradient
    var cornerRadius: CGFloat = TSTheme.radiusSmall
    /// Solid fill override. When nil, derived from `gradient`.
    var fill: Color? = nil

    private var resolvedFill: Color {
        if let fill { return fill }
        return String(reflecting: gradient) == String(reflecting: TSTheme.recordGradient) ? TSTheme.record : TSTheme.accent
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(resolvedFill)
            )
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1.0)
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// 2.0 主按钮：单一高识别朱红纯色。
struct TSPrimaryButtonStyle: ButtonStyle {
    var fill: Color = TSTheme.record
    var cornerRadius: CGFloat = TSTheme.radiusSmall

    func makeBody(configuration: Configuration) -> some View {
        TSGradientButtonStyle(cornerRadius: cornerRadius, fill: fill).makeBody(configuration: configuration)
    }
}

// MARK: - Haptics

enum TSHaptics {
    @MainActor
    static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        let generator = UIImpactFeedbackGenerator(style: style)
        generator.impactOccurred()
    }

    @MainActor
    static func notify(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(type)
    }

    /// 选择变化触感（分段切换、波形跨过整分钟）。
    @MainActor
    static func select() {
        let generator = UISelectionFeedbackGenerator()
        generator.selectionChanged()
    }
}

// MARK: - Dock Visibility Preference

struct TSHideDockPreferenceKey: PreferenceKey {
    static var defaultValue: Bool = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}
