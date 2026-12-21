import Foundation

/// Compact JSONL codec for `_ops_wal/*.jsonl` atomic HLC field mutations.
public enum OpsWalCodec {
    public static let directoryName = "_ops_wal"
    public static let fileExtension = "jsonl"

    private static let decoder = JSONDecoder()
    private static let encoder: JSONEncoder = {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        return enc
    }()

    /// Encodes a single `WalOperation` into compact single-line JSON (without trailing newline).
    public static func encodeOperation(_ operation: WalOperation) throws -> Data {
        do {
            let data = try encoder.encode(operation)
            if data.contains(0x0A) || data.contains(0x0D) {
                throw SyncBusError.ioFailure("Encoded WAL operation unexpectedly contains newline bytes")
            }
            return data
        } catch let busError as SyncBusError {
            throw busError
        } catch {
            throw SyncBusError.ioFailure("Failed to encode WAL operation: \(error.localizedDescription)")
        }
    }

    /// Encodes operations to JSONL bytes; by default strips `localOnly` / privacy-marked entries.
    public static func encodeJSONL(_ operations: [WalOperation], skipIsolated: Bool = true) throws -> Data {
        var buffer = Data()
        for op in operations {
            if skipIsolated && SpoolCodec.requiresIsolation(op) {
                continue
            }
            let line = try encodeOperation(op)
            buffer.append(line)
            buffer.append(0x0A)
        }
        return buffer
    }

    /// Strictly decodes JSONL bytes into `WalOperation` entries, failing on any malformed line.
    public static func decodeJSONL(_ data: Data) throws -> [WalOperation] {
        guard let text = String(data: data, encoding: .utf8) else {
            throw SyncBusError.invalidWALLine(line: 1, reason: "Invalid UTF-8")
        }
        var operations: [WalOperation] = []
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        for (index, rawLine) in lines.enumerated() {
            let trimmed = rawLine.trimmingCharacters(in: CharacterSet(charactersIn: "\r \t"))
            if trimmed.isEmpty { continue }
            guard let lineData = trimmed.data(using: .utf8) else {
                throw SyncBusError.invalidWALLine(line: index + 1, reason: "Invalid UTF-8 line")
            }
            do {
                operations.append(try decoder.decode(WalOperation.self, from: lineData))
            } catch {
                throw SyncBusError.invalidWALLine(line: index + 1, reason: error.localizedDescription)
            }
        }
        return operations
    }

    /// Lenient JSONL decoder returning valid operations alongside line-level decode failures.
    public static func decodeJSONLLenient(
        _ data: Data
    ) -> (operations: [WalOperation], errors: [(line: Int, raw: String)]) {
        guard let text = String(data: data, encoding: .utf8) else {
            return ([], [(line: 1, raw: "<invalid-utf8>")])
        }
        var operations: [WalOperation] = []
        var errors: [(line: Int, raw: String)] = []
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        for (index, rawLine) in lines.enumerated() {
            let trimmed = rawLine.trimmingCharacters(in: CharacterSet(charactersIn: "\r \t"))
            if trimmed.isEmpty { continue }
            guard let lineData = trimmed.data(using: .utf8),
                  let op = try? decoder.decode(WalOperation.self, from: lineData) else {
                errors.append((line: index + 1, raw: trimmed))
                continue
            }
            operations.append(op)
        }
        return (operations, errors)
    }
}
