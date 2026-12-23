import Foundation
import Testing
@testable import FocalCore

@Suite("Focal Sync Bus, HLC CRDT & Privacy Isolation")
struct FocalSyncBusTests {
    private struct GoldenFixture: Codable {
        struct RawOperation: Codable {
            let opID: String
            let anchorID: String
            let field: String
            let columnKey: String?
            let value: String?
            let hlc: String
            let deviceID: String
            let localOnly: Bool

            func toDomain() throws -> WalOperation {
                let anchor = try #require(AnchorID(rawValue: anchorID))
                let fieldName = try #require(WalFieldName(rawValue: field))
                let timestamp = try #require(HLCTimestamp(canonicalString: hlc))
                return WalOperation(
                    opID: opID,
                    anchorID: anchor,
                    field: fieldName,
                    columnKey: columnKey,
                    value: value,
                    hlc: timestamp,
                    deviceID: deviceID,
                    localOnly: localOnly
                )
            }
        }
        struct ExpectedWinner: Codable {
            let anchorID: String
            let field: String
            let value: String
            let hlc: String
        }
        struct Scenario: Codable {
            let name: String
            let operations: [RawOperation]
            let expectedWinner: ExpectedWinner?

            func domainOperations() throws -> [WalOperation] {
                try operations.map { try $0.toDomain() }
            }
        }
        let scenarios: [Scenario]
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("focal-sync-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func loadGoldenFixture() throws -> GoldenFixture {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("fixtures/golden-repo/wal-conflicts.json")
        return try JSONDecoder().decode(GoldenFixture.self, from: Data(contentsOf: url))
    }

    @Test("Golden WAL scenarios satisfy idempotence, commutativity, and associativity")
    func goldenWalCrdtLaws() throws {
        let fixture = try loadGoldenFixture()
        let sameField = try #require(fixture.scenarios.first { $0.name == "same-field-concurrent-status" })
        let tieBreak = try #require(fixture.scenarios.first { $0.name == "tie-break-by-node-id" })
        let disjoint = try #require(fixture.scenarios.first { $0.name == "disjoint-fields-preserve-both" })
        let privateOp = try #require(fixture.scenarios.first { $0.name == "private-local-only-isolation" })

        // Same-field LWW winner & commutativity
        let sameFieldOps = try sameField.domainOperations()
        let m1 = FieldLevelCRDTMerger.merge(sameFieldOps)
        let m1Rev = FieldLevelCRDTMerger.merge(sameFieldOps.reversed())
        #expect(m1 == m1Rev)
        let a1 = try #require(AnchorID(rawValue: "1c2d3f"))
        #expect(m1[a1]?.value(for: .status) == sameField.expectedWinner?.value)

        // Idempotence: duplicating operations yields identical state
        let m1Dup = FieldLevelCRDTMerger.merge(sameFieldOps + sameFieldOps)
        #expect(m1Dup == m1)

        // Tie-break by nodeID & commutativity
        let tieBreakOps = try tieBreak.domainOperations()
        let m2 = FieldLevelCRDTMerger.merge(tieBreakOps)
        let m2Rev = FieldLevelCRDTMerger.merge(tieBreakOps.reversed())
        #expect(m2 == m2Rev)
        let a2 = try #require(AnchorID(rawValue: "0a1b2c"))
        #expect(m2[a2]?.value(for: .priority) == tieBreak.expectedWinner?.value)

        // Disjoint fields preserve both
        let disjointOps = try disjoint.domainOperations()
        let m3 = FieldLevelCRDTMerger.merge(disjointOps)
        let a3 = try #require(AnchorID(rawValue: "1c2d40"))
        #expect(m3[a3]?.value(for: .due) == "2026-12-24")
        #expect(m3[a3]?.value(for: .customColumn, columnKey: "module") == "perf")

        // Associativity: ((A ⊕ B) ⊕ C) == (A ⊕ (B ⊕ C))
        let left = FieldLevelCRDTMerger.mergeStates(FieldLevelCRDTMerger.mergeStates(m1, m2), m3)
        let right = FieldLevelCRDTMerger.mergeStates(m1, FieldLevelCRDTMerger.mergeStates(m2, m3))
        #expect(left == right)

        // Private/localOnly isolation strips private fixture operation
        let privateOps = try privateOp.domainOperations()
        #expect(FieldLevelCRDTMerger.merge(privateOps).isEmpty)
        #expect(FieldLevelCRDTMerger.merge(privateOps, includeLocalOnly: true).count == 1)
    }

    @Test("AtomicFileWriter commits cleanly without leftover temp files")
    func atomicFileWriterOverwrite() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let target = dir.appendingPathComponent("manifest.json")
        try AtomicFileWriter.write(Data("v1".utf8), to: target)
        #expect(try Data(contentsOf: target) == Data("v1".utf8))

        try AtomicFileWriter.write(Data("version-two".utf8), to: target)
        #expect(try Data(contentsOf: target) == Data("version-two".utf8))

        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(files == ["manifest.json"])
    }

    @Test("FileBusSyncTransport enforces #private/@local isolation and mirror exclusions")
    func privacyAndMirrorIsolation() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let transport = FileBusSyncTransport(busRootURL: dir, spaceID: "default", deviceID: "mac")
        let anchor = try #require(AnchorID(rawValue: "2e3f4g"))
        let hlc = HLCTimestamp(physicalMs: 1_797_000_000_001, logical: 1, nodeID: "mac")

        let privateOp = WalOperation(
            opID: "p1", anchorID: anchor, field: .title,
            value: "Rotate key #private", hlc: hlc, deviceID: "mac", localOnly: false
        )
        let localTagEnv = SyncEnvelope(
            anchorID: anchor, hlcTimestamp: hlc.canonicalString,
            payload: Data("buy coffee @LOCAL".utf8)
        )
        let localOnlyEnv = SyncEnvelope(
            anchorID: anchor, hlcTimestamp: hlc.canonicalString,
            payload: try JSONEncoder().encode(
                WalOperation(
                    opID: "p2", anchorID: anchor, field: .title,
                    value: "safe text", hlc: hlc, deviceID: "mac", localOnly: true
                )
            )
        )

        await #expect(throws: SyncBusError.privacyCircuitBreakerTripped(anchor)) {
            try await transport.publishOperation(privateOp)
        }
        await #expect(throws: SyncBusError.privacyCircuitBreakerTripped(anchor)) {
            try await transport.publish(localTagEnv)
        }
        await #expect(throws: SyncBusError.privacyCircuitBreakerTripped(anchor)) {
            try await transport.publish(localOnlyEnv)
        }

        // Valid envelope + mirror exclusion rules
        let safeOp = WalOperation(
            opID: "s1", anchorID: anchor, field: .status,
            value: "done", hlc: hlc, deviceID: "mac", localOnly: false
        )
        let safeEnv = SyncEnvelope(
            anchorID: anchor, hlcTimestamp: hlc.canonicalString,
            payload: try JSONEncoder().encode(safeOp)
        )
        try await transport.publish(safeEnv)
        try await transport.publishOperation(safeOp)

        let pending = try await transport.pullPending()
        #expect(pending == [safeEnv])
        let walOps = try await transport.pullWalOperations()
        #expect(walOps == [safeOp])

        // Forbidden `.git` and `.sqlite` entries rejected
        await #expect(throws: SyncBusError.forbiddenMirrorEntry(".git/config")) {
            try await transport.mirrorFile(relativePath: ".git/config", content: Data("x".utf8))
        }
        await #expect(throws: SyncBusError.forbiddenMirrorEntry("index.sqlite")) {
            try await transport.mirrorFile(relativePath: "index.sqlite", content: Data("x".utf8))
        }
        await #expect(throws: SyncBusError.pathTraversalDetected("../escape.md")) {
            try await transport.mirrorFile(relativePath: "../escape.md", content: Data("x".utf8))
        }

        try await transport.mirrorFile(relativePath: "areas/work/a.md", content: Data("hello".utf8))
        let manifest = try await transport.manifestStore.load()
        #expect(manifest.mirrorChecksums["areas/work/a.md"] != nil)
        #expect(manifest.walWatermarks["mac"] == hlc.canonicalString)
    }

    @Test("OpsWalCodec round-trips JSONL and QuarantineManager isolates corrupt envelopes")
    func walCodecAndQuarantine() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let anchor = try #require(AnchorID(rawValue: "0a1b2c"))
        let hlc = HLCTimestamp(physicalMs: 1_797_000_000_010, logical: 0, nodeID: "ios")
        let pubOp = WalOperation(opID: "o1", anchorID: anchor, field: .status, value: "doing", hlc: hlc, deviceID: "ios")
        let privOp = WalOperation(opID: "o2", anchorID: anchor, field: .title, value: "secret #private", hlc: hlc, deviceID: "ios")

        let encoded = try OpsWalCodec.encodeJSONL([pubOp, privOp], skipIsolated: true)
        let decoded = try OpsWalCodec.decodeJSONL(encoded)
        #expect(decoded == [pubOp])

        let transport = FileBusSyncTransport(busRootURL: dir, spaceID: "s", deviceID: "mac")
        try await transport.ensureLayout()

        let corruptURL = dir.appendingPathComponent("_inbox_spool/bad.spool.json")
        try Data("{not-valid-json".utf8).write(to: corruptURL)

        let pending = try await transport.pullPending()
        #expect(pending.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: corruptURL.path))

        let quarantined = try await transport.quarantineManager.listQuarantined()
        #expect(quarantined.count == 1)
        #expect(quarantined[0].originalName == "bad.spool.json")
    }

    @Test("DebouncedFSWatcher coalesces rapid changes and emits sorted changed paths")
    func debouncedWatcherCoalescing() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        final class Collector: @unchecked Sendable {
            private let lock = NSLock()
            var batches: [[String]] = []
            func append(_ b: [String]) { lock.withLock { batches.append(b) } }
            func snapshot() -> [[String]] { lock.withLock { batches } }
        }

        let collector = Collector()
        let watcher = DebouncedFSWatcher(directoryURL: dir, debounceNanoseconds: 60_000_000)
        try await watcher.start { changed in
            collector.append(changed)
        }
        defer { Task { await watcher.stop() } }

        try Data("a".utf8).write(to: dir.appendingPathComponent("b.md"))
        await watcher.notifyChangeBurst()
        try Data("b".utf8).write(to: dir.appendingPathComponent("a.md"))
        await watcher.notifyChangeBurst()

        for _ in 0..<75 {
            if !collector.snapshot().isEmpty { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        try await Task.sleep(nanoseconds: 100_000_000)
        let batches = collector.snapshot()
        #expect(batches.count == 1)
        #expect(batches.first == ["a.md", "b.md"])
    }
}
