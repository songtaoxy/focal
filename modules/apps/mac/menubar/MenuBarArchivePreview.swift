#if os(macOS)
import FocalCore
import FocalDesign
import Foundation
import SwiftUI

/// Read-only snapshot of 14-day cold-archive dry-run candidates under the active space.
struct ArchiveDryRunSummary: Sendable, Equatable {
    let candidateTaskCount: Int
    let affectedProjectCount: Int
    let archiveMonths: [String]
    let scannedFileCount: Int
    let errorText: String?

    static let empty = ArchiveDryRunSummary(
        candidateTaskCount: 0,
        affectedProjectCount: 0,
        archiveMonths: [],
        scannedFileCount: 0,
        errorText: nil
    )
}

/// Off-main-actor read-only scanner backed by `AutoArchiver.buildPlan`.
enum ArchiveDryRunScanner {
    static func scan(repoPath: String) async -> ArchiveDryRunSummary {
        await Task.detached(priority: .utility) {
            let rootURL = URL(fileURLWithPath: repoPath, isDirectory: true).standardizedFileURL
            let areasURL = rootURL.appendingPathComponent("areas", isDirectory: true)
            let fm = FileManager.default
            guard fm.fileExists(atPath: areasURL.path) else { return .empty }

            let comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
            guard let refDate = FocalCalendarDate(
                year: comps.year ?? 2026,
                month: comps.month ?? 1,
                day: comps.day ?? 1
            ) else {
                return .empty
            }
            let archiver = AutoArchiver(policy: .default)
            let rootPrefix = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"
            guard let enumerator = fm.enumerator(
                at: areasURL,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else {
                return .empty
            }

            var candidateCount = 0
            var projectCount = 0
            var scannedCount = 0
            var months = Set<String>()

            while let fileURL = enumerator.nextObject() as? URL {
                guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey]),
                      values.isRegularFile == true,
                      fileURL.pathExtension.lowercased() == "md" else { continue }
                let fullPath = fileURL.standardizedFileURL.path
                guard fullPath.hasPrefix(rootPrefix) else { continue }
                let relPath = String(fullPath.dropFirst(rootPrefix.count))
                scannedCount += 1
                do {
                    let data = try Data(contentsOf: fileURL)
                    let plan = try archiver.buildPlan(sourceData: data, sourceProjectPath: relPath, referenceDate: refDate)
                    if !plan.isEmpty {
                        projectCount += 1
                        candidateCount += plan.archivedAnchorIDs.count
                        for block in plan.blocks {
                            months.insert(block.monthKey)
                        }
                    }
                } catch {
                    return ArchiveDryRunSummary(
                        candidateTaskCount: candidateCount,
                        affectedProjectCount: projectCount,
                        archiveMonths: months.sorted(),
                        scannedFileCount: scannedCount,
                        errorText: "预览中断：\(error.localizedDescription)"
                    )
                }
            }
            return ArchiveDryRunSummary(
                candidateTaskCount: candidateCount,
                affectedProjectCount: projectCount,
                archiveMonths: months.sorted(),
                scannedFileCount: scannedCount,
                errorText: nil
            )
        }.value
    }
}

/// Menu bar card rendering read-only 14-day cold-archive dry-run stats.
struct MenuBarArchivePreviewCard: View {
    @Environment(\.colorScheme) private var colorScheme
    let hasActiveSpace: Bool
    let summary: ArchiveDryRunSummary
    let isScanning: Bool
    let onRefresh: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: FocalSurfaceTokens.cardCornerRadius, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("14 天冷归档 Dry-Run", systemImage: "archivebox")
                    .font(FocalTypography.caption)
                    .foregroundStyle(FocalColorPalette.secondaryText.color)
                Spacer()
                Button(action: onRefresh) {
                    Image(systemName: isScanning ? "hourglass" : "arrow.clockwise")
                        .font(.system(size: 11))
                }
                .buttonStyle(.plain)
                .disabled(isScanning || !hasActiveSpace)
            }
            if !hasActiveSpace {
                Text("打开仓库后预览待归档统计（只读无写盘）")
                    .font(FocalTypography.caption)
                    .foregroundStyle(FocalColorPalette.tertiaryText.color)
            } else if let errorText = summary.errorText {
                Text(errorText)
                    .font(FocalTypography.numericMicro)
                    .foregroundStyle(FocalColorPalette.privateFence.color)
                    .lineLimit(2)
            } else {
                HStack(spacing: 12) {
                    metricChip(title: "候选任务", value: "\(summary.candidateTaskCount)")
                    metricChip(title: "涉及项目", value: "\(summary.affectedProjectCount)")
                    metricChip(title: "已扫文件", value: "\(summary.scannedFileCount)")
                }
                if !summary.archiveMonths.isEmpty {
                    Text("目标月份：" + summary.archiveMonths.joined(separator: ", "))
                        .font(FocalTypography.numericMicro)
                        .foregroundStyle(FocalColorPalette.tertiaryText.color)
                        .lineLimit(1)
                }
            }
        }
        .padding(10)
        .background(shape.fill(FocalColorPalette.surface(for: .tier1, scheme: colorScheme)))
        .overlay(
            shape.strokeBorder(
                FocalColorPalette.subtleBorder.color.opacity(colorScheme == .dark ? 0.85 : 0.65),
                lineWidth: FocalSurfaceTokens.darkTopHairlineWidth
            )
        )
    }

    private func metricChip(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(FocalColorPalette.primaryText.color)
            Text(title)
                .font(FocalTypography.numericMicro)
                .foregroundStyle(FocalColorPalette.tertiaryText.color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
#endif
