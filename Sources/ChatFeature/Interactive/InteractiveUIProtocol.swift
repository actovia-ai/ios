import Foundation
import JavaScriptCore
import MarkdownKit
import Models
import SwiftUI

struct InteractiveUIDocument: Codable, Equatable, Sendable {
    let version: Int
    let nodes: [InteractiveUINode]
    let defaults: [String: Double]
}

struct InteractiveUINode: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case card = "Card", stack = "Stack", row = "Row", grid = "Grid"
        case heading = "Heading", text = "Text", divider = "Divider", media = "Media"
        case slider = "Slider", metric = "Metric", button = "Button", icon = "Icon"
        case details = "Details", select = "Select", choice = "Choice", toggle = "Toggle"
        case radioGroup = "RadioGroup", data = "Data", list = "List", status = "Status", progress = "Progress"
        case quiz = "Quiz", question = "Question", option = "Option"
        case barChart = "BarChart", lineChart = "LineChart", series = "Series", point = "Point"
        case diagram = "Diagram", rect = "Rect", line = "Line", circle = "Circle", path = "Path", label = "Label"
        case layer = "Layer", badge = "Badge"
    }

    let type: Kind
    let props: [String: JSONValue]
    let children: [InteractiveUINode]
    let showIf: String?
    let condition: JSONValue?
    let key: String?
    let matched: Bool?
    let boundText: Bool?

    func text(_ key: String) -> String { props[key]?.stringValue ?? "" }
    func number(_ key: String) -> Double { props[key]?.numberValue ?? 0 }

    func value(in state: [String: Double]) -> Double? {
        value { state[$0] }
    }

    func value(lookup: (String) -> Double?) -> Double? {
        let value = Self.evaluate(props["value"], lookup: lookup)
        return value.isFinite && abs(value) <= 9_007_199_254_740_991 ? value : nil
    }

    private static func evaluate(_ expression: JSONValue?, lookup: (String) -> Double?) -> Double {
        guard case .object(let fields) = expression else { return .nan }
        if let value = fields["number"]?.numberValue { return value }
        if let name = fields["variable"]?.stringValue { return lookup(name) ?? .nan }
        if let function = fields["function"]?.stringValue, case .array(let arguments)? = fields["args"] {
            let values = arguments.map { evaluate($0, lookup: lookup) }
            guard values.allSatisfy(\.isFinite) else { return .nan }
            switch (function, values.count) {
            case ("min", 2): return min(values[0], values[1])
            case ("max", 2): return max(values[0], values[1])
            case ("abs", 1): return abs(values[0])
            case ("round", 1):
                let lower = floor(values[0])
                return values[0] - lower >= 0.5 ? lower + 1 : lower
            case ("floor", 1): return floor(values[0])
            case ("ceil", 1): return ceil(values[0])
            case ("clamp", 3) where values[1] <= values[2]: return min(values[2], max(values[1], values[0]))
            default: return .nan
            }
        }
        let left = evaluate(fields["left"], lookup: lookup)
        let right = evaluate(fields["right"], lookup: lookup)
        switch fields["operator"]?.stringValue {
        case "+": return left + right
        case "-": return left - right
        case "*": return left * right
        case "/": return left / right
        default: return .nan
        }
    }
}

/// The JS runtime loads only the bundled protocol compiler. Source text is passed as data, and the validated
/// result is decoded into value types before returning to SwiftUI.
actor InteractiveUICompiler {
    static let shared = InteractiveUICompiler()
    private final class Marker {}

    private lazy var context: JSContext? = {
        let loaders = [Bundle.main, Bundle(for: Marker.self)]
        for loader in loaders {
            let packaged = loader.url(forResource: "ActoviaIos_ChatFeature", withExtension: "bundle")
                .flatMap(Bundle.init(url:))
            for bundle in [packaged, loader].compactMap({ $0 }) {
                guard let url = bundle.url(forResource: "InteractiveUICompiler", withExtension: "js"),
                    let source = try? String(contentsOf: url, encoding: .utf8),
                    let context = JSContext()
                else { continue }
                context.evaluateScript(source, withSourceURL: url)
                if context.exception == nil { return context }
            }
        }
        return nil
    }()

    func compile(_ source: String, closed: Bool) -> InteractiveUIDocument? {
        guard !Task.isCancelled, source.utf16.count <= 24_000, let context else { return nil }
        let result = context.objectForKeyedSubscript("compileActoviaUI")?.call(withArguments: [source, closed])
        defer { context.exception = nil }
        guard context.exception == nil, let result, result.isString, let json = result.toString() else { return nil }
        return try? JSONDecoder().decode(InteractiveUIDocument.self, from: Data(json.utf8))
    }

    func decode(_ wire: JSONValue?) -> InteractiveUIDocument? {
        guard !Task.isCancelled, let wire, let data = try? JSONEncoder().encode(wire) else { return nil }
        return try? JSONDecoder().decode(InteractiveUIDocument.self, from: data)
    }

    /// Query evaluation uses the same bounded declarative runtime as the desktop. State is serialized as data.
    func resolve(_ document: InteractiveUIDocument, values: [String: Double]) -> [InteractiveUINode]? {
        guard !Task.isCancelled, let context,
            let documentJSON = try? JSONEncoder().encode(document),
            let valuesJSON = try? JSONEncoder().encode(values)
        else { return nil }
        let result = context.objectForKeyedSubscript("resolveActoviaUI")?.call(withArguments: [
            String(decoding: documentJSON, as: UTF8.self), String(decoding: valuesJSON, as: UTF8.self)
        ])
        defer { context.exception = nil }
        guard context.exception == nil, let result, result.isString, let json = result.toString() else { return nil }
        return try? JSONDecoder().decode([InteractiveUINode].self, from: Data(json.utf8))
    }

}

@MainActor
final class InteractiveUICitations {
    let values: [MarkdownCitation]
    let onTap: (Int) -> Void

    init(_ values: [MarkdownCitation], onTap: @escaping (Int) -> Void) {
        self.values = values
        self.onTap = onTap
    }
}

enum InteractiveUIFences {
    static let language = "actovia-ui"
    static let closedLanguage = language + "\u{E000}"
    static let liveLanguage = language + "\u{E001}"

    /// Marks each left-margin fence for the Markdown hook, leaving ordinary code and settled incomplete fences alone.
    /// CommonMark still owns placement and block identity. The marker carries the actual closure state past tail healing.
    static func marked(_ source: String, streaming: Bool) -> String {
        guard source.contains("```actovia-ui") else { return source }
        var lines = JSText.unixLines(source).split(separator: JSText.lf, omittingEmptySubsequences: false).map(Array.init)
        var open: (unit: UInt16, length: Int, markupLine: Int?)?
        let opening = Array(("```" + language).utf16)
        for index in lines.indices {
            let line = lines[index]
            guard let run = InteractiveFence.fenceRun(line) else { continue }
            if let current = open {
                if run.unit == current.unit, run.length >= current.length, JSText.isFenceBlank(run.rest) {
                    if let start = current.markupLine {
                        lines[start] = Array(("```" + closedLanguage).utf16)
                    }
                    open = nil
                }
                continue
            }
            let markup = JSText.trimmingFenceBlanks(line[...]).elementsEqual(opening)
            open = (run.unit, run.length, markup ? index : nil)
        }
        if streaming, let start = open?.markupLine {
            lines[start] = Array(("```" + liveLanguage).utf16)
        }
        return JSText.string(Array(lines.joined(separator: [JSText.lf])))
    }

    @MainActor
    static func renderer(
        in source: String, other: MarkdownFencedBlocks?, media: InteractiveUIMediaIndex,
        citations: [MarkdownCitation], onCitationTap: @escaping (Int) -> Void,
        compiledInteractiveUI: [JSONValue] = [], streaming: Bool = false
    ) -> MarkdownFencedBlocks? {
        guard source.contains(closedLanguage) || source.contains(liveLanguage) else { return other }
        let citationRouting = InteractiveUICitations(citations, onTap: onCitationTap)
        return MarkdownFencedBlocks(languages: (other?.languages ?? []).union([closedLanguage, liveLanguage])) {
            language, code in
            guard language == closedLanguage || language == liveLanguage else {
                return other?.view(language: language, code: code)
            }
            let closed = language == closedLanguage
            let body = code.trimmingCharacters(in: .whitespacesAndNewlines)
            let compiled = compiledInteractiveUI.first { block in
                guard case .object(let fields) = block else { return false }
                return fields["closed"]?.boolValue == closed
                    && fields["body"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) == body
            }
            return AnyView(
                InteractiveUIBlock(
                    code: code, closed: closed, media: media, citations: citationRouting, compiled: compiled, streaming: streaming))
        }
    }
}

/// A slider mutates a single cell. Only views that read that cell are invalidated.
@MainActor
@Observable
final class InteractiveUIValue {
    var current: Double

    init(_ initial: Double) {
        current = initial
    }
}

@MainActor
struct InteractiveUIState {
    let defaults: [String: Double]
    let bindings: [String: InteractiveUIValue]

    init(defaults: [String: Double], previous: Self?) {
        self.defaults = defaults
        var bindings: [String: InteractiveUIValue] = [:]
        for (name, value) in defaults {
            if previous?.defaults[name] == value, let binding = previous?.bindings[name] {
                bindings[name] = binding
            } else {
                bindings[name] = InteractiveUIValue(value)
            }
        }
        self.bindings = bindings
    }

    func value(_ name: String) -> Double? { bindings[name]?.current }

    var snapshot: [String: Double] { bindings.mapValues(\.current) }

    func reset() {
        for (name, value) in defaults {
            if let binding = bindings[name], binding.current != value {
                binding.current = value
            }
        }
    }
}

struct InteractiveUIBlock: View {
    let code: String
    let closed: Bool
    let media: InteractiveUIMediaIndex
    let citations: InteractiveUICitations
    var compiled: JSONValue? = nil
    var streaming = false

    @Environment(\.colorScheme) private var colorScheme

    private var accent: Color {
        colorScheme == .dark ? Color(red: 0.48, green: 0.68, blue: 0.97)
            : Color(red: 0.20, green: 0.38, blue: 0.73)
    }

    private struct Input: Equatable {
        let code: String
        let closed: Bool
        let compiled: JSONValue?
    }

    private struct Resolution: Equatable {
        let document: InteractiveUIDocument
        let values: [String: Double]
    }

    @State private var document: InteractiveUIDocument?
    @State private var resolvedNodes: [InteractiveUINode] = []
    @State private var completedInput: Input?
    @State private var failedResolution: Resolution?
    @State private var values: InteractiveUIState?

    var body: some View {
        let input = Input(code: code, closed: closed, compiled: compiled)
        // V7 and V8 share the declarative runtime. Earlier versions retain their per-cell native updates.
        let resolution: Resolution? = if let document, document.version >= 7, let values {
            Resolution(document: document, values: values.snapshot)
        } else { nil }
        VStack(alignment: .leading, spacing: 0) {
            if closed, let resolution, failedResolution == resolution, completedInput == input {
                MarkdownCodeBlockView(language: InteractiveUIFences.language, code: code)
            } else if let document, let values {
                InteractiveUINodes(
                    nodes: document.version >= 7 ? resolvedNodes : document.nodes,
                    values: values, media: media, citations: citations, streaming: streaming)
            } else if closed && completedInput == input {
                MarkdownCodeBlockView(language: InteractiveUIFences.language, code: code)
            }
        }
        .environment(\.toneInk, accent)
        .environment(\.toneAccent, Color(red: 0.22, green: 0.40, blue: 0.76))
        .environment(\.accentGlyph, .white)
        .tint(accent)
        .task(id: input) {
            let result: InteractiveUIDocument?
            if case .object(let compiled)? = input.compiled {
                result = await InteractiveUICompiler.shared.decode(compiled["document"])
            } else {
                result = await InteractiveUICompiler.shared.compile(input.code, closed: input.closed)
            }
            guard !Task.isCancelled else { return }
            if result == nil, !input.closed, document != nil,
                let completedInput, input.code.hasPrefix(completedInput.code) { return }
            values = result.map { InteractiveUIState(defaults: $0.defaults, previous: values) }
            document = result
            completedInput = input
        }
        .task(id: resolution) {
            guard let resolution else {
                resolvedNodes = []
                failedResolution = nil
                return
            }
            let nodes = await InteractiveUICompiler.shared.resolve(resolution.document, values: resolution.values)
            guard !Task.isCancelled else { return }
            resolvedNodes = nodes ?? []
            failedResolution = nodes == nil ? resolution : nil
        }
    }
}
