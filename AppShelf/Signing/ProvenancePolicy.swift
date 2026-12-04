import Foundation

enum ProvenanceState: Sendable {
    case none
    case lastAppShelfInstallation(InstallationProvenance, caveat: String)
    case uncertain(String)
}

enum ProvenancePolicy {
    static let caveat = "This is the last AppShelf installation; a same-ID external replacement may not be detectable."

    static func state(record: InstallationProvenance?, selectedDeviceID: String?,
                      observedDeviceID: String?, observationIsCurrent: Bool) -> ProvenanceState {
        guard let record else { return .none }
        guard observationIsCurrent, let selectedDeviceID, let observedDeviceID,
              selectedDeviceID == observedDeviceID, record.deviceID == selectedDeviceID else {
            return .uncertain("Device observation is missing or conflicts with the last AppShelf installation.")
        }
        return .lastAppShelfInstallation(record, caveat: caveat)
    }
}
