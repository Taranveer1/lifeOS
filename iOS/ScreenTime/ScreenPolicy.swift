import Foundation
import FamilyControls
import ManagedSettings
import DeviceActivity
import Darwin

struct ScreenPlan: Codable, Equatable {
    var selection = FamilyActivitySelection()
    var budgets = Array(repeating: 90, count: 7)
    var cooldownMinutes: Int?
    static let limits = [15, 30, 45, 60, 90, 120]
    static let cooldownOptions = [1, 3, 5, 10, 15]
    var effectiveCooldownMinutes: Int { cooldownMinutes ?? 5 }
    var count: Int { selection.applicationTokens.count + selection.categoryTokens.count + selection.webDomainTokens.count }
    func budget(on date: Date) -> Int { budgets[Calendar.current.component(.weekday, from: date) - 1] }
}

struct UnblockRecord: Codable, Equatable, Identifiable {
    let id: UUID
    let minutes: Int
    let startedAt: Date
    let endsAt: Date
    let isWebsite: Bool
}

enum ScreenTarget: Codable, Hashable {
    case app(ApplicationToken)
    case site(WebDomainToken)

    func isProtected(by selection: FamilyActivitySelection) -> Bool {
        switch self {
        case .app(let token): return selection.applicationTokens.contains(token) || !selection.categoryTokens.isEmpty
        case .site(let token): return selection.webDomainTokens.contains(token) || !selection.categoryTokens.isEmpty
        }
    }
}

struct ShieldRequest: Codable, Equatable {
    let id: UUID
    let target: ScreenTarget?
}

struct AccessWindow: Codable, Equatable {
    let id: UUID
    let target: ScreenTarget
    let minutes: Int
    let starts: Date
    let ends: Date
    var monitor: DeviceActivityName { .init("lifeos.window." + id.uuidString) }

    var schedule: DeviceActivitySchedule {
        // Monitor an already-started interval long enough for Device Activity to accept.
        // Its end, rather than an in-app timer or a usage threshold, triggers the shield.
        let cal = Calendar(identifier: .gregorian)
        let fields: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second, .timeZone]
        return .init(intervalStart: cal.dateComponents(fields, from: starts.addingTimeInterval(-16 * 60)),
                     intervalEnd: cal.dateComponents(fields, from: ends), repeats: false)
    }
}

struct ScreenPolicy: Codable, Equatable {
    var plan: ScreenPlan
    var pending: ScreenPlan?
    var pendingFrom: Date?
    var day = Calendar.current.startOfDay(for: .now)
    var generation = UUID()
    var monitoring = false
    var required: Set<String> = []
    var outstanding: Set<String> = []
    var verified = false
    var used = 0
    var open = false // Legacy all-app access must be closed when upgrading.
    var window: AccessWindow?
    var request: ShieldRequest?
    var cooldown: Date?
    var history: [UnblockRecord]?
    var limit: Int { plan.budget(on: day) }
    var cooldownSeconds: TimeInterval { TimeInterval(plan.effectiveCooldownMinutes * 60) }
    var activity: DeviceActivityName { .init("lifeos.budget." + generation.uuidString) }

    mutating func advance(to now: Date) {
        let next = Calendar.current.startOfDay(for: now)
        open = false
        if let window, now >= window.ends { self.window = nil }
        guard next > day else { return }
        day = next
        required = []; outstanding = []; verified = false
        used = 0; window = nil; request = nil; history = nil
        if let cooldown, cooldown <= now { self.cooldown = nil }
    }

    mutating func verify(planned: Set<String>, completed: Set<String>, valid: Bool) {
        required.formUnion(planned)
        outstanding = required.subtracting(completed)
        verified = valid && !required.isEmpty && outstanding.isEmpty
        if !verified { window = nil }
    }

    func canUse(at now: Date) -> Bool {
        monitoring && verified && window == nil && used < limit && (cooldown ?? .distantPast) <= now
            && Calendar.current.isDate(day, inSameDayAs: now)
    }

    func makeWindow(for target: ScreenTarget, minutes: Int, now: Date) -> AccessWindow? {
        guard canUse(at: now), minutes > 0, minutes <= limit - used,
              target.isProtected(by: plan.selection) else { return nil }
        let end = Date(timeIntervalSince1970: ceil(now.timeIntervalSince1970 + Double(minutes * 60)))
        guard let midnight = Calendar.current.dateInterval(of: .day, for: now)?.end, end <= midnight else { return nil }
        return AccessWindow(id: UUID(), target: target, minutes: minutes, starts: now, ends: end)
    }

    mutating func reserve(_ proposed: AccessWindow, now: Date) -> Bool {
        let minutes = proposed.minutes
        guard canUse(at: now), minutes > 0, minutes <= limit - used, proposed.ends > now,
              proposed.target.isProtected(by: plan.selection) else { return false }
        used += minutes
        window = proposed
        cooldown = proposed.ends.addingTimeInterval(cooldownSeconds)
        let isSite: Bool
        switch proposed.target {
        case .app: isSite = false
        case .site: isSite = true
        }
        var log = history ?? []
        log.insert(UnblockRecord(id: proposed.id, minutes: minutes, startedAt: proposed.starts, endsAt: proposed.ends, isWebsite: isSite), at: 0)
        history = Array(log.prefix(25))
        return true
    }

    func shieldTokens(at now: Date) -> (apps: Set<ApplicationToken>, sites: Set<WebDomainToken>, exceptApps: Set<ApplicationToken>, exceptSites: Set<WebDomainToken>) {
        let s = plan.selection
        var apps = s.applicationTokens
        var sites = s.webDomainTokens
        var allowedApps: Set<ApplicationToken> = []
        var allowedSites: Set<WebDomainToken> = []
        if monitoring, verified, let w = window, w.starts <= now, w.ends > now,
           Calendar.current.isDate(day, inSameDayAs: now) {
            switch w.target {
            case .app(let token): apps.remove(token); allowedApps.insert(token)
            case .site(let token): sites.remove(token); allowedSites.insert(token)
            }
        }
        return (apps, sites, allowedApps, allowedSites)
    }

    var status: String {
        if !monitoring { return "Setting up protection" }
        if let window, window.ends > .now { return "Timed access" }
        if used >= limit { return "Daily limit reached" }
        if !verified { return "Tasks first" }
        if let cooldown, cooldown > .now { return "Cooling down" }
        return "Ready to use"
    }

    mutating func queue(_ updated: ScreenPlan, now: Date) {
        pending = updated
        pendingFrom = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now))
    }
}

enum ScreenStorage {
    static let group = "group.com.lifeos.savor.screentime"
    static let store = ManagedSettingsStore(named: .init("lifeos.selected"))
    static var directory: URL? { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) }

    static func readForShield() -> ScreenPolicy? {
        guard let file = directory?.appendingPathComponent("ScreenPolicy.json"), let data = try? Data(contentsOf: file),
              var state = try? JSONDecoder().decode(ScreenPolicy.self, from: data) else { return nil }
        state.advance(to: .now)
        return state
    }

    // Serialize app and extension transitions, including the resulting shield writes.
    @discardableResult static func access(_ edit: (inout ScreenPolicy?) throws -> Void) throws -> ScreenPolicy? {
        guard let directory else { throw CocoaError(.fileNoSuchFile) }
        return try transaction(in: directory, apply: apply, edit)
    }

    @discardableResult static func transaction(in directory: URL, apply: (ScreenPolicy) -> Void,
                                                _ edit: (inout ScreenPolicy?) throws -> Void) throws -> ScreenPolicy? {
        let lock = Darwin.open(directory.appendingPathComponent("screen.lock").path, O_CREAT | O_RDWR, 0o600)
        guard lock >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { Darwin.close(lock) }
        guard flock(lock, LOCK_EX) == 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { flock(lock, LOCK_UN) }
        let file = directory.appendingPathComponent("ScreenPolicy.json")
        let before = FileManager.default.fileExists(atPath: file.path) ? try Data(contentsOf: file) : nil
        var value = try before.map { try JSONDecoder().decode(ScreenPolicy.self, from: $0) }
        let previous = value
        value?.advance(to: .now)
        try edit(&value)
        if let value, value != previous {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            let data = try encoder.encode(value)
            let allowing = value.window != nil && value.monitoring && value.verified
            if !allowing { apply(value) }
            try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            if allowing { apply(value) }
        }
        return value
    }

    static func apply(_ policy: ScreenPolicy) {
        let s = policy.plan.selection
        let (apps, sites, allowedApps, allowedSites) = policy.shieldTokens(at: .now)
        store.shield.applications = apps.isEmpty ? nil : apps
        store.shield.applicationCategories = s.categoryTokens.isEmpty ? nil : .specific(s.categoryTokens, except: allowedApps)
        store.shield.webDomains = sites.isEmpty ? nil : sites
        store.shield.webDomainCategories = s.categoryTokens.isEmpty ? nil : .specific(s.categoryTokens, except: allowedSites)
    }
}
