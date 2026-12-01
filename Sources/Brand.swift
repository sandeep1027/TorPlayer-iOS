import SwiftUI

/// The colours of the TorPlayer logo.
enum Brand {
    private static let violetBlack = Color(red: 0x1A / 255.0, green: 0x10 / 255.0, blue: 0x2E / 255.0)
    /// Pure black leaves OLED screens unlit, if chosen in Settings.
    static var background: Color {
        UserDefaults.standard.bool(forKey: SettingKey.pureBlack) ? .black : violetBlack
    }
    static let card = Color(red: 0x2B / 255.0, green: 0x1D / 255.0, blue: 0x4A / 255.0)
    static let violet = Color(red: 0xA7 / 255.0, green: 0x8B / 255.0, blue: 0xFA / 255.0)
    static let teal = Color(red: 0x5F / 255.0, green: 0xD0 / 255.0, blue: 0xC5 / 255.0)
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
            Text(title).font(.headline)
        }
    }
}
