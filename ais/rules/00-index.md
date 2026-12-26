# AI Agent 启动路由索引

本文件为所有开发期 AI Agent 的第一路由入口，所有规则均派生自根目录唯一真源 [CHARTER.md](../../CHARTER.md)。

## 当前状态：v4.0（MTable + VellumLite + DonutKit）唯一现行架构

- **永久清退与门禁红线（严禁回退）**：原 v3 模块 `modules/apps/mac/smart-grid/`、`modules/core/store/`、`modules/core/git/` 已物理清退并由 `tools/lint/verify_architecture.py` 永久拦截（严禁重建上述目录，严禁在 `modules/` 代码中重新引入 `FocalStore` / `FocalTaskStore` / `FocalGitBridge` / `GitProcessRunner` / `SmartGrid` / `NSOutlineView`，严禁无子进程隔离的外部 `git` 调用，生产 `.swift` 严格 `<= 250` 有效行）。
- **v4.0 权威设计与执行入口（必读）**：
  1. [ais/specs/v4-mtable-integration/01-ARCHITECTURE_AND_CONTRACTS.md](../specs/v4-mtable-integration/01-ARCHITECTURE_AND_CONTRACTS.md)：一库一 `.mtable`、YAML ↔ MTable 字段映射、`原文` 懒创建与「绝对→相对」四级路径解析、防死循环双向同步状态机、`VellumLite` 三模打开、Mac/iOS 统一类表单页、基线与冷路径 Python 隔离契约。
  2. [ais/specs/v4-mtable-integration/02-PANORAMIC_ROADMAP.md](../specs/v4-mtable-integration/02-PANORAMIC_ROADMAP.md)：`focal × mtable × vellum × donut` 跨仓 `R0`–`R6` 里程碑路线图、避坑防线 `G1`–`G6` 与 `X1`–`X8` 验收矩阵。
  3. [ais/specs/v4-mtable-integration/03-IMPLEMENTATION_PLAN.md](../specs/v4-mtable-integration/03-IMPLEMENTATION_PLAN.md)：`F00`–`F10` 全阶段可执行卡片、JSON 续跑状态账本与依赖检查脚本。

## 启动必读顺序

1. 先读根目录 [CHARTER.md](../../CHARTER.md)（重点阅读 **§0 v4.0 现行唯一架构裁决** 及 **§2 250 有效行微文件与无子进程 Git 红线**）与上述 `v4-mtable-integration/` 三份文档。
2. 推进阶段任务前，先在仓库根目录运行 `03-IMPLEMENTATION_PLAN.md` §1.2 的只读依赖检查脚本，确认当前 `ready` / `resume` 阶段。
3. 每次变更完成后必须通过 `make -C ops lint`（`tools/lint/verify_architecture.py`）与对应测试门禁。

## 契约与 Schema 真源

- `ais/specs/v4-mtable-integration/01-ARCHITECTURE_AND_CONTRACTS.md`：v4.0 `focal.mtable` + `.md` 双底座主契约
- `ais/schemas/task-frontmatter.schema.json`：`task: Y` YAML Frontmatter 契约（兼容 `MTable` `uniqueID` 与实体映射键）
- `ais/schemas/project-frontmatter.schema.json`：`focal_project.md` 项目元数据契约
- `ais/schemas/view-spec.schema.json`：v3 历史遗留契约（已退役，现行采用 `MTable` `ViewSpaceCatalog`）

## 历史前期方案归档（仅供参考，冲突以 CHARTER.md §0 与 v4 规范为准）

- `ais/specs/legacy-design/00-initial-design-dialogue.md`：前期方案设计全量对话记录
- `ais/specs/legacy-design/01-goals-architecture-roadmap.md`：整体目标、架构补全与全阶段实施计划
- `ais/specs/legacy-design/02-directory-contract-m1-handoff.md`：项目目录结构、工程契约与 M1 交接单
- `ais/specs/legacy-design/03-v2-architecture-master-draft.md`：V2 架构与工程规范初稿
- `ais/specs/legacy-design/04-batch0-bootstrap-draft.md`：Batch 0 初始化配置草稿
- `ais/specs/legacy-design/05-batch1-3-stubs-draft.md`：Batch 1–3 核心与 UI 占位草稿
