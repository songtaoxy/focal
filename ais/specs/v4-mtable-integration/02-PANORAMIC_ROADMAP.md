# Focal × MTable × Vellum × Donut 全景演进路线图（v4.0）

> **规划基线**：2026-12-26（Focal v3.x 冻结日）  
> **核心战略**：以 `MTableKit`（结构化数据、实体路径、层级、基线、Mac 内嵌 Python）与 `DonutKit`（可控 AI 自动化）为双基石，配合 `VellumLite`（轻量无损 Markdown 编辑内核），将 Focal 升级为 Apple 双端原生个人项目与待办指挥台。

---

## 1. 跨仓分层全景拓扑

```mermaid
flowchart TB
    subgraph Apps["终端交付层 (songtaoxy/focal)"]
        FMac["FocalMac · 桌面项目指挥台 + 菜单栏/QuickHUD"]
        FiOS["FocaliOS · 移动焦点清单 + 四通道剪藏胶囊/灵动岛"]
        FExt["FocalClipShareExtension / AppIntents"]
    end

    subgraph SyncBridge["Focal 领域桥接层 (FocalVaultBridge)"]
        VSC["VaultSyncCoordinator · YAML ↔ MTable 水位线防环同步"]
        PR["FocalPathResolver · 绝对优先→相对回退→ID自愈→iCloud占位"]
        PM["ProgressiveModePresets · 轻量清单 / 项目工程双档视图"]
    end

    subgraph Cornerstones["四大自研裸金属基石包"]
        MK["MTableKernel (macOS + iOS) · .mtable/WAL/层级/实体/基线Diff"]
        MW["MTableWorkbench + Surface (macOS) · 120Hz 瓦片网格与实体双击弹窗"]
        MF["MTableFormUI (macOS + iOS) · 单记录统一类表单页"]
        MP["MTablePythonRuntime (macOS 可选) · 随包冷路径隔离 Python 统计"]
        VL["VellumLite (macOS + iOS) · 隐藏 YAML 头的无损字节流 MD 引擎"]
        DK["DonutKit (macOS + iOS) · AI 助手与 MTableAutomation 预览护栏"]
    end

    FMac --> MW
    FMac --> MF
    FMac --> MP
    FMac --> VL
    FMac --> DK
    FMac --> SyncBridge

    FiOS --> MF
    FiOS --> VL
    FiOS --> DK
    FiOS --> SyncBridge

    FExt --> MK
    SyncBridge --> MK
    MW --> MK
    MF --> MK
    MP --> MK
```

---

## 2. 存量模块冻结、保留与退役边界裁决

为防止新旧两套架构长期并存产生维护泥潭，对 `focal` 现有模块做一次性定性裁决：

| `focal` 现有模块路径 | v4.0 裁决状态 | 处置方式与替代基石 |
| :--- | :--- | :--- |
| `modules/apps/mac/smart-grid/*`（15 文件） | **立即冻结 → R3 整包退役** | 停止一切 `NSOutlineView` 维护，由 `MTableWorkbench` + `MTableSurface` 完整接管 |
| `modules/core/store/*`（SQLite 任务表/查询） | **立即冻结 → R6 整包退役** | 由 `MTableKernel`（`PackageStore` + `IndexedQueryEngine` + `RowHierarchyStore`）替代 |
| `modules/core/git/*`（外部 `git` CLI 封装） | **立即冻结 → R5 整包退役** | 违反 MAS 沙盒且功能重复，由 `mtable` 契约 07 `PackageBaselineStore` + 只读 `.git` 探测器替代 |
| `modules/core/sync/{bus,reconcile}/*` | **立即冻结 → R4 瘦身重构** | 移除旧 `_ops_wal` 与 `mirror` 冗余层，收敛为 `VaultSyncCoordinator` + iCloud 协调读取 |
| `modules/core/codec/clip/*` 及双端 `clip*` | **核心资产 · 100% 保留** | 剪藏落盘 `.md` 后直接由 `VaultSyncCoordinator` 纳管入 `.mtable` |
| `modules/core/codec/{scanner,pathc}/*` | **核心资产 · 升级复用** | 保留首 `1KB` 零拷贝嗅探与 `TaskFrontmatterYAML+Patch` 无损头部字节补丁能力 |
| `modules/apps/mac/{menubar,quick-hud,inbox-triage}` | **核心资产 · 换接新核** | UI 与快捷键交互保留，底层写入通道切至 `MTableKernel` 单事务提交 |
| `modules/apps/ios/{focus-lists,hybrid-voice}` | **核心资产 · 换接新核** | 列表数据源切至 `MTableKernel`，点击行路由至 `MTableRecordFormView` + `VellumLite` |
| `modules/apps/shared/donut/*` & `core/ai/guard/*` | **核心资产 · 升级联动** | 保留 `PrivacyCircuitBreaker`，对接 `MTableAutomation` 与 Mac Python 统计分析 |

---

## 3. 全景里程碑路线图（R0 – R6）

路线按严格的依赖先后与可独立交付价值切分为 **7 个全景阶段（R0–R6）**，横跨底座收口与宿主换核：

| 里程碑窗口 | 对应执行卡 | 主责仓库 | 核心交付成果 | 放行准出红线（Exit Criteria） |
| :--- | :--- | :--- | :--- | :--- |
| **R0 冻结与契约锁定** | `F00` | `focal` | 冻结 v3 `SmartGrid`/`FocalStore`，发布 v4 宪章修正案、架构契约、全景路线图与实施账本 | `verify_architecture.py` 全绿；AI 入口明确拦截对冻结目录的功能写入 |
| **R1 基石底座收口** | `F01`–`F02` | `mtable` + `vellum` | `mtable` 完成契约 07 基线 Diff 引擎、侧车路径可注入、将桌面实体弹窗/拖拽从 `macos-shell` 下沉至库 Target、新增跨端 `MTableFormUI`；`vellum` 抽出 `VellumLite`（支持隐藏 YAML 头渲染） | `MTableKernel` 与 `MTableFormUI` 在 macOS/iOS 双平台零警告编译；`VellumLite` 隐藏 YAML 编辑后头部字节 0 损毁 |
| **R2 双擎构建与双向同步核** | `F03`–`F04` | `focal` | 打通零 Xcode CLT + XcodeGen 对 `MTableKit` 与 `VellumLite` 的静态编译接入；落地 `FocalPathResolver`（绝对→相对→ID 自愈→iCloud 占位）与 `VaultSyncCoordinator`（场景一 MD ↔ 场景二 MTable 防死循环同步） | 连续 1,000 次 MD 与 MTable 交错并发修改零乒乓死循环、正文 `byte-for-byte diff == 0`、存量 v3 `.md` 库无损升级生成 `focal.mtable` |
| **R3 Mac 网格换装与三模原文** | `F05`–`F06` | `focal` | 用 `MTableWorkbench` + `MTableSurface` 替换 `SmartGrid`；接入轻量/工程双档预设；打通 `原文` 三模打开（`VellumLite` / 默认应用 / 指定工具）与实体单元格双击卡片（说明 + 复制 + 定位 + 打开） | 10,000 行层级任务 120Hz 滚动；Finder 拖入文件自动写书签，双击定位/打开零重复授权弹窗 |
| **R4 iOS 小屏表单与跨端防裂脑** | `F07` | `focal` | `FocaliOS` 与系统扩展接入 `MTableKernel`；落地跨 Mac/iOS 统一的 `MTableRecordFormView` 单记录类表单页（内嵌 `VellumLite`）；验证 iCloud 双文件非原子到达优雅占位与离线并发汇合 | iPhone 小屏单手完成状态办结、字段编辑、拨号/地图与原文编辑；模拟 `.md` 延迟到达零报错、零数据回退 |
| **R5 项目基线、Python 与 AI 分析** | `F08`–`F09` | `mtable` + `focal` | 接入契约 07 幽灵基线对比叠层（`+3d` 延期角标、范围蔓延统计、安全回滚）；在 Mac 端接入冷路径隔离的随包沙盒 Python 运行时 + `DonutKit` 确定性统计分析，产出 `tbl_analytics` 同步至 iOS 展示 | 冷启动与 `QuickHUD` Python 开销 = `0ms`；基线偏差计算与 Python 燃尽/工时回归报表准确写回且支持一键撤销；`private: true` 任务 0 外发 |
| **R6 旧核物理清退与双端 RC** | `F10` | `focal` | 物理移除已冻结的 `smart-grid`、`core/store`、`core/git` 与旧同步冗余代码；跑通 `X1`–`X8` 全矩阵长稳与沙盒打包验收，生成 macOS / iOS Release Candidate | 全仓 `.swift` 文件 100% `<= 250` 有效行；旧 SQLite/NSOutlineView 残留为 0；双端离线/iCloud/Git 验收全绿 |

---

## 4. 关键风险与避坑防线对照表（Design Guardrails）

| 序号 | 识别出的核心工程风险 | 架构级硬防线（已在契约与阶段卡中强制绑定） |
| :--- | :--- | :--- |
| **G1** | **SPM Target 边界陷阱**：`mtable` 的实体弹窗与拖拽写书签原先位于 `MTableMacApp` 可执行 Target，外部宿主无法 import | 在 `F01` 优先将通用网格控制器、实体动作弹窗与路径拖放下沉至 `MTableWorkbench` 库 Target，开放宿主自定义打开动作插槽 |
| **G2** | **双向同步乒乓死循环**：改表格写 `.md` 触发文件监听，反过来又触发改表格 | `VaultSyncWatermarkStore` 仅对 YAML 区间计算 `last_yaml_sha256`；哈希未变（含回写事件及纯正文编辑）直接 O(1) 跳过 MTable 写入 |
| **G3** | **iCloud 双文件非原子时间差**：`.mtable` 新行已同步到 iOS，但对应的 `tasks/xxx.md` 尚未下载，误判为文件删除 | `FocalPathResolver` 第四级显式检测 `.icloud` 占位符并触发按需下载，UI 展示「原文云端同步中」，严禁自动清空路径或反向删行 |
| **G4** | **跨设备绝对路径失效**：Mac 上的绝对路径同步到另一台 Mac 或 iOS 后路径前缀改变 | 库内文件默认折叠存 `./tasks/...` 相对路径；外部或遗留绝对路径严格走「先绝对 → 找不到再截取相对尾缀回退 → `uniqueID` 前缀自愈」 |
| **G5** | **心智过载劝退日常待办**：15+ 个项目管理列、唯一 ID 与基线让记日常小事变得沉重 | 默认「轻量清单模式」隐藏全部工程列且支持无 `.md` 纯行级秒记；切换到「项目工程模式」才渐进展开基线、工时与实体列 |
| **G6** | **随包 Python 拖垮冷启动与违反 iOS 审核**：Python 初始化慢、体积大，且 iOS 禁止子进程 | Python 仅封装在 macOS 可选 `MTablePythonRuntime` 并严格懒加载（冷启动 0 触碰）；iOS 零 Python 打包，仅通过 `MTableKernel` 消费同步后的统计结果表 |

---

## 5. 跨产品组合验收矩阵（X1 – X8）

| 编号 | 验收场景 | 必须达成的确定性结果 |
| :--- | :--- | :--- |
| **X1** | 轻量待办冷启动与极速入箱 | `FocalMac` 冷启动首帧 `< 80ms`（Python 进程未启动）；`QuickHUD` 与 iOS 胶囊录入纯待办不产生空 `.md` 垃圾文件 |
| **X2** | 场景一（外部改 `.md` → MTable） | 用完整版 Vellum 或文本编辑器新建/修改 YAML `status: done` 并改写千字正文：Focal 网格在 `< 200ms` 内自动刷新状态，仅改正文时 `.mtable` WAL 零新增帧 |
| **X3** | 场景二（MTable 办结 → `.md`） | 在 Mac 网格或 iOS 类表单页勾选办结并改排期：`.md` 顶部 YAML 精确更新，下方正文与未知扩展 YAML 键逐字节无损（`body diff == 0`） |
| **X4** | 路径「绝对 → 相对」跨机迁移 | 将整个 Vault 目录移动到全新父目录（模拟换机或 iOS 挂载）：库内 `原文` 100% 自动按相对路径回退打开；库外路径未授权时优雅引导一次父目录书签授权 |
| **X5** | 内置 `VellumLite` 与三模打开 | 内置打开 `.md` 自动隐藏 YAML 头，编辑正文并连续 `⌘Z` 撤销绝不误伤隐藏的 YAML 头；双击路径格可一键切换默认应用或指定外部工具打开 |
| **X6** | iCloud 双文件乱序与离线冲突 | 模拟 `.mtable` 先到达、`.md` 延迟 10 秒到达，以及双端离线分别改表格状态与改 Markdown 正文：汇合后零报错弹窗、状态与正文双向完整合并 |
| **X7** | 项目基线冻结、偏差与安全回滚 | 在项目库打基线 `B1` 后延后 3 个任务截止日、增加工时、删除 1 行：网格精确显示 `+Nd` 延期角标与幽灵移除行；回滚至 `B1` 自动生成 `autoPreRestore` 备份且 Git 工作区零二进制侧车污染 |
| **X8** | Mac Python + Donut 统计与隐私熔断 | 含 `private: true` 任务的库运行 Python 燃尽/工期偏差脚本与 Donut 周报分析：远端请求 0 隐私行泄漏，本地 Python 统计结果准确写入 `tbl_analytics` 并可在 iOS 端只读查看 |
