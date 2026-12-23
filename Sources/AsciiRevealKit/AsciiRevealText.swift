// Adapted from ascii-reveal by Quan Hoang (MIT). See THIRD_PARTY_NOTICES.md.
import SwiftUI

/// Color theme for the loading shimmer and reveal glints.
/// Set it with `.environment(\.asciiRevealTheme, ...)`.
public struct AsciiRevealTheme: Equatable, Sendable {
    public var text: Color
    public var secondary: Color
    public var glint: Color
    public var glyph: Color
    public var skeleton: Color
    public var surface: Color
    public var line: Color

    public init(
        text: Color = .primary,
        secondary: Color = .secondary,
        glint: Color = .accentColor,
        glyph: Color = .secondary.opacity(0.78),
        skeleton: Color = .secondary,
        surface: Color = .secondary.opacity(0.10),
        line: Color = .secondary.opacity(0.25)
    ) {
        self.text = text
        self.secondary = secondary
        self.glint = glint
        self.glyph = glyph
        self.skeleton = skeleton
        self.surface = surface
        self.line = line
    }

    /// Neutral adaptive system theme suitable for light and dark macOS/iOS surfaces.
    public static let system = AsciiRevealTheme()
}

/// Animation settings.
public struct AsciiRevealConfig: Equatable, Sendable {
    public var preset: AsciiRevealPresetSpec
    public var timing: AsciiRevealTiming
    public var origin: AsciiRevealOrigin
    public var waveMode: AsciiRevealWaveMode
    public var speed: Double

    public init(
        preset: AsciiRevealPresetSpec,
        timing: AsciiRevealTiming,
        origin: AsciiRevealOrigin = .topLeft,
        waveMode: AsciiRevealWaveMode = .radial,
        speed: Double = AsciiRevealEngine.defaultSpeed
    ) {
        self.preset = preset
        self.timing = timing
        self.origin = origin
        self.waveMode = waveMode
        self.speed = speed
    }

    public static let `default` = AsciiRevealConfig(preset: .decode, timing: .fast)
}

private struct AsciiRevealConfigKey: EnvironmentKey {
    static let defaultValue = AsciiRevealConfig.default
}

private struct AsciiRevealThemeKey: EnvironmentKey {
    static let defaultValue = AsciiRevealTheme.system
}

private struct AsciiRevealReduceMotionOverrideKey: EnvironmentKey {
    static let defaultValue: Bool? = nil
}

public extension EnvironmentValues {
    var asciiRevealConfig: AsciiRevealConfig {
        get { self[AsciiRevealConfigKey.self] }
        set { self[AsciiRevealConfigKey.self] = newValue }
    }

    var asciiRevealTheme: AsciiRevealTheme {
        get { self[AsciiRevealThemeKey.self] }
        set { self[AsciiRevealThemeKey.self] = newValue }
    }

    /// Optional override for UI tests or preview harnesses that verify the Reduce Motion fallback.
    var asciiRevealReduceMotionOverride: Bool? {
        get { self[AsciiRevealReduceMotionOverrideKey.self] }
        set { self[AsciiRevealReduceMotionOverrideKey.self] = newValue }
    }
}

/// Text that shimmers as glyphs while loading, then decodes into place.
/// Keeps its layout size, and only fades when Reduce Motion is on.
public struct AsciiRevealText: View {
    public let text: String
    public var loading: Bool
    public var loadingTemplate: String?
    public var loadingLabel: String?
    public var waveDelayMs: Double
    public var font: Font
    public var color: Color?
    public var forceNumeric: Bool
    public var theme: AsciiRevealTheme?

    @Environment(\.asciiRevealTheme) private var envTheme
    @Environment(\.asciiRevealConfig) private var config
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.asciiRevealReduceMotionOverride) private var reduceMotionOverride

    @State private var startedAt: Date = Date()
    @State private var settled: Bool = false
    @State private var reducedVisible: Bool = false

    public init(
        text: String,
        loading: Bool = false,
        loadingTemplate: String? = nil,
        loadingLabel: String? = nil,
        waveDelayMs: Double = 0,
        font: Font = .body,
        color: Color? = nil,
        forceNumeric: Bool = false,
        theme: AsciiRevealTheme? = nil
    ) {
        self.text = text
        self.loading = loading
        self.loadingTemplate = loadingTemplate
        self.loadingLabel = loadingLabel
        self.waveDelayMs = waveDelayMs
        self.font = font
        self.color = color
        self.forceNumeric = forceNumeric
        self.theme = theme
    }

    private var motionReduced: Bool { reduceMotionOverride ?? systemReduceMotion }
    private var activeTheme: AsciiRevealTheme { theme ?? envTheme }
    private var seed: Int { AsciiRevealEngine.seed(for: text + (loadingTemplate ?? "")) }
    private var resolvedColor: Color { color ?? activeTheme.text }
    private var numeric: Bool { forceNumeric || AsciiRevealEngine.isDigitSequence(text) }

    private var totalMs: Double {
        waveDelayMs + AsciiRevealEngine.totalDurationMs(
            for: text,
            seed: seed,
            timing: config.timing,
            speed: config.speed
        ) + config.timing.flashMs
    }

    private var reduceFadeSeconds: Double {
        config.timing.reduceMotionFadeMs / 1000.0
    }

    public var body: some View {
        Group {
            if motionReduced {
                reducedMotionBody
            } else if !loading && settled {
                settledText
            } else {
                animatedBody
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(loading ? (loadingLabel ?? "Loading") : text)
        .accessibilityAddTraits(.isStaticText)
        .onAppear {
            if motionReduced {
                if !loading {
                    withAnimation(.easeOut(duration: reduceFadeSeconds)) { reducedVisible = true }
                }
            } else {
                startedAt = Date()
                settled = false
            }
        }
        .onChange(of: loading) { _, isNowLoading in
            if motionReduced {
                withAnimation(.easeOut(duration: reduceFadeSeconds)) { reducedVisible = !isNowLoading }
            } else {
                startedAt = Date()
                settled = false
            }
        }
        // Reduce Motion turned on while finished text is showing: that text has no fade-in to wait for.
        .onChange(of: motionReduced) { _, isReduced in
            if isReduced && !loading { reducedVisible = true }
        }
        .onChange(of: text) { _, _ in
            guard !loading else { return }
            if motionReduced {
                withAnimation(.easeOut(duration: reduceFadeSeconds)) { reducedVisible = true }
            } else {
                startedAt = Date()
                settled = false
            }
        }
    }

    private var settledText: some View {
        Text(verbatim: text)
            .font(numeric ? font.monospacedDigit() : font)
            .foregroundStyle(resolvedColor)
    }

    private var reducedMotionBody: some View {
        let placeholder = AsciiRevealEngine.reducedMotionPlaceholder(
            for: loadingTemplate ?? text,
            preset: config.preset,
            forceNumeric: forceNumeric
        )
        return ZStack(alignment: .leading) {
            Text(verbatim: loading ? placeholder : text)
                .font(loading ? font.monospaced() : numeric ? font.monospacedDigit() : font)
                .foregroundStyle(loading ? activeTheme.skeleton : resolvedColor)
                .opacity(loading ? 0.62 : (reducedVisible ? 1 : 0))
        }
    }

    private var animatedBody: some View {
        let frameInterval = max(1.0 / max(10, config.timing.repaintFps), 0.025)
        let layoutSample = loading ? (loadingTemplate ?? text) : text

        return ZStack(alignment: .topLeading) {
            Text(verbatim: layoutSample)
                .font(numeric ? font.monospacedDigit() : font)
                .hidden()
                .accessibilityHidden(true)

            TimelineView(.periodic(from: startedAt, by: frameInterval)) { timeline in
                let elapsedMs = max(0, timeline.date.timeIntervalSince(startedAt) * 1000.0)
                if loading {
                    Text(attributedShimmer(template: layoutSample, elapsedMs: elapsedMs))
                        .font(font.monospaced())
                } else {
                    let localMs = elapsedMs - waveDelayMs
                    Text(attributedDecode(localMs: localMs))
                        .font(numeric ? font.monospacedDigit() : font)
                        .task(id: elapsedMs >= totalMs) {
                            if elapsedMs >= totalMs && !settled {
                                settled = true
                            }
                        }
                }
            }
        }
    }

    private func attributedShimmer(template: String, elapsedMs: Double) -> AttributedString {
        let slots = AsciiRevealEngine.shimmerGlyphs(
            for: template,
            elapsedMs: elapsedMs,
            seed: seed,
            preset: config.preset,
            forceNumeric: forceNumeric
        )
        let baseColor = activeTheme.skeleton
        let waveColor = activeTheme.glyph
        var out = AttributedString()
        for slot in slots {
            var seg = AttributedString(String(slot.character))
            if slot.character.isWhitespace {
                seg.foregroundColor = .clear
            } else if slot.isFixed {
                seg.foregroundColor = baseColor.opacity(slot.opacity)
            } else if slot.inWave {
                seg.foregroundColor = waveColor.opacity(slot.opacity)
            } else {
                seg.foregroundColor = baseColor.opacity(slot.opacity)
            }
            out.append(seg)
        }
        return out
    }

    private func attributedDecode(localMs: Double) -> AttributedString {
        let glyphs = AsciiRevealEngine.glyphs(
            for: text,
            localMs: localMs,
            seed: seed,
            preset: config.preset,
            timing: config.timing,
            speed: config.speed,
            forceNumeric: forceNumeric
        )
        let glint = activeTheme.glint
        let glyphTint = activeTheme.glyph
        let waitTint = activeTheme.skeleton

        var out = AttributedString()
        for glyph in glyphs {
            switch glyph {
            case .waiting(let ch):
                var seg = AttributedString(String(ch))
                seg.foregroundColor = waitTint.opacity(0.62)
                out.append(seg)
            case .cursor(let ch):
                var seg = AttributedString(String(ch))
                seg.foregroundColor = glint
                out.append(seg)
            case .scramble(let ch, let accent):
                var seg = AttributedString(String(ch))
                seg.foregroundColor = accent ? glint.opacity(0.88) : glyphTint
                out.append(seg)
            case .settled(let ch, let flash):
                var seg = AttributedString(String(ch))
                // Keep glint tightly on the 1-3 characters just landing so finished text settles into final ink immediately.
                if flash > 0.68 {
                    let edge = (flash - 0.68) / 0.32
                    seg.foregroundColor = glint.opacity(0.55 + 0.45 * edge)
                } else {
                    seg.foregroundColor = resolvedColor
                }
                out.append(seg)
            }
        }
        return out
    }
}

