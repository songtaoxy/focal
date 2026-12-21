import Foundation
import Testing
@testable import FocalCore

@Suite("Focal Wave 1B 10k Rollup Performance Benchmark")
struct FocalStoreBenchmarkTests {
    private static let alphabet = Array("0123456789abcdefghjkmnpqrstvwxyz")

    private static func makeAnchor(index: Int) -> AnchorID {
        var n = index
        var chars: [Character] = Array(repeating: "0", count: 6)
        for pos in (0..<6).reversed() {
            chars[pos] = alphabet[n & 31]
            n >>= 5
        }
        return AnchorID(rawValue: String(chars))!
    }

    private static func build10kDocuments() -> (docs: [ParsedDocument], expectedLeaves: Int, expectedEst: Int, expectedAct: Int) {
        let statuses: [TaskStatus] = [.todo, .doing, .blocked, .done, .canceled]
        let priorities: [Priority] = [.p0, .p1, .p2, .p3]
        var docs: [ParsedDocument] = []
        var expectedLeaves = 0
        var expectedEst = 0
        var expectedAct = 0
        var globalIdx = 1

        // 20 projects x 500 tasks = 10,000 tasks (100 parent-5-node groups per project => 2,000 parents, 8,000 leaves)
        for p in 0..<20 {
            let path = "areas/bench/project-\(String(format: "%02d", p)).md"
            let header = ProjectHeader(
                area: "bench",
                slug: "project-\(String(format: "%02d", p))",
                relativePath: path,
                title: "Benchmark Project \(p)"
            )
            var tasks: [TaskNode] = []
            tasks.reserveCapacity(500)

            for g in 0..<100 {
                let parentID = makeAnchor(index: globalIdx)
                globalIdx += 1
                let section = "Section-\(g % 5)"
                let lineBase = g * 5 + 1
                // Deliberately huge est/act on parent to prove zero double counting
                tasks.append(TaskNode(
                    anchorID: parentID,
                    projectPath: path,
                    section: section,
                    lineNumber: lineBase,
                    indentLevel: 0,
                    parentAnchorID: nil,
                    status: statuses[g % statuses.count],
                    title: "Parent group \(p)-\(g) 核心模块",
                    meta: InlineMeta(
                        priority: priorities[g % priorities.count],
                        tags: ["@bench"],
                        estimatedMinutes: 9999,
                        actualMinutes: 8888,
                        customColumns: ["team": "t\(g % 4)"]
                    )
                ))

                for c in 1...4 {
                    let childID = makeAnchor(index: globalIdx)
                    globalIdx += 1
                    let est = 15 * c
                    let act = 10 * c
                    expectedLeaves += 1
                    expectedEst += est
                    expectedAct += act
                    tasks.append(TaskNode(
                        anchorID: childID,
                        projectPath: path,
                        section: section,
                        lineNumber: lineBase + c,
                        indentLevel: 1,
                        parentAnchorID: parentID,
                        status: statuses[(g + c) % statuses.count],
                        title: "Leaf task \(p)-\(g)-\(c) SQLite WAL",
                        meta: InlineMeta(
                            priority: priorities[(g + c) % priorities.count],
                            tags: c % 2 == 0 ? ["@bench", "@perf"] : ["@bench"],
                            estimatedMinutes: est,
                            actualMinutes: act,
                            customColumns: ["team": "t\((g + c) % 4)"]
                        )
                    ))
                }
            }

            docs.append(ParsedDocument(
                header: header,
                sections: (0..<5).map { DocumentSection(title: "Section-\($0)", lineNumber: $0 * 10 + 1) },
                tasks: tasks,
                lineCount: 510,
                lineEnding: .lf
            ))
        }

        return (docs, expectedLeaves, expectedEst, expectedAct)
    }

    @Test("10,000 tasks WAL+mmap multi-dimensional leaf rollup stays < 1.5ms (Release)")
    func rollup10kPerformanceAndCorrectness() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("focal-store-bench-\(UUID().uuidString)", isDirectory: true)
        let dbURL = tempDir.appendingPathComponent("bench.sqlite")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = try FocalTaskStore(databaseURL: dbURL)

        let dataset = Self.build10kDocuments()
        for (idx, doc) in dataset.docs.enumerated() {
            try await store.upsertDocument(doc, fileMtime: Double(idx + 1), contentHash: "h-\(idx)")
        }

        // Warm prepared statement cache & mmap pages
        _ = try await store.queryRollup(filter: .all, groupBy: .status)
        _ = try await store.queryRollup(filter: .all, groupBy: .priority)
        _ = try await store.queryRollup(filter: .all, groupBy: .project)

        let clock = ContinuousClock()
        let iterations = 25

        var statusSamples: [Double] = []
        var lastResult = try await store.queryRollup(filter: .all, groupBy: .status)
        for _ in 0..<iterations {
            let start = clock.now
            lastResult = try await store.queryRollup(filter: .all, groupBy: .status)
            let elapsed = clock.now - start
            statusSamples.append(Double(elapsed.components.seconds) * 1_000.0 + Double(elapsed.components.attoseconds) / 1e15)
        }

        #expect(lastResult.total.totalCount == 10_000)
        #expect(lastResult.total.leafCount == dataset.expectedLeaves)
        #expect(lastResult.total.estimatedMinutesSum == dataset.expectedEst)
        #expect(lastResult.total.actualMinutesSum == dataset.expectedAct)
        #expect(lastResult.groups.count == 5)

        var prioritySamples: [Double] = []
        var priorityResult = try await store.queryRollup(filter: .all, groupBy: .priority)
        for _ in 0..<iterations {
            let start = clock.now
            priorityResult = try await store.queryRollup(filter: .all, groupBy: .priority)
            let elapsed = clock.now - start
            prioritySamples.append(Double(elapsed.components.seconds) * 1_000.0 + Double(elapsed.components.attoseconds) / 1e15)
        }
        #expect(priorityResult.total.leafCount == dataset.expectedLeaves)
        #expect(priorityResult.groups.count == 4)

        await store.close()

        let statusMedian = statusSamples.sorted()[statusSamples.count / 2]
        let priorityMedian = prioritySamples.sorted()[prioritySamples.count / 2]
        print(
            String(
                format: "[BENCH-10K] status_rollup_median=%.3fms priority_rollup_median=%.3fms total=%d leaves=%d est=%d act=%d",
                statusMedian, priorityMedian,
                lastResult.total.totalCount, lastResult.total.leafCount,
                lastResult.total.estimatedMinutesSum, lastResult.total.actualMinutesSum
            )
        )

        #if !DEBUG
        #expect(statusMedian < 1.5, "10k status leaf-rollup median \(statusMedian)ms exceeded 1.5ms budget")
        #expect(priorityMedian < 1.5, "10k priority leaf-rollup median \(priorityMedian)ms exceeded 1.5ms budget")
        #endif
    }
}
