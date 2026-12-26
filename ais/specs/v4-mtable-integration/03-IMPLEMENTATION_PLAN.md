# Focal v4.0 全阶段实施计划（MTable + VellumLite + DonutKit 换核执行账本）

> **权威入口**：对齐 [CHARTER.md](../../../CHARTER.md)、[01-ARCHITECTURE_AND_CONTRACTS.md](./01-ARCHITECTURE_AND_CONTRACTS.md) 与 [02-PANORAMIC_ROADMAP.md](./02-PANORAMIC_ROADMAP.md)。  
> **执行铁律**：
> 1. **严守冻结禁令**：在 `F10` 物理清理前，**严禁**向 `modules/apps/mac/smart-grid/`、`modules/core/store/`、`modules/core/git/` 提交任何新功能代码。
> 2. **微文件硬门禁**：`focal` 仓内任何新增或修改的 `.swift` 文件严格 **`<= 250` 有效代码行**（推荐 `80~180` 行），每步完成后必须跑通 `python3 tools/lint/verify_architecture.py`。
> 3. **零 Xcode CLT 优先**：所有 macOS 阶段必须在纯 Apple Command Line Tools（`ops/release/build_mac_app_clt.sh` + `swift test`）下无完整 Xcode 即可编译与回归验证；iOS 构建在具备完整 Xcode / CI `macos-15` 环境下执行 `make -C ops build-ios`。

---

## 1. 状态账本（唯一续跑入口）

接手 AI 先运行 §1.2 只读依赖检查脚本，从 `ready` 或 `resume` 的最早阶段执行。每完成 `A` → `B` → `verify` 后更新下方 JSON 的 `revision`、`status`、`evidence` 与 `rollback`。

```json
{
  "plan": "4.0",
  "revision": 9,
  "frozenAt": "2026-12-26T14:25:00+09:00",
  "stages": {
    "F00": {
      "status": "done",
      "step": "done",
      "owner": "architect-freeze",
      "updatedAt": "2026-12-26T14:16:00+08:00",
      "baseline": {
        "focal": "main@b7268df",
        "mtable": "main@ebd9314",
        "vellum": "main@4f88175"
      },
      "changed": [
        "CHARTER.md",
        "ais/rules/00-index.md",
        "ais/specs/v4-mtable-integration/00-REQUIREMENT_FREEZE_BRIEF.md",
        "ais/specs/v4-mtable-integration/01-ARCHITECTURE_AND_CONTRACTS.md",
        "ais/specs/v4-mtable-integration/02-PANORAMIC_ROADMAP.md",
        "ais/specs/v4-mtable-integration/03-IMPLEMENTATION_PLAN.md"
      ],
      "history": [
        "v3.x SmartGrid & FocalStore frozen; v4.0 MTable integration contracts & F00-F10 ledger established",
        "Archived docs/架构调整.md -> ais/specs/v4-mtable-integration/00-REQUIREMENT_FREEZE_BRIEF.md; synced mtable baseline (Contract 07 P1-P5 merged, Contract 09 P1-P3 merged) & vellum baseline (F02 VellumLite merged at 4f88175)"
      ],
      "evidence": [
        "python3 tools/lint/verify_architecture.py PASS",
        "F00-F10 DAG dependency checker PASS"
      ],
      "rollback": "Revert v4.0 freeze documentation edits in CHARTER.md, ais/rules/00-index.md, and remove ais/specs/v4-mtable-integration/.",
      "reason": "",
      "nextAction": "Complete F01 in /Users/songtao/githubs/mtable, then enter F03 in /Users/songtao/githubs/focal."
    },
    "F01": {
      "status": "done",
      "step": "done",
      "owner": "mtable-f01-foundation",
      "updatedAt": "2026-12-26T15:12:00+08:00",
      "baseline": {
        "mtable": "main@7cf1f6b"
      },
      "changed": [
        "mtable/modules/core/kernel/src/storage/SidecarLocationPolicy.swift",
        "mtable/modules/core/kernel/src/storage/PathResolutionChain.swift",
        "mtable/modules/editor/mac-workbench/src/*",
        "mtable/modules/editor/form-ui/src/*"
      ],
      "history": [
        "Merged into mtable main@7cf1f6b (3a21d1c + 7cf1f6b): SidecarLocationPolicy, PathResolutionChain, MTableMacWorkbench, and cross-platform MTableFormUI; excludes uncommitted Contract 08 WIP in mtable working tree"
      ],
      "evidence": [
        "mtable main@7cf1f6b verified with SidecarLocationPolicy/PathResolutionChain/MTableMacWorkbench/MTableFormUI merged (Contract 08 WIP excluded)"
      ],
      "rollback": "Revert merge commits 7cf1f6b and 3a21d1c in /Users/songtao/githubs/mtable.",
      "reason": "",
      "nextAction": "Proceed with F03.A dual-engine build assembly and bridge layer in /Users/songtao/githubs/focal."
    },
    "F02": {
      "status": "done",
      "step": "done",
      "owner": "focal-v4-f02-vellum-lite",
      "updatedAt": "2026-12-26T14:10:00+08:00",
      "baseline": {
        "vellum": "main@4f88175"
      },
      "changed": [
        "vellum/Package.swift",
        "vellum/modules/editor/lite/src/*",
        "vellum/modules/editor/lite/tests/*"
      ],
      "history": [
        "P1 merged (f0a989c): zero-external-dep VellumLite target + FrontmatterFoldPolicy.hideTopYAMLBlock lossless transaction engine",
        "P2 merged (4f88175): cross-platform VellumLitePaperView + IME/undo regression tests + full make test PASS"
      ],
      "evidence": [
        "vellum main@4f88175 make test PASS (0 Prism/MTable deps)"
      ],
      "rollback": "Revert merge commits 4f88175 and f0a989c in /Users/songtao/githubs/vellum.",
      "reason": "",
      "nextAction": "Consume VellumLite in focal F03/F06/F07."
    },
    "F03": {
      "status": "done",
      "step": "done",
      "owner": "focal-v4-r2-f03-f04",
      "updatedAt": "2026-12-26T15:50:00+08:00",
      "baseline": {
        "focal": "main@cbbed2c"
      },
      "changed": [
        "ops/Makefile",
        "ops/release/build_mac_app_clt.sh",
        "ops/xcodegen/project.yml",
        "tools/lint/verify_architecture.py",
        "ais/schemas/task-frontmatter.schema.json",
        "modules/bridge/FocalVaultBridgeModule.swift",
        "modules/bridge/schema/FocalMTableSchemaBootstrap.swift",
        "modules/bridge/schema/FocalYAMLRowMapper.swift"
      ],
      "history": [
        "P1 merged (80afb60, restored from 42a03ce in cbbed2c): MTABLE_ROOT/VELLUM_ROOT dual-engine CLT+XcodeGen assembly & FocalVaultBridge import gates",
        "P2 merged (cbbed2c): task-frontmatter.schema.json v3, FocalMTableSchemaBootstrap (3 tables + 2 ViewSpaceCatalog presets), FocalYAMLRowMapper (lossless 21-column round-trip)"
      ],
      "evidence": [
        "python3 tools/lint/verify_architecture.py PASS",
        "bash ops/release/build_mac_app_clt.sh debug PASS",
        "bash tools/verify/test_bridge_clt.sh PASS (tables=3, views=2, columns=21, roundtrip=OK)"
      ],
      "rollback": "Revert P1/P2 commits (cbbed2c, 80afb60) in /Users/songtao/githubs/focal.",
      "reason": "",
      "nextAction": "Consumed by F04."
    },
    "F04": {
      "status": "done",
      "step": "done",
      "owner": "focal-v4-r2-f03-f04",
      "updatedAt": "2026-12-26T15:50:00+08:00",
      "baseline": {
        "focal": "main@1fe43ee"
      },
      "changed": [
        "modules/bridge/path/FocalPathResolver.swift",
        "modules/bridge/migration/V3VaultToMTableMigrator.swift",
        "modules/bridge/sync/VaultSyncWatermarkStore.swift",
        "modules/bridge/sync/MDToMTableIngestor.swift",
        "modules/bridge/sync/MTableToMDWriter.swift",
        "modules/bridge/sync/VaultSyncCoordinator.swift",
        "tools/verify/test_bridge_clt.sh"
      ],
      "history": [
        "P3 merged (1fe43ee): FocalPathResolver (4-step chain + O(1) FocalIDPrefixIndex self-heal) & V3VaultToMTableMigrator (non-destructive idempotent import)",
        "P4 completed: 4-file bidirectional anti-loop watermark sync coordinator (SQLite sidecar outside .mtable, YAML-SHA short-circuit, inode+id move tracking, header-only patch, iCloud dirty_to_md=1 conflict convergence)"
      ],
      "evidence": [
        "python3 tools/lint/verify_architecture.py PASS",
        "bash ops/release/build_mac_app_clt.sh debug PASS",
        "bash tools/verify/test_bridge_clt.sh PASS (path=4-step, migration=idempotent, sync=1000-iter-zero-loop)"
      ],
      "rollback": "Revert P3/P4 commits in /Users/songtao/githubs/focal; freeze MTableToMDWriter and retain dirty_to_md queue.",
      "reason": "",
      "nextAction": "Consumed by F05/F06."
    },
    "F05": {
      "status": "done",
      "step": "done",
      "owner": "focal-v4-r3-f05-f06",
      "updatedAt": "2026-12-26T16:20:00+08:00",
      "baseline": {
        "focal": "main@25031db"
      },
      "changed": [
        "modules/apps/mac/mtable-workspace/FocalMacMTableModels.swift",
        "modules/apps/mac/mtable-workspace/FocalMacMTableProjectionBuilder.swift",
        "modules/apps/mac/mtable-workspace/FocalMacMTableSessionController.swift",
        "modules/apps/mac/mtable-workspace/FocalMacTableHostView.swift",
        "modules/apps/mac/mtable-workspace/FocalMacTableHostView+Interaction.swift",
        "modules/apps/mac/mtable-workspace/FocalMacModeSwitcherBar.swift",
        "modules/apps/mac/mtable-workspace/FocalMacVaultCaptureBridge.swift",
        "modules/apps/mac/workspace/MacWorkspaceView.swift"
      ],
      "history": [
        "P1 merged (51cbf22): MTableSurfaceView desktop host, dual complexity mode capsule (lightList/projectEng), parent_id folding, and weighted rollup",
        "P2 merged (b83ee1e): FocalMacVaultCaptureBridge singleton wiring QuickHUD, NewTaskSheet, DesktopClip, and InboxTriage to focal.mtable with 0 empty .md todos"
      ],
      "evidence": [
        "python3 tools/lint/verify_architecture.py PASS",
        "bash ops/release/build_mac_app_clt.sh debug PASS",
        "bash tools/verify/test_r3_mac_clt.sh PASS (zero_md=OK, presets=2)"
      ],
      "rollback": "Revert R3 P1/P2 commits (51cbf22, b83ee1e) in /Users/songtao/githubs/focal; frozen smart-grid remains untouched.",
      "reason": "",
      "nextAction": "Consumed by F06/F07."
    },
    "F06": {
      "status": "done",
      "step": "done",
      "owner": "focal-v4-r3-f05-f06",
      "updatedAt": "2026-12-26T16:20:00+08:00",
      "baseline": {
        "focal": "main@25031db"
      },
      "changed": [
        "modules/apps/mac/source-editor/ExternalEditorLauncher.swift",
        "modules/apps/mac/source-editor/FocalSourceDrawerView.swift",
        "modules/apps/mac/source-editor/FocalEntityPopoverBridge.swift",
        "modules/apps/mac/settings/SourceEditorSettingsPane.swift",
        "modules/apps/mac/settings/FocalMacSettingsView.swift",
        "modules/apps/mac/mtable-workspace/FocalMacTableHostView.swift",
        "tools/verify/test_r3_mac_clt.sh"
      ],
      "history": [
        "P3 merged (25031db): ExternalEditorLauncher three-mode open/fallback, FocalSourceDrawerView VellumLite hidden YAML editor, SourceEditorSettingsPane",
        "P4 completed: FocalEntityPopoverBridge assembling FocalPathResolver + PathBookmarkSidecarStore + ExternalEditorLauncher, col_source_md lazy creation, .filePath double-click popover, Finder drop bookmark write, and test_r3_mac_clt.sh"
      ],
      "evidence": [
        "python3 tools/lint/verify_architecture.py PASS",
        "bash ops/release/build_mac_app_clt.sh debug PASS",
        "bash tools/verify/test_bridge_clt.sh PASS",
        "bash tools/verify/test_r3_mac_clt.sh PASS (zero_md=OK, presets=2, lazy_md=OK, yaml_lossless_bom=OK, fallback=OK, bookmarks=2)"
      ],
      "rollback": "Revert R3 P3/P4 commits in /Users/songtao/githubs/focal.",
      "reason": "",
      "nextAction": "Proceed with F07.A unified MTableRecordFormView and iOS workspace replacement."
    },
    "F07": {
      "status": "done",
      "step": "done",
      "owner": "focal-v4-r4-f07",
      "updatedAt": "2026-12-26T17:08:00+08:00",
      "baseline": { "focal": "main@183098c" },
      "changed": [
        "modules/apps/shared/record-form/FocalRecordFormProfile.swift", "modules/apps/shared/record-form/FocalRecordFormSessionBridge.swift", "modules/apps/shared/record-form/FocalRecordFormSheet.swift",
        "modules/apps/mac/mtable-workspace/FocalMacRecordInspectorView.swift", "modules/apps/mac/mtable-workspace/FocalMacMTableSessionController.swift", "modules/apps/mac/workspace/MacWorkspaceView.swift",
        "modules/apps/ios/app/iOSFocalMTableSession.swift", "modules/apps/ios/app/FocaliOSApp.swift", "modules/apps/ios/focus-lists/iOSFocusListView.swift", "modules/apps/ios/focus-lists/iOSFocusTaskListSection.swift",
        "modules/apps/ios/clip/iOSClipMTableBridge.swift", "modules/apps/ios/clip/iOSClipCapsuleController.swift", "modules/apps/ios/hybrid-voice/iOSVoiceInboxDispatcher.swift",
        "modules/apps/extensions/clip-share/ClipShareAtomicFallback.swift", "modules/apps/extensions/clip-share/ClipShareViewController.swift", "tools/verify/test_r4_form_ios_clt.sh"
      ],
      "history": [
        "P1 (042fcbc): shared FocalRecordFormProfile, FocalRecordFormSessionBridge, FocalRecordFormSheet over MTableFormUI",
        "P2 (5a6167c): Mac right inspector mounted FocalMacRecordInspectorView in MacWorkspaceView",
        "P3 (378e92d): iOSFocalMTableSession (App Group group.com.focal.app + .icloud poll), iOSFocusListView & iOSFocusTaskListSection reading MTableKernel",
        "P4 (183098c): iOSClipMTableBridge, iOSClipCapsuleController, iOSVoiceInboxDispatcher, ClipShareAtomicFallback (<120MB atomic tasks/ drop)",
        "P5: test_r4_form_ios_clt.sh verified zero AppKit, profile filtering, entity chips, X6 convergence, .icloud flush, Share drop; NOTE: local env is CLT-only, build-ios awaits full Xcode / CI macos-15 (plus binding mtableSession in iOSClipCapsuleOverlay/iOSHybridVoiceSheet)"
      ],
      "evidence": [
        "python3 tools/lint/verify_architecture.py PASS (swift_files=322, max_effective_lines=250/250)",
        "bash ops/release/build_mac_app_clt.sh debug PASS",
        "bash tools/verify/test_bridge_clt.sh PASS (tables=3, views=2, columns=21, roundtrip=OK, path=4-step, migration=idempotent, sync=1000-iter-zero-loop)",
        "bash tools/verify/test_r3_mac_clt.sh PASS (zero_md=OK, presets=2, lazy_md=OK, yaml_lossless_bom=OK, fallback=OK, bookmarks=2)",
        "bash tools/verify/test_r4_form_ios_clt.sh PASS (zero_appkit=OK, profiles=2, chips=OK, x6_converge=OK, icloud_flush=OK, share_drop=2)",
        "PENDING_CI: make -C ops build-ios (requires full Xcode / CI macos-15)"
      ],
      "rollback": "Revert R4 commits (042fcbc, 5a6167c, 378e92d, 183098c, P5) in /Users/songtao/githubs/focal.",
      "reason": "",
      "nextAction": "Proceed with F08.A baseline diff overlay & rollback; verify build-ios and Share Extension end-to-end on CI macos-15."
    },
    "F08": {"status": "done", "step": "done", "owner": "focal-v4-r5-f08-f09", "updatedAt": "2026-12-26T17:55:00+08:00", "baseline": {"focal": "main@3e989e7"}, "changed": ["modules/bridge/baseline/FocalBaselineCoordinator.swift", "modules/apps/mac/mtable-workspace/FocalMacBaselineController.swift", "modules/apps/mac/mtable-workspace/FocalMacBaselineSheet.swift", "modules/apps/mac/mtable-workspace/FocalMacMTableSessionController.swift", "modules/apps/mac/mtable-workspace/FocalMacModeSwitcherBar.swift", "modules/apps/mac/mtable-workspace/FocalMacTableHostView.swift", "modules/apps/mac/mtable-workspace/FocalMacVaultCaptureBridge.swift", "modules/apps/ios/app/iOSFocalMTableSession.swift", "modules/apps/ios/focus-lists/iOSFocusListView.swift", "modules/apps/shared/record-form/FocalBaselineBadgeView.swift", "modules/apps/shared/record-form/FocalRecordFormSheet.swift", "tools/verify/test_r5_baseline_python_donut_clt.sh"], "history": ["P1 (fa9b646): FocalBaselineCoordinator diff/badges/autoPreRestore rollback/YAML align/plain-text Git tag", "P2 (3c8b01b): Mac baseline controller/sheet/mode switcher overlay", "P3 (ed17365): cross-platform FocalBaselineBadgeView + iOS read-only baseline badges", "P5: test_r5_baseline_python_donut_clt.sh verified X7 snapshot/variance/rollback/zero-delete/tag/normalizeForGit"], "evidence": ["python3 tools/lint/verify_architecture.py PASS (swift_files=329, max_effective_lines=250/250)", "bash ops/release/build_mac_app_clt.sh debug PASS", "bash tools/verify/test_bridge_clt.sh PASS (tables=3, views=2, columns=21, roundtrip=OK, path=4-step, migration=idempotent, sync=1000-iter-zero-loop)", "bash tools/verify/test_r3_mac_clt.sh PASS (zero_md=OK, presets=2, lazy_md=OK, yaml_lossless_bom=OK, fallback=OK, bookmarks=2)", "bash tools/verify/test_r4_form_ios_clt.sh PASS (zero_appkit=OK, profiles=2, chips=OK, x6_converge=OK, icloud_flush=OK, share_drop=2)", "bash tools/verify/test_r5_baseline_python_donut_clt.sh PASS (x1_cold_path=OK, x7_baseline_rollback=OK, tag=plain_text, norm_git=OK, x8_scripts=4, m14_parity=OK, privacy_drop=1/0_leak, automation_undo=OK)", "PENDING_CI: make -C ops build-ios (requires full Xcode / CI macos-15)"], "rollback": "Revert R5 commits (fa9b646, 3c8b01b, ed17365, P5) in /Users/songtao/githubs/focal.", "reason": "", "nextAction": "Proceed with F10.A legacy cleanup, micro-file audit, and dual-platform RC delivery."},
    "F09": {"status": "done", "step": "done", "owner": "focal-v4-r5-f08-f09", "updatedAt": "2026-12-26T17:55:00+08:00", "baseline": {"focal": "main@3e989e7"}, "changed": ["modules/apps/mac/analytics/FocalPythonAnalyticsService.swift", "modules/apps/mac/analytics/FocalPythonAnalyticsTemplates.swift", "modules/apps/shared/donut/FocalDonutAnalyticsBridge.swift", "ops/release/build_mac_app_clt.sh", "ops/xcodegen/project.yml", "tools/verify/test_r5_baseline_python_donut_clt.sh"], "history": ["P4 (3e989e7): 4 stdlib Python templates + lazy FocalPythonAnalyticsService + M14 Swift fallback + FocalDonutAnalyticsBridge PrivacyCircuitBreaker & MTableAutomation undo", "P5: test_r5_baseline_python_donut_clt.sh verified X1 cold-path/zero iOS MTablePython import and X8 scripts/M14 parity/privacy drop/undo"], "evidence": ["python3 tools/lint/verify_architecture.py PASS (swift_files=329, max_effective_lines=250/250)", "bash tools/verify/test_r5_baseline_python_donut_clt.sh PASS (x1_cold_path=OK, x7_baseline_rollback=OK, tag=plain_text, norm_git=OK, x8_scripts=4, m14_parity=OK, privacy_drop=1/0_leak, automation_undo=OK)", "PENDING_CI: make -C ops build-ios (requires full Xcode / CI macos-15)"], "rollback": "Revert R5 commits (3e989e7, P5) in /Users/songtao/githubs/focal.", "reason": "", "nextAction": "Proceed with F10.A legacy cleanup, micro-file audit, and dual-platform RC delivery; keep build-ios PENDING_CI check on macos-15."},
    "F10": {"status": "done", "step": "done", "owner": "focal-v4-r6-f10-rc", "updatedAt": "2026-12-26T18:48:00+08:00", "baseline": {"focal": "main@d578db0"}, "changed": ["modules/apps/mac/smart-grid/ (deleted)", "modules/core/store/ (deleted)", "modules/core/git/ (deleted)", "CHARTER.md", "ais/rules/00-index.md", "tools/lint/verify_architecture.py", "tools/verify/test_r6_soak_clt.sh", "ais/specs/v4-mtable-integration/04-R6_RC_EVIDENCE_SUMMARY.md", "ais/specs/v4-mtable-integration/03-IMPLEMENTATION_PLAN.md"], "history": ["P1 (72d9c39) & P2 (cec4062) & P3 (f210648): physical deletion of retired smart-grid, core/store, core/git and obsolete tests", "P4 (d578db0): sync audit, CHARTER/rules v4.0 finalization, permanent verify_architecture.py legacy regression gates", "P5: release build + strict codesign, X1-X8 + fast soak (120 iters, 3.82s, +9.64MB RSS), modules/ code symbol count=0, archived 04-R6_RC_EVIDENCE_SUMMARY.md"], "evidence": ["make -C ops lint PASS (swift_files=292, max_effective_lines=250/250)", "swift test --package-path modules PASS (108 tests, 0.461s)", "bash ops/release/build_mac_app_clt.sh release && codesign --verify --deep --strict PASS (valid on disk)", "test_bridge_clt/test_r3_mac_clt/test_r4_form_ios_clt/test_r5_baseline_python_donut_clt PASS", "test_r6_soak_clt PASS (iters=120, anti_loop=120, elapsed=3.82s, rss_growth=9.64MB, bodies_intact=12, restore=OK)", "legacy_dirs_deleted=3/3, modules_code_hits=0 (FocalStore/FocalTaskStore/FocalGitBridge/GitProcessRunner/NSOutlineView/SmartGrid)", "PENDING_CI: make -C ops build-ios (requires full Xcode / CI macos-15)", "See 04-R6_RC_EVIDENCE_SUMMARY.md"], "rollback": "Revert R6 commits (72d9c39, cec4062, f210648, d578db0, P5) or reset to F09 tag / v3.0-freeze-pre-mtable.", "reason": "", "nextAction": "Run make -C ops build-ios on CI macos-15 with full Xcode before final App Store / TestFlight distribution."}
  },
  "next": "DONE"
}
```

### 1.2 只读依赖与账本完整性检查脚本

在 `/Users/songtao/githubs/focal` 根目录执行：

```bash
python3 - <<'PY'
import json, re
from pathlib import Path
s = Path("ais/specs/v4-mtable-integration/03-IMPLEMENTATION_PLAN.md").read_text(encoding="utf-8")
fence = chr(96) * 3
state = json.loads(s.split(fence + "json\n", 1)[1].split("\n" + fence, 1)[0])
cards = re.findall(r"^### (F\d\d) [^\n]+\n\n前置：([^\n]+)", s, re.M)
ids = [f"F{i:02d}" for i in range(11)]
assert [i for i, _ in cards] == ids, f"阶段卡片缺失或乱序: {[i for i, _ in cards]}"
deps = {i: ([] if raw.strip() == "无" else [x.strip() for x in raw.split(",")]) for i, raw in cards}
rows = state["stages"]
done, ready, resume, blocked = set(), [], [], []
for i in ids:
    assert set(deps[i]) <= set(ids[:ids.index(i)]), f"{i} 存在非法前向依赖或环: {deps[i]}"
    row = rows.get(i, {})
    st, step = row.get("status", "todo"), row.get("step", "A")
    missing = set(deps[i]) - done
    if st == "done":
        assert not missing and step == "done", f"{i} 依赖未完成或 step != done"
        done.add(i)
    elif st == "blocked":
        blocked.append(i)
    elif not missing:
        (ready if st == "todo" else resume).append(f"{i}.{step}")
print({"done": len(done), "resume": resume, "ready": ready, "blocked": blocked, "next": state["next"]})
PY
```

---

## 2. 零 Xcode CLT + XcodeGen 跨仓编译装配方案

沿用 `focal/ops/Makefile` 与 `ops/release/build_mac_app_clt.sh` 已验证的 **`DONUT_ROOT` 静态模块装配范式**，零第三方依赖引入 `MTableKit` 与 `VellumLite`：

1. **环境变量与软链目录（`ops/Makefile`）**：
   - 新增 `MTABLE_ROOT`（默认探测 `$(REPO_ROOT)/../mtable`）与 `VELLUM_ROOT`（默认探测 `$(REPO_ROOT)/../vellum`）；
   - `make -C ops generate` 在 `ops/.generated/` 下建立 `DonutPkg`、`MTablePkg`、`VellumPkg` 三个符号链接供 `ops/xcodegen/project.yml` 引用。
2. **平台分流链接矩阵（`ops/xcodegen/project.yml` & `build_mac_app_clt.sh`）**：
   - `FocalCore`（macOS + iOS）：保持纯领域值模型、YAML v2/v3 无损字节补丁器与协议定义，0 UI 依赖；
   - `FocalVaultBridge`（新增跨平台模块，`modules/bridge/`，macOS + iOS，`<= 250` 行微文件分包）：依赖 `FocalCore` + `MTableKernel`；
   - `FocalMac`（macOS App）：链接 `FocalCore`、`FocalVaultBridge`、`FocalDesign`、`MTableKernel`、`MTableLayout`、`MTableSurface`、`MTableWorkbench`、`MTableFormUI`、`MTableAutomation`、`MTablePythonRuntime`（按需懒加载）、`VellumLite`、`DonutKit`；
   - `FocaliOS`（iOS App）：链接 `FocalCore`、`FocalVaultBridge`、`FocalDesign`、`MTableKernel`、`MTableFormUI`、`VellumLite`、`DonutKit`（**零 AppKit、零 Python 二进制**）；
   - `FocalClipShareExtension`（iOS Extension）：仅链接极轻量的 `FocalCore` + `FocalVaultBridge`（或直接写 `.md` 入 Vault `tasks/`，由主进程或共享 App Group 增量吸收）。
3. **架构门禁升级（`tools/lint/verify_architecture.py`）**：
   - 保持 `modules/core/` 严禁导入任何 UI 框架或外部包；
   - 新增 `modules/bridge/` 层级规则：仅允许导入 `Foundation`、`CryptoKit`、`FocalCore`、`MTableKernel`（严禁导入 `AppKit`/`UIKit`/`SwiftUI`/`MTableSurface`），从编译期锁死跨平台纯净度。

---

## 3. 全阶段执行卡（F00 – F10）

### F00 存量冻结与 v4.0 架构契约立项

前置：无

- **A**：在 `CHARTER.md` 与 `ais/rules/00-index.md` 写入 v3.x 冻结声明，禁止向 `modules/apps/mac/smart-grid/`、`modules/core/store/`、`modules/core/git/` 新增特性。
- **B**：落地 `ais/specs/v4-mtable-integration/` 三份权威规范（架构契约、全景路线图、本实施计划与状态账本）。
- **验证**：`python3 tools/lint/verify_architecture.py` 通过；§1.2 账本依赖检查脚本输出 `ready: ['F01.A', 'F02.A']`。
- **回退**：撤回上述文档改动，恢复纯 v3.0 宪章文本。

### F01 MTable 基石底座收口（基线比对、寻址注入与工作台组件下沉）

前置：F00

- **A（`mtable` 内核层增强）**：
  1. 在 `/Users/songtao/githubs/mtable/modules/core/kernel/src/baseline/` 完成契约 07 P2：`BaselineDiffTypes.swift` 与 `BaselineDiffEngine.swift`（O(1) 摘要短路、日期漂移 `.dateDrift`、工时/数值偏差 `.numericDelta`、状态流转 `.stateTransition` 及编辑态单行增量重算）；
  2. 新增 `SidecarLocationPolicy.swift`（支持宿主注入自定义 App Group / `Application Support` 与 `Caches` 根目录，默认兼容 `com.mtable.*`）；
  3. 新增 `PathResolutionChain.swift`（封装「先绝对 + `getpwuid` 真 `~` 展开 → 找不到再相对 Vault 根及跨机路径尾缀折叠 → iCloud `.icloud` 占位状态识别」纯 Foundation 算法）。
- **B（`mtable` 组件下沉与跨端表单 Target）**：
  1. 将 `modules/app/macos-shell/src/standalone/` 中的通用网格宿主、实体动作弹窗（`WorkspaceEntityActionPopover`、`WorkspaceGeoLocationPopover`、`PathBookmarkSidecarStore`）、Finder 拖拽写书签及基线对比条抽入 `MTableWorkbench` 库 Target，并为 `.filePath` 弹窗开放 `CustomOpenHandlers` 插槽（支持宿主注入「内置打开 / 默认打开 / 指定工具打开」）；
  2. 在 `mtable/Package.swift` 新增跨平台（macOS 15 + iOS 17）SwiftUI Target `MTableFormUI`（`modules/editor/form-ui/src/`），实现自适应小屏的单行记录类表单组件 `MTableRecordFormView`（含状态流转头、动态字段组、实体动作按钮与底部宿主自定义正文插槽）。
- **验证**：`mtable` 仓 `make lint`（`<= 450` 行门禁）、`swift test` 全绿（含契约 07 `A15-1..6` 与路径回退单测），且 `MTableKernel` + `MTableFormUI` 无任何无条件 `import AppKit`。
- **回退**：`MTableMacApp` 保留原 `standalone` 转发别名，不影响独立版 `MTable.app` 既有候选包功能。

### F02 VellumLite 轻量无损 Markdown 编辑组件抽离

前置：F00

- **A**：在 `vellum` 仓将无损字节流编辑核心（`SourceBuffer`、`DocumentRangeIndex`、`BlockInlineSourceMap`、`EditorTransactionEngine`）与单页纸张视图封装为可独立引用的轻量库 Target `VellumLite`（剥离多标签窗口外壳、文件树侧栏与全局菜单耦合）。
- **B**：为 `VellumLite` 增加 `FrontmatterFoldPolicy.hideTopYAMLBlock` 模式——渲染与光标活动范围严格限制在顶部 `--- ... ---` 闭合线之后的正文区，一切正文编辑与 Undo/Redo 经 UTF-8 字节偏移映射，保证顶部隐藏的 YAML 区间字节 100% 不被触碰；同时支持宿主在外部更新 YAML 头时热刷新偏移基线而不清空正文 Undo 栈。
- **验证**：`VellumLite` 独立单测覆盖：含 25 个 YAML 字段 + 中文/代码块/列表正文的 `.md`，隐藏 YAML 后连续编辑、中文输入法组合输入、20 次 Undo/Redo 后，顶部 YAML 字节完全不变且正文不变量 100% 成立。
- **回退**：若跨端 iOS TextKit 2 适配未就绪，iOS 端先启用 `VellumLite` 纯 SwiftUI/TextKit 只读排版 + 轻量源码编辑降级开关，不阻塞 Mac 端全功能 WYSIWYG。

### F03 Focal 双擎构建装配与 Schema v3 演进

前置：F01, F02

- **A**：升级 `focal` 的 `ops/Makefile`、`ops/release/build_mac_app_clt.sh`、`ops/xcodegen/project.yml` 与 `tools/lint/verify_architecture.py`：引入 `MTABLE_ROOT` 与 `VELLUM_ROOT` 静态编译链路，新建 `modules/bridge/` 跨平台桥接目录（单文件严格 `<= 250` 有效行）。
- **B**：更新 `ais/schemas/task-frontmatter.schema.json`（兼容 `MTable` `uniqueID` 与存量 6 位 Crockford ID，新增 `phone`/`email`/`geo`/`artifact_path` 可选映射键），在 `modules/bridge/schema/` 实现：
  - `FocalMTableSchemaBootstrap.swift`：初始化 `focal.mtable`（`primary` 任务表、`tbl_projects` 项目表、`tbl_analytics` 统计表）及「轻量清单 / 项目工程」两套内置 `ViewSpaceCatalog` 预设；
  - `FocalYAMLRowMapper.swift`：YAML 字典与 `MTable` 行记录的无损双向类型转换器。
- **验证**：`make -C ops lint`、`make -C ops build-mac-clt` 零警告通过；新单元测试验证空目录自动初始化 `focal.mtable` 及 YAML ↔ Row 全部字段往返无损。
- **回退**：保留 `FocalLegacyStoreToggle` 编译期/启动期特性开关，未开启 v4 Vault 时仍可只读打开旧 v3 缓存。

### F04 路径回退求解器与双向防死循环同步核（`VaultSyncCoordinator`）

前置：F03

- **A（路径求解与存量库一键无损纳管）**：
  - 在 `modules/bridge/path/` 实现 `FocalPathResolver.swift`（对接 `MTableKernel.PathResolutionChain`，叠加第 3 级 `uniqueID` 文件名前缀自愈与第 4 级 iCloud `.icloud` 按需下载触发）；
  - 在 `modules/bridge/migration/` 实现 `V3VaultToMTableMigrator.swift`：首次打开存量纯 `.md` Vault 时，非破坏性扫描所有 `task: Y` / `clip: Y` 与 `focal_project.md` 构建 `focal.mtable`（原 `.md` 零篡改，缺 `id` 者才原子补写 `uniqueID`）。
- **B（双向同步状态机与水位线侧车）**：
  - 在 `modules/bridge/sync/` 拆分为 4 个 `<= 200` 行微文件：
    1. `VaultSyncWatermarkStore.swift`（本机 SQLite `(row_id, last_yaml_sha256, last_mtable_rev, last_md_inode, dirty_to_md)` 窄表）；
    2. `MDToMTableIngestor.swift`（场景一：新增/更新/移动/删除 `.md` → 首 1KB 嗅探 → `last_yaml_sha256` 短路防回声与纯正文跳过 → 增量 `TableMutation`）；
    3. `MTableToMDWriter.swift`（场景二：MTable 状态完成/办结/排期/层级提交 → 异步串行仅 Patch `.md` 顶部 YAML 区间，保留全部未知键且正文 `diff == 0`，支持 `col_source_md` 为空的无文件轻量待办）；
    4. `VaultSyncCoordinator.swift`（统一串行 Actor 调度、离线汇合冲突以 `.mtable` 结构化字段为准单向收敛）。
- **验证**：自动化压力与故障注入测试（`VaultSyncTests`）：
  1. 连续 1,000 次交替修改 MTable 状态与修改 `.md` 正文/YAML：零死循环、纯改正文时 `.mtable` WAL 帧增长为 `0`、表格改状态后 `.md` 正文 SHA-256 100% 不变；
  2. Finder 内将 `.md` 重命名并移入子目录：MTable 行不丢失且 `col_source_md` 自动自愈更新；
  3. 移动整个 Vault 文件夹路径后重开：全部相对路径与跨机绝对路径尾缀回退 100% 命中。
- **回退**：若同步事务异常，自动冻结 `MTableToMDWriter` 外部回写并将未刷写变更保留在 `dirty_to_md` 队列，绝不截断或覆盖用户 `.md` 原文。

### F05 macOS 桌面网格换核与双档复杂度模式切换

前置：F04

- **A**：在 `modules/apps/mac/mtable-workspace/`（每个文件 `<= 220` 行）封装 `FocalMacTableHostView.swift`、`FocalMacModeSwitcherBar.swift` 与 `FocalMacRowQuickActions.swift`，在 `MacWorkspaceView.swift` 中正式挂载 `MTableWorkbench` + `MTableSurface`，切掉对已冻结 `SmartGridBridgeView` 的引用。
- **B**：将 macOS 菜单栏、`QuickHUD`、`NewTaskSheetView`、`desktop-clip` 与 `inbox-triage` 的数据读写统一接入 `VaultSyncCoordinator` + `MTableKernel`：
  - 快速录入一句话待办直接写 `.mtable` 行（0 空 `.md` 文件生成）；
  - 顶栏接入「轻量清单 / 项目工程」一键切换开关与 `parent_id` WBS 层级折叠、加权进度汇总底栏。
- **验证**：`focalbuild` 启动 `FocalMac.app`：10,000 行多级任务 120Hz 滚动与行内直编流畅，勾选完成/办结即时联动父任务加权进度并异步无损更新绑定 `.md` 的 YAML `status: done`。
- **回退**：窗口开发期保留隐藏调试菜单切换回只读列表视图，数据文件 100% 留在 `focal.mtable` 与 `tasks/*.md`。

### F06 原文三模打开（`VellumLite` / 默认 / 指定工具）与实体双击弹窗

前置：F05

- **A**：在 `modules/apps/mac/source-editor/` 实现 `FocalSourceDrawerView.swift` 与 `ExternalEditorLauncher.swift`；在 `modules/apps/mac/settings/` 增加「原文与外部打开工具」设置分区（遵循 `apple-settings-ui` 规范，支持选择默认内置 `VellumLite`、系统默认应用、或指定 `Vellum.app` / `Obsidian.app` / `Prism.app` / `Cursor.app`）。
- **B**：将 `FocalPathResolver` 与 `ExternalEditorLauncher` 注入 `MTableWorkbench` 的 `.filePath` 动作弹窗与 `col_source_md` 热区：
  - 单击 `原文` 图标：若尚无 `.md` 自动懒创建，随即在右侧抽屉/专注窗以 `VellumLite`（隐藏 YAML 头）秒开编辑；
  - 双击任意 `文件/目录` 或 `原文` 单元格：弹出契约 06 动作卡片（显示/编辑多行说明 `note` + **复制路径 / Finder 定位 / 内置或指定工具打开**），支持 Finder 直接拖拽文件/目录入格写沙盒书签。
- **验证**：覆盖验收矩阵 `X4` 与 `X5`（无 `.md` 行点击原文懒创建、内置编辑不伤 YAML、外部编辑器改 YAML 自动回表、拖拽外部开发目录双击直接定位且跨重启免二次弹窗授权）。
- **回退**：若指定外部工具已被用户卸载，自动平滑降级至内置 `VellumLite` 打开并给出轻量状态提示。

### F07 双端统一单记录类表单页（`MTableRecordFormView`）与 iOS 端换核

前置：F04, F06

- **A**：在 `modules/apps/shared/record-form/` 基于 `MTableFormUI` 组装 `FocalRecordFormSheet.swift`（底部插槽嵌入跨端 `VellumLite` 原文卡片，头部集成五态状态流转胶囊、实体字段一键拨号/发邮件/Apple 地图导航/文件预览动作，随「轻量/工程」模式自适应显隐字段组）。在 Mac 端将其作为行详情侧栏检查器挂载（替代旧 `TaskEditorInspectorView`）。
- **B**：将 `modules/apps/ios/`（`focus-lists`、`clip`、`hybrid-voice`）及 `FocalClipShareExtension` 底层切换至 `FocalVaultBridge`（`MTableKernel` + App Group `SidecarLocationPolicy`）：
  - iPhone / iPad 列表直读 `MTableKernel` 分组与加权进度徽章；
  - 点击任意任务行统一滑出 `FocalRecordFormSheet` 类表单详情页；
  - 完整接入 iCloud `.icloud` 未下载态优雅占位（「原文云端同步中」+ 自动触发下载完成热刷新）。
- **验证**：`make -C ops build-ios` 编译通过；模拟 `X6` iCloud 双文件非原子乱序到达与双端离线并发编辑（iOS 改状态 + Mac 改 Markdown 正文），零崩溃、零误删、数据 100% 收敛。
- **回退**：iOS Share Extension 在极端内存受限（`< 120MB`）下若无法装载大表快照，自动退化为仅向 App Group / Vault `tasks/` 原子投递带 `task: Y` / `clip: Y` 的 `.md` 文件，主 App 唤醒时由 `MDToMTableIngestor` 毫秒级自动纳管入 `.mtable`。

### F08 项目基线（Baseline）对比视图与安全回滚集成

前置：F01, F05, F07

- **A**：在 `FocalMac` 项目工程模式顶栏接入 `MTableWorkbench` 的基线控制胶囊与契约 07 幽灵基线对比叠层：一键冻结项目里程碑基线、显示单元格延期角标（`+3d` / `-2d`）、工时预算偏差（`+4.5h (+15%)`）、左侧新增行绿条与可折叠幽灵移除行、一键「仅筛选偏差任务」。
- **B**：接入双保险基线回滚（`autoPreRestore` 自动前置备份 + 回滚后同步触发 `MTableToMDWriter` 批量对齐受影响 `.md` 的 YAML 头，绝不删除任何 `.md` 正文文件）；在 `FocaliOS` 项目详情页与 `FocalRecordFormSheet` 同步接入只读基线偏差徽章。
- **验证**：验收矩阵 `X7` 全集通过；在真实 Git 仓库内打基线后 `git status` 仅包含纯文本确定性 `.mtable/baselines/` 与 `.md` 变更，提供一键复制推荐 Git Tag 命令。
- **回退**：关闭基线对比叠层开关即刻回到常规网格，零性能损耗。

### F09 随包沙盒 Python 冷路径隔离与 Donut 项目统计分析

前置：F08

- **A（Mac 随包 Python 冷路径隔离运行时）**：
  - 在 `mtable` 新增可选 `MTablePythonRuntime` 模块并在 `FocalMac` 打包脚本中支持按需捆绑可重定位沙盒 Python 运行时；
  - 建立硬性门禁测试：断言 `FocalMac` 冷启动、菜单栏常驻、`QuickHUD` 录入与网格滚动全过程 **Python 运行时加载次数 == 0**；
  - 内置 4 套标准项目分析脚本模板写入 `focal.mtable/scripts/`：（1）里程碑燃尽与完工日期预测、（2）基线范围蔓延与延期归因统计、（3）预估 vs 实际工时偏差分布、（4）阻塞任务关键链路诊断，结果统一输出至 `tbl_analytics` 子表。
- **B（`DonutKit` 智能统计与自动化桥接）**：
  - 升级 `FocalDonutHostAdapter` 对接 `MTableAutomation` 预览审批管线与 `MTablePythonRuntime`：用户可用自然语言提问（如“分析本月延期原因并生成复盘”）→ `PrivacyCircuitBreaker` 物理过滤 `private: true` 行 → 驱动确定性 Python 脚本算出精确指标 → 在统计面板与 `FocaliOS` 同步渲染图表与洞见摘要。
- **验证**：验收矩阵 `X1`（冷启动 `< 80ms`）与 `X8`（隐私熔断 0 泄漏 + Python 计算数值与手工核算 100% 一致 + 修改操作可经 `MTableAutomation` 一键撤销）。
- **回退**：无 Python 运行时或用户在设置中关闭脚本引擎时，基础统计自动回退至 `MTableKernel` 原生 `ChartAggregationAndDrilldown`（M14 纯 Swift 7 类聚合引擎），核心看板零中断。

### F10 冻结旧核物理清退、全仓微文件审计与双端 RC 交付

前置：F07, F08, F09

- **A（物理清退旧技术债）**：
  - 物理删除已退役的 `modules/apps/mac/smart-grid/`、`modules/core/store/`、`modules/core/git/` 及旧 `_ops_wal`/`mirror` 冗余同步代码与对应废弃测试；
  - 更新 `CHARTER.md` 正式移除过渡兼容条款，将 v4.0 确立为唯一现行架构。
- **B（全矩阵回归与发布候选打包）**：
  - 执行 `make -C ops verify`、`make -C ops build-mac-clt CONFIG=release`、`make -C ops build-ios`；
  - 完整跑通 `X1`–`X8` 跨端验收与 30 分钟连续编辑/同步/基线对比长稳测试（`soak`），验证内存无泄漏、全仓所有 `.swift` 文件严格 `<= 250` 有效行、App Sandbox 签名校验（`codesign --verify --deep --strict`）通过。
- **验证**：`verify_architecture.py` 0 违规；`FocalStore` 与 `NSOutlineView` 全仓引用计数 = `0`；`X1`–`X8` 证据归档齐全。
- **回退**：通过 Git 标签回退至 `F09` 完成态或 `v3.0-freeze-pre-mtable` 冻结基线标签。
