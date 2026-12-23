import SwiftUI
import CoreGraphics
import PithCore

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// MARK: - Text measurement

enum PareTextMeasure {
    static func width(_ text: String, size: CGFloat, weight: Font.Weight, tracking: CGFloat) -> CGFloat {
        #if canImport(UIKit)
        let font = UIFont.systemFont(ofSize: size, weight: uiWeight(weight))
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .kern: tracking]
        return (text as NSString).size(withAttributes: attributes).width
        #else
        let font = NSFont.systemFont(ofSize: size, weight: nsWeight(weight))
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .kern: tracking]
        return (text as NSString).size(withAttributes: attributes).width
        #endif
    }

    #if canImport(UIKit)
    private static func uiWeight(_ weight: Font.Weight) -> UIFont.Weight {
        switch weight {
        case .ultraLight: return .ultraLight
        case .thin: return .thin
        case .light: return .light
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        case .heavy: return .heavy
        case .black: return .black
        default: return .regular
        }
    }
    #else
    private static func nsWeight(_ weight: Font.Weight) -> NSFont.Weight {
        switch weight {
        case .ultraLight: return .ultraLight
        case .thin: return .thin
        case .light: return .light
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        case .heavy: return .heavy
        case .black: return .black
        default: return .regular
        }
    }
    #endif
}

// MARK: - Layout

struct PareUnitPlacement: Identifiable {
    let id: String
    var x: CGFloat
    var y: CGFloat
    var width: CGFloat
    var line: Int
}

struct PareSentenceLayout {
    var units: [PareUnitPlacement]
    var lineHeight: CGFloat
    var height: CGFloat

    func unit(_ id: String) -> PareUnitPlacement? {
        units.first { $0.id == id }
    }

    /// Words flow in order. A leading space belongs to the unit being placed, and
    /// a unit that won't fit moves whole to the next line.
    static func make(
        state: PareSentenceState,
        width: CGFloat,
        size: CGFloat,
        thumb: CGFloat
    ) -> PareSentenceLayout {
        let tracking = -0.4 * size / 34
        let space = 0.28 * size
        let lineHeight = (size * 1.3).rounded(.up)

        func measure(_ text: String) -> CGFloat {
            PareTextMeasure.width(text, size: size, weight: .semibold, tracking: tracking)
        }

        let fileWidth: CGFloat
        if let file = state.file {
            fileWidth = thumb + 10 + measure(file.shortName)
        } else {
            fileWidth = measure("a file")
        }
        let targetWidth = measure(state.targetName)
        let periodWidth = measure(".")

        struct Spec {
            let id: String
            let width: CGFloat
            let leading: CGFloat
        }
        var specs: [Spec]
        if state.done {
            specs = [
                Spec(id: "file", width: fileWidth, leading: 0),
                Spec(id: "nowFits", width: measure("now fits"), leading: space),
                Spec(id: "target", width: targetWidth, leading: space),
                Spec(id: "period", width: periodWidth, leading: 0)
            ]
        } else {
            specs = [
                Spec(id: "shrink", width: measure("Shrink"), leading: 0),
                Spec(id: "file", width: fileWidth, leading: space),
                Spec(id: "toFit", width: measure("to fit"), leading: space),
                Spec(id: "target", width: targetWidth, leading: space),
                Spec(id: "period", width: periodWidth, leading: 0)
            ]
        }

        var placements: [PareUnitPlacement] = []
        var x: CGFloat = 0
        var line = 0
        let available = max(80, width)
        for spec in specs {
            if x > 0 && x + spec.leading + spec.width > available {
                line += 1
                x = 0
            } else if x > 0 {
                x += spec.leading
            }
            placements.append(PareUnitPlacement(
                id: spec.id,
                x: x,
                y: CGFloat(line) * lineHeight,
                width: spec.width,
                line: line
            ))
            x += spec.width
        }
        let height = CGFloat(max(line + 1, 1)) * lineHeight
        return PareSentenceLayout(units: placements, lineHeight: lineHeight, height: height)
    }
}

// MARK: - Sentence

/// The sentence and its reflow. Positions animate; a word that changes line is
/// faded out first and faded back in at its new place, so words never slide
/// across one another.
struct PareSentenceView: View {
    @Bindable var model: PareModel
    let width: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var scaledSize: CGFloat = 34
    @ScaledMetric(relativeTo: .largeTitle) private var scaledThumb: CGFloat = 44

    @State private var shown: PareSentenceState
    @State private var hidden: Set<String> = []
    @State private var transitionTask: Task<Void, Never>?

    init(model: PareModel, width: CGFloat) {
        self.model = model
        self.width = width
        _shown = State(initialValue: model.sentenceState)
    }

    private var size: CGFloat { scaledSize }
    private var thumb: CGFloat { min(max(scaledThumb, 40), 60) }
    private var tracking: CGFloat { -0.4 * size / 34 }

    private var layout: PareSentenceLayout {
        PareSentenceLayout.make(state: shown, width: width, size: size, thumb: thumb)
    }

    var body: some View {
        let layout = layout
        ZStack(alignment: .topLeading) {
            ForEach(layout.units) { unit in
                unitView(unit, layout: layout)
                    .opacity(hidden.contains(unit.id) ? 0 : 1)
                    .offset(x: unit.x, y: unit.y)
            }
        }
        .frame(width: width, height: layout.height, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .onChange(of: model.sentenceState) { _, new in
            transition(to: new)
        }
        .onDisappear { transitionTask?.cancel() }
    }

    @ViewBuilder
    private func unitView(_ unit: PareUnitPlacement, layout: PareSentenceLayout) -> some View {
        switch unit.id {
        case "file":
            Button {
                model.filePickerOpen = true
            } label: {
                fileToken(width: unit.width, lineHeight: layout.lineHeight)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(fileAccessibilityLabel)
            .accessibilityHint("Choose another file")
            .accessibilityAddTraits(.isButton)

        case "target":
            Button {
                model.targetPickerOpen = true
                model.customEditing = false
            } label: {
                PareTargetTokenLabel(
                    name: shown.targetName,
                    active: shown.targetActive,
                    width: unit.width,
                    lineHeight: layout.lineHeight,
                    size: size,
                    tracking: tracking
                )
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(targetAccessibilityLabel)
            .accessibilityHint("Choose where the file has to fit")
            .accessibilityAddTraits(.isButton)

        default:
            wordView(text: word(for: unit.id), id: unit.id, width: unit.width, lineHeight: layout.lineHeight)
        }
    }

    private func word(for id: String) -> String {
        switch id {
        case "shrink": return "Shrink"
        case "toFit": return "to fit"
        case "nowFits": return "now fits"
        case "period": return "."
        default: return ""
        }
    }

    private func wordView(text: String, id: String, width: CGFloat, lineHeight: CGFloat) -> some View {
        Text(text)
            .font(.system(size: size, weight: .semibold))
            .tracking(tracking)
            .foregroundStyle(id == "period" && shown.targetActive ? PareTheme.Color.accent : PareTheme.Color.ink)
            .lineLimit(1)
            .fixedSize()
            .frame(width: width, height: lineHeight, alignment: .leading)
            .accessibilityHidden(true)
    }

    private func fileToken(width: CGFloat, lineHeight: CGFloat) -> some View {
        ZStack(alignment: .bottomLeading) {
            HStack(spacing: 10) {
                if let file = shown.file {
                    PareFileThumbnail(file: file, size: thumb)
                }
                Text(shown.file?.shortName ?? "a file")
                    .font(.system(size: size, weight: .semibold))
                    .tracking(tracking)
                    .foregroundStyle(PareTheme.Color.ink)
                    .lineLimit(1)
                    .fixedSize()
            }
            .frame(width: width, height: lineHeight, alignment: .leading)

            PareDashedUnderline()
                .frame(width: max(0, width - textInset), height: 2)
                .offset(x: textInset)
                .padding(.bottom, 1)
        }
        .frame(width: width, height: lineHeight, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// The dashed rule belongs to the short name, not to the thumbnail.
    private var textInset: CGFloat {
        shown.file == nil ? 0 : thumb + 10
    }

    private var fileAccessibilityLabel: String {
        if let file = shown.file {
            return "File, \(file.shortName). Double tap to change"
        }
        return "File, a file. Double tap to change"
    }

    private var targetAccessibilityLabel: String {
        let limit = model.target.limitText(for: model.file?.kind)
        return "Target, \(shown.targetName), \(limit). Double tap to change"
    }

    // MARK: Reflow

    private func transition(to new: PareSentenceState) {
        let old = shown
        transitionTask?.cancel()

        // Nothing that changes a position? Keep it simple and snap.
        let oldLayout = PareSentenceLayout.make(state: old, width: width, size: size, thumb: thumb)
        let newLayout = PareSentenceLayout.make(state: new, width: width, size: size, thumb: thumb)

        var fade: Set<String> = []
        for id in Set(oldLayout.units.map(\.id)).union(newLayout.units.map(\.id)) {
            let oldLine = oldLayout.unit(id)?.line
            let newLine = newLayout.unit(id)?.line
            if oldLine != newLine { fade.insert(id) }
        }
        if old.file?.name != new.file?.name || old.file?.url != new.file?.url { fade.insert("file") }
        if old.file == nil || new.file == nil, old.file != new.file { fade.insert("file") }
        if old.targetName != new.targetName { fade.insert("target") }
        if old.done != new.done {
            fade.formUnion(["shrink", "file", "toFit", "nowFits", "target", "period"])
        }

        let hide = fade
        if hide.isEmpty {
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : PareTheme.spring) { shown = new }
            return
        }

        withAnimation(reduceMotion ? .easeOut(duration: 0.08) : PareTheme.quickFade) {
            hidden.formUnion(hide)
        }
        transitionTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 70 : 115))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : PareTheme.spring) {
                shown = new
            }
            try? await Task.sleep(for: .milliseconds(20))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: reduceMotion ? 0.15 : 0.2)) {
                hidden.subtract(hide)
            }
        }
    }
}

// MARK: - Token pieces

private struct PareTargetTokenLabel: View {
    let name: String
    let active: Bool
    let width: CGFloat
    let lineHeight: CGFloat
    let size: CGFloat
    let tracking: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draw: CGFloat = 1

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Text(name)
                .font(.system(size: size, weight: .semibold))
                .tracking(tracking)
                .foregroundStyle(active ? PareTheme.Color.accent : PareTheme.Color.ink)
                .lineLimit(1)
                .fixedSize()
                .frame(width: width, height: lineHeight, alignment: .leading)

            if active {
                Rectangle()
                    .fill(PareTheme.Color.accent)
                    .frame(height: 2)
                    .scaleEffect(x: draw, anchor: .leading)
                    .padding(.bottom, 1)
            } else {
                PareDashedUnderline()
                    .frame(height: 2)
                    .padding(.bottom, 1)
            }
        }
        .frame(width: width, height: lineHeight, alignment: .leading)
        .contentShape(Rectangle())
        .onAppear { draw = active ? 1 : 0 }
        .onChange(of: active) { _, now in
            guard now else { draw = 0; return }
            guard !reduceMotion else { draw = 1; return }
            draw = 0
            withAnimation(.easeOut(duration: 0.2)) { draw = 1 }
        }
    }
}

struct PareDashedUnderline: View {
    var color: Color = PareTheme.Color.underline

    var body: some View {
        GeometryReader { geo in
            Path { path in
                path.move(to: CGPoint(x: 0, y: 1))
                path.addLine(to: CGPoint(x: geo.size.width, y: 1))
            }
            .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .butt, dash: [4, 3]))
        }
        .accessibilityHidden(true)
    }
}

/// The file's 44 pt token picture: its own blurred copy behind, a rim, and the
/// one glow in the app. Colours are sampled from the thumbnail itself.
struct PareFileThumbnail: View {
    let file: PareFile
    let size: CGFloat

    @Environment(\.colorScheme) private var scheme
    @State private var image: CGImage?
    @State private var colors: PareGlowColors = .warm

    private var radius: CGFloat { 12 * size / 44 }

    private var strength: Double {
        let base = colors.neutral ? 0.62 : 0.9
        return base * colors.intensity * (scheme == .light ? 0.42 : 1)
    }

    private var bloom: Color {
        colors.bloomColor.color.opacity(0.45 * strength)
    }

    var body: some View {
        ZStack {
            blurredCopy
            face
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .task(id: file.url) {
            let sync = PareThumbnails.image(for: file.url, kind: file.kind, maxSize: CGSize(width: size * 4, height: size * 4))
            if let sync {
                image = sync
            } else {
                image = await PareThumbnails.load(for: file.url, kind: file.kind, maxSize: CGSize(width: size * 4, height: size * 4))
            }
            let sampled = await ParePaletteStore.shared.colors(for: file.url, kind: file.kind)
            withAnimation(.easeOut(duration: 0.25)) { colors = sampled }
        }
    }

    private var blurredCopy: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            } else {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(colors.gradient)
                    .frame(width: size, height: size)
            }
        }
        .blur(radius: max(6, size * 0.3))
        .scaleEffect(1.06)
        .opacity(0.5 * strength)
        .allowsHitTesting(false)
    }

    private var face: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            } else {
                colors.gradient
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                    .overlay {
                        Image(systemName: "doc")
                            .font(.system(size: size * 0.32, weight: .medium))
                            .foregroundStyle(.white.opacity(0.55))
                    }
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(.white.opacity(0.18), lineWidth: 1)
        }
        .shadow(color: bloom, radius: max(8, size * 0.55), x: 0, y: 0)
        .shadow(color: bloom, radius: max(4, size * 0.25), x: 0, y: 0)
    }
}
