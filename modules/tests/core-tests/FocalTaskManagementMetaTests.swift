import Foundation
import Testing
@testable import FocalCore

@Suite("Focal YAML v2 Task & Project Management Meta")
struct FocalTaskManagementMetaTests {
    @Test("Enums match P1 YAML v2 schema raw values")
    func enumRawValues() {
        #expect(TaskKindType.allCases.map(\.rawValue) == [
            "epic", "milestone", "feature", "task", "bug", "research", "ops", "meeting", "doc"
        ])
        #expect(ProgressMode.allCases.map(\.rawValue) == ["auto", "manual"])
        #expect(RiskLevel.allCases.map(\.rawValue) == ["low", "medium", "high"])
    }

    @Test("TaskManagementMeta normalizes bounds, computes defaults, and round-trips Codable")
    func taskManagementMetaBehavior() throws {
        let depA = try #require(AnchorID(rawValue: "abc123"))
        let depB = try #require(AnchorID(rawValue: "def456"))

        let meta = TaskManagementMeta(
            code: "FCL-042",
            type: .feature,
            subtype: "backend",
            progress: 120,
            progressMode: .manual,
            weight: 2.5,
            start: "2026-12-25",
            actualStart: "2026-12-26T09:00",
            remainingMinutes: -15,
            owner: "alice",
            members: ["bob", "carol"],
            reporter: "pm",
            reviewer: ["lead"],
            watchers: ["ops"],
            milestone: "M1",
            summary: "YAML v2 kernel model",
            remark: "watch rollout",
            dependsOn: [depA, depB],
            blockedReason: "awaiting review",
            risk: .high,
            source: "manual",
            externalRef: "PR#312",
            schemaVersion: 2
        )

        #expect(!meta.isEmpty)
        #expect(meta.progress == 100)
        #expect(meta.remainingMinutes == 0)
        #expect(meta.effectiveWeight == 2.5)
        #expect(meta.effectiveType == .feature)
        #expect(meta.effectiveProgressMode == .manual)
        #expect(meta.effectiveSchemaVersion == 2)
        #expect(meta.effectiveProgress(for: .doing) == 100)

        let negative = TaskManagementMeta(progress: -10, weight: 0, schemaVersion: 0)
        #expect(negative.progress == 0)
        #expect(negative.weight == nil)
        #expect(negative.effectiveWeight == 1.0)
        #expect(negative.schemaVersion == 1)
        #expect(negative.effectiveProgress(for: .todo) == 0)
        #expect(negative.effectiveProgress(for: .done) == 100)
        #expect(TaskManagementMeta.empty.effectiveSchemaVersion == 1)
        #expect(TaskManagementMeta.empty.effectiveType == .task)
        #expect(TaskManagementMeta.empty.effectiveProgressMode == .auto)

        let encoded = try JSONEncoder().encode(meta)
        let decoded = try JSONDecoder().decode(TaskManagementMeta.self, from: encoded)
        #expect(decoded == meta)

        let singleReviewerJSON = #"{"code":"FCL-1","reviewer":"solo","dependsOn":[{"rawValue":"abc123"}]}"#
        let singleDecoded = try JSONDecoder().decode(TaskManagementMeta.self, from: Data(singleReviewerJSON.utf8))
        #expect(singleDecoded.reviewer == ["solo"])
        #expect(singleDecoded.dependsOn == [depA])

        let emptyDecoded = try JSONDecoder().decode(TaskManagementMeta.self, from: Data("{}".utf8))
        #expect(emptyDecoded.isEmpty)
    }

    @Test("InlineMeta keeps compact hot layout and cold-allocates management only when non-empty")
    func inlineMetaColdAllocation() throws {
        #expect(MemoryLayout<InlineMeta>.stride == 56)

        let bare = InlineMeta()
        #expect(bare.extras == nil)
        #expect(bare.management == nil)

        let withEmpty = InlineMeta(management: .empty)
        #expect(withEmpty.extras == nil)
        #expect(withEmpty.management == nil)
        #expect(withEmpty == bare)

        let mgmt = TaskManagementMeta(code: "FCL-009", type: .bug, weight: 3.0, owner: "alice")
        let loaded = InlineMeta(priority: .p1, tags: ["@core"], estimatedMinutes: 45, management: mgmt)
        #expect(loaded.extras != nil)
        #expect(loaded.management == mgmt)

        let data = try JSONEncoder().encode(loaded)
        let roundTrip = try JSONDecoder().decode(InlineMeta.self, from: data)
        #expect(roundTrip == loaded)

        let legacyJSON = #"{"priority":"p2","tags":[],"isPrivate":false,"customColumns":{}}"#
        let legacyDecoded = try JSONDecoder().decode(InlineMeta.self, from: Data(legacyJSON.utf8))
        #expect(legacyDecoded.management == nil)
        #expect(legacyDecoded.extras == nil)
    }

    @Test("TaskFilePatch+Management applies targeted overrides and clears back to nil")
    func taskManagementPatch() throws {
        let base = TaskManagementMeta(code: "FCL-1", owner: "alice", summary: "keep", risk: .low)
        let patch = TaskManagementPatch(
            newProgress: 60,
            newOwner: "bob",
            newReviewer: ["lead"],
            clearRisk: true,
            newSchemaVersion: 2
        )
        let filePatch = TaskFilePatch(managementPatch: patch, newUpdated: "2026-12-25T22:00:00Z")
        #expect(filePatch.hasManagementUpdates)

        let updated = try #require(patch.applying(to: base))
        #expect(updated.code == "FCL-1")
        #expect(updated.progress == 60)
        #expect(updated.owner == "bob")
        #expect(updated.reviewer == ["lead"])
        #expect(updated.risk == nil)
        #expect(updated.summary == "keep")
        #expect(updated.schemaVersion == 2)

        let clearAll = TaskManagementPatch(
            clearCode: true,
            clearProgress: true,
            clearOwner: true,
            newReviewer: [],
            clearSummary: true,
            clearSchemaVersion: true
        )
        #expect(clearAll.applying(to: updated) == nil)
        #expect(TaskManagementPatch().isEmpty)
        #expect(!TaskFilePatch().hasManagementUpdates)

        let roundTrip = try JSONDecoder().decode(
            TaskFilePatch.self,
            from: JSONEncoder().encode(filePatch)
        )
        #expect(roundTrip == filePatch)
    }

    @Test("ProjectManagementMeta and ProjectNode support defaults, Codable, and empty normalization")
    func projectManagementMetaAndNode() throws {
        let pm = ProjectManagementMeta(
            schemaVersion: 2,
            code: "FCL",
            type: "program",
            subtype: "product",
            priority: .p1,
            tags: ["core"],
            owner: "alice",
            members: ["bob"],
            sponsor: "cto",
            start: "2026-12-01",
            due: "2027-03-01",
            budgetEstMinutes: -5,
            weight: 4.0,
            progress: 140,
            progressMode: .auto,
            summary: "Focal v2",
            remark: "Q1 milestone",
            risk: .medium,
            sections: ["Backlog", "Doing", "Done"],
            isPrivate: true,
            custom: ["dept": "eng"]
        )

        #expect(pm.budgetEstMinutes == 0)
        #expect(pm.progress == 100)
        #expect(pm.effectiveTaskCodePrefix == "FCL")
        #expect(pm.effectiveType == "program")
        #expect(pm.effectiveSchemaVersion == 2)
        #expect(ProjectManagementMeta.empty.effectiveType == "project")
        #expect(ProjectManagementMeta.empty.effectiveWeight == 1.0)
        #expect(ProjectManagementMeta.empty.effectiveProgressMode == .auto)

        let node = ProjectNode(projectPath: "areas/work/focal", title: "Focal", management: pm)
        let decodedNode = try JSONDecoder().decode(ProjectNode.self, from: JSONEncoder().encode(node))
        #expect(decodedNode == node)
        #expect(decodedNode.management == pm)

        let emptyNode = ProjectNode(projectPath: "areas/work/empty", management: .empty)
        #expect(emptyNode.management == nil)

        let legacyProjectJSON = """
        {"projectPath":"areas/work/old","depth":1,"slug":"old","title":"Old","status":"active","orderKey":"a0"}
        """
        let legacyNode = try JSONDecoder().decode(ProjectNode.self, from: Data(legacyProjectJSON.utf8))
        #expect(legacyNode.management == nil)
    }
}
