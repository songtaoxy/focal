import Foundation
import Testing
@testable import FocalCore

@Suite("Focal Wave 0 Domain Contracts & Golden Fixtures")
struct FocalDomainContractsTests {
    private static func fixturesRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("fixtures")
    }

    @Test("Priority DSL round-trip and strict ordering")
    func priorityRoundTripAndOrder() {
        for prio in Priority.allCases {
            #expect(Priority(dslToken: prio.dslToken) == prio)
        }
        #expect(Priority.p0 < Priority.p1)
        #expect(Priority.p1 < Priority.p2)
        #expect(Priority.p2 < Priority.p3)
        #expect(Priority(dslToken: "!p4") == nil)
    }

    @Test("HLCTimestamp canonical encoding, monotonicity, and merge")
    func hlcCanonicalAndMonotonic() {
        let initial = HLCTimestamp(physicalMs: 1_797_000_000_000, logical: 2, nodeID: "mac")
        let encoded = initial.canonicalString
        let decoded = HLCTimestamp(canonicalString: encoded)
        #expect(decoded == initial)

        let sameMsTick = initial.tick(nowMs: initial.physicalMs)
        #expect(sameMsTick > initial)
        #expect(sameMsTick.logical == 3)

        let remote = HLCTimestamp(physicalMs: initial.physicalMs, logical: 9, nodeID: "ios")
        let merged = initial.merge(remote: remote, nowMs: initial.physicalMs)
        #expect(merged > initial)
        #expect(merged > remote)

        let tieA = HLCTimestamp(physicalMs: 100, logical: 0, nodeID: "alpha")
        let tieZ = HLCTimestamp(physicalMs: 100, logical: 0, nodeID: "zeta")
        #expect(tieA < tieZ)
    }

    @Test("Privacy circuit breaker triggers on #private, @local, or explicit flag")
    func privacyCircuitBreakerMarkers() {
        let metaPrivate = InlineMeta(tags: ["#private"])
        let metaLocal = InlineMeta(tags: ["@LOCAL"])
        let metaPublic = InlineMeta(tags: ["@core"])
        #expect(metaPrivate.requiresPrivacyCircuitBreaker)
        #expect(metaLocal.requiresPrivacyCircuitBreaker)
        #expect(!metaPublic.requiresPrivacyCircuitBreaker)

        let reqPrivate = AIExtractionRequest(mode: .fastJSON, text: "rotate key #private", systemPrefixID: "p1")
        let reqTagLocal = AIExtractionRequest(mode: .thinking, text: "buy milk", tags: ["@local"], systemPrefixID: "p1")
        let reqSafe = AIExtractionRequest(mode: .fastJSON, text: "plan sprint", tags: ["@work"], systemPrefixID: "p1")
        #expect(reqPrivate.tripsPrivacyCircuitBreaker)
        #expect(reqTagLocal.tripsPrivacyCircuitBreaker)
        #expect(!reqSafe.tripsPrivacyCircuitBreaker)
    }

    @Test("Domain contracts round-trip cleanly via JSON Codable")
    func domainCodableRoundTrip() throws {
        let anchor = try #require(AnchorID(rawValue: "0a1b2c"))
        let hlc = HLCTimestamp(physicalMs: 1_797_000_123_456, logical: 1, nodeID: "mac")
        let op = WalOperation(
            opID: "op-1",
            anchorID: anchor,
            field: .customColumn,
            columnKey: "module",
            value: "domain",
            hlc: hlc,
            deviceID: "mac",
            localOnly: false
        )
        let opData = try JSONEncoder().encode(op)
        #expect(try JSONDecoder().decode(WalOperation.self, from: opData) == op)

        let task = TaskNode(
            anchorID: anchor,
            projectPath: "areas/work/core-engine.md",
            section: "Architecture",
            lineNumber: 9,
            status: .done,
            title: "Freeze domain value types",
            notes: ["Must keep zero third-party SPM dependencies."],
            meta: InlineMeta(priority: .p0, tags: ["@core"], estimatedMinutes: 60, actualMinutes: 45)
        )
        let taskData = try JSONEncoder().encode(task)
        #expect(try JSONDecoder().decode(TaskNode.self, from: taskData) == task)

        let manifest = SyncManifest(spaceID: "default", deviceID: "mac", lastHLC: hlc.canonicalString, updatedAtISO8601: "2026-12-22T00:00:00Z")
        let manifestData = try JSONEncoder().encode(manifest)
        #expect(try JSONDecoder().decode(SyncManifest.self, from: manifestData) == manifest)
    }

    @Test("Golden fixtures exist with expected CRLF and valid JSON")
    func goldenFixturesIntegrity() throws {
        let root = Self.fixturesRoot()
        let lfFile = root.appendingPathComponent("golden-repo/areas/work/core-engine.md")
        let crlfFile = root.appendingPathComponent("golden-repo/areas/personal/crlf-boundary.md")
        let walFile = root.appendingPathComponent("golden-repo/wal-conflicts.json")
        let viewFile = root.appendingPathComponent("view-presets/today-focus.json")

        let lfBytes = try Data(contentsOf: lfFile)
        #expect(!lfBytes.isEmpty)
        #expect(String(data: lfBytes, encoding: .utf8)?.contains("^0a1b2c") == true)

        let crlfData = try Data(contentsOf: crlfFile)
        #expect(crlfData.contains(0x0D))
        #expect(crlfData.contains(0x0A))

        let walObj = try JSONSerialization.jsonObject(with: Data(contentsOf: walFile)) as? [String: Any]
        #expect((walObj?["scenarios"] as? [Any])?.count == 4)

        let viewObj = try JSONSerialization.jsonObject(with: Data(contentsOf: viewFile)) as? [String: Any]
        #expect(viewObj?["id"] as? String == "today-focus")
    }
}
