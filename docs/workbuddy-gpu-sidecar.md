# WorkBuddy：官方 DEB 与可选 GPU 运行时并存

2026-12-05：根据用户新要求，保留纯官方安装与升级链，同时增加显式选择的独立 Electron 45 运行时。本方案不恢复已退役的自动补丁，也不替换 `/opt/WorkBuddy` 的任何文件。

| 入口 | 实际执行方式 |
|---|---|
| `workbuddy` | 保留现有官方 DEB 启动入口及 KGSL 花屏保护；不改变默认行为 |
| `workbuddy-gpu` | `~/tools/workbuddy-gpu/current/electron`，Electron 45.5.0、原版 WorkBuddy 资源的独立副本、Wayland GPU 加速 |
| `workbuddy-old` | `/opt/WorkBuddy/workbuddy --disable-gpu --disable-gpu-compositing`，强制软件渲染 |

GPU 与软件模式切换前正常退出既有 WorkBuddy，避免 Electron 单实例机制把请求转发给另一种运行模式。新入口不会主动结束已登录进程。官方应用继续正常更新；GPU 入口只做版本及原版/副本 `app.asar` 哈希检查。更新后若独立副本过期，明确报错，不自动下载、修改官方包或重建。

显式安装或更新独立 GPU 副本：

```bash
bash ~/sh/win-git/workbuddy-gpu-runtime.sh --install
bash ~/sh/win-git/workbuddy-gpu-runtime.sh --refresh
bash ~/sh/win-git/workbuddy-gpu-runtime.sh --diagnose
```

独立副本不直接使用符号链接指向官方 `app.asar`，避免历史 Electron `fs.realpath` 错误；保留腾讯原版 `app.asar`、unpacked 模块与 runtime 的真实副本，独立 Electron 保留自己的 `default_app.asar`。显式构建时校验 Electron 压缩包 SHA-256、原版/副本 app.asar SHA-256、包版本和 Electron 版本，并在隔离 HOME/profile 中验证真实应用页面及 GPU，成功才发布；已有独立运行时在运行时拒绝刷新。只保留一份已发布副本。原版官方更新脚本、包管理 alternatives、默认桌面入口和自动更新逻辑均不变。

## MCP 实测（WorkBuddy 5.11.8 ARM64）

| 指标 | 独立 GPU | 原版纯软件 |
|---|---|---|
| Chromium | 156.0.8078.109 | 138.0.7204.251 |
| 实际渲染设备 | ANGLE / Adreno 830 / Mesa 27 | ANGLE / SwiftShader |
| GPU compositing | enabled | disabled_software |
| rasterization | enabled | disabled_software |
| WebGL | enabled | unavailable_software |
| GPU process crash count | 0 | 0 |
| 实际 WorkBuddy 页面 DOM | complete / 883 元素 | complete / 872 元素 |

原版程序 SHA-256：`dc5286655c1e4c426aa4da715c33a3ae2f4630483eeff0c67281d61bcee53dca`；原版/独立副本 app.asar SHA-256 一致：`478c8750c54bb092e75f807701649d03e4cb3af406d0a932aee652e1d9bb5439`。独立副本约 1.5 GiB。两条隔离运行验证均通过；`win-git/tests/test_workbuddy_sidecar.sh` 验证模式路由、过期拒绝、现有会话保护及无官方升级钩子。测试不读取正式账号资料、不关闭现有窗口；真实登录后 GPU 窗口像素、长期稳定性和用户交互仍待验收。root chroot 沿用原有 `--no-sandbox` 约束。
