import SwiftUI

struct LauncherView: View {
    @EnvironmentObject private var planner: Planner
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var query = ""
    @State private var kind: ItemKind
    @State private var highlighted = 0

    init(initialKind: ItemKind) { _kind = State(initialValue: initialKind) }

    // "new event tomorrow at 10 Design review" and the Event button build the same draft.
    private var command: (kind: ItemKind, input: String) {
        let words = query.split(maxSplits: 2, whereSeparator: \.isWhitespace)
        guard words.count >= 2, words[0].lowercased() == "new",
              let explicitKind = ItemKind(rawValue: words[1].lowercased()) else { return (kind, query) }
        return (explicitKind, words.count == 3 ? String(words[2]) : "")
    }

    var body: some View {
        let command = command
        let draft = planner.captureDraft(command.kind, input: command.input).item
        let matches = Array(planner.active.filter { planner.matches($0, query) }
            .sorted { $0.modified > $1.modified }.prefix(30))
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").font(.system(size: 19, weight: .medium)).foregroundStyle(.white.opacity(0.65))
                TextField("Search or create…", text: $query)
                    .font(.system(size: 20, weight: .medium)).textFieldStyle(.plain)
                    .focused($focused).onSubmit { runSelection(matches) }
                    .onKeyPress(.downArrow) { highlighted = min(matches.count, highlighted + 1); return .handled }
                    .onKeyPress(.upArrow) { highlighted = max(0, highlighted - 1); return .handled }
                Button("esc") { dismiss() }.keyboardShortcut(.cancelAction)
                    .buttonStyle(.plain).font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.65)).padding(.horizontal, 6).padding(.vertical, 4)
                    .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 4))
            }.padding(.horizontal, 20).frame(height: 60)
            HStack(spacing: 6) {
                ForEach(ItemKind.allCases) { option in
                    Button {
                        query = command.input
                        kind = option
                        highlighted = 0
                        focused = true
                    } label: {
                        Label(option.label, systemImage: option.symbol)
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 9).padding(.vertical, 5)
                            .foregroundStyle(command.kind == option ? .white : .white.opacity(0.7))
                            .background(command.kind == option ? coral.opacity(0.86) : .white.opacity(0.075), in: Capsule())
                    }.buttonStyle(.plain).accessibilityAddTraits(command.kind == option ? .isSelected : [])
                }
            }.padding(.horizontal, 18).padding(.bottom, 15)
            Divider().overlay(.white.opacity(0.08))
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        sectionLabel("Create")
                        Button { planner.prepareCapture(command.kind, input: command.input) } label: {
                            HStack(spacing: 11) {
                                Image(systemName: command.kind.symbol).foregroundStyle(coral)
                                    .frame(width: 32, height: 32).background(coral.opacity(0.14), in: RoundedRectangle(cornerRadius: 9))
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(draft.title.isEmpty ? "New " + command.kind.rawValue : draft.title)
                                        .font(.system(size: 14, weight: .semibold)).lineLimit(1)
                                    if draft.date != nil || !draft.tags.isEmpty {
                                        HStack(spacing: 8) {
                                            if let date = draft.date {
                                                Label(date.formatted(date: .abbreviated, time: draft.allDay ? .omitted : .shortened), systemImage: "calendar")
                                            }
                                            if !draft.tags.isEmpty { Text(draft.tags.map { "#" + $0 }.joined(separator: " ")) }
                                        }.font(.caption).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                                    }
                                }
                                Spacer()
                                Image(systemName: "return").foregroundStyle(.white.opacity(0.5))
                            }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                                .background(.white.opacity(highlighted == 0 ? 0.12 : 0.05), in: RoundedRectangle(cornerRadius: 10))
                        }.buttonStyle(.plain).id(0)
                        if !matches.isEmpty {
                            sectionLabel(query.isEmpty ? "Recent" : "Results")
                            ForEach(Array(matches.enumerated()), id: \.element.id) { index, item in
                                Button { open(item) } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: item.kind.symbol).frame(width: 22).foregroundStyle(.white.opacity(0.55))
                                        Text(item.title).lineLimit(1)
                                        Spacer()
                                        Text(item.kind.label).foregroundStyle(.white.opacity(0.5)).font(.caption)
                                    }.padding(.horizontal, 10).frame(height: 32).contentShape(Rectangle())
                                        .background(.white.opacity(highlighted == index + 1 ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 7))
                                }.buttonStyle(.plain).id(index + 1)
                            }
                        }
                    }.padding(.horizontal, 12).padding(.bottom, 12)
                }.onChange(of: highlighted) { _, index in scroll.scrollTo(index) }
            }
        }.foregroundStyle(.white).background(Color(white: 0.105))
            .environment(\.colorScheme, .dark).tint(coral)
            .plannerSheetSize(width: 540, height: matches.isEmpty ? 193 : min(365, 220 + CGFloat(matches.count) * 36))
            .onAppear { focused = true }.onChange(of: query) { highlighted = 0 }
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.55))
            .padding(.leading, 7).padding(.top, 11).padding(.bottom, 3)
    }

    private func open(_ item: Item) {
        planner.select(item.id)
        dismiss()
    }

    private func runSelection(_ matches: [Item]) {
        if matches.indices.contains(highlighted - 1) { open(matches[highlighted - 1]) }
        else { planner.prepareCapture(command.kind, input: command.input) }
    }
}
