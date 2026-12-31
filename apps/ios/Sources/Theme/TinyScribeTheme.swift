import SwiftUI
import UIKit

enum TSTheme {
    // MARK: - Adaptive Surfaces
    static let canvas = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.055, green: 0.059, blue: 0.071, alpha: 1) // #0E0F12
            : UIColor(red: 0.969, green: 0.965, blue: 0.949, alpha: 1) // #F7F6F2
    })

    static let surface = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.094, green: 0.102, blue: 0.122, alpha: 1) // #181A1F
            : UIColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1)       // #FFFFFF
    })

    static let surfaceBottom = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.078, green: 0.086, blue: 0.102, alpha: 1) // #14161A
            : UIColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1)       // #FFFFFF
    })

    static let surfaceSecondary = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.137, green: 0.149, blue: 0.180, alpha: 1) // #23262E
            : UIColor(red: 0.945, green: 0.937, blue: 0.914, alpha: 1) // #F1EFE9
    })

    static let border = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(white: 1.0, alpha: 0.09)
            : UIColor(red: 0.910, green: 0.898, blue: 0.867, alpha: 1) // #E8E5DD
    })

    // MARK: - Adaptive Typography
    static let inkPrimary = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.961, green: 0.961, blue: 0.969, alpha: 1) // #F5F5F7
            : UIColor(red: 0.086, green: 0.086, blue: 0.094, alpha: 1) // #161618
    })

    static let inkSecondary = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.604, green: 0.612, blue: 0.651, alpha: 1) // #9A9CA6
            : UIColor(red: 0.420, green: 0.408, blue: 0.376, alpha: 1) // #6B6860
    })

    static let inkTertiary = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.408, green: 0.420, blue: 0.463, alpha: 1) // #686B76
            : UIColor(red: 0.620, green: 0.604, blue: 0.565, alpha: 1) // #9E9A90
    })

    // MARK: - Brand Accents
    static let recordRed = Color(red: 0.898, green: 0.224, blue: 0.208)       // #E53935
    static let recordRedBright = Color(red: 1.0, green: 0.310, blue: 0.271)   // #FF4F45
    static let aiIndigo = Color(red: 0.357, green: 0.361, blue: 0.902)        // #5B5CE6
    static let aiViolet = Color(red: 0.486, green: 0.361, blue: 1.0)          // #7C5CFF
    static let privacyGreen = Color(red: 0.086, green: 0.639, blue: 0.290)    // #16A34A
    static let warmAmber = Color(red: 0.918, green: 0.549, blue: 0.118)       // #EA8C1E

    // MARK: - Studio Recording Stage (Always Deep Studio)
    static let studioCanvas = Color(red: 0.059, green: 0.067, blue: 0.086)    // #0F1116
    static let studioCard = Color(red: 0.098, green: 0.110, blue: 0.141)      // #191C24
    static let studioBorder = Color.white.opacity(0.10)

    // MARK: - Gradients
    static var recordGradient: LinearGradient {
        LinearGradient(
            colors: [recordRedBright, recordRed],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static var aiGradient: LinearGradient {
        LinearGradient(
            colors: [aiIndigo, aiViolet],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static var cardSurfaceGradient: LinearGradient {
        LinearGradient(
            colors: [surface, surfaceBottom],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    // MARK: - Speaker Palette (6 curated tones)
    static let speakerPalette: [Color] = [
        Color(red: 0.898, green: 0.420, blue: 0.220), // Terracotta
        Color(red: 0.231, green: 0.510, blue: 0.965), // Cobalt
        Color(red: 0.545, green: 0.361, blue: 0.965), // Violet
        Color(red: 0.063, green: 0.725, blue: 0.506), // Emerald
        Color(red: 0.925, green: 0.282, blue: 0.600), // Rose
        Color(red: 0.024, green: 0.714, blue: 0.831), // Cyan
    ]

    // MARK: - Radii
    static let radiusSmall: CGFloat = 14
    static let radiusMedium: CGFloat = 18
    static let radiusLarge: CGFloat = 22
}

// MARK: - Card Modifier

struct TSCardModifier: ViewModifier {
    var cornerRadius: CGFloat = TSTheme.radiusMedium
    var padding: CGFloat = 16
    var accentBorder: Color? = nil

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(TSTheme.cardSurfaceGradient)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(accentBorder ?? TSTheme.border, lineWidth: accentBorder == nil ? 0.8 : 1.2)
            )
            .shadow(
                color: colorScheme == .dark ? .black.opacity(0.28) : Color.black.opacity(0.045),
                radius: colorScheme == .dark ? 10 : 8,
                x: 0,
                y: colorScheme == .dark ? 4 : 3
            )
    }
}

extension View {
    func tsCardStyle(
        cornerRadius: CGFloat = TSTheme.radiusMedium,
        padding: CGFloat = 16,
        accentBorder: Color? = nil
    ) -> some View {
        modifier(TSCardModifier(cornerRadius: cornerRadius, padding: padding, accentBorder: accentBorder))
    }
}

// MARK: - Badge Pill

struct TSBadge: View {
    let text: String
    var systemImage: String? = nil
    var tint: Color = TSTheme.aiIndigo

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 10, weight: .semibold))
            }
            Text(text)
                .font(.caption2.weight(.semibold))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .foregroundStyle(tint)
        .background(tint.opacity(0.13), in: Capsule())
    }
}

// MARK: - Primary Gradient Button Style

struct TSGradientButtonStyle: ButtonStyle {
    var gradient: LinearGradient = TSTheme.aiGradient
    var cornerRadius: CGFloat = 14

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(gradient)
            )
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .opacity(configuration.isPressed ? 0.92 : 1.0)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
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
}

// MARK: - Dock Visibility Preference

struct TSHideDockPreferenceKey: PreferenceKey {
    static var defaultValue: Bool = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}
