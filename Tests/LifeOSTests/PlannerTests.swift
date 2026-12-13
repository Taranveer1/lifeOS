import XCTest
@testable import LifeOS

final class PlannerTests: XCTestCase {
    func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("LifeOSTest-" + UUID().uuidString)
        try FileManager.default.createDirectory(at:url,withIntermediateDirectories:true)
        addTeardownBlock { try? FileManager.default.removeItem(at:url) }
        return url
    }
    func testWorkspacePersistsEditsAndPreservesStaleWrites() throws {
        let dir = try folder(); let w = try Workspace(dir)
        let first = try w.write(Item(kind:.note,title:"Launch"))
        var newer = first; newer.body = "Latest"; try w.write(newer)
        var stale = first; stale.body = "Concurrent"
        XCTAssertThrowsError(try w.write(stale))
        XCTAssertEqual(try Workspace(dir).read().first?.body,"Latest")
        let files = try FileManager.default.contentsOfDirectory(at:dir.appendingPathComponent("Recovered Edits"),includingPropertiesForKeys:nil)
        XCTAssertEqual(files.count,1)
        XCTAssertEqual(try JSONDecoder().decode(Item.self,from:Data(contentsOf:files[0])).body,"Concurrent")
    }
    func testMovingWorkspacesPreservesLinksAttachmentsAndTrash() throws {
        let a = try Workspace(folder()), b = try Workspace(folder())
        let file = Attachment(name:"../example.txt")
        try Data("attachment".utf8).write(to:a.assets.appendingPathComponent(file.filename))
        let linked = try a.write(Item(kind:.task,title:"Prep",deleted:true))
        try a.write(Item(kind:.note,title:"Meeting",links:[linked.id],attachments:[file]))
        try a.copyContents(to:b); try a.copyContents(to:b)
        let items = try b.read(); XCTAssertEqual(items.count,2)
        XCTAssertEqual(items.first(where:{ $0.kind == .note })?.links,[linked.id])
        XCTAssertTrue(items.first(where:{ $0.id == linked.id })!.deleted)
        XCTAssertEqual(try String(contentsOf:b.assets.appendingPathComponent(file.filename),encoding:.utf8),"attachment")
    }
    func testCaptureAndCalendarBoundaries() throws {
        let parsed = CaptureParser.parse("Prepare brief tomorrow @14:30 #Work")
        XCTAssertEqual(parsed.title,"Prepare brief"); XCTAssertEqual(parsed.tags,["Work"])
        XCTAssertEqual(Calendar.current.component(.hour,from:try XCTUnwrap(parsed.date)),14)
        let today = Calendar.current.startOfDay(for:.now)
        let tomorrow = Calendar.current.date(byAdding:.day,value:1,to:today)!
        let event = Item(kind:.event,title:"All day",date:today,end:tomorrow,allDay:true)
        XCTAssertTrue(event.happens(on:today)); XCTAssertFalse(event.happens(on:tomorrow))
        let habit = Item(kind:.habit,title:"Weekly",date:today,repeatRule:.weekly)
        XCTAssertFalse(habit.happens(on:tomorrow))
        XCTAssertTrue(habit.happens(on:Calendar.current.date(byAdding:.day,value:7,to:today)!))
    }
    @MainActor func testNativeRoundTripsKeepOneItemAndItsLinks() async throws {
        let apple = TestApple(); let url = try folder()
        let p = Planner(demo:true,directory:url,appleService:apple, appleServices: AppleService.allCases,examples:false)
        await p.connect(.calendar); await p.connect(.reminders); await p.finishRefresh()
        let note = Item(kind:.note,title:"Kickoff notes")
        XCTAssertTrue(p.save(note,original:nil,destination:nil))
        let collection = Item(kind: .collection, title: "Launch", columns: ["Room"])
        XCTAssertTrue(p.save(collection, original: nil, destination: nil))
        let start = Date(), end = start.addingTimeInterval(3600)
        let event = Item(kind:.event,title:"Kickoff",date:start,end:end,timeZone:"America/Los_Angeles",notificationMinutes:15,links:[note.id],collectionID:collection.id,properties:["Room":"Atrium"])
        XCTAssertTrue(p.save(event,original:nil,destination:p.destination(for:.event))); await p.finishRefresh()
        XCTAssertEqual(apple.records.first?.notificationMinutes,15)
        apple.records[0].title = "Moved meeting"; apple.records[0].date = end; apple.records[0].end = end.addingTimeInterval(3600)
        p.refresh(); await p.finishRefresh()
        let moved = try XCTUnwrap(p.active.first { $0.kind == .event })
        XCTAssertEqual(moved.id,event.id); XCTAssertEqual(moved.links,[note.id]); XCTAssertEqual(moved.date,end)
        let task = Item(kind:.task,title:"Reply"); _ = try apple.save(task,previous:nil,destination:"reminders")
        p.refresh(); await p.finishRefresh()
        p.toggle(try XCTUnwrap(p.active.first { $0.kind == .task })); await p.finishRefresh()
        XCTAssertTrue(apple.records.first(where:{ $0.kind == .task })!.completed)
        let i = apple.records.firstIndex(where:{ $0.kind == .task })!
        apple.records[i].completed = false
        let reopened = Planner(demo:true,directory:url,appleService:apple, appleServices: AppleService.allCases,examples:false)
        await reopened.finishRefresh()
        XCTAssertEqual(reopened.active.filter { $0.kind == .task }.count,1)
        XCTAssertFalse(reopened.active.first(where:{ $0.kind == .task })!.completed)
        XCTAssertEqual(reopened.active.first(where:{ $0.kind == .event })!.links,[note.id])
        reopened.navigate(.collection(collection.id))
        XCTAssertEqual(reopened.visible.map(\.id), [event.id])
        XCTAssertEqual(reopened.visible.first?.properties?["Room"], "Atrium")
        reopened.toggleSource("events",service:.calendar); await reopened.finishRefresh()
        XCTAssertFalse(reopened.active.contains { $0.kind == .event })
    }
    @MainActor func testMCPAndUIShareWritesSearchAndUndo() async throws {
        let p = Planner(demo:true,directory:try folder(),examples:false)
        let mcp = PlannerMCP(planner:p)
        let request: [String:Any] = ["id":1,"method":"tools/call","params":["name":"create_item","arguments":["kind":"note","title":"Agenda","body":"Prepare"]]]
        let response = await mcp.handle(request)
        XCTAssertNil((response?["result"] as? [String:Any])?["isError"])
        XCTAssertEqual(p.active.first?.title,"Agenda")
        let old = p.active[0]; var next = old; next.title = "Updated"
        XCTAssertTrue(p.save(next,original:old,destination:nil)); p.undoEdit()
        XCTAssertEqual(p.active.first?.title,"Agenda")
        p.undoEdit(); XCTAssertTrue(p.active.isEmpty)
    }
}

@MainActor class TestApple: AppleServing {
    var records: [Item] = []
    var hideRemindersFromList = false
    func authorized(_ service: AppleService) -> Bool { true }
    func request(_ service: AppleService) async throws -> Bool { true }
    func lists(_ service: AppleService) -> [SourceList] { [SourceList(id:preferred(service)!,title:service.rawValue,account:"Test",writable:true)] }
    func preferred(_ service: AppleService) -> String? { service == .calendar ? "events" : "reminders" }
    func load(events: Set<String>, reminders: Set<String>, focus: Date) async -> [Item] {
        records.filter { events.union(reminders).contains($0.apple!.calendarID) && !(hideRemindersFromList && $0.kind == .task) }
    }
    func reminder(withIdentifier identifier: String) -> Item? { records.first { $0.kind == .task && $0.apple?.identifier == identifier } }
    func save(_ edit: Item, previous: Item?, destination: String) throws -> Item {
        var record = edit
        record.apple = previous?.apple ?? AppleRef(identifier:UUID().uuidString,external:UUID().uuidString,calendarID:destination)
        records.removeAll { $0.apple == record.apple }
        record.id = UUID() // EventKit's projected identity differs from a locally created item's ID.
        record.links = []; record.tags = []
        record.collectionID = nil; record.properties = nil
        records.append(record)
        var result = edit; result.apple = record.apple; return result
    }
    func remove(_ item: Item) throws { records.removeAll { $0.apple == item.apple } }
}

extension PlannerTests {
    @MainActor func testObsidianTwoWayAndConflict() async throws {
        let vault = try folder(), note = vault.appendingPathComponent("Agenda.md")
        try "Original".write(to:note,atomically:true,encoding:.utf8)
        let planner = Planner(demo:true,directory:try folder(),examples:false)
        let service = Connector.obsidian
        planner.defaults.set(true,forKey:"connection.write.Obsidian")
        _ = try await ConnectorSync.synchronize(service,scope:vault.path,planner:planner)
        let old = try XCTUnwrap(planner.active.first); var edit = old; edit.body = "From LifeOS"
        XCTAssertTrue(planner.save(edit,original:old,destination:nil))
        _ = try await ConnectorSync.synchronize(service,scope:vault.path,planner:planner)
        XCTAssertEqual(try String(contentsOf:note,encoding:.utf8),"From LifeOS")
        try "From vault".write(to:note,atomically:true,encoding:.utf8)
        _ = try await ConnectorSync.synchronize(service,scope:vault.path,planner:planner)
        XCTAssertEqual(planner.active.count,1)
        let synced = try XCTUnwrap(planner.active.first); XCTAssertEqual(synced.body,"From vault")
        var local = synced; local.body = "Local pending"
        XCTAssertTrue(planner.save(local,original:synced,destination:nil))
        try "Remote pending".write(to:note,atomically:true,encoding:.utf8)
        do { _ = try await ConnectorSync.synchronize(service,scope:vault.path,planner:planner); XCTFail("Expected a conflict.") } catch {}
        XCTAssertEqual(planner.active.first?.body,"Local pending")
        XCTAssertEqual(try String(contentsOf:note,encoding:.utf8),"Remote pending")
    }
    func testCSVPreviewAndReimportIdentity() throws {
        let item = Item(kind:.note,title:"One, two",body:"Line 1\n\"Quoted\"")
        let table = Transfer.rows(Transfer.csv([item]))
        let mapping = Dictionary(uniqueKeysWithValues:table[0].enumerated().map { ($0.element,$0.offset) })
        let result = Transfer.records(rows:table,mapping:mapping,source:"notes.csv")
        XCTAssertEqual(result.first?.body,item.body); XCTAssertEqual(result.first?.title,item.title)
        XCTAssertEqual(result.first?.id,Transfer.records(rows:table,mapping:mapping,source:"notes.csv").first?.id)
    }
    @MainActor func testSavedViewAndCollectionSurviveRelaunch() throws {
        let dir = try folder(); let planner = Planner(demo:true,directory:dir,examples:false)
        let list = Item(kind:.collection,title:"Books",columns:["Author"])
        XCTAssertTrue(planner.save(list,original:nil,destination:nil))
        let book = Item(kind:.note,title:"Designing Data-Intensive Applications",collectionID:list.id,properties:["Author":"Martin Kleppmann"])
        XCTAssertTrue(planner.save(book,original:nil,destination:nil))
        planner.navigate(.collection(list.id)); planner.search = "Data"; planner.saveView(name:"Data books")
        let next = Planner(demo:true,directory:dir,examples:false); let view = try XCTUnwrap(next.savedViews.first)
        next.navigate(.saved(view.id)); XCTAssertEqual(next.visible.map(\.id),[book.id])
    }
}

extension PlannerTests {
    func testFreeTimeHonorsDeadlinesAndHalfOpenBoundaries() throws {
        var cal = Calendar(identifier:.gregorian); cal.timeZone = TimeZone(identifier:"America/Los_Angeles")!
        let day = cal.date(from:DateComponents(year:2027,month:3,day:14))!
        func at(_ hour:Int, _ minute:Int = 0) -> Date { cal.date(bySettingHour:hour,minute:minute,second:0,of:day)! }
        let due = Item(kind:.task,title:"Lesson",date:day,allDay:true)
        XCTAssertEqual(FreeTime.deadline(for:due,calendar:cal), cal.date(byAdding:.day,value:1,to:day))
        let busy = Item(kind:.event,title:"Meeting",date:at(9),end:at(10))
        let free = Item(kind:.event,title:"Available",date:at(10),end:at(11),availableDuringEvent:true)
        let slots = FreeTime.slots(on:day,minutes:45,now:at(8,15),deadline:at(10,45),events:[busy,free],excluding:nil,calendar:cal)
        XCTAssertEqual(slots.map(\.start),[at(8,15),at(10)])
        let allDay = Item(kind:.event,title:"Away",date:day,end:cal.date(byAdding:.day,value:1,to:day),allDay:true)
        XCTAssertTrue(FreeTime.slots(on:day,minutes:15,now:day,deadline:nil,events:[allDay],excluding:nil,calendar:cal).isEmpty)
    }

    @MainActor func testBookAndMoveAWorkBlockWithoutWritingTheReminder() async throws {
        let service = TestApple(), dir = try folder()
        let planner = Planner(demo:true,directory:dir,appleService:service, appleServices: AppleService.allCases,examples:false)
        await planner.connect(.calendar); await planner.connect(.reminders); await planner.finishRefresh()
        let today = Calendar.current.startOfDay(for:.now)
        let day = Calendar.current.date(byAdding:.day,value:2,to:today)!
        let start = Calendar.current.date(bySettingHour:10,minute:0,second:0,of:day)!
        let due = start.addingTimeInterval(4*3600)
        let task = Item(kind:.task,title:"Study",date:due)
        XCTAssertTrue(planner.save(task,original:nil,destination:"reminders")); await planner.finishRefresh()
        let reminder = try XCTUnwrap(service.records.first { $0.kind == .task })
        let request = ScheduleRequest(taskID:task.id,reviewDate:day)
        try await planner.book(request,slot:DateInterval(start:start,duration:2700),allowAfterDue:false); await planner.finishRefresh()
        let first = try XCTUnwrap(planner.upcomingBlock(for:task.id))
        XCTAssertEqual(first.links,[task.id]); XCTAssertEqual(first.apple?.calendarID,"events")
        XCTAssertFalse(planner.reviewItems(on:day).contains { $0.id == task.id })
        let later = start.addingTimeInterval(3600)
        try await planner.book(request,slot:DateInterval(start:later,duration:2700),allowAfterDue:false); await planner.finishRefresh()
        XCTAssertEqual(planner.upcomingBlock(for:task.id)?.id,first.id)
        XCTAssertEqual(planner.upcomingBlock(for:task.id)?.date,later)
        XCTAssertEqual(service.records.filter { $0.kind == .event }.count,1)
        XCTAssertEqual(service.records.first { $0.kind == .task },reminder)
        _ = try service.save(Item(kind:.event,title:"New meeting",date:start,end:start.addingTimeInterval(3600)),previous:nil,destination:"events")
        do { try await planner.book(request,slot:DateInterval(start:start,duration:2700),allowAfterDue:false); XCTFail("Expected conflict") } catch {}
        XCTAssertEqual(planner.upcomingBlock(for:task.id)?.date,later)
        do { try await planner.book(request,slot:DateInterval(start:due,duration:2700),allowAfterDue:false); XCTFail("Expected deadline check") } catch {}
    }

    @MainActor func testCaptureInboxAndDailyReviewPersistWithoutChangingAppleFields() async throws {
        let service = TestApple(), dir = try folder()
        let planner = Planner(demo:true,directory:dir,appleService:service, appleServices: AppleService.allCases,examples:false)
        await planner.connect(.reminders)
        defer { planner.setCaptureList(nil) }
        planner.setCaptureList("reminders")
        let due = Date.now.addingTimeInterval(10*86400)
        let task = Item(kind:.task,title:"Siri capture",date:due)
        XCTAssertTrue(planner.save(task,original:nil,destination:"reminders")); await planner.finishRefresh()
        let original = service.records[0]
        XCTAssertTrue(planner.reviewItems(on:.now).contains { $0.id == task.id })
        try planner.markInbox(task.id,included:true,reviewedOn:.now)
        XCTAssertFalse(planner.reviewItems(on:.now).contains { $0.id == task.id })
        planner.navigate(.inbox); XCTAssertTrue(planner.visible.contains { $0.id == task.id })
        XCTAssertEqual(service.records[0],original)
        let next = Planner(demo:true,directory:dir,appleService:service, appleServices: AppleService.allCases,examples:false); await next.finishRefresh()
        XCTAssertEqual(next.captureListID,"reminders"); XCTAssertNotNil(next.lastRefresh["reminders"])
        XCTAssertFalse(next.reviewItems(on:.now).contains { $0.id == task.id })
        try next.markInbox(task.id,included:false); next.navigate(.inbox)
        XCTAssertTrue(next.visible.isEmpty)
    }

    func testRecoveredNoteComparisonReadsBothVersions() throws {
        let workspace = try Workspace(folder())
        let initial = try workspace.write(Item(kind:.note,title:"Draft",body:"Original"))
        var current = initial; current.body = "Current"; try workspace.write(current)
        var other = initial; other.body = "From another Mac"
        XCTAssertThrowsError(try workspace.write(other))
        XCTAssertThrowsError(try workspace.write(other))
        let recovered = try workspace.recoveredNotes()
        XCTAssertEqual(recovered.count,1)
        XCTAssertEqual(recovered.first?.item.body,"From another Mac")
        XCTAssertEqual(try workspace.read().first?.body,"Current")
    }
}

extension PlannerTests {
    func testTimeBudgetUsesEstimatesAndStopsAtTheNextBusyEvent() {
        let now = Date()
        let next = Item(kind:.event, title:"Review", date:now.addingTimeInterval(12*60+58), end:now.addingTimeInterval(3600))
        let free = Item(kind:.event, title:"Available", date:now, end:now.addingTimeInterval(300), availableDuringEvent:true)
        let quick = Item(kind:.task, title:"Reply", estimatedMinutes:10)
        let due = Item(kind:.task, title:"Send brief", date:now, estimatedMinutes:12)
        let active = Item(kind:.task, title:"Continue draft", estimatedMinutes:5, state:.active)
        let rows = [next, free, quick, due, active,
                    Item(kind:.task,title:"Long", estimatedMinutes:13),
                    Item(kind:.task,title:"Waiting", estimatedMinutes:2,state:.waiting),
                    Item(kind:.task,title:"Done",completed:true,estimatedMinutes:1),
                    Item(kind:.task,title:"Deleted",estimatedMinutes:1,deleted:true),
                    Item(kind:.task,title:"No estimate"), Item(kind:.note,title:"Note",estimatedMinutes:3),
                    Item(kind:.task,title:"Other",estimatedMinutes:5)]
        let gap = TimeBudget(items:rows, requested:20, now:now)
        XCTAssertEqual(gap.minutes,12)
        XCTAssertEqual(gap.nextEvent?.id,next.id)
        XCTAssertEqual(gap.suggestions.map(\.id),[due.id,active.id,rows.last!.id])
        XCTAssertTrue(TimeBudget(items:rows, requested:5, now:now).suggestions.allSatisfy { $0.estimatedMinutes! <= 5 })
    }

    func testMeetingEndingEarlyOnlyOverridesThatMeeting() {
        let now = Date()
        let meeting = Item(kind:.event,title:"Standup",date:now.addingTimeInterval(-600),end:now.addingTimeInterval(1200))
        let second = Item(kind:.event,title:"Follow-up",date:now,end:now.addingTimeInterval(1800))
        let later = Item(kind:.event,title:"Lunch",date:now.addingTimeInterval(600),end:now.addingTimeInterval(3600))
        let quick = Item(kind:.task,title:"File notes",estimatedMinutes:10)
        let rows = [meeting, second, later, quick]
        XCTAssertTrue(TimeBudget(items:rows,requested:20,now:now).suggestions.isEmpty)
        let one = TimeBudget(items:rows,requested:20,now:now,finishedEvents:[meeting.id])
        XCTAssertEqual(one.inProgress.map(\.id),[second.id])
        let both = TimeBudget(items:rows,requested:20,now:now,finishedEvents:[meeting.id,second.id])
        XCTAssertEqual(both.minutes,10); XCTAssertEqual(both.suggestions.map(\.id),[quick.id])
    }

    @MainActor func testEstimateSurvivesAppleRefreshWithoutWritingToReminders() async throws {
        let service = TestApple(), dir = try folder()
        let planner = Planner(demo:true,directory:dir,appleService:service, appleServices: AppleService.allCases,examples:false)
        await planner.connect(.reminders); await planner.finishRefresh()
        let task = Item(kind:.task,title:"Reply",date:Date.now.addingTimeInterval(3600))
        XCTAssertTrue(planner.save(task,original:nil,destination:"reminders")); await planner.finishRefresh()
        let original = service.records
        try planner.setEstimate(20,for:task.id)
        planner.refresh(); await planner.finishRefresh()
        XCTAssertEqual(planner.active.first?.estimatedMinutes,20)
        XCTAssertEqual(service.records,original)
        let reopened = Planner(demo:true,directory:dir,appleService:service, appleServices: AppleService.allCases,examples:false)
        await reopened.finishRefresh()
        XCTAssertEqual(reopened.active.first?.estimatedMinutes,20)
        try reopened.setEstimate(nil,for:task.id)
        XCTAssertNil(reopened.active.first?.estimatedMinutes)
    }

    @MainActor func testResumeNotePersistsLinksAndRecoversConcurrentChanges() throws {
        let dir = try folder(), planner = Planner(demo:true,directory:dir,examples:false)
        let task = Item(kind:.task,title:"Fix test",folder:"Work")
        XCTAssertTrue(planner.save(task,original:nil,destination:nil))
        let draft = planner.resumeDraft(for:"Work")
        XCTAssertThrowsError(try planner.saveResume(draft,text:"Read this",links:[],addresses:"file:///private/tmp"))
        try planner.saveResume(draft,text:"Start with the failing test",links:[task.id],addresses:"https://example.com/pr/4")
        let reopened = Planner(demo:true,directory:dir,examples:false)
        let saved = reopened.resumeDraft(for:"Work")
        XCTAssertEqual(saved.id,draft.id); XCTAssertEqual(saved.links,[task.id])
        XCTAssertEqual(saved.referenceURLs?.first?.absoluteString,"https://example.com/pr/4")
        XCTAssertTrue(reopened.resumeDraft(for:"Personal").body.isEmpty)
        reopened.navigate(.folder("Work")); XCTAssertEqual(reopened.visible.map(\.id),[task.id])
        XCTAssertThrowsError(try planner.saveResume(draft,text:"Stale draft",links:[],addresses:""))
        XCTAssertEqual(try planner.workspace?.recoveredNotes().first?.item.body,"Stale draft")
        try reopened.saveResume(saved,text:"",links:[],addresses:"")
        XCTAssertTrue(reopened.resumeDraft(for:"Work").deleted)
        try reopened.saveResume(reopened.resumeDraft(for:"Work"),text:"Next step",links:[],addresses:"")
        XCTAssertFalse(reopened.resumeDraft(for:"Work").deleted)
    }
}
