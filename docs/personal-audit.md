# LifeOS audit for personal use

December 11, 2026 · [Implementation plan](../PLAN.md)

> This is the pre-fix audit. The [implementation status](../PLAN.md#implementation-status) tracks subsequent changes and remaining checks. Line numbers below refer to the audited working tree.

**The most consequential gaps are partial task saves, handling of missing sync records and recovery of phone data.** LifeOS already covers most of a personal day. The next investment should be making the results dependable across screens and devices.

## What was checked

Reviewed the current Mac Swift package, iOS app and extensions, shared task files, list service, build scripts, test suites and both READMEs. Ran local checks with synthetic records, inspected Mac demo windows and sampled the stalled Personal simulator app. Used the working tree on `main` at `4e13ab9`, Xcode 27.2 and iOS 27.0 simulators. This is a product and engineering audit. No personal journal, live accounts, real HealthKit readings or production calendars were required.

### High-priority findings

| Finding | Evidence and impact | Action |
| --- | --- | --- |
| **A single Save can apply half an edit** | [PhoneTaskEditor](../iOS/LifeOS/TaskBoard.swift#L265) writes the estimate, moves the task and then submits details using the original revision. [The file writer](../Sources/LifeOS/WorkspaceTaskFile.swift#L113) correctly rejects the stale second write. Start focus from that editor can also dismiss without saving the edited task details. | 1B. Keep the revision guard and combine the changes. |
| **Missing can mean deleted** | [Reminders reconciliation](../Sources/LifeOS/TaskReminderBridge.swift#L286) interprets a missing previously seen ID as deletion. Records without decodable metadata are omitted before reconciliation. An empty successful fetch can therefore move unchanged local tasks to deleted state. The JSON file remains on disk with a deletion flag. | 1C, 2C. Preserve the last good state and quarantine ambiguous disappearances. |
| **A phone backup cannot be reconstructed from the Mac archive** | [JournalData](../iOS/LifeOS/Journal.swift#L266) keeps food, weights, training, pantry, reminders and focus together. Its protected atomic write and refusal to overwrite unreadable data are good safeguards. There is no in-app journal export and restore flow. [Mac archives](../Sources/LifeOS/Workspace.swift#L129) contain items and attachments. Mac focus and ordering live in defaults. | 1C, 1D. Test recovery before any schema change. |
| **The same task can have two estimates and positions** | [TaskMirror](../Sources/LifeOS/TaskReminderBridge.swift#L5) carries title, due date, all-day flag, completion, planning and deletion. [Mac ranks](../Sources/LifeOS/Planner.swift#L30) and [phone order and estimates](../iOS/LifeOS/PlanHub.swift#L171) are separate. A phone can show the default 25 min on a Mac task estimated at 45 min. New mirrored records also lack the Mac list. | 2A, 2B. Migrate fields explicitly and show duration separately. |
| **Fresh local data can mask a failed sync** | [The bridge](../Sources/LifeOS/TaskReminderBridge.swift#L232) catches errors into a status string. [PhoneTasks](../iOS/LifeOS/TaskBoard.swift#L41) can still load a local snapshot and clear its issue. [Break eligibility](../iOS/LifeOS/ScreenTimePage.swift#L99) and [Lock Screen counts](../iOS/LifeOS/TodaySurface.swift#L48) use board readiness and issue. A remote completion gets the receiving device's timestamp, which can change the day credited. | 2C, 2D. Propagate sync state and actual completion time. |
| **Starting a break waited on notifications** | During a Personal UI test, a one-second sample found all 885 samples of the observed call path waiting for a synchronous reply in [removePendingNotificationRequests](../iOS/LifeOS/ScreenTimePage.swift#L184). The UI test waited over 60 seconds for idle. The simulator also timed out reading notification settings. Real phone frequency is unknown. | 1E. Make alert delivery independent of starting a break. |
| **A partially saved calendar change is possible** | [AgendaService.save](../iOS/LifeOS/AgendaServices.swift#L78) checks availability and reuses an event marker. It then saves to Calendar before persisting the journal. A failed journal write can leave the old app state and a changed event. The audit found this risk in code. No duplicate was observed. | 4A. Record pending intent before publishing, then reconcile by ID. |

### Reproduction notes

These are results from a standalone Swift probe compiled against the current `PlanningLane.swift`, `WorkspaceTaskFile.swift` and `TaskReminderBridge.swift`. It used two disposable workspace folders, isolated defaults and an in-memory dictionary for Reminders. The exercise covers the file and merge logic. It does not measure iCloud delivery.

1. Create a Backlog task named “Before” in Work with a 45-minute estimate. Reconcile Mac → dictionary → phone. The phone record has an empty folder and no estimated minutes.
2. Read the phone row once. Call `.move(.today)` followed by `.details("After", date, false)` on that same row, exactly as the editor does. The second write reports “This task changed on another device.” Reopening gives “Before” in Today with no date.
3. Reconcile both sides again. Supply an empty dictionary for the next successful Mac reconciliation. The Mac JSON now has `deleted = true`. A failed or nil fetch is a different case. No evidence was found that this happened to real user records.

## Coverage and product decisions

| Area | Keep | Close the gap |
| --- | --- | --- |
| Mac Home, board and search | Keyboard capture, board lanes, matrix, list search, task inspector and resizable layouts | The demo showed “Pick a trail for Saturday” in both Task queue and Backlog. [Queue grouping](../Sources/LifeOS/DayPlanning.swift#L126) includes remaining work. [Home](../Sources/LifeOS/WorkspaceHome.swift#L11) lists backlog again. In the narrow demo, list names and Integrations truncate while Share retains space. Prioritize Today and list identity. |
| Focus and reports | Floating Pomodoro, breaks, menu bar, elapsed mode, analytics and CSV | [Mac](../Sources/LifeOS/FocusTimer.swift#L112) defaults to Pomodoro. [Phone](../iOS/LifeOS/Journal.swift#L298) retains only the latest 60 finished sessions and stores title without task ID. Preserve stable IDs and history for weekly review. Avoid global totals until deduplication exists. |
| Planning and recurrence | Shared [lane rules](../Sources/LifeOS/PlanningLane.swift), separate plan and deadline, stable Mac repeat IDs | [Recurrence](../Sources/LifeOS/Planner.swift#L293) is generated on Mac after a completed record is read. The phone can wait for the next occurrence. [Phone agenda](../iOS/LifeOS/PlanHub.swift#L324) handles lane membership only for today. [Morning reminders](../iOS/LifeOS/AgendaServices.swift#L144) prefer the deadline when one exists. A task planned earlier can disappear from the digest. |
| iPhone Today | [Task and workout actions](../iOS/LifeOS/LifeHome.swift#L20), score details, food shortcuts and budget | Score strip and brief precede the next action. The [brief](../iOS/LifeOS/Performance.swift#L880) repeats several readings that appear elsewhere. Prioritize the active timer or next commitment and let detail expand. |
| Food, pantry and weight | Fractional servings, label-only packages, recipes, repeat with undo, screenshot orders, expiration dates, partial nutrition and offline catalog | [Week bars](../iOS/LifeOS/DayComponents.swift#L10) retain the known subtotal without a visual partial flag. [Health trends](../iOS/LifeOS/HealthTrends.swift#L229) prefer Apple dietary data on overlapping days while Food uses journal entries. Explain sources and retain unknowns. |
| Training and Health | Read-only HealthKit, missing-data handling, provisional scores, matching, retained sessions and reviewable weekly targets | [Training preview](../iOS/LifeOS/FitnessHub.swift#L670) checks retained blocks. Individual scheduling also checks external events. Reuse the busy check and show what a replan removes. “Review and adapt next week” can replace future eligible program sessions beyond one week. Make the horizon explicit. |
| Shield, reminders and widgets | Personal timers and full Screen Time policy are separate. Widget and Live Activity share a snapshot. | A removed required task can leave a break blocked. Explain how to restore the task. [Widget saves](../iOS/LifeOS/TodaySurface.swift#L53) can fail without surfacing an error. Show stale state and distinguish queued alerts from delivered ones. |
| Notes, AI and MCP | Local review, source excerpts, optional provider context and undo for supported edits | [Mac chat](../Sources/LifeOS/Assistant.swift#L239) defaults to Today context, [phone coach](../iOS/LifeOS/Coach.swift#L209) starts with sharing off. Keep the provider and scope visible. Treat agent edits separately from suggestions. Verify manual paths with no cloud key. |
| Connectors, accounts and server | Existing provider adapters, local fixture tests, [shared list service](../Server/lifeos.py), conflict copies and signed outbound webhooks | Fourteen connector types add maintenance. The [list server](../Sources/LifeOS/SharedLists.swift#L203) is a separate Mac sync path. Shared and provider-owned tasks are excluded by the Reminders projection. Show task provenance and sync eligibility. Keep unused tools out of the primary workflow. |
| Reliability and scale | Coordinated files, conflict copies, protected journal writes and multi-device tests | [Mac reads](../Sources/LifeOS/Workspace.swift#L43) can fail as a batch on one bad JSON file. The recovered-edit viewer filters to notes. Repeated directory scans, whole-journal encoding and all-workout queries need profiling on a year's data. Performance remains unmeasured. |
| Build and maintenance | SwiftPM, shared Xcode schemes, scripted Mac packaging and demo checks | Before this audit there were 78 changed tracked files and 21 untracked files, including 19 source, server and test files plus two Xcode user files. [The build script](../Scripts/build-app.sh#L11) depends on the untracked server. A clean checkout of the recorded revision will differ from the tested workspace. The root README describes board-first launch and Drive pairing while [the app opens Home](../Sources/LifeOS/App.swift#L38) and phone settings recommend Reminders. |

## Verification record

| Check | Result |
| --- | --- |
| Mac package | 103 tests passed, including workspace archives, task merges, recurrence, calendar publication, local list service and fixture-based connector coverage. |
| Mac native UI | Original script stopped at [WindowCheck.swift line 124](../Sources/LifeOS/WindowCheck.swift#L124) looking for “30m”. The UI displayed “30 min”. Changing only that test string in a disposable copy passed the full script, including native windows and on-device generation. The [existing control ID](../Sources/LifeOS/TaskMetadata.swift#L125) is a better long-term selector. |
| MCP | Standalone demo passed initialization, discovery, all eight tools and invalid inputs. |
| iOS full build, unit tests | 35 passed. [Calendar publish and move](../iOS/LifeOSTests/FoodScanTests.swift#L406) skipped because a local simulator calendar with full access was unavailable. The passing tests include serving sizes, journal migration, image recognition, trends, policy and widget snapshots. |
| iOS full build, UI tests | 13 passed. The [Health access test](../iOS/LifeOSUITests/JournalFlowTests.swift#L365) timed out in XCTest's permission reset before app launch. This does not establish a HealthKit defect. |
| iOS Personal, UI tests | Focus pause, relaunch and completion passed. [Notification settings and break relaunch](../iOS/LifeOSPersonalUITests/PersonalBreakTests.swift#L27) did not pass. The notification status check timed out before Live Activity controls. The stalled break test was stopped after sampling. |

**Retries** — The isolated Health test hit the same permission reset timeout. After a restart of the disposable Personal simulator the notification test exited unexpectedly and the break test again waited at least 60 seconds for the UI to become idle. I stopped that retry and removed the temporary simulator. The notification and break paths still need a phone check.

**Limits** — These checks exercised the current development builds. They did not validate a signed upgrade, real-device iCloud propagation, Apple Health data quality, camera behavior, background shield enforcement or live third-party sign-in. No app code or installed personal build was changed for this audit.

## Post-fix verification

These results were collected during implementation on December 11. The tests used sample data and local workspaces throughout.

| Check | Observed result |
| --- | --- |
| Mac | 108 tests passed. Native demo checks passed with 39 screenshots. MCP initialized, discovered tools and passed checks for all eight tools and invalid input. A menu break check failed on an earlier run and passed twice after switching to the control identifier first and waiting for the actual phase change. |
| Shared tasks | An in-memory remote and disposable workspaces covered combined edits, stale revisions, independent offline edits, legacy overrides across multiple syncs, confirmed deletion and review after a missing fetch. This does not measure real iCloud transport. |
| iOS full scheme | All 38 unit tests passed with Calendar access on a disposable simulator. The interrupted reschedule test recovered twice against a single local event. Backup tests included incorrect passwords, altered ciphertext, a second restore, focus history and fractional portions. |
| iOS full scheme UI | Five focused tests passed across Home and board relaunch, serving-first entry, training and settings, Screen Time and large-text navigation. The earlier Health permission reset failure remains unverified. |
| iOS Personal | Focus completion, break persistence and Live Activity controls passed. The notification permission check timed out. Settings showed a retry action and timers remained usable. |

Re-run with [the local verification script](../Scripts/check-personal.sh). The script includes the live permission tests so timeouts remain visible. The on-device checks below are still outstanding.

## Device checklist

Use test records with distinct names. Capture a restorable copy before touching real records. Record build, scheme, OS, last sync and outcome. Keep private values out of logs.

- [ ] **Two devices** — Confirm a native task round trip, simultaneous edits, paused sync, removing and re-pairing a test list, a recurring completion with Mac asleep and a completion across midnight. Inspect the menu bar, Home, phone Today, widget and break eligibility.
- [ ] **Calendar** — Publish and reschedule one test workout around an existing meeting. Revoke access, retry after granting it again and confirm there is exactly one marked event. Remove the test event.
- [ ] **Health and food** — Check real permission prompts, missing readings, watch workout matching, barcode focus in ordinary light, a label with fractional servings and an order screenshot with unknown nutrition. Compare the journal and Lock Screen after undo.
- [ ] **Breaks and alerts** — Test notifications denied, delayed and allowed. Start a five-minute break, lock the phone, relaunch, and check elapsed time, cooldown and midnight. For the full build only, verify chosen-app access and relocking with LifeOS closed.
- [ ] **Privacy and integrations** — With sharing off, confirm ordinary actions stay local except explicitly selected lookups and sync. For each enabled provider, check read, preview, one reversible write if used, disconnect and stale-data state. Keep unused providers disabled.
- [ ] **Upgrade and recovery** — Upgrade over an existing install with the same bundle ID. Restore snapshots to disposable destinations. Compare record counts and attachments, confirm no duplicate calendar actions and verify recovery after an interrupted restore.
