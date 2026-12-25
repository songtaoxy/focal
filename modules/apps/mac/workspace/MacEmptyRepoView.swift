#if os(macOS)
import AppKit
import FocalCore
import FocalDesign
import SwiftUI

/// Empty-state onboarding view guiding users to open a local repo or load the bundled `golden-repo`.
struct MacEmptyRepoView: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.colorScheme) private var colorScheme

    private var goldenRepoURL: URL? {
        Self.locateGoldenRepo()
    }

    var body: some View {
        ZStack {
            FocalColorPalette.surface(for: .tier0, scheme: colorScheme)
                .ignoresSafeArea()

            SurfaceCard(tier: .tier1, cornerRadius: FocalSurfaceTokens.cardCornerRadius, padding: 28) {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 10) {
                        Image(systemName: "folder.badge.gearshape")
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(FocalColorPalette.accent.color)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("打开 Focal 仓库")
                                .font(FocalTypography.title)
                                .foregroundStyle(FocalColorPalette.primaryText.color)
                            Text("选择本地 Markdown 任务仓库目录，或直接载入只读 golden-repo 示例")
                                .font(FocalTypography.caption)
                                .foregroundStyle(FocalColorPalette.secondaryText.color)
                        }
                    }

                    if let errorMessage = coordinator.errorBannerMessage {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(FocalColorPalette.statusBlocked.color)
                            Text(errorMessage)
                                .font(FocalTypography.caption)
                                .foregroundStyle(FocalColorPalette.primaryText.color)
                                .lineLimit(3)
                            Spacer()
                            Button("关闭") {
                                coordinator.dismissError()
                            }
                            .buttonStyle(.plain)
                            .font(FocalTypography.caption)
                            .foregroundStyle(FocalColorPalette.secondaryText.color)
                        }
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(FocalColorPalette.statusBlocked.color.opacity(colorScheme == .dark ? 0.16 : 0.10))
                        )
                    }

                    HStack(spacing: 12) {
                        Button {
                            chooseRepositoryDirectory()
                        } label: {
                            Label("选择目录…", systemImage: "folder")
                                .font(FocalTypography.bodyMedium)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(coordinator.isLoading)

                        if let goldenURL = goldenRepoURL {
                            Button {
                                openGoldenRepoSandbox(from: goldenURL)
                            } label: {
                                Label("加载 golden-repo", systemImage: "sparkles")
                                    .font(FocalTypography.bodyMedium)
                            }
                            .buttonStyle(.bordered)
                            .disabled(coordinator.isLoading)
                        }

                        if coordinator.isLoading {
                            ProgressView()
                                .controlSize(.small)
                        }
                    }

                    if goldenRepoURL == nil {
                        Text("未在当前运行路径旁检测到 modules/fixtures/golden-repo，请手动选择仓库目录。")
                            .font(FocalTypography.caption)
                            .foregroundStyle(FocalColorPalette.tertiaryText.color)
                    } else {
                        Text("提示：golden-repo 将以沙箱副本载入 Application Support/Focal/，sync bus 与索引亦保存于此，不会污染仓库目录。")
                            .font(FocalTypography.caption)
                            .foregroundStyle(FocalColorPalette.tertiaryText.color)
                    }
                }
                .frame(maxWidth: 520, alignment: .leading)
            }
            .padding(32)
        }
    }

    private func chooseRepositoryDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "打开仓库"
        panel.message = "请选择包含 Markdown 任务文件的 Focal 仓库根目录"

        if panel.runModal() == .OK, let selectedURL = panel.url {
            let folderName = selectedURL.lastPathComponent
            let slug = Self.safeSpaceID(for: folderName)
            openWorkspace(at: selectedURL, id: slug, name: folderName)
        }
    }

    private func openGoldenRepoSandbox(from sourceURL: URL) {
        do {
            let sandboxURL = try Self.prepareGoldenRepoSandbox(from: sourceURL)
            openWorkspace(at: sandboxURL, id: "golden-repo", name: "golden-repo")
        } catch {
            coordinator.errorBannerMessage = "准备 golden-repo 沙箱副本失败：\(error.localizedDescription)"
        }
    }

    static func prepareGoldenRepoSandbox(from sourceURL: URL) throws -> URL {
        let fm = FileManager.default
        let appSupportBase = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory
        let focalRoot = appSupportBase.appendingPathComponent("Focal", isDirectory: true)
        let sandboxURL = focalRoot.appendingPathComponent("golden-repo-sandbox", isDirectory: true)
        try fm.createDirectory(at: focalRoot, withIntermediateDirectories: true)
        if fm.fileExists(atPath: sandboxURL.path) {
            try fm.removeItem(at: sandboxURL)
        }
        try fm.copyItem(at: sourceURL, to: sandboxURL)
        return sandboxURL
    }

    private func openWorkspace(at repoURL: URL, id: String, name: String) {
        let busURL = Self.defaultSyncBusURL(for: id)
        let descriptor = SpaceDescriptor(
            id: id,
            name: name,
            repoPath: repoURL.standardizedFileURL.path,
            syncBusPath: busURL.path,
            isDefault: true
        )
        Task {
            await coordinator.openSpace(descriptor)
        }
    }

    private static func defaultSyncBusURL(for spaceID: String) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("Focal", isDirectory: true)
            .appendingPathComponent("sync-buses", isDirectory: true)
            .appendingPathComponent(spaceID, isDirectory: true)
    }

    private static func safeSpaceID(for rawName: String) -> String {
        let lowered = rawName.lowercased()
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = lowered.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let result = String(cleaned).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return result.isEmpty ? "local-space" : result
    }

    private static func locateGoldenRepo() -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []

        if let resURL = Bundle.main.resourceURL {
            candidates.append(resURL.appendingPathComponent("golden-repo", isDirectory: true))
        }
        let cwdURL = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
        candidates.append(cwdURL.appendingPathComponent("modules/fixtures/golden-repo", isDirectory: true))

        // Walk upward from this source file's compile-time directory for local CLT dev builds.
        var cursor = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0..<6 {
            candidates.append(cursor.appendingPathComponent("modules/fixtures/golden-repo", isDirectory: true))
            cursor.deleteLastPathComponent()
        }

        return candidates.first { url in
            var isDir: ObjCBool = false
            return fm.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
        }
    }
}
#endif
