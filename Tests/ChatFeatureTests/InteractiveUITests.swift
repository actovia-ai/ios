import Models
import Testing

@testable import ChatFeature

struct InteractiveUITests {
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
