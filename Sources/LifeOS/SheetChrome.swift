import SwiftUI

let primaryActionFill = LinearGradient(
    colors: [Color(red: 0.31, green: 0.86, blue: 0.74), Color(red: 0.75, green: 0.90, blue: 0.57)],
    startPoint: .leading, endPoint: .trailing
)

struct PlannerTabs: View {
    let label: String
    let choices: [String]
    @Binding var selection: String

    var body: some View {
        HStack(spacing: 2) {
            ForEach(choices, id: \.self) { choice in
                Button { selection = choice } label: {
                    Text(choice).lineLimit(1).font(.system(size: 12, weight: selection == choice ? .semibold : .regular))
                        .padding(.horizontal, 10).frame(height: 26)
                        .foregroundStyle(selection == choice ? ink : muted)
                        .background(selection == choice ? paper : .clear, in: RoundedRectangle(cornerRadius: 6))
                }.buttonStyle(.plain).accessibilityAddTraits(selection == choice ? .isSelected : [])
            }
        }.padding(3).background(soft, in: RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .contain).accessibilityLabel(label)
    }
}

struct PlannerSheetHeader: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let icon: String
    var subtitle: String? = nil
    var escapeCloses = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 18, weight: .medium))
                .foregroundStyle(coral)
                .frame(width: 40, height: 40).background(coral.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 21, weight: .semibold)).tracking(-0.45)
                    .foregroundStyle(ink).accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            ToolButton(icon: "xmark", hint: "Close") { dismiss() }
                .accessibilityIdentifier("sheet-close")
                .keyboardShortcut(escapeCloses ? .cancelAction : nil)
        }.padding(.horizontal, 20).padding(.vertical, 15).background(paper)
    }
}

struct PlannerActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    var primary = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 12).frame(minHeight: 30)
            .foregroundStyle(primary ? (enabled ? shell : muted) : configuration.role == .destructive ? .red : ink)
            .background { RoundedRectangle(cornerRadius: 8).fill(primary && enabled ? AnyShapeStyle(primaryActionFill) : AnyShapeStyle(soft)) }
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(ink.opacity(primary ? 0 : 0.09)).allowsHitTesting(false) }
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.62)
            .contentShape(RoundedRectangle(cornerRadius: 8))
    }
}

extension View {
    func plannerCard(padding: CGFloat = 14) -> some View {
        self.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background(paper, in: RoundedRectangle(cornerRadius: 13))
            .overlay {
                RoundedRectangle(cornerRadius: 13).strokeBorder(ink.opacity(0.08)).allowsHitTesting(false)
            }
    }
}
