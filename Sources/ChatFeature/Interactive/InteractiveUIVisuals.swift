import OdyKit
import SwiftUI

struct InteractiveUIChart: View {
    let node: InteractiveUINode
    let values: [String: Double]

    private struct Point {
        let label: String
        let value: Double
        let tone: String
    }

    var body: some View {
        let points = node.children.compactMap { point in
            point.value(in: values).map { Point(label: point.text("label"), value: $0, tone: point.text("tone")) }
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
                                            .fill(interactiveUIColor(point.tone))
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
            context.stroke(Path { $0.addLines(positions) }, with: .color(.accentColor), lineWidth: 2)
            for (position, point) in zip(positions, points) {
                let dot = CGRect(x: position.x - 3, y: position.y - 3, width: 6, height: 6)
                context.fill(Path(ellipseIn: dot), with: .color(interactiveUIColor(point.tone)))
            }
        }
        .frame(height: 110)
        .accessibilityHidden(true)
    }
}

struct InteractiveUIDiagram: View {
    let node: InteractiveUINode

    var body: some View {
        let width = node.number("width")
        let height = node.number("height")
        let shortDescription = node.children.flatMap { [ $0.text("text"), $0.text("detail") ] }
            .filter { !$0.isEmpty }.joined(separator: ", ")
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: node.text("label")).font(.headline).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal) {
                Canvas { context, size in
                    var drawing = context
                    let scale = min(size.width / width, size.height / height)
                    guard scale.isFinite else { return }
                    drawing.scaleBy(x: scale, y: scale)
                    for child in node.children {
                        draw(child, in: drawing)
                    }
                }
                .frame(width: min(max(width, 180), 1_200), height: min(max(height, 100), 420))
            }
            .accessibilityLabel(Text(verbatim: shortDescription))
        }
    }

    private func draw(_ child: InteractiveUINode, in context: GraphicsContext) {
        let x = child.number("x"), y = child.number("y")
        let color = interactiveUIColor(child.text("tone"), fallback: .secondary)
        switch child.type {
        case .rect:
            let width = child.number("width"), height = child.number("height")
            let box = CGRect(x: x, y: y, width: width, height: height)
            let path = RoundedRectangle(cornerRadius: 6).path(in: box)
            context.fill(path, with: .color(color.opacity(0.15)))
            context.stroke(path, with: .color(color.opacity(0.75)))
            let label = [child.text("text"), child.text("detail")].filter { !$0.isEmpty }.joined(separator: "\n")
            if !label.isEmpty {
                let text = context.resolve(Text(verbatim: label).font(.subheadline))
                context.draw(text, in: box.insetBy(dx: min(6, width / 3), dy: min(4, height / 3)))
            }
        case .line:
            let path = Path { path in
                path.move(to: CGPoint(x: child.number("x1"), y: child.number("y1")))
                path.addLine(to: CGPoint(x: child.number("x2"), y: child.number("y2")))
            }
            context.stroke(path, with: .color(color), lineWidth: 1.5)
        case .circle:
            let radius = child.number("radius")
            let path = Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
            context.fill(path, with: .color(color))
        case .label:
            let anchor: UnitPoint = switch child.text("anchor") {
            case "start": .leading
            case "end": .trailing
            default: .center
            }
            context.draw(Text(verbatim: child.text("text")).font(.subheadline), at: CGPoint(x: x, y: y), anchor: anchor)
        case .path:
            let path = SVGPath.path(child.text("d"))
            if child.text("fill") == "solid" { context.fill(path, with: .color(color)) }
            context.stroke(path, with: .color(color), lineWidth: 1.5)
        default:
            break
        }
    }
}
