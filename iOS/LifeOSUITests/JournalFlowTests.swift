import XCTest

final class JournalFlowTests: XCTestCase {
    func testFitnessAndPlanSectionNavigation() {
        let app = XCUIApplication()
        app.launchEnvironment["SAVOR_UI_TEST"] = UUID().uuidString
        app.launch()
        app.tabBars.buttons["Fitness"].tap()
        XCTAssertTrue(app.buttons["Fitness section.Training"].isSelected)
        let fitness = XCTAttachment(screenshot: app.screenshot())
        fitness.name = "Fitness navigation"
        fitness.lifetime = .keepAlways
        add(fitness)
        app.buttons["Fitness section.Health"].tap()
        XCTAssertTrue(app.buttons["Fitness section.Health"].isSelected)
        app.buttons["Fitness section.Trends"].tap()
        XCTAssertTrue(app.buttons["Fitness section.Trends"].isSelected)
        app.buttons["Fitness section.History"].tap()
        XCTAssertTrue(app.buttons["Weight & weekly program"].exists)
        app.tabBars.buttons["Plan"].tap()
        XCTAssertTrue(app.buttons["Plan section.Calendar"].isSelected)
        let plan = XCTAttachment(screenshot: app.screenshot())
        plan.name = "Plan navigation"
        plan.lifetime = .keepAlways
        add(plan)
        app.buttons["Plan section.Focus queue"].tap()
        XCTAssertTrue(app.buttons["Add Today task"].exists)
        app.buttons["Plan section.Tasks"].tap()
        app.buttons["Planning lane.Backlog"].tap()
        XCTAssertTrue(app.buttons["Planning lane.Backlog"].isSelected)
        app.buttons["Screen Time"].tap()
        XCTAssertTrue(app.tabBars.buttons["Shield"].isSelected)
        app.tabBars.buttons["Fitness"].tap()
        XCTAssertTrue(app.buttons["Fitness section.History"].isSelected)
    }

    func testSectionNavigationAtAccessibilityTextSize() {
        let app = XCUIApplication()
        app.launchEnvironment["SAVOR_UI_TEST"] = UUID().uuidString
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]
        app.launch()
        app.tabBars.buttons["Fitness"].tap()
        let menu = app.buttons["Fitness section.menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.tap()
        app.buttons["Trends"].tap()
        XCTAssertEqual(menu.value as? String, "Trends")
        app.tabBars.buttons["Plan"].tap()
        app.buttons["Plan section.menu"].tap()
        app.buttons["Tasks"].tap()
        XCTAssertTrue(app.buttons["Planning lane.menu"].exists)
    }

    func testPantryBatchAndExpiry() throws {
        let app = XCUIApplication()
        app.launchEnvironment["SAVOR_UI_TEST"] = UUID().uuidString
        app.launch()
        app.tabBars.buttons["Food"].tap()
        app.buttons["Pantry"].tap()
        app.buttons["Add pantry food"].tap()
        let name = app.textFields["Food name"]
        name.tap()
        name.typeText("Oats")
        app.buttons["pantry-keyboard-done"].tap()
        let dateSwitch = app.switches["Record a label date"]
        dateSwitch.coordinate(withNormalizedOffset:CGVector(dx:0.9,dy:0.5)).tap()
        XCTAssertEqual(dateSwitch.value as? String,"1")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons.containing(.staticText,identifier:"Oats").firstMatch.waitForExistence(timeout:5))
        app.terminate()
        app.launch()
        app.tabBars.buttons["Food"].tap()
        app.buttons["Pantry"].tap()
        app.buttons["Next 7 days"].tap()
        XCTAssertTrue(app.buttons.containing(.staticText,identifier:"Oats").firstMatch.waitForExistence(timeout:5))
    }

    func testRaceCalendarAndClaudeSettings() throws {
        let app = XCUIApplication()
        app.launchEnvironment["SAVOR_UI_TEST"] = UUID().uuidString
        app.launch()
        app.buttons["Ask LifeOS"].tap()
        app.buttons["AI settings"].tap()
        XCTAssertTrue(app.secureTextFields["Anthropic API key"].exists)
        app.buttons["Done"].tap()
        app.buttons["Close"].tap()
        app.tabBars.buttons["Fitness"].tap()
        app.buttons["Create training plan"].tap()
        for _ in 0..<3 where !app.buttons["Preview training plan"].isHittable { app.swipeUp() }
        app.buttons["Preview training plan"].tap()
        for _ in 0..<3 where !app.buttons["Save training plan"].isHittable { app.swipeUp() }
        let save = app.buttons["Save training plan"]
        // Even a fresh simulator can have all-day holidays on its calendar.
        let slot = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Move to ")).firstMatch
        for _ in 0..<24 {
            guard !save.isEnabled, slot.exists else { break }
            slot.tap()
        }
        XCTAssertTrue(save.isEnabled)
        save.tap()
        XCTAssertTrue(app.staticTexts["IRONMAN 70.3"].waitForExistence(timeout:5))
        app.tabBars.buttons["Plan"].tap()
        XCTAssertTrue(app.buttons["Reminders"].exists)
        app.buttons["Reminders"].tap()
        XCTAssertTrue(app.switches["Enable reminders"].exists)
    }

    func testScreenTimePageUsesBoardTasks() throws {
        let app = XCUIApplication()
        app.launchEnvironment["SAVOR_UI_TEST"] = UUID().uuidString
        app.launch()
        let budget = app.buttons["today-screen-budget"]
        for _ in 0..<3 where !budget.isHittable { app.swipeUp() }
        budget.tap()
        XCTAssertTrue(app.tabBars.buttons["Shield"].isSelected)
        app.buttons["screen-time-add-task"].tap()
        app.textFields["Task title"].typeText("Finish the outline")
        app.buttons["Add"].tap()
        XCTAssertTrue(app.buttons["Complete Finish the outline"].waitForExistence(timeout: 4))
        let preview = XCTAttachment(screenshot: app.screenshot())
        preview.name = "LifeOS Screen Time"
        preview.lifetime = .keepAlways
        add(preview)
        app.tabBars.buttons["Today"].tap()
        XCTAssertTrue(app.buttons["Complete Finish the outline"].waitForExistence(timeout: 4))
        app.buttons["Complete Finish the outline"].tap()
        app.tabBars.buttons["Plan"].tap()
        app.buttons["Plan section.Tasks"].tap()
        app.buttons["Screen Time"].tap()
        XCTAssertTrue(app.tabBars.buttons["Shield"].isSelected)
        XCTAssertFalse(app.buttons["Complete Finish the outline"].exists)
        XCTAssertFalse(app.buttons["Use my time"].exists)
    }

    func testFoodWeightProgramAndActivity() throws {
        let app = XCUIApplication()
        app.launchEnvironment["SAVOR_UI_TEST"] = UUID().uuidString
        app.launch()
        app.buttons["Search foods"].tap()
        let search = app.textFields["Search foods or ingredients"]
        search.typeText("bananas")
        app.buttons.containing(.staticText, identifier: "Bananas, raw").firstMatch.tap()
        app.buttons["Grams"].tap()
        let grams = app.textFields["Portion weight"]
        grams.tap()
        if let text = grams.value as? String { grams.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: text.count)) }
        grams.typeText("150")
        XCTAssertEqual(app.buttons["Add to diary"].value as? String, "134 calories")
        app.buttons["Add to diary"].tap()
        XCTAssertTrue(app.staticTexts["Bananas, raw"].firstMatch.waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["Bananas, raw"].firstMatch.exists)
        let preview = XCTAttachment(screenshot: app.screenshot())
        preview.name = "LifeOS home"
        preview.lifetime = .keepAlways
        add(preview)
        app.tabBars.buttons["Fitness"].tap()
        app.buttons["History"].tap()
        app.buttons["Weight & weekly program"].tap()
        app.buttons["Add weigh-in"].tap()
        app.textFields["Weight"].typeText("73.2")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["73.2 kg"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Program"].tap()
        app.buttons["Start my program"].tap()
        app.buttons.containing(.staticText, identifier: "Start with one meal").firstMatch.tap()
        XCTAssertTrue(app.staticTexts["1 of 7 days complete"].exists)
        app.buttons["Done"].tap()
        app.tabBars.buttons["Fitness"].tap()
        app.buttons["Health"].tap()
        XCTAssertTrue(app.buttons["Choose what to share"].exists)
    }

    func testHomeTracksTasksAcrossBoardAndRelaunch() throws {
        let app = XCUIApplication()
        app.launchEnvironment["SAVOR_UI_TEST"] = UUID().uuidString
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Today"].isSelected)
        app.buttons["Add today’s task"].tap()
        app.textFields["Task title"].typeText("Review proposal")
        app.buttons["Add"].tap()
        XCTAssertTrue(app.buttons["Complete Review proposal"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["today-task-count"].label, "1")
        app.buttons["Complete Review proposal"].tap()
        XCTAssertTrue(app.staticTexts["Nothing left on today’s list"].waitForExistence(timeout: 5))
        app.tabBars.buttons["Plan"].tap()
        app.buttons["Plan section.Tasks"].tap()
        app.buttons["Done"].tap()
        app.buttons["Reopen Review proposal"].tap()
        app.buttons["Planning lane.Today"].tap()
        app.buttons["Move Review proposal"].tap()
        app.buttons.matching(NSPredicate(format: "label == %@", "Move to Backlog")).element.tap()
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["Nothing left on today’s list"].waitForExistence(timeout: 5))
        app.tabBars.buttons["Plan"].tap()
        app.buttons["Plan section.Tasks"].tap()
        app.buttons["Backlog"].tap()
        XCTAssertTrue(app.staticTexts["Review proposal"].exists)
    }

    func testPackageLabelDefaultsToOneServingWithoutAWeight() throws {
        let app = XCUIApplication()
        app.launchEnvironment["SAVOR_UI_TEST"] = UUID().uuidString
        app.launch()
        app.tabBars.buttons["Food"].tap()
        app.buttons["Search foods"].tap()
        app.buttons["More options"].tap()
        app.buttons["Enter a label"].tap()
        app.textFields["Food name"].typeText("Granola bites")
        let size = app.textFields["Serving size (e.g. 2 cookies)"]
        size.tap()
        size.typeText("2 bites")
        app.textFields["Calories per serving"].tap()
        app.textFields["Calories per serving"].typeText("180")
        if app.buttons["Done"].isHittable { app.buttons["Done"].tap() }
        app.buttons["Use this food"].tap()
        XCTAssertEqual(app.textFields["Number of servings"].value as? String, "1")
        XCTAssertTrue(app.staticTexts["One serving · 2 bites"].exists)
        XCTAssertEqual(app.buttons["Add to diary"].value as? String, "180 calories")
        app.buttons["0.5 servings"].tap()
        XCTAssertEqual(app.buttons["Add to diary"].value as? String, "90 calories")
        app.buttons["Add to diary"].tap()
        XCTAssertTrue(app.staticTexts["0.5 servings"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Search foods"].tap()
        app.buttons.containing(.staticText, identifier: "Granola bites").firstMatch.tap()
        XCTAssertEqual(app.buttons["Add to diary"].value as? String, "180 calories")
    }

    func testRepeatMealAndPortionWithUndo() throws {
        let app = XCUIApplication()
        app.launchEnvironment["SAVOR_UI_TEST"] = UUID().uuidString
        app.launch()
        app.tabBars.buttons["Food"].tap()
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date.now)!
        app.buttons[yesterday.formatted(date: .complete, time: .omitted)].tap()
        app.buttons["Search foods"].tap()
        app.buttons.containing(.staticText, identifier: "Bananas, raw").firstMatch.tap()
        app.buttons["Grams"].tap()
        app.buttons["100 g"].tap()
        app.buttons["Breakfast"].tap()
        app.buttons["Add to diary"].tap()
        app.buttons["Search foods"].tap()
        app.buttons.containing(.staticText, identifier: "Apples, raw, with skin").firstMatch.tap()
        app.buttons["Grams"].tap()
        app.buttons["50 g"].tap()
        app.buttons["Breakfast"].tap()
        app.buttons["Add to diary"].tap()
        app.buttons["Repeat breakfast today"].tap()
        XCTAssertTrue(app.staticTexts["Today’s journal"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["Undo"].exists)
        XCTAssertTrue(app.staticTexts["115"].firstMatch.exists)
        app.buttons["Undo"].tap()
        XCTAssertTrue(app.staticTexts["Your first bite goes here."].exists)
        app.buttons["repeat-usda-173944"].tap()
        XCTAssertTrue(app.staticTexts["89"].firstMatch.exists)
        app.buttons["Undo"].tap()
        XCTAssertTrue(app.staticTexts["Your first bite goes here."].exists)
    }

    #if targetEnvironment(simulator)
    func testBarcodeOpensNutritionAndSavesMilliliters() throws {
        let app = XCUIApplication()
        app.launchEnvironment["SAVOR_UI_TEST"] = UUID().uuidString
        let product = #"{"product":{"product_name":"Cola test bottle","serving_size":"250 mL","serving_quantity_unit":"ml","serving_quantity":250,"nutriments":{"energy-kcal_100g":44,"sodium_100g":0.02,"carbohydrates_100g":11}}}"#
        app.launchEnvironment["SAVOR_FOOD_RESPONSES"] = try String(decoding: JSONEncoder().encode(["5449000000996": product]), as: UTF8.self)
        app.launch()
        app.tabBars.buttons["Food"].tap()
        enterBarcode("5449000000996", in: app)
        XCTAssertTrue(app.navigationBars["Nutrition"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.buttons["Add to diary"].value as? String, "110 calories")
        XCTAssertEqual(app.textFields["Number of servings"].value as? String, "1")
        app.buttons["Milliliters"].tap()
        let volume = app.textFields["Portion volume"]
        XCTAssertEqual(volume.value as? String, "250")
        volume.tap()
        volume.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 3) + "125.5")
        XCTAssertEqual(app.buttons["Add to diary"].value as? String, "55 calories")
        app.buttons["Add to diary"].tap()
        let diaryEntry = app.buttons.containing(.staticText, identifier: "125.5 mL").firstMatch
        XCTAssertTrue(diaryEntry.waitForExistence(timeout: 5))
        diaryEntry.tap()
        XCTAssertTrue(app.navigationBars["Nutrition"].exists)
        XCTAssertEqual(app.textFields["Portion volume"].value as? String, "125.5")
        app.buttons["Close"].tap()

        enterBarcode("036000291452", in: app)
        XCTAssertTrue(app.buttons["Enter the label for this barcode"].waitForExistence(timeout: 6))
    }

    private func enterBarcode(_ code: String, in app: XCUIApplication) {
        app.buttons["Scan barcode"].tap()
        app.buttons["Enter barcode"].tap()
        let field = app.textFields["UPC or EAN"]
        XCTAssertTrue(field.waitForExistence(timeout: 4))
        field.tap()
        field.typeText(code)
        app.buttons["Look up"].tap()
    }

    func testGoalsDunkinSearchAndLibraryRemovalSurviveRelaunch() throws {
        let app = XCUIApplication()
        app.launchEnvironment["SAVOR_UI_TEST"] = UUID().uuidString
        let search = #"{"hits":[{"code":"0049000072372","product_name":"Dunkin bottled iced coffee","brands":["xx:Dunkin"]}]}"#
        app.launchEnvironment["SAVOR_FOOD_RESPONSES"] = try String(decoding: JSONEncoder().encode(["search": search]), as: UTF8.self)
        app.launch()
        app.tabBars.buttons["Food"].tap()
        app.buttons["Set daily goals"].tap()
        for (name, value) in [("Calories", "2100"), ("Protein", "120"), ("Carbs", "200"), ("Fat", "70")] {
            let field = app.textFields["goal-\(name.lowercased())"]
            field.tap()
            field.typeText(value)
        }
        app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Daily goals · 2,100 kcal"].exists)

        app.buttons["Search foods"].tap()
        let field = app.textFields["Search foods or ingredients"]
        field.tap()
        field.typeText("Dunkin iced coffee cream sugar medium")
        let name = "Iced Coffee with Cream and Sugar - Medium"
        let cafe = app.buttons.containing(.staticText, identifier: name).firstMatch
        XCTAssertTrue(cafe.waitForExistence(timeout: 5))
        app.buttons["Search packaged foods"].tap()
        XCTAssertTrue(app.staticTexts["Dunkin bottled iced coffee"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Dunkin · Open Food Facts"].exists)
        XCTAssertTrue(app.staticTexts["Dunkin’ · U.S. menu"].firstMatch.exists)
        cafe.tap()
        XCTAssertTrue(app.navigationBars["Nutrition"].exists)
        XCTAssertTrue(app.staticTexts["One serving · Medium"].exists)
        XCTAssertEqual(app.buttons["Add to diary"].value as? String, "190 calories")
        app.buttons["Add to diary"].tap()
        app.buttons["Food Library"].tap()
        app.buttons["Manage \(name)"].tap()
        app.buttons["Remove from Library"].tap()
        app.buttons["Remove from Library"].tap()
        XCTAssertTrue(app.staticTexts["No saved foods"].waitForExistence(timeout: 5))
        app.buttons["Close"].tap()
        app.terminate()
        app.launch()
        app.tabBars.buttons["Food"].tap()
        XCTAssertTrue(app.buttons["Daily goals · 2,100 kcal"].exists)
        XCTAssertTrue(app.buttons.containing(.staticText, identifier: name).firstMatch.exists)
        XCTAssertFalse(app.staticTexts["Add again"].exists)
        app.buttons["Food Library"].tap()
        XCTAssertTrue(app.staticTexts["No saved foods"].exists)
    }

    func testScanFromJournal() throws {
        let app = XCUIApplication()
        app.launchEnvironment["SAVOR_UI_TEST"] = UUID().uuidString
        app.launch()
        for tab in ["Today", "Food"] {
            app.tabBars.buttons[tab].tap()
            app.buttons["Scan barcode"].tap()
            XCTAssertTrue(app.navigationBars["Scan barcode"].waitForExistence(timeout: 5))
            XCTAssertFalse(app.buttons["PhotoCapture"].exists)
            app.buttons["Enter barcode"].tap()
            let code = app.textFields["UPC or EAN"]
            XCTAssertTrue(code.waitForExistence(timeout: 4))
            code.tap()
            code.typeText("301762042200")
            XCTAssertFalse(app.buttons["Look up"].isEnabled)
            code.typeText("3")
            XCTAssertTrue(app.buttons["Look up"].isEnabled)
            app.buttons["Close"].tap()
        }
    }
    #endif

    #if targetEnvironment(simulator)
    func testHealthRequestsActivityReadAccess() throws {
        let app = XCUIApplication()
        app.resetAuthorizationStatus(for: .health)
        app.launchEnvironment["SAVOR_UI_TEST"] = UUID().uuidString
        app.launch()
        app.tabBars.buttons["Fitness"].tap()
        app.buttons["Health"].tap()
        app.buttons["Choose what to share"].tap()
        XCTAssertTrue(app.switches.containing(NSPredicate(format: "label CONTAINS[c] %@", "Steps")).firstMatch.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.switches.containing(NSPredicate(format: "label CONTAINS[c] %@", "Active Energy")).firstMatch.exists)
        XCTAssertTrue(app.switches.containing(NSPredicate(format: "label CONTAINS[c] %@", "Workouts")).firstMatch.exists)
        XCTAssertTrue(app.switches.containing(NSPredicate(format: "label CONTAINS[c] %@", "Sleep")).firstMatch.exists)
        XCTAssertTrue(app.switches.containing(NSPredicate(format: "label CONTAINS[c] %@", "Exercise")).firstMatch.exists)
    }
    #endif

    func testCookedRecipeUsesFinishedWeight() throws {
        let app = XCUIApplication()
        app.launchEnvironment["SAVOR_UI_TEST"] = UUID().uuidString
        app.launch()
        app.buttons["Search foods"].tap()
        app.buttons["More options"].tap()
        app.buttons["Build a recipe"].tap()
        app.textFields["Recipe name"].tap()
        app.textFields["Recipe name"].typeText("Banana puree")
        app.textFields["Grams"].tap()
        app.textFields["Grams"].typeText("250")
        app.buttons["Bananas, raw"].tap()
        app.textFields["Ingredient weight in grams"].tap()
        app.textFields["Ingredient weight in grams"].typeText("200")
        app.buttons["Add ingredient"].tap()
        app.buttons["Weigh a portion"].tap()
        let grams = app.textFields["Portion weight"]
        XCTAssertTrue(grams.waitForExistence(timeout: 4))
        grams.typeText("125")
        XCTAssertEqual(app.buttons["Add to diary"].value as? String, "89 calories")
        app.buttons["Add to diary"].tap()
        XCTAssertTrue(app.staticTexts["Banana puree"].firstMatch.waitForExistence(timeout: 4))
    }
}

extension JournalFlowTests {
    func testTrainingLogAndScoreDrillDown() throws {
        let app = XCUIApplication()
        app.launchEnvironment["SAVOR_UI_TEST"] = UUID().uuidString
        app.launch()
        app.tabBars.buttons["Fitness"].tap()
        let yesterday = app.buttons["training-day-1"]
        XCTAssertTrue(yesterday.waitForExistence(timeout: 5))
        yesterday.tap()
        XCTAssertTrue(yesterday.isSelected)
        app.buttons["training-day-0"].tap()
        let recovery = app.buttons["performance-recovery"]
        XCTAssertEqual(recovery.label, "Recovery")
        recovery.tap()
        XCTAssertTrue(app.navigationBars["Recovery"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        app.buttons["training-target"].tap()
        XCTAssertTrue(app.navigationBars["Strain"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        app.buttons["Log workout"].tap()
        app.buttons["Save"].tap()
        app.tabBars.buttons["Fitness"].tap()
        app.buttons["Fitness section.History"].tap()
        XCTAssertTrue(app.staticTexts["LifeOS workouts"].waitForExistence(timeout: 6))
        app.terminate()
        app.launch()
        app.tabBars.buttons["Fitness"].tap()
        app.buttons["Fitness section.History"].tap()
        XCTAssertTrue(app.staticTexts["LifeOS workouts"].waitForExistence(timeout: 6))
    }
}

extension JournalFlowTests {
    func testBackdatedWorkoutWithEffort() {
        let app = XCUIApplication()
        app.launchEnvironment["SAVOR_UI_TEST"] = UUID().uuidString
        app.launch()
        app.tabBars.buttons["Fitness"].tap()
        app.buttons["training-day-1"].tap()
        app.buttons["Log workout"].tap()
        app.buttons["45 min"].tap()
        let effort = app.buttons["Effort 7 of 10"]
        XCTAssertFalse(effort.isSelected)
        effort.tap()
        XCTAssertTrue(effort.isSelected)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Workout log"
        shot.lifetime = .keepAlways
        add(shot)
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Activities"].waitForExistence(timeout: 5))
        let entry = app.buttons.containing(.staticText, identifier: "Effort 7/10").firstMatch
        XCTAssertTrue(entry.exists)
        XCTAssertTrue(entry.staticTexts["45 min"].exists)
        app.buttons["training-day-0"].tap()
        XCTAssertFalse(entry.exists)
        app.buttons["Fitness section.History"].tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
    }

    func testLogStrengthSets() {
        let app = XCUIApplication()
        app.launchEnvironment["SAVOR_UI_TEST"] = UUID().uuidString
        app.launch()
        app.tabBars.buttons["Fitness"].tap()
        app.buttons["Log workout"].tap()
        app.buttons["workout-type"].tap()
        app.buttons["Strength"].firstMatch.tap()
        app.buttons["Add exercise"].tap()
        let exercise = app.textFields["Exercise name"]
        XCTAssertTrue(exercise.waitForExistence(timeout: 5))
        exercise.tap()
        exercise.typeText("Row")
        app.buttons["Save"].tap()
        app.buttons["Fitness section.History"].tap()
        XCTAssertTrue(app.staticTexts["LifeOS workouts"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons.containing(.staticText, identifier: "3 sets · 24 reps").firstMatch.exists)
    }
}
