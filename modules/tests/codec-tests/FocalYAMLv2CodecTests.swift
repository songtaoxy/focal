import Foundation
import Testing
@testable import FocalCore

@Suite("YAML v2 Task, Project & 1KB Sniffer Codec")
struct FocalYAMLv2CodecTests {
    @Test("Full YAML v2 task round-trips losslessly with block/inline arrays, exact body bytes & 1KB header order")
    func fullTaskV2RoundTripAndHeaderOrder() throws {
        let body = "## Spec\r\nKeep  trailing spaces  \n- [ ] item\n"
        let raw = """
        ---
        task: Y
        schema_v: 2
        id: a1b2c3
        project_id: prj001
        parent_id: par002
        code: FCL-042
        title: Implement YAML v2 codec
        status: doing
        milestone: M1
        section: Core
        order: 1000
        type: feature
        subtype: backend
        priority: p1
        progress: 65
        progress_mode: auto
        weight: 2.5
        tags: [core, "codec, v2"]
        members:
          - alice
          - bob
        owner: songtao
        reporter: pm
        reviewer: carol
        watchers:
          - dave
          - eve
        start: 2026-12-20
        actual_start: 2026-12-21T09:00
        due: 2026-12-30
        sched: 2026-12-25
        est: 180
        act: 90
        rem: 60
        summary: Upgrade codec for YAML v2
        remark: Keep body untouched
        depends_on:
          - dep001
          - dep002
        blocked_reason: Waiting review
        risk: medium
        source: manual
        external_ref: PR#312
        private: true
        custom:
          env: macos
        legacy_extra: keep-me
        ---

        \(body)
        """
        let doc = try TaskFrontmatterCodec.parse(data: Data(raw.utf8), filePath: "areas/focal/impl--a1b2c3.md")
        #expect(doc.projectID == "prj001")
        #expect(doc.parentProjectID == "prj001")
        #expect(doc.parentAnchorID == AnchorID(rawValue: "par002"))
        #expect(doc.meta.tags == ["core", "codec, v2"])
        #expect(doc.meta.isPrivate)
        #expect(doc.extraFrontmatter["legacy_extra"] == "keep-me")
        #expect(doc.bodyMarkdown == body)

        let mg = try #require(doc.meta.management)
        #expect(mg.schemaVersion == 2)
        #expect(mg.code == "FCL-042")
        #expect(mg.type == .feature)
        #expect(mg.subtype == "backend")
        #expect(mg.progress == 65)
        #expect(mg.progressMode == .auto)
        #expect(mg.weight == 2.5)
        #expect(mg.start == "2026-12-20")
        #expect(mg.actualStart == "2026-12-21T09:00")
        #expect(mg.remainingMinutes == 60)
        #expect(mg.owner == "songtao")
        #expect(mg.members == ["alice", "bob"])
        #expect(mg.reporter == "pm")
        #expect(mg.reviewer == ["carol"])
        #expect(mg.watchers == ["dave", "eve"])
        #expect(mg.milestone == "M1")
        #expect(mg.summary == "Upgrade codec for YAML v2")
        #expect(mg.remark == "Keep body untouched")
        #expect(mg.dependsOn == [AnchorID(rawValue: "dep001")!, AnchorID(rawValue: "dep002")!])
        #expect(mg.blockedReason == "Waiting review")
        #expect(mg.risk == .medium)
        #expect(mg.source == "manual")
        #expect(mg.externalRef == "PR#312")

        let serialized = TaskFrontmatterCodec.serialize(doc)
        let text = String(decoding: serialized, as: UTF8.self)
        let keys = ["task: Y", "schema_v: 2", "id: a1b2c3", "project_id: prj001", "parent_id: par002", "code: FCL-042", "title: Implement YAML v2 codec"]
        var prevIdx = text.startIndex
        for key in keys {
            let range = try #require(text.range(of: key))
            #expect(range.lowerBound >= prevIdx)
            #expect(text.distance(from: text.startIndex, to: range.upperBound) < 1024)
            prevIdx = range.upperBound
        }
        #expect(text.contains("depends_on: [dep001, dep002]"))

        let reparsed = try TaskFrontmatterCodec.parse(data: serialized, filePath: "areas/focal/impl--a1b2c3.md")
        #expect(reparsed.meta.management == mg)
        #expect(reparsed.projectID == "prj001")
        #expect(reparsed.parentAnchorID == AnchorID(rawValue: "par002"))
        #expect(reparsed.bodyMarkdown == body)
        #expect(reparsed.extraFrontmatter["legacy_extra"] == "keep-me")
    }

    @Test("applyPatch updates management fields cleanly while keeping body bytes verbatim")
    func patchManagementPreservesBody() throws {
        let body = "Line 1  \r\nLine 2\n"
        let raw = "---\ntask: Y\nschema_v: 2\nid: a1b2c3\nproject_id: prj001\nparent_id: \"\"\ntitle: Task\nstatus: todo\n---\n\n\(body)"
        let patch = TaskFilePatch(
            managementPatch: TaskManagementPatch(
                newCode: "FCL-99",
                newType: .bug,
                newProgress: 40,
                newWeight: 3.0,
                newReviewer: ["alice", "bob"],
                newDependsOn: [AnchorID(rawValue: "d1d2d3")!],
                newRisk: .high
            )
        )
        let patched = try TaskFrontmatterCodec.applyPatch(patch, to: Data(raw.utf8), filePath: "t.md")
        let doc = try TaskFrontmatterCodec.parse(data: patched, filePath: "t.md")
        #expect(doc.bodyMarkdown == body)
        #expect(doc.projectID == "prj001")
        #expect(doc.meta.management?.code == "FCL-99")
        #expect(doc.meta.management?.type == .bug)
        #expect(doc.meta.management?.progress == 40)
        #expect(doc.meta.management?.weight == 3.0)
        #expect(doc.meta.management?.reviewer == ["alice", "bob"])
        #expect(doc.meta.management?.dependsOn == [AnchorID(rawValue: "d1d2d3")!])
        #expect(doc.meta.management?.risk == .high)
    }

    @Test("Orthogonal project_id and parent_id decouple cleanly with legacy parent fallback")
    func orthogonalProjectAndParentDecoupling() throws {
        let v2Raw = "---\ntask: Y\nschema_v: 2\nid: a1b2c3\nproject_id: \"\"\nparent_id: par002\ntitle: Child\n---\n"
        let v2Doc = try TaskFrontmatterCodec.parse(data: Data(v2Raw.utf8), filePath: "c.md")
        #expect(v2Doc.projectID == nil)
        #expect(v2Doc.parentAnchorID == AnchorID(rawValue: "par002"))

        let legacyParentRaw = "---\ntask: Y\nid: a1b2c3\ntitle: Legacy\nparent: par002\n---\n"
        let legacyDoc = try TaskFrontmatterCodec.parse(data: Data(legacyParentRaw.utf8), filePath: "l.md")
        #expect(legacyDoc.projectID == nil)
        #expect(legacyDoc.parentAnchorID == AnchorID(rawValue: "par002"))

        let legacyProjRaw = "---\ntask: Y\nid: a1b2c3\ntitle: LegacyProj\nparent_id: p12345\n---\n"
        let legacyProjDoc = try TaskFrontmatterCodec.parse(data: Data(legacyProjRaw.utf8), filePath: "lp.md")
        #expect(legacyProjDoc.parentProjectID == "p12345")
        #expect(legacyProjDoc.parentAnchorID == AnchorID(rawValue: "p12345"))
    }

    @Test("ProjectNodeCodec supports full YAML v2 management fields and block sections")
    func projectNodeCodecV2RoundTrip() throws {
        let body = "# Project Charter\nKeep verbatim  \n"
        let raw = """
        ---
        schema_v: 2
        id: prj001
        parent_id: root
        code: FCL
        title: Focal Core
        status: active
        order: a1
        icon: bolt
        type: program
        subtype: product
        priority: p0
        tags: [core, macos]
        owner: songtao
        members:
          - alice
          - bob
        sponsor: lead
        start: 2026-12-01
        due: 2027-03-01
        budget_est: 2400
        weight: 2
        progress: 50
        progress_mode: auto
        summary: Next-gen task kernel
        remark: Phase 3
        risk: low
        sections:
          - Backlog
          - Doing
          - Done
        custom_columns: [env, build]
        task_code_prefix: FCL
        private: true
        custom:
          tier: core
        extra_note: keep
        ---

        \(body)
        """
        let node = try ProjectNodeCodec.parse(data: Data(raw.utf8), projectPath: "areas/focal/focal_project.md")
        let mg = try #require(node.management)
        #expect(mg.schemaVersion == 2)
        #expect(mg.code == "FCL")
        #expect(mg.priority == .p0)
        #expect(mg.tags == ["core", "macos"])
        #expect(mg.members == ["alice", "bob"])
        #expect(mg.sections == ["Backlog", "Doing", "Done"])
        #expect(mg.budgetEstMinutes == 2400)
        #expect(mg.weight == 2.0)
        #expect(mg.isPrivate)
        #expect(mg.custom["tier"] == "core")
        #expect(node.customColumns == ["env", "build"])
        #expect(node.bodyMarkdown == body)

        let reparsed = try ProjectNodeCodec.parse(data: ProjectNodeCodec.serialize(node), projectPath: "areas/focal")
        #expect(reparsed.management == mg)
        #expect(reparsed.customColumns == ["env", "build"])
        #expect(reparsed.frontmatter["extra_note"] == "keep")
        #expect(reparsed.bodyMarkdown == body)
    }

    @Test("RecordHeaderSniffer extracts v2 priority keys even when frontmatter exceeds 1KB")
    func snifferV2HandlesLongFrontmatter() throws {
        let padding = String(repeating: "a", count: 1400)
        let raw = "---\ntask: Y\nschema_v: 2\nid: a1b2c3\nproject_id: prj001\nparent_id: par002\ncode: FCL-042\ntitle: \"Long Header\" # note\nremark: \(padding)\n---\nBody\n"
        let v2 = try #require(RecordHeaderSniffer.sniffV2(data: Data(raw.utf8)))
        #expect(v2 == RecordHeaderSniffV2(kind: .task, schemaVersion: 2, id: "a1b2c3", projectID: "prj001", parentID: "par002", code: "FCL-042", title: "Long Header"))
        #expect(RecordHeaderSniffer.sniff(data: Data(raw.utf8)) == .matched(kind: .task, id: "a1b2c3", parentID: "prj001"))
    }
}
