import Foundation

/// Per-document COW intern cache avoiding repeated heap allocations for identical tags, columns, and dates.
final class ParseScratchCache {
    static let slotCount = 128

    struct TagSlot {
        var bytes: UInt64
        var len: Int
        var value: [String]
    }
    struct ColSlot {
        var keyBytes: UInt64
        var valBytes: UInt64
        var keyLen: Int
        var valLen: Int
        var value: [String: String]
    }
    struct DateSlot {
        var lo: UInt64
        var hi: UInt64
        var len: Int
        var value: String
    }

    private let tagSlots: UnsafeMutablePointer<TagSlot>
    private let colSlots: UnsafeMutablePointer<ColSlot>
    private let dateSlots: UnsafeMutablePointer<DateSlot>

    init() {
        let n = Self.slotCount
        tagSlots = .allocate(capacity: n)
        colSlots = .allocate(capacity: n)
        dateSlots = .allocate(capacity: n)
        for i in 0..<n {
            tagSlots.advanced(by: i).initialize(to: TagSlot(bytes: 0, len: -1, value: []))
            colSlots.advanced(by: i).initialize(to: ColSlot(keyBytes: 0, valBytes: 0, keyLen: -1, valLen: -1, value: [:]))
            dateSlots.advanced(by: i).initialize(to: DateSlot(lo: 0, hi: 0, len: -1, value: ""))
        }
    }

    deinit {
        let n = Self.slotCount
        tagSlots.deinitialize(count: n)
        tagSlots.deallocate()
        colSlots.deinitialize(count: n)
        colSlots.deallocate()
        dateSlots.deinitialize(count: n)
        dateSlots.deallocate()
    }

    @inline(__always)
    static func pack8(_ b: UnsafeBufferPointer<UInt8>, _ s: Int, _ len: Int) -> UInt64 {
        guard let base = b.baseAddress else { return 0 }
        if s + 8 <= b.count {
            let word = UInt64(littleEndian: UnsafeRawPointer(base + s).loadUnaligned(as: UInt64.self))
            return len == 8 ? word : (word & ((1 &<< (len &* 8)) &- 1))
        }
        var v: UInt64 = 0
        for i in 0..<len { v |= UInt64(base[s + i]) &<< (i &* 8) }
        return v
    }

    @inline(__always)
    static func mixSlot(_ key: UInt64) -> Int {
        Int(((key ^ (key &>> 32)) &* 0x9E37_79B9_7F4A_7C15) &>> 57)
    }

    @inline(__always)
    func singleTag(_ b: UnsafeBufferPointer<UInt8>, _ s: Int, _ e: Int) -> [String] {
        let len = e - s
        if len <= 8 {
            let key = Self.pack8(b, s, len)
            let slot = tagSlots.advanced(by: Self.mixSlot(key))
            if slot.pointee.len == len && slot.pointee.bytes == key {
                return slot.pointee.value
            }
            let arr = [UTF8LineScanner.decodeValidatedString(in: b, start: s, end: e)]
            slot.pointee = TagSlot(bytes: key, len: len, value: arr)
            return arr
        }
        return [UTF8LineScanner.decodeValidatedString(in: b, start: s, end: e)]
    }

    @inline(__always)
    func singleColumn(
        _ b: UnsafeBufferPointer<UInt8>, _ ks: Int, _ ke: Int, _ vs: Int, _ ve: Int
    ) -> [String: String] {
        let kLen = ke - ks, vLen = ve - vs
        if kLen <= 8 && vLen <= 8 {
            let kPack = Self.pack8(b, ks, kLen)
            let vPack = Self.pack8(b, vs, vLen)
            let slot = colSlots.advanced(by: Self.mixSlot(kPack ^ (vPack &* 0xBF58_476D_1CE4_E5B9)))
            if slot.pointee.keyLen == kLen && slot.pointee.valLen == vLen &&
               slot.pointee.keyBytes == kPack && slot.pointee.valBytes == vPack {
                return slot.pointee.value
            }
            let dict = [
                UTF8LineScanner.decodeValidatedString(in: b, start: ks, end: ke):
                UTF8LineScanner.decodeValidatedString(in: b, start: vs, end: ve)
            ]
            slot.pointee = ColSlot(keyBytes: kPack, valBytes: vPack, keyLen: kLen, valLen: vLen, value: dict)
            return dict
        }
        return [
            UTF8LineScanner.decodeValidatedString(in: b, start: ks, end: ke):
            UTF8LineScanner.decodeValidatedString(in: b, start: vs, end: ve)
        ]
    }

    @inline(__always)
    func internShortString(_ b: UnsafeBufferPointer<UInt8>, _ s: Int, _ e: Int) -> String {
        let len = e - s
        if len > 0 && len <= 16 {
            let lo = Self.pack8(b, s, min(8, len))
            let hi = len > 8 ? Self.pack8(b, s + 8, len - 8) : 0
            let slot = dateSlots.advanced(by: Self.mixSlot(lo ^ (hi &* 0xBF58_476D_1CE4_E5B9)))
            if slot.pointee.len == len && slot.pointee.lo == lo && slot.pointee.hi == hi {
                return slot.pointee.value
            }
            let str = UTF8LineScanner.decodeValidatedString(in: b, start: s, end: e)
            slot.pointee = DateSlot(lo: lo, hi: hi, len: len, value: str)
            return str
        }
        return UTF8LineScanner.decodeValidatedString(in: b, start: s, end: e)
    }
}
