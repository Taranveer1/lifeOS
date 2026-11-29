import XCTest
import AppKit
import CoreImage
import Vision
@testable import LifeOS

final class NutritionTests: XCTestCase {
    func testBarcodeIdentityAndPackageDate() throws {
        XCTAssertNil(try GroceryBarcode.parse("3017624010701").packageDate)
        XCTAssertEqual(try GroceryBarcode.parse("036000291452").code, "036000291452")
        XCTAssertThrowsError(try GroceryBarcode.parse("3017624010709"))
        XCTAssertThrowsError(try GroceryBarcode.parse("https://example.com"))
        let expected = GroceryBarcode(code:"03017624010701", packageDate:"2027-01-31", dateLabel:"Use by")
        for payload in ["(01)03017624010701(10)B17(17)270131", "]d2010301762401070110B17\u{1D}17270131", "https://id.gs1.org/01/03017624010701?17=270131"] {
            XCTAssertEqual(try GroceryBarcode.parse(payload), expected)
        }
        let bestBefore = try GroceryBarcode.parse("010301762401070115270131")
        XCTAssertEqual(bestBefore.dateLabel, "Best before")
        XCTAssertEqual(bestBefore.lookupCode,"3017624010701")
        XCTAssertNil(try GroceryBarcode.parse("(01)03017624010701(17)270231").packageDate)
    }

    func testVisionReadsGroceryBarcodeImage() throws {
        let filter = try XCTUnwrap(CIFilter(name:"CICode128BarcodeGenerator"))
        filter.setValue(Data("3017624010701".utf8), forKey:"inputMessage")
        let picture = try XCTUnwrap(filter.outputImage).transformed(by:CGAffineTransform(scaleX:4,y:4))
        let cg = try XCTUnwrap(CIContext().createCGImage(picture,from:picture.extent))
        let product = try GroceryBarcode.detect(in:VNImageRequestHandler(cgImage:cg))
        XCTAssertEqual(product.code,"3017624010701")
    }

    @MainActor func testPrintedDateReadFromImage() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".tiff")
        defer { try? FileManager.default.removeItem(at:url) }
        let label = NSImage(size:NSSize(width:900,height:220),flipped:false) { bounds in
            NSColor.white.setFill()
            bounds.fill()
            NSString(string:"BEST BEFORE  2027-08-19").draw(at:NSPoint(x:50,y:80),withAttributes:[
                .font:NSFont.systemFont(ofSize:48,weight:.bold), .foregroundColor:NSColor.black
            ])
            return true
        }
        try XCTUnwrap(label.tiffRepresentation).write(to:url)
        XCTAssertEqual(try PackageDateReader.read(url),["2027-08-19"])
    }

    func testPrintedDatesRequireUnambiguousVisibleYearAndMonth() {
        XCTAssertEqual(PackageDateReader.candidates(in:["BEST BEFORE 18 FEB 2027","Pack date: 2027-01-11","June 4, 2027"]),["2027-01-11","2027-02-18","2027-06-04"])
        XCTAssertTrue(PackageDateReader.candidates(in:["05/06/27", "2027-02-31"]).isEmpty)
    }

    @MainActor func testPantryToMealsAndWorkoutAcrossRelaunch() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let planner = Planner(demo:true,directory:dir,examples:false)
        let today = try XCTUnwrap(FoodDate.parse("2027-01-10"))
        var oats = Item(kind:.note,title:"Rolled oats",grocery:PantryBatch(barcode:"3017624010701",ingredient:"Oats",packageDate:"2027-01-09"))
        try planner.saveNutrition(oats)
        let fresh = Item(kind:.note,title:"Rolled oats",grocery:PantryBatch(barcode:"3017624010701",ingredient:"Oats",packageDate:"2027-01-11"))
        try planner.saveNutrition(fresh)
        let banana = Item(kind:.note,title:"Banana",grocery:PantryBatch(ingredient:"Banana"))
        try planner.saveNutrition(banana)
        try planner.saveNutrition(Item(kind:.note,title:"My breakfast",body:"Assemble.",meal:SavedMeal(ingredients:["Rolled oats","BANANA"],minutes:5)))
        let run = Item(kind:.note,title:"Easy run",date:today,workout:WorkoutSession(activity:"Run",minutes:35))
        try planner.saveNutrition(run)
        var logged = try XCTUnwrap(planner.storedRecord(id:run.id))
        logged.completed = true
        try planner.saveNutrition(logged)
        let reloaded = Planner(demo:true,directory:dir,examples:false)
        XCTAssertTrue(reloaded.active.isEmpty)
        XCTAssertEqual(reloaded.nutritionRecords.count,5)
        XCTAssertTrue(try XCTUnwrap(reloaded.storedRecord(id:run.id)).completed)
        var meals = MealIdea.suggestions(reloaded.nutritionRecords,on:today)
        XCTAssertEqual(meals.first?.recipe.name,"My breakfast")
        XCTAssertEqual(meals.first?.useFirst,["Rolled oats"])
        XCTAssertEqual(meals.first(where:{$0.recipe.name == "Banana oatmeal"})?.missing,[])
        var used = try XCTUnwrap(reloaded.storedRecord(id:fresh.id))
        used.grocery?.amount = 0
        try reloaded.saveNutrition(used)
        meals = MealIdea.suggestions(reloaded.nutritionRecords,on:today)
        XCTAssertEqual(meals.first(where:{$0.recipe.name == "Banana oatmeal"})?.missing,["Oats"])
        oats.grocery?.amount = -1
        XCTAssertThrowsError(try reloaded.saveNutrition(oats))
    }
}

private final class FoodCatalogFixture: URLProtocol {
    override class func canInit(with request:URLRequest) -> Bool { true }
    override class func canonicalRequest(for request:URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let found = url.path == "/api/v2/product/3017624010701.json" && request.value(forHTTPHeaderField:"User-Agent")?.contains("LifeOS") == true
        client?.urlProtocol(self,didReceive:HTTPURLResponse(url:url,statusCode:found ? 200 : 404,httpVersion:nil,headerFields:nil)!,cacheStoragePolicy:.notAllowed)
        let json = #"{"status":1,"product":{"product_name":"Nutella","quantity":"400 g","nutriments":{"proteins_100g":6.3}}}"#
        client?.urlProtocol(self,didLoad:Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

extension NutritionTests {
    @MainActor func testScanPantryPortionGoalsAndRelaunch() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let planner = Planner(demo: true, directory: directory, examples: false)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FoodCatalogFixture.self]
        let scanned = try GroceryBarcode.parse("(01)03017624010701(17)270131")
        let product = try await GroceryProduct.load(scanned.lookupCode, session: URLSession(configuration: configuration))
        var batch = PantryBatch(unit: "g", nutrientsPerHundred: product.nutrientsPerHundred)
        try batch.applyEnteredBarcode("(01)03017624010701(17)270131")
        let day = try XCTUnwrap(FoodDate.parse("2027-01-30"))
        let jar = Item(kind: .note, title: product.name, grocery: batch)
        XCTAssertEqual(batch.daysUntilDate(on: day), 1)
        try planner.saveNutrition(jar)
        var serving = batch.portion(on: day, batchID: jar.id)
        XCTAssertEqual(serving.basis, .grams)
        XCTAssertEqual(serving.quantity, 100)
        serving.quantity = 30
        let breakfast = Item(kind: .note, title: jar.title, foodEntry: serving)
        try planner.saveNutrition(breakfast)
        var goals = planner.nutrientGoalsRecord
        goals.nutrientGoals = ["proteins": NutrientTarget(amount: 80)]
        try planner.saveNutrition(goals)
        let reopened = Planner(demo: true, directory: directory, examples: false)
        let entry = try XCTUnwrap(reopened.storedRecord(id: breakfast.id)?.foodEntry)
        XCTAssertEqual(entry.pantryBatchID, jar.id)
        let protein = try XCTUnwrap(Nutrient.all.first { $0.id == "proteins" })
        XCTAssertEqual(IntakeTotal(protein, entries: [entry]).amount, 1.89, accuracy: 0.001)
        XCTAssertEqual(reopened.nutrientGoalsRecord.nutrientGoals?["proteins"]?.amount, 80)
        batch.unit = "L"
        XCTAssertEqual(batch.portion(on: day, batchID: jar.id).basis, .milliliters)
        XCTAssertThrowsError(try batch.applyEnteredBarcode("036000291452"))
        try batch.applyEnteredBarcode("")
        XCTAssertTrue(batch.barcode.isEmpty)
        XCTAssertNil(batch.nutrientsPerHundred)
        XCTAssertEqual(batch.portion(on: day, batchID: jar.id).basis, .servings)
        let legacy = try JSONDecoder().decode(FoodEntry.self, from: Data(#"{"day":"2027-01-30","quantity":1,"basis":"servings","nutrients":{"proteins":5}}"#.utf8))
        XCTAssertNil(legacy.pantryBatchID)
    }

    func testCatalogLookupAndMissingProduct() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FoodCatalogFixture.self]
        let session = URLSession(configuration:config)
        let product = try await GroceryProduct.load("3017624010701",session:session)
        XCTAssertEqual(product.name,"Nutella")
        XCTAssertEqual(product.size,"400 g")
        XCTAssertTrue(product.nutrition?.contains("protein") == true)
        do {
            _ = try await GroceryProduct.load("036000291452",session:session)
            XCTFail("Expected a missing product")
        } catch { XCTAssertTrue(error.localizedDescription.contains("not listed")) }
        if ProcessInfo.processInfo.environment["LIFEOS_CHECK_FOOD_CATALOG"] == "1" {
            let live = try await GroceryProduct.load("3017624010701")
            XCTAssertFalse(live.name.isEmpty)
        }
    }
}

extension NutritionTests {
    func testNormalizedMicronutrientUnitsAndMissingLabelValues() throws {
        let amounts = Nutrient.perHundred(from: [
            "energy-kcal_100g": 180, "proteins_100g": 12, "calcium_100g": 0.12,
            "vitamin-d_100g": 0.0000025, "sodium_100g": 0, "zinc_100g": -1,
            "vitamin-b12_100g": false, "vitamin-d_unit": "µg", "vitamin-d_value": 2.5
        ])
        XCTAssertEqual(amounts["calcium"], 120)
        XCTAssertEqual(try XCTUnwrap(amounts["vitamin-d"]), 2.5, accuracy: 0.00001)
        XCTAssertEqual(amounts["proteins"], 12)
        XCTAssertEqual(amounts["sodium"], 0)
        XCTAssertNil(amounts["iron"])
        XCTAssertNil(amounts["zinc"])
        XCTAssertNil(amounts["vitamin-b12"])
    }

    @MainActor func testTargetsAndPortionsAcrossDaysEditsAndRelaunch() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let planner = Planner(demo: true, directory: dir, examples: false)
        let day = "2027-03-04"
        var goals = planner.nutrientGoalsRecord
        XCTAssertEqual(goals.nutrientGoals, [:])
        goals.nutrientGoals = ["proteins": .init(amount: 80), "sodium": .init(amount: 1800, limit: true)]
        try planner.saveNutrition(goals)
        let yogurt = Item(kind: .note, title: "Yogurt", grocery: PantryBatch(nutrientsPerHundred: ["proteins": 10, "calcium": 110]))
        try planner.saveNutrition(yogurt)
        let first = Item(kind: .note, title: "Yogurt", foodEntry: FoodEntry(day: day, quantity: 150, basis: .grams, nutrients: yogurt.grocery!.nutrientsPerHundred!))
        let second = Item(kind: .note, title: "Snack", foodEntry: FoodEntry(day: day, quantity: 2, nutrients: ["proteins": 4, "sodium": 0]))
        try planner.saveNutrition(first)
        try planner.saveNutrition(second)
        let reloaded = Planner(demo: true, directory: dir, examples: false)
        XCTAssertEqual(reloaded.nutrientGoalsRecord.nutrientGoals, goals.nutrientGoals)
        XCTAssertTrue(reloaded.active.isEmpty)
        func total(_ id: String) throws -> IntakeTotal {
            let entries = reloaded.nutritionRecords.filter { !$0.deleted }.compactMap(\.foodEntry).filter { $0.day == day }
            return IntakeTotal(try XCTUnwrap(Nutrient.all.first { $0.id == id }), entries: entries)
        }
        XCTAssertEqual(try total("proteins").amount, 23)
        XCTAssertEqual(try total("calcium").amount, 165)
        XCTAssertEqual(try total("calcium").known, 1)
        XCTAssertEqual(try total("sodium").known, 1)
        XCTAssertEqual(try total("iron").known, 0)
        var edit = try XCTUnwrap(reloaded.storedRecord(id: first.id))
        edit.foodEntry?.day = "2027-03-05"
        try reloaded.saveNutrition(edit)
        XCTAssertEqual(try total("proteins").amount, 8)
        var removed = try XCTUnwrap(reloaded.storedRecord(id: second.id))
        removed.deleted = true
        try reloaded.saveNutrition(removed)
        XCTAssertEqual(try total("proteins").known, 0)
        var updated = reloaded.nutrientGoalsRecord
        updated.nutrientGoals = [:]
        try reloaded.saveNutrition(updated)
        XCTAssertEqual(reloaded.nutrientGoalsRecord.nutrientGoals, [:])
        updated = reloaded.nutrientGoalsRecord
        updated.nutrientGoals = ["iron": .init(amount: -1)]
        XCTAssertThrowsError(try reloaded.saveNutrition(updated))
        edit.foodEntry?.quantity = 0
        XCTAssertThrowsError(try reloaded.saveNutrition(edit))
        let legacy = try JSONDecoder().decode(PantryBatch.self, from: Data(#"{"barcode":"","ingredient":"Oats","amount":1,"unit":"packages","location":"Pantry","dateLabel":"Use by"}"#.utf8))
        XCTAssertNil(legacy.nutrientsPerHundred)
    }
}

extension NutritionTests {
    func testNutritionWeekUsesLocalWeekStartAcrossDSTAndYearBoundaries() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        calendar.firstWeekday = 2
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: "2027-03-15T06:30:00Z"))
        XCTAssertEqual(NutritionPeriod.day.days(containing: date, calendar: calendar), "2027-03-14"..."2027-03-14")
        XCTAssertEqual(NutritionPeriod.week.days(containing: date, calendar: calendar), "2027-03-08"..."2027-03-14")
        calendar.firstWeekday = 1
        let sundayWeek = NutritionPeriod.week.days(containing: date, calendar: calendar)
        XCTAssertEqual(sundayWeek, "2027-03-14"..."2027-03-20")
        let newYear = try XCTUnwrap(ISO8601DateFormatter().date(from: "2027-01-01T12:00:00Z"))
        XCTAssertEqual(NutritionPeriod.week.days(containing: newYear, calendar: calendar), "2026-12-27"..."2027-01-02")
    }

    func testWeeklyCalciumTotalsKeepDailyLimitsAndUnknownAmountsSeparate() throws {
        let nutrient = try XCTUnwrap(Nutrient.all.first { $0.id == "calcium" })
        let entries = [
            FoodEntry(day:"2027-03-01", quantity:2, nutrients:["calcium":150]),
            FoodEntry(day:"2027-03-01", nutrients:["calcium":300]),
            FoodEntry(day:"2027-03-02", nutrients:["iron":2]),
            FoodEntry(day:"2027-03-03", nutrients:["calcium":0])
        ]
        let calcium = IntakeTotal(nutrient, entries:entries)
        XCTAssertEqual(calcium.amount, 600)
        XCTAssertEqual(calcium.known, 3)
        XCTAssertEqual(calcium.byDay, ["2027-03-01":600,"2027-03-03":0])
        XCTAssertEqual(calcium.byDay.values.filter { $0 > 500 }.count, 1)
    }
}
