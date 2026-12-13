# LifeOS personal completion plan

December 11, 2026 · One person, one Mac, one iPhone

**Done means I can plan my day on the Mac, carry it on my phone, and trust what happened when I come back.** If either device is offline, I can still work. When something fails, I can see what changed, recover my data, and continue without opening Xcode or editing JSON.

The [audit and test evidence](docs/personal-audit.md) explains why the first work is on saving, recovery and sync. The boxes track fully implemented work. The table below identifies what is already usable in partially completed sections.

## Implementation status

| Area | In this working tree | Still to verify or build |
| --- | --- | --- |
| Saving and recovery | One revision per phone task edit, save before focus, encrypted phone backup, protected journal snapshots, Mac archive with priorities, focus and recovered edits. Both restores preview changes and pause Reminders. | Signed update over existing data, recovery from individual unreadable files, and a complete preferences inventory. The Mac archive remains unencrypted. |
| Task sync | Versioned metadata, migration of phone estimates and order, explicit deletions, local and remote conflict choices, stale review checks and sync error propagation. Existing pairings pause for upgrade. | Live iCloud metadata round trip, conflicting legacy order, keep-both action, re-pairing and per-task delivery status. |
| Daily use | Mac queue and gap suggestion, task review menu, phone focus and training first, seven-day phone totals, planned days in the agenda, partial calorie labels and food source notes. | One evening review across categories, comparing estimates with actuals, next-week priorities and additional accessibility checks. |
| Training and alerts | Pending Calendar change recovery, conflict checks at preview and save, fueling review flag, widget write warnings, and break timers independent of alert delivery. | Device checks for Calendar, alerts, Health, camera, widgets and live sync. Notification access timed out on the simulator. |
| Verification | Local source checkpoint, independent Mac checks, and [one command for both schemes](Scripts/check-personal.sh). | Review pre-existing changes for a reproducible commit, profile a large history and exercise the real-week checklist. |

**Upgrade order** — Export the Mac workspace, update both apps, save the encrypted iPhone copy, then reconnect Reminders on Mac and phone. Use a disposable task for the first round trip. Keep both backups until the [device checks](docs/personal-audit.md#device-checklist) pass.

## The day this should support

| Moment | What I should be able to do |
| --- | --- |
| Morning | See the next commitment, the first task that fits, and training for the day. Understand whether the phone has the latest plan. |
| At my desk | Capture a task from anywhere, turn a note into a follow-up, put it in the right list, estimate it and start a Pomodoro in one click. |
| Away from my desk | See the same ordered Today tasks, edit one offline, log a serving or repeat a meal, and check the next workout from the Lock Screen. |
| When plans change | Move a workout around meetings, see what else needs updating, and finish a task once. Keep a planned day separate from its deadline. |
| Evening | See completed work, focused time by device, training and food coverage. Decide what to carry, defer or drop. |
| Weekly | Review time estimates against actual focus, missed sessions and incomplete logs, then choose next week's priorities. |

## Product decisions

- **Mac owns planning depth.** Keep the board, calendar, fast capture, notes, focus panel, menu bar and reports. Home should answer “what next?” without repeating the backlog.
- **iPhone owns the journal.** Keep serving-first food capture, pantry, training, HealthKit insights, weight, reminders, breaks and Lock Screen access. Leave raw health and food records on the phone by default. A published calendar event can provide workout context on Mac.
- **One shared Today list.** Keep iCloud Reminders as the default transport for native tasks. Preserve the existing Drive option for linked workspaces. Give each task one active sync route and preview any migration before switching. Keep Apple Calendar responsible for appointments and published blocks.
- **Separate duration from estimate.** A 45-minute task can use a 25-minute Pomodoro. Show both when they differ. Keep live timers local initially. Label device-specific totals and add handoff only if real use calls for it.
- **Personal by default.** Use the Personal scheme as the baseline for testing. It offers voluntary break timers. Keep the full scheme available for actual app shielding if enabled on the phone. Preserve configured integrations and existing records. Move unused sharing, accounts, webhooks and connectors into Advanced. Defer public distribution, team features, billing, a hosted backend and new platforms.

## 1. Make edits and updates safe

Start here. Complete these before installing a migration on the everyday devices.

- [ ] **1A · Make the current version reproducible.** Inventory the local changes, include required source, test and server files in a reviewed checkpoint, and exclude Xcode user state. Fix the native window check using the existing estimate control identifier. Run Mac unit, window and MCP checks separately so one failure cannot hide another. Add one local verification command for both iOS schemes and retain the last known good builds.
- [x] **1B · Fix task editing first.** Introduce a single task edit carrying title, lane, due date, all-day flag and estimate. Validate one revision, patch the current document once, retain unrelated fields and report success explicitly. Save before starting focus from the editor. On failure keep the form and draft visible. Keep the old phone estimate as a fallback during migration.
- [ ] **1C · Build a restore path.** Add a versioned iPhone backup with journal, local task files, focus history, relevant preferences and an integrity check. Keep rotating protected local snapshots and offer a user-selected encrypted off-device copy. Extend Mac recovery to include focus history, ordering and task conflicts alongside the existing workspace archive. Exclude keys, permission tokens and raw HealthKit samples. Show last successful backup and contents.
- [ ] **1D · Protect upgrades.** Validate and preview a restore in a temporary location. Preserve originals and pause sync until the restored records have been compared. Reconnect provider records by stable ID. A malformed item should be isolated with a repair path. Suppress destructive sync when reads are incomplete.
- [ ] **1E · Decouple breaks from notifications.** Render and persist the break immediately. Schedule its optional alert off the UI path. If notification settings or scheduling stall, offer retry and preserve the timer, budget and cooldown. Test a nonresponding notification service.

**Exit test** — Change title, lane, deadline and estimate together and relaunch. All values persist with one revision. A stale edit changes nothing. Restore a populated journal and workspace to empty test locations twice. Counts, IDs, attachments, portions, pantry balances, weights, sessions and task order match, with no duplicate external writes. A corrupt backup leaves the current data untouched.

## 2. Make Today agree across devices

Depends on 1. Test with a synthetic list before connecting existing tasks.

- [ ] **2A · Define the shared fields.** Use UUID as identity. Sync title, list, planned day, lane, due day/time and time zone, estimate, Today rank, completion timestamp and deletion state. Preserve desktop-only notes, tags, files and subtasks. Distinguish a missing legacy field from an explicit clear. Keep existing recurring series Mac-generated initially and show when a successor is pending.
- [ ] **2B · Migrate without guessing.** Compare phone overrides with Mac values, preview differences and ask only for genuinely conflicting choices. Shadow-read the new payload first. Check round trips through EventKit before enabling new writes. If metadata is stripped or exceeds supported sizes, keep the old read path and surface the missing fields.
- [ ] **2C · Treat missing data as uncertain.** Keep a last-good snapshot. Quarantine missing or unparseable remote IDs until a deletion is confirmed. Carry explicit LifeOS deletions through a recoverable state. Support re-pairing a missing list or moved workspace after showing the differences. Resolve every conflict in-app with local, remote and keep-both choices.
- [ ] **2D · Expose sync status.** Separate local readiness from the last successful Reminders exchange. Surface pending edits, last check, conflicts, paused and offline states on both devices. Use the same state for Today, widgets and break eligibility. Never imply the other device has received an edit just because an EventKit save succeeded.
- [ ] **2E · Make setup repeatable.** Add a single connection checklist to Settings with the paired workspace, sync route, features available in this build and a round-trip test using a disposable task. Include the last backup and a clear repair action for each failed connection. Update both READMEs to match.

**Exit test** — Create a 45-minute Work task on Mac, put it first and see it first on iPhone. Edit it offline on iPhone while changing a different field on Mac. Reconnect and see one merged card. Repeat with competing renames, an empty fetch, a removed list, a deleted task, midnight and a time-zone change. No unconfirmed disappearance, duplicate successor or false “all done.” Record actual propagation time separately from the apps' polling intervals.

## 3. Make the daily screens actionable

Depends on the shared task meanings in 2A. Prototype against fixtures while sync is being hardened.

- [ ] **3A · Build one day summary.** Share the task selection and ordering rules in Swift. Integrate them with device-specific calendar, journal and health inputs. Use the same result for counts, queue, morning digest and Lock Screen. Distinguish planned, due, scheduled, completed and waiting. Mark unavailable sources.
- [x] **3B · Refine Mac Home.** Lead with active focus or the next task and time until the next commitment. Show only the next few Today rows with list and estimate. Put unscheduled backlog behind one count. Keep the board and shortcuts intact. Offer a short task that fits a gap without silently changing priorities.
- [ ] **3C · Refine iPhone Today.** Put Resume, Start or Add first, followed by the next session and compact food, recovery and break information. Collapse repeated score explanations into details. Keep scan, repeat a portion and add task within easy reach. Check small screens, large text, dark mode and VoiceOver.
- [ ] **3D · Close the day.** Add a short evening review of unfinished tasks with tomorrow, backlog, complete and leave choices. Preserve deadlines. Show overnight carryover explicitly. Include focus time, training status and incomplete meals, with no requirement to log everything.

**Exit test** — On both a quiet day and a day with meetings, training, overdue work and a partial meal, identify what to do next from the first screen. Start or resume in one action. A backlog item appears once. A planned task due Friday appears on Wednesday's agenda when planned for Wednesday. No task or due date changes without an explicit action.

## 4. Finish scheduling, training and logging

- [ ] **4A · Reconcile calendar writes.** Use a durable pending change and the existing event marker to recover if Calendar succeeds and journal persistence fails. Check external busy time during training preview and again on save. Show conflicts and replacement slots. Keep completed, in-progress, manually scheduled and published sessions intact.
- [ ] **4B · Keep food and training totals explainable.** Keep servings and fractions first, with grams or mL optional. Use the same completeness rules on Today, Food, charts and the widget. Identify Apple Health versus journal data on overlapping days. Flag previously accepted fueling targets for review after a workout moves. Keep estimates and missing readings labeled.
- [ ] **4C · Make breaks and alerts predictable.** Explain exactly which tasks remain before a break and how to recover if a task disappears. Separate voluntary timers from enforced shields. Show stale widget data and failed updates. Review notification timing, quiet hours, duplicate alerts and routes back to the right record.
- [ ] **4D · Keep automation optional.** Pin only integrations in use. Keep manual task capture, lookup of saved foods and scheduling usable offline. Show provider, selected context and proposed changes for cloud requests. Keep automatic edits opt-in, with an action history and undo where supported.

**Exit test** — Move a ride around a meeting and interrupt the save. Retry produces one event and one matching block. Log half a serving, repeat and undo it, then log an order with unknown calories. No surface claims an exact remaining budget for the incomplete day. Restart during a break and validate expiry, cooldown, midnight reset and the notification destination.

## 5. Prove it works for a real week

- [ ] Add a compact weekly review using existing analytics and fitness history. Compare planned and completed tasks, estimated and logged minutes, completed training and days with incomplete food data. Label device scope. Pick next week's priorities directly from review.
- [ ] Profile launch, scroll, task capture, journal saves, battery and sync with a year of synthetic records. Address measured stalls before changing storage technology. Keep diagnostics local and omit task titles, health values, photos, prompts and credentials.
- [ ] Run the [device checklist](docs/personal-audit.md#device-checklist) on the installed builds. Keep a seven-day log of missed actions, sync conflicts, duplicate reminders and any need for manual repair. Exercise a backup restore in isolation once.

**Finish line** — Seven consecutive days with no lost edits, unexplained task mismatches, duplicate calendar writes or manual file repair. Complete morning planning, focus, food logging, training review and evening carryover without opening developer tools. Verify that the next signed update retains existing records. Stop adding features once these checks hold.
