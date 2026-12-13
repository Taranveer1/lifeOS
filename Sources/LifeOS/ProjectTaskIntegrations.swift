import Foundation

extension ConnectorClient {
    func projectTasks(_ service: Connector, scope: String) async throws -> [ExternalEntry] {
        let root = try projectEndpoint(service, scope: scope)
        let auth = try headers(service)
        var result: [ExternalEntry] = []
        var page = 0
        var offset: String?
        var seen = Set<String>()
        repeat {
            var query: [URLQueryItem]
            switch service {
            case .github: query = [.init(name: "state", value: "all"), .init(name: "per_page", value: "100"), .init(name: "page", value: String(page + 1))]
            case .clickup: query = [.init(name: "include_closed", value: "true"), .init(name: "page", value: String(page))]
            case .asana:
                query = [.init(name: "limit", value: "100"), .init(name: "opt_fields", value: "name,notes,completed,due_on,due_at")]
                if let offset { query.append(.init(name: "offset", value: offset)) }
            default: throw PlannerError.message("Unsupported task connection.")
            }
            let raw = try await NetworkJSON.request(root.appending(queryItems: query), headers: auth, session: session)
            let object = raw as? Object
            guard let rows = raw as? [Object] ?? object?[service == .asana ? "data" : "tasks"] as? [Object] else {
                throw PlannerError.message("Could not read the task list from " + service.rawValue + ".")
            }
            for row in rows {
                if service == .github && row["pull_request"] != nil { continue }
                switch service {
                case .github:
                    guard let id = row["id"] as? Int, let number = row["number"] as? Int, let title = row["title"] as? String else { continue }
                    result.append(.init(key: String(id), item: Item(kind: .task, title: title, body: row["body"] as? String ?? "",
                                                                   completed: row["state"] as? String == "closed", folder: scope), aux: String(number)))
                case .asana:
                    guard let id = row["gid"] as? String, let name = row["name"] as? String else { continue }
                    let timed = row["due_at"] as? String, day = row["due_on"] as? String
                    result.append(.init(key: id, item: Item(kind: .task, title: name, body: row["notes"] as? String ?? "",
                                                           date: parseDate(timed ?? day), allDay: timed == nil && day != nil,
                                                           completed: row["completed"] as? Bool ?? false, folder: "Asana")))
                case .clickup:
                    guard let id = row["id"] as? String, let name = row["name"] as? String else { continue }
                    let date = (row["due_date"] as? String).flatMap(Double.init).map { Date(timeIntervalSince1970: $0 / 1000) }
                    let status = (row["status"] as? Object)?["type"] as? String
                    result.append(.init(key: id, item: Item(kind: .task, title: name, body: row["description"] as? String ?? "",
                                                           date: date, completed: status == "closed" || status == "done", folder: "ClickUp")))
                default: break
                }
            }
            if service == .asana {
                offset = (object?["next_page"] as? Object)?["offset"] as? String
                guard let offset else { break }
                guard seen.insert(offset).inserted else { throw PlannerError.message("Asana returned a repeated page.") }
            } else if rows.count < 100 || object?["last_page"] as? Bool == true { break }
            page += 1
        } while true
        return result
    }

    func pushProjectTask(_ service: Connector, entry: ExternalEntry, item: Item, scope: String) async throws {
        let auth = try headers(service)
        let before = entry.item
        var changes: Object = [:]
        var endpoint: URL
        let dueChanged = item.date != before.date || item.allDay != before.allDay
        switch service {
        case .github:
            guard !dueChanged else { throw PlannerError.message("GitHub issues do not have a task due date. Use a planned day in LifeOS.") }
            endpoint = try projectEndpoint(service, scope: scope).appendingPathComponent(entry.aux)
            if item.title != before.title { changes["title"] = item.title }
            if item.body != before.body { changes["body"] = item.body }
            if item.completed != before.completed { changes["state"] = item.completed ? "closed" : "open" }
        case .asana:
            endpoint = URL(string: "https://app.asana.com/api/1.0/tasks")!.appendingPathComponent(entry.key)
            if item.title != before.title { changes["name"] = item.title }
            if item.body != before.body { changes["notes"] = item.body }
            if item.completed != before.completed { changes["completed"] = item.completed }
            if dueChanged {
                if let date = item.date { changes[item.allDay ? "due_on" : "due_at"] = item.allDay ? Item.dayKey(date) : date.ISO8601Format() }
                else { changes[before.allDay ? "due_on" : "due_at"] = NSNull() }
            }
        case .clickup:
            endpoint = URL(string: "https://api.clickup.com/api/v2/task")!.appendingPathComponent(entry.key)
            if item.title != before.title { changes["name"] = item.title }
            if item.body != before.body { changes["description"] = item.body.isEmpty ? " " : item.body }
            if dueChanged {
                changes["due_date"] = item.date.map { Int64($0.timeIntervalSince1970 * 1000) } as Any? ?? NSNull()
                changes["due_date_time"] = !item.allDay
            }
            if item.completed != before.completed {
                let list = try projectEndpoint(service, scope: scope).deletingLastPathComponent()
                let metadata = try await NetworkJSON.request(list, headers: auth, session: session) as? Object
                let states = metadata?["statuses"] as? [Object] ?? []
                guard let name = states.first(where: { $0["type"] as? String == (item.completed ? "closed" : "open") })?["status"] as? String
                else { throw PlannerError.message("The ClickUp list has no matching open or closed status.") }
                changes["status"] = name
            }
        default: throw PlannerError.message("Unsupported task connection.")
        }
        guard !changes.isEmpty else { return }
        _ = try await NetworkJSON.request(endpoint, method: service == .github ? "PATCH" : "PUT", headers: auth,
                                          body: service == .asana ? ["data": changes] : changes, session: session)
    }

    private func projectEndpoint(_ service: Connector, scope: String) throws -> URL {
        let scope = scope.trimmingCharacters(in: .whitespacesAndNewlines)
        switch service {
        case .github:
            let parts = scope.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && $0.allSatisfy { $0.isLetter || $0.isNumber || "-_.".contains($0) } })
            else { throw PlannerError.message("Enter a GitHub repository as owner/name.") }
            return URL(string: "https://api.github.com/repos")!.appendingPathComponent(scope).appendingPathComponent("issues")
        case .asana, .clickup:
            guard !scope.isEmpty && scope.allSatisfy(\.isNumber) else { throw PlannerError.message("Enter the numeric project or list ID.") }
            let base = service == .asana ? "https://app.asana.com/api/1.0/projects" : "https://api.clickup.com/api/v2/list"
            return URL(string: base)!.appendingPathComponent(scope).appendingPathComponent(service == .asana ? "tasks" : "task")
        default: throw PlannerError.message("Unsupported task connection.")
        }
    }
}

extension ConnectorClient {
    private func googleTasksURL(_ scope: String) -> URL {
        URL(string: "https://tasks.googleapis.com/tasks/v1/lists")!
            .appendingPathComponent(scope.isEmpty ? "@default" : scope).appendingPathComponent("tasks")
    }

    func fetchGoogleTasks(scope: String) async throws -> [ExternalEntry] {
        let auth = try await googleTaskHeaders()
        let root = googleTasksURL(scope)
        var result: [ExternalEntry] = [], seen = Set<String>()
        var cursor: String?
        repeat {
            var query = [URLQueryItem(name: "maxResults", value: "100"), .init(name: "showHidden", value: "true")]
            if let cursor { query.append(.init(name: "pageToken", value: cursor)) }
            guard let page = try await NetworkJSON.request(root.appending(queryItems: query), headers: auth, session: session) as? Object else {
                throw PlannerError.message("Invalid Google Tasks response.")
            }
            for row in page["items"] as? [Object] ?? [] {
                guard let id = row["id"] as? String, let name = row["title"] as? String, !name.isEmpty else { continue }
                let due = (row["due"] as? String).flatMap { FoodDate.parse(String($0.prefix(10))) }
                let task = Item(kind: .task, title: name, body: row["notes"] as? String ?? "", date: due,
                                allDay: due != nil, completed: row["status"] as? String == "completed", folder: "Google Tasks")
                result.append(.init(key: id, item: task))
            }
            cursor = page["nextPageToken"] as? String
            if let cursor, !seen.insert(cursor).inserted { throw PlannerError.message("Google Tasks returned a repeated page.") }
        } while cursor != nil
        return result
    }

    func pushGoogleTask(entry: ExternalEntry, item: Item, scope: String) async throws {
        let before = entry.item
        var update: Object = [:]
        if item.title != before.title { update["title"] = item.title }
        if item.body != before.body { update["notes"] = item.body }
        if item.completed != before.completed { update["status"] = item.completed ? "completed" : "needsAction" }
        if item.date != before.date || item.allDay != before.allDay {
            guard item.date == nil || item.allDay else { throw PlannerError.message("Google Tasks supports a due day without a time.") }
            update["due"] = item.date.map { Item.dayKey($0) + "T00:00:00.000Z" } as Any? ?? NSNull()
        }
        guard !update.isEmpty else { return }
        _ = try await NetworkJSON.request(googleTasksURL(scope).appendingPathComponent(entry.key), method: "PATCH",
                                          headers: try await googleTaskHeaders(), body: update, session: session)
    }
}

extension ConnectorClient {
    private func trelloHeaders() throws -> [String: String] {
        let key = try credential("Trello API key"), token = try credential(Connector.trello.rawValue)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.~"))
        guard let escapedKey = key.addingPercentEncoding(withAllowedCharacters: allowed),
              let escapedToken = token.addingPercentEncoding(withAllowedCharacters: allowed) else {
            throw PlannerError.message("Enter the Trello API key and token again.")
        }
        return ["Authorization": "OAuth oauth_consumer_key=\"\(escapedKey)\", oauth_token=\"\(escapedToken)\""]
    }

    func fetchTrello(scope: String) async throws -> [ExternalEntry] {
        guard !scope.isEmpty && scope.allSatisfy({ $0.isLetter || $0.isNumber }) else { throw PlannerError.message("Enter a Trello board ID.") }
        let url = URL(string: "https://api.trello.com/1/boards")!.appendingPathComponent(scope).appendingPathComponent("cards/open")
            .appending(queryItems: [.init(name: "fields", value: "id,name,desc,due,dueComplete,labels")])
        guard let rows = try await NetworkJSON.request(url, headers: trelloHeaders(), session: session) as? [Object] else {
            throw PlannerError.message("Invalid Trello board response.")
        }
        return rows.compactMap { row in
            guard let id = row["id"] as? String, let title = row["name"] as? String else { return nil }
            let tags = (row["labels"] as? [Object] ?? []).compactMap { $0["name"] as? String }.filter { !$0.isEmpty }
            return ExternalEntry(key: id, item: Item(kind: .task, title: title, body: row["desc"] as? String ?? "",
                                                     date: parseDate(row["due"] as? String), completed: row["dueComplete"] as? Bool ?? false,
                                                     folder: "Trello", tags: tags))
        }
    }

    func pushTrello(entry: ExternalEntry, item: Item) async throws {
        let before = entry.item
        var update: Object = [:]
        if item.title != before.title { update["name"] = item.title }
        if item.body != before.body { update["desc"] = item.body }
        if item.completed != before.completed { update["dueComplete"] = item.completed }
        if item.date != before.date || item.allDay != before.allDay {
            guard !item.allDay || item.date == nil else { throw PlannerError.message("Choose a time for the Trello card deadline.") }
            update["due"] = item.date?.ISO8601Format() as Any? ?? NSNull()
        }
        guard !update.isEmpty else { return }
        let url = URL(string: "https://api.trello.com/1/cards")!.appendingPathComponent(entry.key)
        _ = try await NetworkJSON.request(url, method: "PUT", headers: trelloHeaders(), body: update, session: session)
    }
}
