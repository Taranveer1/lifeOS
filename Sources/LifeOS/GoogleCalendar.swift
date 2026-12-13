import AppKit
import Network
import CryptoKit

/// Google desktop OAuth uses a short-lived callback bound to IPv4 loopback.
final class DesktopOAuthCallback: @unchecked Sendable {
    private var finished = false
    private var redirect = ""
    let listener: NWListener
    private let queue = DispatchQueue(label:"app.lifeos.google-callback")
    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host:"127.0.0.1",port:.any)
        listener = try NWListener(using:parameters)
    }
    func authorize(client: String, verifier: String, state: String, scope: String, microsoft: Bool = false) async throws -> (String,String) {
        try await withCheckedThrowingContinuation { continuation in
            @Sendable func finish(_ result: Result<(String,String),Error>) {
                guard !self.finished else { return }; self.finished = true; self.listener.cancel(); continuation.resume(with:result)
            }
            listener.stateUpdateHandler = { status in
                switch status {
                case .ready:
                    guard let port = self.listener.port else { finish(.failure(PlannerError.message("Could not start the sign-in callback."))); return }
                    self.redirect = "http://127.0.0.1:\(port.rawValue)/"
                    var url = URLComponents(string:"https://accounts.google.com/o/oauth2/v2/auth")!
                    let challenge = Data(SHA256.hash(data:Data(verifier.utf8))).base64EncodedString().replacingOccurrences(of:"+",with:"-").replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"=",with:"")
                    var fields = ["client_id":client,"redirect_uri":self.redirect,"response_type":"code","scope":scope,"access_type":"offline","prompt":"consent","code_challenge":challenge,"code_challenge_method":"S256","state":state]
                    if microsoft {
                        url = URLComponents(string: "https://login.microsoftonline.com/common/oauth2/v2.0/authorize")!
                        fields.removeValue(forKey: "access_type")
                        fields["prompt"] = "select_account"
                    }
                    url.queryItems = fields.map { URLQueryItem(name:$0.key,value:$0.value) }
                    let authURL = url.url!
                    DispatchQueue.main.async { NSWorkspace.shared.open(authURL) }
                case .failed(let error): finish(.failure(error))
                default: break
                }
            }
            listener.newConnectionHandler = { connection in
                connection.start(queue:self.queue)
                connection.receive(minimumIncompleteLength:1,maximumLength:16384) { data,_,_,_ in
                    guard let data, let first = String(data:data,encoding:.utf8)?.components(separatedBy:"\r\n").first,
                          let path = first.split(separator:" ").dropFirst().first,
                          let parts = URLComponents(string:"http://127.0.0.1" + path),
                          parts.queryItems?.first(where:{ $0.name == "state" })?.value == state else { connection.cancel(); return }
                    let code = parts.queryItems?.first(where:{ $0.name == "code" })?.value
                    let text = code == nil ? "Authorization was canceled." : "You can return to LifeOS."
                    let response = "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nConnection: close\r\nContent-Length: \(text.utf8.count)\r\n\r\n" + text
                    connection.send(content:Data(response.utf8),completion:.contentProcessed { _ in
                        connection.cancel()
                        if let code { finish(.success((code,self.redirect))) } else { finish(.failure(PlannerError.message(text))) }
                    })
                }
            }
            listener.start(queue:queue)
            queue.asyncAfter(deadline:.now()+180) { finish(.failure(PlannerError.message("Sign-in timed out."))) }
        }
    }
}
enum GoogleCalendarAPI {
    typealias Object = [String:Any]
    static func signIn(client: String, secret: String, tasks: Bool = false) async throws {
        let service = tasks ? "Google Tasks" : "Google Calendar"
        let scope = tasks ? "https://www.googleapis.com/auth/tasks" : "https://www.googleapis.com/auth/calendar.events https://www.googleapis.com/auth/calendar.calendarlist.readonly"
        let verifier = UUID().uuidString + UUID().uuidString
        let (code,redirect) = try await DesktopOAuthCallback().authorize(client:client,verifier:verifier,state:UUID().uuidString,scope:scope)
        var args = ["client_id":client,"grant_type":"authorization_code","code":code,"code_verifier":verifier,"redirect_uri":redirect]
        if !secret.isEmpty { args["client_secret"] = secret }
        let result = try await token(args)
        guard let refresh = result["refresh_token"] as? String else { throw PlannerError.message("Google did not issue an offline token.") }
        try Vault.set(refresh,for:service + " refresh"); try Vault.set(secret,for:service + " client secret")
        UserDefaults.standard.set(client,forKey:tasks ? "google.tasks.client" : "google.client")
    }
    private static func token(_ values:[String:String]) async throws -> Object {
        var request = URLRequest(url:URL(string:"https://oauth2.googleapis.com/token")!); request.httpMethod = "POST"
        var form = URLComponents(); form.queryItems = values.map { URLQueryItem(name:$0.key,value:$0.value) }
        request.httpBody = form.percentEncodedQuery?.replacingOccurrences(of:"+",with:"%2B").data(using:.utf8)
        request.setValue("application/x-www-form-urlencoded",forHTTPHeaderField:"Content-Type")
        let (data,response) = try await URLSession.shared.data(for:request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, let obj = try JSONSerialization.jsonObject(with:data) as? Object else { throw PlannerError.message("Google sign-in failed. Check your desktop OAuth client and authorized test user.") }
        return obj
    }
    static func headers() async throws -> [String:String] { try await headers(tasks: false) }
    static func headers(tasks: Bool) async throws -> [String:String] {
        let service = tasks ? "Google Tasks" : "Google Calendar"
        var args = ["client_id":UserDefaults.standard.string(forKey:tasks ? "google.tasks.client" : "google.client") ?? "","grant_type":"refresh_token","refresh_token":try Vault.get(service + " refresh")]
        if let secret = try? Vault.get(service + " client secret") { args["client_secret"] = secret }
        let result = try await token(args)
        guard let access = result["access_token"] as? String else { throw PlannerError.message("Reconnect " + service + ".") }
        return ["Authorization":"Bearer " + access]
    }
    static func calendars() async throws -> [Object] {
        try await calendars(headers: headers(), session: .shared)
    }
    private static func calendars(headers: [String:String], session: URLSession) async throws -> [Object] {
        try await pages(URL(string:"https://www.googleapis.com/calendar/v3/users/me/calendarList")!,params:[],headers:headers,session:session)
    }
    private static func eventsURL(_ scope:String) -> URL {
        URL(string:"https://www.googleapis.com/calendar/v3/calendars")!.appendingPathComponent(scope).appendingPathComponent("events")
    }
    private static func pages(_ url:URL,params:[URLQueryItem],headers:[String:String],session:URLSession) async throws -> [Object] {
        var entries: [Object] = []; var next: String?
        repeat {
            var address = URLComponents(url:url,resolvingAgainstBaseURL:false)!
            address.queryItems = params + (next.map { [URLQueryItem(name:"pageToken",value:$0)] } ?? [])
            let obj = try await NetworkJSON.request(address.url!,headers:headers,session:session) as? Object
            guard let list = obj?["items"] as? [Object] else { throw PlannerError.message("Invalid Google Calendar response.") }
            entries += list; next = obj?["nextPageToken"] as? String
        } while next != nil
        return entries
    }
    static func events(_ scope:String, headers:[String:String], session:URLSession) async throws -> [ExternalEntry] {
        let calendars = try await calendars(headers:headers, session:session)
        guard let calendar = calendars.first(where:{ ($0["id"] as? String) == scope || (scope == "primary" && $0["primary"] as? Bool == true) }), let id = calendar["id"] as? String else { throw PlannerError.message("Choose a calendar from the connected Google account.") }
        let year = 365.0*86400
        let params = ["timeMin":Date.now.addingTimeInterval(-year).ISO8601Format(),"timeMax":Date.now.addingTimeInterval(year).ISO8601Format(),"singleEvents":"true","maxResults":"2500"].map { URLQueryItem(name:$0.key,value:$0.value) }
        let rows = try await pages(eventsURL(id),params:params,headers:headers,session:session)
        return rows.compactMap { row in
            guard let uid = row["id"] as? String, let start = row["start"] as? Object, let end = row["end"] as? Object else { return nil }
            var item = Item(kind:.event,title:row["summary"] as? String ?? "Busy",body:row["description"] as? String ?? "",date:date(start),end:date(end),allDay:start["date"] != nil,timeZone:start["timeZone"] as? String)
            item.availableDuringEvent = row["transparency"] as? String == "transparent" || row["status"] as? String == "cancelled"
            item.readOnly = !["owner","writer"].contains(calendar["accessRole"] as? String ?? "")
            return ExternalEntry(key:id + "|" + uid,item:item,aux:uid)
        }
    }
    private static func date(_ object:Object) -> Date? {
        if let text = object["dateTime"] as? String { return try? Date(text,strategy:.iso8601) }
        let formatter = DateFormatter(); formatter.locale = Locale(identifier:"en_US_POSIX"); formatter.dateFormat = "yyyy-MM-dd"
        return (object["date"] as? String).flatMap(formatter.date(from:))
    }
    static func push(_ local:Item, entry:ExternalEntry, headers:[String:String], session:URLSession) async throws {
        guard !entry.item.readOnly, let start = local.date, let end = local.end else { throw PlannerError.message("Cannot edit this Google event.") }
        let id = String(entry.key.dropLast(entry.aux.count+1))
        func stamp(_ date:Date) -> Object { local.allDay ? ["date":Item.dayKey(date)] : ["dateTime":date.ISO8601Format(),"timeZone":local.timeZone ?? TimeZone.current.identifier] }
        _ = try await NetworkJSON.request(eventsURL(id).appendingPathComponent(entry.aux),method:"PATCH",headers:headers,body:["summary":local.title,"description":local.body,"start":stamp(start),"end":stamp(end)],session:session)
    }
}
