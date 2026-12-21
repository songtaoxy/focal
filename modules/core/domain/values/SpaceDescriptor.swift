import Foundation

/// Isolated workspace descriptor supporting Multi-Space local repos & sync buses.
public struct SpaceDescriptor: Sendable, Equatable, Hashable, Codable, Identifiable {
    public let id: String
    public let name: String
    public let repoPath: String
    public let syncBusPath: String
    public let isDefault: Bool

    public init(
        id: String,
        name: String,
        repoPath: String,
        syncBusPath: String,
        isDefault: Bool = false
    ) {
        self.id = id
        self.name = name
        self.repoPath = repoPath
        self.syncBusPath = syncBusPath
        self.isDefault = isDefault
    }
}
