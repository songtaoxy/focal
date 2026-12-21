# **Focal 层级化项目目录治理、微文件规范与权威契约（v2.0 工程结构规范）**

* **项目代号**：Focal  
* **关联顶层纲领**：[01\_Focal\_整体目标、架构补全与全阶段实施计划](https://docs.google.com/document/d/1BYMU0h0J9WBGJ2eSlVnb7HyA85NJB3xkp0y5OGtVmTI/edit)  
* **原始对话归档**：[00\_Focal\_前期方案设计全量对话记录](https://docs.google.com/document/d/1sWBAhnVCCbwrq8OJbWP1Fsbp1a-7hEyh4jzwXpKDZ3w/edit)  
* **结构治理铁律**：**根目录严禁平铺 \| 强制四域层级化收纳 \| 源码单文件硬上限 \<= 250 行 \| 全仓唯一权威总纲 CHARTER.md**

# **一、 源码仓库层级化治理总拓扑（`songtaoxy/focal`）**

彻底废除传统 iOS/macOS 项目在根目录散落 `Packages/`、`Apps/`、`Scripts/`、`Config/`、`Templates/`、`Fixtures/`、`project.yml` 的扁平堆砌模式。  
根目录下除 Git 元文件（`.git/`、`.github/`、`.gitignore`）、门面说明 `README.md` 与**全仓唯一权威纲领文件 `CHARTER.md`** 外，**严格且仅允许存在 4 个一级治理域目录：`ais/`、`modules/`、`tools/`、`ops/`**。

```
focal/
├── .git/                                          # Git 版本库
├── .github/
│   └── workflows/
│       └── ci-and-release.yml                     # 薄入口：仅调用 ops/ci/ 下的标准化流水线脚本
├── .gitignore                                     # 严禁提交 *.xcodeproj, *.xcworkspace, ops/config/local.xcconfig, .build/
├── CHARTER.md                                     # 【唯一权威纲领性总文件】架构宪章、DSL协议、分层边界、性能预算与代码红线唯一真源
├── README.md                                      # 极简外部导览（快速构建命令与 CHARTER.md 索引，不重复维护规范正文）
│
├── ais/                                           # 【域 1：AI 治理域】面向开发期 AI Agent 与运行期内置 AI 的全部资产
│   ├── rules/                                     # 开发期 AI 协作硬规则（全部从 CHARTER.md 派生锚定，禁自造冲突规则）
│   │   ├── 00-index.md                            # Agent 启动必读路由表（引导先读 CHARTER.md）
│   │   ├── 10-swift6-concurrency.md               # Actor 隔离、Sendable 与 @MainActor 零 I/O 铁律
│   │   ├── 20-micro-file-policy.md                # 单文件 <=250 行拆分模式与命名约定
│   │   └── 30-ui-craft-fluidity.md                # 120Hz 渲染、物理弹簧与微排版视觉细则
│   ├── prompts/                                   # 运行期内置 DeepSeek 提示词工程资产（前静后动 Context Caching 模板）
│   │   ├── capture-fast-json.md                   # deepseek-flash Non-thinking 瞬时拆解静态前缀模板
│   │   ├── voice-asr-refine.md                    # 语音转写专有名词纠偏模板
│   │   └── inbox-batch-triage.md                  # Thinking/Pro 模式批量归类与工时评估模板
│   ├── schemas/                                   # 严格 JSON Schema 契约（供单测与响应校验共用）
│   │   ├── task-extraction.schema.json
│   │   └── view-spec.schema.json
│   └── contracts/                                 # 投放至用户待办 Git 仓库的外部 AI 协议模板
│       └── repo-agents-template.md                # 初始化为用户待办仓根目录的 AGENTS.md
│
├── modules/                                       # 【域 2：核心业务与产品模块域】所有源码、设计系统、应用端、文档与测试集均分层收敛于此
│   ├── Package.swift                              # Swift 6 统一 Workspace Package（供 CLI `swift test` 秒级跑全套内核测试）
│   │
│   ├── core/                                      # [2.1 裸金属内核层] 0 外部依赖，严禁引入 SwiftUI / AppKit / UIKit
│   │   ├── domain/                                # 纯值类型领域模型与端口协议（Sendable）
│   │   │   ├── entities/                          # TaskNode.swift, ProjectHeader.swift, SpaceDescriptor.swift ...
│   │   │   ├── values/                            # AnchorID.swift (6位Base32), HLCTimestamp.swift, TaskStatus.swift, Priority.swift ...
│   │   │   └── ports/                             # TaskStorePort.swift, SyncTransportPort.swift, AIProviderPort.swift, GitPort.swift
│   │   ├── codec/                                 # 零分配 UTF-8 字节级解析与无损写回子模块
│   │   │   ├── scanner/                           # UTF8LineScanner.swift, FrontmatterScanner.swift, TokenSliceParser.swift
│   │   │   ├── anchor/                            # CrockfordBase32Generator.swift, AnchorRelocator.swift
│   │   │   └── patcher/                           # LineCSTPatcher.swift, BottomUpBatchApplier.swift, RecurrenceCloner.swift
│   │   ├── store/                                 # 原生 C sqlite3 高性能派生索引子模块（WAL + 256MB mmap + FTS5）
│   │   │   ├── engine/                            # SQLiteConnection.swift, PreparedStmtCache.swift, StoreWriteActor.swift
│   │   │   ├── schema/                            # SchemaMigrations.swift, FTS5TokenizerBridge.swift
│   │   │   └── queries/                           # IncrementalIndexer.swift, SmartGridAggregator.swift, LeafRollupQuery.swift
│   │   ├── sync/                                  # 跨端无冲突总线状态机子模块
│   │   │   ├── bus/                               # AtomicFileWriter.swift, SpoolCodec.swift, OpsWalCodec.swift
│   │   │   ├── reconcile/                         # FieldLevelCRDTMerger.swift, ManifestWatermark.swift, QuarantineManager.swift
│   │   │   └── watcher/                           # DebouncedFSWatcher.swift, BookmarkAccessScope.swift
│   │   ├── git/                                   # 本地 Git 进程桥与语义级对比子模块
│   │   │   ├── cli/                               # GitProcessRunner.swift, SnapshotRefManager.swift (refs/focal-snapshots/*)
│   │   │   └── semantic-diff/                     # ASTSemanticDiffer.swift, TaskChangeSummary.swift, SingleTaskReverter.swift
│   │   └── ai/                                    # DeepSeek 双模路由与隐私物理熔断子模块
│   │       ├── guard/                             # PrivacyCircuitBreaker.swift (#private/@local 零字节断路器)
│   │       ├── deepseek/                          # DeepSeekClient.swift, PrefixCacheBuilder.swift, DeepSeekASRClient.swift
│   │       └── keychain/                          # CloudKeychainVault.swift
│   │
│   ├── design/                                    # [2.2 极致美学与交互原语层] 跨端共享视觉系统（平台差异以独立子文件 #if os 隔离）
│   │   ├── tokens/                                # SurfacePalette.swift, MorandiAccents.swift, FocalSprings.swift, TypographyMetrics.swift
│   │   ├── primitives/                            # ElevatedCard.swift, OpticalHairline.swift, ShimmerAuraBorder.swift
│   │   ├── controls/                              # FiveStateCheckbox.swift, MetricTrimmedPill.swift, RollupProgressRing.swift
│   │   └── haptics/                               # HapticEnvelopeEngine.swift (CoreHaptics 精细触觉包络)
│   │
│   ├── apps/                                      # [2.3 平台宿主与特性呈现层] 薄壳组装，按功能垂直分包，严禁跨特性耦合
│   │   ├── shared/                                # 双端共用状态协调器与轻量面板
│   │   │   ├── coordinator/                       # AppCoordinator.swift, SpaceSession.swift, ByteUndoController.swift
│   │   │   ├── notifications/                     # LocalAlertScheduler.swift, NotificationActionHandler.swift
│   │   │   └── intents/                           # CaptureVoiceIntent.swift, QuickPasteIntent.swift
│   │   ├── mac/                                   # macOS 重编排中枢（SwiftUI + AppKit 精密混编）
│   │   │   ├── app/                               # FocalMacApp.swift, CommandShortcuts.swift, URLSchemeRouter.swift
│   │   │   ├── workspace/                         # ThreeColumnShell.swift, SidebarNavigator.swift, CommandPalettePanel.swift
│   │   │   ├── smart-grid/                        # AppKit NSOutlineView 高性能网格（严格拆分为 Coordinator / DataSource / CellViews / FooterBar）
│   │   │   ├── board-report/                      # KanbanBoardView.swift, WeeklyAnalyticsView.swift, ArchiveTriggerSheet.swift
│   │   │   ├── quick-hud/                         # PrewarmedNSPanel.swift, HUDInputController.swift
│   │   │   ├── inbox-triage/                      # BatchTriageController.swift, SplitMarkdownDiffView.swift
│   │   │   ├── git-drawer/                        # SemanticCommitDrawer.swift, DiffLineRenderer.swift
│   │   │   └── menubar/                           # ActiveDoingMenuBar.swift (进行中 [-] 专注计时器)
│   │   ├── ios/                                   # iPhone & iPad 极速探针与轻交互端
│   │   │   ├── app/                               # FocaliOSApp.swift, PasteboardWakeDetector.swift
│   │   │   ├── thumb-capture/                     # ThumbClipboardCard.swift, CardGesturePhysics.swift, RecallPillButton.swift
│   │   │   ├── hybrid-voice/                      # RingBufferRecorder.swift, SpeechAnalyzerAdapter.swift, LegacySpeechFallback.swift
│   │   │   ├── focus-lists/                       # TodayListView.swift, InboxStreamView.swift, SwipeActionRow.swift
│   │   │   └── ipad-stage/                        # iPadSplitWorkspace.swift, iPadBoardInspector.swift
│   │   └── extensions/                            # 系统扩展（ShareExtension / Widgets / LiveActivities 灵动岛）
│   │       ├── share/
│   │       └── widgets/
│   │
│   ├── tests/                                     # [2.4 分层自动化测试集] 与 core/ 子模块一一镜像对齐
│   │   ├── codec-tests/
│   │   ├── store-tests/
│   │   ├── sync-tests/
│   │   ├── ai-tests/
│   │   └── benchmarks/                            # 10,000 任务 <3ms 解析与 <1.5ms 聚合基准回归断言
│   │
│   ├── fixtures/                                  # [2.5 合成黄金样本库] 100% 脱敏公开测试数据与默认视图模板
│   │   ├── golden-repo/                           # 标准待办样本仓（含多级缩进、全部 DSL Token、CRLF 边界样本）
│   │   └── view-presets/                          # 默认多维视图 JSON 预设
│   │
│   └── docs/                                      # [2.6 模块级专题深潜文档] 编号分层治理（只做专题展开，服从 CHARTER.md）
│       ├── 10-protocol/                           # Markdown DSL 状态机词法图与 HLC 字段合并证明
│       ├── 20-storage/                            # SQLite mmap 页调优与 Rollup SQL 执行计划说明
│       └── 30-interaction/                        # 拇指热区几何人机参数与 NSOutlineView 120Hz 调优手册
│
├── tools/                                         # 【域 3：研发与生态工具域】代码质量门禁、基准压测与外部自动化桥接工具
│   ├── lint/
│   │   ├── verify_architecture.py                 # 【核心门禁脚本】检查：根目录零违规平铺、全仓 .swift <=250 行、严禁反向 import
│   │   └── verify_charter_sync.py                 # 校验 ais/schemas 与 Templates 契约是否与 CHARTER.md 版本一致
│   ├── bench/
│   │   └── generate_10k_repo.py                   # 一键生成 10,000 条真实分布的压测待办仓库验证裸金属性能指标
│   └── bridge/
│       ├── hammerspoon_focal.lua                  # 一键嵌入 ~/.hammerspoon/init.lua 的全局热键与静默粘贴桥接模块
│       └── export_daily_report.py                 # 读取当日 done 任务与 act 工时输出结构化数据（无缝喂给 Playwright 日报脚本）
│
└── ops/                                           # 【域 4：构建、配置与运维交付域】工程生成、签名隔离、CI 流水线与打包发布
    ├── Makefile                                   # 运维总控入口（通过 `make -C ops verify / app / dmg / bench` 统一调度）
    ├── xcodegen/
    │   └── project.yml                            # XcodeGen 工程声明（相对路径指向 ../../modules/，生成产物放入 ops/.generated/ 并忽略）
    ├── config/
    │   ├── base.xcconfig                          # Swift 6 Strict Concurrency = complete, -Osize/-O 优化参数, 占位 Bundle ID
    │   ├── local.xcconfig.example                 # 私人 Team ID 覆盖模板（真实 local.xcconfig 列入 .gitignore）
    │   └── entitlements/                          # macOS Public / macOS Release / iOS Release 权限声明文件分层存放
    ├── ci/
    │   ├── run_quality_gate.sh                    # Step 1: 跑 tools/lint 架构/行数门禁 -> Step 2: swift test & 性能基准 -> Step 3: 双端编译
    │   └── package_macos_dmg.sh                   # 构建 Release 版 FocalMac.app 并封装紧凑 .dmg
    └── release/
        └── notarize_and_publish.sh                # M5 阶段转私有仓库后的 Apple 公证与 TestFlight 上传流水线
```

# **二、 「禁止大文件」与单向分层架构硬约束（由 `verify_architecture.py` 强制执行）**

为确保代码永远清爽易读、AI Agent 每次上下文加载极小、并发修改零冲突，制定以下**自动化门禁红线**（不靠口头约定，直接进 CI 阻断）：

## **2.1 源码微文件尺寸红线**

* **硬性阻断上限（Hard Limit）**：任何单个 `.swift` 生产源码文件不得超过 **250 行**（不含空行与文件头注释；超过 250 行 `verify_architecture.py` 直接返回非零退出码阻断构建）。  
* **黄金推荐区间（Sweet Spot）**：**`80 ~ 180` 行 / 文件**。  
* **典型重型模块的强制微文件拆解法（示例：AppKit 多维表格 `modules/apps/mac/smart-grid/`）**：  
  * 严禁写出一个 1200 行的 `SmartGridView.swift`！必须按职责拆为 7 个百行精品小文件：  
    * `SmartGridBridgeView.swift`（`~90` 行：薄 `NSViewRepresentable` 桥接入口）  
    * `SmartGridOutlineController.swift`（`~160` 行：`NSOutlineView` 实例配置、固定行高与图层优化）  
    * `SmartGridDataSource.swift`（`~140` 行：基于连续内存快照的树形/扁平节点映射）  
    * `SmartGridColumnRegistry.swift`（`~130` 行：固定列与 `[key::val]` 动态扩展列注册及列宽持久化）  
    * `SmartGridCellFactory.swift`（`~150` 行：纯图层轻量单元格复用池与等宽数字胶囊绘制）  
    * `SmartGridKeyHandler.swift`（`~120` 行：`J/K/Space/1-4/D/Enter` 零延迟纯键盘流分发）  
    * `SmartGridRollupFooter.swift`（`~110` 行：底部完成率环、叶子工时求和与逾期一键过滤栏）

## **2.2 严格单向依赖铁律（Strict Layered DAG）**

```
Level 0: modules/core/domain          (仅依赖 Swift 标准库 / Foundation，100% Sendable 值类型与 Port 协议)
            ▲
Level 1: modules/core/{codec, ai}     (仅依赖 domain + 系统底层 C/Foundation/Security)
            ▲
Level 2: modules/core/{store, git}    (仅依赖 domain + codec + 系统 libsqlite3 / Process)
            ▲
Level 3: modules/core/sync            (仅依赖 domain + codec + store + git)
            ▲
Level 4: modules/design               (仅依赖 domain + SwiftUI / CoreHaptics / 平台条件隔离图形原语)
            ▲
Level 5: modules/apps/{shared,mac,ios}(组装层：通过 domain Ports 驱动 core 与 design，严禁跨平台反向引用)
```

# **三、 根目录唯一权威总纲 `CHARTER.md` 标准骨架蓝图**

建仓第一步即在根目录落盘 `CHARTER.md`。它是人类开发者与所有 AI Agent（Antigravity / Claude Code）的**最高且唯一权威法典**：

```
# CHARTER.md — Focal Engineering & Product Constitution (Single Source of Truth)

> 权威声明：本文件是 Focal 仓库的唯一最高纲领。`ais/`、`modules/`、`tools/`、`ops/` 下的任何代码、规则、脚本与专题文档必须严格服从本宪章；发生任何不一致时，一律以本文件为准。

## §1. 核心使命与第一性原理
1. **文件与 Git 主权**：用户本地待办 Git 仓库中的纯文本 `.md` 是唯一持久化事实源；SQLite 仅作本机可随时销毁重建的派生计算索引。
2. **终端非对称协同**：macOS 专注「高密度多维表格编排 + AI 批量分拣 + Git 语义审计」；iPhone/iPad 专注「拇指热区零点击剪贴板入箱 + 端云混合流式语音 + 120Hz 触觉轻勾选」。
3. **物理隔离同步**：`.git` 与 `.sqlite` 严禁进入 iCloud；跨端仅通过 `mirror/` + `_inbox_spool/` + `_ops_wal/` + `.focal_sync_manifest.json` 交换原子不可变文件与紧凑 HLC 字段级增量。

## §2. 仓库层级化治理与微文件红线（CI 强制拦截）
1. **根目录封顶法则**：根目录除 `.git*`、`CHARTER.md`、`README.md` 外，仅允许 `ais/`、`modules/`、`tools/`、`ops/` 四个一级目录，严禁平铺任何源码、配置或脚本。
2. **反大文件铁律**：任何生产 `.swift` 文件严格 <= 250 有效行（推荐 80~180 行），遵循单一职责垂直分包。
3. **零外部依赖内核**：`modules/core/` 保持 0 第三方网络 SPM 依赖，100% 启用 Swift 6 `StrictConcurrency = complete`。

## §3. 裸金属性能硬预算（SLOs）
- 冷启动首帧可交互 < 80ms；iPhone 唤醒剪贴板变更探测 < 0.05ms。
- 10,000 行 Markdown UTF-8 零分配单趟解析 < 3ms；单行无损 CST 倒序写回 < 0.5ms 且非目标行 diff = 0。
- 10,000 条任务 SQLite（WAL + 256MB mmap）多维分组与叶子节点防重算 Rollup 聚合 < 1.5ms。
- UI 帧率锁死 120Hz（主线程单帧业务开销 < 2.5ms，禁止主线程任何磁盘/数据库/网络 I/O）。

## §4. Focal Markdown 任务 DSL v1.0 唯一语法契约
- 层级：`areas/<area>/<project>.md` (YAML Frontmatter) -> `## Section` -> 2 空格缩进 `- [<state>]` 任务树 + 同缩进 `> 附属备注`。
- 五态：`[ ]` todo | `[-]` doing | `[!]` blocked | `[x]` done | `[~]` canceled。
- 强类型行内属性：`!p0`~`!p3` | `@tag` | `#private`/`@local`（触发网络层物理熔断） | `due:/sched:/done:/remind:` | `est:/act:` | `rec:`（完成时固化原行并向上克隆新锚点下期任务） | `[key:: value]`（动态多维列）。
- 稳定锚点：行尾 `^xxxxxx`（6 位小写 Crockford Base32，创建入 `_inbox_spool` 时当场生成，UI 默认隐藏，任何内外部编辑严禁删除既有锚点）。

## §5. 极致视觉与流体交互准则
- 表面：Craft 三层微对比度明度阶梯（Tier 0/1/2）+ 连续曲率圆角（`.continuous`）+ 暗色顶部 0.5pt 光学微描边。
- 排版：数字列全局 `.monospacedDigit()` 等宽防抖；行内属性坍缩为无描边几何居中微胶囊。
- 物理动效：仅允许使用 `FocalSprings.{snappy, fluid, gentle}` 可打断弹簧与 `CoreHaptics` 分级触觉包络，禁用线性过渡。
```

# **四、 用户数据仓与跨端同步目录（同步升级层级化对齐）**

应用源码采用四域层级治理的同时，用户本地待办数据仓库（如 `~/TodosRepo/`）同样保持极度克制的层级化结构（根下仅保留契约 `AGENTS.md` 与四大清晰目录 `inbox/`、`areas/`、`assets/`、`archive/` 及隐藏治理目录 `.focal/`）：

* **`~/TodosRepo/AGENTS.md`**：由 `ais/contracts/repo-agents-template.md` 自动投递生成，供本地 Antigravity / Claude Code 直接读写待办文件时遵守锚点保护与最小 Diff 契约。  
* **`~/TodosRepo/.focal/`**：分层收纳 `config/space.json`、`views/*.json`（多维表格视图即代码）、`runtime/quarantine/`（孤儿 WAL 安全隔离区）、`runtime/exports/daily-done.json`（对接外部日报自动化工具）。  
* **iCloud 同步总线目录（`FocalSync/<space-uuid>/`）**：严格只含 `mirror/`（带 `.focal_sync_manifest.json` 水位清单）、`_inbox_spool/`（创建即带 6 位锚点的移动端原子新单）与 `_ops_wal/`（紧凑 HLC 字段级变更日志）。

# **五、 极速高质量交付：M0 → M1 开局执行流（Antigravity 并发作战手册）**

在这套新架构下，从零建仓到跑通双端裸金属 MVP 闭环只需 **3 个清晰批次**，且天然适配多模型并行提速：

* **Batch 0（0.5 天，主干串行）：立宪与门禁打通**  
  * 创建 `songtaoxy/focal` 仓库，落盘 `CHARTER.md` 与 `ais/`、`modules/`、`tools/`、`ops/` 四域标准骨架。  
  * 先写好 `tools/lint/verify_architecture.py`（锁死「根目录零平铺」+「`.swift <= 250` 行」+「单向分层 import」）与 `ops/Makefile`、`.github/workflows/ci-and-release.yml`，确保第 1 行代码起就在自动化质量护栏内高速狂奔。  
* **Batch 1（1.5\~2 天，3 个 Worktree 并行）：纯 CLI 裸金属内核会战**  
  * **Worktree A（`core/codec`）**：实现 `UTF8LineScanner`、6 位 Base32 锚点与 `LineCSTPatcher` 倒序无损写回 \+ 10k 行 `< 3ms` 基准测试。  
  * **Worktree B（`core/store`）**：实现零依赖 C `sqlite3`（WAL \+ 256MB mmap \+ FTS5 \+ `task_custom_props` 纵表 \+ 叶子防重算 Rollup）+ `< 1.5ms` 聚合测试。  
  * **Worktree C（`core/sync` \+ `core/git`）**：实现原子 `spool/wal`、HLC 字段级合并、`Manifest` 水位与 `GitProcessRunner` 语义 Diff。  
* *提速关键*：三个分支只依赖提前冻结在 `core/domain/` 的几十行值类型协议，全程用终端 `swift test` 秒级跑通，零 Xcode UI 等待开销，合入 `main` 零文件重叠。  
* **Batch 2（2 天，3 个 Worktree 并行）：设计原语与双端丝滑壳组装**  
  * **Worktree D（`modules/design`）**：完成 Craft 三层表面令牌、可打断弹簧、五态 `FiveStateCheckbox`、无描边几何居中胶囊与 `CoreHaptics` 包络引擎。  
  * **Worktree E（`modules/apps/ios`）**：组装 iPhone 唤醒 `< 0.05ms` 剪贴板探针、拇指热区 75%/25% 流体预览卡与 120Hz 触觉勾选列表。  
* **Worktree F（`modules/apps/mac`）**：组装 Mac 三栏主舞台、预热 0ms `NSPanel` 悬浮速记窗与右侧 Git 语义级提交抽屉，GitHub Actions 自动打出首个丝滑可用的 `FocalMac.dmg`。

