import Foundation

/// `settings.colorTone` (the desktop's `ColorToneSchema`): the accent the whole app is painted in. The column is
/// plain text on the desktop, so anything it does not know, or no value at all, reads as `neutral`, as there.
/// The action, ink and bubble tokens mirror the desktop palette in globals.css.
public enum ColorTone: String, CaseIterable, Sendable, Identifiable {
    case neutral, emerald, blue, violet, rose, pink, orange, yellow

    public var id: String { rawValue }

    public init(stored: String?) {
        self = stored.flatMap(Self.init(rawValue:)) ?? .neutral
    }

    public enum Scheme: Sendable {
        case light, dark
    }

    /// Neutral, as the desktop paints its default: the base tokens of its stylesheet (`:root` and `.dark` in
    /// `globals.css`, shadcn's neutral), converted. Black on white in light, the other way round in dark.
    public enum Neutral {
        /// `--primary`: what fills a button, and what text in the tone is written in.
        public static func primary(_ scheme: Scheme) -> OKLCH {
            OKLCH(lightness: scheme == .light ? 0.205 : 0.922, chroma: 0, hue: 0)
        }

        /// `--primary-foreground`: what is drawn on `primary`.
        public static func primaryForeground(_ scheme: Scheme) -> OKLCH {
            OKLCH(lightness: scheme == .light ? 0.985 : 0.205, chroma: 0, hue: 0)
        }

        /// `--secondary`: a quiet surface, the bubble of what the user wrote.
        public static func secondary(_ scheme: Scheme) -> OKLCH {
            OKLCH(lightness: scheme == .light ? 0.97 : 0.269, chroma: 0, hue: 0)
        }
    }

    /// The gamut the tones are drawn in: the phone's.
    public static let gamut = OKLCH.Gamut.displayP3

    /// The desktop's solid actions keep the same fill across appearances.
    public func fill(_ scheme: Scheme) -> OKLCH {
        switch self {
        case .neutral: Neutral.primary(scheme)
        case .emerald: OKLCH(lightness: 0.432, chroma: 0.095, hue: 166.913)
        case .blue: OKLCH(lightness: 0.424, chroma: 0.199, hue: 265.638)
        case .violet: OKLCH(lightness: 0.432, chroma: 0.232, hue: 292.759)
        case .rose: OKLCH(lightness: 0.455, chroma: 0.188, hue: 13.697)
        case .pink: OKLCH(lightness: 0.52, chroma: 0.14, hue: 345)
        case .orange: OKLCH(lightness: 0.470, chroma: 0.157, hue: 37.304)
        case .yellow: OKLCH(lightness: 0.476, chroma: 0.114, hue: 61.907)
        }
    }

    private func baseInk(_ scheme: Scheme) -> OKLCH {
        switch (self, scheme) {
        case (.emerald, .dark): OKLCH(lightness: 0.696, chroma: 0.170, hue: 162.480)
        case (.blue, .dark): OKLCH(lightness: 0.707, chroma: 0.165, hue: 254.624)
        case (.violet, .dark): OKLCH(lightness: 0.702, chroma: 0.183, hue: 293.541)
        case (.rose, .dark): OKLCH(lightness: 0.712, chroma: 0.194, hue: 13.428)
        case (.pink, .dark): OKLCH(lightness: 0.77, chroma: 0.15, hue: 345)
        case (.pink, .light): OKLCH(lightness: 0.47, chroma: 0.145, hue: 345)
        case (.orange, .dark): OKLCH(lightness: 0.750, chroma: 0.183, hue: 55.934)
        case (.yellow, .dark): OKLCH(lightness: 0.852, chroma: 0.199, hue: 91.936)
        case (.yellow, .light): OKLCH(lightness: 0.421, chroma: 0.095, hue: 57.708)
        default: fill(scheme)
        }
    }

    /// The least contrast an ink has with the page: WCAG's 4.5:1 for text and a little over, since a colour is
    /// rounded to eight bits on its way to the screen; 7:1 under Increase Contrast.
    public static func inkContrast(increased: Bool) -> Double { increased ? 7.1 : 4.6 }

    /// The luminances of what the chat's text stands on: the page, and a cell or card over it.
    public static func pageLuminances(_ scheme: Scheme) -> [Double] {
        switch scheme {
        case .light: [1]
        case .dark: [0, 0.0185]
        }
    }

    /// The desktop ink, adjusted only if iOS's page colors or Increase Contrast require it.
    public func ink(_ scheme: Scheme, increasedContrast: Bool = false) -> OKLCH {
        baseInk(scheme).readable(
            on: Self.pageLuminances(scheme), minimum: Self.inkContrast(increased: increasedContrast), in: Self.gamut)
    }

    public func glyph(_ scheme: Scheme) -> RGB {
        self == .neutral ? Neutral.primaryForeground(scheme).components(in: .sRGB) : .white
    }

    /// Match the desktop's OKLab mix of the action fill in light and the accent ink in dark.
    public func surface(_ scheme: Scheme) -> RGB {
        guard self != .neutral else { return Neutral.secondary(scheme).components(in: .sRGB) }
        let dark = scheme == .dark
        let color = dark ? baseInk(.dark) : fill(.light)
        let share = dark ? 0.30 : 0.23
        let backgroundLightness = dark ? 0.145 : 1.0
        return OKLCH(
            lightness: backgroundLightness * (1 - share) + color.lightness * share,
            chroma: color.chroma * share, hue: color.hue
        ).components(in: .sRGB)
    }

    /// The bubble's own text color: the light tone's ink mixed with the neutral foreground.
    public func bubbleInk(_ scheme: Scheme) -> RGB {
        if scheme == .dark { return .white }
        if self == .neutral { return .black }
        let ink = baseInk(.light)
        return OKLCH(
            lightness: ink.lightness * 0.70 + 0.145 * 0.30,
            chroma: ink.chroma * 0.70, hue: ink.hue
        ).components(in: .sRGB)
    }

    /// The original swatches are still used for the map's independent day palette.
    public var reference: RGB? {
        switch self {
        case .neutral: nil
        case .emerald: RGB(hex: 0x6CB362)
        case .blue: RGB(hex: 0x5480F0)
        case .violet: RGB(hex: 0x8553E7)
        case .rose: RGB(hex: 0xE17EAD)
        case .pink: RGB(hex: 0xF68BCA)
        case .orange: RGB(hex: 0xDE8344)
        case .yellow: RGB(hex: 0xEDC859)
        }
    }

    /// The fill's HSB hue, for distinguishing nearby palette colors.
    public var accentHueAngle: Double? {
        self == .neutral ? nil : fill(.light).components(in: .sRGB).hueAngle
    }

    /// sRGB components, gamma-encoded, each 0…1.
    public struct RGB: Equatable, Sendable {
        public var red: Double
        public var green: Double
        public var blue: Double

        public init(red: Double, green: Double, blue: Double) {
            self.red = red
            self.green = green
            self.blue = blue
        }

        /// `0x5480F0`.
        public init(hex: UInt32) {
            self.init(
                red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                blue: Double(hex & 0xFF) / 255)
        }

        public static let white = RGB(red: 1, green: 1, blue: 1)
        public static let black = RGB(red: 0, green: 0, blue: 0)

        /// `share` of `other` in this colour, channel by channel as they are encoded: what drawing `other` over
        /// this one at that opacity gives.
        public func mixed(with other: RGB, share: Double) -> RGB {
            let s = min(max(share, 0), 1)
            return RGB(
                red: red + (other.red - red) * s, green: green + (other.green - green) * s,
                blue: blue + (other.blue - blue) * s)
        }

        /// `#5480F0`.
        public var hexString: String {
            let channels = [red, green, blue].map { Int((min(max($0, 0), 1) * 255).rounded()) }
            return String(format: "#%02X%02X%02X", channels[0], channels[1], channels[2])
        }
    }

    /// WCAG 2's minimum for text; a tint colours links and button titles, so it is held to this.
    public static let textContrast = 4.5
    /// WCAG 2's minimum for a graphical object, such as the send button's glyph.
    public static let graphicContrast = 3.0

    /// WCAG 2 relative luminance.
    public static func luminance(_ color: RGB) -> Double {
        func linear(_ channel: Double) -> Double {
            let c = min(max(channel, 0), 1)
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(color.red) + 0.7152 * linear(color.green) + 0.0722 * linear(color.blue)
    }

    /// WCAG 2 contrast ratio, 1…21.
    public static func contrast(_ a: RGB, _ b: RGB) -> Double {
        let (la, lb) = (luminance(a), luminance(b))
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// A colour as it is when that reads as text on every background given; otherwise its accessible variant.
    public static func safeVariant(standard: RGB, accessible: RGB, on backgrounds: [RGB]) -> RGB {
        backgrounds.allSatisfy { contrast(standard, $0) >= textContrast } ? standard : accessible
    }

    /// A glyph on the accent is white, as iOS draws it, unless white would not stand out from that accent.
    public static func glyphIsWhite(on accent: RGB) -> Bool {
        contrast(.white, accent) >= graphicContrast
    }
}
