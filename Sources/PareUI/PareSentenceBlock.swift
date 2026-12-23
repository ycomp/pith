import SwiftUI
import PithCore

/// The sentence, the hint below it, and the target picker when it is open.
struct PareSentenceBlock: View {
    @Bindable var model: PareModel
    let width: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var scaledHint: CGFloat = 17
    @ScaledMetric(relativeTo: .title3) private var scaledSubtitle: CGFloat = 22

    @State private var customText = ""

    private var hintSize: CGFloat { min(scaledHint, 30) }
    private var subtitleSize: CGFloat { min(scaledSubtitle, 36) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PareSentenceView(model: model, width: width)

            if showsHint {
                Text(hintText)
                    .font(.system(size: hintSize))
                    .foregroundStyle(PareTheme.Color.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 26)
                    .accessibilityLabel(hintText)
            }

            if let subtitle = subtitleText {
                Text(subtitle)
                    .font(.system(size: subtitleSize))
                    .foregroundStyle(PareTheme.Color.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, showsHint ? 4 : 26)
                    .accessibilityLabel(subtitle)
            }

            if model.target.kind == .custom, !model.targetPickerOpen, !model.isDone {
                customField.padding(.top, 10)
            }

            if model.targetPickerOpen, !model.isDone {
                PareTargetPicker(model: model, fileKind: model.file?.kind)
                    .padding(.top, 28)
                    .transition(.opacity)
            }
        }
    }

    // MARK: Hint

    private var hintText: String {
        guard let file = model.file else { return "Tap a word to start." }

        if model.alreadyFits {
            return model.target.alreadyFitsText(for: file.kind)
        }

        switch model.phase {
        case .failed(let message):
            return message

        case .done(let result):
            if result.fit {
                return "\(ByteSize.string(result.beforeBytes)) → \(ByteSize.string(result.afterBytes))"
            }
            let smallest = ByteSize.string(result.smallestBytes ?? result.afterBytes)
            if model.target.isHalfSize {
                return "Couldn’t get to half size. Smallest was \(smallest)."
            }
            return "Couldn’t get under \(model.target.limitText(for: file.kind)). Smallest was \(smallest)."

        case .running(let progress):
            let goal = model.aboutBytes ?? model.goalBytes ?? Int64(Double(file.bytes) * 0.25)
            let eased = 1 - pow(1 - min(max(progress, 0), 1), 3)
            let counted = Int64(Double(file.bytes) + (Double(goal) - Double(file.bytes)) * eased)
            return "\(ByteSize.string(counted)) → \(ByteSize.string(goal))"

        case .idle:
            return "\(ByteSize.string(file.bytes)) → \(model.goalText)"
        }
    }

    /// A finished fit reads as one calm line: before, after, and how much went.
    private var showsHint: Bool {
        guard let result = model.doneResult else { return true }
        return !result.fit
    }

    private var subtitleText: String? {
        guard let result = model.doneResult, result.fit else { return nil }
        let before = ByteSize.string(result.beforeBytes)
        let after = ByteSize.string(result.afterBytes)
        return "\(before) → \(after) · \(ByteSize.change(from: result.beforeBytes, to: result.afterBytes))"
    }

    // MARK: Custom size

    private var customField: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("Fit into")
                .font(.system(size: hintSize))
                .foregroundStyle(PareTheme.Color.ink2)
            TextField("25", text: $customText)
                .font(.system(size: hintSize, weight: .semibold))
                .foregroundStyle(PareTheme.Color.accent)
                .multilineTextAlignment(.center)
                .frame(width: max(60, hintSize * 3.4))
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(PareTheme.Color.accent)
                        .frame(height: 2)
                        .padding(.bottom, 1)
                }
                .accessibilityLabel("Custom size in megabytes")
            Text("MB")
                .font(.system(size: hintSize))
                .foregroundStyle(PareTheme.Color.ink2)
        }
        .onAppear { customText = PareTarget.megabytes(model.target.customMB) }
        .onChange(of: customText) { _, text in
            model.updateCustomText(text)
        }
        .onChange(of: model.target.customMB) { _, value in
            let text = PareTarget.megabytes(value)
            if customText != text, Double(customText.replacingOccurrences(of: ",", with: ".")) != value {
                customText = text
            }
        }
    }
}

// MARK: - Target picker

/// The vertical word picker: a few rows, the chosen word bright and
/// its neighbours fading with distance. Drag to scroll, tap to choose.
struct PareTargetPicker: View {
    @Bindable var model: PareModel
    let fileKind: FileKind?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title) private var scaledRow: CGFloat = 28
    @ScaledMetric(relativeTo: .body) private var scaledLimit: CGFloat = 17

    @State private var position: CGFloat
    @State private var dragStart: CGFloat?

    init(model: PareModel, fileKind: FileKind?) {
        self.model = model
        self.fileKind = fileKind
        let index = PareTarget.kinds.firstIndex(of: model.target.kind) ?? 0
        _position = State(initialValue: CGFloat(index))
    }

    private var rowSize: CGFloat { min(scaledRow, 36) }
    private var limitSize: CGFloat { min(scaledLimit, 24) }
    private var rowHeight: CGFloat { max(44, rowSize * 1.55) }
    private var lastIndex: Int { PareTarget.kinds.count - 1 }

    private var options: [PareTarget] {
        PareTarget.kinds.map { PareTarget(kind: $0, customMB: model.target.customMB) }
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                ForEach(Array(options.enumerated()), id: \.offset) { index, target in
                    Button {
                        choose(index)
                    } label: {
                        row(target)
                    }
                    .buttonStyle(.plain)
                    .frame(width: geo.size.width, height: rowHeight, alignment: .leading)
                    .opacity(opacity(at: index))
                    .offset(y: (CGFloat(index) - position) * rowHeight)
                    .allowsHitTesting(abs(CGFloat(index) - position) < 2.4)
                    .accessibilityLabel(targetAccessibility(target))
                    .accessibilityAddTraits(Int(position.rounded()) == index ? .isSelected : [])
                    .accessibilityHidden(abs(CGFloat(index) - position) > 2.5)
                }
            }
        }
        .frame(height: rowHeight * 5)
        .clipped()
        .mask(bottomFade)
        .contentShape(Rectangle())
        .gesture(drag)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Where the file needs to fit")
        .onChange(of: model.target.kind) { _, kind in
            guard dragStart == nil, let index = PareTarget.kinds.firstIndex(of: kind) else { return }
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : PareTheme.spring) {
                position = CGFloat(index)
            }
        }
    }

    private func row(_ target: PareTarget) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(target.name)
                .font(.system(size: rowSize, weight: .semibold))
                .tracking(-0.3)
                .foregroundStyle(PareTheme.Color.ink)
                .fixedSize()
            Text("· \(target.limitText(for: fileKind))")
                .font(.system(size: limitSize))
                .foregroundStyle(PareTheme.Color.ink2)
                .fixedSize()
        }
        .contentShape(Rectangle())
    }

    private func targetAccessibility(_ target: PareTarget) -> String {
        "\(target.name), \(target.limitText(for: fileKind))"
    }

    private func opacity(at index: Int) -> Double {
        let distance = abs(CGFloat(index) - position)
        let stops: [Double] = [1, 0.55, 0.35, 0.22, 0.12]
        if distance >= 4 { return 0.06 }
        let low = Int(floor(distance))
        let fraction = Double(distance - CGFloat(low))
        let next = min(low + 1, stops.count - 1)
        return stops[low] + (stops[next] - stops[low]) * fraction
    }

    private var bottomFade: some View {
        LinearGradient(
            stops: [
                .init(color: .black, location: 0),
                .init(color: .black, location: 0.82),
                .init(color: .clear, location: 1)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                if dragStart == nil { dragStart = position }
                let raw = (dragStart ?? position) - value.translation.height / rowHeight
                position = min(max(raw, 0), CGFloat(lastIndex))
            }
            .onEnded { _ in
                let index = min(max(Int(position.rounded()), 0), lastIndex)
                withAnimation(reduceMotion ? .easeOut(duration: 0.2) : PareTheme.spring) {
                    position = CGFloat(index)
                }
                dragStart = nil
                model.selectTarget(options[index], closePicker: false)
            }
    }

    private func choose(_ index: Int) {
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : PareTheme.spring) {
            position = CGFloat(index)
        }
        model.selectTarget(options[index], closePicker: false)
        // Let the chosen word land before the picker goes away.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(240))
            withAnimation(PareTheme.fade) { model.targetPickerOpen = false }
        }
    }
}
