import SwiftUI
import UserNotifications

struct NotificationAccess: View {
  @EnvironmentObject var journal: Journal
  @Environment(\.openURL) var openURL
  @Environment(\.scenePhase) var phase
  @State private var auth: UNAuthorizationStatus?
  @State private var feedback = ""
  @State private var request = 0
  @State private var timedOut = false
  var onboarding = false
  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      if auth == nil, timedOut {
        Text("Notification settings are unavailable. Timers still work.").font(.footnote)
        Button("Retry notification check") { timedOut = false; request += 1 }
      } else if auth == nil {
        ProgressView("Checking notification access").font(.footnote)
      } else if auth == .notDetermined {
        Button {
          Task { await enable() }
        } label: {
          Label("Enable reminders", systemImage: "bell.badge").font(.headline).frame(minHeight:44)
        }
        .buttonStyle(.borderless).accessibilityIdentifier(onboarding ? "today-enable-notifications" : "settings-enable-notifications")
        Text("Choose whether LifeOS can notify you about tasks, training, and meals.").font(
          .caption)
      } else if !onboarding {
        if auth == .denied {
          Text("Notifications are off in iOS.")
          Button("Open notification settings") {
            if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
              openURL(url)
            }
          }
        } else {
          LabeledContent(
            "iOS permission", value: auth == .provisional ? "Quiet delivery" : "Allowed")
          Button("Send test notification") {
            Task {
              let content = UNMutableNotificationContent()
              content.title = "LifeOS reminders are working"
              content.sound = .default
              do {
                try await UNUserNotificationCenter.current().add(
                  UNNotificationRequest(
                    identifier: "lifeos.test", content: content,
                    trigger: UNTimeIntervalNotificationTrigger(timeInterval: 3, repeats: false)))
                feedback = "Test scheduled for three seconds from now."
              } catch { feedback = error.localizedDescription }
            }
          }.buttonStyle(.borderless).accessibilityIdentifier("settings-test-notification")
        }
      }
      if !feedback.isEmpty { Text(feedback).font(.caption) }
    }
    .onChange(of: phase) { _, new in if new == .active { request += 1 } }
    .task(id: request) {
      timedOut = false
      let lookup = Task.detached(priority: .utility) {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
      }
      let value = await lookup.value
      guard !Task.isCancelled else { return }
      auth = value
    }
    .task(id: request) {
      try? await Task.sleep(for: .seconds(6))
      if !Task.isCancelled, auth == nil { timedOut = true }
    }
  }
  private func enable() async {
    do {
      if try await UNUserNotificationCenter.current().requestAuthorization(options: [
        .alert, .sound,
      ]) {
        journal.change {
          var settings = $0.reminders ?? ReminderSettings()
          settings.enabled = true
          $0.reminders = settings
        }
      }
    } catch { feedback = error.localizedDescription }
    auth = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
  }
}
struct MobileSettings: View {
  @EnvironmentObject private var agenda: AgendaService
  @State private var discardPublication = false
  @EnvironmentObject var journal: Journal
  @EnvironmentObject var board: PhoneTasks
  @EnvironmentObject var health: ActivityStore
  @EnvironmentObject var surface: TodaySurface
  @Environment(\.dismiss) var dismiss
  @AppStorage("lifeos.appearance") var appearance = "System"
  @AppStorage("SavorWeightUnit") var pounds = false
  @AppStorage("training.maxHR") private var maxHR = 185
  @AppStorage("today.auto") var auto = false
  @State private var reminders = false
  @State private var training = false
  var body: some View {
    NavigationStack {
      Form {
        Section("Display") {
          Picker("Appearance", selection: $appearance) {
            ForEach(["System", "Light", "Dark"], id: \.self) { Text($0) }
          }
          Picker("Weight", selection: $pounds) {
            Text("Kilograms").tag(false)
            Text("Pounds").tag(true)
          }
        }
        Section("Data") {
          if let pending = journal.data.pendingPublication {
            Text("Calendar change pending · " + pending.draft.title)
            Button("Check Calendar again") { agenda.refreshAccess(); agenda.recoverPublication(journal) }
            Button("Keep current journal schedule", role: .destructive) { discardPublication = true }
              .confirmationDialog("Leave Calendar untouched and discard the pending journal change?", isPresented: $discardPublication) {
                Button("Discard pending change", role: .destructive) { journal.change { $0.pendingPublication = nil } }
              }
          }
          NavigationLink("Backup and restore") { BackupSettings() }
          if let warning = journal.snapshotWarning { Text(warning) }
        }
        Section("Notifications") {
          NotificationAccess()
          Button("Reminder types and quiet hours") { reminders = true }
        }
        Section("Health and goals") {
          Button("Manage Apple Health access") { Task { await health.connect() } }
          Stepper("Reference max heart rate · \(maxHR) bpm", value: $maxHR, in: 100...230)
          Button("Recalculate strain with this reference") {
            Task { await health.rebuildHistory() }
          }
          Button("Build or adapt training plan") { training = true }
          if journal.data.reviewFuelTargets == true {
            Text("Training changed. Review your saved fueling targets.").font(.callout)
          }
          NavigationLink("Training and weight goal") { FuelPlanView() }
        }
        Section("Tasks on Mac and iPhone") { PhoneSyncControl(bridge: board.mirror) }
        Section("Lock Screen") {
          Toggle("Start when I open LifeOS", isOn: $auto)
          Button("Start Today Live Activity") {
            Task { await surface.update(journal, board, manual: true) }
          }
          Button("Stop Live Activity") { Task { await surface.stop() } }
          if let warning = surface.widgetWarning { Text(warning).font(.caption) }
          if !surface.status.isEmpty { Text(surface.status).font(.caption) }
          Text(
            "For all-day access, touch and hold the Lock Screen, choose Customize, then add LifeOS Today below the clock. Live Activities can run for eight hours."
          ).font(.footnote)
        }
      }.scrollContentBackground(.hidden).background(Ink.paper).navigationTitle("Settings").toolbar { Button("Done") { dismiss() } }
    }.sheet(isPresented: $reminders) { ReminderView() }.sheet(isPresented: $training) {
      RaceSetupView()
    }
  }
}
struct PhoneSyncControl: View {
  @EnvironmentObject var board: PhoneTasks
  @ObservedObject var bridge: TaskReminderBridge
  var body: some View {
    Text(bridge.status).font(.caption)
    TaskSyncReview(bridge: bridge) { await board.refresh() }
    Button(bridge.enabled ? "Sync now" : "Connect iCloud Reminders") {
      Task {
        if !bridge.enabled { await bridge.enable() }
        await board.refresh()
      }
    }
    if bridge.enabled { Button("Pause task sync") { bridge.pause(); Task { await board.refresh() } } }
    Text("On Mac, enable iPhone task sync in LifeOS Settings → Apple & iCloud.").font(.footnote)
  }
}
