import SwiftUI
import AsciiRevealKit

#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Kiln's palette and motion, copied so PareUI stays a lean library that only
/// depends on the engine.
public enum PareTheme {
    public enum Color {
        #if os(iOS)
        private static func dynamic(_ light: UIColor, _ dark: UIColor) -> SwiftUI.Color {
            SwiftUI.Color(uiColor: UIColor { traits in
                traits.userInterfaceStyle == .dark ? dark : light
            })
        }
        private static func hex(_ value: UInt32, alpha: CGFloat = 1) -> UIColor {
            UIColor(
                red: CGFloat((value >> 16) & 0xFF) / 255,
                green: CGFloat((value >> 8) & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255,
                alpha: alpha
            )
        }
        #elseif os(macOS)
        private static func dynamic(_ light: NSColor, _ dark: NSColor) -> SwiftUI.Color {
            SwiftUI.Color(nsColor: NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                return isDark ? dark : light
            })
        }
        private static func hex(_ value: UInt32, alpha: CGFloat = 1) -> NSColor {
            NSColor(
                srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
                green: CGFloat((value >> 8) & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255,
                alpha: alpha
            )
        }
        #endif

        public static let bg = dynamic(hex(0xF5F3EE), hex(0x0B0B0C))
        public static let surface = dynamic(hex(0xFFFFFF), hex(0x1C1B19))
        public static let loadingSurface = dynamic(hex(0xFFFFFF), hex(0x1C1C1E))
        public static let fill = dynamic(hex(0xECE9E2), hex(0x262421))
        public static let ink = dynamic(hex(0x16140F), hex(0xEDEAE6))
        public static let ink2 = dynamic(hex(0x6B675E), hex(0x8C8A86))
        public static let ink3 = dynamic(hex(0x9C978C), hex(0x6F6A61))
        public static let accent = dynamic(hex(0xD4540F), hex(0xF0701F))
        public static let onAccent = dynamic(hex(0xFFFFFF), hex(0x1B0D03))
        public static let hairline = dynamic(hex(0x000000, alpha: 0.13), hex(0xFFFFFF, alpha: 0.14))
        public static let line = ink.opacity(0.09)
        public static let accentSoft = accent.opacity(0.10)
        /// The dashed token underline in the sentence.
        public static let underline = dynamic(hex(0x8C8A86, alpha: 0.9), hex(0x8C8A86))
    }

    /// The shared ASCII skeleton loading procedure, in Pare's own paper, ink and ember.
    public static let asciiReveal = AsciiRevealTheme(
        text: Color.ink,
        secondary: Color.ink2,
        glint: Color.accent,
        glyph: Color.ink2,
        skeleton: Color.ink2,
        surface: Color.fill,
        line: Color.line
    )

    public static let spring = Animation.spring(response: 0.35, dampingFraction: 0.86)
    public static let springBig = Animation.spring(response: 0.5, dampingFraction: 1.0)
    public static let fade = Animation.easeOut(duration: 0.25)
    public static let quickFade = Animation.easeOut(duration: 0.12)
}
