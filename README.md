# LifeOS

A personal native planner for macOS 26 or later. Today, Calendar, Inbox, tasks, habits, block notes, and collections share a three-pane workspace.

## Build and open

Run these commands from this checkout with Xcode installed.

```sh
Scripts/build-app.sh
mkdir -p ~/Applications
ditto build/Products.noindex/LifeOS.app ~/Applications/LifeOS.app
open ~/Applications/LifeOS.app
```

Release products are staged in `build/Products.noindex` so Spotlight can show the installed copy. To explore an isolated workspace with sample data, use `open -n ~/Applications/LifeOS.app --args --demo`.

## Connect your Apple apps

Open **Connections & settings** with **⌘,**. Grant Calendar and Reminders access separately. Select which calendars and reminder lists appear in LifeOS and choose a writable default for each. Each new event or task editor shows its destination. Edits to Apple-backed items are saved through EventKit. Read-only calendars are labeled in the interface. Calendar views fetch the year on either side of the month in focus.

In **Apple & iCloud**, turn on **Show tasks and habits in Apple Calendar** to publish to a dedicated **LifeOS Planner** calendar. Dated tasks show their deadlines. A task planned for a different day also gets an all-day entry on its planned day. Habits use their repeat schedule. Use **Sync now** to refresh the calendar and check the result shown below the switch.

Choose a dedicated LifeOS folder in iCloud Drive for notes, attachments, collections, links, and saved views. Existing workspace records move with you. Each item has its own versioned JSON file. Conflicts are preserved in **Recovered Edits**. Apple records continue to use their original account. To use the standard iCloud Drive/LifeOS folder from the command line, run `~/Applications/LifeOS.app/Contents/MacOS/LifeOS --use-icloud`.

After permissions are granted, **Check two-way sync using temporary lists** exercises real Calendar and Reminders writes through two EventKit clients and removes its temporary lists. Cross-device delivery can be checked by changing an item on another device signed into the same account.

## Working in LifeOS

- On **Today**, the timeline shows commitments and timed deadlines beside the task queue. Capture a task with Return. Drag it to a time to book its estimated duration (45 minutes if unset), or choose **Find time** on its row. Shortcuts in the queue include ↓ from capture, ↑/↓ between tasks, Return for details, and ⌘Return for Find time. Move a linked block to another opening or use **Undo** in the booking confirmation. On smaller windows, the right-sidebar button opens the queue over the timeline.
- On **Tasks**, type a title and press Return to add it to today. Choose **Schedule…** for another day, an optional time, or **No date**. Planning a task from its card preserves its original deadline. An empty Today shows one open task, giving first place to the most recent addition that day, then the nearest future deadline. Use **Plan for today** to include it in the day’s count. Completed tasks are grouped in a collapsed section on the Tasks list.
- Use **⌘K** to search or create items. Type `new event tomorrow at 10:00 Design review #Work` in the launcher to preview and open the event draft. Quick Add, the Inbox field and the menu bar understand dates and tags such as `Review brief on Friday at 3:15 pm #Work`. An undated Inbox entry stays unscheduled. An undated menu bar entry goes on today’s agenda. **⌃⌥Space** opens capture while another app is active.
- Select an unfinished task and choose **Find time** to reserve a linked Apple Calendar event. Moving the block preserves the task’s deadline. Slots default to 8 AM–8 PM local time, and you can show all hours or explicitly include time after a deadline.
- In the menu bar, choose **Find a task** and a time budget. LifeOS suggests up to three open tasks with estimates that fit before your next busy event. Set an estimate in task details or the task editor. If a meeting ends early, **I’m free now** ignores that meeting for the current suggestions.
- Open a project folder and choose **Pick up where I left off → Add next step** to save a short note, related planner items, and web links. It reappears at the top of that folder.
- Open **Today → Daily review** to complete unfinished work, move its work block, or leave it in Inbox. Inbox triage keeps the reminder’s original list and due date.
- In **Connections & settings → Apple & iCloud**, designate a reminder list for iPhone capture. Open reminders from that list appear in Inbox, including dated reminders. Settings show source refresh times and let you compare recovered note versions.
- Click an item to open its details. Double-click to edit. Drop a task on an hour to book it or on a month cell to choose a time. Drag an event to reschedule it, or drag a task between board columns to update its status.
- The sidebar opens Today, Calendar, Upcoming, Inbox, and Tasks directly. **Library** contains habits, notes, collections, Training & Nutrition, and projects. **More** contains events, favorites, analytics, and Trash. Import and export are in the sidebar’s **…** menu. Collections support named properties. Notes support blocks, mentions, attachments, and Markdown export.
- Right-click an open task and choose **Show in top bar**, or click the pin in its details. Its title stays in the LifeOS toolbar and the Mac menu bar, even after you relaunch LifeOS. Click the title in the LifeOS toolbar to reopen the task. A task’s Pomodoro temporarily shows that task, then restores your pin when the session ends.
- Choose **Pomodoro** at the top of Today or Tasks. Start a personal session or select an unfinished task to record time against it. The countdown continues when you close the main window and restores after relaunch. Pause, resume, or end it from the Pomodoro button, task details, or the menu bar. Task details show recorded focus time. Set focus and break lengths in **Connections & settings → Focus**.
- In the note editor, choose the sparkle beside a line to preview a rewrite, or **Summarize** to copy or insert a summary. Writing tools initially use Apple Intelligence on this Mac. To send the displayed text to another provider, select it and choose **Generate**.
- The **AI Assistant** sidebar (**⌘J**) uses Apple Intelligence or a configured API provider. Claude detects a saved LifeOS key and lists the Anthropic models available to that key. Choose a model in the chat footer or **Settings → Assistant**. Suggested edits can be reviewed individually. Agent mode applies supported planner actions. **Planner → Undo Planner Edit** reverses edits, moves to Trash and restores from the current session.
- Additional connections are configured individually. Google Calendar accepts a desktop OAuth client. Tasks from Todoist, TickTick, and Linear use service credentials, and Notion imports shared pages and their to-dos. Obsidian connects to a chosen vault, and Apple Notes uses macOS Automation permission. Choose a sync direction and use **Sync now** or opt into periodic sync.

## Training & Nutrition

Open **Library → Training & Nutrition** in the sidebar. In **Pantry → Add groceries**, scan with the Mac camera, choose a barcode photo, use a keyboard scanner, or enter a product by name. The app checks prior purchases and then Open Food Facts. Review the label details and choose a recipe ingredient for packaged products. Each purchase has its own quantity, storage location and optional printed date. Use **Save & add another** while unpacking groceries.

Ordinary UPCs and EANs identify products. Supported GS1 codes can also supply a use-by or best-before date. For other packages, type the date or choose **Read printed date from photo** and confirm one of the detected dates. The pantry sorts dated batches first and has filters for the next three days, past dates and used-up batches.

**Meals** ranks recipes by missing ingredients and then by ingredients nearing their printed date. Add personal recipes using names from the pantry. Check quantities for the portions you plan to cook and update remaining amounts after using them. Choose a missing ingredient to open a shopping task in the normal task editor. **Training** lets you draft a calendar event from a planned workout and keeps planned and completed sessions with activity, time, duration and notes in your LifeOS workspace.

Open **Training & Nutrition → Goals → Set targets** to choose daily amounts or upper limits for energy, macros, vitamins and minerals. Targets start blank and apply across days. Use **Log food** for portions eaten. Enter per-serving label values or load a pantry label and enter grams or milliliters to match its basis. Blank nutrient fields mean unreported. Progress shows how many entries reported each nutrient when data is incomplete. Select a log entry to edit or remove it. The **Micronutrients** section always shows calcium, iron, magnesium and vitamin D, plus any other vitamins or minerals with a target or reported intake. Choose **Week** to total the calendar week containing the selected date; the week follows the Mac’s calendar settings. Regular targets are shown at seven times the daily amount. Upper limits are checked one day at a time across reported days.

## Local MCP

Configure a standard-I/O MCP client with the absolute path to the installed `LifeOS.app/Contents/MacOS/LifeOS` as its command and `["--mcp"]` as its arguments. The server exposes search, daily agenda, item reads and edits, completion, linking, and session undo. It shares the app's workspace and selected Apple destinations. Use `--mcp --demo` for disposable data.

## Tests and widget

Run `Scripts/check-app.sh` on a Mac with a graphical login to run the test suite, build a signed debug bundle, exercise the native window and menu bar, run the MCP client against that bundle, and type-check the optional widget. The script uses disposable workspaces and writes screenshots under `build/checks`. For a separate live EventKit check, run the installed LifeOS executable with `--check-apple` after granting Calendar and Reminders access.

The optional Today widget uses WidgetKit and a shared App Group. To include it, set `LIFEOS_APP_GROUP` to the group authorized for both bundle IDs and `LIFEOS_SIGN_IDENTITY` to the matching signing identity before building. The widget reads a daily snapshot and opens items in LifeOS. The default personal build uses ad-hoc signing.
