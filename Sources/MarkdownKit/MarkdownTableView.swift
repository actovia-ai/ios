import SwiftUI
import UIKit

struct MarkdownTableView: View {
    let table: MarkdownTable
    let citations: [Int: MarkdownCitation]
    /// Still being written: its cells are drawn by `Text`. Settled, each stands in a text view.
    var isArriving = false

    @ScaledMetric(relativeTo: .subheadline) private var maxCellWidth: CGFloat = 260
    @Environment(\.markdownUnderlinesLinks) private var underlinesLinks

    @State private var viewportWidth: CGFloat = 0

    private var columnCount: Int {
        max(table.header.count, table.rows.map(\.count).max() ?? 0)
    }

    var body: some View {
        ScrollView(.horizontal) {
            MarkdownTableWidth(minimum: viewportWidth) {
                Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                    GridRow {
                        ForEach(0..<columnCount, id: \.self) { column in
                            cell(table.header[safe: column], column: column, isHeader: true)
                        }
                    }
                    ForEach(Array(table.rows.enumerated()), id: \.offset) { _, row in
                        Divider()
                        GridRow {
                            ForEach(0..<columnCount, id: \.self) { column in
                                cell(row[safe: column], column: column, isHeader: false)
                            }
                        }
                    }
                }
            }
            .overlay { MarkdownBlockShape.shape.strokeBorder(Color(uiColor: .separator), lineWidth: 0.5) }
            .clipShape(MarkdownBlockShape.shape)
        }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { viewportWidth = $0 }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .markdownTrailingFade()
    }

    private func cell(_ content: AttributedString?, column: Int, isHeader: Bool) -> some View {
        let alignment = table.alignments[safe: column] ?? nil
        let spec = MarkdownFontSpec(style: .subheadline, weight: isHeader ? .semibold : nil)
        let styled = MarkdownInlineStyler.style(
            content ?? AttributedString(), spec: spec, citations: citations, underlinesLinks: underlinesLinks)
        return MarkdownWidthCap(maxWidth: maxCellWidth) {
            if isArriving {
                MarkdownStyledText(styled: styled, spec: spec)
                    .lineSpacing(spec.pointSize * MarkdownLayoutRules.lineGap(for: spec))
                    .multilineTextAlignment(Self.textAlignment(alignment))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                MarkdownSelectableText(styled: styled, spec: spec)
                    .multilineTextAlignment(Self.textAlignment(alignment))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Self.frameAlignment(alignment))
        .background(isHeader ? Color(uiColor: .secondarySystemBackground) : .clear)
        .gridColumnAlignment(Self.horizontalAlignment(alignment))
    }

    private static func textAlignment(_ alignment: MarkdownTable.Alignment?) -> TextAlignment {
        switch alignment {
        case .center: .center
        case .trailing: .trailing
        default: .leading
        }
    }

    private static func horizontalAlignment(_ alignment: MarkdownTable.Alignment?) -> HorizontalAlignment {
        switch alignment {
        case .center: .center
        case .trailing: .trailing
        default: .leading
        }
    }

    private static func frameAlignment(_ alignment: MarkdownTable.Alignment?) -> Alignment {
        switch alignment {
        case .center: .top
        case .trailing: .topTrailing
        default: .topLeading
        }
    }
}

private struct MarkdownTableWidth: Layout {
    typealias Cache = (limit: CGFloat, size: CGSize)?
    let minimum: CGFloat

    func makeCache(subviews: Subviews) -> Cache { nil }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        guard let grid = subviews.first else { return .zero }
        // Repeated proposals ask for the same grid size. SwiftUI invalidates the cache when the
        // layout or cells change, and a new viewport width also needs a new measurement.
        if let cache, cache.limit == minimum { return cache.size }
        let width = max(minimum, grid.sizeThatFits(.unspecified).width)
        let height = grid.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        let size = CGSize(width: width, height: height)
        cache = (minimum, size)
        return size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

/// A cell's width is its natural width capped at `maxWidth`, whatever the grid proposes: inside the
/// horizontal scroll view a cell must wrap at the cap, never be squeezed to fit the screen.
struct MarkdownWidthCap: Layout {
    typealias Cache = (limit: CGFloat, size: CGSize)?
    let maxWidth: CGFloat

    func makeCache(subviews: Subviews) -> Cache { nil }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        if let cache, cache.limit == maxWidth { return cache.size }
        let width = min(subview.sizeThatFits(.unspecified).width, maxWidth)
        let size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
        cache = (maxWidth, size)
        return size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}

extension Array {
    fileprivate subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
