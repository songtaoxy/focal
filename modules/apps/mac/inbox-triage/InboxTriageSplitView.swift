#if os(macOS)
import FocalCore
import FocalDesign
import SwiftUI

/// macOS Split Diff review view for AI inbox triage proposals with privacy circuit-breaker badges
/// and one-click `refs/focal-snapshots/*` atomic rollback.
struct InboxTriageSplitView: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var store: InboxTriageDiffStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    @State private var showAPIKeyPopover = false
    @State private var apiKeyDraft = ""

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            HSplitView {
                leftProposalPane
                    .frame(minWidth: 270, idealWidth: 320, maxWidth: 420)
                rightDiffPane
                    .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
            }
            if store.statusMessage != nil || store.errorMessage != nil {
                Divider()
                footerBanner
            }
        }
        .background(FocalColorPalette.surface(for: .tier0, scheme: colorScheme))
        .frame(minWidth: 780, minHeight: 520)
        .onAppear {
            store.refreshAPIKeyStatus()
            if store.inputItems.isEmpty {
                store.loadInboxItems(from: coordinator)
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            Label("AI 收件箱分拣 (Split Diff)", systemImage: "sparkles.rectangle.stack")
                .font(FocalTypography.sectionHeader)
                .foregroundStyle(FocalColorPalette.primaryText.color)

            if let model = store.lastModel {
                BorderlessPill(text: model, systemImage: "cpu", tint: FocalColorPalette.accent.color)
            }
            if !store.skippedItems.isEmpty {
                BorderlessPill(
                    text: "隐私熔断跳过 \(store.skippedItems.count)",
                    systemImage: "lock.shield.fill",
                    tint: FocalColorPalette.privateFence.color,
                    isMonospacedNumeric: true
                )
            }

            Spacer()

            Button {
                showAPIKeyPopover.toggle()
            } label: {
                BorderlessPill(
                    text: store.hasAPIKeyConfigured ? "Key 已配置" : "配置 Key",
                    systemImage: store.hasAPIKeyConfigured ? "key.fill" : "key",
                    tint: store.hasAPIKeyConfigured ? FocalColorPalette.statusDone.color : FocalColorPalette.priorityP1.color
                )
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showAPIKeyPopover, arrowEdge: .bottom) {
                apiKeyPopoverContent
            }

            Button("重载任务") {
                withAnimation(FocalSprings.snappy) {
                    store.loadInboxItems(from: coordinator)
                }
            }
            .disabled(store.isRunning || store.isApplying)

            Button {
                Task { await store.runTriage() }
            } label: {
                Label(store.isRunning ? "分拣中…" : "运行分拣", systemImage: "wand.and.stars")
            }
            .disabled(store.isRunning || store.isApplying || store.inputItems.isEmpty)

            Button {
                Task { await store.applySelectedProposals(coordinator: coordinator) }
            } label: {
                Text("应用勾选 (\(store.selectedApplicableCount))")
                    .monospacedDigit()
            }
            .buttonStyle(.borderedProminent)
            .disabled(store.isRunning || store.isApplying || store.selectedApplicableCount == 0)

            Button {
                Task { await store.rollbackLatestSnapshot(coordinator: coordinator) }
            } label: {
                Label("一键回滚", systemImage: "arrow.uturn.backward.circle")
            }
            .disabled(store.isApplying || store.latestSnapshotRef == nil)
            .help(store.latestSnapshotRef?.name ?? "应用整批前会自动创建 refs/focal-snapshots/* 安全快照")

            Button("完成") { dismiss() }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(FocalColorPalette.surface(for: .tier1, scheme: colorScheme))
    }

    private var apiKeyPopoverContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("DeepSeek API Key（写入系统钥匙串）")
                .font(FocalTypography.bodyMedium)
            SecureField("sk-...", text: $apiKeyDraft)
                .textFieldStyle(.roundedBorder)
                .frame(width: 260)
            HStack {
                Text("不会写入仓库或日志")
                    .font(FocalTypography.caption)
                    .foregroundStyle(FocalColorPalette.tertiaryText.color)
                Spacer()
                Button("保存") {
                    do {
                        try store.saveAPIKey(apiKeyDraft)
                        apiKeyDraft = ""
                        showAPIKeyPopover = false
                    } catch {
                        // Store stays safe without logging credential text.
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(14)
    }

    private var leftProposalPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("分拣提案 (\(store.rows.count))")
                        .font(FocalTypography.caption)
                        .foregroundStyle(FocalColorPalette.secondaryText.color)
                        .monospacedDigit()
                    Spacer()
                    if !store.rows.isEmpty {
                        Button("全选") {
                            withAnimation(FocalSprings.snappy) { store.selectAllEligible() }
                        }
                        .buttonStyle(.plain)
                        .font(FocalTypography.caption)
                        Button("清空") {
                            withAnimation(FocalSprings.snappy) { store.clearSelection() }
                        }
                        .buttonStyle(.plain)
                        .font(FocalTypography.caption)
                    }
                }

                if store.rows.isEmpty && store.skippedItems.isEmpty {
                    SurfaceCard(tier: .tier1, padding: 14) {
                        Text("已载入 \(store.inputItems.count) 条任务，点击「运行分拣」生成结构化 Diff 提案。")
                            .font(FocalTypography.caption)
                            .foregroundStyle(FocalColorPalette.secondaryText.color)
                            .monospacedDigit()
                    }
                }

                ForEach(store.rows) { row in
                    proposalRowCard(row)
                }

                if !store.skippedItems.isEmpty {
                    Divider().padding(.vertical, 4)
                    Text("本地隐私锁定（零外发 \(store.skippedItems.count)）")
                        .font(FocalTypography.caption)
                        .foregroundStyle(FocalColorPalette.privateFence.color)
                        .monospacedDigit()
                    ForEach(Array(store.skippedItems.enumerated()), id: \.offset) { _, item in
                        SurfaceCard(tier: .tier1, padding: 10) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Image(systemName: "lock.shield.fill")
                                        .foregroundStyle(FocalColorPalette.privateFence.color)
                                    Text("已拦截，未离开本机")
                                        .font(FocalTypography.caption)
                                        .foregroundStyle(FocalColorPalette.privateFence.color)
                                }
                                Text(item.originalLine)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(FocalColorPalette.secondaryText.color)
                                    .lineLimit(2)
                                if !item.propagatedTags.isEmpty {
                                    HStack(spacing: 4) {
                                        ForEach(item.propagatedTags, id: \.self) { tag in
                                            BorderlessPill.tag(tag)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(12)
        }
        .background(FocalColorPalette.surface(for: .tier0, scheme: colorScheme))
    }

    private func proposalRowCard(_ row: TriageProposalRow) -> some View {
        let isFocused = store.focusedRow?.id == row.id
        let isSelected = store.selectedIDs.contains(row.id)
        return SurfaceCard(tier: isFocused ? .tier2 : .tier1, padding: 10) {
            HStack(alignment: .top, spacing: 8) {
                Button {
                    withAnimation(FocalSprings.snappy) { store.toggleSelection(id: row.id) }
                } label: {
                    Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                        .foregroundStyle(row.isPrivacyLocked ? FocalColorPalette.tertiaryText.color : FocalColorPalette.accent.color)
                }
                .buttonStyle(.plain)
                .disabled(row.isPrivacyLocked || !row.proposal.diff.isChanged)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        BorderlessPill(text: row.proposal.action.rawValue, tint: FocalColorPalette.accent.color)
                        if row.isPrivacyLocked {
                            BorderlessPill(text: "隐私锁定", systemImage: "lock.fill", tint: FocalColorPalette.privateFence.color)
                        }
                        Spacer()
                    }
                    Text("\(row.proposal.suggestedArea) / \(row.proposal.suggestedProject)")
                        .font(FocalTypography.bodyMedium)
                        .foregroundStyle(FocalColorPalette.primaryText.color)
                        .lineLimit(1)
                    Text(row.proposal.diff.originalLine)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(FocalColorPalette.tertiaryText.color)
                        .lineLimit(1)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(FocalSprings.fluid) { store.focusedID = row.id }
            }
        }
    }

    private var rightDiffPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let ref = store.latestSnapshotRef {
                    BorderlessPill(
                        text: "安全快照：\(ref.name) (\(ref.commitHash.prefix(7)))",
                        systemImage: "camera.aperture",
                        tint: FocalColorPalette.statusDone.color,
                        isMonospacedNumeric: true
                    )
                }

                if let row = store.focusedRow {
                    focusedDetail(row)
                } else {
                    SurfaceCard(tier: .tier1, padding: 20) {
                        Text("选择左侧提案以审阅行级 Diff、目标路径与隐私保护状态。")
                            .font(FocalTypography.body)
                            .foregroundStyle(FocalColorPalette.secondaryText.color)
                    }
                }
            }
            .padding(16)
        }
        .background(FocalColorPalette.surface(for: .tier0, scheme: colorScheme))
    }

    private func focusedDetail(_ row: TriageProposalRow) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SurfaceCard(tier: .tier1, padding: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text("\(row.proposal.suggestedArea) / \(row.proposal.suggestedProject) · \(row.proposal.suggestedSection)")
                            .font(FocalTypography.sectionHeader)
                        Spacer()
                        if let prio = row.proposal.priority {
                            BorderlessPill(text: "!\(prio)", tint: FocalColorPalette.priorityP1.color, isMonospacedNumeric: true)
                        }
                    }
                    Text(row.proposal.rationale)
                        .font(FocalTypography.caption)
                        .foregroundStyle(FocalColorPalette.secondaryText.color)
                    if !row.proposal.tags.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(row.proposal.tags, id: \.self) { BorderlessPill.tag($0) }
                        }
                    }
                }
            }

            if row.isPrivacyLocked {
                SurfaceCard(tier: .tier2, padding: 10) {
                    Label("隐私标记已锁定：应用与外发链路严禁剥离 #private / @local。", systemImage: "lock.shield.fill")
                        .font(FocalTypography.caption)
                        .foregroundStyle(FocalColorPalette.privateFence.color)
                }
            }

            SurfaceCard(tier: .tier1, padding: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("行级 Diff 预览")
                        .font(FocalTypography.bodyMedium)
                    diffLineBlock(prefix: "-", text: row.proposal.diff.originalLine, tint: FocalColorPalette.statusBlocked.color)
                    diffLineBlock(prefix: "+", text: row.proposal.diff.targetLine, tint: FocalColorPalette.statusDone.color)
                }
            }
        }
    }

    private func diffLineBlock(prefix: String, text: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(prefix)
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(FocalColorPalette.primaryText.color)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: FocalSurfaceTokens.barCornerRadius, style: .continuous)
                .fill(tint.opacity(colorScheme == .dark ? 0.14 : 0.09))
        )
    }

    private var footerBanner: some View {
        HStack(spacing: 8) {
            if let error = store.errorMessage {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(FocalColorPalette.statusBlocked.color)
                Text(error).font(FocalTypography.caption).foregroundStyle(FocalColorPalette.statusBlocked.color)
            } else if let status = store.statusMessage {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(FocalColorPalette.statusDone.color)
                Text(status).font(FocalTypography.caption).foregroundStyle(FocalColorPalette.secondaryText.color)
            }
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(FocalColorPalette.surface(for: .tier1, scheme: colorScheme))
    }
}
#endif
