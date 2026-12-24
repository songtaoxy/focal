# Focal

面向 macOS 15+ 与 iOS 18+ 的 AI 原生 Markdown 待办与多维任务管理系统。

## 唯一权威入口

- 全仓最高架构与产品宪章见 [CHARTER.md](./CHARTER.md)。
- AI 协作路由与归档设计资料索引见 [ais/rules/00-index.md](./ais/rules/00-index.md)。

## 四域目录结构

- `ais/`：AI 协作规则、提示词模板、契约 Schema 与前期设计归档。
- `modules/`：Swift 6 源码包（`core/`、`design/`、`apps/`、`tests/`）。
- `tools/`：静态架构门禁、性能基准与生态桥接脚本。
- `ops/`：XcodeGen 工程描述、xcconfig、Makefile 与 CI 质量门禁。

## 快速校验与构建命令

```bash
make -C ops lint           # 运行四域洁净、250行红线、单向依赖与零外部SPM检查
make -C ops test-core      # 运行 Swift 6 内核单元测试
make -C ops generate       # 通过 XcodeGen 生成工程与共享 schemes 至 ops/.generated/
make -C ops verify         # 串行执行以上全部质量门禁
make -C ops build-mac-clt  # 零 Xcode 编译打包 FocalMac.app（可传 CONFIG=release）
make -C ops build-mac      # 需完整 Xcode：构建 Release 版 FocalMac.app
make -C ops build-ios      # 需完整 Xcode：构建 Release 版 FocaliOS 模拟器包
make -C ops install-cli    # 安装 focal/focalbuild/focalstart/focalstop/focalclean 至 ~/.local/bin
focal                    # 查看状态与命令清单
focalbuild               # 门禁 -> 停止旧进程 -> CLT 编译 -> 启动（支持 -r/--release、--no-open）
focalstart               # 杀掉已有 FocalMac 进程并重启应用（支持 -b/-r/-s）
focalstop                # 优雅停止 FocalMac 进程（3s 超时升级 SIGKILL）
focalclean --dry-run     # 预览分级清理报告与手动待办（去掉 --dry-run 实际清理）
```
