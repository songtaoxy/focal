# you asked

message time: 2026-12-26 13:24:49

根据 上述 讨论 冻结 focal
按方案一 及讨论的问题及避坑方案 
进行设计，出全景路线图、及实施方案

---

# gemini response

已完成 `focal` 存量架构冻结与 v4.0（`MTable` + `VellumLite` + `DonutKit` 基石换核）全套工程契约、全景路线图及实施计划落盘，并通过 `verify_architecture.py` 架构门禁与状态账本 DAG 自检。

- [CHARTER.md](file:///Users/songtao/githubs/focal/CHARTER.md)（新增 `§0` v3.x 功能冻结令与 v4.0 基石换核最高裁决）
- [00-index.md](file:///Users/songtao/githubs/focal/ais/rules/00-index.md)（更新 AI Agent 启动路由红线，拦截对冻结目录的功能写入）
- [01-ARCHITECTURE_AND_CONTRACTS.md](file:///Users/songtao/githubs/focal/ais/specs/v4-mtable-integration/01-ARCHITECTURE_AND_CONTRACTS.md)（v4.0 架构换核总设计与八大核心工程契约）
- [02-PANORAMIC_ROADMAP.md](file:///Users/songtao/githubs/focal/ais/specs/v4-mtable-integration/02-PANORAMIC_ROADMAP.md)（`focal × mtable × vellum × donut` 跨仓 `R0`–`R6` 全景路线图与 `X1`–`X8` 验收矩阵）
- [03-IMPLEMENTATION_PLAN.md](file:///Users/songtao/githubs/focal/ais/specs/v4-mtable-integration/03-IMPLEMENTATION_PLAN.md)（`F00`–`F10` 可续跑 JSON 状态账本、CLT+XcodeGen 编译装配方案与微文件执行卡）

### 一、Focal 冻结与资产留存裁决

1. **即刻冻结并计划清退（零新特性投入）**
   - `modules/apps/mac/smart-grid/`（15 个 `NSOutlineView` 自研网格文件，由 `MTableWorkbench` + `MTableSurface` 接管）；
   - `modules/core/store/`（自研 SQLite 任务表与汇总查询，由 `MTableKernel` 快照、WAL 与层级引擎接管）；
   - `modules/core/git/`（外部 `/usr/bin/git` CLI 子进程调用，违反 MAS 沙盒且被 `mtable` 契约 07 无感基线 + 纯 Swift 只读 `.git` 探测器替代）；
   - `modules/core/sync/{bus,reconcile}/` 旧 `_ops_wal`/`mirror` 冗余层（收敛为 `.mtable` 原生包同步 + YAML 水位线桥接）。
2. **核心黄金资产 100% 保留换接**
   - iOS 四通道极速采集（操作按钮胶囊、灵动岛、系统分享扩展、剪贴板唤醒胶囊）与混合流式语音；
   - macOS 菜单栏、`QuickHUD`、桌面剪藏与 `PrivacyCircuitBreaker`（`private: true` 隐私熔断器）；
   - 首 `1KB` 零拷贝嗅探（`RecordHeaderSniffer`）与无损 YAML 局部字节补丁（`TaskFrontmatterYAML+Patch`），直接升格为双向同步引擎的底层读写器。

### 二、核心架构设计与六大避坑防线

- **一库一 `.mtable` + 原文按需懒创建**：每个 Vault 根目录由 `focal.mtable`（主任务表 `primary`、项目表 `tbl_projects`、统计结果表 `tbl_analytics`、契约 07 `baselines/`、脚本目录 `scripts/`）与 `tasks/*.md` 组成。一句话轻量待办仅写 `.mtable` 行（`col_source_md` 为空，杜绝满盘空 `.md`）；撰写正文或剪藏入库时才物化 `.md`。
- **渐进式双档视图（防心智过载）**：同一套底层 `.mtable` 预设**「轻量清单模式」**（默认仅露状态、标题、排期、优先级、原文图标）与**「项目工程模式」**（一键展开 WBS `parent_id` 层级轨、唯一 ID、工时权重、实体路径/联系/坐标列、基线胶囊与 Python 统计页签）。
- **四级确定性路径解析（`FocalPathResolver`）**：严格按**「① 绝对路径优先（沙盒内用 `getpwuid` 展开真实 `~` + 最长父目录书签复用）→ ② 找不到回退相对 Vault 根（含跨机失效绝对路径尾缀自动折叠匹配）→ ③ `uniqueID` 文件名前缀自愈 → ④ `.icloud` 在途占位探测并触发下载」**执行，库内文件默认折叠存 `./tasks/...` 保障 Mac/iOS 双端直通。
- **YAML 哈希水位线防死循环（`VaultSyncCoordinator`）**：本机侧车维护 `(row_id, last_yaml_sha256, last_mtable_rev)`。场景一外部编辑 `.md` 时，若仅改正文而 YAML 头 SHA-256 未变，**O(1) 短路跳过、0 次 `.mtable` WAL 写入**；场景二操作 MTable 勾选办结或改排期时，异步串行**仅替换 `.md` 顶部 YAML 字节区间**（保留全部未知外部键，正文 `byte-for-byte diff == 0`）；跨端离线冲突确立「结构化字段以 `.mtable` 为准、正文以 `.md` 为准」的单一权威收敛。
- **三模原文与同核异构双端 UI**：内置轻量 `VellumLite` 打开 `.md` 时自动折叠隐藏顶部 YAML 头，同时在双击弹窗与设置中支持切换系统默认应用或指定外部工具（完整版 Vellum / Obsidian / Prism / Cursor）；Mac 端挂载 `MTableSurface` 直接操作行与双击实体弹窗（说明 + 复制 + 定位 + 打开），Mac 侧栏与 iOS 小屏共享同一套 SwiftUI 单记录类表单页 `MTableRecordFormView`。
- **随包 Python 冷路径硬隔离**：Python 运行时仅封装于 macOS 可选模块 `MTablePythonRuntime`，**冷启动与 `QuickHUD` 期间 0 加载（开销 `0ms`）**，仅在触发项目统计或 `Donut` 分析时后台拉起，计算结果写入 `tbl_analytics` 后经 iCloud 同步至零 Python 依赖的 iOS 端直接展示。

### 三、跨仓全景路线图与阶段实施卡片（`R0`–`R6` / `F00`–`F10`）

装配方式完全沿用 `focal` 现行无 Xcode CLT 静态模块编译管线（在 `ops/Makefile`、`build_mac_app_clt.sh` 与 `project.yml` 中并列接入 `DONUT_ROOT`、`MTABLE_ROOT`、`VELLUM_ROOT`，严守全仓单文件 `<= 250` 有效行门禁）：

| 全景里程碑        | 执行阶段卡      | 目标仓库           | 核心实施内容                                                 | 关键验收判据                                                 |
| :---------------- | :-------------- | :----------------- | :----------------------------------------------------------- | :----------------------------------------------------------- |
| **R0 冻结立项**   | `F00`（已完成） | `focal`            | 写入 `CHARTER.md §0` 冻结令、AI 路由红线与 v4 三份权威规范   | 295 个 Swift 文件门禁全绿，账本输出 `ready: ['F01.A', 'F02.A']` |
| **R1 基石收口**   | `F01`, `F02`    | `mtable`, `vellum` | `mtable` 完成契约 07 `BaselineDiffEngine`、侧车路径注入、将实体弹窗与拖拽从 `macos-shell` 下沉至 `MTableWorkbench`、新增跨端 `MTableFormUI`；`vellum` 抽离隐藏 YAML 头的 `VellumLite` | `MTableKernel` + `MTableFormUI` 双平台无 AppKit 泄漏；`VellumLite` 20 次撤销不伤隐藏 YAML |
| **R2 同步内核**   | `F03`, `F04`    | `focal`            | 接入 `MTABLE_ROOT`/`VELLUM_ROOT` 双轨编译，新建跨端 `modules/bridge/`，实现 `FocalPathResolver`、存量 v3 无损迁移器与 `VaultSyncCoordinator` | 1,000 次 MD ↔ MTable 交错压测零死循环、纯改正文 0 WAL 写入、正文 `diff == 0` |
| **R3 Mac 换装**   | `F05`, `F06`    | `focal`            | 用 `MTableWorkbench` 替换 `SmartGrid`，打通轻量/工程双档切换、`原文` 三模打开与实体单元格双击动作卡 + Finder 拖拽写书签 | 万行层级树 120Hz 滚动；跨重启双击外部路径零二次授权弹窗      |
| **R4 iOS 换核**   | `F07`           | `focal`            | 落地跨端 `FocalRecordFormSheet`（内嵌 `VellumLite`），iOS 列表与分享扩展切入 `MTableKernel` + App Group，实装 `.icloud` 在途优雅占位 | iPhone 单手表单流转顺畅；模拟 `.md` 延迟 10s 到达零误删、零报错 |
| **R5 基线与智能** | `F08`, `F09`    | `mtable`, `focal`  | 接入契约 07 幽灵基线叠层（`+3d` 角标与 `autoPreRestore` 安全回滚）；Mac 端接入冷路径隔离沙盒 Python + `DonutKit` 燃尽/偏差回归分析 | 冷启动 `< 80ms`（Python 0 唤醒）；`private: true` 行 0 外发；统计表双端可读 |
| **R6 清退发布**   | `F10`           | `focal`            | 物理删除已冻结的 `smart-grid`、`core/store`、`core/git`，跑通 `X1`–`X8` 与 30 分钟 `soak` 长稳验收，产出双端 RC 包 | 旧 SQLite/`NSOutlineView` 残留为 0；全仓文件 `<= 250` 有效行；严格签名校验通过 |

目前 `focal` 工作区内的冻结声明与三份 v4.0 实施规范已就绪（未自动提交 Git），账本检查器显示并行起跑点 **`F01.A`（`mtable` 基线比对引擎与工作台组件下沉）** 与 **`F02.A`（`VellumLite` 抽离）** 均处于 `ready` 状态——要不要我先帮你把 `focal` 的冻结基线提交打标，随即切入 `/Users/songtao/githubs/mtable` 启动 **`F01.A`**？