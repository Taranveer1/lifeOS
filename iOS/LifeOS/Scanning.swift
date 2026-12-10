import SwiftUI
import Vision
import VisionKit
import PhotosUI
import AVFoundation
import CoreML

struct ScanResult {
    var barcode: String?
    var calories: Double?
    var servingGrams: Double?
    var servingMilliliters: Double?
    var text: [String] = []
    var suggestions: [String] = []
}

struct PackagedMatch: Decodable, Identifiable {
    let code: String
    let product_name: String?
    let brands: [String]?
    var id: String { code }
    var name: String { product_name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
    var brand: String? { brands?.first?.replacingOccurrences(of: #"^[a-z]{2}:"#, with: "", options: .regularExpression) }
}

enum Scanner {
    static func inspect(_ image: UIImage) async throws -> ScanResult {
        try await Task.detached(priority: .userInitiated) {
            let longest = max(image.size.width, image.size.height)
            guard longest > 0 else { throw ScanError.unreadable }
            let scale = min(1, 1600 / longest)
            let size = CGSize(width: max(2, (image.size.width * scale / 2).rounded() * 2),
                              height: max(2, (image.size.height * scale / 2).rounded() * 2))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            format.preferredRange = .standard
            let upright = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
            guard let pixels = upright.cgImage else { throw ScanError.unreadable }
            func perform(_ request: VNRequest) throws {
                #if targetEnvironment(simulator)
                if let device = try? request.supportedComputeStageDevices[.main]?.first(where: {
                    if case .cpu = $0 { return true }
                    return false
                }) {
                    request.setComputeDevice(device, for: .main)
                }
                #endif
                try VNImageRequestHandler(cgImage: pixels).perform([request])
            }
            let codes = VNDetectBarcodesRequest()
            let ocr = VNRecognizeTextRequest()
            ocr.recognitionLevel = .accurate
            codes.symbologies = packageSymbologies + [.qr]
            try? perform(codes)
            do {
                try perform(ocr)
            } catch {
                ocr.recognitionLevel = .fast
                try? perform(ocr)
            }
            var result = ScanResult()
            result.barcode = codes.results?.lazy.compactMap { productCode($0.payloadStringValue, symbology: $0.symbology) }.first
            result.text = (ocr.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            if result.barcode == nil {
                // Most packages print the GTIN directly below the bars.
                result.barcode = result.text.map { $0.filter { !$0.isWhitespace } }.first(where: isProductCode)
            }
            let text = result.text.joined(separator: " ")
            for pattern in [#"(?i)\bcalories\s*[:\-]?\s*(\d{1,4}(?:[.,]\d+)?)\b"#, #"(?i)\b(\d{1,4}(?:[.,]\d+)?)\s*kcal\b"#] {
                let regex = try NSRegularExpression(pattern: pattern)
                if let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                   let range = Range(match.range(at: 1), in: text) {
                    result.calories = Double(text[range].replacingOccurrences(of: ",", with: "."))
                    break
                }
            }
            if result.calories != nil {
                result.servingGrams = labelServingWeight(result.text)
                let volumes = result.text.filter { $0.lowercased().hasPrefix("serving size") }.compactMap(labelVolume)
                if volumes.count == 1 { result.servingMilliliters = volumes.first }
            }
            if result.barcode != nil || result.calories != nil { return result }
            let classify = VNClassifyImageRequest()
            do {
                try perform(classify)
            } catch {
                classify.revision = VNClassifyImageRequestRevision1
                try? perform(classify)
            }
            let generic = Set(["food", "dish", "meal", "fruit", "vegetable", "produce", "plate", "table", "plant", "indoor", "cuisine", "ingredient", "natural", "closeup", "still_life"])
            var seen = Set<String>()
            for label in classify.results ?? [] where label.confidence >= 0.10 {
                for name in label.identifier.components(separatedBy: ",") {
                    let term = name.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "_", with: " ")
                    if !generic.contains(term), term.count > 2, seen.insert(term).inserted,
                       Catalog.foods.contains(where: { $0.name.localizedCaseInsensitiveContains(term) }) {
                        result.suggestions.append(term)
                    }
                }
                if result.suggestions.count >= 5 { break }
            }
            if result.suggestions.isEmpty {
                result.suggestions = supplementalLabels(in: pixels).filter { term in
                    Catalog.foods.contains { $0.name.localizedCaseInsensitiveContains(term) }
                }
            }
            return result
        }.value
    }

    static func labelServingWeight(_ lines: [String]) -> Double? {
        let text = lines.joined(separator: " ").lowercased()
        guard text.range(of: #"per\s*100|calories per container|as prepared"#, options: .regularExpression) == nil else { return nil }
        let pattern = #"(?i)^\s*serving size\s*:?\s*(?:[^()]{0,40}\(\s*)?(\d+(?:[.,]\d+)?)\s*g\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let values = lines.compactMap { line -> Double? in
            guard let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                  let range = Range(match.range(at: 1), in: line) else { return nil }
            return Double(line[range].replacingOccurrences(of: ",", with: "."))
        }
        guard values.count == 1, let g = values.first, (0.001...100000).contains(g) else { return nil }
        return g
    }

    private static let supplementalModel: MLModel? = {
        guard let url = Bundle.main.url(forResource: "MobileNetV2Int8LUT", withExtension: "mlmodelc") else { return nil }
        let config = MLModelConfiguration()
        config.computeUnits = .cpuOnly
        return try? MLModel(contentsOf: url, configuration: config)
    }()

    private static func supplementalLabels(in image: CGImage) -> [String] {
        guard let model = supplementalModel,
              let constraint = model.modelDescription.inputDescriptionsByName["image"]?.imageConstraint,
              let pixels = try? MLFeatureValue(cgImage: image, constraint: constraint, options: [.cropAndScale: VNImageCropAndScaleOption.centerCrop.rawValue]),
              let input = try? MLDictionaryFeatureProvider(dictionary: ["image": pixels]),
              let output = try? model.prediction(from: input),
              let probabilities = output.featureValue(for: "classLabelProbs")?.dictionaryValue else { return [] }
        return probabilities.filter { $0.value.doubleValue >= 0.22 }.sorted { $0.value.doubleValue > $1.value.doubleValue }
            .compactMap { $0.key as? String }.flatMap { $0.components(separatedBy: ", ") }
    }

    static let packageSymbologies: [VNBarcodeSymbology] = [.ean8, .ean13, .upce, .itf14, .code128]

    static func productCode(_ payload: String?, symbology: VNBarcodeSymbology) -> String? {
        guard let payload else { return nil }
        guard symbology == .upce else { return isProductCode(payload) ? payload : nil }
        // UPC-E compresses runs of zeros. Validate the check digit on the expanded UPC-A.
        let digits = Array(payload)
        guard digits.count == 8, digits.allSatisfy({ $0.isASCII && $0.isNumber }),
              digits[0] == "0" || digits[0] == "1" else { return nil }
        let expanded: String
        switch digits[6] {
        case "0", "1", "2":
            expanded = String(digits[0...2]) + String(digits[6]) + "0000" + String(digits[3...5])
        case "3":
            expanded = String(digits[0...3]) + "00000" + String(digits[4...5])
        case "4":
            expanded = String(digits[0...4]) + "00000" + String(digits[5])
        default:
            expanded = String(digits[0...5]) + "0000" + String(digits[6])
        }
        let code = expanded + String(digits[7])
        return isProductCode(code) ? code : nil
    }

    static func isProductCode(_ code: String) -> Bool {
        let digits = code.utf8
        guard [8, 12, 13, 14].contains(digits.count), digits.allSatisfy({ (48...57).contains($0) }),
              digits.contains(where: { $0 != 48 }) else { return false }
        let sum = digits.reversed().enumerated().reduce(0) { result, item in
            result + Int(item.element - 48) * (item.offset.isMultiple(of: 2) ? 1 : 3)
        }
        return sum.isMultiple(of: 10)
    }

    static let productNutritionVersion = 1

    static func productMatches(_ query: String) async throws -> [PackagedMatch] {
        struct Results: Decodable { let hits: [PackagedMatch] }
        let terms = query.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
        guard !terms.isEmpty else { return [] }
        var url = URLComponents(string: "https://search.openfoodfacts.org/search")!
        url.queryItems = [.init(name: "q", value: terms), .init(name: "langs", value: "en"),
                          .init(name: "page_size", value: "20"), .init(name: "fields", value: "code,product_name,brands")]
        let data = try await foodData(at: url.url!)
        return try JSONDecoder().decode(Results.self, from: data).hits.filter { !$0.name.isEmpty && isProductCode($0.code) }
    }

    private static func foodData(at url: URL) async throws -> Data {
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        if environment["SAVOR_UI_TEST"] != nil,
           let fixture = environment["SAVOR_FOOD_RESPONSES"],
           let responses = try? JSONDecoder().decode([String: String].self, from: Data(fixture.utf8)) {
            let key = url.deletingPathExtension().lastPathComponent
            guard let payload = responses[key] else { throw ScanError.missing }
            return Data(payload.utf8)
        }
        #endif
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.setValue("LifeOS/1.0 (iOS food journal)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if (response as? HTTPURLResponse)?.statusCode == 404 { throw ScanError.missing }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw ScanError.network }
        return data
    }

    static func product(_ code: String) async throws -> Food {
        guard code.allSatisfy(\.isNumber), [8, 12, 13, 14].contains(code.count) else { throw ScanError.missing }
        var url = URLComponents(string: "https://world.openfoodfacts.org/api/v2/product/\(code).json")!
        url.queryItems = [.init(name: "fields", value: "product_name_en,product_name,brands,nutriments,nutrition_data_per,quantity,serving_size,serving_quantity,serving_quantity_unit,product_quantity_unit,categories_tags")]
        let bytes = try await foodData(at: url.url!)
        guard let root = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              let product = root["product"] as? [String: Any],
              let n = product["nutriments"] as? [String: Any],
              let name = ["product_name_en", "product_name"].compactMap({ product[$0] as? String }).first(where: { !$0.isEmpty }) else { throw ScanError.missing }
        return try decodeProduct(code: code, name: name, product: product, nutrients: n)
    }

    static func decodeProduct(code: String, name: String, product: [String: Any], nutrients: [String: Any]) throws -> Food {
        func value(_ key: String) -> Double? {
            let n = (nutrients[key] as? NSNumber)?.doubleValue ?? (nutrients[key] as? String).flatMap(Double.init)
            return n.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        }
        func calories(_ suffix: String) -> Double? {
            value("energy-kcal_" + suffix) ?? (value("energy-kj_" + suffix) ?? value("energy_" + suffix)).map { $0 / 4.184 }
        }
        func carbValue(_ suffix: String) -> Double? {
            value("carbohydrates-total_" + suffix) ?? value("carbohydrates_" + suffix)
        }
        func micros(_ suffix: String) -> [Nutrient: Double] {
            var amounts: [Nutrient: Double] = [:]
            for nutrient in Nutrient.allCases {
                let raw = value(nutrient.rawValue + "_" + suffix)
                let sodiumFromSalt = nutrient == .sodium ? value("salt_" + suffix).map { $0 / 2.5 } : nil
                if let grams = raw ?? sodiumFromSalt {
                    let amount = nutrient.fromGrams(grams)
                    if amount.isFinite { amounts[nutrient] = amount }
                }
            }
            return amounts
        }

        let size = (product["serving_size"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let servingUnit = (product["serving_quantity_unit"] as? String)?.lowercased()
        let servingQuantity = (product["serving_quantity"] as? NSNumber)?.doubleValue
            ?? (product["serving_quantity"] as? String).flatMap(Double.init)
        let normalizedSize = servingQuantity.flatMap { (0.001...100000).contains($0) ? $0 : nil }
        let grams = size.flatMap { labelServingWeight(["Serving size " + $0]) } ?? (servingUnit == "g" ? normalizedSize : nil)
        let ml = size.flatMap(labelVolume) ?? (servingUnit == "ml" ? normalizedSize : nil)
        let productUnit = (product["product_quantity_unit"] as? String)?.lowercased()
        let quantity = product["quantity"] as? String ?? ""
        let beverage = (product["categories_tags"] as? [String] ?? []).contains("en:beverages")
        // The API's 100g suffix is also used for products labeled per 100 mL.
        let volumeBasis = servingUnit == "ml" || (servingUnit != "g" && (productUnit == "ml" || (ml != nil && grams == nil) || labelVolume(quantity) != nil))
        let massBasis = !volumeBasis && (grams != nil || productUnit == "g" || !beverage)
        let portionSize = volumeBasis ? ml : massBasis ? grams : nil
        let labelBasis = product["nutrition_data_per"] as? String
        let hasMetricBasis = labelBasis != "serving" || portionSize != nil
        let per100 = hasMetricBasis ? calories("100g").flatMap { $0 <= 1000 ? $0 : nil } : nil
        let perServing = calories("serving").flatMap { amount in
            // A zero-filled normalized serving can accompany a food with no serving data.
            amount > 0 || portionSize != nil || labelBasis == "serving" || (labelBasis == nil && size?.isEmpty == false) ? amount : nil
        } ?? portionSize.flatMap { amount in per100.map { $0 * amount / 100 } }

        let label = perServing.map { energy in
            PackageServing(calories: energy, grams: grams, description: size,
                           protein: value("proteins_serving"), carbs: carbValue("serving"), fat: value("fat_serving"),
                           milliliters: ml, micronutrients: micros("serving"))
        }
        func values(printedSize: Double?, usePer100: Bool) -> VolumeNutrition? {
            let scale = printedSize.map { 100 / $0 }
            func amount(_ metric: Double?, _ serving: Double?) -> Double? {
                if usePer100, let metric { return metric }
                return scale.flatMap { factor in serving.map { $0 * factor } }
            }
            guard let energy = amount(per100, label?.calories), (0...1000).contains(energy) else { return nil }
            let servingMicros = scale.map { factor in micros("serving").mapValues { $0 * factor } } ?? [:]
            let details = usePer100 ? micros("100g").merging(servingMicros) { direct, _ in direct } : servingMicros
            return VolumeNutrition(calories: energy, protein: amount(value("proteins_100g"), label?.protein),
                                   carbs: amount(carbValue("100g"), label?.carbs), fat: amount(value("fat_100g"), label?.fat),
                                   micronutrients: details)
        }
        let mass = values(printedSize: grams, usePer100: massBasis && hasMetricBasis)
        let volume = values(printedSize: ml, usePer100: volumeBasis && hasMetricBasis)
        guard mass != nil || volume != nil || label != nil else { throw ScanError.missing }
        return Food(id: "off-\(code)", name: name, kcal100: mass?.calories, source: "Open Food Facts",
                    protein: mass?.protein, carbs: mass?.carbs, fat: mass?.fat, packageServing: label,
                    volume100: volume, micronutrients100: mass?.micronutrients,
                    brand: (product["brands"] as? String)?.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) },
                    productNutritionVersion: productNutritionVersion)
    }

    private static func labelVolume(_ text: String) -> Double? {
        guard let match = text.firstMatch(of: /(?i)\b(\d+(?:[.,]\d+)?)\s*(ml|cl|dl|l|liters?|litres?)\b/),
              let quantity = Double(match.1.replacingOccurrences(of: ",", with: ".")) else { return nil }
        let units: [String: Double] = ["ml": 1, "cl": 10, "dl": 100]
        let ml = quantity * (units[match.2.lowercased()] ?? 1000)
        return (0.001...100000).contains(ml) ? ml : nil
    }
}

enum ScanError: LocalizedError {
    case missing, network, unreadable
    var errorDescription: String? {
        switch self {
        case .missing: "No matching product with usable energy data. Search for the food or enter its label."
        case .network: "Product lookup is unavailable. Try offline food search or enter the label."
        case .unreadable: "This image could not be read. Try another photo."
        }
    }
}

struct FoodCamera: UIViewControllerRepresentable {
    @MainActor static func accessProblem() async -> String? {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else { return "Camera unavailable. Choose a photo or search for a food." }
        guard await AVCaptureDevice.requestAccess(for: .video) else { return "Allow camera access in Settings, or choose a photo." }
        return nil
    }
    var completion: (UIImage?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(completion) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let completion: (UIImage?) -> Void
        init(_ completion: @escaping (UIImage?) -> Void) { self.completion = completion }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { completion(nil) }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            completion(info[.originalImage] as? UIImage)
        }
    }
}

struct BarcodeScannerPage: View {
    var found: (String) -> Void
    var manual: () -> Void
    var close: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var ready = false
    @State private var message: String?
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: 22).fill(.black)
                    if ready && scenePhase == .active {
                        LiveBarcodeCamera(found: found) {
                            ready = false
                            message = "The camera is unavailable. Enter the digits printed under the barcode."
                        }
                    } else if let message {
                        VStack(spacing: 14) {
                            Image(systemName: "barcode.viewfinder").font(.largeTitle)
                            Text(message).multilineTextAlignment(.center)
                            if showSettings {
                                Button("Open Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
                                    .buttonStyle(.bordered)
                            }
                        }.foregroundStyle(.white).padding(24)
                    } else {
                        ProgressView().tint(.white).accessibilityLabel("Starting camera")
                    }
                }.clipShape(RoundedRectangle(cornerRadius: 22))
                if ready {
                    Text("Point at the barcode on the package. It scans automatically.")
                        .font(.subheadline).multilineTextAlignment(.center).foregroundStyle(Ink.muted)
                }
                Button("Enter barcode", action: manual).buttonStyle(SolidButton())
            }
            .padding().background(Ink.paper)
            .navigationTitle("Scan barcode").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", action: close) } }
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            ready = false
            showSettings = false
            guard DataScannerViewController.isSupported else {
                message = "Live scanning is unavailable on this device. Enter the digits under the barcode."
                return
            }
            let allowed = await AVCaptureDevice.requestAccess(for: .video)
            guard !Task.isCancelled else { return }
            guard allowed else {
                showSettings = AVCaptureDevice.authorizationStatus(for: .video) == .denied
                message = "Allow camera access to scan a barcode, or enter its digits below."
                return
            }
            ready = DataScannerViewController.isAvailable
            message = ready ? nil : "The camera is unavailable. Enter the digits under the barcode."
        }
    }
}

private struct LiveBarcodeCamera: UIViewControllerRepresentable {
    var found: (String) -> Void
    var unavailable: () -> Void

    func makeUIViewController(context: Context) -> Controller {
        Controller(found: found, unavailable: unavailable)
    }
    func updateUIViewController(_ controller: Controller, context: Context) {}
    static func dismantleUIViewController(_ controller: Controller, coordinator: ()) { controller.stop() }

    final class Controller: UIViewController, DataScannerViewControllerDelegate {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: Scanner.packageSymbologies)],
            qualityLevel: .balanced, recognizesMultipleItems: true,
            isHighFrameRateTrackingEnabled: false, isPinchToZoomEnabled: true,
            isGuidanceEnabled: true, isHighlightingEnabled: true
        )
        let found: (String) -> Void
        let unavailable: () -> Void
        private var listening = false

        init(found: @escaping (String) -> Void, unavailable: @escaping () -> Void) {
            self.found = found
            self.unavailable = unavailable
            super.init(nibName: nil, bundle: nil)
        }
        required init?(coder: NSCoder) { fatalError("Use init(found:unavailable:)") }

        override func viewDidLoad() {
            super.viewDidLoad()
            addChild(scanner)
            scanner.view.frame = view.bounds
            scanner.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(scanner.view)
            scanner.didMove(toParent: self)
            scanner.delegate = self
        }
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            listening = true
            do { try scanner.startScanning() } catch { fail() }
        }
        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            stop()
        }
        func stop() {
            listening = false
            scanner.stopScanning()
        }
        private func fail() {
            guard listening else { return }
            stop()
            unavailable()
        }
        func dataScanner(_ dataScanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            fail()
        }
        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            read(addedItems)
        }
        func dataScanner(_ dataScanner: DataScannerViewController, didUpdate updatedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            read(updatedItems)
        }
        private func read(_ items: [RecognizedItem]) {
            guard listening else { return }
            for case .barcode(let barcode) in items {
                guard let code = Scanner.productCode(barcode.payloadStringValue, symbology: barcode.observation.symbology) else { continue }
                stop()
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                found(code)
                return
            }
        }
    }
}
