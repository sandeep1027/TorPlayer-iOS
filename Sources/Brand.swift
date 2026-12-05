import SwiftUI
import UIKit

/// The colours of the TorPlayer logo, in a dark and a light form.
enum Brand {
    private static func colour(_ value: UInt32) -> UIColor {
        UIColor(
            red: CGFloat((value >> 16) & 0xff) / 255, green: CGFloat((value >> 8) & 0xff) / 255,
            blue: CGFloat(value & 0xff) / 255, alpha: 1
        )
    }

    private static func pair(_ dark: UInt32, _ light: UInt32) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? colour(dark) : colour(light) })
    }

    /// Pure black leaves OLED screens unlit, if chosen in Settings.
    static var background: Color {
        pair(UserDefaults.standard.bool(forKey: SettingKey.pureBlack) ? 0x000000 : 0x120B22, 0xF4F1FD)
    }
    static let card = pair(0x241840, 0xFFFFFF)
    /// Shadows take the hue of what they fall on, never plain grey.
    static let shadow = Color(uiColor: UIColor {
        $0.userInterfaceStyle == .dark
            ? colour(0x05020E).withAlphaComponent(0.55) : colour(0x6D45D9).withAlphaComponent(0.20)
    })
    /// Chips and round buttons on a card, and the text on them.
    static let chip = pair(0x36275F, 0xE9E2FB)
    static let chipText = pair(0xDDD3FA, 0x3C2A75)
    /// Text on violet.
    static let onViolet = pair(0x1A102E, 0xFFFFFF)
    /// The card that stands out.
    static let highlight = pair(0x45308A, 0xE2D7FF)
    // Darker on a light background, so that text stays readable.
    static let violet = pair(0xA78BFA, 0x6D45D9)
    static let teal = pair(0x5FD0C5, 0x0F766E)
}

/// The look chosen in Settings: dark, light or the iPhone's own.
private struct Themed: ViewModifier {
    @AppStorage(SettingKey.theme) private var theme = "dark"

    func body(content: Content) -> some View {
        content.preferredColorScheme(theme == "light" ? .light : theme == "system" ? nil : .dark)
    }
}

extension View {
    func themed() -> some View { modifier(Themed()) }
}

/// The logo: a bar with a play triangle beneath it.
struct LogoMark: View {
    var size: CGFloat = 56

    var body: some View {
        // Drawn on the same 72 point grid as the Android icon.
        Canvas { context, area in
            let unit = area.width / 72
            let bar = Path(
                roundedRect: CGRect(x: 14 * unit, y: 11 * unit, width: 44 * unit, height: 12 * unit),
                cornerRadius: 6 * unit
            )
            context.fill(bar, with: .color(Brand.teal))

            var play = Path()
            play.move(to: CGPoint(x: 29 * unit, y: 31 * unit))
            play.addLine(to: CGPoint(x: 54 * unit, y: 46 * unit))
            play.addLine(to: CGPoint(x: 29 * unit, y: 61 * unit))
            play.closeSubpath()
            context.fill(play, with: .color(Brand.violet))
            context.stroke(
                play,
                with: .color(Brand.violet),
                style: StrokeStyle(lineWidth: 5 * unit, lineJoin: .round)
            )
        }
        .frame(width: size, height: size)
        .background(Brand.card, in: RoundedRectangle(cornerRadius: size / 4))
        .accessibilityHidden(true)
    }
}

struct SectionHeading: View {
    let title: LocalizedStringKey

    var body: some View {
        HStack(spacing: 8) {
            Capsule().fill(Brand.teal).frame(width: 16, height: 4)
            Text(title).font(.cardTitle)
        }
    }
}
