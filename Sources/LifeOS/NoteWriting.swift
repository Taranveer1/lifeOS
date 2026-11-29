import AppKit
import FoundationModels
import SwiftUI

struct NoteWritingRequest: Identifiable {
    let id = UUID()
    let blockID: UUID?
    let source: String
    var isSummary: Bool { blockID == nil }
    var title: String { isSummary ? "Summarize note" : "Rewrite line" }

    // Preserve note syntax outside the generated prose, including inline links and code.
    private var prefix: String {
        ["- [ ] ", "- [x] ", "## ", "# ", "- ", "> ", "    "].first { source.hasPrefix($0) } ?? ""
    }
    private var fragments: [String] {
        let pattern = #"\[\[[^\]]+\]\]|!?\[[^\]]*\]\([^)]*\)|https?://[^\s]+|`[^`]*`|\*\*|__|[*_]"#
        let prose = String(source.dropFirst(prefix.count))
        return prose.ranges(of: try! Regex(pattern)).map { String(prose[$0]) }
    }
    var prompt: String {
        if isSummary { return "Summarize the following note concisely. Return only the summary.\n\n" + source }
        var prose = String(source.dropFirst(prefix.count))
        for (i, fragment) in fragments.enumerated() {
            if let range = prose.range(of: fragment) { prose.replaceSubrange(range, with: "⟦\(i)⟧") }
        }
        return "Rewrite this single line clearly, keeping its meaning. Keep every numbered ⟦…⟧ marker exactly once and in order. Return only the revised line.\n\n" + prose
    }

    func interpret(_ answer: String) throws -> String {
        var result = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty else { throw PlannerError.message("No suggestion was returned. Try again.") }
        if isSummary { return result }
        guard result.components(separatedBy: .newlines).count == 1 else { throw PlannerError.message("The suggestion contained multiple lines. Try again.") }
        let parts = fragments
        let markers = result.ranges(of: try! Regex("⟦[0-9]+⟧")).map { String(result[$0]) }
        guard markers == parts.indices.map({ "⟦\($0)⟧" }) else { throw PlannerError.message("The suggestion changed protected formatting. Try again.") }
        for (i, fragment) in parts.enumerated() { result = result.replacingOccurrences(of: "⟦\(i)⟧", with: fragment) }
        return prefix + result
    }
}

struct NoteWritingView: View {
    @Environment(\.dismiss) private var dismiss
    let request: NoteWritingRequest
    let apply: (String) -> Bool
    @Environment(\.writingBackend) private var backend
    @State private var provider: Provider = .apple
    @State private var suggestion = ""
    @State private var error = ""
    @State private var working = false

    var body: some View {
        PlannerEditorSheet(title: request.title, icon: "sparkles") {
            Picker("Process with", selection: $provider) {
                ForEach(Provider.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.disabled(working)
            Text(provider == .apple ? "Processed on this Mac." : "Generate sends this text to " + provider.rawValue + " using your configured key.")
                .font(.caption).foregroundStyle(muted)
            VStack(alignment: .leading, spacing: 7) {
                Text("Original").font(.caption.weight(.semibold)).foregroundStyle(muted)
                Text(request.source).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }.padding(12).background(soft, in: RoundedRectangle(cornerRadius: 9))
            if provider == .apple, let localIssue = backend.localIssue { Text(localIssue).foregroundStyle(muted) }
            if !suggestion.isEmpty {
                Divider()
                Label(request.isSummary ? "Summary" : "Suggested rewrite", systemImage: "sparkles").font(.headline).foregroundStyle(coral)
                Text(suggestion).textSelection(.enabled)
            }
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
        } actions: {
            Button("Discard") { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("writing-discard")
            Spacer()
            if suggestion.isEmpty {
                Button(working ? "Working…" : "Generate") { Task { await generate() } }
                    .buttonStyle(PlannerActionStyle(primary: true)).accessibilityIdentifier("writing-generate")
                    .disabled(working || (provider == .apple && backend.localIssue != nil)).keyboardShortcut(.defaultAction)
            } else {
                if request.isSummary { Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(suggestion, forType: .string) } }
                Button(request.isSummary ? "Insert summary" : "Accept rewrite") {
                    if apply(suggestion) { dismiss() } else { error = "The original text changed. Discard this suggestion and try again." }
                }.buttonStyle(PlannerActionStyle(primary: true)).keyboardShortcut(.defaultAction).accessibilityIdentifier("writing-apply")
            }
        }.plannerSheetSize(width: 445, height: 395)
            .onChange(of: provider) { suggestion = ""; error = "" }
    }
    private func generate() async {
        guard !working else { return }
        working = true; error = ""
        defer { working = false }
        do { suggestion = try request.interpret(await backend.respond(request.prompt, provider)) }
        catch { self.error = error.localizedDescription }
    }
}

struct WritingBackend {
    var availabilityIssue: () -> String?
    var localIssue: String? { availabilityIssue() }
    var respond: (String, Provider) async throws -> String
}

extension EnvironmentValues {
    @Entry var writingBackend = WritingBackend(availabilityIssue: { AssistantEngine.localIssue }, respond: AssistantEngine.answer)
}
