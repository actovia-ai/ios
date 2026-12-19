import Foundation

/// The blocks a reply can carry (specs 2026-10-06 and 2026-10-07): a fenced block whose info string names it
/// (`actovia-ask`, `actovia-confirm`, `actovia-steps`, `actovia-stock`) and whose body is one JSON object. One that
/// validates is drawn natively; anything else stays the code block it is. The desktop has the same rules
/// (`packages/shared/src/types/interactive.ts`), held to the same vectors; lengths are UTF-16 units, as zod counts.
enum InteractiveBlock: Equatable, Sendable {
    case ask(Ask)
    case confirm(Confirm)
    case steps(Steps)
    case stock(Stock)

    enum Kind: String, Codable, Sendable {
        case ask, confirm, steps, stock

        /// The fence's info string.
        var language: String { "actovia-" + rawValue }

        init?(language: String) {
            guard language.hasPrefix("actovia-") else { return nil }
            self.init(rawValue: String(language.dropFirst("actovia-".count)))
        }

        /// The two blocks that ask: only they wait for an answer and freeze; the others only show.
        var isAnswerable: Bool { self == .ask || self == .confirm }
    }

    struct Ask: Decodable, Equatable, Sendable {
        struct Question: Decodable, Equatable, Sendable {
            enum Kind: String, Decodable, Sendable { case single, multi }

            let id: String
            let text: String
            let type: Kind
            let options: [String]
            /// Adds "Other…", a choice the user types into.
            let other: Bool

            private enum CodingKeys: String, CodingKey { case id, text, type, options, other }

            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                id = try container.decode(String.self, forKey: .id)
                text = try container.decode(String.self, forKey: .text)
                type = try container.decode(Kind.self, forKey: .type)
                options = try container.decode([String].self, forKey: .options)
                other = try container.decodeIfPresent(Bool.self, forKey: .other) ?? false
            }
        }

        let title: String
        let questions: [Question]
        /// The closing field's label; the phone's own when absent or empty.
        let note: String?
        /// The button's label; the phone's own when absent or empty.
        let submit: String?
    }

    struct Confirm: Decodable, Equatable, Sendable {
        let title: String
        /// Markdown.
        let details: String?
        let approve: String?
        let reject: String?
        let note: String?
    }

    /// Illustrated steps: a numbered list, each step a line and, where the run's search returned one, a thumbnail.
    struct Steps: Decodable, Equatable, Sendable {
        struct Step: Decodable, Equatable, Sendable {
            let text: String
            /// A thumbnail among the run's web-search results; the phone drops any other URL (`StepsPictures`).
            let image: String?
        }

        /// Optional; empty is none.
        let title: String?
        let steps: [Step]
    }

    /// A TradingView chart of a symbol, with the model's one-line reading.
    struct Stock: Decodable, Equatable, Sendable {
        /// The Mini Chart widget's own `dateRange` set, as it spells it.
        enum Range: String, Decodable, Sendable, CaseIterable {
            case oneDay = "1D"
            case oneMonth = "1M"
            case threeMonths = "3M"
            case twelveMonths = "12M"
            case sixtyMonths = "60M"
            case all = "ALL"

            /// The finest the widget offers (owner, 2026-10-07).
            static let `default` = Range.oneDay
        }

        /// TradingView's `EXCHANGE:TICKER`.
        let symbol: String
        let range: Range?
        let note: String?
    }

    var kind: Kind {
        switch self {
        case .ask: .ask
        case .confirm: .confirm
        case .steps: .steps
        case .stock: .stock
        }
    }

    /// A fence's body as its block, or nil when it is not one JSON object within the limits.
    static func parse(_ kind: Kind, source: String) -> InteractiveBlock? {
        let data = Data(source.utf8)
        // A known gap with the desktop's JSON.parse: on a duplicate key JSONDecoder keeps the first value (JS the
        // last), and it rejects a lone-surrogate escape that JS accepts. A model does not write either.
        let decoder = JSONDecoder()
        let block: InteractiveBlock? =
            switch kind {
            case .ask: (try? decoder.decode(Ask.self, from: data)).map(InteractiveBlock.ask)
            case .confirm: (try? decoder.decode(Confirm.self, from: data)).map(InteractiveBlock.confirm)
            case .steps: (try? decoder.decode(Steps.self, from: data)).map(InteractiveBlock.steps)
            case .stock: (try? decoder.decode(Stock.self, from: data)).map(InteractiveBlock.stock)
            }
        guard let block, block.isValid else { return nil }
        return block
    }

    var isValid: Bool {
        switch self {
        case .ask(let ask):
            Self.oneLine(ask.title, 200) && (1...8).contains(ask.questions.count)
                && JSText.distinct(ask.questions.map(\.id))
                // An answer's line is found by its question's text.
                && JSText.distinct(ask.questions.map(\.text))
                && Self.within(ask.note, 120) && Self.within(ask.submit, 40)
                && ask.questions.allSatisfy { question in
                    Self.isID(question.id) && Self.oneLine(question.text, 200)
                        && (2...8).contains(question.options.count) && JSText.distinct(question.options)
                        && question.options.allSatisfy { Self.oneLine($0, 80) }
                }
        case .confirm(let confirm):
            Self.oneLine(confirm.title, 200) && Self.within(confirm.details, 1000)
                && Self.within(confirm.approve, 40) && Self.within(confirm.reject, 40) && Self.within(confirm.note, 120)
        case .steps(let steps):
            Self.optionalOneLine(steps.title, 200) && (2...12).contains(steps.steps.count)
                && steps.steps.allSatisfy { Self.oneLine($0.text, 300) && Self.isHTTPSURL($0.image) }
        case .stock(let stock):
            Self.isSymbol(stock.symbol) && Self.within(stock.note, 300)
        }
    }

    private static func required(_ text: String, _ max: Int) -> Bool { !text.isEmpty && text.utf16.count <= max }
    /// A title, a question or an option: one line, since an answer writes each on a line of its own and reads them back.
    private static func oneLine(_ text: String, _ max: Int) -> Bool {
        required(text, max) && !text.utf16.contains { $0 == JSText.lf || $0 == JSText.cr }
    }
    private static func within(_ text: String?, _ max: Int) -> Bool { (text?.utf16.count ?? 0) <= max }
    private static let idUnits = Set("abcdefghijklmnopqrstuvwxyz0123456789_-".utf16)
    private static func isID(_ id: String) -> Bool {
        (1...32).contains(id.utf16.count) && id.utf16.allSatisfy(idUnits.contains)
    }
    /// An optional one-line text: absent or empty is none; otherwise within `max`.
    private static func optionalOneLine(_ text: String?, _ max: Int) -> Bool {
        guard let text, !text.isEmpty else { return true }
        return oneLine(text, max)
    }
    /// The desktop's `/^https:\/\/\S+$/` within 2048 units, or absent.
    private static func isHTTPSURL(_ text: String?) -> Bool {
        guard let text else { return true }
        let units = Array(text.utf16)
        let prefix = Array("https://".utf16)
        return units.count <= 2048 && units.count > prefix.count && units.starts(with: prefix)
            && !units[prefix.count...].contains(where: JSText.isWhitespace)
    }
    private static let exchangeUnits = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_.".utf16)
    private static let tickerUnits = exchangeUnits.union(Set("-".utf16))
    /// The desktop's `/^[A-Z0-9_.]+:[A-Z0-9_.-]+$/` within 40 units.
    private static func isSymbol(_ symbol: String) -> Bool {
        let units = Array(symbol.utf16)
        guard (1...40).contains(units.count), let colon = units.firstIndex(of: UInt16(UInt8(ascii: ":"))) else {
            return false
        }
        let exchange = units[..<colon]
        let ticker = units[(colon + 1)...]
        return !exchange.isEmpty && !ticker.isEmpty && exchange.allSatisfy(exchangeUnits.contains)
            && ticker.allSatisfy(tickerUnits.contains)
    }
}

/// A reply's block and the text of its fence — how the Markdown's code block is known as it.
struct InteractiveFence: Equatable, Sendable {
    let block: InteractiveBlock
    let source: String
    /// The fence's opening line, counted from 0 in the text it was found in (`\n`-separated).
    var line = 0
    /// Its closing line, counted the same way.
    var closingLine = 0

    var kind: InteractiveBlock.Kind { block.kind }

    func matches(language: String?, code: String) -> Bool {
        language.flatMap(InteractiveBlock.Kind.init(language:)) == kind && matches(code: code)
    }

    /// A code block's text is the fence's: compared as the desktop compares them — `\r\n` and `\r` read as `\n`,
    /// trailing line ends dropped, then unit for unit in UTF-16 (canonically equivalent text is not the same text).
    func matches(code: String) -> Bool {
        Self.plainCode(code).elementsEqual(Self.plainCode(source))
    }

    /// A reply's block: its first `actovia-ask` / `actovia-confirm` fence that opens a line at the left margin — not
    /// inside another fence, a list or a quote — and is closed. Only that first one counts: when it does not validate
    /// the reply has none, and a second is code either way. A fence still open (a reply being written) is not one yet.
    /// Read in UTF-16 units, as the desktop's `findInteractiveBlock` reads it, so the two agree on every reply; line
    /// ends are made `\n` first (only spaces and tabs are blank around a fence, so a `\r` left in would be text), as
    /// the desktop's callers do.
    static func first(in markdown: String) -> InteractiveFence? {
        let lines = JSText.unixLines(markdown).split(separator: JSText.lf, omittingEmptySubsequences: false).map(Array.init)
        var open: (unit: UInt16, length: Int)?
        for (index, line) in lines.enumerated() {
            let run = fenceRun(line)
            if let current = open {
                if let run, run.unit == current.unit, run.length >= current.length, JSText.isFenceBlank(run.rest) {
                    open = nil
                }
                continue
            }
            if line.starts(with: ticks),
                let kind = InteractiveBlock.Kind(language: JSText.string(JSText.trimmingFenceBlanks(line.dropFirst(3))))
            {
                for end in lines.indices.dropFirst(index + 1) {
                    if let close = fenceRun(lines[end]), close.unit == tick, JSText.isFenceBlank(close.rest) {
                        let source = JSText.string(Array(lines[(index + 1)..<end].joined(separator: [JSText.lf])))
                        return InteractiveBlock.parse(kind, source: source).map {
                            InteractiveFence(block: $0, source: source, line: index, closingLine: end)
                        }
                    }
                }
                return nil
            }
            if let run { open = (run.unit, run.length) }
        }
        return nil
    }

    private static let tick = UInt16(UInt8(ascii: "`"))
    private static let tilde = UInt16(UInt8(ascii: "~"))
    private static let ticks: [UInt16] = [tick, tick, tick]

    /// A line that opens or closes a fence: up to three spaces, then three or more backticks or tildes. After backticks
    /// no backtick may follow (CommonMark): a line like ```` ```npm i``` ```` is inline code, not a fence.
    static func fenceRun(_ line: [UInt16]) -> (unit: UInt16, length: Int, rest: ArraySlice<UInt16>)? {
        var start = 0
        while start < 3, start < line.count, line[start] == UInt16(UInt8(ascii: " ")) { start += 1 }
        guard start < line.count, line[start] == tick || line[start] == tilde else { return nil }
        let unit = line[start]
        var end = start
        while end < line.count, line[end] == unit { end += 1 }
        guard end - start >= 3, unit == tilde || !line[end...].contains(tick) else { return nil }
        return (unit, end - start, line[end...])
    }

    /// The desktop's `plainCode`: `unixLines(text).replace(/\n+$/u, '')`, in UTF-16 units.
    private static func plainCode(_ text: String) -> ArraySlice<UInt16> {
        var units = JSText.unixLines(text)[...]
        while units.last == JSText.lf { units = units.dropLast() }
        return units
    }
}

/// The optional final suggestions emitted by the chat model. Like the desktop, strip the reserved fence from
/// the answer as soon as it opens, and expose only a validated, complete list of actions.
struct FollowUp: Equatable, Sendable {
    enum Kind: String, Sendable { case prompt, schedule }
    let kind: Kind
    let text: String

    static func split(_ markdown: String) -> (body: String, actions: [FollowUp]) {
        guard markdown.contains("actovia-follow-ups") else { return (markdown, []) }  // l10n:ignore: protocol
        let lines = JSText.unixLines(markdown).split(separator: JSText.lf, omittingEmptySubsequences: false).map(Array.init)
        let opening = Array("```actovia-follow-ups".utf16)  // l10n:ignore: protocol
        let tick: UInt16 = 0x60
        var open: (unit: UInt16, length: Int)?
        for (index, line) in lines.enumerated() {
            let run = InteractiveFence.fenceRun(line)
            if let current = open {
                if let run, run.unit == current.unit, run.length >= current.length, JSText.isFenceBlank(run.rest) {
                    open = nil
                }
                continue
            }
            guard JSText.trimmingFenceBlanks(line[...]).elementsEqual(opening) else {
                if let run { open = (run.unit, run.length) }
                continue
            }
            let tail = lines.dropFirst(index + 1)
            let body = JSText.string(JSText.trimmingEnd(Array(lines.prefix(index).joined(separator: [JSText.lf]))[...]))
            guard let close = tail.firstIndex(where: { line in
                line.first == tick && InteractiveFence.fenceRun(line).map { $0.unit == tick && JSText.isFenceBlank($0.rest) } == true
            }) else { return (body, []) }
            guard tail.dropFirst(close - tail.startIndex + 1).allSatisfy({ $0.allSatisfy(JSText.isWhitespace) }) else {
                return (markdown, [])
            }
            let json = JSText.string(Array(tail[..<close].joined(separator: [JSText.lf])))
            return (body, parse(json))
        }
        return (markdown, [])
    }

    private static func parse(_ json: String) -> [FollowUp] {
        guard json.utf16.count <= 1600,
            let entries = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [[String: String]],
            (1...3).contains(entries.count)
        else { return [] }
        var actions: [FollowUp] = []
        for entry in entries {
            guard entry.count == 2, let raw = entry["type"], let kind = Kind(rawValue: raw),
                let text = entry["text"], (1...220).contains(text.utf16.count),
                !text.utf16.contains(JSText.lf), !text.utf16.contains(JSText.cr)
            else { return [] }
            let trimmed = JSText.string(JSText.trim(Array(text.utf16)[...]))
            guard !trimmed.isEmpty else { return [] }
            actions.append(FollowUp(kind: kind, text: trimmed))
        }
        return JSText.distinct(actions.map(\.text)) ? actions : []
    }
}

/// JavaScript's string rules where the wire depends on them: equality and lengths in UTF-16 code units (Swift's
/// `String ==` treats canonically equivalent text as equal; JS does not), and `\s` / `trim()`'s whitespace.
enum JSText {
    static let lf = UInt16(UInt8(ascii: "\n"))
    static let cr = UInt16(UInt8(ascii: "\r"))

    /// ECMAScript WhiteSpace and LineTerminator — what `\s` matches and `trim()` removes. All in the BMP.
    static func isWhitespace(_ unit: UInt16) -> Bool {
        switch unit {
        case 0x09...0x0D, 0x20, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF: true
        default: false
        }
    }

    /// Only spaces and tabs are blank around a fence (CommonMark): a no-break or an ideographic space is text.
    static func isFenceBlank(_ units: ArraySlice<UInt16>) -> Bool { units.allSatisfy { $0 == 0x20 || $0 == 0x09 } }

    /// The desktop's `trimTrailingBlanks`: trailing spaces and tabs dropped.
    static func trimmingFenceBlanks(_ units: ArraySlice<UInt16>) -> ArraySlice<UInt16> {
        var end = units.endIndex
        while end > units.startIndex, units[end - 1] == 0x20 || units[end - 1] == 0x09 { end -= 1 }
        return units[..<end]
    }

    static func trimmingEnd(_ units: ArraySlice<UInt16>) -> ArraySlice<UInt16> {
        var end = units.endIndex
        while end > units.startIndex, isWhitespace(units[end - 1]) { end -= 1 }
        return units[..<end]
    }

    /// `String.prototype.trim()`.
    static func trim(_ units: ArraySlice<UInt16>) -> ArraySlice<UInt16> {
        var start = units.startIndex
        while start < units.endIndex, isWhitespace(units[start]) { start += 1 }
        return trimmingEnd(units[start...])
    }

    static func string<C: Collection<UInt16>>(_ units: C) -> String { String(decoding: units, as: UTF16.self) }

    /// `new Set(values).size === values.length`.
    static func distinct(_ values: [String]) -> Bool { Set(values.map { Array($0.utf16) }).count == values.count }

    static func equal(_ a: String, _ b: String) -> Bool { a.utf16.elementsEqual(b.utf16) }

    /// `text.replaceAll(/\r\n?/g, '\n')`: every line end a `\n`.
    static func unixLines(_ text: String) -> [UInt16] {
        var out: [UInt16] = []
        out.reserveCapacity(text.utf16.count)
        var afterCR = false
        for unit in text.utf16 {
            if unit == cr {
                out.append(lf)
                afterCR = true
            } else {
                if !(afterCR && unit == lf) { out.append(unit) }
                afterCR = false
            }
        }
        return out
    }
}
