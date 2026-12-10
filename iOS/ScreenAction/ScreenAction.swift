import Foundation
import ManagedSettings

final class ScreenAction: ShieldActionDelegate {
    private func respond(to action: ShieldAction, target: ScreenTarget?, completion: @escaping (ShieldActionResponse) -> Void) {
        guard action == .primaryButtonPressed else { completion(.close); return }
        do {
            try ScreenStorage.access { policy in
                policy?.request = ShieldRequest(id: UUID(), target: target)
            }
            if #available(iOS 26.5, *) { completion(.openParentalControlsApp) }
            else { completion(.close) }
        } catch { completion(.close) }
    }

    override func handle(action: ShieldAction, for application: ApplicationToken, completionHandler: @escaping (ShieldActionResponse) -> Void) {
        respond(to: action, target: .app(application), completion: completionHandler)
    }
    override func handle(action: ShieldAction, for webDomain: WebDomainToken, completionHandler: @escaping (ShieldActionResponse) -> Void) {
        respond(to: action, target: .site(webDomain), completion: completionHandler)
    }
    override func handle(action: ShieldAction, for category: ActivityCategoryToken, completionHandler: @escaping (ShieldActionResponse) -> Void) {
        respond(to: action, target: nil, completion: completionHandler)
    }
}
