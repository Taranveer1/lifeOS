import ManagedSettings
import ManagedSettingsUI
import UIKit

final class ScreenShield: ShieldConfigurationDataSource {
    private var shield: ShieldConfiguration {
        let policy = ScreenStorage.readForShield()
        let title = policy?.status ?? "Protected time"
        var detail = "Open Screen Time in LifeOS to see your tasks and daily budget."
        if let p = policy {
            if let w = p.window, w.ends > .now { detail = "Another session is active until " + w.ends.formatted(date: .omitted, time: .shortened) + "." }
            else if p.used >= p.limit { detail = "You have used your daily budget of \(p.limit) minutes. Your budget resets at midnight." }
            else if !p.outstanding.isEmpty { detail = "\(p.outstanding.count) Today tasks remaining. Finish them in LifeOS before using your time." }
            else if let end = p.cooldown, end > .now { detail = "Take a break until " + end.formatted(date: .omitted, time: .shortened) + ". Then return to LifeOS." }
        }
        return ShieldConfiguration(backgroundBlurStyle: .systemMaterialDark, backgroundColor: UIColor(red: 0.10, green: 0.23, blue: 0.17, alpha: 1),
                            icon: UIImage(systemName: "hourglass.circle.fill"),
                            title: .init(text: title, color: .white),
                            subtitle: .init(text: detail, color: .white),
                            primaryButtonLabel: .init(text: "Choose time in LifeOS", color: .black), primaryButtonBackgroundColor: .white)
    }
    override func configuration(shielding application: Application) -> ShieldConfiguration { shield }
    override func configuration(shielding application: Application, in category: ActivityCategory) -> ShieldConfiguration { shield }
    override func configuration(shielding webDomain: WebDomain) -> ShieldConfiguration { shield }
    override func configuration(shielding webDomain: WebDomain, in category: ActivityCategory) -> ShieldConfiguration { shield }
}
