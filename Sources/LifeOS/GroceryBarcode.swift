import Foundation
import Vision

struct GroceryBarcode: Equatable {
    let code: String
    var packageDate: String?
    var dateLabel = "Use by"

    static func parse(_ raw: String) throws -> Self {
        var input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let invalid = PlannerError.message("Scan a UPC, EAN or GS1 product code, or add the item by name.")
        for prefix in ["]C1", "]d2", "]Q3", "]E0"] where input.hasPrefix(prefix) {
            input.removeFirst(prefix.count)
        }
        var fields: [String: String] = [:]
        if let url = URLComponents(string: input), ["https","http"].contains(url.scheme) {
            let parts = url.path.split(separator: "/").map(String.init)
            guard let i = parts.firstIndex(of: "01"), i+1 < parts.count else { throw invalid }
            for n in stride(from: i, to: parts.count - 1, by: 2) { fields[parts[n]] = parts[n+1] }
            for query in url.queryItems ?? [] where ["15","17"].contains(query.name) { fields[query.name] = query.value }
        } else if input.hasPrefix("(01)") {
            let tokens = input.split(separator: "(")
            for token in tokens {
                let pair = token.split(separator: ")", maxSplits: 1)
                guard pair.count == 2 else { throw invalid }
                fields[String(pair[0])] = String(pair[1])
            }
        } else if input.count >= 16 && input.hasPrefix("01") {
            var rest = input[...]
            while rest.count >= 2 {
                let ai = String(rest.prefix(2))
                rest = rest.dropFirst(2)
                if let length = ["01":14,"17":6,"15":6,"11":6,"13":6,"16":6][ai] {
                    guard rest.count >= length else { throw invalid }
                    fields[ai] = String(rest.prefix(length))
                    rest = rest.dropFirst(length)
                } else if let end = rest.firstIndex(of: "\u{1D}") {
                    rest = rest[rest.index(after: end)...]
                } else { break }
                if rest.first == "\u{1D}" { rest = rest.dropFirst() }
            }
        }
        let code = fields["01"] ?? input
        let digits = code.utf8.compactMap { (48...57).contains($0) ? Int($0-48) : nil }
        guard digits.count == code.utf8.count, [8,12,13,14].contains(digits.count),
              fields["01"] == nil || digits.count == 14, !digits.allSatisfy({ $0 == 0 }) else { throw invalid }
        let sum = digits.dropLast().reversed().enumerated().reduce(0) { $0 + $1.element * ($1.offset.isMultiple(of: 2) ? 3 : 1) }
        guard digits.last == (10 - sum % 10) % 10 else { throw invalid }
        var result = Self(code: code)
        if let value = fields["17"] ?? fields["15"] {
            let key = "20" + value.prefix(2) + "-" + value.dropFirst(2).prefix(2) + "-" + value.suffix(2)
            if value.count == 6, FoodDate.parse(key) != nil {
                result.packageDate = key
                result.dateLabel = fields["17"] != nil ? "Use by" : "Best before"
            }
        }
        return result
    }

    var lookupCode: String {
        var n = code[...]
        while n.first == "0" && n.count > 13 { n = n.dropFirst() }
        return String(n)
    }

    static func detect(in handler: VNImageRequestHandler) throws -> Self {
        let request = VNDetectBarcodesRequest()
        try handler.perform([request])
        for observation in request.results ?? [] {
            if let raw = observation.payloadStringValue, let barcode = try? parse(raw) { return barcode }
        }
        throw PlannerError.message("No grocery barcode found. Try a sharper image of the whole barcode.")
    }
}

extension PantryBatch {
    mutating func applyEnteredBarcode(_ input: String) throws {
        let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw != barcode else { return }
        if raw.isEmpty {
            barcode = ""
            packageSize = nil
            labelNutrition = nil
            nutrientsPerHundred = nil
            return
        }
        let scanned = try GroceryBarcode.parse(raw)
        guard barcode.isEmpty || scanned.code == barcode else {
            throw PlannerError.message("Look up the new barcode to replace this product, or clear it to save by name.")
        }
        barcode = scanned.code
        if packageDate == nil, let printedDate = scanned.packageDate {
            packageDate = printedDate
            dateLabel = scanned.dateLabel
        }
    }
}

struct GroceryProduct {
    var name: String
    var size: String?
    var nutrition: String?
    var nutrientsPerHundred: [String: Double]

    static func load(_ code: String, session: URLSession = .shared) async throws -> Self {
        var url = URLComponents(string:"https://world.openfoodfacts.org/api/v2/product/")!
        url.path += code + ".json"
        url.queryItems = [URLQueryItem(name:"fields", value:"product_name,product_name_en,quantity,nutriments")]
        var request = URLRequest(url: url.url!)
        request.setValue("LifeOS/0.5.1 (personal macOS pantry)", forHTTPHeaderField:"User-Agent")
        request.timeoutInterval = 12
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode
        let missing = PlannerError.message("Product not listed. Enter its name to save it for future scans.")
        if status == 404 { throw missing }
        guard status == 200 else { throw PlannerError.message("Product lookup is unavailable. Enter the package details manually.") }
        guard let root = try JSONSerialization.jsonObject(with:data) as? [String:Any],
              root["status"] as? Int == 1, let product = root["product"] as? [String:Any] else { throw missing }
        let names = [product["product_name_en"], product["product_name"]].compactMap { ($0 as? String)?.trimmingCharacters(in:.whitespacesAndNewlines) }
        guard let name = names.first(where:{ !$0.isEmpty }) else { throw missing }
        let nutrients = product["nutriments"] as? [String: Any] ?? [:]
        let values = [("energy-kcal_100g"," kcal"), ("proteins_100g"," g protein"), ("carbohydrates_100g"," g carbs"), ("fat_100g"," g fat")].compactMap { key, unit -> String? in
            guard let n = nutrients[key] as? NSNumber else { return nil }
            return n.doubleValue.formatted(.number.precision(.fractionLength(0...1))) + unit
        }
        return Self(name:name, size:product["quantity"] as? String,
                    nutrition:values.isEmpty ? nil : values.joined(separator:" · ") + " per 100 g/ml",
                    nutrientsPerHundred:Nutrient.perHundred(from:nutrients))
    }
}
