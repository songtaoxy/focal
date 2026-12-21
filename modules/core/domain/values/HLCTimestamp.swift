import Foundation

/// Hybrid Logical Clock timestamp for deterministic, conflict-free LWW field merges.
/// Canonical encoding: `<16-hex physicalMs>-<4-hex logical>-<nodeID>`.
public struct HLCTimestamp: Sendable, Equatable, Hashable, Codable, Comparable, CustomStringConvertible {
    public let physicalMs: UInt64
    public let logical: UInt16
    public let nodeID: String

    public init(physicalMs: UInt64, logical: UInt16 = 0, nodeID: String) {
        self.physicalMs = physicalMs
        self.logical = logical
        self.nodeID = nodeID
    }

    public var canonicalString: String {
        String(format: "%016llx-%04x-%@", physicalMs, logical, nodeID)
    }

    public var description: String {
        canonicalString
    }

    public init?(canonicalString: String) {
        let parts = canonicalString.split(separator: "-", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts[0].count == 16,
              parts[1].count == 4,
              !parts[2].isEmpty,
              let ms = UInt64(parts[0], radix: 16),
              let seq = UInt16(parts[1], radix: 16) else {
            return nil
        }
        self.physicalMs = ms
        self.logical = seq
        self.nodeID = String(parts[2])
    }

    /// Generates the next strictly monotonic timestamp for a local mutation.
    public func tick(nowMs: UInt64) -> HLCTimestamp {
        if nowMs > physicalMs {
            return HLCTimestamp(physicalMs: nowMs, logical: 0, nodeID: nodeID)
        }
        let nextLogical = logical == UInt16.max ? logical : logical &+ 1
        return HLCTimestamp(physicalMs: physicalMs, logical: nextLogical, nodeID: nodeID)
    }

    /// Advances the local clock after observing a remote timestamp.
    public func merge(remote: HLCTimestamp, nowMs: UInt64) -> HLCTimestamp {
        let maxPhysical = max(max(physicalMs, remote.physicalMs), nowMs)
        let nextLogical: UInt16
        if maxPhysical == physicalMs && maxPhysical == remote.physicalMs {
            nextLogical = max(logical, remote.logical) &+ 1
        } else if maxPhysical == physicalMs {
            nextLogical = logical &+ 1
        } else if maxPhysical == remote.physicalMs {
            nextLogical = remote.logical &+ 1
        } else {
            nextLogical = 0
        }
        return HLCTimestamp(physicalMs: maxPhysical, logical: nextLogical, nodeID: nodeID)
    }

    public static func < (lhs: HLCTimestamp, rhs: HLCTimestamp) -> Bool {
        if lhs.physicalMs != rhs.physicalMs { return lhs.physicalMs < rhs.physicalMs }
        if lhs.logical != rhs.logical { return lhs.logical < rhs.logical }
        return lhs.nodeID < rhs.nodeID
    }
}
