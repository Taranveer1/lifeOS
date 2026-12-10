import SwiftUI

enum Ink {
    private static func tone(_ light: Int, _ dark: Int) -> Color {
        Color(uiColor: UIColor { traits in
            let value = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat((value >> 16) & 255) / 255,
                green: CGFloat((value >> 8) & 255) / 255,
                blue: CGFloat(value & 255) / 255,
                alpha: 1
            )
        })
    }

    static let paper = tone(0xF8F5EE, 0x1A1917)
    static let surface = tone(0xFFFDFA, 0x242321)
    static let raised = tone(0xECE7DD, 0x302E2A)
    static let text = tone(0x26241F, 0xF6F1E7)
    static let muted = tone(0x686257, 0xBDB5A7)
    static let line = tone(0xD9D2C6, 0x48443D)
    static let signal = tone(0xAC3C25, 0xFFA081)

    static let hero = Color(red: 0.165, green: 0.165, blue: 0.153)
    static let onHero = Color(red: 1, green: 0.976, blue: 0.933)
    static let heroAccent = Color(red: 1, green: 0.64, blue: 0.49)

    static let forest = tone(0x365D4D, 0xB1CEAD)
    static let sage = tone(0xDFE8DA, 0x344538)
    static let citrus = tone(0x326C71, 0x90CBCD)
    static let sleep = tone(0x6C5486, 0xCAB4DF)
    static let sand = tone(0xEDE5F0, 0x3D3540)
}

struct Kicker: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .font(.system(.caption2, design: .monospaced, weight: .semibold))
            .tracking(1.2)
    }
}

struct PageTitle: View {
    let brand: String
    let title: String

    private var context: String {
        brand.components(separatedBy: "/").last?.trimmingCharacters(in: .whitespaces) ?? brand
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !context.isEmpty {
                Kicker(context).foregroundStyle(Ink.muted)
            }
            Text(title)
                .font(.system(.largeTitle, design: .serif, weight: .medium))
                .tracking(-1.1)
                .foregroundStyle(Ink.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SolidButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(Ink.paper)
            .background(Ink.signal, in: RoundedRectangle(cornerRadius: 12))
            .opacity(isEnabled ? (configuration.isPressed ? 0.78 : 1) : 0.45)
    }
}

extension View {
    func panel() -> some View {
        padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Ink.surface, in: RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14).strokeBorder(Ink.line, lineWidth: 0.75)
            }
    }

    func instrumentSurface(_ tint: Color) -> some View {
        background {
            RoundedRectangle(cornerRadius: 16)
                .fill(Ink.surface)
                .overlay { RoundedRectangle(cornerRadius: 16).fill(tint.opacity(0.04)) }
                .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Ink.line, lineWidth: 0.75) }
        }
    }

    func pageStyle() -> some View {
        padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 32)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
    }
}
