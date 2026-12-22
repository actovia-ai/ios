import Foundation
import Models
import SwiftUI
import Testing
import UIKit

@testable import ChatFeature

struct InteractiveUITests {
    @Test func dataQueriesUpdateRankingLimitAndEvidenceUsingTheSharedRuntime() async throws {
        let source = """
            <UI version="8">
              <Data name="records" rows="[{&quot;title&quot;:&quot;Current name&quot;,&quot;date&quot;:17,&quot;raw&quot;:0.3,&quot;fact&quot;:0.98,&quot;evidence&quot;:1},{&quot;title&quot;:&quot;Architecture&quot;,&quot;date&quot;:18,&quot;raw&quot;:0.6,&quot;fact&quot;:0.9,&quot;evidence&quot;:0},{&quot;title&quot;:&quot;Earlier draft&quot;,&quot;date&quot;:16,&quot;raw&quot;:0.99,&quot;fact&quot;:0.2,&quot;evidence&quot;:0}]" />
              <RadioGroup label="Strategy" bind="strategy" default="1"><Choice label="Raw" value="0" /><Choice label="Fact" value="1" /></RadioGroup>
              <Select label="Since" bind="since" default="17"><Choice label="All" value="0" /><Choice label="Recent" value="17" /></Select>
              <Select label="Top-K" bind="k" default="1"><Choice label="One" value="1" /><Choice label="Two" value="2" /></Select>
              <List name="results" data="records" where="row_date &gt;= since" sort="row_raw + strategy * (row_fact - row_raw)" limit="k">
                <Card title="{{row_title}}"><Text text="Rank {{row_rank}}" /><Progress label="Score" value="row_raw + strategy * (row_fact - row_raw)" tone="positive" /></Card>
              </List>
              <Status label="Name" list="results" any="row_evidence == 1" present="Found" missing="Missing" />
            </UI>
            """
        let compiler = InteractiveUICompiler.shared
        let document = try #require(await compiler.compile(source, closed: true))
        #expect(document.version == 8)
        #expect(document.defaults == ["strategy": 1, "since": 17, "k": 1])
        let initial = try #require(await compiler.resolve(document, values: document.defaults))
        #expect(initial.map(\.type) == [.radioGroup, .select, .select, .stack, .status])
        #expect(initial[3].children.first?.children.first?.text("title") == "Current name")
        #expect(initial.last?.matched == true)
        let raw = try #require(await compiler.resolve(document, values: ["strategy": 0, "since": 0, "k": 1]))
        #expect(raw[3].children.first?.children.first?.text("title") == "Earlier draft")
        #expect(raw.last?.matched == false)
        let topTwo = try #require(await compiler.resolve(document, values: ["k": 2]))
        #expect(topTwo[3].children.map { $0.children.first?.text("title") } == ["Current name", "Architecture"])
        let v7 = "<UI version=\"7\"><Toggle label=\"Show\" bind=\"on\" default=\"0\" /><Text showIf=\"on\" text=\"Visible\" /></UI>"
        let annotated = try #require(await compiler.compile(v7, closed: true))
        #expect(await compiler.resolve(annotated, values: [:])?.map(\.type) == [.toggle])
        #expect(await compiler.resolve(annotated, values: ["on": 1])?.map(\.type) == [.toggle, .text])
    }

    @Test func fullHugeiconsCatalogResolvesNamesAliasesAndFallback() async throws {
        let catalog = InteractiveHugeicons.shared
        let rocket = try #require(await catalog.glyph("Rocket01Icon"))
        let alias = try #require(await catalog.glyph("rocket-01"))
        let branch = try #require(await catalog.glyph("GitBranchIcon"))
        let circle = try #require(await catalog.glyph("CircleIcon"))
        let unknown = try #require(await catalog.glyph("DoesNotExistIcon"))
        #expect(rocket.count > 1)
        #expect(rocket.map(\.attributes) == alias.map(\.attributes))
        #expect(rocket.map(\.attributes) != branch.map(\.attributes))
        #expect(circle.map(\.attributes) == unknown.map(\.attributes))
        let source = #"<UI version="9"><Icon name="Rocket01Icon" /></UI>"#
        #expect(await InteractiveUICompiler.shared.compile(source, closed: true)?.nodes.first?.text("name") == "Rocket01Icon")
        #expect(await InteractiveUICompiler.shared.compile(source.replacingOccurrences(of: "version=\"9\"", with: "version=\"8\""), closed: true) == nil)
    }

    @Test func numericFunctionsMatchTheSharedRuntimeAndDecodeServerDocuments() async throws {
        let compiler = InteractiveUICompiler.shared
        let source = #"<UI version="9"><Slider label="Seats" bind="x" min="0" max="10" step="1" default="5" /><Metric label="Total" value="round(clamp(x * 1.5 - 2, 0, 10)) + abs(-2)" /></UI>"#
        let document = try #require(await compiler.compile(source, closed: true))
        let wire = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(document))
        #expect(await compiler.decode(wire) == document)
        #expect(document.nodes.last?.value(in: document.defaults) == 8)
        #expect(document.nodes.last?.value(in: ["x": 10]) == 12)
        #expect(await compiler.compile(source.replacingOccurrences(of: "version=\"9\"", with: "version=\"8\""), closed: true) == nil)
    }

    @Test func markingKeepsTwoBlocksAndSkipsNestedAndSettledIncompleteFences() {
        let text = """
            ````text
            ```actovia-ui
            ```
            ````

            ```actovia-ui
            <UI version="3"><Heading text="First" /></UI>
            ```

            More prose.

            ```actovia-ui
            <UI version="3"><Heading text="Second" /></UI>
            ```
            """
        let marked = InteractiveUIFences.marked(text, streaming: false)
        #expect(marked.components(separatedBy: InteractiveUIFences.closedLanguage).count == 3)
        #expect(marked.contains("````text\n```actovia-ui"))
        let open = "```actovia-ui\n<UI version=\"3\"><Heading text=\"First\" />"
        #expect(InteractiveUIFences.marked(open, streaming: true).contains(InteractiveUIFences.liveLanguage))
        #expect(InteractiveUIFences.marked(open, streaming: false) == open)
    }

    @Test func bundledCompilerValidatesBlocksAndKeepsLocalArithmetic() async throws {
        let source = """
            <UI version="3">
              <Slider label="Input" bind="x" min="0" max="100" step="5" default="20" />
              <Metric label="Cost" value="x * 2 + 1" />
            </UI>
            """
        let result = await InteractiveUICompiler.shared.compile(source, closed: true)
        let document = try #require(result)
        #expect(document.defaults == ["x": 20])
        #expect(document.nodes.last?.value(in: document.defaults) == 41)
        #expect(document.nodes.last?.value(in: ["x": 35]) == 71)
        #expect(await InteractiveUICompiler.shared.compile("<UI version=\"3\"><script /></UI>", closed: true) == nil)
        #expect(await InteractiveUICompiler.shared.compile("<UI version=\"3\"><Media ref=\"https://example.test/a\" /></UI>", closed: true) == nil)
    }

    @Test func mediaAspectClassificationHandlesPortraitLandscapeAndSquare() {
        #expect(InteractiveMediaOrientation(width: 160, height: 110) == .landscape)
        #expect(InteractiveMediaOrientation(width: 110, height: 160) == .portrait)
        #expect(InteractiveMediaOrientation(width: 100, height: 105) == .square)
        #expect(InteractiveMediaOrientation(width: 0, height: 100) == nil)
        #expect(InteractiveMediaOrientation.landscape.ratio == 4.0 / 3)
        #expect(InteractiveMediaOrientation.portrait.compactWidth < InteractiveMediaOrientation.landscape.compactWidth)
    }

    @MainActor
    @Test func compactMediaAndCaptionStaySideBySideOnPhone() async throws {
        let row = #"<UI version="3"><Row><Media ref="m-1234567890-1" size="compact" /><Stack><Heading text="A recipe video" /><Text text="A short description of the video that wraps naturally in the remaining space." /></Stack></Row></UI>"#
        let stacked = row.replacingOccurrences(of: "<Row>", with: "<Stack>").replacingOccurrences(of: "</Row>", with: "</Stack>")
        let video = try #require(WebSearchMedia(json: .object([
            "kind": .string("video"), "title": .string("A recipe video"),
            "url": .string("https://example.com/watch"), "mediaRef": .string("m-1234567890-1")
        ])))
        let media = InteractiveUIMediaIndex([video])
        let citations = InteractiveUICitations([], onTap: { _ in })
        func height(_ source: String) async throws -> CGFloat {
            let result = await InteractiveUICompiler.shared.compile(source, closed: true)
            let document = try #require(result)
            let values = InteractiveUIState(defaults: document.defaults, previous: nil)
            let view = InteractiveUINodes(nodes: document.nodes, values: values, media: media, citations: citations)
                .dynamicTypeSize(.large)
                .frame(width: 340)
            return UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: 340, height: 1000)).height
        }
        let rowHeight = try await height(row)
        let stackedHeight = try await height(stacked)
        #expect(rowHeight < stackedHeight)
    }

    @Test func versionFourDecodesNamedIconsAndKeepsVersionThreeStrict() async throws {
        let source = #"<UI version="4"><Row><Icon name="plane" tone="accent" /><Heading text="Departures" /><Icon name="check" label="Confirmed" /></Row></UI>"#
        let result = await InteractiveUICompiler.shared.compile(source, closed: true)
        let icons = try #require(result?.nodes.first?.children.filter { $0.type == .icon })
        #expect(icons.map { $0.text("name") } == ["plane", "check"])
        #expect(icons.map { $0.text("label") } == ["", "Confirmed"])
        let older = source.replacingOccurrences(of: #"version="4""#, with: #"version="3""#)
        #expect(await InteractiveUICompiler.shared.compile(older, closed: true) == nil)
    }

    @MainActor
    @Test func versionFiveDecodesAndRendersChartSeriesWithLiveValues() async throws {
        let source = """
            <UI version="5">
              <Slider label="Input" bind="x" min="0" max="100" step="1" default="20" />
              <BarChart label="Weekly volume">
                <Series label="Planned"><Point label="Week 1" value="x * 2" /></Series>
                <Series label="Actual"><Point label="Week 1" value="23" /></Series>
              </BarChart>
            </UI>
            """
        let result = await InteractiveUICompiler.shared.compile(source, closed: true)
        let chart = try #require(result?.nodes.last)
        #expect(chart.children.map(\.type) == [.series, .series])
        #expect(chart.children.first?.children.first?.value(in: ["x": 30]) == 60)
        let values = InteractiveUIState(defaults: ["x": 30], previous: nil)
        let renderer = ImageRenderer(content: InteractiveUIChart(node: chart, values: values).frame(width: 260))
        #expect(renderer.uiImage?.size.width == 260)
        let older = source.replacingOccurrences(of: #"version="5""#, with: #"version="4""#)
        #expect(await InteractiveUICompiler.shared.compile(older, closed: true) == nil)
    }

    @MainActor
    @Test func threeSeriesBarChartFitsNarrowPhoneWidth() async throws {
        let source = """
            <UI version="5"><BarChart label="Daily budget" suffix=" yen">
                <Series label="Accommodation" tone="positive"><Point label="Tokyo" value="12000" /><Point label="Kyoto" value="11000" /><Point label="Osaka" value="8500" /></Series>
                <Series label="Food" tone="caution"><Point label="Tokyo" value="6000" /><Point label="Kyoto" value="6000" /><Point label="Osaka" value="5500" /></Series>
                <Series label="Transport"><Point label="Tokyo" value="2500" /><Point label="Kyoto" value="2500" /><Point label="Osaka" value="2000" /></Series>
            </BarChart></UI>
            """
        let result = try #require(await InteractiveUICompiler.shared.compile(source, closed: true))
        let chart = try #require(result.nodes.first)
        let renderer = ImageRenderer(content: InteractiveUIChart(node: chart, values: InteractiveUIState(defaults: [:], previous: nil))
            .frame(width: 260).background(Color.black).environment(\.colorScheme, .dark))
        let image = try #require(renderer.uiImage)
        #expect(image.size.width == 260)
        let pixels = try #require(image.cgImage)
        let width = pixels.width
        let height = pixels.height
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(pixels, in: CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = try #require(context.data).assumingMemoryBound(to: UInt8.self)

        // Near zero, all nine bars must occupy independent horizontal slots. Grey axes and text
        // cannot count as bars, and clipping overlapping bars at the chart edge cannot pass.
        func coloredSpans(at y: Int) -> [Range<Int>] {
            var spans: [Range<Int>] = []
            var start: Int?
            for x in 0..<width {
                let offset = y * context.bytesPerRow + x * 4
                let brightest = max(bytes[offset], bytes[offset + 1], bytes[offset + 2])
                let darkest = min(bytes[offset], bytes[offset + 1], bytes[offset + 2])
                if brightest > 100, brightest - darkest > 70 {
                    if start == nil { start = x }
                } else if let first = start {
                    spans.append(first..<x)
                    start = nil
                }
            }
            if let start { spans.append(start..<width) }
            return spans.filter { $0.count >= 4 }
        }
        #expect((0..<height).contains { y in
            let spans = coloredSpans(at: y)
            return spans.count == 9 && (spans.last?.upperBound ?? width) <= width - 20
        })
    }

    @MainActor
    @Test func streamedUpdatesKeepAdjustedBindingsAndResetTheirValues() throws {
        let initial = InteractiveUIState(defaults: ["tokens": 160], previous: nil)
        let tokens = try #require(initial.bindings["tokens"])
        tokens.current = 250

        let streamed = InteractiveUIState(defaults: ["tokens": 160, "cache": 80], previous: initial)
        #expect(streamed.bindings["tokens"] === tokens)
        #expect(streamed.value("tokens") == 250)
        #expect(streamed.value("cache") == 80)

        streamed.reset()
        #expect(tokens.current == 160)
        #expect(streamed.value("cache") == 80)
    }

    @Test func quizIsAtomicAndGradesSelectedOptions() async throws {
        let open = """
            <UI version="3"><Heading text="First" />
            <Quiz title="Practice" submit="Check" retry="Again" progress="Answered" score="Score" correct="Correct" incorrect="Review">
            <Question text="Pick B" explanation="It is B."><Option text="A" /><Option text="B" correct="true" /></Question>
            """
        let partial = await InteractiveUICompiler.shared.compile(open, closed: false)
        #expect(partial?.nodes.map(\.type) == [.heading])
        let result = await InteractiveUICompiler.shared.compile(open + "</Quiz></UI>", closed: true)
        let quiz = try #require(result?.nodes.last)
        #expect(quiz.type == .quiz)
        var answers = InteractiveUIQuizAnswers()
        #expect(!answers.isComplete(quiz))
        answers.selections[0] = 1
        #expect(answers.isComplete(quiz))
        #expect(answers.score(quiz) == 1)
    }

    @Test func referencesRemainInTheItemsGivenToThisReply() throws {
        let item = try #require(WebSearchMedia(json: .object([
            "kind": .string("image"), "mediaRef": .string("m-1234567890-1"),
            "url": .string("https://example.test/image.png")
        ])))
        #expect(InteractiveUIMediaIndex([item]).byRef["m-1234567890-1"] != nil)
        #expect(InteractiveUIMediaIndex([]).byRef["m-1234567890-1"] == nil)
    }
}
