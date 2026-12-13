# LifeOS for iPhone

For free on-device testing, select the **LifeOS Personal** scheme and your iPhone, then press Run. This builds the dashboard, task board, food scanner, weight tracking and HealthKit integration. Its Screen Time page lets you set a daily break budget and choose the length of a break timer after completing Today tasks. Timers use elapsed time. System app shields and usage reports require the full scheme. Use this scheme again when your personal provisioning profile expires.

Open `LifeOS.xcodeproj`, select the LifeOS scheme and run on an iPhone or simulator with iOS 17 or later. To install on your phone, select your Apple Developer team for LifeOS and its four extensions. The host uses HealthKit, Family Controls and App Groups. All four extensions use Family Controls. The host, ScreenMonitor, ScreenAction and ScreenShield share the group `group.com.lifeos.savor.screentime`.

## Today and the task board

Today brings together calories, sleep, exercise, the next scheduled session, task focus and the screen budget. Open **Plan → Focus queue** to reorder Today tasks, set estimates, and start or pause a timer. In Fitness, open **History → Weight & weekly program** for weigh-ins and weekly checkmarks. Fitness and Plan keep their section controls visible as you scroll. At large accessibility text sizes, tap the current section name to open the menu.

**Update the Mac and iPhone together.** Reminders sync pauses on upgrade from an older pairing. Back up each device and reconnect after both apps have been updated. Older versions can interpret a deletion marker as a completion.

Enable **iPhone task sync** in Mac **Settings → Apple & iCloud**. On iPhone, open **Settings → Connect iCloud Reminders** and allow access. The Mac creates the LifeOS Tasks list in iCloud Reminders. The phone discovers it on the same Apple account. Native tasks carry titles, list names, planned days, lanes, due dates, estimates, ordering, status and completion times. A deletion leaves a completed marker in Reminders. Avoid clearing completed reminders from the LifeOS list. If an item goes missing, sync settings let you keep it locally or confirm moving it to Trash. Review competing edits there as well. A successful check reports the local Reminders exchange. iCloud delivery to the other device can take longer. Existing iCloud Drive folder connections also work.

Tap a score under **Today → Daily performance** for its history and contributors. Sleep duration appears in hours and minutes, including when there is too little history to calculate a score. Sleep charts use hours on the vertical axis. The separate sleep score considers duration, bedtime consistency, recorded awakenings and available stages. Recovery compares overnight HRV, resting heart rate and sleep against the preceding 28 days. Strain combines measured heart rate with effort-rated workout minutes that lack heart rate. Fitness Age compares recent cardio fitness with FRIEND adult reference bands. Health trends support 7, 30, 90 and 365 days.

Open **Settings → Lock Screen** to start the Today Live Activity or enable it on opening the app. Pin the rectangular **LifeOS Today** widget for ongoing visibility. The signed host and widget share a small device-only Keychain snapshot, including upcoming schedule changes. The system limits a Live Activity to eight hours. The widget shows its most recent update time.

## Backup and restore

Open **Settings → Backup and restore**, enter a passphrase of at least ten characters, and save an encrypted copy to Files. Keep the passphrase separately. This backup includes the journal, food, pantry, training, weight, phone focus history and local task files. Back up linked workspaces separately on Mac. HealthKit samples, account credentials, permission grants and linked folder access stay outside the archive.

Enter the same passphrase to open a copy and review its date and counts. Restore replaces the journal, keeps a before-restore copy, and adds missing local task files. Existing tasks and deletions are preserved. Review before reconnecting Reminders. The on-device snapshots in this screen restore the journal only. The Mac workspace archive has its own format.

## Screen Time

Open the **Shield** tab, or use the **Screen Time** shortcut on Today or the task board. Connect Apple Screen Time, choose apps, categories and websites, set each weekday’s budget, and tap **Start protection**. The daily default is 90 minutes. Today’s tasks appear on the same page. Complete at least one Today task and all tasks required that day, then choose one protected app or site, set the number of minutes and tap **Unlock**. Moving a required task or disconnecting its workspace keeps it outstanding. Tasks synced from the Mac take effect when the iPhone reads the workspace.

LifeOS reserves the chosen minutes up front and exempts only the selected app or website. The default is five minutes, adjustable in one-minute steps up to the remaining budget. The access window uses elapsed time even if the app is closed. LifeOS first registers a Device Activity interval ending at the deadline. Its monitor restores the shields and the five-minute cooldown runs from the scheduled end. iOS delivers background monitor callbacks when the device is in use. The daily budget resets at midnight. Budget and protection edits apply from the following day when LifeOS opens. Usage reports display measured time independently of reserved minutes.

For a live check on an entitled iPhone, shield two apps and complete your Today tasks. Open the first app and tap **Choose time in LifeOS** (on older systems, open LifeOS yourself). Request five minutes. Check that only the first app opens, including if both belong to a protected category. Leave LifeOS closed, verify the first app relocks at expiry and confirm that neither app can receive another window during cooldown. The phone owner can revoke individual authorization or remove LifeOS. TestFlight and App Store distribution require Apple’s Family Controls approval for the host and each extension. [Apple authorization model](https://developer.apple.com/videos/play/wwdc2022/110336/) · [Distribution entitlement](https://developer.apple.com/documentation/familycontrols/requesting-the-family-controls-entitlement)

## Food journal

The **Food** tab shows daily calories, protein, carbs and fat. Tap **Daily goals** to enter your own targets. Training-plan calories take priority on days with a fueling target. **Food Library** lets you search and remove saved foods. Removing one also clears it from Add again and preserves the portions in your diary.

Choose **Restaurant meal or order screenshot** to enter an order, browse the restaurant menu, or read an order from Photos using on-device Vision. Review the items, quantities and customizations before saving. Published U.S. menu matches include Dunkin’ drinks by size and preparation and selections from Taco Bell and Chipotle. Unknown items stay visible as partial nutrition totals. Repeat an order from the restaurant sheet.

Tap **Scan barcode** on Home or Food and point at a packaged food’s UPC or EAN. The scanner opens **Nutrition** with calories, macros, and any vitamins or minerals reported by the source. The amount starts at one serving when the label provides one. Choose fractional servings, grams, or milliliters according to the product’s label. You can also type a barcode or enter a label. To photograph a nutrition label, use **Search foods → More options → Photograph a label or food**. Barcode, label and ingredient recognition in this flow runs on the device. Product lookup sends the barcode to Open Food Facts.

Search shows saved foods, restaurant items, and 7,793 USDA SR Legacy foods as you type. **Search packaged foods** sends the search terms to Open Food Facts and adds product matches. The saved and bundled catalogs work offline. USDA household portions are available for 6,210 entries. For homemade dishes, open **Search foods → More options → Build a recipe**, enter the weighed ingredients and finished batch weight, then weigh a portion. Tap a recent portion under **Add again** to log the same portion again. To copy a whole meal, select the original day and tap **Repeat today** beside the meal. Either shortcut offers Undo.

## Meals and pantry

**Food → Photograph or describe a meal** sends the selected meal photo or text to Claude. Review each ingredient, select the matching food, correct grams and save the meal. Food totals and recipe yield calculations use the selected foods’ nutritional values. A partial macro total means some items lack that nutrient.

**Food → Pantry** tracks batches separately. Add an item by name or barcode, enter its available grams if known, and choose the date printed on the label. **Read printed date** reads the label on the phone and presents date candidates for confirmation. Filter the pantry by the next seven days or past dates. Log a portion from a matched batch to save the diary entry and deduct its weight together. Expiry alerts are optional per batch.

## Training dashboard

Open **Fitness → Training** and select one of the last seven days. The three rings show strain, recovery and sleep. Tap a ring or Stress for its inputs and history. A dash means a score is unavailable for that date. Sleep duration may still be available. Today and Health use the same summary.

- **Target strain** uses a 0–100 scale. It centers a 20-point band on your median strain across qualifying days in the preceding two weeks, with a small adjustment for that day's recovery. Tap Target strain for the formula and a 14-day comparison. Five qualifying days and a recovery score are required. These are LifeOS estimates. They never change your schedule automatically.
- **Cardio load** compares seven days with the weekly average over six weeks. Tap a bar to see that week's dates, load and time in each zone. Each measured minute of a recorded cardio workout contributes one to five points from its peak heart rate zone. The zones change at 60%, 70%, 80% and 90% of the reference maximum. Adjust that reference in Settings and recalculate. Missing readings can lower the recorded load.
- **Log workout** opens on the selected day. Check the finish time, pick a duration or adjust it by the minute, and optionally rate effort from one to ten. Leaving effort unrated adds no estimated strain for minutes without heart rate. For strength, add the exercise name, sets, reps and kilograms. Total lifted weight sums sets × reps × external weight.
- **History** combines Apple Health workouts and journal entries. A linked session appears once and keeps its local notes, effort and sets. Filter by sport to update the 30-day totals. Open a recorded workout to see its minute peaks and zone durations. Local entries use the same encrypted backup as the rest of the journal.
- **Fueling** shows the selected day's logged meals and macros. Partial totals stay labeled. Review goals from the current day after changing a plan.

## Fitness and scheduling

**Fitness → Create training plan** builds a race or general-fitness program for running, cycling, swimming, or triathlon. Check the recent-history estimates, choose training days and weekly hours, then review the easy sessions, intervals and recovery weeks before saving. Use **Review training plan** to apply recent training and recovery. Completed, published and in-progress sessions are preserved. **Settings → Training and weight goal** provides weekly fueling guidance based on weigh-ins, food logs and upcoming sessions.

**Ask LifeOS → AI settings** accepts a personal Anthropic API key, verifies it and stores it in this device’s Keychain. Each request can include the health summary and schedule shown before sending. Schedule suggestions use local availability checks. Apple Calendar access is optional. Published sessions carry a LifeOS identifier so rescheduling edits the same event.

**Plan → Reminders** configures the morning agenda, meal prompts, due tasks, upcoming sessions and quiet hours. LifeOS refreshes the next eight days of agenda reminders when opened or when records change. The earliest 60 pending alerts share the queue with pantry reminders. Journal, pantry and schedule records use protected local storage.

## Food data

The offline table is derived from the USDA FoodData Central SR Legacy April 2018 CSV release. Each row contains an FDC food identifier, food description and per-100 g values for energy, protein, carbohydrates and fat (nutrients 1008, 1003, 1005 and 1004). Where available, the final two fields contain the gram weight and description of a household portion from the same release’s food_portion table. [USDA downloadable data](https://fdc.nal.usda.gov/download-datasets/)

Packaged-food data is provided by Open Food Facts contributors under the Open Database License. [Open Food Facts data terms](https://world.openfoodfacts.org/data)

The offline Dunkin’ catalog contains 886 U.S. menu items with numerical nutrition from the W9 guide linked in December 2026. The resource keeps the published size, calories, macros, and reported nutrients. To refresh it, get the guide from Dunkin’ and run `uv run --with pdfplumber Scripts/import-dunkin-menu.py GUIDE.pdf > iOS/LifeOS/DunkinMenu.json` from the repository root. [Dunkin’ nutrition guides](https://www.dunkindonuts.com/nutrition/?redirect=false) · [Source guide](https://assets.ctfassets.net/ubkcphxhphh0/6eWteuQMjRtyQjxnYls5a1/978d4208c77de257455362434eb59b90/DD_W9_nutrition_guide.pdf)

## Verification

Run Product → Test in Xcode. The suite exercises image-based barcode and label recognition, the offline catalog, gram scaling, persisted diary entries, weigh-ins and program checkmarks. Use a physical iPhone to verify the camera and access to real Apple Health records.

The test-only banana photograph by Evan-Amos is resized from the original and distributed under CC BY-SA 3.0. [Original photograph](https://commons.wikimedia.org/wiki/File:Banana-Single.jpg) · [License](https://creativecommons.org/licenses/by-sa/3.0/)

Food-photo matching uses Apple Vision and a bundled MobileNetV2 classifier for additional on-device matches. The compact model is distributed by Apple and credits the TensorFlow MobileNet authors. [Apple model gallery](https://developer.apple.com/machine-learning/models/) · [TensorFlow license](https://github.com/tensorflow/tensorflow/blob/master/LICENSE)
