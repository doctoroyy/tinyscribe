import SwiftUI
import UIKit

// MARK: - 90 / 8 / 2 Visual System (1.5.0 redesign)
//
// 90% neutral surfaces, 8% four-level ink grays, 2% accents:
// record red (recording only) + ink blue (selection / AI / playback progress).
// No gradients, no colored borders, no colored shadows.

enum TSTheme {
    private static func dyn(_ light: UInt32, _ dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        Color(UIColor { t in
            t.userInterfaceStyle == .dark
                ? UIColor(tsHex: dark, alpha: darkAlpha)
                : UIColor(tsHex: light, alpha: lightAlpha)
        })
    }

    // MARK: 90% Neutral
    static let canvas          = dyn(0xF7F7F8, 0x000000)
    static let readingCanvas   = dyn(0xFFFFFF, 0x000000)   // 详情页阅读区
    static let surface         = dyn(0xFFFFFF, 0x1C1C1E)
    static let surfaceElevated = dyn(0xFFFFFF, 0x2C2C2E)
    static let fill            = dyn(0xEFEFF1, 0x2C2C2E)
    static let separator       = Color(UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(red: 84 / 255, green: 84 / 255, blue: 88 / 255, alpha: 0.60)
            : UIColor(red: 60 / 255, green: 60 / 255, blue: 67 / 255, alpha: 0.18)
    })

    // MARK: 8% Ink
    static let inkPrimary    = dyn(0x111113, 0xF5F5F7)
    static let inkSecondary  = dyn(0x5C5C63, 0xA1A1A8)
    static let inkTertiary   = dyn(0x8A8A91, 0x6E6E76)
    static let inkQuaternary = dyn(0xB8B8BE, 0x48484F)

    // MARK: 2% Accent
    static let record     = dyn(0xFF3B30, 0xFF453A)
    static let accent     = dyn(0x2F4A7A, 0x8FA8D6)
    static let accentSoft = Color(UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(tsHex: 0x8FA8D6, alpha: 0.18)
            : UIColor(tsHex: 0x2F4A7A, alpha: 0.10)
    })
    /// 仅删除操作文字，沿用系统语义。
    static let destructive = dyn(0xFF3B30, 0xFF453A)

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

    // MARK: - Compatibility Aliases (legacy 1.4.x names)
    // TODO(redesign-cleanup): remove once all call sites migrate to the new tokens.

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
    /// legacy → `separator`
    static var border: Color { separator }
    /// legacy → `readingCanvas` (recording stage now shares the global canvas)
    static var studioCanvas: Color { readingCanvas }
    /// legacy → `surface`
    static var studioCard: Color { surface }
    /// legacy → `separator`
    static var studioBorder: Color { separator }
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

// MARK: - Card Modifier

struct TSCardModifier: ViewModifier {
    var cornerRadius: CGFloat = TSTheme.radiusMedium
    var padding: CGFloat = TSTheme.cardPadding
    /// legacy: colored borders are no longer drawn; kept for source compatibility.
    var accentBorder: Color? = nil

    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(TSTheme.surface, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(TSTheme.separator, lineWidth: scheme == .dark ? 0.5 : 0)
            )
    }
}

extension View {
    func tsCardStyle(
        cornerRadius: CGFloat = TSTheme.radiusMedium,
        padding: CGFloat = TSTheme.cardPadding,
        accentBorder: Color? = nil
    ) -> some View {
        modifier(TSCardModifier(cornerRadius: cornerRadius, padding: padding, accentBorder: accentBorder))
    }

    /// 新规范卡片：纯色 surface，深色模式 0.5pt 中性描边，无阴影。
    func tsSurfaceCard(
        cornerRadius: CGFloat = TSTheme.radiusMedium,
        padding: CGFloat = TSTheme.cardPadding
    ) -> some View {
        modifier(TSCardModifier(cornerRadius: cornerRadius, padding: padding))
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
            color: scheme == .dark ? .clear : .black.opacity(TSTheme.floatingShadowOpacity),
            radius: TSTheme.floatingShadowRadius,
            x: 0,
            y: TSTheme.floatingShadowY
        )
    }
}

// MARK: - Badge Pill (neutral)

struct TSBadge: View {
    let text: String
    var systemImage: String? = nil
    /// legacy parameter: badges are always neutral now.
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

// MARK: - Primary Button Style (solid, legacy name kept)

struct TSGradientButtonStyle: ButtonStyle {
    /// legacy parameter: `recordGradient` renders a solid record-red button, anything else solid ink blue.
    var gradient: LinearGradient = TSTheme.aiGradient
    var cornerRadius: CGFloat = TSTheme.radiusSmall
    /// Solid fill override. When nil, derived from `gradient`.
    var fill: Color? = nil

    private var resolvedFill: Color {
        if let fill { return fill }
        // LinearGradient 不遵循 Equatable，用反射比较其内部描述来识别旧的录音渐变。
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

/// 新规范主按钮：墨蓝纯色。
struct TSPrimaryButtonStyle: ButtonStyle {
    var fill: Color = TSTheme.accent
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
