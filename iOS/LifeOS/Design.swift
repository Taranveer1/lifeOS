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
    static let amber = tone(0xB86A1B, 0xF5B971)
    static let amberTint = tone(0xF6EAD9, 0x3E3121)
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
    func panel(padding: CGFloat = 16, cornerRadius: CGFloat = 16) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Ink.surface, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Ink.line.opacity(0.85), lineWidth: 0.75)
            }
            .shadow(color: Color.black.opacity(0.035), radius: 8, y: 2)
    }

    func heroSurface(cornerRadius: CGFloat = 20) -> some View {
        self.padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(Ink.onHero)
            .background(
                LinearGradient(
                    colors: [Ink.hero, Color(red: 0.125, green: 0.125, blue: 0.118)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75)
            }
            .shadow(color: Color.black.opacity(0.14), radius: 14, y: 6)
    }

    func instrumentSurface(_ tint: Color) -> some View {
        background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Ink.surface)
                .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).fill(tint.opacity(0.05)) }
                .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Ink.line, lineWidth: 0.75) }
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

struct RingGauge<Center: View>: View {
    let progress: Double
    let tint: Color
    var track: Color? = nil
    var lineWidth: CGFloat = 7
    @ViewBuilder var center: () -> Center

    var body: some View {
        let clamped = min(1, max(0, progress))
        ZStack {
            Circle()
                .stroke(track ?? tint.opacity(0.16), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: clamped)
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.35), value: clamped)
            center()
        }
        .padding(lineWidth / 2)
    }
}

struct StatusPill: View {
    let text: String
    var icon: String? = nil
    var tint: Color = Ink.signal
    var background: Color = Ink.raised

    var body: some View {
        HStack(spacing: 5) {
            if let icon {
                Image(systemName: icon)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(tint)
            }
            Text(text)
                .font(.caption.weight(.semibold))
                .monospacedDigit()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(background, in: Capsule())
    }
}

struct QuickDurationChips: View {
    @Binding var minutes: Int
    let maxMinutes: Int
    var options: [Int] = [1, 5, 10, 15, 30]
    var onHero: Bool = false

    var body: some View {
        let available = options.filter { $0 <= max(1, maxMinutes) }
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(available.isEmpty ? [min(5, max(1, maxMinutes))] : available, id: \.self) { value in
                    let selected = minutes == value
                    Button {
                        minutes = value
                    } label: {
                        Text(ActivityStore.duration(Double(value)))
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .foregroundStyle(
                                selected
                                    ? (onHero ? Ink.hero : Ink.paper)
                                    : (onHero ? Ink.onHero : Ink.text)
                            )
                            .background(
                                selected
                                    ? (onHero ? Ink.heroAccent : Ink.signal)
                                    : (onHero ? Color.white.opacity(0.12) : Ink.raised),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(value) minutes")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }
}

struct PillSegmentedBar<SelectionValue: Hashable>: View {
    let title: String
    let options: [(label: String, value: SelectionValue)]
    @Binding var selection: SelectionValue
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                menu
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 2) {
                        ForEach(options, id: \.value) { option in
                            let isSelected = selection == option.value
                            Button {
                                selection = option.value
                            } label: {
                                Text(option.label)
                                    .font(.subheadline.weight(isSelected ? .semibold : .regular))
                                    .fixedSize(horizontal: true, vertical: false)
                                    .padding(.horizontal, 6)
                                    .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44)
                                    .foregroundStyle(isSelected ? Ink.paper : Ink.muted)
                                    .background {
                                        if isSelected {
                                            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Ink.text)
                                        }
                                    }
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                            .accessibilityIdentifier(title + "." + option.label)
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(title)
                    menu
                }
            }
        }
        .padding(3)
        .background(Ink.raised, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }

    private var menu: some View {
        Menu {
            Picker(title, selection: $selection) {
                ForEach(options, id: \.value) { option in
                    Text(option.label).tag(option.value)
                }
            }.pickerStyle(.inline)
        } label: {
            HStack {
                Text(options.first { $0.value == selection }?.label ?? title)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(Ink.text)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
        .accessibilityValue(options.first { $0.value == selection }?.label ?? "")
        .accessibilityIdentifier(title + ".menu")
    }
}
