# WorkBuddy：GPU 默认与官方软件备用入口

2026-12-05：用户明确指定 MCP 终端 workbuddy 默认启用已验收的独立 Electron45 GPU 合成，workbuddy-old 使用原版腾讯 DEB 的纯软件渲染。保留 workbuddy-gpu 作为 GPU 同义命令。所有修改限于 NewHome 外层 CLI 路由，不修改 /opt/WorkBuddy 官方包，apt 仍独立更新原版。

## 入口及升级语义

| 用户入口 | 真实后端 |
| --- | --- |
| workbuddy | 默认 GPU：~/tools/workbuddy-gpu/current/electron (Electron 45.5.0)，原版 app.asar 的独立副本，Wayland + Adreno830 GPU 合成 |
| workbuddy-gpu | 与 workbuddy 完全相同的 GPU 入口，可用于明确对照 |
| workbuddy-old | 官方 /opt/WorkBuddy/workbuddy，命令参数 --disable-gpu --disable-gpu-compositing，仅软件渲染 |
| /usr/bin/workbuddy | Debian alternatives 入口，仍指向官方原版，不属于用户默认 PATH /usr/local/bin/workbuddy |

当前 /usr/local/bin/workbuddy 通过受控链接指向 workbuddy-gpu；shell toolsRC/workbuddyrc 也指向相同命令，用户 WorkBuddy Desktop 文件引用 /usr/local/bin/workbuddy %U。GPU 与软件两种进程共享账号/WorkBuddy 单实例锁：切换前要正常退出另一模式，避免一次新命令只是聚焦旧窗口。两种命令都不会主动停止用户已有进程。

官方升级、--setup 不重新构建 GPU runtime，不写入替换 Electron 的 apt 钩子。独立副本在执行时检查官方包版本、原版与副本 app.asar SHA-256、Electron 版本。升级后如副本过期，workbuddy 明确拒绝启动，需显式执行下方 --refresh 后通过 GPU 和 GUI 验收；workbuddy-old 仍使用新版本官方包。将来官方自带 GPU 若成熟，可将 GPU 后端重新 A/B 后撤销侧载，不提前假定成功。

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
