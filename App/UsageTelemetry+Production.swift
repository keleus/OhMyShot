import Foundation
import OMSCore

extension UsageTelemetry {
    /// Disabled in this fork: never collect or upload usage telemetry.
    static func production(settings _: SettingsStore) -> UsageTelemetry? {
        nil
    }
}
