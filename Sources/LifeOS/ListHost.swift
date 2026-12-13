import AppKit
import Darwin

@MainActor final class ListHost {
    static let shared = ListHost()
    private var server: Process?
    private var address: String?
    private var keyCache: String?
    private var termination: NSObjectProtocol?

    private var startup: Task<(String, String), Error>?

    func start(defaults: UserDefaults) async throws -> (String, String) {
        if server?.isRunning == true, let address, let keyCache { return (address, keyCache) }
        if let startup { return try await startup.value }
        let task = Task { try await launch(defaults: defaults) }
        startup = task
        defer { startup = nil }
        return try await task.value
    }

    private func launch(defaults: UserDefaults) async throws -> (String, String) {
        if server?.isRunning == true, let address, let keyCache { return (address, keyCache) }
        let keyName = "Local list server creation key"
        let key: String
        if try Vault.contains(keyName) { key = try Vault.get(keyName) }
        else { key = UUID().uuidString + UUID().uuidString; try Vault.set(key, for: keyName) }

        guard let script = Bundle.main.url(forResource: "lifeos-list-server", withExtension: "py") else {
            throw PlannerError.message("Open the packaged LifeOS app to host lists on this Mac.")
        }
        let folder = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("LifeOS List Server", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let child = Process(), output = Pipe()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        child.arguments = [script.path]
        child.environment = ["LIFEOS_DB": folder.appendingPathComponent("lists.sqlite").path, "LIFEOS_CREATE_KEY": key,
                             "PORT": String(defaults.integer(forKey: "lists.host.port")), "PATH": "/usr/bin:/bin"]
        child.standardOutput = output; child.standardError = FileHandle.nullDevice
        try child.run()
        let handle = output.fileHandleForReading
        let line = await Task.detached {
            var descriptor = pollfd(fd: handle.fileDescriptor, events: Int16(POLLIN), revents: 0)
            guard poll(&descriptor, 1, 6000) > 0 else { return "" }
            return String(decoding: handle.availableData, as: UTF8.self)
        }.value
        guard line.hasPrefix("Listening on "), let text = line.split(separator: " ").last,
              let url = try? ListService.address(String(text)), let port = url.port else {
            if child.isRunning { child.terminate() }
            throw PlannerError.message("Could not start the local list service. Check Python 3 and the saved port.")
        }
        server = child; address = url.absoluteString; keyCache = key
        defaults.set(port, forKey: "lists.host.port")
        if let termination { NotificationCenter.default.removeObserver(termination) }
        termination = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak child] _ in
            if child?.isRunning == true { child?.terminate() }
        }
        return (url.absoluteString, key)
    }
}
