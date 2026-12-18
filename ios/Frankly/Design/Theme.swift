import SwiftUI
import UIKit

// The web app's design tokens, value for value.
//
// Source of truth: `frontend/src/index.css` (`[data-theme='dark']` / `[data-theme='light']`)
// and `docs/design/design-system.md`. Each colour is defined once per theme and resolves
// at draw time from the window's interface style, which `ThemeStore` sets — so a token
// read anywhere (a sheet, an alert tint, a chart) follows the toggle without any view
// passing the theme down.

extension UIColor {
    convenience init(rgb: UInt32, alpha: CGFloat = 1) {
        self.init(
            red: CGFloat((rgb >> 16) & 0xFF) / 255,
            green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255,
            alpha: alpha
        )
    }
}

extension Color {
    /// A token: `light` under the light theme, `dark` otherwise. Dark is the default,
    /// as on the web, so an unspecified style draws dark.
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            UIColor(rgb: traits.userInterfaceStyle == .light ? light : dark)
        })
    }

    // Surfaces
    static let paper = Color(light: 0xF1EDE3, dark: 0x161510)
    static let surface = Color(light: 0xFFFFFF, dark: 0x1E1C15)
    static let surface2 = Color(light: 0xF8F5EE, dark: 0x262218)
    static let inset = Color(light: 0xF4F1E8, dark: 0x211E16)
    static let field = Color(light: 0xFCFBF7, dark: 0x211E16)

    // Text
    static let ink = Color(light: 0x1B1A15, dark: 0xF3F0E7)
    static let ink2 = Color(light: 0x46443B, dark: 0xC9C4B5)
    static let muted = Color(light: 0x736F65, dark: 0x8E897A)
    static let faint = Color(light: 0xA8A399, dark: 0x615C50)

    // Lines
    static let line = Color(light: 0xE6E1D4, dark: 0x322E24)
    static let line2 = Color(light: 0xDAD4C5, dark: 0x403A2D)

    // Meaning. Colour encodes meaning, never mood decoration.
    static let go = Color(light: 0x1F7A4D, dark: 0x63C68C)
    static let wait = Color(light: 0x9A6A09, dark: 0xE7B84B)
    static let skip = Color(light: 0x385E8F, dark: 0x84ABDB)
    static let call = Color(light: 0x5A45B4, dark: 0xB098F0)
    static let over = Color(light: 0xC2562F, dark: 0xE2865C)
    static let focus = Color(light: 0x9A6A09, dark: 0xE7C24B)

    static let goSoft = Color(light: 0xE6F1EA, dark: 0x15291E)
    static let waitSoft = Color(light: 0xF4ECD9, dark: 0x2A2310)
    static let skipSoft = Color(light: 0xE8EDF6, dark: 0x15212E)
    static let callSoft = Color(light: 0xECE8F8, dark: 0x211B31)
    static let overSoft = Color(light: 0xF7E7DF, dark: 0x2C1C12)

    // Categories
    static let catGrocery = Color(light: 0x5E8C2E, dark: 0x9BC85F)
    static let catDining = Color(light: 0xBF6A2C, dark: 0xE8995A)
    static let catTransport = Color(light: 0x2A7C9C, dark: 0x62B0CE)
    static let catFun = Color(light: 0xB4519E, dark: 0xDB85C6)
    static let catBills = Color(light: 0x67637F, dark: 0x9C97B4)
    static let catSavings = Color(light: 0x9C7507, dark: 0xE7C24B)
    static let catHealth = Color(light: 0xB14A5C, dark: 0xE58BA0)

    /// The logo's full stop sits on an `ink` tile, which inverts with the theme, so it
    /// takes the *other* theme's green (see `components/Logo.tsx`).
    static let markDot = Color(light: 0x63C68C, dark: 0x1F7A4D)

    /// A stored `#RRGGBB`, unthemed. Only for a colour the user picked outside the palette.
    init?(hex: String?) {
        guard let hex, hex.count == 7, hex.hasPrefix("#"),
              let value = UInt32(hex.dropFirst(), radix: 16)
        else { return nil }
        self.init(uiColor: UIColor(rgb: value))
    }
}

// MARK: - Type

/// The three families, at the weights the web loads (`index.html`'s Google Fonts URL).
/// Bundled in `Resources/Fonts` and listed under `UIAppFonts` in Info.plist.
enum Face {
    enum Weight { case regular, medium, semibold, bold }

    /// Bricolage Grotesque: headings and the product's voice ("— frankly").
    static func display(_ weight: Weight) -> String {
        weight == .bold ? "BricolageGrotesque-Bold" : "BricolageGrotesque-SemiBold"
    }

    /// Hanken Grotesk: body text, labels, inputs.
    static func body(_ weight: Weight) -> String {
        switch weight {
        case .regular: "HankenGrotesk-Regular"
        case .medium: "HankenGrotesk-Medium"
        case .semibold: "HankenGrotesk-SemiBold"
        case .bold: "HankenGrotesk-Bold"
        }
    }

    /// Space Grotesk: every figure. Always paired with `.monospacedDigit()` (tabular-nums).
    static func num(_ weight: Weight) -> String {
        switch weight {
        case .regular: "SpaceGrotesk-Regular"
        case .medium: "SpaceGrotesk-Medium"
        case .semibold: "SpaceGrotesk-SemiBold"
        case .bold: "SpaceGrotesk-Bold"
        }
    }

    static let all: [String] = [
        display(.semibold), display(.bold),
        body(.regular), body(.medium), body(.semibold), body(.bold),
        num(.regular), num(.medium), num(.semibold), num(.bold),
    ]
}

extension Font {
    /// Sizes are the web's pixel values; they scale with Dynamic Type from there.
    static func display(_ size: CGFloat, _ weight: Face.Weight = .semibold, relativeTo style: TextStyle = .title2) -> Font {
        .custom(Face.display(weight), size: size, relativeTo: style)
    }

    static func body(_ size: CGFloat, _ weight: Face.Weight = .regular, relativeTo style: TextStyle = .body) -> Font {
        .custom(Face.body(weight), size: size, relativeTo: style)
    }

    static func num(_ size: CGFloat, _ weight: Face.Weight = .regular, relativeTo style: TextStyle = .body) -> Font {
        .custom(Face.num(weight), size: size, relativeTo: style).monospacedDigit()
    }
}

// MARK: - Theme preference

/// Light or dark, chosen in the top bar. Dark by default and remembered per device,
/// as `frankly-theme` is in the browser.
@MainActor
@Observable
final class ThemeStore {
    enum Mode: String { case dark, light }

    private static let key = "frankly-theme"

    var mode: Mode {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: Self.key) }
    }

    init() {
        mode = Mode(rawValue: UserDefaults.standard.string(forKey: Self.key) ?? "") ?? .dark
        #if DEBUG
        if let raw = ProcessInfo.processInfo.environment["FRANKLY_DEBUG_THEME"], let m = Mode(rawValue: raw) { mode = m }
        #endif
    }

    var colorScheme: ColorScheme { mode == .dark ? .dark : .light }

    func toggle() { mode = mode == .dark ? .light : .dark }
}

// MARK: - Shape and depth

enum Radius {
    static let card: CGFloat = 16
    static let input: CGFloat = 11
    static let sheet: CGFloat = 22
}

/// `--shadow`: a hairline highlight plus a long, soft drop. SwiftUI has no spread, so the
/// drop is approximated with a tighter radius and a lower opacity than the CSS.
struct CardShadow: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content.shadow(
            color: .black.opacity(scheme == .dark ? 0.45 : 0.10),
            radius: scheme == .dark ? 18 : 16,
            x: 0,
            y: scheme == .dark ? 12 : 10
        )
    }
}

extension View {
    func cardShadow() -> some View { modifier(CardShadow()) }
}
