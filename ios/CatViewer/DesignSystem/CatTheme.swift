import SwiftUI
import UIKit

/// Semantic color tokens matching DESIGN.md (Porcelain Light / Pure OLED Dark).
enum CatTheme {
    private static func dynamic(light: UInt32, dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        Color(uiColor: UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            let hex = isDark ? dark : light
            let alpha = isDark ? darkAlpha : lightAlpha
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255.0,
                green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                blue: CGFloat(hex & 0xFF) / 255.0,
                alpha: alpha
            )
        })
    }

    // Surfaces
    static let canvas = dynamic(light: 0xF7F7F9, dark: 0x000000)
    static let surface = dynamic(light: 0xFFFFFF, dark: 0x141416)
    static let surfaceSecondary = dynamic(light: 0xF1F1F4, dark: 0x1C1C1E)
    static let surfaceTertiary = dynamic(light: 0xEBEBEF, dark: 0x2A2A2D)

    // Ink
    static let inkPrimary = dynamic(light: 0x141416, dark: 0xF5F5F7)
    static let inkSecondary = dynamic(light: 0x63636A, dark: 0x98989D)

    // Accent & Signals
    static let accent = dynamic(light: 0x0071E3, dark: 0x389BFF)
    static let accentSoft = dynamic(light: 0xE8F3FF, dark: 0x132C47)
    static let success = dynamic(light: 0x1D8348, dark: 0x34C759)
    static let successSoft = dynamic(light: 0xE7F6EC, dark: 0x153320)
    static let warning = dynamic(light: 0xB36800, dark: 0xFFB340)
    static let warningSoft = dynamic(light: 0xFFF3DD, dark: 0x3A2912)
    static let destructive = dynamic(light: 0xD93025, dark: 0xFF6961)
    static let destructiveSoft = dynamic(light: 0xFCECEC, dark: 0x4A1B19)
    static let star = dynamic(light: 0xE09F1F, dark: 0xF5B731)

    // Hairline & Overlays
    static let hairline = dynamic(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.10, darkAlpha: 0.14)
    static let badgeBackdrop = dynamic(light: 0x111318, dark: 0x0A0A0C, lightAlpha: 0.76, darkAlpha: 0.82)
    static let badgeInk = Color(red: 0.97, green: 0.98, blue: 0.99)

    // Reader
    static let readerCanvas = dynamic(light: 0xFFFFFF, dark: 0x000000)
    static let readerCapsuleSolid = dynamic(light: 0xFFFFFF, dark: 0x1C1C1E)

    // Semantic Category Colors
    static func categoryColor(_ name: String) -> Color {
        switch name.lowercased() {
        case "doujinshi": return Color(hex: 0xE05A47)
        case "manga": return Color(hex: 0xE58B2B)
        case "artist cg": return Color(hex: 0xD9A326)
        case "game cg": return Color(hex: 0x3E9E56)
        case "western": return Color(hex: 0x68A63C)
        case "non-h": return Color(hex: 0x2E99B0)
        case "image set": return Color(hex: 0x3F7EE6)
        case "cosplay": return Color(hex: 0x8C5CE6)
        case "asian porn": return Color(hex: 0xC95DA8)
        default: return Color(hex: 0x7F8A9C)
        }
    }

    private static let favSlotPalette: [Color] = [
        Color(hex: 0x7F8A9C), Color(hex: 0xE05A47), Color(hex: 0xE58B2B), Color(hex: 0xD9A326),
        Color(hex: 0x3E9E56), Color(hex: 0x2EA885), Color(hex: 0x2E99B0), Color(hex: 0x3F7EE6),
        Color(hex: 0x8C5CE6), Color(hex: 0xC95DA8)
    ]

    static func favoriteSlotColor(_ slot: Int) -> Color {
        let clamped = min(max(0, slot), favSlotPalette.count - 1)
        return favSlotPalette[clamped]
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: alpha
        )
    }
}

extension Appearance {
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}
