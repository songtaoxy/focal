import Foundation
import Testing
@testable import FocalCore

@Suite("AnalyticsDrilldownFilter")
struct AnalyticsDrilldownFilterTests {
    private func makeTask(
        id: String,
        parent: String? = nil,
        status: TaskStatus = .todo,
        priority: Priority? = nil,
        due: String? = nil,
        done: String? = nil,
        est: Int? = nil,
        act: Int? = nil,
        isPrivate: Bool = false
    ) -> TaskNode {
        let anchor = AnchorID(rawValue: id)!
        let parentAnchor = parent.flatMap { AnchorID(rawValue: $0) }
        let meta = InlineMeta(
            priority: priority,
            isPrivate: isPrivate,
            due: due,
            done: done,
            estimatedMinutes: est,
            actualMinutes: act
        )
        return TaskNode(
            anchorID: anchor,
            projectPath: "inbox/tasks.md",
            section: "",
            lineNumber: 1,
            parentAnchorID: parentAnchor,
            status: status,
            title: "Task \(id)",
            meta: meta
        )
    }

    @Test("displayLabel covers every drilldown kind in Simplified Chinese")
    func displayLabelsAndFilterIDs() {
        #expect(AnalyticsDrilldownFilter.allTasks().displayLabel == "全部任务")
        #expect(AnalyticsDrilldownFilter.status(.todo).displayLabel == "待办")
        #expect(AnalyticsDrilldownFilter.status(.doing).displayLabel == "进行中")
        #expect(AnalyticsDrilldownFilter.status(.blocked).displayLabel == "阻塞")
        #expect(AnalyticsDrilldownFilter.status(.done).displayLabel == "已完成")
        #expect(AnalyticsDrilldownFilter.status(.canceled).displayLabel == "已取消")
        #expect(AnalyticsDrilldownFilter.priority(.p0).displayLabel == "优先级 P0")
        #expect(AnalyticsDrilldownFilter.priority(.p2).displayLabel == "优先级 P2")
        #expect(AnalyticsDrilldownFilter.priority(nil).displayLabel == "无优先级")
        #expect(AnalyticsDrilldownFilter.overdueOrDueToday(referenceDate: "2026-12-29").displayLabel == "逾期或今日到期")
        #expect(AnalyticsDrilldownFilter.overdue(referenceDate: "2026-12-29").displayLabel == "已逾期")
        #expect(AnalyticsDrilldownFilter.dueToday(referenceDate: "2026-12-29").displayLabel == "今日到期")
        #expect(AnalyticsDrilldownFilter.completedOn("2026-12-28").displayLabel == "完成于 2026-12-28")
        #expect(AnalyticsDrilldownFilter.canceledToday(referenceDate: "2026-12-29").displayLabel == "当日取消")
        #expect(AnalyticsDrilldownFilter.hasEffort().displayLabel == "有工时记录")
        #expect(AnalyticsDrilldownFilter.completedLeaves().displayLabel == "已完成叶子")
        #expect(AnalyticsDrilldownFilter.completedLeaves().requiresLeafCheck)
        #expect(!AnalyticsDrilldownFilter.hasEffort().requiresLeafCheck)
    }

    @Test("Codable round-trip preserves kind, optional priority, and normalized referenceDate")
    func codableRoundTrip() throws {
        let samples: [AnalyticsDrilldownFilter] = [
            .allTasks(),
            .status(.blocked, referenceDate: "2026-12-29"),
            .priority(.p1),
            .priority(nil),
            .overdueOrDueToday(referenceDate: "2026-12-29T08:00:00Z"),
            .overdue(referenceDate: "2026-12-29"),
            .dueToday(referenceDate: "2026-12-29"),
            .completedOn("2026-12-25T19:30:00Z"),
            .canceledToday(referenceDate: "2026-12-29"),
            .hasEffort(),
            .completedLeaves()
        ]
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        for sample in samples {
            let data = try encoder.encode(sample)
            let decoded = try decoder.decode(AnalyticsDrilldownFilter.self, from: data)
            #expect(decoded == sample)
            #expect(decoded.filterID == sample.filterID)
        }
        #expect(AnalyticsDrilldownFilter.completedOn("2026-12-25T19:30:00Z").referenceDate == "2026-12-25")
        #expect(AnalyticsDrilldownFilter.overdue(referenceDate: "2026-12-29T08:00:00Z").referenceDate == "2026-12-29")
    }

    @Test("matches evaluates status, priority, due dates, done/canceled day, effort, and leaf rules")
    func matchingRules() {
        let ref = "2026-12-29"
        let overdueTodo = makeTask(id: "t00001", status: .todo, priority: .p0, due: "2026-12-28")
        let dueTodayDoing = makeTask(id: "t00002", status: .doing, priority: nil, due: "2026-12-29T18:00", est: 30)
        let futureBlocked = makeTask(id: "t00003", status: .blocked, priority: .p2, due: "2026-12-30", act: 15)
        let doneParent = makeTask(id: "p00001", status: .done, done: "2026-12-29T09:00:00Z")
        let doneLeaf = makeTask(id: "c00001", parent: "p00001", status: .done, done: "2026-12-28")
        let canceledToday = makeTask(id: "x00001", status: .canceled, due: "2026-12-20", done: "2026-12-29")
        let canceledOtherDay = makeTask(id: "x00002", status: .canceled, done: "2026-12-27")

        #expect(AnalyticsDrilldownFilter.allTasks().matches(task: overdueTodo, isLeaf: true))
        #expect(AnalyticsDrilldownFilter.status(.doing).matches(task: dueTodayDoing, isLeaf: true))
        #expect(!AnalyticsDrilldownFilter.status(.doing).matches(task: overdueTodo, isLeaf: true))

        #expect(AnalyticsDrilldownFilter.priority(.p0).matches(task: overdueTodo, isLeaf: true))
        #expect(AnalyticsDrilldownFilter.priority(nil).matches(task: dueTodayDoing, isLeaf: true))
        #expect(!AnalyticsDrilldownFilter.priority(nil).matches(task: overdueTodo, isLeaf: true))

        #expect(AnalyticsDrilldownFilter.overdue(referenceDate: ref).matches(task: overdueTodo, isLeaf: true))
        #expect(!AnalyticsDrilldownFilter.overdue(referenceDate: ref).matches(task: dueTodayDoing, isLeaf: true))
        #expect(!AnalyticsDrilldownFilter.overdue(referenceDate: ref).matches(task: canceledToday, isLeaf: true))

        #expect(AnalyticsDrilldownFilter.dueToday(referenceDate: ref).matches(task: dueTodayDoing, isLeaf: true))
        #expect(!AnalyticsDrilldownFilter.dueToday(referenceDate: ref).matches(task: overdueTodo, isLeaf: true))

        #expect(AnalyticsDrilldownFilter.overdueOrDueToday(referenceDate: ref).matches(task: overdueTodo, isLeaf: true))
        #expect(AnalyticsDrilldownFilter.overdueOrDueToday(referenceDate: ref).matches(task: dueTodayDoing, isLeaf: true))
        #expect(!AnalyticsDrilldownFilter.overdueOrDueToday(referenceDate: ref).matches(task: futureBlocked, isLeaf: true))

        #expect(AnalyticsDrilldownFilter.completedOn("2026-12-29").matches(task: doneParent, isLeaf: false))
        #expect(AnalyticsDrilldownFilter.completedOn("2026-12-28").matches(task: doneLeaf, isLeaf: true))
        #expect(!AnalyticsDrilldownFilter.completedOn("2026-12-29").matches(task: canceledToday, isLeaf: true))

        #expect(AnalyticsDrilldownFilter.canceledToday(referenceDate: ref).matches(task: canceledToday, isLeaf: true))
        #expect(!AnalyticsDrilldownFilter.canceledToday(referenceDate: ref).matches(task: canceledOtherDay, isLeaf: true))

        #expect(AnalyticsDrilldownFilter.hasEffort().matches(task: dueTodayDoing, isLeaf: true))
        #expect(AnalyticsDrilldownFilter.hasEffort().matches(task: futureBlocked, isLeaf: true))
        #expect(!AnalyticsDrilldownFilter.hasEffort().matches(task: overdueTodo, isLeaf: true))

        #expect(AnalyticsDrilldownFilter.completedLeaves().matches(task: doneLeaf, isLeaf: true))
        #expect(!AnalyticsDrilldownFilter.completedLeaves().matches(task: doneParent, isLeaf: false))
        #expect(!AnalyticsDrilldownFilter.completedLeaves().matches(task: dueTodayDoing, isLeaf: true))
    }

    @Test("normalizeDay rejects malformed date strings")
    func normalizeDayValidation() {
        #expect(AnalyticsDrilldownFilter.normalizeDay("2026-12-29") == "2026-12-29")
        #expect(AnalyticsDrilldownFilter.normalizeDay("  2026-12-29T12:34:56Z  ") == "2026-12-29")
        #expect(AnalyticsDrilldownFilter.normalizeDay("2026-12-2") == nil)
        #expect(AnalyticsDrilldownFilter.normalizeDay("2026/12/29") == nil)
        #expect(AnalyticsDrilldownFilter.normalizeDay("not-a-date") == nil)
        #expect(AnalyticsDrilldownFilter.normalizeDay(nil) == nil)
    }
}
