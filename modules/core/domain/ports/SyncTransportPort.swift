import Foundation

/// Atomic field-level sync envelope exchanged across isolated sync transports.
public struct SyncEnvelope: Sendable, Equatable, Codable {
    public let anchorID: AnchorID
    public let hlcTimestamp: String
    public let payload: Data

    public init(anchorID: AnchorID, hlcTimestamp: String, payload: Data) {
        self.anchorID = anchorID
        self.hlcTimestamp = hlcTimestamp
        self.payload = payload
    }
}

/// Core sync transport boundary (file bus in M1; optional CloudKit delta in M5).
public protocol SyncTransportPort: Sendable {
    func publish(_ envelope: SyncEnvelope) async throws
    func pullPending() async throws -> [SyncEnvelope]
}
