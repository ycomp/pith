// Adapted from ascii-reveal by Quan Hoang (MIT). See THIRD_PARTY_NOTICES.md.
import Foundation

/// Wave propagation mode for `ascii-reveal`.
public enum AsciiRevealWaveMode: String, CaseIterable, Sendable, Equatable {
    case radial
    case linear
}

public extension AsciiRevealPresetSpec {
    /// The one glyph set this app uses.
    static let decode = AsciiRevealPresetSpec(
        ramp: Array(" .:-=+*#%@"),
        scramble: Array("ABCDEFGHJKLMNPQRSTUVWXYZ#%&*+=?/"),
        mode: .ramp,
        colorMode: .mono,
        tickMs: 55
    )
}

public struct AsciiRevealPresetSpec: Sendable, Equatable {
    public enum Mode: String, Sendable, Equatable {
        case ramp
        case random
    }

    public enum ColorMode: String, Sendable, Equatable {
        case mono
        case source
        case accent
    }

    public let ramp: [Character]
    public let waitRamp: [Character]
    public let digitRamp: [Character]
    public let scramble: [Character]
    public let mode: Mode
    public let colorMode: ColorMode
    public let cells: [Int]
    public let tickMs: Double
    public let cursor: Character?
    public let accentGlyphs: Bool

    public init(
        ramp: [Character],
        waitRamp: [Character] = Array("··:-:"),
        digitRamp: [Character] = Array(" ·:-="),
        scramble: [Character],
        mode: Mode,
        colorMode: ColorMode,
        cells: [Int] = [16, 12, 8, 6, 4],
        tickMs: Double,
        cursor: Character? = nil,
        accentGlyphs: Bool = false
    ) {
        self.ramp = ramp.isEmpty ? Array(" .:-=+*#%@") : ramp
        self.waitRamp = waitRamp.isEmpty ? Array("··:-:") : waitRamp
        self.digitRamp = digitRamp.isEmpty ? Array(" ·:-=") : digitRamp
        self.scramble = scramble.isEmpty ? Array("ABCDEFGHJKLMNPQRSTUVWXYZ#%&*+=?/") : scramble
        self.mode = mode
        self.colorMode = colorMode
        self.cells = cells.isEmpty ? [16, 12, 8, 6, 4] : cells
        self.tickMs = max(16, tickMs)
        self.cursor = cursor
        self.accentGlyphs = accentGlyphs
    }

    /// Visible (non-space) glyphs from `digitRamp` so digits never flash blank frames or other digits.
    public var visibleDigitRamp: [Character] {
        let nonSpace = digitRamp.filter { !$0.isWhitespace }
        return nonSpace.isEmpty ? Array("·:-=") : nonSpace
    }
}

public struct AsciiRevealTiming: Sendable, Equatable {
    public let waveVelocityPtPerMs: Double
    public let maxWaveMs: Double
    public let spreadBaseMs: Double
    public let spreadPerCharMs: Double
    public let spreadMaxMs: Double
    public let charMinMs: Double
    public let charRangeMs: Double
    public let surfaceMs: Double
    public let mediaMs: Double
    public let fadeMs: Double
    public let flashMs: Double
    public let reduceMotionFadeMs: Double
    public let repaintFps: Double
    public let onSurfaceMs: Double

    public init(
        waveVelocityPtPerMs: Double,
        maxWaveMs: Double,
        spreadBaseMs: Double,
        spreadPerCharMs: Double,
        spreadMaxMs: Double,
        charMinMs: Double,
        charRangeMs: Double,
        surfaceMs: Double,
        mediaMs: Double = 450,
        fadeMs: Double = 200,
        flashMs: Double = 240,
        reduceMotionFadeMs: Double = 220,
        repaintFps: Double = 30,
        onSurfaceMs: Double = 60
    ) {
        self.waveVelocityPtPerMs = max(0.05, waveVelocityPtPerMs)
        self.maxWaveMs = maxWaveMs
        self.spreadBaseMs = max(0, spreadBaseMs)
        self.spreadPerCharMs = max(0, spreadPerCharMs)
        self.spreadMaxMs = max(1, spreadMaxMs)
        self.charMinMs = max(1, charMinMs)
        self.charRangeMs = max(0, charRangeMs)
        self.surfaceMs = max(1, surfaceMs)
        self.mediaMs = max(1, mediaMs)
        self.fadeMs = max(1, fadeMs)
        self.flashMs = max(1, flashMs)
        self.reduceMotionFadeMs = max(1, reduceMotionFadeMs)
        self.repaintFps = max(10, repaintFps)
        self.onSurfaceMs = max(0, onSurfaceMs)
    }

    public static let fast = AsciiRevealTiming(
        waveVelocityPtPerMs: 3.2,
        maxWaveMs: 220,
        spreadBaseMs: 40,
        spreadPerCharMs: 4,
        spreadMaxMs: 200,
        charMinMs: 90,
        charRangeMs: 110,
        surfaceMs: 300
    )

    public func spreadMs(for count: Int) -> Double {
        min(spreadMaxMs, spreadBaseMs + Double(max(0, count)) * spreadPerCharMs)
    }

    public func effectiveWaveVelocityPtPerMs(speed: Double) -> Double {
        waveVelocityPtPerMs * max(0.1, speed)
    }

    public func effectiveMaxWaveMs(speed: Double) -> Double {
        maxWaveMs / max(0.1, speed)
    }
}

public enum AsciiRevealOrigin: Sendable, Equatable {
    case center
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight
    case normalized(x: Double, y: Double)

    public func point(in width: Double, height: Double) -> (x: Double, y: Double) {
        switch self {
        case .center: return (width * 0.5, height * 0.5)
        case .topLeft: return (0, 0)
        case .topRight: return (width, 0)
        case .bottomLeft: return (0, height)
        case .bottomRight: return (width, height)
        case .normalized(let x, let y):
            return (min(max(x, 0), 1) * width, min(max(y, 0), 1) * height)
        }
    }
}

public enum AsciiRevealGlyph: Sendable, Equatable {
    /// Pre-wave waiting glyph held until the reveal wave reaches this character (zero blank frames).
    case waiting(Character)
    case cursor(Character)
    case scramble(Character, accent: Bool)
    case settled(Character, flash: Double)
}

/// One character slot in the loading scan wave (no mascot; continuous 0.52 -> 0.96 band sweep).
public struct AsciiShimmerGlyph: Sendable, Equatable {
    public let character: Character
    public let opacity: Double
    public let inWave: Bool
    public let isFixed: Bool

    public init(character: Character, opacity: Double, inWave: Bool, isFixed: Bool) {
        self.character = character
        self.opacity = opacity
        self.inWave = inWave
        self.isFixed = isFixed
    }
}

/// Pure, deterministic solver for the text decode and the loading shimmer.
/// Numbers never scramble into other digits: signs, currency and punctuation stay put.
public enum AsciiRevealEngine {
    public static let defaultSpeed: Double = 1.12
    public static let shimmerBaseRamp: [Character] = Array("··:·:-")
    public static let shimmerWaveRamp: [Character] = Array("+=*#%@")
    public static let shimmerBaseOpacity: Double = 0.52
    public static let shimmerWaveOpacity: Double = 0.96
    public static let shimmerPeriodMs: Double = 1800
    public static let shimmerBandWidth: Double = 0.40

    private static let fixedNumberSymbols: Set<Character> = Set("+-$,.%:€£¥¢/·—–()")

    /// Deterministic hash in [0, 1) using an integer mix.
    public static func hash(_ a: Int, _ b: Int, _ c: Int) -> Double {
        var h = UInt64(bitPattern: Int64(a)) &* 374_761_393
        h = (h ^ (UInt64(bitPattern: Int64(b)) &* 668_265_263)) &* 1_274_126_177
        h = (h ^ (UInt64(bitPattern: Int64(c)) &* 2_246_822_519))
        h ^= h >> 15
        h &*= 0x85ebca6b
        h ^= h >> 13
        return Double(h & 0x00FF_FFFF) / Double(0x0100_0000)
    }

    /// True when the trimmed string is numeric / currency / percentage.
    public static func isDigitSequence(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let allowed = CharacterSet(charactersIn: "0123456789.,%:+- €$\u{00A3}\u{00A5}\u{00A2}·/—–()")
        var hasDigit = false
        for scalar in trimmed.unicodeScalars {
            if !allowed.contains(scalar) { return false }
            if scalar.value >= 48 && scalar.value <= 57 { hasDigit = true }
        }
        return hasDigit
    }

    /// True when the character is an ASCII digit `0`...`9`.
    public static func isAsciiDigit(_ ch: Character) -> Bool {
        guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 else { return false }
        return scalar.value >= 48 && scalar.value <= 57
    }

    /// Per-character mask marking slots belonging to numeric tokens (even inside mixed sentences like `"$120.00 left"`).
    /// Digit slots inside numeric tokens decode via `digitRamp` only, and signs/currency/punctuation stay fixed.
    public static func numericTokenMask(for chars: [Character], forceNumeric: Bool) -> [Bool] {
        let n = chars.count
        guard n > 0 else { return [] }
        if forceNumeric || isDigitSequence(String(chars)) {
            return Array(repeating: true, count: n)
        }
        var mask = Array(repeating: false, count: n)
        var i = 0
        while i < n {
            if chars[i].isWhitespace {
                i += 1
                continue
            }
            var j = i
            while j < n && !chars[j].isWhitespace {
                j += 1
            }
            let slice = chars[i..<j]
            let hasDigit = slice.contains(where: isAsciiDigit)
            if hasDigit {
                let allNumberLike = slice.allSatisfy { ch in
                    isAsciiDigit(ch) || fixedNumberSymbols.contains(ch) || ch == "k" || ch == "K" || ch == "m" || ch == "M" || ch == "b" || ch == "B"
                }
                if allNumberLike {
                    for idx in i..<j { mask[idx] = true }
                }
            }
            i = j
        }
        return mask
    }

    /// Wave start delay in ms based on distance from the chosen origin.
    public static func waveOffsetMs(
        elementX: Double,
        elementY: Double,
        containerWidth: Double,
        containerHeight: Double,
        origin: AsciiRevealOrigin,
        timing: AsciiRevealTiming,
        speed: Double = defaultSpeed,
        waveMode: AsciiRevealWaveMode = .radial,
        insideSurface: Bool = false
    ) -> Double {
        let clampedSpeed = max(0.1, speed)
        let originPt = origin.point(in: max(1, containerWidth), height: max(1, containerHeight))
        let dx = elementX - originPt.x
        let dy = elementY - originPt.y
        let dist: Double
        switch waveMode {
        case .radial:
            dist = hypot(dx, dy)
        case .linear:
            dist = abs(dy) + abs(dx) * 0.25
        }
        let wave = min(timing.maxWaveMs, dist / timing.waveVelocityPtPerMs)
        let surfaceLag = insideSurface ? timing.onSurfaceMs : 0
        return (wave + surfaceLag) / clampedSpeed
    }

    /// Per-character decode window (startMs, endMs, phaseMs) relative to the element's local time.
    public static func schedule(
        count: Int,
        seed: Int,
        timing: AsciiRevealTiming,
        speed: Double = defaultSpeed
    ) -> [(start: Double, end: Double, phase: Double)] {
        guard count > 0 else { return [] }
        let scale = 1.0 / max(0.1, speed)
        let spread = timing.spreadMs(for: count) * scale
        var out: [(Double, Double, Double)] = []
        out.reserveCapacity(count)
        for k in 0..<count {
            let s0 = (Double(k) / Double(count)) * spread * 0.72 + hash(k, seed, 1) * spread * 0.28
            let s1 = s0 + (timing.charMinMs + hash(k, seed, 2) * timing.charRangeMs) * scale
            let ph = hash(k, seed, 3) * 1000.0
            out.append((s0, s1, ph))
        }
        return out
    }

    /// Total duration in ms for a text string to finish decoding (after its wave offset, excluding landing glint tail).
    public static func totalDurationMs(
        for text: String,
        seed: Int,
        timing: AsciiRevealTiming,
        speed: Double = defaultSpeed
    ) -> Double {
        let sched = schedule(count: text.count, seed: seed, timing: timing, speed: speed)
        return sched.map(\.end).max() ?? 0
    }

    /// Evaluate every character at local elapsed time `localMs` (i.e. `elapsedMs - waveOffsetMs`).
    /// Guarantees zero blank frames (`waiting` holds `waitRamp` / `digitRamp` before `s0`) and zero fake `0-9` digits on number fields.
    public static func glyphs(
        for text: String,
        localMs: Double,
        seed: Int,
        preset: AsciiRevealPresetSpec,
        timing: AsciiRevealTiming,
        speed: Double = defaultSpeed,
        forceNumeric: Bool = false
    ) -> [AsciiRevealGlyph] {
        let chars = Array(text)
        let n = chars.count
        guard n > 0 else { return [] }
        let sched = schedule(count: n, seed: seed, timing: timing, speed: speed)
        let digitMask = numericTokenMask(for: chars, forceNumeric: forceNumeric)
        let digitSet = preset.visibleDigitRamp
        let waitSet = preset.waitRamp
        let scrambleSet = preset.scramble

        var result: [AsciiRevealGlyph] = []
        result.reserveCapacity(n)

        for k in 0..<n {
            let ch = chars[k]
            if ch.isWhitespace {
                result.append(.settled(ch, flash: 0))
                continue
            }

            let inNumber = digitMask[k]
            // Number safety: sign, currency, and punctuation stay fixed at every frame.
            if inNumber && fixedNumberSymbols.contains(ch) {
                result.append(.settled(ch, flash: 0))
                continue
            }

            let (s0, s1, ph) = sched[k]
            if localMs < s0 {
                if inNumber && isAsciiDigit(ch) {
                    let idx = k % digitSet.count
                    result.append(.waiting(digitSet[idx]))
                } else {
                    let idx = Int(floor(hash(k, seed, 9) * Double(waitSet.count))) % waitSet.count
                    result.append(.waiting(waitSet[max(0, idx)]))
                }
                continue
            }

            if localMs >= s1 {
                let f = max(0, min(1, 1.0 - (localMs - s1) / timing.flashMs))
                result.append(.settled(ch, flash: f))
                continue
            }

            let q = (localMs - s0) / max(1e-6, s1 - s0)
            let tick = Int(floor((localMs + ph) / preset.tickMs))

            if inNumber && isAsciiDigit(ch) {
                // Digits decode exclusively through non-digit digitRamp (" ·:-="), never 0-9.
                var idx = Int(floor(q * Double(digitSet.count)))
                if hash(k, tick, 5) < 0.3 {
                    idx += hash(k, tick, 6) < 0.5 ? -1 : 1
                }
                let clamped = max(0, min(digitSet.count - 1, idx))
                result.append(.scramble(digitSet[clamped], accent: false))
                continue
            }

            if let cursor = preset.cursor, q < 0.2 {
                result.append(.cursor(cursor))
                continue
            }

            let glyph: Character
            if preset.mode == .ramp && q < 0.7 && preset.ramp.count > 1 {
                let rampCount = preset.ramp.count
                var idx = 1 + Int(floor((q / 0.7) * Double(rampCount - 1)))
                if hash(k, tick, 5) < 0.35 {
                    idx += hash(k, tick, 6) < 0.5 ? -1 : 1
                }
                let clamped = max(1, min(rampCount - 1, idx))
                glyph = preset.ramp[clamped]
            } else {
                let idx = min(scrambleSet.count - 1, Int(floor(hash(k, tick, 7) * Double(scrambleSet.count))))
                glyph = scrambleSet[max(0, idx)]
            }
            result.append(.scramble(glyph, accent: preset.accentGlyphs))
        }
        return result
    }

    /// Loading shimmer: a band of denser glyphs sweeping every 1.8 s.
    /// Numeric fields keep sign/currency/punctuation fixed and scan digits exclusively via `digitRamp` (`"·:-="`).
    public static func shimmerGlyphs(
        for template: String,
        elapsedMs: Double,
        seed: Int,
        preset: AsciiRevealPresetSpec,
        forceNumeric: Bool = false
    ) -> [AsciiShimmerGlyph] {
        let chars = Array(template)
        let n = chars.count
        guard n > 0 else { return [] }

        let digitMask = numericTokenMask(for: chars, forceNumeric: forceNumeric)
        let digitSet = preset.visibleDigitRamp
        let baseSet = shimmerBaseRamp
        let waveSet = shimmerWaveRamp

        let phaseOffset = hash(seed, 11, 13) * 0.35
        let sweepPos = (max(0, elapsedMs) / shimmerPeriodMs + phaseOffset).truncatingRemainder(dividingBy: 1.0)
        let halfBand = shimmerBandWidth * 0.5
        let tick = Int(floor(max(0, elapsedMs) / max(33, preset.tickMs)))

        var out: [AsciiShimmerGlyph] = []
        out.reserveCapacity(n)

        for k in 0..<n {
            let ch = chars[k]
            if ch.isWhitespace {
                out.append(AsciiShimmerGlyph(character: ch, opacity: 1.0, inWave: false, isFixed: true))
                continue
            }

            let inNumber = digitMask[k]
            if inNumber && fixedNumberSymbols.contains(ch) {
                out.append(AsciiShimmerGlyph(character: ch, opacity: shimmerBaseOpacity + 0.16, inWave: false, isFixed: true))
                continue
            }

            let normPos = n > 1 ? Double(k) / Double(n - 1) : 0.0
            let rawDist = abs(normPos - sweepPos)
            let wrapDist = min(rawDist, 1.0 - rawDist)
            let intensity = wrapDist < halfBand ? cos((wrapDist / halfBand) * (.pi * 0.5)) : 0.0
            let opacity = shimmerBaseOpacity + (shimmerWaveOpacity - shimmerBaseOpacity) * intensity
            let inWave = intensity > 0.25

            let glyph: Character
            if inNumber && isAsciiDigit(ch) {
                let idx = min(digitSet.count - 1, Int(floor(intensity * Double(digitSet.count))))
                glyph = digitSet[max(0, idx)]
            } else if inWave {
                let idx = (Int(floor(intensity * Double(waveSet.count - 1))) + (hash(k, tick, seed) < 0.25 ? 1 : 0)) % waveSet.count
                glyph = waveSet[max(0, idx)]
            } else {
                let idx = (k + Int(floor(hash(k, seed, 17) * Double(baseSet.count)))) % baseSet.count
                glyph = baseSet[max(0, idx)]
            }

            out.append(AsciiShimmerGlyph(character: glyph, opacity: opacity, inWave: inWave, isFixed: false))
        }
        return out
    }

    /// The still loading text used under Reduce Motion: numeric templates keep their shape (`$`, `,`, `.`, signs) but every
    /// ASCII digit becomes the first visible digit glyph, so a dim "$0,000.00" can never be read as a real zero.
    public static func reducedMotionPlaceholder(for template: String, preset: AsciiRevealPresetSpec, forceNumeric: Bool) -> String {
        let mask = numericTokenMask(for: Array(template), forceNumeric: forceNumeric)
        let glyph = preset.visibleDigitRamp.first ?? "·"
        return String(zip(Array(template), mask).map { ch, keep in keep && isAsciiDigit(ch) ? glyph : ch })
    }

    /// Stable FNV-1a seed so views stay the same across re-renders.
    public static func seed(for key: String) -> Int {
        var h: UInt64 = 14_695_981_039_346_656_037
        for b in key.utf8 {
            h ^= UInt64(b)
            h &*= 1_099_511_628_211
        }
        return Int(truncatingIfNeeded: h & 0x7FFF_FFFF)
    }
}
