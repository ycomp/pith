import SwiftUI

#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

public enum Pith {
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
        public static let fill = dynamic(hex(0xECE9E2), hex(0x262421))
        public static let ink = dynamic(hex(0x16140F), hex(0xEDEAE6))
        public static let ink2 = dynamic(hex(0x6B675E), hex(0x8C8A86))
        public static let ink3 = dynamic(hex(0x9C978C), hex(0x6F6A61))
        public static let accent = dynamic(hex(0xD4540F), hex(0xF0701F))
        public static let ok = dynamic(hex(0x2F7D4F), hex(0x5CB37F))
        public static let danger = dynamic(hex(0xB3261E), hex(0xF2B8B5))

        /// The recessed well on Home: a touch darker than the page.
        public static let well = dynamic(hex(0xE8E4DC), hex(0x0D0D0E))
        /// Text and symbols that sit on the accent fill.
        public static let onAccent = dynamic(hex(0xFFFFFF), hex(0x1B0D03))
        /// Thin control outlines that have to read on either page colour.
        public static let hairline = dynamic(hex(0x000000, alpha: 0.13), hex(0xFFFFFF, alpha: 0.14))
        public static let hairlineStrong = dynamic(hex(0x000000, alpha: 0.20), hex(0xFFFFFF, alpha: 0.18))
        /// Segmented-control surfaces on the well.
        public static let segmentFill = dynamic(hex(0x000000, alpha: 0.035), hex(0xFFFFFF, alpha: 0.035))
        public static let segmentStroke = dynamic(hex(0x000000, alpha: 0.08), hex(0xFFFFFF, alpha: 0.08))
        /// Tool glyphs: softer than the ink.
        public static let icon = dynamic(hex(0x3C3933), hex(0xC9C6C1))

        public static let line = ink.opacity(0.09)
        public static let accentSoft = accent.opacity(0.10)
    }

    public enum Space {
        public static let xs: CGFloat = 4
        public static let s: CGFloat = 8
        public static let m: CGFloat = 12
        public static let l: CGFloat = 16
        public static let xl: CGFloat = 20
        public static let xxl: CGFloat = 28
        public static let side: CGFloat = 20
    }

    public enum Radius {
        public static let card: CGFloat = 18
        public static let chip: CGFloat = 14
        public static let result: CGFloat = 22
    }

    public static let spring = Animation.spring(response: 0.35, dampingFraction: 0.86)
    /// The hero's arrival: a heavier, slower spring.
    public static let springBig = Animation.spring(response: 0.5, dampingFraction: 1.0)
    /// The 0.25 s fades used for text and rows.
    public static let fade = Animation.easeOut(duration: 0.25)
}

extension View {
    /// Inline navigation title on iPhone; nothing on the Mac.
    @ViewBuilder func pithInlineTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }

    /// Number pad keyboard on iPhone; nothing on the Mac.
    @ViewBuilder func pithNumberPad() -> some View {
        #if os(iOS)
        keyboardType(.numberPad)
        #else
        self
        #endif
    }

    /// Hides the navigation bar on iPhone; nothing on the Mac.
    @ViewBuilder func pithHiddenNavBar() -> some View {
        #if os(iOS)
        toolbar(.hidden, for: .navigationBar)
        #else
        self
        #endif
    }

    /// Shows the navigation bar again for a pushed tool panel; nothing on the Mac.
    @ViewBuilder func pithVisibleNavBar() -> some View {
        #if os(iOS)
        toolbar(.visible, for: .navigationBar)
        #else
        self
        #endif
    }

    /// One edge for every raised surface: a hairline stroke, plus a soft black drop in light mode only.
    /// Dark mode gets no shadow: a light-colored shadow on black reads as a glow.
    func pithShadow(radius: CGFloat = Pith.Radius.card) -> some View {
        modifier(PithShadow(radius: radius))
    }
}

private struct PithShadow: ViewModifier {
    let radius: CGFloat
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .shadow(
                color: .black.opacity(scheme == .dark ? 0 : 0.07),
                radius: 10,
                x: 0,
                y: 3
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Pith.Color.line, lineWidth: 0.5)
            )
    }
}

struct PithButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(Pith.spring, value: configuration.isPressed)
    }
}

struct PrimaryButton: View {
    private let title: String
    private let action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Pith.Color.accent)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(PithButtonStyle())
    }
}

// MARK: - Type helpers

extension View {
    func pithSectionLabel() -> some View {
        self
            .font(.footnote.weight(.semibold))
            .textCase(.uppercase)
            .tracking(0.3)
            .foregroundStyle(Pith.Color.ink2)
    }
}
