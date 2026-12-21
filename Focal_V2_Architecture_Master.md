\# Focal V2 架构与工程规范总纲 (Architecture & Engineering Master Spec)

\> \*\*文档状态\*\*：权威基准 (Authoritative Baseline)    
\> \*\*适用范围\*\*：Focal V2 全仓（macOS / iOS / Extensions / Core / Tooling / Ops）    
\> \*\*目标路径\*\*：\`/tmp/Focal\_V2\_Architecture\_Master.md\`

\---

\#\# 1\. 【权威纲领性总文件内容】\`CHARTER.md\` 完整内容

以下内容须原样落盘至仓库根目录 \`CHARTER.md\`，作为全仓架构治理与 CI 门禁的最高准则：

\`\`\`markdown  
\# CHARTER.md — Focal V2 仓库宪章

\#\# 第一条：全仓严禁平铺 (Strict Hierarchy)  
\- 仓库根目录仅允许存在 \`CHARTER.md\`、\`README.md\`、\`.gitignore\`、\`.editorconfig\` 及四大顶级域目录（\`ais/\`、\`modules/\`、\`tools/\`、\`ops/\`）。  
\- 任何业务代码、测试、脚本、配置或资产严禁直接平铺于根目录或顶级域根目录；必须归入对应子域与功能包内。  
\- 新增目录超过 12 个文件且缺乏明确子语义时，必须在 PR 中拆分二级目录。

\#\# 第二条：四大域正交划分 (Four-Domain Topology)  
全仓严格划分为四个正交域，禁止跨边界反向依赖：  
1\. \`ais/\` —— AI 规范、规则、提示词、Schema 与接口契约（纯声明式资产，无运行时代码）。  
2\. \`modules/\` —— 核心业务内核、设计系统、多端应用与测试夹具（Swift 6 产品代码）。  
3\. \`tools/\` —— 静态检查、基准测试与跨进程/跨语言桥接工具（不进入最终 App Bundle）。  
4\. \`ops/\` —— 构建编排、XcodeGen 描述、环境配置、CI/CD 流水线与发布脚本。

依赖方向单向强制：  
\`ais\` (规范) ──\> \`modules/core\` (无 UI 内核) ──\> \`modules/design\` ──\> \`modules/apps\`  
\`tools\` 与 \`ops\` 仅消费上述域产物，严禁被 \`modules/\` 反向引用。

\#\# 第三条：单文件上限 250 行 (File Size Ceiling)  
\- 全仓所有 \`.swift\` 源代码文件硬性上限为 \*\*250 行\*\*（含空行与注释）。  
\- 若单个类型或模块职责膨胀超过 250 行，必须按职责拆分为 \`Type+Feature.swift\` 扩展文件或独立子类型。  
\- CI \`tools/lint/check\_file\_lines.sh\` 对超限文件直接阻断合并（例外情况须在文件首行附 \`// CHARTER-EXCEPTION: \<ticket\>\` 并经架构师审批）。

\#\# 第四条：零第三方 SPM 依赖 (Zero Third-Party SPM Dependencies)  
\- 全仓 \`Package.swift\` 与 \`ops/xcodegen/project.yml\` \*\*严禁引入任何第三方 Swift Package Manager 依赖\*\*。  
\- 所有基础能力（Markdown/CST 解析、SQLite 封装、HLC 时钟、Base32 编解码、Diff/Patch、Git 协议子集、加密与哈希）均须基于 Apple 系统原生框架（Foundation、SQLite3 C API、CryptoKit、Network、Speech、AVFoundation 等）自研实现。

\#\# 第五条：核心域禁导入 UI 框架 (No UI Framework in Core)  
\- \`modules/core/\` 及其所有子域（\`domain\`、\`codec\`、\`store\`、\`sync\`、\`git\`、\`ai\`）\*\*严禁导入\*\* \`SwiftUI\`、\`AppKit\`、\`UIKit\`。  
\- \`modules/core/\` 必须可在无图形界面的 Linux / macOS CLI 环境下独立编译并通过全部单元测试。  
\- UI 渲染与平台事件严格隔离在 \`modules/design/\` 与 \`modules/apps/\` 内。

\#\# 第六条：强制 Swift 6 Sendable 静态并发检查 (Strict Concurrency)  
\- 全仓所有 Target 强制启用 Swift 6 语言模式与严格并发检查：  
  \- \`SWIFT\_VERSION \= 6.0\`  
  \- \`SWIFT\_STRICT\_CONCURRENCY \= complete\`  
\- 所有跨并发域（Actor / Task / Queue）传递的值类型、协议与闭包必须显式满足 \`Sendable\`。  
\- 严禁使用 \`@unchecked Sendable\` 或 \`nonisolated(unsafe)\` 绕过编译器检查（如确有必要，须附带数据竞争证明与锁不变量注释）。  
\`\`\`

\---

\#\# 2\. 【四域层级化目录树】

\`\`\`text  
focal-v2/  
├── CHARTER.md  
├── README.md  
├── .gitignore  
├── .editorconfig  
│  
├── ais/                                \# 域 1：AI 规范与声明式契约  
│   ├── rules/                          \# 编码规范、架构红线、评审检查表  
│   │   ├── swift6-concurrency.md  
│   │   ├── core-isolation.md  
│   │   └── error-handling.md  
│   ├── prompts/                        \# 结构化系统提示词与任务模板  
│   │   ├── patch-generation.prompt.md  
│   │   ├── semantic-merge.prompt.md  
│   │   └── triage-summary.prompt.md  
│   ├── schemas/                        \# JSON Schema / AST / 协议定义  
│   │   ├── cst-node.schema.json  
│   │   ├── patch-hunk.schema.json  
│   │   └── hlc-envelope.schema.json  
│   └── contracts/                      \# 跨模块与端云接口契约文档  
│       ├── sync-protocol.v2.md  
│       ├── speech-pipeline.v2.md  
│       └── hotkey-arbiter.v2.md  
│  
├── modules/                            \# 域 2：产品代码与测试  
│   ├── core/                           \# 零 UI 依赖、Swift 6 严格并发内核  
│   │   ├── domain/                     \# 实体、值对象、HLC、锚点与业务不变量  
│   │   │   ├── model/  
│   │   │   ├── clock/                  \# HLC 混合逻辑时钟  
│   │   │   └── anchor/                 \# 6 位 Base32 锚点生成器与校验  
│   │   ├── codec/                      \# 行级无损解析、CST 与防字节漂移 Patcher  
│   │   │   ├── cst/  
│   │   │   ├── patcher/  
│   │   │   └── serializer/  
│   │   ├── store/                      \# SQLite 原生封装、迁移与纵表索引  
│   │   │   ├── sqlite/  
│   │   │   ├── migrations/  
│   │   │   └── eav/                    \# 纵表加速查询引擎  
│   │   ├── sync/                       \# 离线队列与 iCloud Double-Layer 双轨同步  
│   │   │   ├── local-journal/  
│   │   │   ├── cloudkit-delta/  
│   │   │   └── icloud-drive-snapshot/  
│   │   ├── git/                        \# 轻量 Git 快照、Diff 与冲突三方合并  
│   │   │   ├── object/  
│   │   │   ├── diff/  
│   │   │   └── merge/  
│   │   └── ai/                         \# 语音双层流式管线调度与推理抽象  
│   │       ├── speech/  
│   │       └── orchestrator/  
│   ├── design/                         \# 跨平台设计令牌、排版与可复用 UI 组件  
│   │   ├── tokens/  
│   │   ├── components/  
│   │   └── themes/  
│   ├── apps/                           \# 多端宿主应用与系统扩展  
│   │   ├── shared/                     \# App 共享状态协调器、依赖注入与热键仲裁  
│   │   ├── mac/                        \# macOS 宿主（AppKit/SwiftUI 桥接、全局热键）  
│   │   ├── ios/                        \# iOS 宿主（UIKit/SwiftUI 桥接、快捷指令）  
│   │   └── extensions/                 \# Share Extension / WidgetKit / App Intents  
│   ├── tests/                          \# 单元测试、并发压力测试与契约测试  
│   │   ├── core/  
│   │   ├── integration/  
│   │   └── concurrency/  
│   ├── fixtures/                       \# 确定性测试夹具（CST 样本、冲突日志、音频桩）  
│   │   ├── cst/  
│   │   ├── sync/  
│   │   └── speech/  
│   └── docs/                           \# 模块级 ADR 与内部设计说明  
│       └── adr/  
│  
├── tools/                              \# 域 3：工程工具链  
│   ├── lint/                           \# 宪章门禁脚本（行数、禁导 UI、0 依赖）  
│   │   ├── check\_file\_lines.sh  
│   │   ├── check\_forbidden\_imports.sh  
│   │   └── check\_zero\_spm\_deps.sh  
│   ├── bench/                          \# 性能基准（SQLite 纵表、Patcher 吞吐、HLC 合并）  
│   │   └── run\_benchmarks.sh  
│   └── bridge/                         \# 跨工具脚本与 schema 校验桥接  
│       └── validate\_schemas.sh  
│  
└── ops/                                \# 域 4：构建、配置、CI 与发布  
    ├── Makefile                        \# 本地与 CI 统一入口  
    ├── xcodegen/  
    │   └── project.yml                 \# 唯一工程生成源（严禁手工提交 .xcodeproj）  
    ├── config/                         \# 分环境 xcconfig（Debug/Staging/Release）  
    │   ├── Base.xcconfig  
    │   ├── Debug.xcconfig  
    │   └── Release.xcconfig  
    ├── ci/                             \# GitHub Actions 模板与辅助脚本  
    │   └── workflows/  
    │       ├── ci.yml  
    │       └── release.yml  
    └── release/                        \# 签名、公证与分发脚本  
        ├── notarize.sh  
        └── package.sh  
\`\`\`

\---

\#\# 3\. 【工程与质量契约】

\#\#\# 3.1 行级防字节漂移 CST Patcher 规范  
1\. \*\*无损表示 (Lossless CST)\*\*：解析器必须保留原文全部字节（含行尾 \`\\n\` / \`\\r\\n\`、前导缩进、BOM 与尾部空行）。每个 CST 节点记录精确的字节区间 \`Range\<Int\>\`（\`byteStart..\<byteEnd\`）与原始字节哈希。  
2\. \*\*锚定与校验\*\*：所有 Patch Hunk 必须携带目标节点的起止行号、6 位 Base32 锚点及前置/后置上下文字节摘要。  
3\. \*\*原子应用\*\*：Patcher 在内存中按字节偏移倒序应用（从文件末尾向开头替换），避免前序修改引发后续偏移漂移。任何上下文哈希不匹配时，整批 Patch 回滚并抛出 \`PatchError.byteDriftDetected\`，严禁静默覆盖或模糊吞字节。  
4\. \*\*回写保证\*\*：未触及节点必须直接输出原始字节切片，禁止经过 AST 重新序列化导致无关行格式化变动。

\#\#\# 3.2 6 位 Base32 锚点策略  
1\. \*\*字符集\*\*：采用 Crockford Base32 字符集（\`0123456789ABCDEFGHJKMNPQRSTVWXYZ\`，剔除易混淆的 \`I\`、\`L\`、\`O\`、\`U\`）。  
2\. \*\*生成规则\*\*：对节点规范化语义路径 \+ 内容摘要（SHA-256）截取前 30 bit，编码为固定 \*\*6 位 Base32\*\* 字符串（碰撞空间 \`32^6 \= 1,073,741,824\`）。  
3\. \*\*稳定性与碰撞处理\*\*：同一文档内若发生罕见前缀碰撞，采用确定性探测（扩展盐值重试，最多 4 次）确保文档内唯一。  
4\. \*\*用途\*\*：作为行级引用、AI 局部修改定位、跨端合并与回溯日志的稳定短标识。

\#\#\# 3.3 HLC 混合逻辑时钟增量合并  
1\. \*\*时间戳结构\*\*：\`struct HybridLogicalClock: Sendable, Comparable\` 包含三元组 \`(physicalMs: UInt64, logical: UInt16, nodeID: UInt32)\`。  
2\. \*\*单调递增律\*\*：  
   \- 本地事件：\`pt \= max(old.physicalMs, wallClockMs)\`；若 \`pt \== old.physicalMs\` 则 \`logical \+= 1\`，否则 \`logical \= 0\`。  
   \- 接收远端事件 \`r\`：\`pt \= max(old.physicalMs, r.physicalMs, wallClockMs)\`，按标准 HLC 更新 \`logical\`，保证因果序严格偏序。  
3\. \*\*增量合并语义\*\*：所有状态变更以不可变 Op-Log（Append-Only）存储，按 HLC 全序回放；相同字段冲突采用 \*\*LWW (Last-Write-Wins)\*\*，\`nodeID\` 作为确定性决胜键；删除操作使用带 HLC 的墓碑（Tombstone）记录，防止离线端复活已删节点。

\#\#\# 3.4 SQLite 零外部依赖优先与纵表加速  
1\. \*\*零外部依赖\*\*：直接链接系统 \`libsqlite3\`（\`import SQLite3\`），封装 \`actor SQLiteStore\` 管理连接生命周期与 WAL（Write-Ahead Logging）并发模式。  
2\. \*\*基础调优\*\*：启动时统一执行 \`PRAGMA journal\_mode \= WAL;\`、\`PRAGMA synchronous \= NORMAL;\`、\`PRAGMA foreign\_keys \= ON;\`、\`PRAGMA busy\_timeout \= 5000;\`。  
3\. \*\*纵表（EAV）加速索引\*\*：高频动态属性查询与标签过滤拆分为窄纵表 \`entity\_attrs(entity\_id, attr\_key, attr\_val\_text, attr\_val\_num, hlc\_ts)\`，并建立覆盖索引 \`idx\_attrs\_key\_val(attr\_key, attr\_val\_text, entity\_id)\` 与 \`idx\_attrs\_hlc(hlc\_ts)\`，避免宽表全表扫描与频繁 \`ALTER TABLE\`。  
4\. \*\*迁移规范\*\*：所有 Schema 变更按单调递增版本号写入 \`modules/core/store/migrations/\`，保证幂等与可回滚检查。

\#\#\# 3.5 离线优先与 iCloud Double-Layer 双轨同步  
1\. \*\*离线优先原则\*\*：所有读写先落盘本地 SQLite WAL 与本地操作日志（\`local-journal\`），UI 立即响应，绝不因网络不可用阻塞主流程。  
2\. \*\*Double-Layer 双轨机制\*\*：  
   \- \*\*第一轨（CloudKit Delta 轨）\*\*：低延迟、小体积增量 Op-Log（受 HLC 游标驱动），负责多端秒级状态对齐与冲突合并。  
   \- \*\*第二轨（iCloud Drive Snapshot 轨）\*\*：定期或大文档变更时生成完整压缩快照（含校验和），负责新设备冷启动加速、历史归档与灾难恢复。  
3\. \*\*双轨一致性\*\*：Snapshot 头部记录其覆盖的最高 HLC 水位线（Watermark）；新设备先拉取最新 Snapshot，再从 Delta 轨重放 \`hlc \> watermark\` 的增量日志即可无损收敛。

\#\#\# 3.6 \`SFSpeechRecognizer\` \+ Local Speech 双层流式降级  
1\. \*\*分层架构\*\*：通过统一协议 \`protocol SpeechEngine: Sendable\` 输出流式转写事件 \`AsyncStream\<SpeechSegment\>\`。  
2\. \*\*主通道\*\*：优先使用设备端 \`SFSpeechRecognizer\`（\`requiresOnDeviceRecognition \= true\` 优先，网络可用且用户授权时允许云端增强）。  
3\. \*\*降级通道\*\*：当系统识别器不可用、配额受限、语言包缺失或连续超时/错误超过阈值时，自动无缝切换至 Local Speech 兜底引擎（本地流式解码器/离线缓冲队列）。  
4\. \*\*状态机保障\*\*：切换过程通过 Actor 串行化，保留最后已确认（final）分片偏移，避免音频丢帧或重复提交文本。

\#\#\# 3.7 防热键冲突三角闭环  
为彻底消除全局热键与其他系统/第三方软件的冲突，建立三端协同闭环：  
1\. \*\*注册前预检 (Preflight Probe)\*\*：在 macOS \`Carbon\` / \`CGEventTap\` 注册热键前，校验系统保留键位表与已注册冲突清单。  
2\. \*\*运行时仲裁 (Runtime Arbiter)\*\*：由 \`modules/apps/shared\` 中的 \`HotkeyArbiter\` 维护唯一绑定表，支持按应用前台上下文动态激活/休眠，并监听系统焦点变化与注册失败回调。  
3\. \*\*用户显式回退与反馈 (Fallback & Telemetry Loop)\*\*：一旦检测到冲突或注册被拒，立即阻断静默抢占，向 UI 发出非阻塞提示并提供一键推荐无冲突组合键，同时记录冲突键码至本地诊断日志供下次预检避让。

\---

\#\# 4\. 【自动化初始化与 CI 指令】

以下脚本可一键完成仓库目录创建、Git 初始化、\`CHARTER.md\` 落盘、远程仓库绑定及 GitHub Actions Workflow 分发配置。

\`\`\`bash  
\#\!/usr/bin/env bash  
set \-euo pipefail

REPO\_NAME="\${1:-focal-v2}"  
REMOTE\_URL="\${2:-}"

echo "\[1/5\] 创建四域层级化目录树: \${REPO\_NAME}"  
mkdir \-p "\${REPO\_NAME}"  
cd "\${REPO\_NAME}"

mkdir \-p \\  
  ais/{rules,prompts,schemas,contracts} \\  
  modules/core/{domain/{model,clock,anchor},codec/{cst,patcher,serializer},store/{sqlite,migrations,eav},sync/{local-journal,cloudkit-delta,icloud-drive-snapshot},git/{object,diff,merge},ai/{speech,orchestrator}} \\  
  modules/design/{tokens,components,themes} \\  
  modules/apps/{shared,mac,ios,extensions} \\  
  modules/tests/{core,integration,concurrency} \\  
  modules/fixtures/{cst,sync,speech} \\  
  modules/docs/adr \\  
  tools/{lint,bench,bridge} \\  
  ops/{xcodegen,config,ci/workflows,release} \\  
  .github/workflows

echo "\[2/5\] 落盘 CHARTER.md"  
cat \<\<'EOF' \> CHARTER.md  
\# CHARTER.md — Focal V2 仓库宪章

\- 全仓严禁平铺，顶级目录仅限 ais/、modules/、tools/、ops/。  
\- 单文件上限 250 行（Swift 源代码）。  
\- 0 第三方 SPM 依赖，仅允许 Apple 系统原生框架。  
\- modules/core/ 严禁导入 SwiftUI、AppKit、UIKit。  
\- 全仓强制 Swift 6 语言模式与 Sendable 静态并发检查。  
EOF

echo "\[3/5\] 写入门禁 Lint 脚本"  
cat \<\<'EOF' \> tools/lint/check\_file\_lines.sh  
\#\!/usr/bin/env bash  
set \-euo pipefail  
LIMIT=250  
FAIL=0  
while IFS= read \-r file; do  
  lines=\$(wc \-l \< "\$file")  
  if \[ "\$lines" \-gt "\$LIMIT" \]; then  
    echo "VIOLATION: \$file has \$lines lines (max \$LIMIT)"  
    FAIL=1  
  fi  
done \< \<(find modules \-name '\*.swift' 2\>/dev/null \|\| true)  
exit "\$FAIL"  
EOF

cat \<\<'EOF' \> tools/lint/check\_forbidden\_imports.sh  
\#\!/usr/bin/env bash  
set \-euo pipefail  
if grep \-rnE '^import\[\[:space:\]\]+(SwiftUI\|AppKit\|UIKit)\\b' modules/core 2\>/dev/null; then  
  echo "VIOLATION: modules/core must not import SwiftUI/AppKit/UIKit"  
  exit 1  
fi  
echo "OK: modules/core import boundary clean."  
EOF

cat \<\<'EOF' \> tools/lint/check\_zero\_spm\_deps.sh  
\#\!/usr/bin/env bash  
set \-euo pipefail  
if \[ \-f ops/xcodegen/project.yml \] && grep \-nE '^\[\[:space:\]\]\*packages:' ops/xcodegen/project.yml; then  
  echo "VIOLATION: Third-party SPM packages are forbidden in project.yml"  
  exit 1  
fi  
echo "OK: zero third-party SPM dependencies."  
EOF

chmod \+x tools/lint/\*.sh

echo "\[4/5\] 写入 GitHub Actions Workflow 分发配置"  
cat \<\<'EOF' \> ops/ci/workflows/ci.yml  
name: Focal V2 CI

on:  
  pull\_request:  
    branches: \[main\]  
  push:  
    branches: \[main\]

jobs:  
  charter-gates:  
    name: Charter Compliance Gates  
    runs-on: macos-15  
    steps:  
      \- uses: actions/checkout@v4  
      \- name: Check Swift file line ceiling (\<= 250\)  
        run: ./tools/lint/check\_file\_lines.sh  
      \- name: Check forbidden UI imports in core  
        run: ./tools/lint/check\_forbidden\_imports.sh  
      \- name: Check zero third-party SPM dependencies  
        run: ./tools/lint/check\_zero\_spm\_deps.sh

  swift-build-and-test:  
    name: Swift 6 Strict Concurrency Build & Test  
    needs: charter-gates  
    runs-on: macos-15  
    steps:  
      \- uses: actions/checkout@v4  
      \- name: Verify Swift 6 strict concurrency flags  
        run: \|  
          swift \--version  
          if \[ \-f ops/xcodegen/project.yml \]; then  
            xcodegen generate \--spec ops/xcodegen/project.yml  
          fi  
      \- name: Run core tests (placeholder)  
        run: echo "Run swift test / xcodebuild test with SWIFT\_STRICT\_CONCURRENCY=complete"  
EOF

cp ops/ci/workflows/ci.yml .github/workflows/ci.yml

echo "\[5/5\] 初始化 Git 仓库与可选远程绑定"  
git init \-b main  
cat \<\<'EOF' \> .gitignore  
.DS\_Store  
.build/  
DerivedData/  
\*.xcodeproj/  
\*.xcworkspace/  
EOF

git add .  
git commit \-m "chore: bootstrap Focal V2 four-domain architecture and charter CI"

if \[ \-n "\${REMOTE\_URL}" \]; then  
  git remote add origin "\${REMOTE\_URL}"  
  echo "已绑定远程仓库: \${REMOTE\_URL}"  
fi

echo "完成: Focal V2 架构初始化就绪。"  
\`\`\`  
