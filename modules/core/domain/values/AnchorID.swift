import Foundation

/// Stable 6-char lowercase Crockford Base32 task anchor (`^xxxxxx`).
public struct AnchorID: Sendable, Equatable, Hashable, Codable, CustomStringConvertible {
    public static let length = 6
    public static let alphabet = "0123456789abcdefghjkmnpqrstvwxyz"
    private static let allowedBytes: Set<UInt8> = Set(alphabet.utf8)

    public let rawValue: String

    public init?(rawValue: String) {
        guard rawValue.utf8.count == Self.length else { return nil }
        for byte in rawValue.utf8 where !Self.allowedBytes.contains(byte) {
            return nil
        }
        self.rawValue = rawValue
    }

    public var markdownToken: String {
        "^\(rawValue)"
    }

    public var description: String {
        markdownToken
    }
}
