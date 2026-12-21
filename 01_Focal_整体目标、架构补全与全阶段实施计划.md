# **Focal 整体目标、裸金属架构重塑与极速实施计划（v2.0 权威架构纲领）**

* **项目代号**：Focal（AI 原生 Markdown 待办与多维管理系统）  
* **版本状态**：v2.0（2026-12-21 — 全面对齐「反平铺层级治理、禁止大文件、单一权威宪章、裸金属性能与 120Hz 一体化美学」重塑版）  
* **关联文档**：  
  * 原始讨论归档：[00\_Focal\_前期方案设计全量对话记录](https://docs.google.com/document/d/1sWBAhnVCCbwrq8OJbWP1Fsbp1a-7hEyh4jzwXpKDZ3w/edit)  
  * 树状目录治理与契约：[02\_Focal\_项目目录结构、工程契约与M1交接单](https://docs.google.com/document/d/1dw8ENwplkmJPQAg-UY87zBrFBV8m-Ju7Xf_70QViSXI/edit)  
  * 姊妹工程参考：[Folio 知识库阅读系统](https://github.com/songtaoxy/folio)  
* **目标平台**：原生 macOS 15+ & iOS 18+ / 26+（iPhone & iPad Universal）  
* **核心技术栈**：Swift 6.0（Strict Concurrency）+ 零分配 UTF-8 字节引擎 \+ 原生 SQLite3 C API（WAL/mmap/FTS5）+ SwiftUI & AppKit/UIKit 精密混编

# **一、 v2.0 全面重评估：从「常规原生应用」跃升至「裸金属精品工程」**

基于最新确立的**六大最高工程准则**（反平铺层级化目录、严禁大源码文件、唯一权威纲领文件、保证质量前提下极致提速交付、一体丝滑高级感、裸金属级极致性能与高扩展性），对前期 v1.0 方案做彻底重评估与重构升级：

| 重审维度 | 前期 v1.0 方案短板 | v2.0 重塑定案（架构级跃迁） |
| :---- | :---- | :---- |
| **1\. 仓库顶层组织与文档治理** | 根目录下散落 `Packages/`、`Apps/`、`Config/`、`Templates/`、`Fixtures/`、`Scripts/`、`ARCHITECTURE.md`、`project.yml` 等十余个平铺项；多处文档易失步。 | **根目录极简 4 大域封顶 \+ 唯一权威宪章 `CHARTER.md`**：根目录仅允许 `.git/.github`、`CHARTER.md`（全仓唯一权威纲领）、`README.md` 与四大治理域 **`ais/`、`modules/`、`tools/`、`ops/`**。XcodeGen 配置下沉至 `ops/xcodegen/project.yml`，所有派生规则由 `tools/` 从 `CHARTER.md` 校验同步。 |
| **2\. 源码粒度与 AI 交付速度** | 模块内若出现 600\~1000 行的 `WorkspaceController.swift` 或巨型 `SmartGridView.swift`，AI 读写 Token 暴增、定位慢、多分支合入必冲突。 | **微文件铁律（硬上限 `<= 250` 行，目标 `80~180` 行，1 文件 \= 1 核心职责）**：按 `Domain / UseCase / Port / Adapter / Component` 垂直深层分包。AI Agent 每次仅需读取 2\~3 个百行小文件即可在数秒内完成精准生成，**多 Worktree 并行实现物理级零合并冲突**。 |
| **3\. 解析与写回性能上限** | 使用 `swift-markdown` 构建完整 CMark 对象树或正则匹配 String，存在大量堆内存分配（ARC 开销）与 Unicode 索引转换成本。 | **裸金属零拷贝 UTF-8 Span 扫描器（`UTF8ByteScanner`）**：直接在 `mmap` 映射的 `UnsafeBufferPointer<UInt8>` 字节流上做单趟状态机扫描（`O(N)` 零正则、零中间 String 堆分配）。单核解析 **10,000 条任务 `< 3ms`**；行级无损补丁直接在字节切片上拼装并原子落盘。 |
| **4\. 存储与多维聚合延迟** | 引入外部重型 ORM（如 GRDB）有编译耗时与抽象层损耗；主线程等待磁盘 I/O 易引发微卡顿。 | **纯 C API `sqlite3` \+ `mmap_size=256MB` \+ 预编译 `sqlite3_stmt` 池 \+ 双缓冲快照**：0 外部 SPM 依赖（CI 编译提速 3\~5 倍）；读连接池并发无锁直读内存页，多维分组与叶子工时 Rollup 聚合 **`< 1.5ms`**，UI 永远消费不可变连续内存快照（`ContiguousArray<TaskRowSnapshot>`）。 |
| **5\. 120Hz ProMotion 交互与一体高级感** | 普通 SwiftUI `List` / `Table` 在跨视图切换、键盘连按或高频勾选时存在隐式布局抖动、弹簧生硬与焦点割裂。 | **帧预算严控（`< 4ms/frame`）+ 物理连续体动效体系**：Mac 多维网格用纯血 AppKit `NSOutlineView`（固定行高快路径 \+ 视图池复用 \+ 图层背板 `wantsLayer`）；iOS 拇指热区采用手势速度继承弹簧（Interactive Interruptible Spring）+ `CoreHaptics` 定制瞬态包络，所有交互可中途打断、无生硬跳变。 |
| **6\. 稳定与灵活扩展架构** | 功能模块（如循环任务、日历桥接、AI Provider、自定义列）若硬编码进主流程，后期牵一发而动全身。 | **微内核 \+ 编译期类型安全插件端口（Ports & Capabilities）**：核心只认 `TaskMutationPort`、`SyncTransportPort`、`AICapabilityPort`、`ViewRendererPort`。新增 AI 模型（DeepSeek / 本地 MLX / OpenAI）、新增多维视图（表格/看板/时间轴）均为独立子目录扩展，**对内核零侵入修改（Open-Closed）**。 |

# **二、 唯一权威纲领机制（Single Authoritative Charter）**

为彻底杜绝「PRD 一套话、架构文档一套话、AI Prompt 又一套话」导致的认知漂移：

1. **全仓唯一最高宪章**：根目录 **`CHARTER.md`** 是整个项目在架构边界、目录深度规范、单文件行数红线、Focal Markdown DSL v1.0 语法、SQLite 表契约、并发安全法则与视觉物理参数的**唯一事实源（Single Source of Truth for Engineering）**。  
2. **下级文档只做局部索引或自动派生**：  
   1. `ais/rules/` 下的 Agent 提示词规则、`modules/docs/` 下的专题设计细则，均严格引用 `CHARTER.md` 的章节锚点，严禁重复定义或篡改顶层契约。  
   2. `tools/lint/verify_architecture.py` 在每次本地 `make check` 与 GitHub Actions CI 中自动扫描全仓：一旦发现根目录违规平铺文件、任何 `.swift` 源码超过 **250 行**（不含纯测试数据）、跨层违规 `import` 或未遵循 `Sendable` 边界，直接阻断合并。

# **三、 裸金属级性能架构（Bare-Metal Performance Engineering）**

将性能指标直接对齐底层系统工具水准，确保用满 3\~5 年、累积数万条待办后依然如刚安装时般瞬时响应：

## **3.1 渲染与计算硬预算（Strict Latency Budgets）**

* **冷启动首帧可交互（TTI）**：macOS / iOS `< 80ms`（直接映射本地 SQLite WAL 快照上屏，后台异步校验 `manifest` 水位）。  
* **iPhone 唤醒剪贴板探针**：仅读取整型 `UIPasteboard.general.changeCount`（`< 0.05ms`），有变更才异步提取负载并在 `< 16ms`（1 帧内）滑出拇指热区预览卡。  
* **单趟 UTF-8 任务解析吞吐**：`10,000` 行 Markdown 全量冷解析 `< 3ms`；单文件增量重解析 `< 0.2ms`。  
* **多维表格分组/排序/统计响应**：`10,000` 条任务任意切换 `Group By` \+ 底部 Rollup 求和 `< 1.5ms`，全程 **120Hz（8.33ms 帧预算内主线程耗时 `< 2.5ms`）零掉帧**。  
* **无损行级写回（Lossless Patch）**：单次勾选或属性修改写回 `.md` `< 0.5ms`，非目标行字节变动 \= `0`。

## **3.2 四项裸金属核心技术手段**

3. **零分配 UTF-8 有限状态机解析（`modules/core/codec/`）**：弃用一切高开销正则表达式（`NSRegularExpression` / Swift `Regex` 在万行循环下开销显著）与全树 DOM 构建。采用 `POSIX open/mmap`（或 `Data(contentsOf: options: .mappedIfSafe)`）将 `.md` 直接映射入虚拟内存，基于 `UInt8` ASCII 锚点特征字节（`-`, `[`, `]`, `!`, `@`, `#`, `^`, `:`, `\n`）做单指针线性扫描，仅在命中有效 Token 切片时构造轻量 `Substring` / 值类型 `TaskRecord`。  
4. **原生 C `sqlite3` 极致调优（`modules/core/store/`）**：编译期零第三方依赖，直接链接系统 `libsqlite3.tbd`。初始化强制开启：`PRAGMA journal_mode = WAL;`、`PRAGMA synchronous = NORMAL;`、`PRAGMA temp_store = MEMORY;`、`PRAGMA mmap_size = 268435456;`（256MB 内存映射直读）、`PRAGMA cache_size = -32000;`。架构上拆分为 **1 个串行 `WriteActor` \+ N 个并发只读句柄 \+ 预编译 `sqlite3_stmt` 字典缓存**（杜绝重复 SQL 解析开销），配合 `ContiguousArray` 一次性灌入不可变视图模型。  
5. **无锁并发与严格主线程洁癖（Swift 6 Strict Concurrency）**：`@MainActor` **只做纯状态绑定与图层绘制**，严禁在主线程出现任何 `FileManager`、`sqlite3_step`、JSON 解码、图片解码或哈希计算。`FSEvents` 目录监听、iCloud `_inbox_spool` / `_ops_wal` 合并、全文分词（`NLTokenizer`）全部隔离在自定义底层串行队列驱动的 Actor 中执行。  
6. **AppKit / UIKit 原生虚拟化渲染直通**：  
   1. **macOS 多维表格**：核心网格使用 AppKit `NSOutlineView`（开启 `usesStaticContents = false`、`usesAutomaticRowHeights = false` 固定紧凑行高快路径、Cell 视图池 100% 复用、纯 CALayer 绘制胶囊背景避免深层 SwiftUI `NSHostingView` 嵌套开销）。  
   2. **macOS 全局速记窗**：常驻预热的隐藏 `NSPanel`（`.nonactivatingPanel`），按下快捷键仅切换 `alphaValue` 与 `orderFrontRegardless()`，实现 **0 毫秒级物理闪现**，绝不触发 macOS 桌面 Space 切换或抢夺全屏应用焦点。

# **四、 极致美学与丝滑一体交互规范（Aesthetic & Fluidity System）**

拒绝「程序员工具的粗糙感」与「Web 套壳的迟滞感」，打造如同精密机械相机（Leica / Teenage Engineering）与高级纸张（Craft / Things 3）结合的感官品质：

7. **三层微对比度表面与光学微描边（Optical Surface Hierarchy）**：延续并精调三层暖调纸感（Light）与深石板微光（Dark）明度阶梯：取消生硬的 `1pt` 实线分割框，全部改用背景明度差 \+ 暗色模式下卡片顶部 `0.5pt` 高光微描边（`white.opacity(0.08)`）+ 双层弥散环境阴影，营造温润的 2.5D 悬浮层次。  
8. **微排版精度（Micro-Typography）**：  
   1. 时间戳、工时（`2.5h`）、完成进度比（`3/5`）、底部统计栏数字**全局强制启用等宽数字特性（`.monospacedDigit()`）**，勾选或动态累加时数字列严丝合缝、绝不左右跳动。  
   2. 任务锚点 `^t8k2m9` 默认完全隐藏（仅在按住 `Option` 键或进入调试/复制引用时以极淡等宽字体浮现），行内 `!p1`、`due:`、`[module:: 清算]` 自动坍缩为无外框、视觉几何居中的低饱和柔彩微胶囊（Metric-Trimmed Pill）。  
9. **连续可打断物理弹簧与定制触觉（Interruptible Springs & CoreHaptics）**：杜绝一切线性动画（`.linear` / `.easeInOut`）。全仓统一收敛至 3 组调校级物理弹簧令牌：  
   1. `FocalSpring.snappy`（`response: 0.24, dampingFraction: 0.82`）：复选框咬合、胶囊切换、键盘焦点游标滑动；  
   2. `FocalSpring.fluid`（`response: 0.36, dampingFraction: 0.85`）：iPhone 拇指剪贴板卡片滑入/跟手抛掷收起、侧栏抽屉展开；  
   3. `FocalSpring.gentle`（`response: 0.48, dampingFraction: 0.88`）：多维表格分组折叠与周报统计环生长。  
   4. **声学级触觉包络**：iPhone 勾选普通任务触发清脆短促的 `.light` 瞬态反馈；完成某父任务下**最后一个子任务触发父项自动圆满**，或清空今日全部待办（Inbox Zero）时，由 `CoreHaptics` 播放双阶微振回弹，提供极度治愈的正向心理锚点。  
10. **双端合一的肌肉记忆键盘与手势流**：  
    1. **iPhone 单手闭环**：唤醒 → 底部 16\~88pt 拇指热区轻点剪贴板卡（0.5s 入箱） / 右侧按住直接流式语音 → 列表右滑完成、左滑弹性顺延至「明天/下周一」。  
    2. **Mac 零鼠标心流**：`J/K` 丝滑游走（带柔和焦点高亮条跟随）、`Space` 咬合勾选、`1/2/3/4` 瞬改 `P0~P3`、`D` 唤起自然语言日期小浮层、`Cmd+K` 命令面板、`Cmd+Shift+A` AI 分拣 Diff 预览、`Cmd+Z` 字节级秒撤。

# **五、 保证质量下的「极速开发与交付引擎」（Velocity Architecture）**

为了在个人 \+ AI（Antigravity 多模型编排）开发模式下把交付速度拉到极致，同时保持零回归故障，建立四套工程加速器：

11. **微文件 \+ 端口隔离 \= AI 秒级并发生成**：因为硬性规定**单源码文件 `<= 250` 行**且按 `modules/core/<domain>/`、`modules/design/<component>/`、`modules/apps/<platform>/<feature>/` 深度隔离，你可以同时开启 3\~4 个 `git worktree` 让执行模型并发写不同特性：一个写 `codec/patcher/`，一个写 `store/rollup/`，一个写 `apps/ios/capture/`——**修改集合完全正交，合入 `main` 时 0 冲突、0 返工**。  
12. **契约先行与黄金快照测试（Golden Corpus Driven）**：在写 UI 前，先用 `modules/fixtures/` 下的黄金测试集把 `codec`、`store`、`sync` 通过纯命令行 `make test-core`（耗时 `< 2s`，无需拉起庞大 Xcode Simulator）100% 锁死。UI 层只做薄状态投影，彻底告别「边调界面边修底层丢数据 Bug」的泥潭。  
13. **单一入口自动化流水线（`ops/make/` \+ `tools/`）**：所有构建、代码生成、架构行数门禁、测试、打包收敛为统一指令：`make bootstrap`、`make verify`（含 250 行红线与分层依赖静态审计 \+ 核心单测 \+ 双端编译校验）、`make dmg`，AI Agent 每写完一个微模块可立即自检闭环。  
14. **零外部依赖构建快路径**：核心引擎坚持 **0 第三方网络 SPM 依赖**（纯系统框架：`Foundation`、`SQLite3`、`NaturalLanguage`、`CryptoKit`、`AppKit`/`UIKit`、`SwiftUI`、`Speech`）。本地与 GitHub Actions 无需每次克隆解析几百兆外部仓库，增量编译从分钟级压缩至**秒级**。

# **六、 全阶段路线图与极速实施计划（M0 – M5）**

| 阶段 | 建议周期 | 核心战役目标 | 关键微模块交付 | 铁律验收门槛（Gate） |
| :---- | :---- | :---- | :---- | :---- |
| **M0：宪章与骨架基建** | Day 1 | 冻结 `CHARTER.md` 与四域目录树，打通门禁与云端双端自动构建 | `CHARTER.md`、`ais/` 规则集、`ops/xcodegen/project.yml`、`tools/lint/verify_architecture.py`（禁平铺/禁 `>250` 行校验）、GitHub Actions 双端门禁 | `make verify` 全绿；GitHub Actions 自动产出首个 `FocalMac.dmg` 并通过 iOS Simulator 编译 |
| **M1：裸金属内核与跨端 MVP** | Day 2–5 | 跑通「手机拇指点 1 下入箱 → iCloud 总线 → Mac 无损落盘入 Git → 三端同步勾选」 | `modules/core/codec`（UTF-8 零分配扫描 \+ 6位锚点 \+ 无损倒序行补丁）、`core/store`（原生 `sqlite3` WAL/mmap/FTS5）、`core/sync`（`mirror/spool/wal` \+ HLC \+ Manifest）、`core/git`、`apps/ios/capture`（拇指剪贴板卡）、`apps/mac/shell` | 1 万行解析 `< 3ms`；写回零噪音 diff；手机复制打开点 1 下 `< 0.5s` 入箱；Mac/iPhone/iPad 离线与在线状态完全一致 |
| **M2：120Hz 多维表格与瞬时 HUD** | Day 6–10 | 交付桌面端王牌多维表格、视图即代码与零抢焦点全局速记 | `apps/mac/smart-grid`（AppKit `NSOutlineView` 固定行高极速引擎、父子树/扁平面包屑切换、`[key::val]` 动态列、底部防重算 Rollup 统计栏）、`.focal/views/*.json`、`apps/mac/quick-hud`（预热 `NSPanel` \+ `focal://`）、字节级 `Undo` 栈 | `10,000` 任务分组切换 `< 1.5ms` 且 120Hz 滚动零掉帧；全屏 IDE 唤起 HUD `< 10ms` 不丢焦点；纯键盘流闭环 |
| **M3：DeepSeek AI 与端云流式语音** | Day 11–15 | 打通按住说话松手成单、多模态剪贴板拆解与收件箱批量 Diff 分拣 | `core/ai`（DeepSeek Non-thinking JSON / Thinking 路由、前缀缓存组装、`#private` 物理熔断、iCloud Keychain）、`apps/ios/voice`（iOS 26 `SpeechAnalyzer` / iOS 18 回退 \+ 环形录音落盘 \+ `/v1/tools/asr` 精校 \+ Action Button）、`apps/mac/inbox-triage`（左右 Diff 预览 \+ `refs/focal-snapshots/*` 回滚） | 语音松手 `< 1.2s` 结构化入箱且附带折叠原文；`#private` 断网级零外发；AI 批改支持一键原子回滚 |
| **M4：三年主力深水区** | Day 16–21 | 补齐循环留痕、本地响铃、专注计时、多空间隔离、冷热归档与生态联动 | `rec:` 克隆留痕引擎、本地交互通知（锁屏完成写 WAL）、`[-]` Mac 菜单栏 & iPhone 灵动岛计时器、EventKit 日历对照、Multi-Space 多仓隔离、14 天自动归档（热编全查）、Share Sheet 扩展、`tools/bridge/` 日报导出与 Hammerspoon 脚本 | 周期任务历史完整；归档数千老任务后活跃区毫秒响应且全年多维报表零缺失；无缝喂数日报脚本 |
| **M5：私有签名与正式上架** | 按需开启 | 切换付费证书，打通原生 CloudKit/Ubiquity 总线与免重签分发 | 仓库转 Private、接入 \$99 Apple Developer Secrets、Mac 公证（Notarization）、激活 App Group \+ Ubiquity Container、TestFlight 自动推送 \+ WidgetKit 桌面/锁屏组件 | iPhone/iPad 经 TestFlight 90 天免插线稳定主力运行；小组件与扩展零延迟直写队列 |

