import ExtensionKit
import SwiftUI
import DeviceActivity
import FamilyControls
import ManagedSettings
import Charts

@main struct ScreenReport: DeviceActivityReportExtension {
    var body: some DeviceActivityReportScene { UsageScene { UsageView(data: $0) } }
}

struct UsageData {
    var days: [Date: TimeInterval] = [:]
    var pickups = 0
    var apps: [ApplicationToken: TimeInterval] = [:]
    var appPickups: [ApplicationToken: Int] = [:]
    var sites: [WebDomainToken: TimeInterval] = [:]
}

struct UsageScene: DeviceActivityReportScene {
    let context = DeviceActivityReport.Context("LifeOS selected usage")
    let content: (UsageData) -> UsageView
    func makeConfiguration(representing results: DeviceActivityResults<DeviceActivityData>) async -> UsageData {
        var data = UsageData()
        for await device in results {
            for await segment in device.activitySegments {
                let day = Calendar.current.startOfDay(for: segment.dateInterval.start)
                data.days[day, default: 0] += segment.totalActivityDuration
                data.pickups += segment.totalPickupsWithoutApplicationActivity
                for await category in segment.categories {
                    for await app in category.applications {
                        data.pickups += app.numberOfPickups
                        if let token = app.application.token {
                            data.apps[token, default: 0] += app.totalActivityDuration
                            data.appPickups[token, default: 0] += app.numberOfPickups
                        }
                    }
                    for await domain in category.webDomains {
                        if let token = domain.webDomain.token { data.sites[token, default: 0] += domain.totalActivityDuration }
                    }
                }
            }
        }
        return data
    }
}

struct UsageView: View {
    let data: UsageData
    func time(_ seconds: TimeInterval) -> String {
        if seconds > 0 && seconds < 60 { return "<1 min" }
        return Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
    var body: some View {
        if data.days.isEmpty {
            Text("Screen Time has no usage to show for this period.").font(.subheadline).foregroundStyle(.secondary)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(time(data.days.values.reduce(0, +))).font(.title.bold())
                        Spacer()
                        Text("\(data.pickups) pickups").font(.subheadline)
                    }
                    if data.days.count > 1 {
                        let inHours = (data.days.values.max() ?? 0) >= 3600
                        let unit = inHours ? "Hours" : "Minutes"
                        Chart(data.days.keys.sorted(), id: \.self) { day in
                            BarMark(x: .value("Day", day, unit: .day), y: .value(unit, (data.days[day] ?? 0) / (inHours ? 3600 : 60)))
                                .foregroundStyle(.teal).cornerRadius(3)
                        }.chartYAxisLabel(unit).frame(height: 90)
                    }
                    ForEach(data.apps.keys.sorted { data.apps[$0]! > data.apps[$1]! }, id: \.self) { token in
                        HStack {
                            Label(token)
                            Spacer()
                            VStack(alignment: .trailing) {
                                Text(time(data.apps[token] ?? 0))
                                Text("\(data.appPickups[token] ?? 0) pickups").font(.caption).foregroundStyle(.secondary)
                            }
                        }.font(.subheadline)
                    }
                    ForEach(data.sites.keys.sorted { data.sites[$0]! > data.sites[$1]! }, id: \.self) { token in
                        HStack { Label(token); Spacer(); Text(time(data.sites[token] ?? 0)) }.font(.subheadline)
                    }
                }
            }
        }
    }
}
