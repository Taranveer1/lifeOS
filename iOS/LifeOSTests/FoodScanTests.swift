import XCTest
import UIKit
import EventKit
import Vision
@testable import LifeOS

final class FoodScanTests: XCTestCase {
    @MainActor func testTaskWorkspaceReconnectAndLocalRetention() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let local = base.appendingPathComponent("Phone", isDirectory: true)
        let shared = base.appendingPathComponent("Mac", isDirectory: true)
        try FileManager.default.createDirectory(at: shared.appending(path: "Items"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = PhoneTasks(local: local, defaults: defaults)
        await board.refresh()
        let saved = await board.add("Phone only", to: .today)
        XCTAssertTrue(saved)
        try WorkspaceTaskFile.create(title: "From Mac", lane: .today, root: shared)
        await board.connect(shared)
        XCTAssertEqual(board.today(on: .now).count, 2, board.issue ?? "")
        let newTask = await board.add("Shared capture", to: .week)
        XCTAssertTrue(newTask)
        let reopened = PhoneTasks(local: local, defaults: defaults)
        await reopened.refresh()
        let imported = try XCTUnwrap(reopened.tasks.first { $0.title == "From Mac" })
        await reopened.update(imported, .complete(true))
        XCTAssertTrue(try XCTUnwrap(WorkspaceTaskFile.read(shared).first { $0.title == "From Mac" }).completed)
        XCTAssertEqual(try WorkspaceTaskFile.read(shared).count, 2)
        await reopened.disconnect()
        XCTAssertEqual(reopened.tasks.map(\.title), ["Phone only"])
    }

    func testOverlappingSleepSourcesCountOnce() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let intervals = [(0.0, 3600.0), (600, 1800), (2700, 4500), (5400, 7200)].map {
            DateInterval(start: start.addingTimeInterval($0.0), end: start.addingTimeInterval($0.1))
        }
        XCTAssertEqual(ActivityStore.sleepDuration(intervals), 105)
        XCTAssertNil(ActivityStore.sleepDuration([]))
    }

    func testFoodPhotoSuggestsBanana() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Banana", withExtension: "jpg"))
        let photo = try XCTUnwrap(UIImage(contentsOfFile: url.path))
        let result = try await Scanner.inspect(photo)
        XCTAssertTrue(result.suggestions.contains(where: { $0.contains("banana") }), String(describing: result.suggestions))
    }

    func testPhotographedLabelReadsCalories() async throws {
        let size = CGSize(width: 780, height: 360)
        let image = UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            let lines = ["Nutrition Facts", "Serving size 40 g", "Calories 180"]
            for (i, line) in lines.enumerated() {
                (line as NSString).draw(at: CGPoint(x: 40, y: 25 + 95 * i), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 55), .foregroundColor: UIColor.black])
            }
        }
        let scan = try await Scanner.inspect(image)
        XCTAssertEqual(scan.calories, 180)
        XCTAssertEqual(scan.servingGrams, 40)
    }

    func testPackagedServingFromBarcodeAndFractionalDiaryEntry() throws {
        let bar = try Scanner.decodeProduct(code: "1", name: "Oat bar",
            product: ["serving_size": "1 bar (40 g)"], nutrients: ["energy-kcal_100g": 450, "proteins_100g": 10,
                "sodium_100g": 0.2, "vitamin-d_100g": 0.000003, "calcium_100g": 0])
        XCTAssertEqual(bar.packageServing?.grams, 40)
        XCTAssertEqual(bar.packageServing?.calories, 180)
        let half = Entry(date: .now, meal: .snack, food: bar, grams: 20, servingCount: 0.5)
        XCTAssertEqual(half.energy, 90)
        XCTAssertEqual(half.nutrient(\.protein), 2)
        XCTAssertEqual(half.micronutrient(.sodium), 40)
        XCTAssertEqual(try XCTUnwrap(half.micronutrient(.vitaminD)), 0.6, accuracy: 0.000001)
        XCTAssertEqual(half.micronutrient(.calcium), 0)
        XCTAssertNil(half.micronutrient(.iron))
        XCTAssertEqual(try JSONDecoder().decode(Entry.self, from: JSONEncoder().encode(half)), half)

        let drink = try Scanner.decodeProduct(code: "2", name: "Carton",
            product: ["serving_size": "1 carton (250 ml)"], nutrients: ["energy-kcal_serving": 120, "proteins_serving": 6])
        XCTAssertNil(drink.kcal100)
        XCTAssertNil(drink.packageServing?.grams)
        XCTAssertEqual(drink.packageServing?.milliliters, 250)
        XCTAssertEqual(drink.metricUnits, [.milliliters])
        let cartons = Entry(date: .now, meal: .snack, food: drink, grams: 0, servingCount: 2)
        XCTAssertEqual(cartons.energy, 240)
        XCTAssertEqual(cartons.nutrient(\.protein), 12)
        XCTAssertNil(cartons.nutrient(\.fat))
        let poured = Entry(date: .now, meal: .snack, food: drink, grams: 0, milliliters: 125.5)
        XCTAssertEqual(poured.energy, 60.24, accuracy: 0.00001)
        XCTAssertEqual(try XCTUnwrap(poured.nutrient(\.protein)), 3.012, accuracy: 0.00001)
        XCTAssertEqual(poured.portionLabel, "125.5 mL")
        XCTAssertEqual(try JSONDecoder().decode(Entry.self, from: JSONEncoder().encode(poured)), poured)

        let liquid = try Scanner.decodeProduct(code: "4", name: "Juice",
            product: ["product_quantity_unit": "ml", "serving_quantity_unit": "ml", "serving_quantity": "250"],
            nutrients: ["energy-kcal_100g": 44, "proteins_100g": 0, "potassium_100g": 0.13])
        XCTAssertEqual(liquid.volume100?.calories, 44)
        XCTAssertEqual(liquid.packageServing?.calories, 110)
        let glass = Entry(date: .now, meal: .snack, food: liquid, grams: 0, servingCount: 0.5)
        XCTAssertEqual(glass.nutrient(\.protein), 0)
        XCTAssertEqual(glass.micronutrient(.potassium), 162.5)

        let servingOnly = try Scanner.decodeProduct(code: "5", name: "Snack",
            product: ["serving_size": "1 bite", "nutrition_data_per": "serving"],
            nutrients: ["energy-kcal_serving": 30, "proteins_serving": 0, "energy-kcal_100g": 0])
        XCTAssertTrue(servingOnly.metricUnits.isEmpty)
        XCTAssertEqual(servingOnly.packageServing?.protein, 0)
        XCTAssertThrowsError(try Scanner.decodeProduct(code: "6", name: "Unknown", product: [:], nutrients: [:]))

        let unlabeled = try Scanner.decodeProduct(code: "3", name: "Cereal",
            product: ["quantity": "500 g"], nutrients: ["energy-kcal_100g": 400])
        XCTAssertNil(unlabeled.packageServing)
    }

    func testRestaurantSearchUsesPublishedServingAndNutrition() throws {
        let coffee = Catalog.search("Dunkin coffee", recent: [], includeRestaurants: true)
        for name in ["Hot Coffee - Medium", "Iced Coffee - Medium", "Cold Brew Coffee - Medium"] {
            XCTAssertTrue(coffee.contains { $0.name == name }, name)
        }
        XCTAssertTrue(coffee.contains { $0.name.localizedCaseInsensitiveContains("latte") })
        let latte = try XCTUnwrap(Catalog.search("Dunkin iced latte whole milk medium", recent: [], includeRestaurants: true)
            .first { $0.name == "Iced Latte with Whole Milk - Medium" })
        XCTAssertEqual(latte.packageServing?.calories, 170)
        XCTAssertEqual(latte.packageServing?.protein, 9)
        XCTAssertEqual(latte.packageServing?.micronutrients?[.calcium], 322)
        XCTAssertEqual(latte.packageServing?.micronutrients?[.vitaminD], 4)
        let order = OrderReader.parse("Medium Iced Coffee with Cream and Sugar", restaurant: "Dunkin’")
        XCTAssertEqual(order.first?.value, 190)
        XCTAssertEqual(order.first?.menuFood?.packageServing?.micronutrients?[.sodium], 45)
        XCTAssertEqual(Catalog.search("Taco Bell crunchy taco", recent: [], includeRestaurants: true).first?.packageServing?.calories, 170)
        XCTAssertEqual(Catalog.search("Chipotle black beans", recent: [], includeRestaurants: true).first?.packageServing?.calories, 130)
        XCTAssertNotNil(Catalog.search("banana", recent: [], includeRestaurants: true).first { $0.id.hasPrefix("usda-") })
        let broadSearch = Catalog.search("coffee", recent: [], includeRestaurants: true)
        XCTAssertTrue(broadSearch.contains { $0.id.hasPrefix("usda-") })
        XCTAssertTrue(broadSearch.contains { $0.brand == "Dunkin’" })
    }

    @MainActor func testGoalsLibraryAndMillilitersPersistWithoutChangingHistory() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let journal = Journal(file: file)
        let day = Date.now
        let food = Food(id: "drink", name: "Juice", source: "Your label",
                        volume100: VolumeNutrition(calories: 44, protein: 0))
        let entry = Entry(date: day, meal: .lunch, food: food, grams: 0, milliliters: 125.5)
        XCTAssertTrue(journal.change { data in
            data.calorieTarget = 2100
            data.fuelTargets = [PlanningLane.dayKey(day): 2400]
            data.macroGoals = MacroGoals(protein: 130, carbs: 220, fat: 70)
        })
        XCTAssertTrue(journal.save(entry))
        XCTAssertTrue(journal.removeFromLibrary(food))
        let reopened = Journal(file: file)
        XCTAssertEqual(reopened.data.calorieTarget, 2100)
        XCTAssertEqual(reopened.data.goal(on: day), 2400)
        XCTAssertEqual(reopened.data.macroGoals, MacroGoals(protein: 130, carbs: 220, fat: 70))
        XCTAssertTrue(reopened.data.library.isEmpty)
        XCTAssertTrue(reopened.recentPortions.isEmpty)
        XCTAssertEqual(reopened.data.entries, [entry])
        XCTAssertEqual(reopened.data.entries.first?.nutrient(\.protein), 0)

        let duplicate = try XCTUnwrap(reopened.copyEntries([entry], to: day, meal: .snack).first)
        XCTAssertEqual(duplicate.milliliters, entry.milliliters)
        XCTAssertEqual(duplicate.energy, entry.energy)
        XCTAssertTrue(reopened.save(entry))
        XCTAssertTrue(reopened.data.library.isEmpty)
        XCTAssertTrue(reopened.recentPortions.isEmpty)
        var newEntry = entry
        newEntry.id = UUID()
        XCTAssertTrue(reopened.save(newEntry))
        XCTAssertEqual(reopened.data.library, [food])
        XCTAssertEqual(reopened.recentPortions, [newEntry])
    }

    @MainActor func testServingPantryStockAndRepeat() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let journal = Journal(file: file)
        let food = try XCTUnwrap(Catalog.byID["usda-167512"])
        XCTAssertEqual(food.packageServing?.grams, 34)
        let batch = PantryBatch(name: food.name, food: food, grams: 51)
        journal.change { $0.pantry = [batch] }
        XCTAssertFalse(journal.consume(batch.id, quantity: 2, asServings: true, meal: .breakfast))
        XCTAssertTrue(journal.consume(batch.id, quantity: 0.5, asServings: true, meal: .breakfast))
        XCTAssertEqual(journal.data.pantry?.first?.grams, 34)
        let half = try XCTUnwrap(journal.data.entries.first)
        XCTAssertEqual(half.servingCount, 0.5)
        XCTAssertEqual(half.energy, food.energy(17))
        let repeated = try XCTUnwrap(journal.copyEntries([half], to: .now, meal: .snack).first)
        XCTAssertEqual(repeated.servingCount, 0.5)
        XCTAssertEqual(Journal(file: file).data.entries.last?.energy, half.energy)
    }

    func testServingWeightRequiresAnExplicitMass() {
        XCTAssertEqual(Scanner.labelServingWeight(["Serving size 2 tbsp (32 g)", "Calories 180"]), 32)
        XCTAssertNil(Scanner.labelServingWeight(["Serving size 40 ml", "Total fat 4 g"]))
        XCTAssertNil(Scanner.labelServingWeight(["Serving size 40 g", "Energy per 100 g"]))
    }

    func testPackageBarcodePayloads() {
        XCTAssertEqual(Scanner.productCode("04252614", symbology: .upce), "042100005264")
        XCTAssertEqual(Scanner.productCode("3017620422003", symbology: .ean13), "3017620422003")
        XCTAssertEqual(Scanner.productCode("96385074", symbology: .ean8), "96385074")
        XCTAssertNil(Scanner.productCode("04252615", symbology: .upce))
        XCTAssertNil(Scanner.productCode("3017620422004", symbology: .ean13))
        XCTAssertNil(Scanner.productCode("https://example.com", symbology: .code128))
    }

    func testProductCodeIsReadFromImage() async throws {
        // EAN-13 3017620422003.
        let bars = "101" + "0001101" + "0011001" + "0010001" + "0000101" + "0011011" + "0001101"
            + "01010" + "1011100" + "1101100" + "1101100" + "1110010" + "1110010" + "1000010" + "101"
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 810, height: 370), format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 810, height: 370))
            UIColor.black.setFill()
            for (index, bar) in bars.enumerated() where bar == "1" {
                ctx.fill(CGRect(x: 120 + index * 6, y: 65, width: 6, height: 230))
            }
            #if targetEnvironment(simulator)
            // Simulator Vision can lack the barcode inference context. Exercise the printed-digit fallback there.
            ("3017620422003" as NSString).draw(at: CGPoint(x: 170, y: 300), withAttributes: [
                .font: UIFont.monospacedDigitSystemFont(ofSize: 50, weight: .regular), .foregroundColor: UIColor.black
            ])
            #endif
        }
        let scan = try await Scanner.inspect(image)
        XCTAssertEqual(scan.barcode, "3017620422003")
    }

    func testOfflineFoodAndFractionalPortion() throws {
        XCTAssertEqual(Catalog.foods.count, 7793)
        let banana = try XCTUnwrap(Catalog.search("bananas raw", recent: []).first)
        XCTAssertEqual(banana.energy(37.5), 33.375, accuracy: 0.001)
    }
}

final class PlatformTests: XCTestCase {
    @MainActor func testLegacyJournalAndAtomicPantryPortion() throws {
        let file = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:file) }
        try Data(#"{"entries":[],"weights":[],"library":[{"id":"old","name":"Earlier food","source":"Label","kcal100":180}]}"#.utf8).write(to:file)
        let journal = Journal(file:file)
        XCTAssertEqual(journal.data.library.first?.kcal100,180)
        XCTAssertNil(journal.data.library.first?.protein)
        let food = try XCTUnwrap(Catalog.byID["usda-173944"])
        XCTAssertGreaterThan(try XCTUnwrap(food.carbs),0)
        let batch = PantryBatch(name:"Bananas",food:food,grams:125,expiry:Calendar.current.dateComponents([.year,.month,.day],from:.now))
        let other = PantryBatch(name:"Bananas",food:food,grams:200)
        XCTAssertTrue(journal.change { $0.pantry = [batch,other] })
        XCTAssertEqual(batch.daysLeft(),0)
        XCTAssertFalse(journal.consume(batch.id,grams:126,meal:.breakfast))
        XCTAssertTrue(journal.data.entries.isEmpty)
        XCTAssertTrue(journal.consume(batch.id,grams:50,meal:.breakfast))
        XCTAssertEqual(Journal(file:file).data.pantry?.first?.grams,75)
        XCTAssertTrue(journal.consume(batch.id,grams:75,meal:.snack))
        XCTAssertEqual(journal.data.pantry?.map(\.id),[other.id])
        XCTAssertEqual(journal.data.entries.map(\.grams),[50,75])
    }
    @MainActor func testPlanAvailabilityTaperMatchingAndConflict() throws {
        let file = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:file) }
        let journal = Journal(file:file)
        let profile = RaceProfile()
        let blocks = profile.sessions()
        XCTAssertTrue(blocks.allSatisfy { profile.days.contains(Calendar.current.component(.weekday,from:$0.start)) && $0.start < profile.raceDate })
        XCTAssertTrue(blocks.contains { $0.title.hasPrefix("Taper") })
        XCTAssertTrue(blocks.contains { $0.title.hasPrefix("Recovery") })
        let run = try XCTUnwrap(blocks.first { $0.sport == .run })
        XCTAssertTrue(journal.change { $0.blocks = [run] })
        let workout = ActivitySession(id:UUID(),date:run.start,minutes:30,name:"Run")
        journal.autoMatch([workout,ActivitySession(id:UUID(),date:run.start,minutes:28,name:"Run")])
        XCTAssertFalse(journal.sessions[0].completed)
        journal.autoMatch([workout])
        XCTAssertEqual(journal.sessions[0].workoutID,workout.id)
        let service = AgendaService()
        service.connected = false
        var other = run; other.id = UUID()
        XCTAssertThrowsError(try service.save(other,previous:nil,journal:journal,publish:false))
        let options = service.slots(for:other,after:run.start,blocks:journal.sessions)
        XCTAssertFalse(options.isEmpty)
        XCTAssertTrue(options.allSatisfy { $0 >= run.end })
        var invalid = profile; invalid.days = [1]
        XCTAssertNotNil(invalid.issue())
        XCTAssertTrue(invalid.sessions().isEmpty)
    }
    @MainActor func testRemindersSkipLoggedMealsAndTrackBatchChanges() throws {
        let cal = Calendar.current
        let morning = cal.date(bySettingHour:6,minute:30,second:0,of:.now)!
        var data = JournalData()
        var settings = ReminderSettings()
        settings.enabled = true
        data.reminders = settings
        let food = try XCTUnwrap(Catalog.byID["usda-173944"])
        data.entries = [Entry(date:morning,meal:.lunch,food:food,grams:50)]
        let batch = PantryBatch(name:"Bananas",food:food,expiry:cal.dateComponents([.year,.month,.day],from:morning),alertDays:0)
        data.pantry = [batch]
        let reminders = AgendaService.reminders(data:data,tasks:[],now:morning)
        let today = reminders.filter { cal.isDate($0.1,inSameDayAs:morning) }
        XCTAssertTrue(today.contains { $0.4 == "pantry:" + batch.id.uuidString })
        XCTAssertFalse(today.contains { $0.4.hasSuffix(":Lunch") })
        XCTAssertTrue(today.contains { $0.4.hasSuffix(":Dinner") })
        data.pantry = []
        XCTAssertFalse(AgendaService.reminders(data:data,tasks:[],now:morning).contains { $0.4.hasPrefix("pantry:") })
        XCTAssertTrue(BatchEditor.labelDates(["Best before 03/04/25"]).isEmpty)
        XCTAssertEqual(BatchEditor.labelDates(["Use by 2027-05-04"]).count,1)
    }

    #if targetEnvironment(simulator)
    @MainActor func testPublishAndMoveOneSimulatorCalendarEvent() throws {
        let service = AgendaService()
        try XCTSkipUnless(service.connected && service.events.defaultCalendarForNewEvents?.source.sourceType == .local, "A local simulator calendar with full access is required.")
        let file = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:file) }
        let journal = Journal(file:file)
        let day = Calendar.current.date(byAdding:.day,value:2,to:.now)!
        let start = Calendar.current.date(bySettingHour:10,minute:0,second:0,of:day)!
        let session = PlanBlock(title:"LifeOS simulator test",sport:.bike,start:start,minutes:45,detail:"")
        let marker = URL(string:"lifeos://session/\(session.id.uuidString)")!
        func ourEvents() -> [EKEvent] {
            service.events.events(matching:service.events.predicateForEvents(withStart:start.addingTimeInterval(-3600),end:start.addingTimeInterval(86400),calendars:nil)).filter { $0.url == marker }
        }
        defer { for e in ourEvents() { try? service.events.remove(e,span:.thisEvent) } }
        try service.save(session,previous:nil,journal:journal,publish:true)
        let original = try XCTUnwrap(journal.sessions.first)
        var moved = original; moved.start = start.addingTimeInterval(10800)
        try service.save(moved,previous:original,journal:journal,publish:true)
        XCTAssertEqual(ourEvents().count,1)
        XCTAssertEqual(ourEvents().first?.startDate,moved.start)
    }
    #endif

    func testClaudeMealDraftWithMockTransport() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CoachStub.self]
        let reply = try await CoachAPI.respond(prompt:"150 g cooked rice",context:"Local time",image:nil,meal:true,apiKey:"unit-test",session:URLSession(configuration:config))
        XCTAssertEqual(reply.action,"meal")
        XCTAssertEqual(reply.foods?.first?.grams,150)
    }
}

private final class CoachStub: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let isModel = request.url!.path.hasSuffix("/models")
        let body = isModel ? #"{"data":[{"id":"test-sonnet"}]}"# : #"{"content":[{"type":"tool_use","name":"propose","input":{"action":"meal","explanation":"Review the portion.","foods":[{"name":"rice cooked","grams":150}]}}]}"#
        client?.urlProtocol(self,didReceive:HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:nil,headerFields:nil)!,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class DailyPerformanceTests: XCTestCase {
    func testSleepComponentsAndMissingStages() {
        let score = PerformanceMath.sleep(minutes:480,offset:630,prior:[630,630,630],awake:0,wakes:0)
        XCTAssertEqual(score.value,100)
        XCTAssertNil(PerformanceMath.sleep(minutes:480,offset:630,prior:[],awake:nil,wakes:nil).value)
        XCTAssertLessThan(PerformanceMath.sleep(minutes:360,offset:650,prior:[630,630,630],awake:40,wakes:5).value!,100)
    }
    @MainActor func testRecoveryBaselineAndDeduplicatedStrain() {
        let health = ActivityStore(), cal = Calendar.current, day = cal.startOfDay(for:.now)
        for key in ["Overnight HRV","Resting heart rate"] {
            for offset in 0...7 { health.dailyIndex[key,default:[:]][cal.date(byAdding:.day,value: -offset,to:day)!] = 60 }
        }
        XCTAssertEqual(health.reading(.recovery,day:day,blocks:[]).value,72)
        health.dailyIndex["Resting heart rate"]?[day] = 72
        XCTAssertLessThan(health.reading(.recovery,day:day,blocks:[]).value!,72)
        let first = Int(day.timeIntervalSince1970/60)
        health.pulseMinutes[day] = Set(first..<first+10)
        health.dailyIndex["Heart rate load"] = [day:15]; health.dailyIndex["Heart rate coverage"] = [day:10]
        let run = PlanBlock(title:"Run",sport:.run,start:day,minutes:20,detail:"",completed:true,effort:10)
        XCTAssertEqual(health.reading(.strain,day:day,blocks:[run,run]).value!,PerformanceMath.strain(load:45),accuracy:0.001)
    }
    @MainActor func testSparseRecoveryDistinguishesBaselineFromMissingData() {
        let store = ActivityStore()
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let yesterday = cal.date(byAdding: .day, value: -1, to: today)!
        store.dailyIndex["Heart rate variability"] = [today: 45, yesterday: 40]
        XCTAssertNil(store.reading(.recovery, day: today, blocks: []).value)
        for offset in 2...3 {
            store.dailyIndex["Heart rate variability"]?[cal.date(byAdding: .day, value: -offset, to: today)!] = 40
        }
        let early = store.reading(.recovery, day: today, blocks: [])
        XCTAssertTrue(early.provisional)
        XCTAssertEqual(early.basis, "HRV estimate")
        XCTAssertGreaterThan(early.value ?? 0, 72)
        store.dailyIndex["Heart rate variability"]?[today] = nil
        XCTAssertNil(store.reading(.recovery, day: today, blocks: []).value)
    }

    @MainActor func testMovementStrainUsesOneProxyAndDistinguishesZeroFromMissing() {
        let store = ActivityStore()
        let day = Calendar.current.startOfDay(for: .now)
        XCTAssertNil(store.reading(.strain, day: day, blocks: []).value)
        store.dailyIndex["Steps"] = [day: 0]
        XCTAssertEqual(store.reading(.strain, day: day, blocks: []).value, 0)
        store.dailyIndex["Steps"] = [day: 4800]
        store.dailyIndex["Exercise"] = [day: 30]
        let result = store.reading(.strain, day: day, blocks: [])
        XCTAssertTrue(result.provisional)
        XCTAssertEqual(result.value ?? -1, PerformanceMath.strain(load: 30), accuracy: 0.0001)
    }
    @MainActor func testOrderScreenshotAndServingJournalRoundTrip() async throws {
        let picture = UIGraphicsImageRenderer(size:CGSize(width:750,height:360)).image { context in
            UIColor.white.setFill(); context.fill(CGRect(x:0,y:0,width:750,height:360))
            for (index,line) in ["Taco Bell","2 x Crunchy Taco","Total $3.98"].enumerated() {
                (line as NSString).draw(at:CGPoint(x:24,y:30+80*index),withAttributes:[.font:UIFont.systemFont(ofSize:42),.foregroundColor:UIColor.black])
            }
        }
        let text = try await OrderReader.text(in:XCTUnwrap(picture.pngData()))
        let rows = OrderReader.parse(text,restaurant:"Taco Bell")
        let taco = try XCTUnwrap(rows.first)
        XCTAssertEqual(rows.count,1); XCTAssertEqual(taco.quantity,2); XCTAssertEqual(taco.value,170)
        XCTAssertEqual(OrderReader.parse("Dunkin'\nGlazed Donut",restaurant:"Dunkin’").last?.value,240)
        XCTAssertEqual(OrderReader.parse("Chipotle\nBlack Beans",restaurant:"Chipotle").last?.value,130)
        XCTAssertNil(OrderReader.parse("Soft Taco\nExtra cheese",restaurant:"Taco Bell").first?.value)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:file) }
        let journal = Journal(file:file)
        let entry = Entry(date:.now,meal:.dinner,food:Food(id:"order",name:taco.name,kcal100:0,source:"Menu"),grams:0,serving:Serving(quantity:taco.quantity,calories:taco.value))
        XCTAssertTrue(journal.save(entry))
        XCTAssertEqual(journal.copyEntries([entry],to:.now,meal:.lunch).first?.energy,340)
        XCTAssertEqual(Journal(file:file).data.entries.last?.portionLabel,"2 servings")
    }
    func testEnduranceHistoryAndSessionBudget() {
        let now = Date.now
        var profile = RaceProfile()
        profile.openGoal = true; profile.focusSport = "Run"; profile.hours = 3
        let runs = (1...30).map { ActivitySession(id:UUID(),date:now.addingTimeInterval(Double(-$0)*86400),minutes:20,name:"Run") }
        _ = profile.useHistory(workouts:runs,blocks:[],now:now)
        let blocks = profile.sessions(from:now)
        XCTAssertTrue(blocks.allSatisfy { $0.sport == .run && $0.minutes > 0 })
        let intervals = blocks.filter { ($0.qualityMinutes ?? 0)>0 }
        XCTAssertFalse(intervals.isEmpty)
        for (a,b) in zip(intervals,intervals.dropFirst()) { XCTAssertGreaterThanOrEqual(b.start.timeIntervalSince(a.start),48*3600) }
        let weeks = Dictionary(grouping:blocks) { Int($0.start.timeIntervalSince(Calendar.current.startOfDay(for:now))/(7*86400)) }
        XCTAssertTrue(weeks.values.allSatisfy { $0.reduce(0){$0+$1.minutes} <= profile.hours*60 })
        profile.recoveryWeek = true
        XCTAssertTrue(profile.sessions(from:now).first!.title.hasPrefix("Recovery"))
    }
    func testFuelPlanRequiresHistoryAndProtectsLongDay() {
        let cal = Calendar.current, week = PlanningLane.weekStart(.now)
        var data = JournalData()
        data.weightGoal = 70; data.heightCM = 175
        XCTAssertTrue(FuelAdvice(data:data,weights:[],date:week).days.isEmpty)
        let food = Food(id:"sample",name:"Meal",kcal100:800,source:"fixture")
        for n in 1...14 {
            let date = cal.date(byAdding:.day,value:-n,to:week)!
            for meal in [Meal.breakfast,.lunch,.dinner] { data.entries.append(Entry(date:date,meal:meal,food:food,grams:100)) }
            data.weights.append(WeighIn(date:date,kg:75))
        }
        data.blocks = [PlanBlock(title:"Long ride",sport:.bike,start:week,minutes:120,detail:"")]
        let days = FuelAdvice(data:data,weights:[],date:week).days
        XCTAssertEqual(days.count,7); XCTAssertEqual(days[0].calories,2400); XCTAssertLessThan(days[1].calories,2400)
    }
}


extension DailyPerformanceTests {
    @MainActor func testLiveActivityAndPinnedWidgetUseTheSameDayAfterEdits() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = UUID().uuidString, prefs = try XCTUnwrap(UserDefaults(suiteName:suite))
        defer { try? FileManager.default.removeItem(at:root); prefs.removePersistentDomain(forName:suite) }
        let board = PhoneTasks(local:root,defaults:prefs)
        await board.refresh()
        let created = await board.add("Test ride",to:.today)
        XCTAssertTrue(created)
        let journal = Journal(file:root.appendingPathComponent("test-journal.json"))
        let now = Date.now
        let tomorrow = Calendar.current.startOfDay(for:Calendar.current.date(byAdding:.day,value:1,to:now)!)
        let block = PlanBlock(title:"Pool technique",sport:.swim,start:tomorrow.addingTimeInterval(8*3600),minutes:30,detail:"")
        XCTAssertTrue(journal.change {
            $0.calorieTarget = 2200; $0.blocks = [block]
            $0.entries = [Entry(date:now,meal:.lunch,food:Food(id:"taco",name:"Taco",kcal100:0,source:"test"),grams:0,serving:Serving(quantity:2,calories:170))]
        })
        let surface = TodaySurface()
        await surface.update(journal,board)
        var days = SnapshotStorage.read()
        XCTAssertEqual(days.count,8)
        let today = try XCTUnwrap(days.first)
        XCTAssertEqual(today.food,"1860"); XCTAssertEqual(today.tasks,1)
        XCTAssertEqual(today.training(at:now),"Rest day")
        XCTAssertEqual(days.dropFirst().first?.training(at:tomorrow),"Pool technique")
        await board.update(try XCTUnwrap(board.tasks.first),.complete(true))
        XCTAssertTrue(journal.change { $0.blocks?[0].completed = true })
        await surface.update(journal,board)
        days = SnapshotStorage.read()
        XCTAssertEqual(days.first?.tasks,0)
        XCTAssertEqual(days.dropFirst().first?.training(at:tomorrow),"Training complete")
    }
}
