# WorkBuddy：GPU 默认与官方软件备用入口

2026-12-05：用户明确指定 MCP 终端 workbuddy 默认启用已验收的独立 Electron45 GPU 合成，workbuddy-old 使用原版腾讯 DEB 的纯软件渲染。保留 workbuddy-gpu 作为 GPU 同义命令。所有修改限于 NewHome 外层 CLI 路由，不修改 /opt/WorkBuddy 官方包，apt 仍独立更新原版。

## 入口及升级语义

| 用户入口 | 真实后端 |
| --- | --- |
| workbuddy | 默认 GPU：~/tools/workbuddy-gpu/current/electron (Electron 45.5.0)，原版 app.asar 的独立副本，Wayland + Adreno830 GPU 合成 |
| workbuddy-gpu | 与 workbuddy 完全相同的 GPU 入口，可用于明确对照 |
| workbuddy-old | 官方 /opt/WorkBuddy/workbuddy，命令参数 --disable-gpu --disable-gpu-compositing，仅软件渲染 |
| /usr/bin/workbuddy | Debian alternatives 入口，仍指向官方原版，不属于用户默认 PATH /usr/local/bin/workbuddy |

当前 /usr/local/bin/workbuddy 通过受控链接指向 workbuddy-gpu；shell toolsRC/workbuddyrc 也指向相同命令，用户 WorkBuddy Desktop 文件引用 /usr/local/bin/workbuddy %U。GPU 与软件两种进程共享账号/WorkBuddy 单实例锁：**运行 workbuddy-old 时，会识别、结束已经运行的 GPU WorkBuddy 主进程并确认 GPU 相关进程退出，再启动官方纯软件版本，无需先手动关闭 GPU 窗口**。反向从 workbuddy-old 切到 workbuddy，仍需正常退出原版软件窗口；GPU 启动器不会自动结束原版软件进程。

官方升级、--setup 不重新构建 GPU runtime，不写入替换 Electron 的 apt 钩子。独立副本在执行时检查官方包版本、原版与副本 app.asar SHA-256、Electron 版本。升级后如副本过期，workbuddy 明确拒绝启动，需显式执行下方 --refresh 后通过 GPU 和 GUI 验收；workbuddy-old 仍使用新版本官方包。将来官方自带 GPU 若成熟，可将 GPU 后端重新 A/B 后撤销侧载，不提前假定成功。

## workbuddy-old 自动停止 GPU 实例（2026-12-05）

- **触发方式：** 直接在终端执行 workbuddy-old（允许附加普通 WorkBuddy 参数）。目标只限于当前 HOME 中的 ~/tools/workbuddy-gpu/current/electron 的浏览器主进程，必须同时满足 /proc/<pid>/exe 的真实路径和命令行第一个参数；不根据进程名称模糊匹配、不使用 pkill -f 或向整个 process group 发信号。
- **停止顺序：** 在用户 HOME 下的私有 mode-switch 锁序列化；对精确匹配的 GPU 主 PID 发送 SIGTERM，观察整个 GPU Electron 进程集退出。约 6 秒后如果同一个主进程仍占用，再重新验证 exe/argv 才对该 PID 发送 SIGKILL，随后再等待约 4 秒。被复用的 PID、浏览器 renderer/zygote/gpu-process 和独立 Agent 子进程不作为直接杀死目标。
- **失败安全：** 如果任何 GPU 相关进程仍存活，或无法判断目标身份，就明确报错且不启动官方实例；原版 WorkBuddy 已在运行时也不重复启动。GPU 命令与 WorkBuddy 数据目录不被修改，不主动清空登录、任务、Cookie 等资料。
- **验证：** 新增假的 /proc 和 kill 拦截 fixture，覆盖正常 TERM、超时 SIGKILL、目标残留失败、只有 helper 不误杀、无关进程不杀。MCP 原本 GPU 主进程 PID31473 的真实切换验收中，TERM 后 GPU 进程退出，正式软件 WorkBuddy PID23949 带 --disable-gpu --disable-gpu-compositing 启动且创建 X11 窗口，原版 DEB 包校验无变化。验收任务：NH-20261205-1531。

## 安装、验收与手动刷新

在 MCP 的 ~/sh 仓库执行：

    bash ~/sh/win-git/workbuddy-gpu-runtime.sh --install
    bash ~/sh/win-git/workbuddy-gpu-runtime.sh --refresh
    bash ~/sh/win-git/workbuddy-gpu-runtime.sh --diagnose
    bash ~/sh/win-git/workbuddy-official.sh --setup

脚本仅显式安装/刷新独立副本，先验 SHA-256，复制官方 app.asar 与 unpacked 资源但不覆盖原包；Electron45 保留自己的 default_app.asar（避免历史 realpath 问题）。每次临时构建通过独立 HOME 与 CDP 检查应用页面、GPU compositing、renderer 和崩溃情况后才发布。只有一份当前副本，运行期间不更新。官方升级脚本仅维持默认/软件入口与桌面/别名，不自动下载/构建 GPU。

## 2026-12-05 MCP 实测 WorkBuddy 5.11.8

| 证据 | 独立 Electron45 GPU | 官方 Electron37 纯软件 |
| --- | --- | --- |
| Chromium | Chrome/156.0.8078.109 | Chrome/138.0.7204.251 |
| 真实渲染器 | ANGLE / freedreno / Adreno830 / Mesa27 | ANGLE / SwiftShader |
| GPU compositing | enabled | disabled_software |
| Rasterization | enabled | disabled_software |
| WebGL | enabled | unavailable_software |
| GPU process crashes | 0 | 0 |
| WorkBuddy DOM | 页面 complete / 883 元素 | 页面 complete / 872 元素 |

官方可执行文件 SHA-256：dc5286655c1e4c426aa4da715c33a3ae2f4630483eeff0c67281d61bcee53dca。
官方与 GPU 副本 app.asar SHA-256 均为：478c8750c54bb092e75f807701649d03e4cb3af406d0a932aee652e1d9bb5439。

隔离 GUI 与 GPU 验收已完成，不等于已在真实账号下完成全部输入、长期稳定性、视窗呈现。当前官方 Electron37 的 GPU 合成存在花屏：不能把官方原包本身指向 GPU 而称 GPU 可用；workbuddy 使用已验证的较新独立 Electron 运行时。root CHROOT 仍需现有 --no-sandbox 约束，非正式 Chromium 沙箱安全验收。

## 回归保护

sh/win-git/tests/test_workbuddy_sidecar.sh 检查模式路由、默认入口提升、未知用户链接保护、显式 stale 拒绝和单实例互斥；sh/win-git/tests/test_workbuddy_official_launcher.sh 检查官方升级入口不调用 GPU 自动构建；NewHome 任务 NH-20261205-1437 保存真实运行与验收日志。
