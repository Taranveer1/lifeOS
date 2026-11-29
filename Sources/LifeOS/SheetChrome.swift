import SwiftUI

struct PlannerSheetHeader: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let icon: String
    var subtitle: String? = nil
    var escapeCloses = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 18, weight: .medium))
                .foregroundStyle(Color(red: 1, green: 0.57, blue: 0.47))
                .frame(width: 40, height: 40).background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 21, weight: .semibold)).tracking(-0.45)
                    .foregroundStyle(.white).accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(.white.opacity(0.76))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            ToolButton(icon: "xmark", hint: "Close", dark: true) { dismiss() }
                .accessibilityIdentifier("sheet-close")
                .keyboardShortcut(escapeCloses ? .cancelAction : nil)
        }.padding(.horizontal, 20).padding(.vertical, 15).background(shell)
    }
}

struct PlannerActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    var primary = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 12).frame(minHeight: 30)
            .foregroundStyle(primary ? (enabled ? Color.white : muted) : configuration.role == .destructive ? .red : ink)
            .background(primary && enabled ? Color(red: 0.78, green: 0.22, blue: 0.14) : soft, in: RoundedRectangle(cornerRadius: 8))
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
