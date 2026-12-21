import Foundation

/// Stable 6-char lowercase Crockford Base32 task anchor (`^xxxxxx`).
public struct AnchorID: Sendable, Equatable, Hashable, Codable, CustomStringConvertible {
    public static let length = 6
    public static let alphabet = "0123456789abcdefghjkmnpqrstvwxyz"
    private static let lowMask: UInt64 = 0x6DFE_0000_0000_03FF
    private static let highMask: UInt64 = 0x0000_0000_0000_07DF

    public let rawValue: String

    public init?(rawValue: String) {
        let utf8 = rawValue.utf8
        guard utf8.count == Self.length else { return nil }
        for byte in utf8 {
            let shifted = UInt64(byte) &- 48
            let mask = shifted < 64 ? Self.lowMask : Self.highMask
            guard shifted <= 74 && (mask & (1 &<< (shifted & 63))) != 0 else {
                return nil
            }
        }
        self.rawValue = rawValue
    }

    @inline(__always)
    init(validatedRawValue: String) {
        self.rawValue = validatedRawValue
    }

    public var markdownToken: String {
        "^\(rawValue)"
    }

    public var description: String {
        markdownToken
    }
}
