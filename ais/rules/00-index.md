# AI Agent 启动路由索引

本文件为所有开发期 AI Agent 的第一路由入口，所有规则均派生自根目录唯一真源 [CHARTER.md](../../CHARTER.md)。

## 启动必读顺序

1. 先读根目录 [CHARTER.md](../../CHARTER.md)，锁定四域封顶、单向依赖、250 有效行上限、零第三方 SPM 依赖与 Swift 6 严格并发约束。
2. 编写或重构代码前确认目标模块处于正确依赖层级：`core/domain` -> `core/{codec,ai}` -> `core/{store,git}` -> `core/sync` -> `design` -> `apps/{shared,mac,ios}`。
3. 每次变更完成后必须通过 `make -C ops verify`（覆盖 `tools/lint/verify_architecture.py`、`swift test --package-path modules` 与 `xcodegen generate`）。

## 历史前期方案归档（仅供参考，冲突以 CHARTER.md 为准）

- `ais/specs/legacy-design/00-initial-design-dialogue.md`：前期方案设计全量对话记录
- `ais/specs/legacy-design/01-goals-architecture-roadmap.md`：整体目标、架构补全与全阶段实施计划
- `ais/specs/legacy-design/02-directory-contract-m1-handoff.md`：项目目录结构、工程契约与 M1 交接单
- `ais/specs/legacy-design/03-v2-architecture-master-draft.md`：V2 架构与工程规范初稿
- `ais/specs/legacy-design/04-batch0-bootstrap-draft.md`：Batch 0 初始化配置草稿
- `ais/specs/legacy-design/05-batch1-3-stubs-draft.md`：Batch 1–3 核心与 UI 占位草稿
