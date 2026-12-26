# Focal v4.0 架构换核总设计与核心工程契约（集成 MTable + VellumLite + DonutKit）

> **状态**：Frozen Baseline & Target Contract v4.0（2026-12-26 生效）  
> **适用仓库**：`focal`（主宿主，macOS 15+ / iOS 18+）、`mtable`（结构化数据与桌面网格基石）、`vellum`（轻量 Markdown 编辑内核来源）、`donut`（AI 交互与自动化基石）  
> **前置裁决**：自本契约发布起，Focal v3.x 自研表格（`modules/apps/mac/smart-grid/`）与自研 SQLite 任务索引（`modules/core/store/`）正式进入**功能冻结态**，后续研发全面切换至方案一（MTable 基石换核架构）。

---

## 1. 产品定位与渐进式复杂度设计（防「重型表格劝退」暗礁）

### 1.1 核心定位

Focal 是面向 macOS 与 iOS（iPhone / iPad）的**本地优先层级待办与个人/微团队项目管理工作台**：
- **待办维度**：毫秒级无感捕获（iOS 灵动岛/操作按钮胶囊/分享扩展/混合语音，macOS 菜单栏/`QuickHUD`/桌面剪藏）、无限深度 `parent_id` 层级任务拆解、120Hz 状态流转。
- **项目管理维度**：里程碑**基线快照与偏差比对（Baseline vs. Actual）**、加权工时与进度汇总、本机数字资产（文件/代码目录/联系方式/地理位置）直连调度、随包 Python + Donut AI 确定性项目统计分析。

### 1.2 两档渐进式视图复杂度（Progressive Disclosure）

为彻底避免多维字段与项目管理能力压垮日常碎片待办的松弛感，所有 Focal 库底层共享同一套 `.mtable` Schema，但在 UI 层预设两档一键切换的视图模板：

| 模式档位 | 默认露出列 / 表单区块 | 隐藏但后台就绪的能力 | 典型场景 |
| :--- | :--- | :--- | :--- |
| **轻量清单模式**（新建库默认） | `状态`、`标题`、`排期/截止`、`优先级`、`原文图标` | `uniqueID`、实体扩展列、基线胶囊、工时预估、Python 统计页签 | 日常 GTD、买牛奶、随手记、阅读剪藏待办 |
| **项目工程模式**（一键开启或创建项目库默认） | 完整 WBS 层级轨、`编码/唯一ID`、`状态/进度/权重`、`计划起止/预估与实际工时`、`原文`、`交付物路径/联系人/位置`、顶栏**基线对比胶囊**与**统计分析页签** | 按列选择器可进一步开启自定义列与 Python 报表 | 软件研发排期、咨询交付、科研课题、复杂工程复盘 |

---

## 2. 存储拓扑：「一库一 `.mtable` + Markdown 原文集」

### 2.1 物理目录契约（Git 与 iCloud 100% 纯文本纯净）

每个 Focal 库（Vault）根目录对应一个统一的 `.mtable` 原生目录包与纯文本 Markdown 目录树：

```text
<VaultRoot>/
├── .focal/
│   └── vault.json                    # 库级视图档位（轻量/工程）、外部工具偏好与挂载过滤规则
├── focal.mtable/                     # MTable 结构化单一权威真源（纯 UTF-8 TSV + 排序键 JSON）
│   ├── manifest.json                 # 主表（tasks）代际提交清单
│   ├── tables.json                   # 多表目录（primary=任务主表, tbl_projects=项目表, tbl_analytics=Python统计结果表）
│   ├── generations/g<N>/...          # schema.json + rows.tsv + hierarchy.tsv + views.json
│   ├── journal/                      # 追加写 WAL 帧
│   ├── baselines/                    # 契约 07 CAS 去重基线池（index.json + blobs/<sha256>）
│   ├── assets/                       # 契约 08 包内托管小附件池（可选）
│   └── scripts/                      # 随包沉淀的确定性 Python 项目统计分析脚本（*.py）
├── tasks/                            # 任务与剪藏 Markdown 原文（按需懒创建，支持按项目子目录组织）
│   └── 20261226142000128-MAC1-000.md
└── archive/
    └── YYYY-MM/                      # 冷归档已办结历史任务原文
```

### 2.2 沙盒侧车物理外置与 App Group 注入契约（`SidecarLocationPolicy`）

严格遵循 `mtable` 契约 01 与契约 06 的**零二进制入包红线**，并针对 Focal 主程序与 iOS Share Extension / QuickClip Intent / macOS Helper 跨进程共享需求，由宿主向 `MTableKernel` 注入容器路径策略：
- **跨表关联与反向引用图谱缓存**（可随时删除重建）：置于宿主 `Caches/com.focal.app/mtable-graph/<vault_sha256>.sqlite`；
- **本机沙盒安全书签侧车**（`PathBookmarkSidecarStore`，仅本机有效、禁止进 Git/iCloud）：置于宿主 App Group 或本机 `Application Support/com.focal.app/sandbox-bookmarks/v1/bookmarks.sqlite`；
- **YAML ↔ MTable 双向同步水位线账本**（`VaultSyncWatermarkStore`，本机派生可重建）：置于 `Application Support/com.focal.app/sync-watermarks/<vault_sha256>.sqlite`。

---

## 3. 字段映射契约：YAML 头 ↔ MTable 列 + 独立「原文」字段

### 3.1 唯一主键契约（`uniqueID` 与存量兼容）

- **标准签发格式**：全面采用 `mtable` 契约 06 的 `.uniqueID`：
  `[<idPrefix>]<YYYYMMDDHHmmssSSS>-<NODE4>-<SEQ3>`（例如 `20261226142500128-MAC1-000` 或 `FCL-20261226142500128-IPH1-000`）。
  - `17` 位 UTC 毫秒时间戳保证跨设备按字典序即严格时间序；
  - `NODE4` 为本机沙盒首次生成的 4 位 Crockford Base32 节点码（用户可在设置中改为 `MAC1`、`IPH1` 等别名，符合 Mac/iOS App Store 隐私审核，不读硬件序列号）；
  - `SEQ3` 为单毫秒内 $32^3 = 32,768$ 容量单调递增序号，含时钟回拨锁定保护。
- **存量 v3 任务平滑兼容**：更新 `ais/schemas/task-frontmatter.schema.json` 至 `schema_v: 3`，新建记录一律签发标准 `uniqueID`；扫描导入存量 6 位 Crockford ID（`^[0-9a-hjkmnp-tv-z]{6}$`）时原样准入保留为稳定 `RowID` 与 `id`，绝不强制改写既有文件造成历史引用断裂。

### 3.2 YAML Frontmatter ↔ MTable Schema 双向映射矩阵

| 语义角色 | YAML Frontmatter 键 | MTable 列 ID / 系统列 | MTable 字段类型 (`FieldTypeID` / `ExtendedFieldTypeID`) | 权威与同步规则 |
| :--- | :--- | :--- | :--- | :--- |
| 唯一标识 | `id` | `col_uid`（主键唯一列） | `.uniqueID` | 系统签发只读，双向锚点 |
| 准入标识 | `task` / `clip` | `col_kind` | `.singleSelect` (`task` / `clip` / `task+clip`) | 决定待办视图 vs 剪藏视图过滤 |
| 任务标题 | `title` | `col_title`（主标题列） | `.text` | 必填，双向同步 |
| 层级父节点 | `parent_id`（兼容读 `parent`） | 系统层级列 `parent_id` | `RowHierarchyStore` 原生层级 | 直接复用 `mtable` 全表统一 `parent_id` 层级树 |
| 归属项目 | `project_id` | `col_project_ref` | `.reference`（指向 `tbl_projects`） | 与 `parent_id` 正交解耦 |
| 状态流转 | `status` | `col_status` | `.singleSelect` (`todo`/`doing`/`blocked`/`done`/`canceled`) | 勾选完成/办结自动联动 `done` 时间戳与 `progress=100` |
| 优先级 | `priority` | `col_priority` | `.singleSelect` (`p0`~`p3`) | 彩色微胶囊渲染 |
| 进度与权重 | `progress` / `weight` | `col_progress` / `col_weight` | `.progress` / `.number` | 叶子节点按 `weight` 加权汇总父行进度 |
| 计划与排期 | `start` / `due` / `sched` / `done` | `col_start` / `col_due` / `col_sched` / `col_done_at` | `.date` / `.dateTime` | 参与契约 07 基线日期漂移（`+Nd` / `-Nd`）计算 |
| 工时预算 | `est` / `act` | `col_est_min` / `col_act_min` | `.duration`（分钟） | 仅活跃叶子求和，参与基线数值偏差（`+Xh / +Y%`） |
| 独立原文指针 | *（不写回自身 YAML，避免自指冗余）* | **`col_source_md`（「原文」）** | **`.filePath`**（约束 `allowedPathKind = .file`, `.md`） | **仅存 `.mtable` 列中**，指向对应 `.md` 文件路径 |
| 交付物路径 | `artifact_path` | `col_artifact_path`（「文件/目录」） | `.filePath`（`any`，带 `note` 说明） | 双击弹出说明 + 复制路径 + Finder 定位 + 打开 |
| 联系手机 | `phone` | `col_phone` | `.phone` | 柔性 E.164 校验 + 双击复制/拨号 |
| 联系邮箱 | `email` | `col_email` | `.email` | 双击复制/`mailto:` 发信 |
| 地理位置 | `geo` | `col_geo` | `.geoLocation` | 地址文本 + 可选 WGS-84 经纬度 + MapKit 预览跳转 |
| 隐私熔断 | `private` | `col_private` | `.checkbox` | `true` 时硬拦截云端 AI 外发（仅允许本地 Python/本地模型） |
| 未知扩展键 | 任意外部键（如 `url`/`site`） | *不建列（或按需映射 `custom`）* | 原地保留于 `.md` YAML 块 | MTable 回写 YAML 时采用键值级增量 Patch，**零丢失未知键** |

### 3.3 「原文（`col_source_md`）」按需懒创建策略

- **纯结构化轻量行**：用户在 Mac 网格直接回车新建一行待办，或在 `QuickHUD` / iOS 录入仅含标题与截止日的短任务时，仅写入 `.mtable` WAL，`col_source_md` 为空（`""`），**不在磁盘生成空 `.md` 文件**。
- **正文物化触发点**：当用户点击该行的「原文」按钮撰写正文、拖入已有 `.md` 文档、或从网页/剪贴板剪藏创建记录时，立即在 `tasks/` 下原子创建含规范 YAML 头的 `.md` 文件，并将相对路径 `./tasks/<id>.md` 写入 `col_source_md`。

---

## 4. 路径解析器契约：「先绝对、找不到再相对」与跨机自愈（`FocalPathResolver`）

针对 `col_source_md`（原文）与 `col_artifact_path`（关联文件/目录），在 `MTableKernel` 统一实现四级确定性寻址链：

```text
输入单元格路径 rawPath (来自 MTableFilePathValue.path) + 当前 VaultRootURL
  │
  ├─ Step 1【绝对路径优先】：
  │    若 rawPath 以 "/" 或 "~/" 开头（沙盒内使用 getpwuid(getuid()) 获取真实宿主机主目录展开 "~"）：
  │    结合 PathBookmarkSidecarStore 最长已授权父目录书签检查 FileManager.fileExists
  │    ├── 存在 ──▶ 返回 ResolvedPath(url, matchedBy: .absolute)
  │    └── 不存在 ─▶ 进入 Step 2（绝对失败转相对回退）
  │
  ├─ Step 2【相对路径回退 & 跨机绝对尾缀折叠】：
  │    a) 若 rawPath 本身为相对路径（"./..." 或 "tasks/..."）：拼接 VaultRootURL 标准解析（防 ".." 越界校验）
  │    b) 若 rawPath 为失效绝对路径（例如 MacA "/Volumes/SSD/MyVault/tasks/a.md" 同步至 MacB 或 iOS 容器）：
  │       依次匹配路径中与当前 Vault 目录同名段、或标准子目录段（"tasks/"、"archive/"、"clips/"）之后的相对尾缀，
  │       拼接当前 VaultRootURL 检查是否存在
  │    ├── 存在 ──▶ 返回 ResolvedPath(url, matchedBy: .relativeFallback)
  │    └── 不存在 ─▶ 进入 Step 3
  │
  ├─ Step 3【唯一 ID 文件名前缀自愈】（仅针对库内 .md 原文）：
  │    利用内存 O(1) 文件前缀表查找 Vault 内以 "<row.uniqueID>" 开头的 .md 文件（覆盖用户在 Finder 手动给文件改名追加标题后缀场景）
  │    ├── 命中唯一文件 ─▶ 返回结果并后台提交幂等修正事务更新 col_source_md 路径
  │    └── 未命中 ───────▶ 进入 Step 4
  │
  └─ Step 4【iCloud 在途探测与优雅缺省（防裂脑误删）】：
       检查目标相对路径对应同目录下是否存在 ".<filename>.icloud" 占位文件：
       ├── 存在占位文件 ─▶ 调用 FileManager.startDownloadingUbiquitousItem(at:) 并返回 .icloudDownloading（UI 显示云端同步中，严禁报错或清空字段）
       └── 完全不存在 ───▶ 返回 .missing(expectedURL)（Popover 内联提示“文件未找到”，严禁静默创建空文件覆盖）
```

**落盘折叠默认准则**：凡位于 `VaultRootURL` 目录树内部的文件（含全部任务 `原文`），写入时统一自动折叠为 `./tasks/...` 相对路径以保障 Mac/iOS 双端零配置直通；凡引用库外宿主机文件或代码目录（如 `/Users/name/Projects/app`），按列配置保留 `~/...` 或绝对路径，并在拖入/选文件瞬间自动向本机 `PathBookmarkSidecarStore` 写入安全书签。

---

## 5. 双向同步引擎契约（场景一 MD ↔ 场景二 MTable，防死循环与防裂脑）

### 5.1 本机同步水位线侧车（`VaultSyncWatermarkStore`）

为彻底消灭「改表格 → 写 `.md` → 触发 FSEvents → 再改表格」的乒乓死循环，本机 SQLite 侧车维护单张水位线表：
`(row_id PRIMARY KEY, rel_path TEXT, last_yaml_sha256 TEXT, last_mtable_rev INTEGER, last_md_mtime_ns INTEGER, last_md_inode INTEGER)`。
其中 `last_yaml_sha256` **仅对 `.md` 顶部 `--- ... ---` 内的规范化 YAML 键值对求摘要，完全不包含下方 Markdown 正文字节**。

### 5.2 场景一：操作 `.md`（新增 / 更新 / 移动 / 删除）→ 同步至 MTable

由 `DebouncedFSWatcher`（macOS FSEvents / iOS `NSFilePresenter`）捕获 Vault 内 `.md` 变更并送入串行 `VaultSyncCoordinator` Actor：

1. **新增 `.md`**：
   - 首 `1KB` 零拷贝嗅探（`RecordHeaderSniffer`）：仅当 YAML 头含 `task: Y` 或 `clip: Y` 时准入，普通笔记零干扰；
   - 若缺省 `id`，调用 `MTableKernel` 签发 `uniqueID`，通过无损头部补丁写回 `.md` 并记录 `last_yaml_sha256`；
   - 构造 `TableMutation.insertRow` 写入 `focal.mtable`，自动绑定 `col_source_md = ./<rel_path>`。
2. **更新 `.md`（含在 Vellum / Obsidian / Cursor 中编辑保存）**：
   - 提取顶部 YAML 头计算 `current_yaml_sha256`；
   - **回声与纯正文短路（核心性能优化）**：若 `current_yaml_sha256 == watermark.last_yaml_sha256`，说明要么是刚刚场景二回写触发的文件事件，要么用户**只编辑了 Markdown 正文而未改动任何 YAML 属性**——直接更新 `last_md_mtime_ns` 并 **O(1) 短路返回，0 次 MTable WAL 写入**；
   - 若 `current_yaml_sha256` 变化，仅对发生变更的映射字段构造最小列级 `MutationBatch` 提交至 `PackageStore`，并更新水位线。
3. **重命名 / 移动 / 删除 `.md`**：
   - 先比对 `inode` 与 YAML `id`：若文件仅是在 Vault 内移动（如归档入 `archive/2026-12/`）或改名，仅更新对应行的 `col_source_md` 路径，**绝不删行重插**（保护基线对比历史与引用不断链）；
   - 若确认物理删除（且非 `.icloud` 卸载态），默认将 MTable 对应行标记为 `status = canceled`（或软删除归档态）并清空失效路径，在通知条提供「撤销 / 彻底从表中移除行」确认，防止外部误删单个 `.md` 导致项目工时基线统计失真。

### 5.3 场景二：操作 MTable 记录（状态完成 / 办结 / 排期 / 层级变更）→ 同步至 `.md`

1. 用户在 Mac 网格、iOS 列表或统一类表单页完成操作（例如将状态勾选为 `done` 办结、修改 `parent_id` 或拖拽改期）：
   - **第一阶段（内存与 `.mtable` WAL 同步，`< 0.5ms`）**：立即提交 `MTableKernel` 快照与 WAL，120Hz UI 即刻响应刷新（含父节点加权进度 Rollup 与开启态下的基线单行偏差增量重算）。
   - **第二阶段（异步串行 YAML 局部补丁落盘）**：
     - 若该行 `col_source_md` 为空（无正文纯待办）：无需写任何 `.md`，流程直接结束；
     - 若绑定了 `.md` 且文件在本地就绪：调用 `TaskFrontmatterYAML+Patch` **仅替换首部 `--- ... ---` 字节区间**（严格保持下方正文 `byte-for-byte diff == 0`，且 100% 保留未知外部 YAML 键），先更新本机水位线 `last_yaml_sha256` 再通过 `NSFileCoordinator` + 原子 `rename` 落盘；
     - 若该 `.md` 正处于内置 `VellumLite` 编辑器活跃焦点中：通过内存宿主适配器静默同步元数据模型，绝不重置或污染用户正在输入正文的 TextKit 2 Undo 栈；
     - 若该 `.md` 处于 iCloud 未下载态（`.icloudDownloading`）：将该行的待写回标记记入水位线 `dirty_to_md = 1`，待文件下载完成后自动补刷 YAML 头。

### 5.4 跨设备离线并发冲突消解准则（单一权威原则）

当 Mac 与 iOS 离线各自修改后联网触发 iCloud 汇合时：
- **结构化字段以 `focal.mtable` WAL/修订时间戳为最高权威**（`.mtable` 自身已具备契约 01 跨进程 WAL 重放与双写交错恢复机制），汇合后若某行 `.mtable` 状态新于 `.md` 头部时间戳，单向补刷回 `.md` YAML 头；
- **长文正文以 `.md` 文件为唯一权威**（`.mtable` 不冗余存储正文副本，从物理架构上彻底消除了表格与文档争抢正文的可能）。

---

## 6. 原文打开三通道与实体单元格双击交互

### 6.1 `VellumLite` 内置轻量引擎与外部工具三模协同

1. **默认内置秒开（`VellumLite`）**：
   - 从 `vellum` 抽离纯编辑渲染内核（`SourceBuffer` + `DocumentRangeIndex` + `BlockInlineSourceMap` + `EditorTransactionEngine`），剥离多窗口工作台与侧栏外壳；
   - 在 Focal 打开 `原文` 时，编辑器传入 `frontmatterVisibility: .hidden`，**自动折叠隐藏顶部 `--- ... ---` YAML 元数据块**（元数据已由上方/右侧类表单承载），用户看到的是一张干净纯粹的 Craft 风格纸张正文，且每次按键与 Undo/Redo 严格锚定原始 UTF-8 字节偏移，不会破坏被隐藏的 YAML 头。
2. **系统默认工具打开**：一键调用 `NSWorkspace.shared.open(resolvedURL)`（在已激活的父目录沙盒书签作用域内执行）。
3. **指定外部工具打开**：支持在 Focal 设置页配置偏好的外部 Markdown / 代码工具（如完整版 `Vellum.app`、`Obsidian.app`、`Prism.app`、`Cursor.app`），通过 `NSWorkspace.shared.open([resolvedURL], withApplicationAt: appURL, configuration: ...)` 一键直达。

### 6.2 单元格双击与动作热区契约

直接复用并扩展 `mtable` 契约 06 已落地的 `EntityActionPopover` 状态机：
- **`原文`（`col_source_md`）单元格**：单击右侧图标直开内置 `VellumLite` 抽屉；双击单元格或按空格弹出动作卡（显示摘要备注 + **内置打开 / 默认打开 / 指定工具打开 / 复制路径 / Finder 定位**）。
- **通用 `文件/目录`（`col_artifact_path`）单元格**：支持直接从 Finder 拖拽文件或目录入格（自动判断文件/目录类型并写入沙盒书签侧车），双击弹出多行 `note` 说明与「复制路径 / Finder 定位 / 打开」三联操作栏。
- **`唯一 ID` / `手机号` / `邮箱` / `地理位置`**：完整继承契约 06 的一键复制 ID、拨号卡片、发信卡片与 MapKit 迷你地图预览跳转。

---

## 7. Mac / iOS 同核异构 UI 架构：「Mac 直编行 + 双端统一类表单页」

```text
┌─────────────────────────────────────────────────────────────────────────┐
│                    跨平台共享数据内核 (macOS 15+ & iOS 18+)              │
│   MTableKernel (.mtable / WAL / Hierarchy / BaselineDiff / PathResolver)│
│             ▲                                         ▲                 │
│             │ 双向水位线同步                           │                 │
│   VaultSyncCoordinator  ◀═══ YAML Patch / FSWatch ═══▶  tasks/*.md      │
└─────────────┬─────────────────────────────────────────┬─────────────────┘
              │                                         │
   ┌──────────▼───────────────────────┐      ┌──────────▼─────────────────┐
   │        macOS 桌面重装工作台        │      │     iOS / iPad 移动行动端    │
   │ 1. MTableWorkbench + Surface     │      │ 1. iOS 焦点与项目层级列表    │
   │    - 120Hz 瓦片网格直接操作行      │      │    - 拇指热区轻勾选 + 汇总徽章│
   │    - parent_id 树折叠与快捷键编辑  │      │ 2. 四通道极速剪藏胶囊与语音  │
   │    - 双击实体弹窗 & Finder 拖拽    │      │    - 灵动岛 / 分享扩展 / 意图 │
   │    - 幽灵基线对比叠层 (+3d 角标)   │      │ 3. 点击任意记录行统一弹出 ▼   │
   │ 2. 右侧抽屉 / 弹窗挂载共享表单 ────┼──────┼─▶ MTableRecordFormView     │
   └──────────────────────────────────┘      │   (统一单记录类表单详情页     │
                                             │    + 内嵌 VellumLite 原文区) │
                                             └────────────────────────────┘
```

### 统一单记录类表单页（`MTableRecordFormView`）设计规范

- **一行即一页**：严格绑定单条 `RowID` 与当前激活的视图列可见性配置（轻量模式下仅展示 4 个核心控件，工程模式下按语义分组折叠呈现计划排期、工时权重、实体路径/联系方式及基线偏差原值提示）。
- **小屏单手友好（iOS 优先）**：顶部固定状态五态胶囊切换条与完成大按钮；实体字段内置原生一键动作芯片（点击电话直接呼出 `tel:`、点击地址拉起 Apple 地图、点击附件/原文直接内联打开）；下半屏无缝衔接 `VellumLite` Markdown 正文流，无嵌套双向滚动卡顿。

---

## 8. 项目基线、随包 Python 冷路径隔离与 Donut AI 协同

1. **项目基线（零外部 Git 进程依赖）**：
   - 直接调用 `MTableKernel` 契约 07 的 `PackageBaselineStore` 与 `BaselineDiffEngine`。
   - Mac 端提供顶栏「基线」胶囊（一键冻结当前里程碑排期与工时预算、开启幽灵基线叠层查看 `+3d` 延期角标与新增/移除范围蔓延、带 `autoPreRestore` 自动备份保护的安全回滚）；iOS 端在项目头部与单记录表单内同步展示基线延期徽章（如 `较 Q1 基线延期 +2d`）。
2. **随包沙盒 Python 运行时（冷路径硬隔离，防包膨胀拖慢启动）**：
   - **架构铁律**：Python 运行时仅封装于 macOS 专属可选模块 `MTablePythonRuntime`（随 Mac `.app/Contents/PlugIns` 或 `Resources/python-runtime` 捆绑精简可重定位 CPython 标准库与轻量统计依赖），**严禁在 `FocalMac` 启动、`QuickHUD` 呼出或常规表格读写时加载任何 Python 动态库（冷启动 Python 开销严格 = 0ms）**。
   - **确定性执行沙盒**：仅当用户打开「项目统计分析」面板或通过 `Donut` 请求深度分析时，后台 Actor 按需拉起受限 Python 解释器，以**只读快照 TSV 输入**运行 `focal.mtable/scripts/` 下的分析脚本（如燃尽曲线、工期预估偏差分布、阻塞链路识别），产出的结构化指标与图表序列经校验后写入 `tbl_analytics` 统计子表。
   - **iOS 端无缝消费**：iOS App 完全不打包 Python 解释器（严守 iOS App Store 禁止子进程审核红线并保持极致轻量体积），直接通过 `MTableKernel` 读取 Mac 端计算落盘并经 iCloud 同步过来的 `tbl_analytics` 统计快照与原生 Swift 图表。
3. **Donut AI 集成护栏**：
   - 统一通过 `FocalDonutHostAdapter` 对接 `MTableAutomation`（M16 预览/版本重验/单步撤销护栏）；
   - 凡 `col_private == true`（对应 YAML `private: true`）的任务行，在构建发送给远端大模型（如 DeepSeek）的 Prompt 或统计摘要前由 `PrivacyCircuitBreaker` 物理剔除，仅允许本地离线 Python 脚本参与聚合计算。
