import DeviceActivity

final class ScreenMonitor: DeviceActivityMonitor {
    override func intervalDidStart(for activity: DeviceActivityName) {
        _ = try? ScreenStorage.access { _ in }
    }

    override func intervalDidEnd(for activity: DeviceActivityName) {
        _ = try? ScreenStorage.access { state in
            if state?.window?.monitor == activity || state?.activity == activity {
                state?.window = nil
            }
        }
    }
}
