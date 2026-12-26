# CHARTER.md — Focal Engineering & Product Constitution (Single Source of Truth)

> 权威声明：本文件是 Focal 仓库的唯一最高纲领。`ais/`、`modules/`、`tools/`、`ops/` 下的任何代码、规则、脚本与专题文档必须严格服从本宪章；发生任何不一致时，一律以本文件为准。

## §0. v4.0 现行唯一架构裁决（MTable + VellumLite + DonutKit）

1. **旧核已物理清退（永久禁回退）**：原 v3 自研桌面表格（`modules/apps/mac/smart-grid/`）、自研 SQLite 任务存储层（`modules/core/store/`）与外部 Git 子进程封装（`modules/core/git/`）已物理删除。由 `tools/lint/verify_architecture.py` 永久拦截上述目录重建及 `FocalStore` / `FocalTaskStore` / `FocalGitBridge` / `GitProcessRunner` / `SmartGrid` / `NSOutlineView` 符号回流。
2. **v4.0 现行唯一架构（MTable + VellumLite + DonutKit）**：
   - **定位**：macOS 15+ 与 iOS 18+ 原生层级待办（无限 `parent_id` 树、渐进式「轻量清单 / 项目工程」双档视图）与个人/微团队项目管理工作台（里程碑基线对比、加权汇总、Python + AI 确定性统计分析）。
   - **存储与双向同步**：**一库对应一个 `.mtable` 包 + Markdown 原文集**。`.md` YAML 头与 `MTable` 字段双向映射（采用 `mtable` 契约 06 `设备号+时间戳+单调序号` 唯一 ID、手机号、邮箱、地理位置、文件/目录路径及沙盒书签侧车）；`.md` 正文由独立的 `原文`（`.filePath`）列指向，按「先绝对、找不到再相对、ID 前缀自愈、iCloud 在途占位」四级策略解析，通过 `VaultSyncCoordinator` YAML 哈希水位线杜绝乒乓死循环。
   - **三模打开与同核异构交互**：`原文` 默认使用内置轻量 Markdown 引擎（基于 `Vellum` 抽离的 `VellumLite`，自动隐藏顶部 YAML 头）秒开，并支持系统默认应用或指定外部工具打开；底层双端共享 `MTableKernel`，macOS 挂载 `MTableWorkbench` + `MTableSurface` 支持高密度直接操作行与双击实体弹窗（说明 + 复制 + 定位 + 打开），macOS 与 iOS 共享跨端统一的**单记录类表单详情页（`MTableRecordFormView`）**适配 iPhone 小屏。
   - **基线、随包 Python 与 AI**：完整集成 `mtable` 契约 07 无感基线与偏差比对；macOS 随包内嵌沙盒 Python 运行时（严格冷路径懒加载隔离，启动开销 `0ms`）与 `DonutKit` 协同执行项目统计分析，结果落盘同步至 iOS 端呈现。
3. **v4.0 权威设计、全景路线图与实施账本**：
   - 架构与核心工程契约：[ais/specs/v4-mtable-integration/01-ARCHITECTURE_AND_CONTRACTS.md](./ais/specs/v4-mtable-integration/01-ARCHITECTURE_AND_CONTRACTS.md)
   - 跨仓全景演进路线图：[ais/specs/v4-mtable-integration/02-PANORAMIC_ROADMAP.md](./ais/specs/v4-mtable-integration/02-PANORAMIC_ROADMAP.md)
   - 全阶段实施计划与状态账本（`F00`–`F10`）：[ais/specs/v4-mtable-integration/03-IMPLEMENTATION_PLAN.md](./ais/specs/v4-mtable-integration/03-IMPLEMENTATION_PLAN.md)

## §1. 核心使命与第一性原理

1. 文件主权与派生索引：用户本地待办目录中的纯文本 `.md` 原文保持事实源主权；`.mtable` 包（`MTableKernel`）与内存派生索引（`SpaceTaskIndex`）提供结构化视图与高速聚合，严禁重建独立自研 SQLite 任务库。
2. 终端非对称协同：macOS 专注 `MTableWorkbench` 高密度多维表格编排、AI 批量分拣与随包 Python 确定性统计；iPhone/iPad 专注拇指热区零点击剪贴板入箱、端云混合流式语音与 `MTableRecordFormView` 单记录表单轻勾选。
3. 物理隔离同步与无子进程 Git：`.git` 与 `.sqlite` 严禁进入 iCloud 或共享同步总线；`.mtable` ↔ `.md` 由 `VaultSyncCoordinator` YAML 哈希水位线双向同步，现有 `FileBusSyncTransport`（`SpaceSession`/`SpaceSession+PathC` 在用）严格隔离隐私标记与禁传文件；严禁在应用或内核代码中调用外部 `git` 子进程。

## §2. 仓库层级化治理与微文件红线（CI 强制拦截）

1. 根目录封顶法则：根目录除 `.git*`、`CHARTER.md`、`README.md` 外，仅允许 `ais/`、`modules/`、`tools/`、`ops/` 四个一级目录，严禁平铺任何源码、配置或脚本，严禁留存空壳目录。
2. 反大文件铁律：任何生产 `.swift` 文件严格 <= 250 有效代码行（剔除空行与纯注释行，推荐 80~180 行），遵循单一职责垂直分包。
3. 零外部依赖内核：`modules/core/` 保持 0 第三方 SPM 依赖，严禁导入 `SwiftUI` / `AppKit` / `UIKit` / `CoreHaptics`，100% 启用 Swift 6 严格并发检查（`StrictConcurrency = complete`）。
4. 单向分层依赖：`ais/` -> `modules/core/domain` -> `modules/core/{codec,ai}` -> `modules/core/sync` -> `modules/bridge` -> `modules/design` -> `modules/apps/{shared,mac,ios,extensions}`；`tools/` 与 `ops/` 仅做消费与门禁。
5. 旧核清退与无子进程 Git 红线：永久禁止重建 `modules/apps/mac/smart-grid`、`modules/core/store`、`modules/core/git` 目录，永久禁止 `modules/` 下任何代码重新引入 `FocalStore`、`FocalTaskStore`、`FocalGitBridge`、`GitProcessRunner`、`SmartGrid`、`NSOutlineView` 符号或外部 `git` 子进程调用。

## §3. 裸金属性能硬预算（SLOs）

- 冷启动首帧可交互 < 80ms（`.mtable` 快照首帧 + 后台增量目录校验）；iPhone 唤醒剪贴板变更探测 < 0.05ms；随包 Python 严格冷路径懒加载（启动开销 `0ms`）。
- 单任务 `.md` 文件 Frontmatter 无损局部解析/补丁 < 0.5ms 且正文区域 byte-for-byte diff = 0。
- 10,000 条任务 `MTableKernel` / 内存 `SpaceTaskIndex` 多维分组、树保序与叶子节点防重算 Rollup 聚合 < 2.0ms。
- UI 帧率锁死 120Hz（主线程单帧业务开销 < 2.5ms，禁止主线程任何磁盘、数据库或网络 I/O）。

## §4. Focal Unified Vault（多库多目录 + 显式元数据）存储契约

- 统一多库与多目录（Multi-Vault & Multi-Mount）：主任务库与剪藏库合一为 Vault；支持创建多个 Vault，冷启动默认进入上次打开的 Vault；每个 Vault 可挂载 `1..N` 个本地或 iCloud 目录（默认提供 1 个主写入目录），排除规则支持同步落盘主目录 `.focal/vault.json`，一库对应一个 `.mtable` 包与本机内存派生索引 `SpaceTaskIndex`，归档严格在所属挂载目录内就近落盘（`archive/YYYY-MM/`）。
- 目录过滤与剪枝：支持全局默认与单 Vault 三级过滤策略（`inherit` / `extend` / `override`），覆盖隐藏项开关、具体忽略目录/文件及目录/文件正则表达式（确定性 FNV-1a 64-bit 签名触发增量重扫）。
- 项目识别与层级（`focal_project.md`）：挂载根下任意含 `focal_project.md` 的目录识别为 Focal 项目；由其 YAML 头 `id`（唯一项目 ID）与 `parent_id` 组织项目/子项目树（`parent_id` 非空时优先跨目录按 ID 组树；为空时自动继承最近物理祖先项目目录；`parent_id: root` 强制置顶），其余同源字段见 `ais/schemas/project-frontmatter.schema.json`（含 `code`、`status`、`owner`/`members`/`sponsor`、`start`/`due`/`budget_est`/`weight`、`progress`/`progress_mode`、`sections`/`custom_columns`/`task_code_prefix`）。记录按 `project_id`（留空则按最近祖先 `focal_project.md`）归属项目，无则入库级收集箱。
- 记录准入与剪藏分流（`task: Y` / `clip: Y`）：扫描器通过首 `1KB` 零拷贝嗅探 + 增量 `mtime` 缓存，仅准入 YAML 头含 `task: Y`（行动任务）或 `clip: Y`（剪藏资料，不污染待办计数，支持一键无损补 `task: Y` 转待办）的 `.md` 文件，同目录普通外部笔记零干扰；准入与锚点字段（`task`/`clip`、`schema_v`、`id`、`project_id`/`parent_id`、`code`、`title`）强制置顶位于首 `1KB` 内；创建/记录时自动生成 6 位小写 Crockford Base32 `id`（外部手写缺 `id` 时无损自愈补写）。
- 层级任务树与字段（YAML v2，契约见 `ais/schemas/task-frontmatter.schema.json`）：统一小写 `snake_case` 键，**`project_id`（逻辑归属项目 ID）与 `parent_id`（父任务 ID，兼容读取旧 `parent`，统一写出 `parent_id`）正交解耦** + `order` 表达任意深度任务树；九大语义域分级暴露（L0 骨架 / L1 标准 / L2 扩展）：A(`task`/`clip`/`schema_v`/`id`/`code`/`title`) | B(`project_id`/`parent_id`/`milestone`/`section`/`order`) | C(`type`/`subtype`/`tags`) | D(`status` 五态 `todo`/`doing`/`blocked`/`done`/`canceled` | `priority` `p0`~`p3` | `progress` `0..100` / `progress_mode` `auto`|`manual` / `weight` `>0`) | E(`start`/`due`/`sched`/`actual_start`/`done`/`remind`/`rec`) | F(`est`/`act`/`rem` 整数分钟) | G(`owner`/`members`/`reporter`/`reviewer`/`watchers`) | H(`summary` ≤140 / `remark` ≤120 / `depends_on` / `blocked_reason` / `risk`) | I(`private`/`source`/`external_ref`/`archived_from`/`created`/`updated`/`custom`)；加权进度 Rollup 仅聚合非 `canceled` 叶子节点（`round(sum(w_i * p_i) / sum(w_i))`，`est`/`act` 仅叶子求和防双算）；正文与未知扩展 YAML 键（如剪藏 `url`/`site`/`sourceApp`）无损保留。
- 双向同步防风暴：`.mtable` 与 `.md` 由 `VaultSyncCoordinator` 基于 YAML 哈希水位线双向同步杜绝乒乓死循环；`modules/core/sync/`（含 `DebouncedFSWatcher`、`RecursiveDirectorySnapshot`、`FileBusSyncTransport`、`PathCReconciler` 等）继续支撑 `SpaceSession`/`SpaceRegistry`/`QuickHUD` 活跃链路。

## §5. 极致视觉与流体交互准则

- 表面：Craft 三层微对比度明度阶梯（Tier 0/1/2）+ 连续曲率圆角（`.continuous`）+ 暗色顶部 0.5pt 光学微描边。
- 排版：数字列全局 `.monospacedDigit()` 等宽防抖；行内属性坍缩为无描边几何居中微胶囊。
- 物理动效：仅允许使用 `FocalSprings.{snappy, fluid, gentle}` 可打断弹簧与 `CoreHaptics` 分级触觉包络，禁用线性过渡。

## §6. 现行治理与门禁基线

- 最低运行系统版本锁定为 `macOS 15.0+` 与 `iOS 18.0+`，工具链锁定为 Swift 6.0 严格并发模式。
- 自动化架构门禁统一收敛至 `tools/lint/verify_architecture.py`（强制校验 250 有效行红线、分层导入、零第三方 SPM 依赖及旧核清退零回退），并由 `ops/ci/run_quality_gate.sh` 与 `ops/Makefile` 调度。
- `modules/core/sync/` 采用 `{bus,reconcile,watcher}` 布局，承担 `SpaceSession`/`SpaceRegistry`/`QuickHUD` 文件监听与同步协调支撑。
- 历史前期设计文档统一归档于 `ais/specs/legacy-design/`，仅作溯源参考，任何冲突均以本文件为准。
