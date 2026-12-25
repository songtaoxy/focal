#if os(macOS)
import FocalCore
import FocalDesign
import SwiftUI

/// Collapsible L1/L2 YAML v2 management metadata editor for the macOS task inspector.
struct TaskEditorManagementSection: View {
    @ObservedObject var coordinator: AppCoordinator
    let anchorID: AnchorID
    let task: TaskNode

    @State private var isExpanded: Bool = false
    @State private var showCollab: Bool = false
    @State private var draft = ManagementDraft()

    private var original: TaskManagementMeta { task.meta.management ?? .empty }

    var body: some View {
        let patch = draft.buildPatch(against: original)
        let validationError = draft.validationMessage
        let populatedCount = ManagementDraft.populatedFieldCount(in: original)

        VStack(alignment: .leading, spacing: 6) {
            DisclosureGroup(isExpanded: $isExpanded) {
                VStack(alignment: .leading, spacing: 8) {
                    coreFields
                    DisclosureGroup("协作与追溯", isExpanded: $showCollab) {
                        collabFields.padding(.top, 6)
                    }
                    .font(FocalTypography.caption)
                    .foregroundStyle(FocalColorPalette.secondaryText.color)

                    if let validationError {
                        Text(validationError)
                            .font(FocalTypography.caption)
                            .foregroundStyle(FocalColorPalette.statusBlocked.color)
                    }
                    HStack(spacing: 6) {
                        Button("保存管理字段") {
                            Task { _ = await coordinator.updateTaskManagement(anchorID: anchorID, patch: patch) }
                        }
                        .font(FocalTypography.caption)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(patch.isEmpty || validationError != nil)
                        if !patch.isEmpty {
                            Button("重置") { draft = ManagementDraft(from: original) }
                                .font(FocalTypography.caption)
                                .controlSize(.small)
                        }
                        Spacer()
                    }
                }
                .padding(.top, 6)
            } label: {
                HStack(spacing: 6) {
                    Text("管理属性")
                        .font(FocalTypography.caption)
                        .foregroundStyle(FocalColorPalette.secondaryText.color)
                    if populatedCount > 0 {
                        miniPill("\(populatedCount) 项", tint: FocalColorPalette.neutralTag.color, mono: true)
                    }
                    if !patch.isEmpty {
                        miniPill("未保存", tint: FocalColorPalette.priorityP1.color)
                    }
                    Spacer(minLength: 0)
                }
            }
            if !isExpanded && populatedCount > 0 { summaryStrip }
        }
        .onAppear { draft = ManagementDraft(from: original) }
        .onChange(of: anchorID) { _, _ in draft = ManagementDraft(from: original) }
        .onChange(of: task.meta.management) { _, updated in draft = ManagementDraft(from: updated ?? .empty) }
    }

    private var coreFields: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                textField("编码", placeholder: "T-101", text: $draft.code)
                enumPicker("类型", emptyTitle: "无", selection: $draft.type)
            }
            HStack(spacing: 6) {
                textField("子类型", placeholder: "ui / api", text: $draft.subtype)
                textField("里程碑", placeholder: "M1", text: $draft.milestone)
            }
            HStack(spacing: 6) {
                textField("负责人", placeholder: "alice", text: $draft.owner)
                textField("成员", placeholder: "a, b", text: $draft.members)
            }
            HStack(spacing: 6) {
                textField("进度%", placeholder: "0-100", text: $draft.progress)
                enumPicker("模式", emptyTitle: "默认", selection: $draft.progressMode)
                textField("权重", placeholder: "1.0", text: $draft.weight)
            }
            HStack(spacing: 6) {
                textField("开始", placeholder: "YYYY-MM-DD", text: $draft.start)
                textField("实启", placeholder: "YYYY-MM-DD", text: $draft.actualStart)
                textField("剩余(分)", placeholder: "rem", text: $draft.rem)
            }
            HStack(spacing: 6) {
                enumPicker("风险", emptyTitle: "无", selection: $draft.risk)
                textField("阻塞原因", placeholder: "原因说明", text: $draft.blockedReason)
            }
            textField("摘要", placeholder: "一句话摘要", text: $draft.summary)
            textField("备注", placeholder: "补充备注", text: $draft.remark)
        }
    }

    private var collabFields: some View {
        VStack(alignment: .leading, spacing: 8) {
            textField("依赖锚点（逗号/空格分隔）", placeholder: "^abc123 ^def456", text: $draft.dependsOn)
            HStack(spacing: 6) {
                textField("报告人", placeholder: "reporter", text: $draft.reporter)
                textField("来源", placeholder: "manual / jira", text: $draft.source)
            }
            HStack(spacing: 6) {
                textField("评审人", placeholder: "a, b", text: $draft.reviewer)
                textField("关注人", placeholder: "a, b", text: $draft.watchers)
            }
            textField("外部引用", placeholder: "JIRA-123 / URL", text: $draft.externalRef)
        }
    }

    private var summaryStrip: some View {
        HStack(spacing: 4) {
            if let code = nonEmpty(original.code) {
                miniPill(code, tint: FocalColorPalette.secondaryText.color, mono: true)
            }
            if let type = original.type {
                miniPill(type.rawValue, tint: SmartGridManagementCellFactory.typeTint(for: type).color)
            }
            if let owner = nonEmpty(original.owner) {
                miniPill(owner, tint: FocalColorPalette.tagColor(for: owner))
            }
            if let progress = original.progress {
                let value = TaskManagementMeta.clampProgress(progress)
                miniPill("\(value)%", tint: SmartGridManagementCellFactory.progressTint(for: value, status: task.status).color, mono: true)
            }
            if let risk = original.risk {
                miniPill(risk.rawValue, tint: SmartGridManagementCellFactory.riskTint(for: risk).color)
            }
        }
    }

    private func miniPill(_ text: String, tint: Color, mono: Bool = false) -> some View {
        BorderlessPill(text: text, tint: tint, isMonospacedNumeric: mono, horizontalPadding: 5, verticalPadding: 1)
    }

    private func textField(_ label: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(FocalTypography.caption).foregroundStyle(FocalColorPalette.tertiaryText.color).lineLimit(1)
            TextField(placeholder, text: text).textFieldStyle(.roundedBorder)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func enumPicker<T: CaseIterable & Hashable & RawRepresentable>(
        _ label: String,
        emptyTitle: String,
        selection: Binding<T?>
    ) -> some View where T.RawValue == String {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(FocalTypography.caption).foregroundStyle(FocalColorPalette.tertiaryText.color).lineLimit(1)
            Picker("", selection: selection) {
                Text(emptyTitle).tag(T?.none)
                ForEach(Array(T.allCases), id: \.self) { item in
                    Text(item.rawValue).tag(T?.some(item))
                }
            }
            .labelsHidden()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}

private struct ManagementDraft: Equatable {
    var code = "", subtype = "", milestone = "", owner = "", members = ""
    var progress = "", weight = "", start = "", actualStart = "", rem = ""
    var summary = "", remark = "", blockedReason = "", dependsOn = ""
    var externalRef = "", source = "", reporter = "", reviewer = "", watchers = ""
    var type: TaskKindType?
    var progressMode: ProgressMode?
    var risk: RiskLevel?

    init() {}

    init(from meta: TaskManagementMeta) {
        code = meta.code ?? ""; type = meta.type; subtype = meta.subtype ?? ""
        milestone = meta.milestone ?? ""; owner = meta.owner ?? ""
        members = meta.members.joined(separator: ", ")
        progress = meta.progress.map(String.init) ?? ""; progressMode = meta.progressMode
        weight = meta.weight.map { String(format: "%g", $0) } ?? ""
        start = meta.start ?? ""; actualStart = meta.actualStart ?? ""
        rem = meta.remainingMinutes.map(String.init) ?? ""
        summary = meta.summary ?? ""; remark = meta.remark ?? ""
        risk = meta.risk; blockedReason = meta.blockedReason ?? ""
        dependsOn = meta.dependsOn.map(\.markdownToken).joined(separator: " ")
        externalRef = meta.externalRef ?? ""; source = meta.source ?? ""
        reporter = meta.reporter ?? ""; reviewer = meta.reviewer.joined(separator: ", ")
        watchers = meta.watchers.joined(separator: ", ")
    }

    var validationMessage: String? {
        let p = trim(progress), w = trim(weight), r = trim(rem)
        if !p.isEmpty, Int(p) == nil { return "进度需为 0-100 整数" }
        if !w.isEmpty { guard let v = Double(w), v.isFinite, v > 0 else { return "权重需为大于 0 的数字" } }
        if !r.isEmpty { guard let v = Int(r), v >= 0 else { return "剩余分钟需为非负整数" } }
        let bad = splitList(dependsOn).filter { parseAnchor($0) == nil }
        return bad.isEmpty ? nil : "无效依赖锚点：\(bad.joined(separator: ", "))"
    }

    static func populatedFieldCount(in m: TaskManagementMeta) -> Int {
        [
            m.code != nil, m.type != nil, m.subtype != nil, m.milestone != nil,
            m.owner != nil, !m.members.isEmpty, m.progress != nil, m.progressMode != nil,
            m.weight != nil, m.start != nil, m.actualStart != nil, m.remainingMinutes != nil,
            m.summary != nil, m.remark != nil, m.risk != nil, m.blockedReason != nil,
            !m.dependsOn.isEmpty, m.externalRef != nil, m.source != nil, m.reporter != nil,
            !m.reviewer.isEmpty, !m.watchers.isEmpty
        ].filter { $0 }.count
    }

    func buildPatch(against orig: TaskManagementMeta) -> TaskManagementPatch {
        let cd = strDiff(code, orig.code), st = strDiff(subtype, orig.subtype)
        let ms = strDiff(milestone, orig.milestone), ow = strDiff(owner, orig.owner)
        let sa = strDiff(start, orig.start), ac = strDiff(actualStart, orig.actualStart)
        let sm = strDiff(summary, orig.summary), rk = strDiff(remark, orig.remark)
        let br = strDiff(blockedReason, orig.blockedReason), ex = strDiff(externalRef, orig.externalRef)
        let sr = strDiff(source, orig.source), rp = strDiff(reporter, orig.reporter)
        let prVal = trim(progress).isEmpty ? nil : Int(trim(progress)).map(TaskManagementMeta.clampProgress)
        let wtVal = trim(weight).isEmpty ? nil : TaskManagementMeta.normalizeWeight(Double(trim(weight)))
        let rmVal = trim(rem).isEmpty ? nil : Int(trim(rem)).map { max(0, $0) }
        let mem = splitList(members), rev = splitList(reviewer), wat = splitList(watchers)
        let dep = splitList(dependsOn).compactMap(parseAnchor)
        return TaskManagementPatch(
            newCode: cd.new, clearCode: cd.clear, newType: type != orig.type ? type : nil, clearType: type == nil && orig.type != nil,
            newSubtype: st.new, clearSubtype: st.clear, newProgress: prVal != orig.progress ? prVal : nil, clearProgress: prVal == nil && orig.progress != nil,
            newProgressMode: progressMode != orig.progressMode ? progressMode : nil, clearProgressMode: progressMode == nil && orig.progressMode != nil,
            newWeight: wtVal != orig.weight ? wtVal : nil, clearWeight: wtVal == nil && orig.weight != nil,
            newStart: sa.new, clearStart: sa.clear, newActualStart: ac.new, clearActualStart: ac.clear,
            newRemainingMinutes: rmVal != orig.remainingMinutes ? rmVal : nil, clearRemainingMinutes: rmVal == nil && orig.remainingMinutes != nil,
            newOwner: ow.new, clearOwner: ow.clear, newMembers: mem != orig.members ? mem : nil,
            newReporter: rp.new, clearReporter: rp.clear, newReviewer: rev != orig.reviewer ? rev : nil,
            newWatchers: wat != orig.watchers ? wat : nil, newMilestone: ms.new, clearMilestone: ms.clear,
            newSummary: sm.new, clearSummary: sm.clear, newRemark: rk.new, clearRemark: rk.clear,
            newDependsOn: dep != orig.dependsOn ? dep : nil, newBlockedReason: br.new, clearBlockedReason: br.clear,
            newRisk: risk != orig.risk ? risk : nil, clearRisk: risk == nil && orig.risk != nil,
            newSource: sr.new, clearSource: sr.clear, newExternalRef: ex.new, clearExternalRef: ex.clear
        )
    }

    private func trim(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func strDiff(_ raw: String, _ orig: String?) -> (new: String?, clear: Bool) {
        let val = trim(raw)
        return val.isEmpty ? (nil, orig != nil) : (val != orig ? (val, false) : (nil, false))
    }
    private func splitList(_ raw: String) -> [String] {
        raw.split { $0 == "," || $0 == "，" || $0 == " " || $0 == "\n" }.map { trim(String($0)) }.filter { !$0.isEmpty }
    }
    private func parseAnchor(_ raw: String) -> AnchorID? {
        let token = trim(raw).lowercased()
        return AnchorID(rawValue: token.hasPrefix("^") ? String(token.dropFirst()) : token)
    }
}
#endif
