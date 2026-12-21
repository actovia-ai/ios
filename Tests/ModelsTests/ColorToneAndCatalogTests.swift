import Foundation
import Testing

@testable import Models

@Suite("Color tone and model catalog")
struct ColorToneAndCatalogTests {
    private func decode(_ json: String) throws -> SettingsSnapshot {
        try JSONDecoder().decode(SettingsSnapshot.self, from: Data(json.utf8))
    }

    @Test("colorTone decodes leniently: a known name, an unknown one, null, absent, another type")
    func colorToneDecodes() throws {
        #expect(ColorTone(stored: try decode(#"{"id":"g","colorTone":"rose"}"#).colorTone) == .rose)
        #expect(ColorTone(stored: try decode(#"{"id":"g","colorTone":"teal"}"#).colorTone) == .neutral)
        #expect(ColorTone(stored: try decode(#"{"id":"g","colorTone":null}"#).colorTone) == .neutral)
        #expect(ColorTone(stored: try decode(#"{"id":"g"}"#).colorTone) == .neutral)
        let numeric = try decode(#"{"id":"g","colorTone":3}"#)
        #expect(numeric.colorTone == nil)
        #expect(numeric.unreadableColumns.isEmpty)
    }

    @Test("the tones are the desktop's ColorToneSchema, in its order")
    func tonesMatchDesktop() {
        #expect(ColorTone.allCases.map(\.rawValue) == ["neutral", "emerald", "blue", "violet", "rose", "pink", "orange", "yellow"])
    }

    @Test("solid color fills match the desktop palette in either appearance")
    func fillsMatchDesktop() {
        let expected: [ColorTone: OKLCH] = [
            .emerald: OKLCH(lightness: 0.432, chroma: 0.095, hue: 166.913),
            .blue: OKLCH(lightness: 0.424, chroma: 0.199, hue: 265.638),
            .pink: OKLCH(lightness: 0.52, chroma: 0.14, hue: 345),
            .yellow: OKLCH(lightness: 0.476, chroma: 0.114, hue: 61.907),
        ]
        for (tone, fill) in expected {
            #expect(tone.fill(.light) == fill)
            #expect(tone.fill(.dark) == fill)
        }
    }

    @Test("neutral is the desktop's default, shadcn's black and white: its base tokens, converted")
    func neutralIsTheDesktopsBase() {
        let neutral = ColorTone.neutral
        // --primary: oklch(0.205 0 0) and oklch(0.922 0 0).
        #expect(neutral.fill(.light) == OKLCH(lightness: 0.205, chroma: 0, hue: 0))
        #expect(neutral.fill(.dark) == OKLCH(lightness: 0.922, chroma: 0, hue: 0))
        #expect(neutral.fill(.light).components(in: .sRGB).hexString == "#171717")
        #expect(neutral.fill(.dark).components(in: .sRGB).hexString == "#E5E5E5")
        // --primary-foreground: oklch(0.985 0 0) and oklch(0.205 0 0).
        #expect(neutral.glyph(.light).hexString == "#FAFAFA")
        #expect(neutral.glyph(.dark).hexString == "#171717")
        // --secondary: oklch(0.97 0 0) and oklch(0.269 0 0).
        #expect(neutral.surface(.light).hexString == "#F5F5F5")
        #expect(neutral.surface(.dark).hexString == "#262626")
        // Black on white and the other way round are text already: the ink is the fill.
        for scheme in [ColorTone.Scheme.light, .dark] {
            for increased in [false, true] {
                #expect(neutral.ink(scheme, increasedContrast: increased) == neutral.fill(scheme), "\(scheme)")
            }
        }
        // It is a grey: it has no hue to keep other colours away from.
        #expect(neutral.accentHueAngle == nil)
        #expect(ColorTone.blue.accentHueAngle != nil)
    }

    @Test("ink remains readable across appearances and increased contrast", arguments: ColorTone.allCases)
    func inksRead(tone: ColorTone) {
        for scheme in [ColorTone.Scheme.light, .dark] {
            for (increased, minimum) in [(false, 4.5), (true, 7.0)] {
                let ink = tone.ink(scheme, increasedContrast: increased)
                for background in ColorTone.pageLuminances(scheme) {
                    #expect(ink.contrast(onLuminance: background) >= minimum, "\(tone) \(scheme) \(increased)")
                }
            }
        }
        if tone != .neutral {
            #expect(tone.ink(.dark).lightness > tone.fill(.dark).lightness)
        }
    }

    @Test("colored actions pair with white foregrounds in both appearances")
    func glyphOnFills() {
        for tone in ColorTone.allCases where tone != .neutral {
            for scheme in [ColorTone.Scheme.light, .dark] {
                #expect(tone.glyph(scheme) == .white)
                #expect(ColorTone.contrast(tone.glyph(scheme), tone.fill(scheme).components(in: .sRGB)) >= 4.5)
            }
        }
    }

    @Test("bubble mixes match desktop OKLab tokens")
    func surfaces() {
        let light = OKLCH(lightness: 0.77 + 0.424 * 0.23, chroma: 0.199 * 0.23, hue: 265.638)
        let dark = OKLCH(lightness: 0.145 * 0.7 + 0.707 * 0.3, chroma: 0.165 * 0.3, hue: 254.624)
        #expect(ColorTone.blue.surface(.light) == light.components(in: .sRGB))
        #expect(ColorTone.blue.surface(.dark) == dark.components(in: .sRGB))
    }

    private func near(_ a: ColorTone.RGB, _ b: ColorTone.RGB, _ tolerance: Double = 0.001) -> Bool {
        abs(a.red - b.red) <= tolerance && abs(a.green - b.green) <= tolerance && abs(a.blue - b.blue) <= tolerance
    }

    @Test("text reads on the bubble at 4.5:1 and better, in every tone")
    func textReadsOnTheSurface() {
        for tone in ColorTone.allCases {
            let light = tone.bubbleInk(.light)
            #expect(ColorTone.contrast(light, tone.surface(.light)) >= 4.5, "\(tone)")
            #expect(ColorTone.contrast(tone.bubbleInk(.dark), tone.surface(.dark)) >= 4.5, "\(tone)")
            #expect(tone.bubbleInk(.dark) == .white)
            if tone == .neutral { #expect(light == .black) }
            else { #expect(light.red != light.green || light.green != light.blue) }
        }
    }

    @Test("mixing: none of the other is the colour itself, all of it is the other")
    func mixing() {
        let blue = ColorTone.RGB(hex: 0x5480F0)
        #expect(ColorTone.RGB.white.mixed(with: blue, share: 0) == .white)
        #expect(near(ColorTone.RGB.white.mixed(with: blue, share: 1), blue))
        #expect(ColorTone.RGB.white.mixed(with: blue, share: 0.5).hexString == "#AAC0F8")
        #expect(ColorTone.RGB(hex: 0x5480F0).hexString == "#5480F0")
    }

    @Test("WCAG contrast: the known extremes and a mid grey")
    func contrastMath() {
        #expect(abs(ColorTone.contrast(.white, .black) - 21) < 0.001)
        #expect(ColorTone.contrast(.black, .black) == 1)
        let grey = ColorTone.RGB(red: 0x76 / 255, green: 0x76 / 255, blue: 0x76 / 255)
        #expect(abs(ColorTone.contrast(grey, .white) - 4.54) < 0.01)
    }

    @Test("the standard colour is kept when it reads as text on every background, else the accessible one")
    func safeVariantChoosesByContrast() {
        let yellow = ColorTone.RGB(red: 1, green: 0.8, blue: 0)
        let darkYellow = ColorTone.RGB(red: 0.631, green: 0.416, blue: 0)
        let indigo = ColorTone.RGB(red: 0.380, green: 0.333, blue: 0.961)
        #expect(ColorTone.safeVariant(standard: yellow, accessible: darkYellow, on: [.white]) == darkYellow)
        #expect(ColorTone.safeVariant(standard: indigo, accessible: darkYellow, on: [.white]) == indigo)
        #expect(ColorTone.safeVariant(standard: yellow, accessible: darkYellow, on: [.black]) == yellow)
        #expect(ColorTone.safeVariant(standard: indigo, accessible: darkYellow, on: [.white, .black]) == darkYellow)
    }

    @Test("a glyph on the accent is white unless white falls under 3:1 there")
    func glyphColor() {
        #expect(ColorTone.glyphIsWhite(on: .init(red: 0, green: 0.533, blue: 1)))
        #expect(!ColorTone.glyphIsWhite(on: .init(red: 1, green: 0.839, blue: 0)))
        #expect(!ColorTone.glyphIsWhite(on: .init(red: 0.188, green: 0.820, blue: 0.345)))
    }

    @Test("the colorTone column writes the tone's name next to id and lastBackupAt")
    func colorToneWriteBody() throws {
        let body = SettingsWriteBody(
            id: "global", lastBackupAt: nil, columns: [SettingsColumn.colorTone.assigning(ColorTone.violet.rawValue)]
                .map { ($0.name, $0.value) })
        let object = try #require(
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(body)) as? [String: Any])
        #expect(Set(object.keys) == ["id", "lastBackupAt", "colorTone"])
        #expect(object["colorTone"] as? String == "violet")
        #expect(SettingsColumn.colorTone.name == "colorTone")
    }

    private static let catalogRow = #"""
        {"id":"g","modelCatalog":{
          "Anthropic Claude":[{"id":"claude-opus-5","displayName":"Claude Opus 5","snapshot":{"contextWindow":1000000,"reasoningLevels":["high"]}},
                              {"id":"bare"},{"displayName":"no id"}],
          "OpenAI GPT":[{"id":"gpt-5.6","displayName":"GPT-5.6","snapshot":{},"tier":"pro"}]}}
        """#

    @Test("a stored list reads leniently: only an entry without an id is skipped")
    func catalogReadsLeniently() throws {
        let catalog = try #require(try decode(Self.catalogRow).modelCatalog)
        let models = try #require(catalog.models(for: .anthropicClaude))
        #expect(models.map(\.id) == ["claude-opus-5", "bare"])
        #expect(models[0].snapshot.contextWindow == 1_000_000)
        #expect(models[1].displayName == "bare")
        #expect(catalog.models(for: .googleGemini) == nil)
    }

    @Test("replacing one provider's list leaves every other list exactly as stored")
    func settingOneListKeepsOthers() throws {
        let catalog = try #require(try decode(Self.catalogRow).modelCatalog)
        let updated = catalog.setting(
            [CachedModelEntry(id: "claude-haiku-5", displayName: "Claude Haiku 5", snapshot: ModelSnapshot())],
            for: .anthropicClaude)
        #expect(updated.models(for: .anthropicClaude)?.map(\.id) == ["claude-haiku-5"])
        #expect(updated.lists["OpenAI GPT"] == catalog.lists["OpenAI GPT"])
        let json = try #require(
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(updated)) as? [String: Any])
        let openAI = try #require(json["OpenAI GPT"] as? [[String: Any]])
        #expect(openAI.first?["tier"] as? String == "pro")
    }

    @Test("a modelCatalog that is not an object is an unreadable column, never written over")
    func catalogOfAnotherShapeIsUnreadable() throws {
        let snapshot = try decode(#"{"id":"g","modelCatalog":["x"]}"#)
        #expect(snapshot.modelCatalog == nil)
        #expect(snapshot.unreadableColumns == ["modelCatalog"])
    }
}
