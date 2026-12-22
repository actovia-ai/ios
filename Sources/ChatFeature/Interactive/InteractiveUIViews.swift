import MarkdownKit
import SwiftUI
import UIKit

struct InteractiveUINodes: View {
    let nodes: [InteractiveUINode]
    let values: InteractiveUIState
    let media: InteractiveUIMediaIndex
    let citations: InteractiveUICitations
    var spacing: CGFloat = 10
    var captionedMedia = false
    var streaming = false

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) { children }
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private struct IdentifiedNode: Identifiable {
        let id: String
        let node: InteractiveUINode
    }

    private var children: some View {
        ForEach(nodes.enumerated().map { index, node in
            IdentifiedNode(id: node.key ?? "\(node.type.rawValue)-\(index)", node: node)
        }) { entry in
            AnyView(item(entry.node, thumbnailOnly: captionedMedia)
                .modifier(InteractiveStreamEntrance(streaming: streaming))
                .frame(maxWidth: captionedMedia && entry.node.type == .stack ? .infinity : nil, alignment: .leading)
                .layoutPriority(captionedMedia && entry.node.type == .stack ? 1 : 0))
        }
    }

    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.horizontalSizeClass) private var widthClass

    @ViewBuilder
    private func item(_ node: InteractiveUINode, thumbnailOnly: Bool = false) -> some View {
        // The desktop treats a compact media + text stack as one illustrated row.
        // ViewThatFits measures the ideal width of Markdown text, which can be
        // very large even though it happily wraps in a constrained column.
        let mediaRow = node.type == .row && node.children.count == 2
            && node.children.contains { $0.type == .media && $0.text("size") == "compact" }
            && node.children.contains { child in
                child.type == .stack && child.children.contains { $0.type == .heading || $0.type == .text }
            }
        let iconRow = node.type == .row && node.children.count == 2
            && node.children.contains { $0.type == .icon }
            && node.children.contains { $0.type == .text || $0.type == .heading || $0.type == .stack }
        let nested = InteractiveUINodes(
            nodes: node.children, values: values, media: media, citations: citations,
            spacing: gap(node), captionedMedia: mediaRow, streaming: streaming)
        switch node.type {
        case .card:
            VStack(alignment: .leading, spacing: 12) {
                if !node.text("title").isEmpty {
                    Text(verbatim: node.text("title")).font(.headline).accessibilityAddTraits(.isHeader)
                }
                nested
            }
            .interactiveUICard()
        case .stack:
            nested
        case .row:
            if dynamicType.isAccessibilitySize {
                nested
            } else if mediaRow || iconRow {
                HStack(alignment: mediaRow ? .center : .top, spacing: gap(node)) {
                    if iconRow {
                        ForEach(Array(node.children.enumerated()), id: \.offset) { _, child in
                            if child.type == .icon {
                                AnyView(item(child)).fixedSize()
                            } else {
                                AnyView(item(child)).frame(maxWidth: .infinity, alignment: .leading).layoutPriority(1)
                            }
                        }
                    } else {
                        nested.children
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: gap(node)) {
                        nested.children
                    }
                    nested
                }
            }
        case .grid:
            let count = dynamicType.isAccessibilitySize ? 1 : (node.text("columns") == "3" && widthClass == .regular ? 3 : 2)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap(node), alignment: .topLeading), count: count), spacing: gap(node)) {
                nested.children
            }
        case .heading:
            Text(verbatim: node.text("text")).font(.headline).accessibilityAddTraits(.isHeader)
        case .text:
            if node.boundText == true {
                Text(verbatim: node.text("text"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            } else {
                MarkdownView(
                    text: node.text("text"), citations: citations.values, isStreaming: false, onCitationTap: citations.onTap
                )
                .environment(\.markdownFencedBlocks, nil)
            }
        case .icon:
            InteractiveUIIcon(node: node)
        case .divider:
            Divider()
        case .details:
            DisclosureGroup {
                nested.padding(.top, 6)
            } label: {
                Text(verbatim: node.text("label")).font(.subheadline.weight(.medium))
            }
        case .select, .radioGroup, .toggle:
            if let binding = values.bindings[node.text("bind")] {
                InteractiveUIChoiceControl(node: node, binding: binding)
            }
        case .progress:
            InteractiveUIProgress(node: node, values: values)
        case .status:
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: node.matched == true ? "checkmark.circle" : "xmark.circle")  // l10n:ignore: SF Symbols
                    .foregroundStyle(node.matched == true ? Color.green : Color.red)
                    .accessibilityHidden(true)
                Text(verbatim: node.text("label")).font(.subheadline)
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue(Text(verbatim: node.text(node.matched == true ? "present" : "missing")))  // l10n:ignore: protocol keys
        case .slider:
            if let binding = values.bindings[node.text("bind")] {
                InteractiveUISlider(node: node, binding: binding)
            }
        case .metric:
            InteractiveUIMetric(node: node, values: values)
        case .button:
            Button(action: values.reset) {
                Text(verbatim: node.text("text")).frame(minHeight: 32)
            }
            .buttonStyle(.bordered)
        case .quiz:
            InteractiveUIQuiz(node: node)
        case .barChart, .lineChart:
            InteractiveUIChart(node: node, values: values)
        case .diagram:
            InteractiveUIDiagram(node: node)
        case .media:
            if let item = media.byRef[node.text("ref")] {
                InteractiveUIMedia(item: item, node: node, thumbnailOnly: thumbnailOnly, pictures: media.pictures)
            }
        case .question, .option, .series, .point, .rect, .line, .circle, .path, .label, .layer, .badge, .choice, .data, .list:
            EmptyView()
        }
    }

    private func gap(_ node: InteractiveUINode) -> CGFloat {
        switch node.text("gap") {
        case "small": 6
        case "large": 16
        default: 10
        }
    }

}

/// Only insertion fades. Updating a stable streamed node does not restart its
/// entrance, and opacity has no effect on the transcript's layout or height.
private struct InteractiveStreamEntrance: ViewModifier {
    let streaming: Bool
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(streaming && !reduceMotion && !appeared ? 0.35 : 1)
            .onAppear {
                guard !appeared else { return }
                withAnimation(streaming && !reduceMotion ? .easeOut(duration: 0.18) : nil) {
                    appeared = true
                }
            }
    }
}

private struct InteractiveUIChoiceControl: View {
    let node: InteractiveUINode
    @Bindable var binding: InteractiveUIValue

    var body: some View {
        if node.type == .toggle {
            Toggle(isOn: Binding(get: { binding.current != 0 }, set: { binding.current = $0 ? 1 : 0 })) {
                Text(verbatim: node.text("label"))
            }
        } else if node.type == .radioGroup {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: node.text("label")).font(.subheadline.weight(.medium))
                ForEach(Array(node.children.enumerated()), id: \.offset) { _, choice in
                    let value = choice.number("value")
                    InteractiveOptionRow(title: choice.text("label"), isMulti: false,
                        isOn: binding.current == value, isEnabled: true) { binding.current = value }
                }
            }
            .accessibilityElement(children: .contain)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: node.text("label")).font(.subheadline.weight(.medium))
                Picker(selection: $binding.current) {
                    ForEach(Array(node.children.enumerated()), id: \.offset) { _, choice in
                        Text(verbatim: choice.text("label")).tag(choice.number("value"))
                    }
                } label: { Text(verbatim: node.text("label")) }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .accessibilityLabel(Text(verbatim: node.text("label")))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

private struct InteractiveUIProgress: View {
    let node: InteractiveUINode
    let values: InteractiveUIState
    @Environment(\.toneInk) private var ink
    var body: some View {
        let maximum = node.props["max"]?.numberValue ?? 1
        let value = node.value(lookup: values.value).map { min(maximum, max(0, $0)) }
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(verbatim: node.text("label"))
                Spacer()
                if let value { Text(verbatim: (value / maximum).formatted(.percent.precision(.fractionLength(0...2)))).monospacedDigit() }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            ProgressView(value: value ?? 0, total: maximum)
                .tint(interactiveUIColor(node.text("tone"), accent: ink))
                .accessibilityLabel(Text(verbatim: node.text("label")))
        }
    }
}

private struct InteractiveUIIcon: View {
    let node: InteractiveUINode
    @Environment(\.toneInk) private var ink
    @ScaledMetric(relativeTo: .body) private var baseSize: CGFloat = 20

    var body: some View {
        let label = node.text("label")
        InteractiveHugeiconView(name: node.text("name"), size: size, color: color)
            .fixedSize()
            .accessibilityLabel(Text(verbatim: label))
            .accessibilityHidden(label.isEmpty)
    }

    private var size: CGFloat {
        switch node.text("size") {
        case "small": baseSize * 0.8
        case "large": baseSize * 1.4
        default: baseSize
        }
    }

    private var color: Color {
        let tone = node.text("tone")
        return tone == "neutral" ? .primary : interactiveUIColor(tone, accent: ink, fallback: .primary)
    }
}

private struct InteractiveUIMetric: View {
    let node: InteractiveUINode
    let values: InteractiveUIState
    @Environment(\.toneInk) private var ink

    var body: some View {
        if let value = node.value(lookup: values.value) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: node.text("label")).font(.subheadline).foregroundStyle(.secondary)
                Text(verbatim: formatted(value, node: node))
                    .font(.title2.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(interactiveUIColor(node.text("tone"), accent: ink, fallback: .primary))
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func formatted(_ value: Double, node: InteractiveUINode) -> String {
        let number: String
        switch node.text("format") {
        case "currency":
            let currency = node.text("currency")
            number = value.formatted(.currency(code: currency.isEmpty ? "USD" : currency))
        case "percent":
            number = value.formatted(.percent.precision(.fractionLength(0...2)))
        default:
            number = interactiveUINumber(value)
        }
        return number + node.text("suffix")
    }
}

private struct InteractiveUISlider: View {
    let node: InteractiveUINode
    let binding: InteractiveUIValue
    @Environment(\.toneInk) private var ink

    var body: some View {
        let label = node.text("label")
        let value = binding.current
        let displayed = interactiveUINumber(value) + node.text("suffix")
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: label).foregroundStyle(.secondary)
                Spacer()
                Text(verbatim: displayed).fontWeight(.semibold).monospacedDigit()
            }
            .font(.subheadline)
            .accessibilityHidden(true)
            InteractiveUISliderTrack(
                value: value, minimum: node.number("min"), maximum: node.number("max"), step: node.number("step"),
                label: label, valueDescription: displayed, tint: UIColor(ink)
            ) { value in
                if binding.current != value { binding.current = value }
            }
            .frame(height: 44)
        }
    }
}

private struct InteractiveUISliderTrack: UIViewRepresentable {
    let value: Double
    let minimum: Double
    let maximum: Double
    let step: Double
    let label: String
    let valueDescription: String
    let tint: UIColor
    let onChange: (Double) -> Void

    func makeUIView(context: Context) -> Track {
        let slider = Track()
        slider.minimumValue = 0
        slider.maximumValue = 1
        slider.maximumTrackTintColor = .tertiaryLabel
        slider.setThumbImage(Self.thumb, for: .normal)
        slider.setThumbImage(Self.thumb, for: .highlighted)
        slider.addTarget(slider, action: #selector(Track.changed), for: .valueChanged)
        return slider
    }

    func updateUIView(_ slider: Track, context: Context) {
        slider.accessibilityLabel = label
        slider.accessibilityValue = valueDescription
        slider.minimumTrackTintColor = tint
        slider.onChange = { fraction in
            let snapped = commit(minimum + fraction * (maximum - minimum))
            return (snapped - minimum) / (maximum - minimum)
        }
        slider.onAdjust = { direction in _ = commit(value + direction * step) }
        if !slider.isTracking {
            slider.value = Float((value - minimum) / (maximum - minimum))
        }
    }

    private func commit(_ proposed: Double) -> Double {
        let snapped = minimum + ((proposed - minimum) / step).rounded() * step
        let clamped = min(maximum, max(minimum, snapped))
        onChange(clamped)
        return clamped
    }

    private static let thumb = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { context in
        UIColor.white.setFill()
        context.cgContext.fillEllipse(in: CGRect(x: 1, y: 1, width: 18, height: 18))
        UIColor.black.withAlphaComponent(0.22).setStroke()
        context.cgContext.setLineWidth(1)
        context.cgContext.strokeEllipse(in: CGRect(x: 1.5, y: 1.5, width: 17, height: 17))
    }

    final class Track: UISlider {
        var onChange: (Double) -> Double = { $0 }
        var onAdjust: (Double) -> Void = { _ in }

        override func trackRect(forBounds bounds: CGRect) -> CGRect {
            let track = super.trackRect(forBounds: bounds)
            return CGRect(x: track.minX, y: bounds.midY - 2, width: track.width, height: 4)
        }

        @objc func changed() {
            _ = onChange(Double(value))
        }

        override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
            super.endTracking(touch, with: event)
            value = Float(onChange(Double(value)))
        }

        override func accessibilityIncrement() { onAdjust(1) }
        override func accessibilityDecrement() { onAdjust(-1) }
    }
}

struct InteractiveUIQuizAnswers: Equatable {
    var selections: [Int: Int] = [:]
    var submitted = false

    func isComplete(_ quiz: InteractiveUINode) -> Bool {
        quiz.children.indices.allSatisfy { selections[$0] != nil }
    }

    func isCorrect(_ question: InteractiveUINode, index: Int) -> Bool {
        isCorrectOption(question, index: selections[index])
    }

    func isCorrectOption(_ question: InteractiveUINode, index: Int?) -> Bool {
        guard let index, question.children.indices.contains(index) else { return false }
        return question.children[index].text("correct") == "true"
    }

    func score(_ quiz: InteractiveUINode) -> Int {
        quiz.children.enumerated().filter { isCorrect($0.element, index: $0.offset) }.count
    }
}

private struct InteractiveUIQuiz: View {
    let node: InteractiveUINode
    @State private var answers = InteractiveUIQuizAnswers()
    @Environment(\.accentGlyph) private var glyph

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    title.fixedSize()
                    Spacer(minLength: 12)
                    progress.fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) { title; progress }
            }
            ForEach(Array(node.children.enumerated()), id: \.offset) { index, question in
                if index > 0 { Divider() }
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: question.text("text"))
                        .font(.subheadline.weight(.semibold))
                    ForEach(Array(question.children.enumerated()), id: \.offset) { choice, option in
                        InteractiveOptionRow(
                            title: option.text("text"), isMulti: false, isOn: answers.selections[index] == choice,
                            isEnabled: !answers.submitted
                        ) {
                            answers.selections[index] = choice
                        }
                    }
                    if answers.submitted {
                        let correct = answers.isCorrect(question, index: index)
                        Label {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: node.text(correct ? "correct" : "incorrect")  /* l10n:ignore: protocol keys */).fontWeight(.semibold)
                                Text(verbatim: question.text("explanation"))
                            }
                        } icon: {
                            Image(systemName: correct ? "checkmark.circle" : "info.circle")  // l10n:ignore: SF Symbols
                                .foregroundStyle(correct ? Color.green : Color.orange)
                        }
                        .font(.subheadline)
                    }
                }
                .accessibilityElement(children: .contain)
            }
            if answers.submitted {
                Button {
                    answers = InteractiveUIQuizAnswers()
                } label: {
                    Text(verbatim: node.text("retry")).frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.bordered)
            } else {
                Button {
                    answers.submitted = true
                } label: {
                    Text(verbatim: node.text("submit")).foregroundStyle(glyph).frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
                .toneFill()
                .disabled(!answers.isComplete(node))
            }
        }
        .interactiveUICard()
    }

    private var title: some View {
        Text(verbatim: node.text("title")).font(.headline).accessibilityAddTraits(.isHeader)
    }

    private var progress: some View {
        let count = answers.submitted ? answers.score(node) : answers.selections.count
        let label = node.text(answers.submitted ? "score" : "progress")  // l10n:ignore: protocol keys
        return Text(verbatim: "\(label) \(count.formatted())/\(node.children.count.formatted())")
            .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
    }
}

func interactiveUINumber(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(0...2)))
}

func interactiveUIColor(_ tone: String, accent: Color, fallback: Color? = nil) -> Color {
    switch tone {
    case "accent": accent
    case "positive": .green
    case "caution": .orange
    case "negative": .red
    case "neutral": .secondary
    default: fallback ?? accent
    }
}

extension View {
    func interactiveUICard() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(CardStyle.inset)
            .background(.fill.quaternary, in: CardStyle.shape)
    }
}
