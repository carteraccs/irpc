import Combine
import DiscordSocialKit
import Foundation
import SwiftData

@MainActor
final class DiscordSession: ObservableObject {
    @Published private(set) var manager: DiscordManager
    @Published private(set) var applicationID: UInt64

    init(configuration: DiscordApplicationConfiguration = .load()) {
        applicationID = configuration.activeApplicationID
        manager = DiscordManager(applicationId: configuration.activeApplicationID)
    }

    /// The old client is disconnected before a fresh client is installed.
    func switchApplication(to id: UInt64, context: ModelContext) -> DiscordManager? {
        guard DiscordApplicationConfiguration.requiresSwitch(from: applicationID, to: id) else { return nil }
        manager.shutdown()
        Diagnostics.shared.sessionChanged()
        let next = DiscordManager(applicationId: id)
        next.setModelContext(context)
        applicationID = id
        manager = next
        Diagnostics.shared.log(.info, "Discord application changed; checking its own saved session")
        return next
    }
}
