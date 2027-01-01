// Rune Weaver iOS — Restrained monochrome Liquid Glass design system.

import SwiftUI

/// Single-sourced color tokens matching the approved iOS/iPadOS mockup.
enum RWColors {
    static let bgMain = Color(red: 0x0C / 255, green: 0x0C / 255, blue: 0x0F / 255)
    static let bgPanel = Color(red: 0x12 / 255, green: 0x12 / 255, blue: 0x16 / 255)
    static let bgCard = Color(red: 0x15 / 255, green: 0x15 / 255, blue: 0x19 / 255)
    static let bgSurface = Color(red: 0x1E / 255, green: 0x1E / 255, blue: 0x24 / 255)
    static let bgSurfaceHi = Color(red: 0x25 / 255, green: 0x25 / 255, blue: 0x2D / 255)

    static let hairline = Color.white.opacity(0.08)
    static let hairlineHi = Color.white.opacity(0.14)

    static let textPrimary = Color(red: 0xF5 / 255, green: 0xF5 / 255, blue: 0xF7 / 255)
    static let textSecondary = Color(red: 0x9A / 255, green: 0x9A / 255, blue: 0xA6 / 255)
    static let textTertiary = Color(red: 0x68 / 255, green: 0x68 / 255, blue: 0x74 / 255)

    /// Single muted violet brand tint for active controls, outbound chat, and Voice/Send.
    static let accentViolet = Color(red: 0x7C / 255, green: 0x6E / 255, blue: 0xE6 / 255)
    /// Calm sage-emerald reserved for the primary Approve Once button.
    static let approveGreen = Color(red: 0x2A / 255, green: 0x7A / 255, blue: 0x5B / 255)
    static let approveText = Color(red: 0xF0 / 255, green: 0xFD / 255, blue: 0xF7 / 255)

    /// Subtle 3px leading-edge group accent stripes on Home cards.
    static let stripeAction = Color(red: 0xD9 / 255, green: 0x9B / 255, blue: 0x3E / 255).opacity(0.78)
    static let stripeBriefing = Color(red: 0x8B / 255, green: 0x7C / 255, blue: 0xF6 / 255).opacity(0.78)
    static let stripeActivity = Color(red: 0x5C / 255, green: 0x9E / 255, blue: 0xB8 / 255).opacity(0.75)

    /// Whisper-quiet 6px semantic dots and unread count badge.
    static let dotGreen = Color(red: 0x30 / 255, green: 0xD1 / 255, blue: 0x58 / 255)
    static let dotAmber = Color(red: 0xFF / 255, green: 0x9F / 255, blue: 0x0A / 255)
    static let dotRed = Color(red: 0xFF / 255, green: 0x45 / 255, blue: 0x3A / 255)
}

enum RWSpaceColors {
    static func color(for token: String) -> Color {
        switch token.lowercased() {
        case "purple": RWColors.accentViolet
        case "teal": RWColors.approveGreen
        case "sky": RWColors.stripeActivity
        case "amber": RWColors.dotAmber
        case "green": RWColors.dotGreen
        default: RWColors.accentViolet
        }
    }
}

/// Shared card chrome with optional 3px leading-edge accent stripe.
struct RWCardModifier: ViewModifier {
    let accentStripe: Color?
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        content
            .background(RWColors.bgCard)
            .overlay(alignment: .leading) {
                if let accentStripe {
                    accentStripe
                        .frame(width: 3)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(RWColors.hairline, lineWidth: 1)
            )
    }
}

/// Single-sourced Liquid Glass wrapper for floating bars and rails.
struct RWLiquidGlassModifier: ViewModifier {
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        content
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(RWColors.hairlineHi, lineWidth: 0.75)
            )
    }
}

extension View {
    func rwCard(accentStripe: Color? = nil, cornerRadius: CGFloat = 14) -> some View {
        modifier(RWCardModifier(accentStripe: accentStripe, cornerRadius: cornerRadius))
    }

    func rwLiquidGlass(cornerRadius: CGFloat = 28) -> some View {
        modifier(RWLiquidGlassModifier(cornerRadius: cornerRadius))
    }
}

/// Small 6px semantic status dot.
struct RWStatusDot: View {
    let color: Color
    var size: CGFloat = 6

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
    }
}

/// Uppercase quiet section heading matching the approved mockup.
struct RWSectionLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .tracking(0.5)
            .textCase(.uppercase)
            .foregroundStyle(RWColors.textTertiary)
    }
}

/// Mood state for the Wisp orb avatar.
enum WispMood: String, Sendable, CaseIterable {
    case idle
    case working
    case attention
    case sleeping
}

/// Native SwiftUI Wisp avatar backed by the bundled 256px sprite assets.
struct WispAvatarView: View {
    var color: String = "violet"
    var mood: WispMood = .idle
    var size: CGFloat = 36

    private var assetName: String {
        let validColors = ["violet", "cyan", "emerald", "rose"]
        let safeColor = validColors.contains(color.lowercased()) ? color.lowercased() : "violet"
        return "wisp-\(safeColor)-\(mood.rawValue)"
    }

    var body: some View {
        Image(assetName)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .overlay(alignment: .topTrailing) {
                if mood == .attention {
                    Circle()
                        .fill(RWColors.dotAmber)
                        .frame(width: max(8, size * 0.24), height: max(8, size * 0.24))
                        .overlay(Circle().stroke(RWColors.bgMain, lineWidth: 1.5))
                        .offset(x: 1, y: -1)
                } else if mood == .working {
                    Circle()
                        .fill(RWColors.accentViolet)
                        .frame(width: max(7, size * 0.21), height: max(7, size * 0.21))
                        .overlay(Circle().stroke(RWColors.bgMain, lineWidth: 1.5))
                        .offset(x: 1, y: -1)
                }
            }
            .accessibilityLabel("Weaver status: \(mood.rawValue)")
    }
}
