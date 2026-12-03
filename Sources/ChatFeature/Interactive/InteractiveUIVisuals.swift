import OdyKit
import SwiftUI

struct InteractiveUIChart: View {
    let node: InteractiveUINode
    let values: InteractiveUIState
    @Environment(\.toneInk) private var ink

    private struct Point {
        let label: String
        let value: Double
        let tone: String
    }

    var body: some View {
        let points = node.children.compactMap { point in
            point.value(lookup: values.value).map { Point(label: point.text("label"), value: $0, tone: point.text("tone")) }
        }
        if !points.isEmpty {
            let low = min(0, points.map(\.value).min() ?? 0)
            let high = max(node.number("max"), points.map(\.value).max() ?? 0)
            let span = max(high - low, .leastNonzeroMagnitude)
            VStack(alignment: .leading, spacing: 10) {
                Text(verbatim: node.text("label")).font(.headline).accessibilityAddTraits(.isHeader)
                if node.type == .lineChart {
                    trend(points, low: low, span: span)
                }
                ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(verbatim: point.label).foregroundStyle(.secondary)
                            Spacer()
                            Text(verbatim: interactiveUINumber(point.value) + node.text("suffix")).monospacedDigit()
                        }
                        .font(.subheadline)
                        .accessibilityElement(children: .combine)
                        if node.type == .barChart {
                            GeometryReader { proxy in
                                Capsule().fill(.fill.tertiary)
                                    .overlay(alignment: .leading) {
                                        Capsule()
                                            .fill(interactiveUIColor(point.tone, accent: ink, fallback: .secondary))
                                            .frame(width: proxy.size.width * abs(point.value / span))
                                            .offset(x: proxy.size.width * (min(0, point.value) - low) / span)
                                    }
                            }
                            .frame(height: 8)
                            .accessibilityHidden(true)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func trend(_ points: [Point], low: Double, span: Double) -> some View {
        Canvas { context, size in
            let width = max(size.width - 8, 1)
            let height = max(size.height - 8, 1)
            func y(_ value: Double) -> CGFloat { size.height - 4 - ((value - low) / span) * height }
            let positions = points.enumerated().map { index, point in
                CGPoint(
                    x: 4 + width * (points.count == 1 ? 0.5 : Double(index) / Double(points.count - 1)),
                    y: y(point.value))
            }
            context.stroke(Path { line in
                line.move(to: CGPoint(x: 4, y: y(0)))
                line.addLine(to: CGPoint(x: size.width - 4, y: y(0)))
            }, with: .color(.secondary.opacity(0.3)))
            context.stroke(Path { $0.addLines(positions) }, with: .color(ink), lineWidth: 2)
            for (position, point) in zip(positions, points) {
                let dot = CGRect(x: position.x - 3, y: position.y - 3, width: 6, height: 6)
                context.fill(Path(ellipseIn: dot), with: .color(interactiveUIColor(point.tone, accent: ink, fallback: .secondary)))
            }
        }
        .frame(height: 110)
        .accessibilityHidden(true)
    }
}

struct InteractiveUIDiagram: View {
    let node: InteractiveUINode

    @Environment(\.toneInk) private var ink
    @State private var expanded = false

    private var width: Double { node.number("width") }
    private var height: Double { node.number("height") }

    var body: some View {
        let label = node.text("label")
        let summary = node.children.flatMap { [$0.text("text"), $0.text("detail")] }
            .filter { !$0.isEmpty }.joined(separator: ", ")
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Text(verbatim: label)
                    .font(.subheadline.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button {
                    expanded = true
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.caption.weight(.semibold))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Expand diagram")
            }
            drawing
                .aspectRatio(width / height, contentMode: .fit)
                .accessibilityLabel(Text(verbatim: summary))
        }
        .sheet(isPresented: $expanded) {
            NavigationStack {
                ScrollView([.vertical, .horizontal]) {
                    drawing
                        .frame(width: max(width, 360), height: max(width, 360) * height / width)
                        .padding()
                        .accessibilityLabel(Text(verbatim: summary))
                }
                .navigationTitle(Text(verbatim: label))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", systemImage: "checkmark") { expanded = false }
                    }
                }
            }
        }
    }

    private var drawing: some View {
        Canvas { context, size in
            var drawing = context
            let scale = min(size.width / width, size.height / height)
            guard scale.isFinite, scale > 0 else { return }
            drawing.translateBy(x: (size.width - width * scale) / 2, y: (size.height - height * scale) / 2)
            drawing.scaleBy(x: scale, y: scale)
            for child in node.children { draw(child, in: drawing) }
        }
        .accessibilityElement(children: .ignore)
    }

    private func draw(_ child: InteractiveUINode, in context: GraphicsContext) {
        let x = child.number("x"), y = child.number("y")
        let color = interactiveUIColor(child.text("tone"), accent: ink, fallback: .secondary)
        switch child.type {
        case .rect:
            let width = child.number("width"), height = child.number("height")
            let box = CGRect(x: x, y: y, width: width, height: height)
            let path = RoundedRectangle(cornerRadius: 6).path(in: box)
            context.fill(path, with: .color(color.opacity(0.15)))
            context.stroke(path, with: .color(color.opacity(0.75)))
            let title = child.text("text")
            let detail = child.text("detail")
            if !title.isEmpty {
                let content = box.insetBy(dx: min(8, width / 4), dy: min(5, height / 4))
                let titleText = context.resolve(Text(verbatim: title).font(.system(size: 14, weight: .semibold)))
                let detailText = context.resolve(Text(verbatim: detail).font(.system(size: 12)).foregroundStyle(.secondary))
                let titleSize = titleText.measure(in: CGSize(width: content.width, height: content.height))
                let detailSize = detail.isEmpty ? .zero : detailText.measure(in: content.size)
                let gap: CGFloat = detail.isEmpty ? 0 : 3
                let top = max(content.minY, content.midY - (titleSize.height + gap + detailSize.height) / 2)
                context.draw(titleText, in: CGRect(x: content.midX - titleSize.width / 2, y: top,
                    width: titleSize.width, height: min(titleSize.height, content.maxY - top)))
                let detailY = top + titleSize.height + gap
                if !detail.isEmpty, detailY < content.maxY {
                    context.draw(detailText, in: CGRect(x: content.midX - detailSize.width / 2, y: detailY,
                        width: detailSize.width, height: min(detailSize.height, content.maxY - detailY)))
                }
            }
        case .line:
            let path = Path { path in
                path.move(to: CGPoint(x: child.number("x1"), y: child.number("y1")))
                path.addLine(to: CGPoint(x: child.number("x2"), y: child.number("y2")))
            }
            context.stroke(path, with: .color(color), lineWidth: 1.5)
        case .circle:
            let radius = child.number("radius")
            let path = Path(ellipseIn: CGRect(x: child.number("cx") - radius, y: child.number("cy") - radius,
                width: radius * 2, height: radius * 2))
            context.fill(path, with: .color(color))
        case .label:
            let anchor: UnitPoint = switch child.text("anchor") {
            case "start": .leading
            case "end": .trailing
            default: .center
            }
            context.draw(Text(verbatim: child.text("text")).font(.system(size: 14)), at: CGPoint(x: x, y: y), anchor: anchor)
        case .path:
            let path = SVGPath.path(child.text("d"))
            if child.text("fill") == "solid" { context.fill(path, with: .color(color)) }
            context.stroke(path, with: .color(color), lineWidth: 1.5)
        default:
            break
        }
    }
}
