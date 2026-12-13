import Foundation

enum MicrosoftGraph {
    typealias Object = [String: Any]
    static let base = URL(string: "https://graph.microsoft.com/v1.0/me")!

    static func signIn(_ service: Connector, client: String) async throws {
        let scope = service == .msTasks ? "offline_access Tasks.ReadWrite" : "offline_access Calendars.ReadWrite"
        let verifier = UUID().uuidString + UUID().uuidString
        let (code, redirect) = try await DesktopOAuthCallback().authorize(client: client, verifier: verifier, state: UUID().uuidString, scope: scope, microsoft: true)
        let reply = try await token(["client_id": client, "grant_type": "authorization_code", "code": code,
                                     "code_verifier": verifier, "redirect_uri": redirect])
        guard let refresh = reply["refresh_token"] as? String else { throw PlannerError.message("Microsoft did not grant offline access.") }
        try Vault.set(refresh, for: service.rawValue + " refresh")
        UserDefaults.standard.set(client, forKey: service.rawValue + " client")
    }

    private static func token(_ form: [String:String]) async throws -> Object {
        var components = URLComponents()
        components.queryItems = form.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: URL(string: "https://login.microsoftonline.com/common/oauth2/v2.0/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, let result = try JSONSerialization.jsonObject(with: data) as? Object else {
            throw PlannerError.message("Microsoft sign-in failed. Check your desktop app registration or reconnect the account.")
        }
        return result
    }

    static func headers(_ service: Connector) async throws -> [String:String] {
        let refreshKey = service.rawValue + " refresh"
        let result = try await token(["client_id": UserDefaults.standard.string(forKey: service.rawValue + " client") ?? "",
                                      "grant_type": "refresh_token", "refresh_token": try Vault.get(refreshKey)])
        guard let access = result["access_token"] as? String else { throw PlannerError.message("Reconnect your Microsoft account.") }
        if let refresh = result["refresh_token"] as? String { try Vault.set(refresh, for: refreshKey) }
        return ["Authorization": "Bearer " + access, "Prefer": "outlook.timezone=\"UTC\", outlook.body-content-type=\"text\""]
    }

    static func pages(_ url: URL, headers: [String:String], session: URLSession) async throws -> [Object] {
        var result: [Object] = [], next: URL? = url
        var seen = Set<URL>()
        while let current = next {
            guard current.scheme == "https", current.host == "graph.microsoft.com", current.port == nil, current.user == nil, seen.insert(current).inserted else {
                throw PlannerError.message("Microsoft returned an invalid continuation URL.")
            }
            guard let response = try await NetworkJSON.request(current, headers: headers, session: session) as? Object, let values = response["value"] as? [Object]
            else { throw PlannerError.message("Microsoft returned an unreadable list.") }
            result += values
            next = (response["@odata.nextLink"] as? String).flatMap(URL.init(string:))
        }
        return result
    }

    static func folders(_ service: Connector) async throws -> [Object] {
        try await pages(base.appendingPathComponent(service == .msTasks ? "todo/lists" : "calendars"), headers: headers(service), session: .shared)
    }

    static func date(_ value: Any?, allDay: Bool = false) -> Date? {
        guard let obj = value as? Object, let raw = obj["dateTime"] as? String else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = allDay ? .current : TimeZone(identifier: obj["timeZone"] as? String ?? "UTC") ?? TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = allDay ? "yyyy-MM-dd" : "yyyy-MM-dd'T'HH:mm:ss"
        return formatter.date(from: String(raw.prefix(allDay ? 10 : 19)))
    }

    static func selections(_ scope: String) -> [String] {
        if scope.hasPrefix("["), let ids = try? JSONDecoder().decode([String].self, from: Data(scope.utf8)) { return ids }
        return scope.isEmpty ? [] : [scope]
    }

    static func calendarSelection(_ values: [String]) -> String {
        String(decoding: (try? JSONEncoder().encode(values.sorted())) ?? Data(), as: UTF8.self)
    }

    static func isDeleted(_ service: Connector, remote: RemoteLink, headers: [String:String], session: URLSession) async throws -> Bool {
        let parts = remote.key.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return false }
        let tasks = service == .msTasks
        let url = base.appendingPathComponent(tasks ? "todo/lists" : "calendars").appendingPathComponent(parts[0])
            .appendingPathComponent(tasks ? "tasks" : "events").appendingPathComponent(parts[1])
        var request = URLRequest(url: url); request.allHTTPHeaderFields = headers
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw PlannerError.message("Microsoft did not respond.") }
        if http.statusCode == 404 || http.statusCode == 410 { return true }
        guard (200..<300).contains(http.statusCode) else { throw PlannerError.message("Microsoft could not confirm whether the item still exists.") }
        return false
    }

    static func fetch(_ service: Connector, scope: String, headers: [String:String], session: URLSession, weeks: Int = 2, acceptedOnly: Bool = false) async throws -> [ExternalEntry] {
        guard !scope.isEmpty else { throw PlannerError.message("Choose a Microsoft calendar or task list.") }
        let tasks = service == .msTasks
        var url = base.appendingPathComponent(tasks ? "todo/lists" : "calendars").appendingPathComponent(scope)
            .appendingPathComponent(tasks ? "tasks" : "calendarView")
        if !tasks {
            let start = PlanningLane.weekStart(.now)
            let end = Calendar.current.date(byAdding: .weekOfYear, value: min(3, max(1, weeks)), to: start)!
            url = url.appending(queryItems: [.init(name: "startDateTime", value: start.ISO8601Format()),
                                             .init(name: "endDateTime", value: end.ISO8601Format())])
        }
        return try await pages(url, headers: headers, session: session).compactMap { row in
            guard let id = row["id"] as? String, let title = row[tasks ? "title" : "subject"] as? String else { return nil }
            if !tasks && acceptedOnly {
                let response = (row["responseStatus"] as? Object)?["response"] as? String
                if row["isOrganizer"] as? Bool != true && !["accepted", "organizer"].contains(response) { return nil }
            }
            let allDay = tasks ? row["dueDateTime"] is Object : row["isAllDay"] as? Bool ?? false
            var item = Item(kind: tasks ? .task : .event, title: title, body: (row["body"] as? Object)?["content"] as? String ?? "",
                            date: date(row[tasks ? "dueDateTime" : "start"], allDay: allDay), end: date(row["end"], allDay: allDay), allDay: allDay,
                            completed: row["status"] as? String == "completed", folder: service.rawValue)
            if !tasks { item.availableDuringEvent = row["showAs"] as? String == "free" || row["isCancelled"] as? Bool == true }
            return ExternalEntry(key: scope + "|" + id, item: item, aux: id)
        }
    }

    static func push(_ service: Connector, scope: String, local: Item, entry: ExternalEntry, headers: [String:String], session: URLSession) async throws {
        let tasks = service == .msTasks
        let original = entry.item
        var patch: Object = [:]
        if original.title != local.title { patch[tasks ? "title" : "subject"] = local.title }
        if original.body != local.body { patch["body"] = ["contentType": "text", "content": local.body] }
        func stamp(_ date: Date) -> Object {
            ["dateTime": local.allDay ? Item.dayKey(date) + "T00:00:00" : String(date.ISO8601Format().dropLast()), "timeZone": "UTC"]
        }
        if tasks {
            if original.completed != local.completed { patch["status"] = local.completed ? "completed" : "notStarted" }
            if original.date != local.date || original.allDay != local.allDay { patch["dueDateTime"] = local.date.map(stamp) as Any? ?? NSNull() }
        } else if original.date != local.date || original.end != local.end || original.allDay != local.allDay {
            guard let start = local.date, let end = local.end, end > start else { throw PlannerError.message("Choose a valid event interval.") }
            patch["start"] = stamp(start); patch["end"] = stamp(end); patch["isAllDay"] = local.allDay
        }
        if !patch.isEmpty {
            let url = base.appendingPathComponent(tasks ? "todo/lists" : "calendars").appendingPathComponent(scope)
                .appendingPathComponent(tasks ? "tasks" : "events").appendingPathComponent(entry.aux)
            _ = try await NetworkJSON.request(url, method: "PATCH", headers: headers, body: patch, session: session)
        }
    }
}
