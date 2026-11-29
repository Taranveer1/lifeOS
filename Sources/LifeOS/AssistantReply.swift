import SwiftUI

/// Keep Foundation's inline formatting and lay out its Markdown blocks for a sidebar.
struct AssistantReply {
    enum Block {
        case heading(Int, AttributedString)
        case paragraph(AttributedString)
        case listItem(String, Int, AttributedString)
        case quote(AttributedString)
        case code(AttributedString)
        case divider
        case table(Table)
    }

    struct Table {
        let id: Int
        var headers: [AttributedString]
        var rows: [[AttributedString]] = []

        mutating func set(_ text: AttributedString, column: Int, row: Int) {
            guard headers.indices.contains(column) else { return }
            if row == 0 { headers[column] = text; return }
            while rows.count < row { rows.append(Array(repeating: AttributedString(), count: headers.count)) }
            rows[row - 1][column] = text
        }
    }

    let blocks: [Block]

    init(_ source: String) {
        guard let markdown = try? AttributedString(markdown: source) else {
            blocks = [.paragraph(AttributedString(source))]
            return
        }
        var result: [Block] = []
        var table: Table?

        for (intent, range) in markdown.runs[\.presentationIntent] {
            var content = AttributedString(markdown[range])
            content.presentationIntent = nil
            let parts = intent?.components ?? []
            if let outer = parts.last, case .table(let columns) = outer.kind,
               case let .tableCell(column)? = parts.first?.kind {
                if table?.id != outer.identity {
                    if let table { result.append(.table(table)) }
                    table = Table(id: outer.identity, headers: Array(repeating: AttributedString(), count: columns.count))
                }
                let row = parts.compactMap { part -> Int? in
                    if case .tableRow(let index) = part.kind { return index }
                    return nil
                }.first ?? 0
                table?.set(content, column: column, row: row)
                continue
            }
            if let current = table { result.append(.table(current)); table = nil }
            switch parts.first?.kind {
            case .header(let level): result.append(.heading(level, content))
            case .codeBlock: result.append(.code(content))
            case .thematicBreak: result.append(.divider)
            default:
                if let itemIndex = parts.firstIndex(where: { if case .listItem = $0.kind { return true }; return false }),
                   case .listItem(let ordinal) = parts[itemIndex].kind {
                    var depth = 0
                    var marker = "•"
                    for part in parts.dropFirst(itemIndex + 1) {
                        switch part.kind {
                        case .orderedList:
                            if depth == 0 { marker = "\(ordinal)." }
                            depth += 1
                        case .unorderedList: depth += 1
                        default: break
                        }
                    }
                    result.append(.listItem(marker, depth, content))
                } else if parts.contains(where: { $0.kind == .blockQuote }) {
                    result.append(.quote(content))
                } else { result.append(.paragraph(content)) }
            }
        }
        if let table { result.append(.table(table)) }
        blocks = result
    }
}

struct AssistantReplyView: View {
    let reply: AssistantReply

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(reply.blocks.enumerated()), id: \.offset) { index, block in
                content(block)
                    .padding(.top, spacing(before: block, at: index))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(.system(size: 13)).lineSpacing(2).textSelection(.enabled)
        .environment(\.openURL, OpenURLAction { url in
            ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") ? .systemAction : .discarded
        })
    }

    private func spacing(before block: AssistantReply.Block, at index: Int) -> CGFloat {
        guard index > 0 else { return 0 }
        switch block {
        case .heading: return 15
        case .listItem: return 6
        default: return 9
        }
    }

    @ViewBuilder private func content(_ block: AssistantReply.Block) -> some View {
        switch block {
        case let .heading(level, text):
            Text(text).font(.system(size: level == 1 ? 18 : level == 2 ? 15 : 13, weight: .semibold))
                .tracking(level == 1 ? -0.4 : 0).accessibilityAddTraits(.isHeader)
        case .paragraph(let text): Text(text)
        case let .listItem(marker, depth, text):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(marker).fontWeight(.semibold).foregroundStyle(.secondary).fixedSize()
                Text(text)
            }.padding(.leading, CGFloat(min(3, max(0, depth - 1))) * 9)
        case .quote(let text):
            Text(text).foregroundStyle(.secondary).padding(.leading, 10)
                .overlay(alignment: .leading) { RoundedRectangle(cornerRadius: 1).fill(coral.opacity(0.55)).frame(width: 2) }
        case .code(let text):
            Text(text).font(.system(size: 12, design: .monospaced)).padding(9)
                .frame(maxWidth: .infinity, alignment: .leading).background(soft, in: RoundedRectangle(cornerRadius: 8))
        case .divider: Divider()
        case .table(let table):
            VStack(alignment: .leading, spacing: 0) {
                if table.rows.isEmpty {
                    ForEach(table.headers.indices, id: \.self) { index in Text(table.headers[index]).fontWeight(.semibold) }
                }
                ForEach(table.rows.indices, id: \.self) { index in
                    let row = table.rows[index]
                    if index > 0 { Divider() }
                    VStack(alignment: .leading, spacing: 5) {
                        if let value = row.first, !value.characters.isEmpty {
                            Text(value).font(.system(size: 13, weight: .semibold))
                                .accessibilityLabel(String(table.headers[0].characters) + ", " + String(value.characters))
                        }
                        ForEach(row.indices.dropFirst(), id: \.self) { column in
                            if !row[column].characters.isEmpty {
                                VStack(alignment: .leading, spacing: 1) {
                                    if !table.headers[column].characters.isEmpty {
                                        Text(table.headers[column]).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                                    }
                                    Text(row[column])
                                }
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 11).padding(.vertical, 10)
                }
            }.background(soft.opacity(0.7), in: RoundedRectangle(cornerRadius: 10))
        }
    }
}
