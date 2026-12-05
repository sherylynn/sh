# MCP Debian chroot：WorkBuddy 官方 ARM64 DEB

**2026-12-05 当前权威方案：纯腾讯官方 ARM64 DEB。** 用户明确要求移除自建 GPU 优化及升级后自动重建的行为。官方原版 `/opt/WorkBuddy/workbuddy` 与全部 DEB 资源保持不修改；Electron/GPU 由官方版本自行选择，不强制开启或禁用，不下载或替换 Chromium/Electron。

- 安装 / 升级：`bash ~/sh/win-git/workbuddy-official.sh --install` 或 `--update`，仅下载官方更新 API 返回的 ARM64 DEB、验证 SHA-256 后由 apt 安装。
- `--setup` 可离线撤销旧 GPU 入口，注销 priority 150 alternative、恢复 `/usr/bin/workbuddy` 指向官方 DEB，并清理有明确生成标记的自建运行时。不会清除 `~/.workbuddy`、`~/.config/WorkBuddy` 或测试 HOME。
- 因 MCP 图形会话以 root 运行，普通 `workbuddy` / 桌面快捷方式仍用 `/usr/local/bin/workbuddy-wayland` 作为薄会话适配，最终 exec 官方 `/opt/WorkBuddy/workbuddy`。root 下沿用必要的 `--no-sandbox`，不引入自建 GPU runtime、不修改官方 Electron、不注入 WorkBuddy 专用 preload。该 root 环境不能等同于完整 Chromium sandbox。直接 `/usr/bin/workbuddy` 是官方包原版入口。
- **2026-12-05 新增仅 KGSL 的 GPU raster 防花屏保护：** 官方 5.11.8 在 Android 133 上运行 `gpu_compositing=enabled / rasterization=enabled / WebGL=enabled` 时，XWayland 真窗口截图呈现文字残缺、彩色块；仅增加 Chromium 发行版原生开关 `--disable-gpu-rasterization`，真窗口出现完整 WorkBuddy logo 和登录按钮，同时 `gpu_compositing=enabled / opengl=enabled_on / webgl2=enabled`，只有 `rasterization=disabled_software`。故 `/dev/kgsl-3d0` 存在时，薄启动器默认加该开关；**不**自动改为软件 GPU、不强制 X11、不改变 Firefox 或 Smithay 全局图形设置。关闭保护只用于后续驱动修复 A/B：`WORKBUDDY_RASTER_GUARD=off workbuddy`；需要显式启用时 `=on`，默认 `=auto`；传入自己的 `--disable-gpu`、`--enable-gpu-rasterization` 等开关时不覆盖。
- 自建 GPU 管理器、CDP 验证脚本及安装命令已退役；`--gpu-runtime-install` 与直接调用历史 GPU 安装脚本均明确拒绝。旧 DMG 移植脚本仍为 Legacy，普通 ARM64 Linux 安装和升级均转到官方入口。
- `--diagnose` 检查包信息、真实入口和 `dpkg -V workbuddy`。自动升级不得恢复替换 runtime；使用 `bash win-git/tests/test_workbuddy_official_launcher.sh` 和 `bash win-git/tests/test_workbuddy_legacy_arm64_route.sh` 回归。

## 2026-12-05 WorkBuddy 官方原版 GPU 花屏验证

- 原因在**官方 5.11.8 自带 Electron 的 GPU rasterization 与本机 Mesa 27 / Adreno 830 KGSL 组合**，不是 Firefox ESR 的独立 GPU 配置。真实 `WorkBuddy` X11 窗口在本机同一 Smithay XWayland 场景、相同二进制和隔离 HOME 的 A/B：无参数（GPU raster=enabled）在第 12 和 17 秒均为断裂的 “Work” 字样及彩色大块；同样官方程序只传 `--disable-gpu-rasterization`，第 12、17 秒呈现完整 WorkBuddy 机器人标志、登录按钮，且 WebGL2/GPU 合成真实启动。完全禁 GPU 也显示正常，但会无谓丢失硬件能力，因此**未选用**。
- `--disable-gpu-compositing` 在同场景也能避开花屏，但会关闭更多加速层，故未选用。保持 Native Wayland/XWayland 选择规则不变。
- 验收采用 `/root/newhome/.agent/tasks/NH-20261205-1437/workspace` 中的原包隔离 A/B，以及 `img/workbuddy-artifacts/` 本机截图（`img/` 仅调试不提交）。失败原因不能仅靠 WorkBuddy 的 `LinuxGpuProbe healthy` 判定：错误态它也显示 healthy，需实际窗口像素核对。
- shell 启动器、官方 DEB（`dpkg -V workbuddy` 无差异）、用户资料与已登录进程分别校验；当前 A/B 是隔离 HOME 的启动和登录页，不声称完成真实用户登录/交互回归。

## 历史研究记录（2026-12-01，已退役，不是当前安装方案）

原 Electron 37 Wayland GPU 受 GBM/KGSL buffer export 限制；曾以 Electron 45 做隔离 A/B，GPU compositing/rasterization/WebGL 正常，但该替换方案已按用户要求撤销。旧实现和详细证据可从 Git `3465e95`、`cf62728` 及本文历史版本复查，不要再执行历史命令或恢复自动补丁。

## 2026-12-05 MCP 撤销验证

- 已安装 `workbuddy 5.11.8 arm64`，`dpkg -V workbuddy` 无差异，不需要降级或重装。Debian alternatives 只剩官方 `/opt/WorkBuddy/workbuddy`（100）。实际安装的薄启动器与仓库文件逐字一致。
- 清除 4 份自建 Electron 运行时（current、previous、两个 previous-*），约 6.2 GiB 降至 295 MiB（保留隔离测试 HOME 和日志），移除已安装 GPU 管理器与 CDP checker。保留官方包、用户账号配置和历史下载缓存。
- 新增官方启动/更新回归：四种遗留 GPU 环境模式均执行官方程序，模拟 install/update/setup 不调用 GPU installer，旧 GPU 入口拒绝；Legacy 路由和历史缩放脚本静态检查通过。
- 隔离 HOME 实机启动：`/proc/<pid>/exe` 为 `/opt/WorkBuddy/workbuddy`，持续运行 35 秒并完成官方配置请求（HTTP 200）和内置更新检查（HTTP 204，当前 5.11.8 无更新）。未读取正式用户资料；未获得 CDP 页面观测，不宣称实际画面、登录和用户交互已经验收。
