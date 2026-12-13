# LifeOS

LifeOS opens on Home on macOS 26 or later. See today's focus queue, time until the next appointment, and a count of unscheduled tasks. Open the board for Backlog, This week, Today, and Done.

On [iPhone](iOS/README.md), Today starts with a focus action or training session. Use **LifeOS Personal** for voluntary breaks. For native task sync, update both apps, then connect iCloud Reminders on Mac under **Settings → Apple & iCloud** and on iPhone under **Settings**. The existing iCloud Drive workspace option is also available. No list server is needed for this setup.

Press **⌘N** to capture in Backlog, type a task, and press Return. The field stays ready for the next task. Use **Add task** in any lane for quick entry or the lane’s **+** for a compact task composer with estimates and notes. Drag a card to plan it or click **Start** to focus immediately. **⌘F** searches across lists and tasks, with `/lists`, `/tasks`, and `/done` scopes. Add an estimate such as `Review notes 15 min`. Start opens the floating Pomodoro timer. Use **Options** for Pomodoro intervals. The floating focus panel supports pause, breaks, completion, and switching tasks. List, matrix, and calendar planning share the same records. **Reports** shows locally recorded sessions and focus time.

## Build and open

Run these commands from this checkout with Xcode installed.

```sh
Scripts/build-app.sh
mkdir -p ~/Applications
ditto build/Products.noindex/LifeOS.app ~/Applications/LifeOS.app
open ~/Applications/LifeOS.app
```

Release products are staged in `build/Products.noindex` so Spotlight can show the installed copy. To explore an isolated workspace with sample data, use `open -n ~/Applications/LifeOS.app --args --demo`.

## Personal recovery and verification

Under **Settings → Apple & iCloud**, export the Mac workspace before changing versions. The Mac archive contains records, attachments, recovered edits, recorded focus sessions and board priority. Store it privately. It is unencrypted and separate from the [iPhone encrypted journal backup](iOS/README.md#backup-and-restore). Restore previews missing records, preserves existing records and pauses Reminders. Review the result before reconnecting.

Run `Scripts/check-app.sh` for the Mac suite. For both devices use `Scripts/check-personal.sh FULL_SIMULATOR_UDID PERSONAL_SIMULATOR_UDID` with two distinct test simulators listed by `xcrun simctl list devices available`. Both phone schemes have the same app identifier. Results and screenshots go under `build/checks`. The [device checklist](docs/personal-audit.md#device-checklist) covers the remaining live integrations.

## Shared lists, account sync, and inbound webhooks

Open a list and click the **people** button next to Board. **Share a list** publishes local task titles, notes, dates, planning lanes, estimates, priority, tags, links, subtasks, and completion. Files and tasks owned by external providers stay in their original workspace. Open **My lists** through the LifeOS button to create lists and choose an icon and color.

Selecting **This Mac** when creating a shared list starts a bundled Python 3 and SQLite service on loopback. This option requires Python 3 at `/usr/bin/python3`. The database lives in `~/Library/Application Support/LifeOS List Server/`. LifeOS restarts the service when a connected local list or account needs it. Loopback invitations and webhooks work only on the hosting Mac. For other devices or external automation tools, use the same reachable HTTPS server URL on each Mac.

To self-host, run the service on a persistent machine with Python 3, put an HTTPS reverse proxy in front of its loopback port, and back up the database. For a local server process, run the following from the repository. Retain the creation key in a password manager, and enter it in the app's server setup.

```sh
export LIFEOS_CREATE_KEY="$(openssl rand -hex 32)"
export LIFEOS_DB="$HOME/lifeos-lists.sqlite"
PORT=8765 python3 Server/lifeos.py
```

**Account & device sync** registers or signs into an account on that server. Sign in on a second Mac to discover the lists owned by or shared with the account. A list owner can grant an existing account access by email, copy an editor invitation, or revoke access. Opening an invitation offers to join it in LifeOS. Keep using the board offline. LifeOS exchanges changes about every 15 seconds while open and saves conflicting edits as separate cards. **Sync now** and connection errors are in the list's sharing sheet. Enable automatic task-list sync to include unfiled tasks and newly created lists. The separate focus-history switch syncs completed sessions privately between signed-in devices. Live timers, app settings, and unrelated workspace records stay local.

In a shared list, choose **Webhooks** and enable the webhook. Copy its URL and signing secret into the automation provider. Send an HTTP POST with JSON and the `x-blitzit-secret` header. Reusing the source `id` or an `Idempotency-Key` header deduplicates a delivery for that list.

```json
{"action":"create","id":"issue-104","title":"Review outline","description":"Read the latest draft","due_date":"2026-12-10","estimate":15}
```

In **Settings → Webhooks → Add destination**, choose an HTTPS endpoint, list scope, and events. Outbound delivery runs on the Mac where you configured it. LifeOS sends the record ID, title, list, timestamp, and event type. Copy the signing secret from the destination. Verify the lowercase hex HMAC-SHA256 of the raw JSON body using the UTF-8 signing secret against `X-LifeOS-Signature`. Deduplicate deliveries using `Idempotency-Key`. Pending deliveries retry while LifeOS is open.

## Microsoft Calendar and Microsoft To Do

Open **Integrations**, choose a Microsoft app, and use **Sign in with Microsoft**. The self-hosted build uses the public client ID of a Microsoft Entra desktop application registered for the desired personal and organizational accounts with a loopback redirect of `http://127.0.0.1`. The app requests delegated calendar or task access and offline refresh separately. Refresh credentials are stored in macOS Keychain. Set `LIFEOS_MICROSOFT_CLIENT_ID` when building to prefill the public client ID in every installation.

Select task lists or calendars, then **Sync now**. Calendar settings include a one-to-three-week range, accepted events, and removal of deleted events. To Do settings control completion, importing completed tasks, and unlinking deleted tasks. Write-back and periodic refresh are opt-in.

## Connect your Apple apps

Open **Connections & settings** with **⌘,**. Grant Calendar access, select calendars, and choose a writable destination for new events. Existing reminder tasks saved in the LifeOS workspace are available as local tasks. Originals stay in Apple Reminders.

In **Apple & iCloud**, turn on **Show tasks in Apple Calendar** to publish to a dedicated **LifeOS Planner** calendar. Dated tasks show their deadlines. A task planned for a different day also gets an all-day entry on its planned day. Use **Sync now** to refresh the calendar and check the result shown below the switch.

Choose a dedicated LifeOS folder in iCloud Drive for notes, attachments, and task lists. Existing workspace records move with you. Each item has its own versioned JSON file. Conflicts are preserved in **Recovered Edits**. Calendar events continue to use their original account. To use the standard iCloud Drive/LifeOS folder from the command line, run `~/Applications/LifeOS.app/Contents/MacOS/LifeOS --use-icloud`.

## Working in LifeOS

- Capture a task in Backlog with Return. Select Start on its card to begin focus immediately. Use the list selector, Matrix, or Calendar to plan the same tasks.
- Open Notes → Find follow-ups to review all active workspace notes, including synced Apple Notes and Obsidian notes. Import plain-text or Markdown notes in bulk. Add screenshots from Finder or select images from Photos. Review shows the source excerpt beside each proposed action. Add a suggestion to Backlog or dismiss it. Accepted picture suggestions keep an image attachment.
- The review reads images locally. Apple Intelligence is the default. When a cloud assistant is selected, the review identifies the provider before sending text. If generation is unavailable, explicit reminders and unchecked items can still appear.
- Use ⌘K for search and quick capture, ⌘J for the planner assistant, and ⌘, for connections and settings. Library contains Archive and Trash. Retired record types remain in existing workspace files.

## Local MCP

Configure a standard-I/O MCP client with the absolute path to the installed `LifeOS.app/Contents/MacOS/LifeOS` as its command and `["--mcp"]` as its arguments. The server exposes search, daily agenda, item reads and edits, completion, linking, and session undo. It shares the app's workspace and selected Apple destinations. Use `--mcp --demo` for disposable data.

## Verification

Run `Scripts/check-app.sh` on a Mac with a graphical login to run the unit tests, build and exercise the native app, and check its MCP interface.
