明白，既然文件无法自动打包，我直接把整个工程的四域目录结构，以及 Batch 0 初始化核心文件的完整源码全部贴在这里，你可以直接复制落盘。

### 一、严格四域目录结构

```text
focal/
├── ais/                # 宪章与工程规范
│   ├── rules/
│   ├── prompts/
│   ├── schemas/
│   └── contracts/
├── modules/            # 核心业务域
│   ├── core/           # 裸金属核心
│   │   ├── domain/     # 纯净领域模型
│   │   ├── codec/      # 无损编解码解析
│   │   ├── store/      # 原生本地存储
│   │   ├── sync/       # 多端混合同步总线
│   │   ├── git/        # Git 逻辑时钟与提交
│   │   └── ai/         # 终端 AI 执行上下文
│   ├── design/         # 美学系统与交互原语
│   └── apps/           # 双端宿主应用壳体
│       ├── shared/     # 公用宿主逻辑
│       ├── mac/        # macOS AppKit 三栏与工作台
│       ├── ios/        # iOS UIKit 拇指热区与剪贴板
│       └── extensions/ # 系统扩展
├── tools/              # 工程效能工具
│   ├── lint/           # 静态门禁与架构检查
│   ├── bench/          # 性能基准测试
│   └── bridge/         # 跨语言接口生成
└── ops/                # 运维与构建工程
    ├── xcodegen/       # 工程结构配置
    │   └── project.yml
    ├── config/         # 签名与权限配置
    ├── ci/             # GitHub Actions 流水线
    └── release/        # 打包发布脚本
```

### 二、Batch 0 核心初始化源码

#### 1. `CHARTER.md`（最高纲领）

```markdown
# Focal V2.0 权威纲领与工程宪章

## 1. 物理架构与零平铺治理
- 全仓严禁平铺，必须严格划分为 ais、modules、tools、ops 四域。
- 单个源码文件严禁超过 250 行。

## 2. 裸金属性能预算
- 禁止引入任何第三方网络 SPM 依赖。
- 严禁在底层模型（core/）中 import SwiftUI、AppKit 或 UIKit。

## 3. 并发与质量安全
- 全面强制 Swift 6 Sendable 静态并发检查。
```

#### 2. `tools/lint/verify_architecture.py`（自动化门禁脚本）

```python
import os
import sys

# 强制域约束规则
DOMAINS = {"ais", "modules", "tools", "ops"}
MAX_LINES = 250

def check_architecture():
    root = "."
    violations = 0

    # 1. 检查根目录平铺情况
    top_level = set(os.listdir(root))
    extra_dirs = top_level - DOMAINS - {".git", ".github", ".gitignore", "README.md"}
    for item in extra_dirs:
        if os.path.isdir(item):
            print(f"[Violation] Root directory contains flat module: {item}")
            violations += 1

    # 2. 检查单文件 250 行上限
    for dirpath, dirnames, filenames in os.walk(root):
        for f in filenames:
            if f.endswith(".swift"):
                filepath = os.path.join(dirpath, f)
                with open(filepath, "r", encoding="utf-8") as file:
                    lines = file.readlines()
                    if len(lines) > MAX_LINES:
                        print(f"[Violation] {filepath} exceeds {MAX_LINES} lines ({len(lines)} lines)")
                        violations += 1

    if violations > 0:
        print(f"\nArchitecture check failed with {violations} violations.")
        sys.exit(1)
    print("Architecture check passed.")

if __name__ == "__main__":
    check_architecture()
```

#### 3. `ops/xcodegen/project.yml`（工程结构定义）

```yaml
name: Focal
options:
  bundleIdPrefix: com.focal.core
  deploymentTarget:
    iOS: "17.0"
    macOS: "14.0"

targets:
  FocalCore:
    type: framework
    sources: [modules/core]
    settings:
      OTHER_SWIFT_FLAGS: "-strict-concurrency=complete"

  FocalDesign:
    type: framework
    sources: [modules/design]
    dependencies:
      - target: FocalCore

  FocalMac:
    type: bundle.application
    platform: macOS
    sources: [modules/apps/mac, modules/apps/shared]
    dependencies:
      - target: FocalDesign

  FocaliOS:
    type: bundle.application
    platform: iOS
    sources: [modules/apps/ios, modules/apps/shared]
    dependencies:
      - target: FocalDesign
```

#### 4. `modules/Package.swift`（模块包管理）

```swift
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Focal",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "FocalCore", targets: ["FocalCore"]),
        .library(name: "FocalDesign", targets: ["FocalDesign"]),
    ],
    targets: [
        .target(name: "FocalCore", path: "modules/core"),
        .target(name: "FocalDesign", dependencies: ["FocalCore"], path: "modules/design"),
        .testTarget(name: "FocalCoreTests", dependencies: ["FocalCore"], path: "modules/tests"),
    ],
    swiftLanguageModes: [.v6]
)
```

#### 5. `ops/Makefile`（本地工程操作与CI入口）

```makefile
.PHONY: lint test-core build-all

lint:
	python3 tools/lint/verify_architecture.py

test-core:
	swift test --filter FocalCoreTests

build-all: lint
	xcodegen generate
	xcodebuild build -scheme FocalMac -destination 'platform=macOS'
	xcodebuild build -scheme FocaliOS -destination 'generic/platform=iOS'
```

你现在可以在本地直接创建对应的目录，把这批配置代码写进去，接着就能跑通 Batch 0 基建。我随时准备着为你输出下一批具体的内核代码。