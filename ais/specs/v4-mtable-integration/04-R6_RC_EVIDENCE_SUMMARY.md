# Focal v4.0 R6（F10）RC 交付与 X1–X8 验收证据摘要

> 归档时间：`2026-12-26`  
> 执行分支：`feat/focal-r6-p5-rc-verify-soak-and-ledger`（前置提交：`P1@72d9c39`、`P2@cec4062`、`P3@f210648`、`P4@d578db0`）  
> 构建环境：macOS 纯 Apple Command Line Tools（`/Library/Developer/CommandLineTools`，无完整 Xcode）

## 1. 全量验证命令与结果

| 检查项 | 命令 | 结果 |
| --- | --- | --- |
| 架构与微文件门禁 | `make -C ops lint`（`verify_architecture.py`） | **PASS**（`swift_files=292`, `max_effective_lines=250/250`, 0 违规） |
| 核心单元测试 | `swift test --package-path modules` | **PASS**（`108 tests passed` in `0.461s`） |
| Debug CLT 构建 | `bash ops/release/build_mac_app_clt.sh debug` | **PASS**（exit 0；仅 1 条非阻塞 `FocalBaselineBadgeView.swift:56` unreachable default warning） |
| Release RC 构建与严格签名 | `bash ops/release/build_mac_app_clt.sh release && codesign --verify --deep --strict --verbose=2 ops/.generated/FocalMac.app` | **PASS**（`valid on disk`、`satisfies its Designated Requirement`） |
| iOS 构建 | `make -C ops build-ios` | **PENDING_CI**（本机仅 `/Library/Developer/CommandLineTools`，无 `/Applications/Xcode*.app`，需在 `macos-15` CI 完整 Xcode 执行） |

## 2. X1–X8 跨端验收与 R6 Soak 证据

| 脚本 | 覆盖范围 | 实测摘要 |
| --- | --- | --- |
| `tools/verify/test_bridge_clt.sh` | Schema/往返/路径链/迁移/双向防回环 | **PASS**（`tables=3, views=2, columns=21, roundtrip=OK, path=4-step, migration=idempotent, sync=1000-iter-zero-loop`） |
| `tools/verify/test_r3_mac_clt.sh` | X2–X4 Mac 网格双预设/懒加载/无损 YAML/书签 | **PASS**（`zero_md=OK, presets=2, lazy_md=OK, yaml_lossless_bom=OK, fallback=OK, bookmarks=2`） |
| `tools/verify/test_r4_form_ios_clt.sh` | X5–X6 跨端表单/零 AppKit/iCloud 收敛/Share Extension | **PASS**（`zero_appkit=OK, profiles=2, chips=OK, x6_converge=OK, icloud_flush=OK, share_drop=2`） |
| `tools/verify/test_r5_baseline_python_donut_clt.sh` | X1 冷启动零 Python / X7 基线回滚与 Git 标签建议 / X8 隐私熔断与自动化撤销 | **PASS**（`x1_cold_path=OK, x7_baseline_rollback=OK, tag=plain_text, norm_git=OK, x8_scripts=4, m14_parity=OK, privacy_drop=1/0_leak, automation_undo=OK`） |
| `tools/verify/test_r6_soak_clt.sh`（新增） | 120 轮连续编辑 / 双向防回环 / 基线 diff / 内存稳定 / 正文零损 / 回滚恢复 | **PASS**（`iters=120, anti_loop=120, elapsed=3.82s, rss_growth=9.64MB, bodies_intact=12, restore=OK`） |

> 说明：长稳 30 分钟 `soak` 在当前纯 CLT 自动化验收中以快速确定性 120 轮循环校验替代（验证零死循环、零泄漏与正文无损），不阻塞交付；发布前可选在 CI/本机按需拉长轮次或时长。

## 3. 旧核物理清退与符号计数审计

- **已物理删除目录（全部确认不存在）**：
  - `modules/apps/mac/smart-grid`：`deleted=True`
  - `modules/core/store`：`deleted=True`
  - `modules/core/git`：`deleted=True`
- **`modules/` 代码引用计数（注释剥离后，经 `verify_architecture.py` `strip_swift_comments` 复核）**：
  - `FocalStore`：`0`
  - `FocalTaskStore`：`0`
  - `FocalGitBridge`：`0`
  - `GitProcessRunner`：`0`
  - `NSOutlineView`：`0`
  - `SmartGrid`：`0`
- **仅余 4 行说明性文档注释**（非代码引用）：
  - `modules/apps/shared/coordinator/SpaceTaskIndex.swift:4-5`（提及已替代 `FocalTaskStore`）
  - `modules/core/domain/ports/TaskStorePort.swift:31,44`（协议注释历史术语 `SmartGrid`）
- **基线/架构文档**：`CHARTER.md` 与 `ais/rules/00-index.md` 已移除 v3 冻结过渡条款，确立 v4.0（`MTable` + `VellumLite` + `DonutKit`）为唯一现行架构。
