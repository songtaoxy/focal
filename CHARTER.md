# CHARTER.md — Focal Engineering & Product Constitution (Single Source of Truth)

> 权威声明：本文件是 Focal 仓库的唯一最高纲领。`ais/`、`modules/`、`tools/`、`ops/` 下的任何代码、规则、脚本与专题文档必须严格服从本宪章；发生任何不一致时，一律以本文件为准。

## §1. 核心使命与第一性原理

1. 文件与 Git 主权：用户本地待办 Git 仓库中的纯文本 `.md` 是唯一持久化事实源；SQLite 仅作本机可随时销毁重建的派生计算索引。
2. 终端非对称协同：macOS 专注高密度多维表格编排、AI 批量分拣与 Git 语义审计；iPhone/iPad 专注拇指热区零点击剪贴板入箱、端云混合流式语音与 120Hz 触觉轻勾选。
3. 物理隔离同步：`.git` 与 `.sqlite` 严禁进入 iCloud；跨端仅通过 `mirror/` + `_inbox_spool/` + `_ops_wal/` + `.focal_sync_manifest.json` 交换原子不可变文件与紧凑 HLC 字段级增量。

## §2. 仓库层级化治理与微文件红线（CI 强制拦截）

1. 根目录封顶法则：根目录除 `.git*`、`CHARTER.md`、`README.md` 外，仅允许 `ais/`、`modules/`、`tools/`、`ops/` 四个一级目录，严禁平铺任何源码、配置或脚本，严禁留存空壳目录。
2. 反大文件铁律：任何生产 `.swift` 文件严格 <= 250 有效代码行（剔除空行与纯注释行，推荐 80~180 行），遵循单一职责垂直分包。
3. 零外部依赖内核：`modules/core/` 保持 0 第三方 SPM 依赖，严禁导入 `SwiftUI` / `AppKit` / `UIKit` / `CoreHaptics`，100% 启用 Swift 6 严格并发检查（`StrictConcurrency = complete`）。
4. 单向分层依赖：`ais/` -> `modules/core/domain` -> `modules/core/{codec,ai}` -> `modules/core/{store,git}` -> `modules/core/sync` -> `modules/design` -> `modules/apps/{shared,mac,ios,extensions}`；`tools/` 与 `ops/` 仅做消费与门禁。

## §3. 裸金属性能硬预算（SLOs）

- 冷启动首帧可交互 < 80ms；iPhone 唤醒剪贴板变更探测 < 0.05ms。
- 10,000 行 Markdown UTF-8 零分配单趟解析 < 3ms；单行无损 CST 倒序写回 < 0.5ms 且非目标行 diff = 0。
- 10,000 条任务 SQLite（WAL + 256MB mmap）多维分组与叶子节点防重算 Rollup 聚合 < 1.5ms。
- UI 帧率锁死 120Hz（主线程单帧业务开销 < 2.5ms，禁止主线程任何磁盘、数据库或网络 I/O）。

## §4. Focal Markdown 任务 DSL v1.0 唯一语法契约

- 层级：`areas/<area>/<project>.md`（YAML Frontmatter）-> `## Section` -> 2 空格缩进 `- [<state>]` 任务树 + 同缩进 `> 附属备注`。
- 五态：`[ ]` todo | `[-]` doing | `[!]` blocked | `[x]` done | `[~]` canceled。
- 强类型行内属性：`!p0`~`!p3` | `@tag` | `#private`/`@local`（触发网络层物理熔断）| `due:/sched:/done:/remind:` | `est:/act:` | `rec:`（完成时固化原行并向上克隆新锚点下期任务）| `[key:: value]`（动态多维列）。
- 稳定锚点：行尾 `^xxxxxx`（6 位小写 Crockford Base32，创建入 `_inbox_spool` 时当场生成，UI 默认隐藏，任何内外部编辑严禁删除既有锚点）。

## §5. 极致视觉与流体交互准则

- 表面：Craft 三层微对比度明度阶梯（Tier 0/1/2）+ 连续曲率圆角（`.continuous`）+ 暗色顶部 0.5pt 光学微描边。
- 排版：数字列全局 `.monospacedDigit()` 等宽防抖；行内属性坍缩为无描边几何居中微胶囊。
- 物理动效：仅允许使用 `FocalSprings.{snappy, fluid, gentle}` 可打断弹簧与 `CoreHaptics` 分级触觉包络，禁用线性过渡。

## §6. M0 统一裁决基线

- 最低运行系统版本锁定为 `macOS 15.0+` 与 `iOS 18.0+`，工具链锁定为 Swift 6.0 严格并发模式。
- 自动化架构门禁统一收敛至 `tools/lint/verify_architecture.py`，并由 `ops/ci/run_quality_gate.sh` 与 `ops/Makefile` 调度。
- `modules/core/store/` 采用 `{engine,schema,queries}` 布局，`modules/core/sync/` 采用 `{bus,reconcile,watcher}` 布局（M5 CloudKit 作为 `SyncTransportPort` 传输实现接入）。
- 历史前期设计文档统一归档于 `ais/specs/legacy-design/`，仅作溯源参考，任何冲突均以本文件为准。
