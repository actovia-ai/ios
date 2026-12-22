import Foundation
import Models
import OdyKit
import SwiftUI

/// Bundled Hugeicons Free geometry. The catalog is generated from the desktop's npm package.
actor InteractiveHugeicons {
    static let shared = InteractiveHugeicons()

    struct Element: Decodable, Sendable {
        let tag: String
        let attributes: [String: JSONValue]

        init(from decoder: Decoder) throws {
            var container = try decoder.unkeyedContainer()
            tag = try container.decode(String.self)
            attributes = try container.decode([String: JSONValue].self)
        }

        func text(_ name: String) -> String { attributes[name]?.stringValue ?? "" }
        func number(_ name: String, default fallback: Double = 0) -> Double {
            attributes[name]?.numberValue ?? Double(text(name)) ?? fallback
        }
    }

    private struct Catalog {
        struct Header: Decodable { let names: [String: [Int]] }
        let bytes: Data
        let geometryStart: Int
        let names: [String: [Int]]
        let normalized: [String: [Int]]

        init?(url: URL) {
            guard let bytes = try? Data(contentsOf: url, options: .mappedIfSafe),
                let boundary = bytes.firstIndex(of: 10),
                let header = try? JSONDecoder().decode(Header.self, from: bytes[..<boundary])
            else { return nil }
            self.bytes = bytes
            geometryStart = boundary + 1
            names = header.names
            normalized = Dictionary(
                header.names.sorted { $0.key < $1.key }.map { (Self.normalize($0.key), $0.value) },
                uniquingKeysWith: { _, latest in latest })
        }

        static func normalize(_ name: String) -> String {
            name.lowercased().replacingOccurrences(of: "-", with: "").replacingOccurrences(of: "_", with: "")
        }

        func glyph(_ name: String) -> [Element]? {
            let key = Self.normalize(name)
            guard let entry = names[name] ?? normalized[key] ?? normalized[key + "icon"],
                entry.count == 2, entry[0] >= 0, entry[1] >= 0,
                geometryStart + entry[0] + entry[1] <= bytes.count
            else { return nil }
            let start = geometryStart + entry[0]
            return try? JSONDecoder().decode([Element].self, from: bytes[start..<(start + entry[1])])
        }
    }

    private final class Marker {}
    private lazy var catalog: Catalog? = {
        for loader in [Bundle.main, Bundle(for: Marker.self)] {
            let packaged = loader.url(forResource: "ActoviaIos_ChatFeature", withExtension: "bundle").flatMap(Bundle.init(url:))
            for bundle in [packaged, loader].compactMap({ $0 }) {
                if let url = bundle.url(forResource: "InteractiveHugeicons", withExtension: "catalog"),
                    let catalog = Catalog(url: url) { return catalog }
            }
        }
        return nil
    }()

    func glyph(_ name: String) -> [Element]? {
        catalog?.glyph(name) ?? catalog?.glyph("CircleIcon")
    }
}

struct InteractiveHugeiconView: View {
    let name: String
    let size: CGFloat
    let color: Color

    private struct Paint {
        let path: Path
        let fill: Bool
        let evenOdd: Bool
        let stroke: Bool
        let opacity: Double
        let style: StrokeStyle
    }

    @State private var renderedName: String?
    @State private var paints: [Paint] = []

    var body: some View {
        Group {
            if renderedName == name && !paints.isEmpty {
                Canvas { context, dimensions in
                    var drawing = context
                    drawing.scaleBy(x: dimensions.width / 24, y: dimensions.height / 24)
                    for paint in paints {
                        var layer = drawing
                        layer.opacity = paint.opacity
                        if paint.fill {
                            layer.fill(paint.path, with: .color(color), style: FillStyle(eoFill: paint.evenOdd))
                        }
                        if paint.stroke {
                            layer.stroke(paint.path, with: .color(color), style: paint.style)
                        }
                    }
                }
            } else {
                Image(systemName: "circle")
                    .font(.system(size: size))
                    .foregroundStyle(color)
            }
        }
        .frame(width: size, height: size)
        .task(id: name) {
            let elements = await InteractiveHugeicons.shared.glyph(name)
            guard !Task.isCancelled else { return }
            paints = elements?.compactMap(Self.paint) ?? []
            renderedName = name
        }
    }

    private static func paint(_ element: InteractiveHugeicons.Element) -> Paint? {
        let path: Path
        switch element.tag {
        case "path":
            path = SVGPath.path(element.text("d"))
        case "circle", "ellipse":
            let rx = element.number("rx", default: element.number("r"))
            let ry = element.number("ry", default: element.number("r"))
            path = Path(ellipseIn: CGRect(x: element.number("cx") - rx, y: element.number("cy") - ry,
                width: rx * 2, height: ry * 2))
        case "rect":
            path = Path(roundedRect: CGRect(x: element.number("x"), y: element.number("y"),
                width: element.number("width"), height: element.number("height")),
                cornerRadius: element.number("rx"))
        default:
            return nil
        }
        let cap: CGLineCap = switch element.text("strokeLinecap") {
        case "round": .round
        case "square": .square
        default: .butt
        }
        let join: CGLineJoin = switch element.text("strokeLinejoin") {
        case "round": .round
        case "bevel": .bevel
        default: .miter
        }
        return Paint(
            path: path.applying(transform(element.text("transform"))),
            fill: element.text("fill") == "currentColor", evenOdd: element.text("fillRule") == "evenodd",
            stroke: element.text("stroke") == "currentColor", opacity: element.number("opacity", default: 1),
            style: StrokeStyle(lineWidth: element.number("strokeWidth", default: 1), lineCap: cap, lineJoin: join))
    }

    private static func transform(_ source: String) -> CGAffineTransform {
        let parts = source.split { $0 == "(" || $0 == ")" || $0 == " " || $0 == "," }
        let values = parts.dropFirst().compactMap { Double($0) }
        switch (parts.first, values.count) {
        case ("matrix", 6):
            return CGAffineTransform(a: values[0], b: values[1], c: values[2], d: values[3],
                tx: values[4], ty: values[5])
        case ("rotate", 3):
            return CGAffineTransform(translationX: values[1], y: values[2])
                .rotated(by: values[0] * .pi / 180)
                .translatedBy(x: -values[1], y: -values[2])
        default:
            return .identity
        }
    }
}
