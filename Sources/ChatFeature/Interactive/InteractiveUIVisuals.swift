import Charts
import OdyKit
import SwiftUI

struct InteractiveUIChart: View {
    let node: InteractiveUINode
    let values: InteractiveUIState
    @Environment(\.toneInk) private var ink

    private struct Point: Identifiable {
        let id: String
        let label: String
        let value: Double
        let tone: String
    }

    private struct Series: Identifiable {
        let id: Int
        let label: String
        let color: Color
        let points: [Point]

        var stroke: StrokeStyle {
            let patterns: [[CGFloat]] = [[], [5, 3], [2, 3], [8, 3], [6, 2, 2, 2], [1, 3]]
            return StrokeStyle(lineWidth: 2, lineCap: .round, dash: patterns[id])
        }
    }

    var body: some View {
        let named = node.children.filter { $0.type == .series }
        let grouped = !named.isEmpty
        let series = (grouped ? named : [node]).enumerated().map { index, item in
            Series(
                id: index,
                label: item.text("label"),
                color: interactiveUIColor(item.text("tone"), accent: ink, fallback: palette[index]),
                points: item.children.enumerated().compactMap { position, point in
                    guard let value = point.value(lookup: values.value) else { return nil }
                    let label = point.text("label")
                    return Point(id: grouped ? label : String(position), label: label, value: value, tone: point.text("tone"))
                }
            )
        }
        let allPoints = series.flatMap(\.points)
        if !allPoints.isEmpty {
            let domain = chartDomain(allPoints.map(\.value))
            VStack(alignment: .leading, spacing: 10) {
                Text(verbatim: node.text("label")).font(.headline).accessibilityAddTraits(.isHeader)
                plot(series, grouped: grouped, domain: domain)
                    .accessibilityHidden(true)
                ForEach(series) { item in
                    readout(item, grouped: grouped)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var palette: [Color] { [ink, .teal, .purple, .orange, .blue, .pink] }

    private func chartDomain(_ quantities: [Double]) -> ClosedRange<Double> {
        let minimum = quantities.min() ?? 0
        let maximum = quantities.max() ?? 0
        if node.type == .barChart {
            let low = min(0, minimum)
            let high = max(0, maximum, node.number("max"))
            return low...(high == low ? low + 1 : high)
        }
        let spread = maximum - minimum
        let padding = spread > 0 ? spread * 0.12 : (maximum == 0 ? 1 : abs(maximum) * 0.08)
        return (minimum - padding)...(maximum + padding)
    }

    private func plot(_ series: [Series], grouped: Bool, domain: ClosedRange<Double>) -> some View {
        let isBar = node.type == .barChart
        let categories = (grouped ? node.children.flatMap(\.children) : node.children).enumerated().map { index, point in
            let label = point.text("label")
            return (id: grouped ? label : String(index), label: label)
        }
        var seen = Set<String>()
        let ids = categories.map(\.id).filter { seen.insert($0).inserted }
        let order = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, $0) })
        let labels = Dictionary(categories.map { ($0.id, $0.label) }, uniquingKeysWith: { first, _ in first })
        let tickStep = max(1, Int(ceil(Double(ids.count - 1) / 3)))
        let ticks = ids.enumerated().filter { $0.offset % tickStep == 0 || $0.offset == ids.count - 1 }.map(\.element)
        return Chart {
            if domain.contains(0) {
                RuleMark(y: .value("Zero", 0))
                    .foregroundStyle(.secondary.opacity(0.35))
            }
            ForEach(series) { item in
                ForEach(item.points.sorted { order[$0.id, default: 0] < order[$1.id, default: 0] }) { point in
                    let color = grouped ? item.color : interactiveUIColor(point.tone, accent: ink)
                    if isBar {
                        BarMark(x: .value("Category", point.id), y: .value("Value", point.value))
                            .position(by: .value("Series", String(item.id)), axis: .horizontal, span: .ratio(0.8))
                            .foregroundStyle(color)
                            .cornerRadius(3)
                    } else {
                        LineMark(x: .value("Category", point.id), y: .value("Value", point.value), series: .value("Series", item.id))
                            .lineStyle(item.stroke)
                            .foregroundStyle(item.color)
                        PointMark(x: .value("Category", point.id), y: .value("Value", point.value))
                            .foregroundStyle(color)
                            .symbolSize(18)
                    }
                }
            }
        }
        .chartXScale(domain: ids)
        .chartYScale(domain: domain)
        .chartPlotStyle { $0.clipped() }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) {
                AxisGridLine()
                AxisValueLabel(format: FloatingPointFormatStyle<Double>.number.notation(.compactName))
            }
        }
        .chartXAxis {
            AxisMarks(values: ticks) { value in
                AxisValueLabel {
                    if let id = value.as(String.self), let label = labels[id] {
                        Text(verbatim: label.count > 12 ? String(label.prefix(11)) + "…" : label)
                            .lineLimit(1)
                    }
                }
            }
        }
        .chartLegend(.hidden)
        .frame(height: 160)
        .transaction { $0.animation = nil }
    }

    private func readout(_ item: Series, grouped: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if grouped {
                HStack(spacing: 6) {
                    if node.type == .barChart {
                        RoundedRectangle(cornerRadius: 2).fill(item.color).frame(width: 8, height: 8)
                            .accessibilityHidden(true)
                    } else {
                        Path { line in
                            line.move(to: CGPoint(x: 1, y: 2))
                            line.addLine(to: CGPoint(x: 15, y: 2))
                        }
                        .stroke(item.color, style: item.stroke)
                        .frame(width: 16, height: 4)
                        .accessibilityHidden(true)
                    }
                    Text(verbatim: item.label).font(.caption.weight(.semibold)).accessibilityAddTraits(.isHeader)
                }
            }
            ForEach(item.points) { point in
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: point.label).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Text(verbatim: interactiveUINumber(point.value) + node.text("suffix")).monospacedDigit()
                }
                .font(.subheadline)
                .accessibilityElement(children: .combine)
            }
        }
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
                .accessibilityLabel("ios:chat.interactiveUI.expandDiagram")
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
                        Button("ios:chat.interactiveUI.done", systemImage: "checkmark") { expanded = false }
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
        case .layer:
            for shape in child.children { draw(shape, in: context) }
        case .badge:
            let text = child.text("text")
            let width = max(22, CGFloat(text.count) * 10 + 10)
            let box = CGRect(x: x, y: y, width: width, height: 16)
            let badgeColor = interactiveUIColor(child.text("tone"), accent: ink, fallback: ink)
            context.fill(RoundedRectangle(cornerRadius: 3).path(in: box), with: .color(badgeColor))
            context.draw(Text(verbatim: text).font(.system(size: 11, weight: .semibold)).foregroundStyle(.background), at: CGPoint(x: box.midX, y: box.midY))
        case .rect:
            let width = child.number("width"), height = child.number("height")
            let box = CGRect(x: x, y: y, width: width, height: height)
            let radius = child.props["rx"]?.numberValue ?? 6
            let opacity = child.props["opacity"]?.numberValue ?? 1
            let path = RoundedRectangle(cornerRadius: min(radius, width / 2, height / 2)).path(in: box)
            let stroke = interactiveUIColor(child.text("stroke"), accent: ink, fallback: color)
            if child.text("fill") != "none" {
                let strength = child.text("fill") == "solid" ? 1.0 : 0.15
                context.fill(path, with: .color(color.opacity(strength * opacity)))
            }
            context.stroke(path, with: .color(stroke.opacity(0.75 * opacity)), style: StrokeStyle(lineWidth: 1, dash: child.text("dash") == "dashed" ? [4, 3] : []))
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
