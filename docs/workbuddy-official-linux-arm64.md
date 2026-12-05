# MCP Debian chroot：WorkBuddy 官方 ARM64 DEB

**2026-12-05 当前权威方案：纯腾讯官方 ARM64 DEB。** 用户明确要求移除自建 GPU 优化及升级后自动重建的行为。官方原版 `/opt/WorkBuddy/workbuddy` 与全部 DEB 资源保持不修改；Electron/GPU 由官方版本自行选择，不强制开启或禁用，不下载或替换 Chromium/Electron。

- 安装 / 升级：`bash ~/sh/win-git/workbuddy-official.sh --install` 或 `--update`，仅下载官方更新 API 返回的 ARM64 DEB、验证 SHA-256 后由 apt 安装。
- `--setup` 可离线撤销旧 GPU 入口，注销 priority 150 alternative、恢复 `/usr/bin/workbuddy` 指向官方 DEB，并清理有明确生成标记的自建运行时。不会清除 `~/.workbuddy`、`~/.config/WorkBuddy` 或测试 HOME。
- 因 MCP 图形会话以 root 运行，普通 `workbuddy` / 桌面快捷方式仍用 `/usr/local/bin/workbuddy-wayland` 作为薄会话适配，最终 exec 官方 `/opt/WorkBuddy/workbuddy`。仅在 root 下沿用必要的 `--no-sandbox`，不强制 GPU / ANGLE / Vulkan / Ozone 模式，不注入 WorkBuddy 专用 preload。该 root 环境不能等同于完整 Chromium sandbox。直接 `/usr/bin/workbuddy` 是官方包原版入口。
- 自建 GPU 管理器、CDP 验证脚本及安装命令已退役；`--gpu-runtime-install` 与直接调用历史 GPU 安装脚本均明确拒绝。旧 DMG 移植脚本仍为 Legacy，普通 ARM64 Linux 安装和升级均转到官方入口。
- `--diagnose` 检查包信息、真实入口和 `dpkg -V workbuddy`。自动升级不得恢复替换 runtime；使用 `bash win-git/tests/test_workbuddy_official_launcher.sh` 和 `bash win-git/tests/test_workbuddy_legacy_arm64_route.sh` 回归。

## 历史研究记录（2026-12-01，已退役，不是当前安装方案）

原 Electron 37 Wayland GPU 受 GBM/KGSL buffer export 限制；曾以 Electron 45 做隔离 A/B，GPU compositing/rasterization/WebGL 正常，但该替换方案已按用户要求撤销。旧实现和详细证据可从 Git `3465e95`、`cf62728` 及本文历史版本复查，不要再执行历史命令或恢复自动补丁。

## 2026-12-05 MCP 撤销验证

- 已安装 `workbuddy 5.11.8 arm64`，`dpkg -V workbuddy` 无差异，不需要降级或重装。Debian alternatives 只剩官方 `/opt/WorkBuddy/workbuddy`（100）。实际安装的薄启动器与仓库文件逐字一致。
- 清除 4 份自建 Electron 运行时（current、previous、两个 previous-*），约 6.2 GiB 降至 295 MiB（保留隔离测试 HOME 和日志），移除已安装 GPU 管理器与 CDP checker。保留官方包、用户账号配置和历史下载缓存。
- 新增官方启动/更新回归：四种遗留 GPU 环境模式均执行官方程序，模拟 install/update/setup 不调用 GPU installer，旧 GPU 入口拒绝；Legacy 路由和历史缩放脚本静态检查通过。
- 隔离 HOME 实机启动：`/proc/<pid>/exe` 为 `/opt/WorkBuddy/workbuddy`，持续运行 35 秒并完成官方配置请求（HTTP 200）和内置更新检查（HTTP 204，当前 5.11.8 无更新）。未读取正式用户资料；未获得 CDP 页面观测，不宣称实际画面、登录和用户交互已经验收。
