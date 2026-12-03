import MarkdownKit
import SwiftUI

struct InteractiveUINodes: View {
    let nodes: [InteractiveUINode]
    let values: [String: Double]
    let media: InteractiveUIMediaIndex
    let citations: InteractiveUICitations
    let setValue: (String, Double) -> Void
    let reset: () -> Void
    var spacing: CGFloat = 10

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) { children }
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var children: some View {
        ForEach(Array(nodes.enumerated()), id: \.offset) { _, node in
            AnyView(item(node))
        }
    }

    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.horizontalSizeClass) private var widthClass

    @ViewBuilder
    private func item(_ node: InteractiveUINode) -> some View {
        let nested = InteractiveUINodes(
            nodes: node.children, values: values, media: media, citations: citations, setValue: setValue, reset: reset,
            spacing: gap(node))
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
            MarkdownView(
                text: node.text("text"), citations: citations.values, isStreaming: false, onCitationTap: citations.onTap
            )
            .environment(\.markdownFencedBlocks, nil)
        case .divider:
            Divider()
        case .slider:
            slider(node)
        case .metric:
            if let value = node.value(in: values) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: node.text("label")).font(.subheadline).foregroundStyle(.secondary)
                    Text(verbatim: formatted(value, node: node))
                        .font(.title2.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(interactiveUIColor(node.text("tone"), fallback: .primary))
                }
                .accessibilityElement(children: .combine)
            }
        case .button:
            Button(action: reset) {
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
                InteractiveUIMedia(item: item, node: node)
            }
        case .question, .option, .point, .rect, .line, .circle, .path, .label:
            EmptyView()
        }
    }

    private func slider(_ node: InteractiveUINode) -> some View {
        let label = node.text("label")
        let name = node.text("bind")
        let value = values[name] ?? node.number("default")
        let displayed = interactiveUINumber(value) + node.text("suffix")
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: label).font(.subheadline)
                Spacer()
                Text(verbatim: displayed).font(.subheadline.weight(.semibold)).monospacedDigit()
            }
            .accessibilityHidden(true)
            Slider(
                value: Binding(get: { value }, set: { setValue(name, $0) }),
                in: node.number("min")...node.number("max"),
                step: node.number("step")
            ) {
                Text(verbatim: label)
            }
            .accessibilityValue(Text(verbatim: displayed))
        }
    }

    private func gap(_ node: InteractiveUINode) -> CGFloat {
        switch node.text("gap") {
        case "small": 6
        case "large": 16
        default: 10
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
                                Text(verbatim: node.text(correct ? "correct" : "incorrect")).fontWeight(.semibold)
                                Text(verbatim: question.text("explanation"))
                            }
                        } icon: {
                            Image(systemName: correct ? "checkmark.circle" : "info.circle")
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
                    Text(verbatim: node.text("submit")).frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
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
        let label = node.text(answers.submitted ? "score" : "progress")
        return Text(verbatim: "\(label) \(count.formatted())/\(node.children.count.formatted())")
            .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
    }
}

func interactiveUINumber(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(0...2)))
}

func interactiveUIColor(_ tone: String, fallback: Color = .accentColor) -> Color {
    switch tone {
    case "accent": .accentColor
    case "positive": .green
    case "caution": .orange
    case "neutral": .secondary
    default: fallback
    }
}

extension View {
    func interactiveUICard() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(CardStyle.inset)
            .background(.fill.quaternary, in: CardStyle.shape)
    }
}
