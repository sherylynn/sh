# MCP Debian chroot：腾讯官方 WorkBuddy DEB 与独立 GPU 入口

**当前权威模式（2026-12-05）：** 用户命令 workbuddy = 已验收 Electron45 独立 GPU，workbuddy-old = 腾讯原版 ARM64 DEB 纯软件模式。官网 DEB 本体始终原样，更新链可正常 apt 升级；/usr/bin/workbuddy 不替换，仍是腾讯发行版原版。另见 docs/workbuddy-gpu-sidecar.md。

- 官方下载/升级：bash ~/sh/win-git/workbuddy-official.sh --install 或 --update，验证官网元数据 SHA-256 后交 apt 安装。
- GPU 副本显式构建：bash ~/sh/win-git/workbuddy-gpu-runtime.sh --refresh；不能在软件升级过程中偷偷自动重建或强迫登录数据迁移。
- 官方 --setup 和独立 --setup 只维护受控命令链接及桌面/别名。遇到已存在的未知用户命令或非 NewHome 链接拒绝覆盖。
- 默认 workbuddy 与显式 workbuddy-gpu 均调用独立 Electron45 + 官方 app.asar 实体副本，在 NewHome 现有 Wayland/Adreno830/Mesa27 上作 GPU 合成；root 使用所需 --no-sandbox，保留原有场景唯一 owner。
- workbuddy-old 调用原版 /opt/WorkBuddy/workbuddy --disable-gpu --disable-gpu-compositing，强制纯软件。**如果 GPU 版 workbuddy 正在运行，workbuddy-old 会按 /proc/<pid>/exe + argv 核验唯一主进程，TERM 后等待，必要时精确 SIGKILL，再启动官方版，不再要求手动关闭 GPU 窗口。** 如果 GPU 子进程残留或身份不确定则拒绝重叠启动；原版官方已经运行时不重复打开。反向由官方软件版切换 GPU 仍须正常退出官方窗口。已登录用户资料 ~/.workbuddy 和 ~/.config/WorkBuddy 均不删除。
- 因官方 Electron37 目前在 Android KGSL 上 GPU compositing 花屏，历史薄包装 workbuddy-wayland 可独立存在供老版本/官方对照，**不能替代用户已指定 GPU 默认命令**。Firefox ESR 的 GPU 参数与 WorkBuddy 两条运行时无关。
- 未来官方 DEB 如获得 GPU 支持，应明确以原版进程的真实首窗、窗口像素、交互和 GPU renderer A/B 验证，再决定是否退役 Electron45 副本；不能仅凭包升级宣称兼容。
- 启动命令不下载组件；若 sidecar 版本/app.asar 与新官方包不一致，workbuddy 明确报错并提示显式刷新，不偷偷跑原包软件版。

## 2026-12-05 官方 Electron37 花屏诊断

- 同一 WorkBuddy 5.11.8 / Adreno830 / Mesa27 / XWayland 测试，原版 GPU compositing + rasterization 启用时，实际窗口出现标题、图片、文字残缺和彩色块；禁用 rasterization 只能修正隔离登录页，真实用户首页仍花屏。
- 原版独立加 --disable-gpu-compositing 可以显示完整真实主页，但那是软件合成退路，不是原生 GPU 合成已经兼容。
- 更高版本 Electron45 的隔离 GPU 验收通过，见 GPU sidecar 文档。真实用户数据继续保留，不产生第二 Smithay，也不使用系统 GUI 的全局 GPU 禁用开关。
- 原版过期 GPU 管理器已清理；官方 WorkBuddy 5.11.8 包 dpkg -V 无差异，剩余官方登录与正常更新路径保持不变。

## 历史研究记录（2026-12-01，已退役，不是当前安装方案）

原 Electron 37 Wayland GPU 受 GBM/KGSL buffer export 限制；曾以 Electron 45 做隔离 A/B，GPU compositing/rasterization/WebGL 正常，但该替换方案已按用户要求撤销。旧实现和详细证据可从 Git `3465e95`、`cf62728` 及本文历史版本复查，不要再执行历史命令或恢复自动补丁。

## 2026-12-05 MCP 撤销验证

- 已安装 `workbuddy 5.11.8 arm64`，`dpkg -V workbuddy` 无差异，不需要降级或重装。Debian alternatives 只剩官方 `/opt/WorkBuddy/workbuddy`（100）。实际安装的薄启动器与仓库文件逐字一致。
- 清除 4 份自建 Electron 运行时（current、previous、两个 previous-*），约 6.2 GiB 降至 295 MiB（保留隔离测试 HOME 和日志），移除已安装 GPU 管理器与 CDP checker。保留官方包、用户账号配置和历史下载缓存。
- 新增官方启动/更新回归：四种遗留 GPU 环境模式均执行官方程序，模拟 install/update/setup 不调用 GPU installer，旧 GPU 入口拒绝；Legacy 路由和历史缩放脚本静态检查通过。
- 隔离 HOME 实机启动：`/proc/<pid>/exe` 为 `/opt/WorkBuddy/workbuddy`，持续运行 35 秒并完成官方配置请求（HTTP 200）和内置更新检查（HTTP 204，当前 5.11.8 无更新）。未读取正式用户资料；未获得 CDP 页面观测，不宣称实际画面、登录和用户交互已经验收。
