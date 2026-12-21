import Foundation
import Testing
@testable import FocalCore

@Suite("Focal Workspace Analytics & Markdown Report Tests")
struct FocalAnalyticsTests {
    private static func makeStore() throws -> FocalTaskStore {
        try FocalTaskStore(path: ":memory:")
    }

    private static func makeSampleDocument() -> ParsedDocument {
        let path = "areas/work/analytics-sample.md"
        let header = ProjectHeader(
            area: "work",
            slug: "analytics-sample",
            relativePath: path,
            title: "Analytics Sample"
        )
        let root = AnchorID(rawValue: "a10001")!
        let leafDoneToday = AnchorID(rawValue: "a10002")!
        let leafDoneOld = AnchorID(rawValue: "a10003")!
        let leafOverdue = AnchorID(rawValue: "a10004")!
        let leafDueToday = AnchorID(rawValue: "a10005")!
        let leafBlocked = AnchorID(rawValue: "a10006")!
        let leafCanceled = AnchorID(rawValue: "a10007")!
        let leafPrivate = AnchorID(rawValue: "a10008")!

        let tasks: [TaskNode] = [
            // Parent task carries large est/act that must NOT be double counted in leaf rollup.
            TaskNode(
                anchorID: root, projectPath: path, section: "Core", lineNumber: 5,
                indentLevel: 0, parentAnchorID: nil, status: .doing, title: "母任务汇总测试",
                meta: InlineMeta(priority: .p0, estimatedMinutes: 999, actualMinutes: 888)
            ),
            TaskNode(
                anchorID: leafDoneToday, projectPath: path, section: "Core", lineNumber: 6,
                indentLevel: 1, parentAnchorID: root, status: .done, title: "今日完成叶子",
                meta: InlineMeta(
                    priority: .p1, due: "2026-12-20", done: "2026-12-22 10:30",
                    estimatedMinutes: 60, actualMinutes: 45
                )
            ),
            TaskNode(
                anchorID: leafDoneOld, projectPath: path, section: "Core", lineNumber: 7,
                indentLevel: 1, parentAnchorID: root, status: .done, title: "五天前完成叶子",
                meta: InlineMeta(
                    priority: .p2, done: "2026-12-17",
                    estimatedMinutes: 30, actualMinutes: 25
                )
            ),
            TaskNode(
                anchorID: leafOverdue, projectPath: path, section: "Core", lineNumber: 8,
                indentLevel: 1, parentAnchorID: root, status: .todo, title: "逾期任务",
                meta: InlineMeta(
                    priority: .p0, due: "2026-12-21 18:00",
                    estimatedMinutes: 40, actualMinutes: 10
                )
            ),
            TaskNode(
                anchorID: leafDueToday, projectPath: path, section: "Core", lineNumber: 9,
                indentLevel: 1, parentAnchorID: root, status: .doing, title: "今日到期任务",
                meta: InlineMeta(
                    priority: .p3, due: "2026-12-22",
                    estimatedMinutes: 20, actualMinutes: 15
                )
            ),
            TaskNode(
                anchorID: leafBlocked, projectPath: path, section: "Core", lineNumber: 10,
                indentLevel: 1, parentAnchorID: root, status: .blocked, title: "阻塞任务无优先级",
                meta: InlineMeta(due: "2026-12-30", estimatedMinutes: 50, actualMinutes: 0)
            ),
            TaskNode(
                anchorID: leafCanceled, projectPath: path, section: "Core", lineNumber: 11,
                indentLevel: 1, parentAnchorID: root, status: .canceled, title: "今日取消任务",
                meta: InlineMeta(
                    priority: .p2, due: "2026-12-10", done: "2026-12-22",
                    estimatedMinutes: 15, actualMinutes: 5
                )
            ),
            TaskNode(
                anchorID: leafPrivate, projectPath: path, section: "Core", lineNumber: 12,
                indentLevel: 1, parentAnchorID: root, status: .done, title: "私密完成任务",
                meta: InlineMeta(
                    priority: .p1, tags: ["#private"], isPrivate: true,
                    due: "2026-12-18", done: "2026-12-22",
                    estimatedMinutes: 100, actualMinutes: 90
                )
            ),
        ]
        return ParsedDocument(
            header: header,
            sections: [DocumentSection(title: "Core", lineNumber: 4)],
            tasks: tasks,
            lineCount: 15,
            lineEnding: .lf
        )
    }

    @Test("Leaf deduplication, 5-state distribution, priorities, and overdue counts")
    func analyticsCoreMetrics() async throws {
        let store = try Self.makeStore()
        defer { Task { await store.close() } }
        try await store.upsertDocument(Self.makeSampleDocument(), fileMtime: 100, contentHash: "h1")

        let report = try await store.queryAnalytics(includePrivate: true, referenceDate: "2026-12-22")
        #expect(report.scannedFileCount == 1)
        #expect(report.totalCount == 8)
        #expect(report.leafCount == 7)
        #expect(report.doneLeafCount == 3)
        #expect(abs(report.completionRate - (3.0 / 7.0)) < 0.0001)

        // Parent 999/888 must be excluded from leaf-only effort sums.
        #expect(report.estimatedLeafMinutes == 315)
        #expect(report.actualLeafMinutes == 190)

        #expect(report.count(for: .todo) == 1)
        #expect(report.count(for: .doing) == 2)
        #expect(report.count(for: .blocked) == 1)
        #expect(report.count(for: .done) == 3)
        #expect(report.count(for: .canceled) == 1)

        let priorityMap = Dictionary(uniqueKeysWithValues: report.priorityCounts.map { ($0.label, $0.totalCount) })
        #expect(priorityMap["p0"] == 2)
        #expect(priorityMap["p1"] == 2)
        #expect(priorityMap["p2"] == 2)
        #expect(priorityMap["p3"] == 1)
        #expect(priorityMap["(none)"] == 1)

        // Only active statuses (todo/doing/blocked) count toward overdue/dueToday.
        #expect(report.overdueCount == 1)
        #expect(report.dueTodayCount == 1)
        #expect(report.dueOrOverdueCount == 2)
        #expect(report.doneTodayCount == 2)
        #expect(report.canceledTodayCount == 1)
        #expect(report.doneTodayLeafActualMinutes == 135)
    }

    @Test("includePrivate filters totals, trends, and Markdown sections")
    func privacyFilteringAndTrends() async throws {
        let store = try Self.makeStore()
        defer { Task { await store.close() } }
        try await store.upsertDocument(Self.makeSampleDocument(), fileMtime: 100, contentHash: "h1")

        let report = try await store.queryAnalytics(includePrivate: false, referenceDate: "2026-12-22")
        #expect(report.totalCount == 7)
        #expect(report.leafCount == 6)
        #expect(report.doneLeafCount == 2)
        #expect(report.estimatedLeafMinutes == 215)
        #expect(report.actualLeafMinutes == 100)
        #expect(report.doneTodayCount == 1)
        #expect(report.doneTodayLeafActualMinutes == 45)

        #expect(report.trend7Days.count == 7)
        #expect(report.trend30Days.count == 30)
        #expect(report.trend7Days.first?.date == "2026-12-16")
        #expect(report.trend7Days.last?.date == "2026-12-22")

        let day17 = report.trend7Days.first(where: { $0.date == "2026-12-17" })
        let day22 = report.trend7Days.first(where: { $0.date == "2026-12-22" })
        #expect(day17?.completedCount == 1 && day17?.actualLeafMinutes == 25)
        #expect(day22?.completedCount == 1 && day22?.actualLeafMinutes == 45)

        let dailyMD = report.markdownDailyReport()
        #expect(dailyMD.contains("# Focal 日报 (2026-12-22)"))
        #expect(dailyMD.contains("- 扫描文件：1 | 任务总数：7（叶子：6）"))
        #expect(dailyMD.contains("- 当日完成：1 | 进行中：2 | 阻塞：1 | 到期/逾期：2 | 当日取消：1"))
        #expect(dailyMD.contains("- 预估总计：215m | 实际总计：100m | 当日完成实际：45m"))
        #expect(dailyMD.contains("今日完成叶子 !p1 act:45m est:60m due:2026-12-20 ^a10002 (areas/work/analytics-sample.md:6)"))
        #expect(!dailyMD.contains("私密完成任务"))

        let weeklyMD = report.markdownWeeklyReport()
        #expect(weeklyMD.contains("# Focal 周报 (2026-12-16 ~ 2026-12-22)"))
        #expect(weeklyMD.contains("近 7 天完成：2 项 | 近 7 天实际叶子工时：70m"))
        #expect(weeklyMD.contains("## 优先级分布"))
    }

    @Test("Completed parent task does not double count child leaf actual minutes in trend")
    func parentDoneTrendNoDoubleCount() async throws {
        let store = try Self.makeStore()
        defer { Task { await store.close() } }
        let path = "areas/work/parent-done.md"
        let header = ProjectHeader(area: "work", slug: "parent-done", relativePath: path, title: "Parent Done")
        let parentID = AnchorID(rawValue: "b10001")!
        let childID = AnchorID(rawValue: "b10002")!
        let doc = ParsedDocument(
            header: header,
            sections: [DocumentSection(title: "S", lineNumber: 1)],
            tasks: [
                TaskNode(
                    anchorID: parentID, projectPath: path, section: "S", lineNumber: 1,
                    indentLevel: 0, parentAnchorID: nil, status: .done, title: "父已完成",
                    meta: InlineMeta(done: "2026-12-22", estimatedMinutes: 500, actualMinutes: 400)
                ),
                TaskNode(
                    anchorID: childID, projectPath: path, section: "S", lineNumber: 2,
                    indentLevel: 1, parentAnchorID: parentID, status: .done, title: "子已完成",
                    meta: InlineMeta(done: "2026-12-22", estimatedMinutes: 30, actualMinutes: 20)
                ),
            ],
            lineCount: 5,
            lineEnding: .lf
        )
        try await store.upsertDocument(doc, fileMtime: 100, contentHash: "p1")

        let report = try await store.queryAnalytics(includePrivate: true, referenceDate: "2026-12-22")
        #expect(report.trend7Days.last?.completedCount == 2)
        #expect(report.trend7Days.last?.actualLeafMinutes == 20)
        #expect(report.doneTodayLeafActualMinutes == 20)
    }

    @Test("Empty store produces safe zeroed report and Markdown placeholders")
    func emptyStoreReport() async throws {
        let store = try Self.makeStore()
        defer { Task { await store.close() } }

        let report = try await store.queryAnalytics(includePrivate: true, referenceDate: "2026-12-22")
        #expect(report.totalCount == 0)
        #expect(report.leafCount == 0)
        #expect(report.completionRate == 0)
        #expect(report.trend7Days.count == 7)
        #expect(report.trend30Days.count == 30)
        #expect(report.markdownDailyReport().contains("## 当日完成\n- 无"))
    }
}
