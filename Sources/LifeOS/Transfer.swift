import SwiftUI
import AppKit
import PDFKit
import CryptoKit

enum Transfer {
    static func rows(_ text: String, separator: Character = ",") -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], value = ""
        let chars = Array(text.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n"))
        var quoted = false, index = 0
        while index < chars.count {
            let c = chars[index]; index += 1
            if c == "\"" {
                if quoted && index < chars.count && chars[index] == "\"" { value.append(c); index += 1 }
                else { quoted.toggle() }
            } else if c == separator && !quoted { row.append(value); value = "" }
            else if c == "\n" && !quoted { row.append(value); rows.append(row); row = []; value = "" }
            else { value.append(c) }
        }
        if !row.isEmpty || !value.isEmpty { row.append(value); rows.append(row) }
        return rows
    }
    static let columns = ["Title", "Kind", "Notes", "Date", "End", "Folder", "Tags", "Completed", "All day", "Time zone", "Repeat"]
    static func csv(_ records:[Item]) -> String {
        func cell(_ value:String) -> String { "\"" + value.replacingOccurrences(of:"\"",with:"\"\"") + "\"" }
        let rows = [columns] + records.map {
            [$0.title,$0.kind.rawValue,$0.body,$0.date?.ISO8601Format() ?? "",$0.end?.ISO8601Format() ?? "",$0.folder,$0.tags.joined(separator:", "),$0.completed ? "true" : "false", $0.allDay ? "true" : "false", $0.timeZone ?? "", $0.repeatRule.rawValue]
        }
        return rows.map { $0.map(cell).joined(separator:",") }.joined(separator:"\r\n")
    }
    static func load(_ url:URL) throws -> [[String]] {
        switch url.pathExtension.lowercased() {
        case "xlsx": return try WorkbookReader.table(url)
        case "csv","tsv":
            return rows(try String(contentsOf:url,encoding:.utf8).trimmingCharacters(in:CharacterSet(charactersIn:"\u{feff}")),separator:url.pathExtension.lowercased() == "tsv" ? "\t" : ",")
        case "md","txt","pdf":
            let body: String
            if url.pathExtension.lowercased() == "pdf" {
                guard let content = PDFDocument(url:url)?.string, !content.isEmpty else { throw PlannerError.message("This PDF has no extractable text.") }; body = content
            } else { body = try String(contentsOf:url,encoding:.utf8) }
            return [["Title","Kind","Notes"],[url.deletingPathExtension().lastPathComponent,"note",body]]
        default: throw PlannerError.message("Choose a CSV, TSV, XLSX, Markdown, text, or PDF file.")
        }
    }
    static func records(rows:[[String]], mapping:[String:Int], source:String) -> [Item] {
        rows.dropFirst().enumerated().compactMap { idx,row in
            func field(_ name:String) -> String { guard let col = mapping[name], row.indices.contains(col) else { return "" }; return row[col] }
            let title = field("Title").trimmingCharacters(in:.whitespacesAndNewlines); guard !title.isEmpty else { return nil }
            let bytes = Array(SHA256.hash(data:Data("\(source)|\(idx)|\(title)".utf8)).prefix(16))
            let id = bytes.withUnsafeBytes { UUID(uuid:$0.loadUnaligned(as:uuid_t.self)) }
            func date(_ text:String) -> Date? {
                if let instant = ISO8601DateFormatter().date(from:text) { return instant }
                let format = ISO8601DateFormatter()
                format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                return format.date(from: text) ?? FoodDate.parse(text)
            }
            let kind = ItemKind(rawValue:field("Kind").lowercased()) ?? .task
            let startText = field("Date")
            let start = date(startText)
            if (kind == .event || !startText.isEmpty) && start == nil { return nil }
            let allDay = field("All day").isEmpty ? (startText.count == 10 && start != nil) : field("All day").lowercased() == "true"
            let endText = field("End")
            var end = date(endText)
            if !endText.isEmpty && end == nil { return nil }
            if kind == .event, let start {
                if end == nil { end = allDay ? Calendar.current.date(byAdding: .day, value: 1, to: start) : start.addingTimeInterval(3600) }
                guard let end, end > start else { return nil }
            }
            let zone = field("Time zone")
            let recurrence = RepeatRule(rawValue: field("Repeat").lowercased()) ?? (kind == .habit ? .daily : .none)
            return Item(id: id, kind: kind, title: title, body: field("Notes"), date: start, end: end,
                        allDay: allDay, timeZone: zone.isEmpty ? nil : zone, completed: field("Completed").lowercased() == "true",
                        repeatRule: recurrence, folder: field("Folder"), tags: field("Tags").split(separator:",").map { $0.trimmingCharacters(in:.whitespaces) })
        }
    }
}
private enum WorkbookReader {
    static func table(_ file:URL) throws -> [[String]] {
        func member(_ name:String) throws -> XMLDocument {
            let task = Process(), output = Pipe()
            task.executableURL = URL(fileURLWithPath:"/usr/bin/unzip"); task.arguments = ["-p",file.path,name]
            task.standardOutput = output; task.standardError = FileHandle.nullDevice
            try task.run(); let data = output.fileHandleForReading.readDataToEndOfFile(); task.waitUntilExit()
            guard task.terminationStatus == 0 else { throw PlannerError.message("Excel workbook part \(name) is unavailable.") }
            return try XMLDocument(data:data,options:[.nodeLoadExternalEntitiesNever])
        }
        let shared = (try? member("xl/sharedStrings.xml").nodes(forXPath:"//*[local-name()='si']").map { $0.stringValue ?? "" }) ?? []
        let doc = try member("xl/worksheets/sheet1.xml")
        return try doc.nodes(forXPath:"//*[local-name()='row']").map { xmlRow in
            var row:[String] = []
            for case let cell as XMLElement in xmlRow.children ?? [] where cell.localName == "c" {
                let ref = cell.attribute(forName:"r")?.stringValue ?? ""
                let col = ref.uppercased().utf8.prefix { (65...90).contains($0) }.reduce(0) { $0*26 + Int($1)-64 } - 1
                guard (0..<16384).contains(col) else { continue }
                let raw = try cell.nodes(forXPath:"./*[local-name()='v' or local-name()='is']").first?.stringValue ?? ""
                if row.count <= col { row += Array(repeating:"",count:col+1-row.count) }
                row[col] = cell.attribute(forName:"t")?.stringValue == "s" ? Int(raw).flatMap { shared.indices.contains($0) ? shared[$0] : nil } ?? "" : raw
            }
            return row
        }
    }
}
struct ImportView: View {
    @EnvironmentObject var planner: Planner
    @Environment(\.dismiss) var dismiss
    @State private var rows:[[String]] = []
    @State private var mapping:[String:Int] = [:]
    @State private var file:URL?
    @State private var issue = ""
    let fields = Transfer.columns
    var body: some View {
        let preview = file.map { Transfer.records(rows: rows, mapping: mapping, source: $0.lastPathComponent) } ?? []
        PlannerEditorSheet(title: "Import items", icon: "square.and.arrow.down") {
            Button {
                let panel = NSOpenPanel()
                guard panel.runModal() == .OK, let url = panel.url else { return }
                rows = []; file = nil; mapping = [:]
                do { rows = try Transfer.load(url); file = url; issue = ""
                    for field in fields { mapping[field] = rows.first?.firstIndex { $0.caseInsensitiveCompare(field) == .orderedSame } }
                    if mapping["Title"] == nil { mapping["Title"] = 0 }
                } catch { issue = error.localizedDescription }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: file == nil ? "folder" : "doc.text").font(.title2).foregroundStyle(coral)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(file?.lastPathComponent ?? "Choose a file…").font(.headline).lineLimit(2)
                        Text("CSV, TSV, XLSX, Markdown, text, or PDF").font(.caption).foregroundStyle(muted)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(muted)
                }.padding(14).background(soft, in: RoundedRectangle(cornerRadius: 10)).contentShape(Rectangle())
            }.buttonStyle(.plain).help(file == nil ? "Choose a file to preview" : "Choose another file")
            if let headers = rows.first, file != nil {
                VStack(alignment:.leading,spacing:8) {
                    ForEach(fields,id:\.self) { field in
                        Picker(field,selection:Binding(get:{ mapping[field] ?? -1 },set:{ mapping[field] = $0 })) {
                            Text("Skip").tag(-1)
                            ForEach(headers.indices,id:\.self) { Text(headers[$0]).tag($0) }
                        }
                    }
                    Divider()
                    Text("\(preview.count) items").font(.headline)
                    let skipped = rows.dropFirst().filter { $0.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }.count - preview.count
                    if skipped > 0 { Text("\(skipped) skipped. Check titles, dates and event end times.").font(.caption).foregroundStyle(.secondary) }
                    ForEach(preview.prefix(5)) { Label($0.title,systemImage:$0.kind.symbol) }
                }
            }
            if !issue.isEmpty { Text(issue).foregroundStyle(.red) }
        } actions: {
            Spacer()
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            if file != nil {
                Button("Import to LifeOS") {
                    do {
                        guard let workspace = planner.workspace else { throw PlannerError.message("Choose a workspace.") }
                        let existing = Set(try workspace.read().map(\.id))
                        for record in preview where !existing.contains(record.id) { try workspace.write(record) }
                        planner.reloadDisk(); dismiss()
                    } catch { issue = error.localizedDescription }
                }.buttonStyle(PlannerActionStyle(primary: true)).keyboardShortcut(.defaultAction).disabled(preview.isEmpty)

            }
        }.plannerSheetSize(width: 480, height: file == nil ? (issue.isEmpty ? 256 : 300) : 490)
    }
}
extension Planner {
    func exportCSV() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = "LifeOS.csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try Transfer.csv(active).write(to:url,atomically:true,encoding:.utf8) } catch { message = error.localizedDescription }
    }
    func exportNote(_ item:Item) {
        let panel = NSSavePanel(); panel.nameFieldStringValue = item.title.replacingOccurrences(of:"/",with:"-") + ".md"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try ("# " + item.title + "\n\n" + item.body).write(to:url,atomically:true,encoding:.utf8) } catch { message = error.localizedDescription }
    }
}
