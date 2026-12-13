import SwiftUI
import Vision
import UniformTypeIdentifiers

enum PackageDateReader {
    static func candidates(in lines: [String]) -> [String] {
        let patterns = [
            (#"\b[0-9]{4}-[0-9]{2}-[0-9]{2}\b"#, ["yyyy-MM-dd"]),
            (#"\b[0-9]{1,2}[ -][A-Za-z]{3,9}[ -][0-9]{4}\b"#, ["d MMM yyyy","d MMMM yyyy"]),
            (#"\b[A-Za-z]{3,9} [0-9]{1,2},? [0-9]{4}\b"#, ["MMM d yyyy","MMMM d yyyy"])
        ]
        var dates = Set<String>()
        for line in lines {
            for (pattern, formats) in patterns {
                guard let regex = try? NSRegularExpression(pattern:pattern) else { continue }
                for match in regex.matches(in:line,range:NSRange(line.startIndex...,in:line)) {
                    guard let range = Range(match.range,in:line) else { continue }
                    let raw = String(line[range]).replacingOccurrences(of:",",with:"")
                    if formats == ["yyyy-MM-dd"] {
                        if FoodDate.parse(raw) != nil { dates.insert(raw) }
                        continue
                    }
                    let formatter = DateFormatter()
                    formatter.locale = Locale(identifier:"en_US_POSIX")
                    formatter.isLenient = false
                    for format in formats {
                        formatter.dateFormat = format
                        if let date = formatter.date(from:raw.replacingOccurrences(of:"-",with:" ")) { dates.insert(FoodDate.key(date)); break }
                    }
                }
            }
        }
        return dates.sorted()
    }
    static func read(_ url: URL) throws -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        try VNImageRequestHandler(url:url).perform([request])
        return candidates(in:(request.results ?? []).compactMap { $0.topCandidates(1).first?.string })
    }
}
