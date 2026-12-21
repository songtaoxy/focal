import Foundation

/// Generates and validates 6-character lowercase Crockford Base32 task anchors (`^xxxxxx`).
public struct CrockfordBase32Generator: Sendable {
    private static let alphabetBytes: [UInt8] = Array(AnchorID.alphabet.utf8)

    // Bitmask for lowercase Crockford Base32 bytes shifted by -48 ('0' = 0x30):
    // '0'..'9' (bits 0..9), 'a'..'h' (bits 49..56), 'j','k' (58..59), 'm','n' (61..62),
    // 'p'..'t' (64..68), 'v'..'z' (70..74).
    private static let lowMask: UInt64 = 0x6DFE_0000_0000_03FF  // bits 0..63
    private static let highMask: UInt64 = 0x0000_0000_0000_07DF // bits 64..127

    public init() {}

    /// Generates a new random 6-char lowercase Crockford Base32 `AnchorID`.
    public func generate() -> AnchorID {
        var rng = SystemRandomNumberGenerator()
        return Self.encode(value: UInt32(rng.next() & 0x3FFF_FFFF))
    }

    /// Deterministically encodes the lower 30 bits of `value` into a 6-char `AnchorID`.
    public static func encode(value: UInt32) -> AnchorID {
        var bytes = [UInt8](repeating: 0, count: AnchorID.length)
        var n = value
        for i in stride(from: AnchorID.length - 1, through: 0, by: -1) {
            bytes[i] = alphabetBytes[Int(n & 31)]
            n >>= 5
        }
        return AnchorID(rawValue: String(decoding: bytes, as: UTF8.self))!
    }

    /// Branchless bitmask check for a single Crockford Base32 byte.
    @inline(__always)
    public static func isValidByte(_ byte: UInt8) -> Bool {
        let shifted = UInt64(byte) &- 48
        let mask = shifted < 64 ? lowMask : highMask
        return shifted <= 74 && (mask & (1 &<< (shifted & 63))) != 0
    }

    /// Zero-allocation bitmask validation for a 6-byte slice.
    @inline(__always)
    public static func isValidBytes(
        in buffer: UnsafeBufferPointer<UInt8>,
        start: Int,
        end: Int
    ) -> Bool {
        guard end - start == AnchorID.length, let base = buffer.baseAddress else { return false }
        return isValidByte(base[start]) &&
               isValidByte(base[start + 1]) &&
               isValidByte(base[start + 2]) &&
               isValidByte(base[start + 3]) &&
               isValidByte(base[start + 4]) &&
               isValidByte(base[start + 5])
    }
}
