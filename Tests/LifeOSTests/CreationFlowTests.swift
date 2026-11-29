import XCTest
@testable import LifeOS

final class CreationFlowTests: XCTestCase {
    @MainActor private func makePlanner() -> Planner {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return Planner(demo: true, directory: folder, examples: false)
    }

    @MainActor func testPageCreationAndLauncherAgree() {
        let planner = makePlanner()
        for (page, expected) in [(Page.habits, ItemKind.habit), (.calendar, .event), (.events, .event), (.tasks, .task), (.notes, .note), (.collections, .collection)] {
            planner.navigate(page)
            XCTAssertEqual(planner.creationKind, expected)
            planner.createOnPage()
            XCTAssertEqual(planner.editor?.item.kind, expected)
            if expected == .habit { XCTAssertEqual(planner.editor?.item.allDay, true) }
            planner.editor = nil
            planner.prepareCapture(planner.creationKind, input: "New entry")
            XCTAssertNil(planner.editor)
            planner.finishCapture()
            XCTAssertEqual(planner.editor?.item.kind, expected)
            planner.editor = nil
        }
        planner.navigate(.trainingNutrition)
        planner.nutritionTab = .goals
        let request = planner.nutritionAddRequest
        planner.createOnPage()
        XCTAssertNil(planner.editor)
        XCTAssertEqual(planner.creationLabel, "Log food")
        XCTAssertEqual(planner.nutritionAddRequest, request + 1)
    }

    @MainActor func testCreationKeepsFolderTagFavoriteAndSelectedDay() {
        let planner = makePlanner()
        planner.navigate(.tag("Home"))
        planner.prepareCapture(.task, input: "Repair gate #Weekend")
        planner.finishCapture()
        XCTAssertEqual(planner.editor?.item.tags, ["Weekend", "Home"])
        planner.navigate(.folder("Projects"))
        planner.createOnPage()
        XCTAssertEqual(planner.editor?.item.folder, "Projects")
        planner.navigate(.favorites)
        planner.createOnPage()
        XCTAssertEqual(planner.editor?.item.starred, true)
        planner.navigate(.today)
        planner.day = Date(timeIntervalSince1970: 1700000000)
        planner.createOnPage()
        XCTAssertEqual(planner.editor?.item.date, planner.day)
        planner.navigate(.tasks)
        planner.createOnPage()
        XCTAssertEqual(planner.editor?.item.date, Calendar.current.startOfDay(for: .now))
        XCTAssertEqual(planner.editor?.item.allDay, true)
    }

    @MainActor func testMenuCaptureCanFinishWithoutOpeningAnEditor() throws {
        let planner = makePlanner()
        planner.navigate(.habits)
        let now = Date()
        XCTAssertEqual(try planner.addMenuTask("Buy oats tomorrow #Food", now: now), "Buy oats")
        let item = try XCTUnwrap(planner.active.first)
        XCTAssertTrue(item.allDay)
        XCTAssertEqual(item.tags, ["Food"])
        XCTAssertEqual(item.kind, .task)
        XCTAssertEqual(item.date, Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now)))
        XCTAssertNil(planner.editor)
        XCTAssertNil(planner.selection)
        XCTAssertEqual(try planner.addMenuTask("Call Sam @09:30", now: now), "Call Sam")
        let timed = try XCTUnwrap(planner.active.first { $0.title == "Call Sam" })
        XCTAssertFalse(timed.allDay)
        XCTAssertEqual(Calendar.current.component(.minute, from: try XCTUnwrap(timed.date)), 30)
        XCTAssertThrowsError(try planner.addMenuTask("#Food", now: now))
        XCTAssertEqual(planner.active.count, 2)
    }

    @MainActor func testFutureDeadlineKeepsTodayPlanOnlyFromToday() throws {
        let planner = makePlanner()
        let calendar = Calendar.current
        let selected = try XCTUnwrap(calendar.date(byAdding: .day, value: -2, to: .now))
        planner.navigate(.today)
        planner.day = selected
        planner.prepareCapture(.task, input: "Pack luggage tomorrow")
        planner.finishCapture()
        let planned = try XCTUnwrap(planner.editor?.item)
        XCTAssertEqual(planned.plannedDay, Item.dayKey(selected))
        XCTAssertTrue(planned.isOnAgenda(on: selected))
        XCTAssertTrue(calendar.isDateInTomorrow(try XCTUnwrap(planned.date)))
        XCTAssertTrue(planner.save(planned, original: nil, destination: nil))
        XCTAssertTrue(planner.visible.contains { $0.id == planned.id })

        planner.navigate(.tasks)
        let unplanned = planner.captureDraft(.task, input: "Drop off keys tomorrow").item
        XCTAssertNil(unplanned.plannedDay)
        XCTAssertTrue(calendar.isDateInTomorrow(try XCTUnwrap(unplanned.date)))
        XCTAssertFalse(unplanned.isOnAgenda(on: .now))

        planner.navigate(.inbox)
        let inbox = planner.captureDraft(.task, input: "Remember stamps").item
        XCTAssertNil(inbox.date)
        XCTAssertNil(inbox.plannedDay)
        XCTAssertEqual(inbox.inboxOverride, true)
    }
}
