# MCP Debian chroot：WorkBuddy 官方 ARM64 DEB

状态：官方 DEB 安装正常；2026-12-01 已通过隔离 A/B 实测，**WorkBuddy 原版 Electron 37 (Chromium 138) GPU 失败，替换整套官方 Electron 45.5.0 (Chromium 156) 后 GPU 合成成功**。工作区内保留原版 DEB / 软件回退，未修改 NewHome 合成器。

## 已完成：官方 WorkBuddy 应用 + 新版 Electron GPU runtime

- **替换对象是整套 Electron，不是单个 `libGLESv2.so`、`libEGL.so` 或所谓 Chromium `.so`**。Electron 内含特定 Chromium、V8、Node，跨版本原生模块 ABI 也不同（原 Electron 37 `modules=136`，Electron 45 `modules=150`）；不可盲目替换程序文件并宣称成功。
- Electron 45.5.0 Linux ARM64 官方 zip 在 `https://github.com/electron/electron/releases/download/v45.5.0/SHASUMS256.txt` 的 `electron-v45.5.0-linux-arm64.zip` SHA-256：`f2bd21b4167dbf0d27968347127afa6703161fdb513b1f3c61da5de9289cac0a`。经 `npmmirror.com` 下载后与官方校验值逐字匹配。
- `win-git/workbuddy-electron-gpu.sh --install` 构建隔离运行时，**真实复制** `/opt/WorkBuddy/resources/app.asar`、`app.asar.unpacked`、`runtime` 与其它腾讯官方资源到 `~/tools/workbuddy-electron` 内的 staging；Electron 45 的原生二进制、库及 `default_app.asar` 使用对应 zip。不要用 symlink 代替 `app.asar`：实测 Electron 45 `fs.realpath` 报 `EINVAL ... in app.asar is not a symbolic link`。
- 安装器以独立 HOME / profile 启动完整 WorkBuddy，并通过 `win-git/workbuddy-electron-gpu-check.cjs` 使用 DevTools Protocol 核对**实际主页面 DOM、GPU device、GPU compositing、rasterization、GPU crash count**；失败不得覆盖已安装的可用版本。通过后才切换到 `~/tools/workbuddy-electron/current`；保留旧 runtime 以便回退。
- `win-git/workbuddy-official.sh --gpu-runtime-install` 只更新此 GPU runtime 并配置 desktop/toolsrc，不重装官方 DEB。`--install`/`--update` 在更新官方 DEB 后也会重建并验收兼容 runtime。
- `/usr/local/bin/workbuddy` → `/usr/local/bin/workbuddy-wayland` 是**直接终端入口**（优先于 `/usr/bin`），同时通过 Debian `/usr/bin/workbuddy` alternative（优先级 150，官方原版 100）、`~/.local/share/applications/workbuddy.desktop`、`toolsRC workbuddyrc` 复用同一个启动器。默认 `WORKBUDDY_GPU_MODE=auto`，**与 `hardware` 一样只运行我们的 Electron 45 GPU 版**：启动时核对官方 `app.asar` SHA-256、DEB `Version` 和 Electron 版本，发生变化会调用 `/usr/local/libexec/newhome-workbuddy/workbuddy-electron-gpu.sh --ensure` **加锁自动重建、实际 GPU/GUI 验收后才启动**。失败时明确报错、不静默降级；只能显式 `WORKBUDDY_GPU_MODE=software workbuddy` 手动使用官方原版。升级器两份脚本同时安装到 `/usr/local/libexec/newhome-workbuddy`，不依赖仓库始终位于 `~/sh`。**已运行的旧版本不会被杀掉；关闭旧窗口后下一次启动生效。**
- 主运行环境从 `~/tools/rc/allToolsrc` 加载 Node.js；XFCE 服务的 PATH 可能没有 `node`，GPU 升级器另会从 `~/tools/node/node-v*-linux-arm64/bin/node` 查找。本机 `--ensure` 初次更新 metadata 后正常，重复执行不重新构建。真实升级会重测，新版本不兼容时不会宣称 GPU 验收通过。
- 版本回归测试：`bash ~/sh/win-git/tests/test_workbuddy_official_gpu_launcher.sh`（正常/升级/失败/手动软件四种路由），`bash ~/sh/win-git/tests/test_workbuddy_gpu_package_version.sh`（当前、未来 DEB 版本、变更的 app.asar、旧 Electron 四种元数据），不改动官方包或用户 profile。

### 真实 A/B 结果（相同 MCP / 同一 NewHome Wayland socket / 同一 Mesa 27）

| 验证项 | stock Electron 37.10.3 | stock Electron 45.5.0 |
|---|---|---|
| Chromium | 138.0.7204.251 | 156.0.8078.109 |
| GPU 合成 | `disabled_software` | `enabled` |
| 栅格化 / WebGL | 软件 / 不可用 | `enabled` / `enabled` |
| 实际渲染器 | SwiftShader | `ANGLE (freedreno, Adreno (TM) 830, OpenGL ES 3.2 Mesa 27.0.0-devel)` |
| GPU 崩溃数 | 3 | 0 |

以**完整 WorkBuddy 官方 `app.asar` / ARM64 unpacked 模块**运行在 Electron 45 上，也实测 `gpu_compositing=enabled`、`rasterization=enabled`、`webgl=enabled`、`displayType=ANGLE_OPENGL`、`processCrashCount=0`；GPU 进程实际持有 `/dev/kgsl-3d0` FD，无 SwiftShader 映射。WorkBuddy 主界面加载、DOM 913 元素、112 字可见文本、800×607 截屏成功，Monaco 编辑器初始化完成。`node-pty`、`@lydell/node-pty-linux-arm64`、Koffi、`im_channels_native` 的 `.node` 均已在 Electron 45 下实际加载成功。

**证据边界**：隔离环境无登录账号，未执行真实账号登录、agent 执行、会话续接或长期多窗口性能测试。上述证据足以认定应用主界面与 GPU 呈现路径已打通，不等于 WorkBuddy 的所有业务功能通过验收；官方 Electron 37 仍为软件回退。Root chroot 下仍传 `--no-sandbox`，不能等同于完整 Chromium 安全沙箱。

## 分发与迁移

- 原版是 `win-git/workbuddy-desktop.sh` 通过 macOS DMG + Linux stock Electron 组装的自建移植版，曾位于 `~/tools/workbuddy-desktop`（约 2 GiB）。
- 官方发布通道：`https://copilot.tencent.com/v2/update?platform=workbuddy-linux-arm64-deb`，2026-12-01 实际返回 `5.11.6.44396970`，DEB 的版本字段为 `5.11.6`，架构 `arm64`。
- 官方下载站 `download.codebuddy.cn`，实际文件 `WorkBuddy-linux-arm64-deb-5.11.6.44396970-0f347fd9.deb`，经 SHA-256 验证：`d0785c00574c11914b9102936239d4cd29d5faaed8ec480f78cf33c1d0f2e9fd`。后续不硬编码版本和 hash，均以腾讯官方更新 API 当次返回的数据为准。
- 安装、更新入口：`bash ~/sh/win-git/workbuddy-official.sh --install`（或 `--update`）。本机安装验证：`dpkg-query -W workbuddy` 为 `5.11.6`，官方原版为 `/opt/WorkBuddy/workbuddy`；`/usr/bin/workbuddy` 的 auto alternative 在完成 GPU 安装后指向 NewHome wrapper。可用 `--setup` 单独修复启动器与 `toolsRC/allToolsrc`。
- 新桌面入口 `~/.local/share/applications/workbuddy.desktop` 调用 `/usr/local/bin/workbuddy-wayland`；`~/tools/rc/workbuddyrc` 的 `workbuddy` 别名也指向官方启动器。**不再引用旧移植版 app/start.sh**。
- `--cleanup-legacy` 仅在官方程序与启动器都存在时删除旧 `~/tools/workbuddy-desktop` 和对应的 `~/.cache/workbuddy-desktop` Electron ZIP；保留旧脚本入口配置备份在 `~/tools/cache/workbuddy-official/legacy-config-backup`，并保留 `~/.workbuddy`、`~/.config/WorkBuddy`、`~/tools/workbuddy-desktop-data` 等数据。
- 旧移植脚本 `win-git/workbuddy-desktop.sh` 已标记为 **Legacy**；在 ARM64 Linux 上普通执行（无参或 `--install`）和 `--update`（可带 `--yes`）、`--setup`、`--diagnose`、`--gpu-runtime-install` 全部转到 `workbuddy-official.sh`。`--dmg`、`--electron-zip`、`patch`、旧脚本的 `--uninstall` 等操作默认拒绝，防止旧移植脚本重新覆盖已验证的 GPU 入口或误删除数据。仅手动设置 `WORKBUDDY_ENABLE_LEGACY_DMG=1` 才能进行有风险的历史研究。
- 旧脚本的另一组 Electron GPU 默认参数修改早已存在于本地**未提交工作区**，本次仅提交新增的 Legacy 入口标记与转发逻辑；该组原有修改保持未提交，不进入本次 commit。新安装与自动更新不依赖这些历史修改。

## NewHome / Wayland 显示

- MCP 当前 Debian 13（trixie）aarch64，NewHome Wayland socket：`/run/newhome-compositor/wayland-0`；实际桌面会话已运行。启动器直接调用 **同一个** `/usr/bin/newhome-wayland-run`，显式传 `--ozone-platform=wayland`；不启动另一套 Xorg/Wayland 合成器。
- root chroot 下 Electron 37 和替换后的 Electron 45 都需要 `--no-sandbox` 才能在该环境直接启动；这是该运行态的安全限制，不应视为原生沙箱已启用。
- Mesa KGSL：`glxinfo -B` 实际显示 `freedreno / Adreno (TM) 830 / Accelerated: yes`，Mesa `27.0.0-devel`；`vulkaninfo --summary` 报告 Adreno 830 / Turnip。**这仅证明系统 3D 驱动可用；本次新增的 Electron 45 CDP 实测才构成 WorkBuddy GPU 合成成功证据。**

### 原版 Electron 37 GPU 失败记录（Chrome DevTools Protocol `SystemInfo.getInfo`）

以下为迁移 Electron 45 **之前**，直接运行官方 WorkBuddy Electron 37 的历史对照：

1. `--ozone-platform=wayland` 默认 Mesa KGSL：GPU 进程多次 `gbm_pixmap_wayland.cc: Cannot create bo`、`gbm_wrapper.cc: Failed to get fd for plane`、`Context was lost` 后软件回退。
2. `--use-gl=angle --use-angle=vulkan --enable-features=UseOzonePlatform,Vulkan`（附 GPU buffer 禁用开关）：仍不能稳定硬件合成。
3. `FD_KGSL_ENABLE_DMABUF=1`（Mesa 中已包含该 opt-in，对应 lfdevs 上游 PR #85）：能探测到 Qualcomm / Adreno 830 / Turnip，但 GPU 进程仍因 GBM 导出失败反复重启，最终 `featureStatus.gpu_compositing=disabled_software`、`displayType=ANGLE_SWIFTSHADER`、`glImplementationParts=(gl=egl-angle,angle=swiftshader)`。
4. XWayland/GLX 路径也有 `Failed to export buffer to dma_buf`，未解决 Electron GPU 共享图像问题。
5. 迁移前默认启动器使用 `WORKBUDDY_GPU_MODE=software`、`--disable-gpu`。实机启动官方 GUI 与后台服务正常，`SystemInfo` 的 `processCrashCount=0`；WorkBuddy 软件生成缓冲区交给 NewHome Wayland 桌面。迁移后的默认入口已经改为 `auto`，先尝试已验收 Electron 45 GPU。

### 迁移前：与官方 ChatGPT Linux GPU 路径的同机 A/B 对照（2026-12-01）

使用相同的 MCP chroot、Wayland socket、Mesa `27.0.0-devel`、`MESA_LOADER_DRIVER_OVERRIDE=kgsl`，通过本机 Chromium DevTools Protocol `SystemInfo.getInfo` 验证：

| | 官方 ChatGPT for Linux | 官方 WorkBuddy ARM64 |
|---|---|---|
| Debian 包 | `chatgpt 26.1117.41037` | `workbuddy 5.11.6` |
| Chromium | `158.0.8127.37` | `138.0.7204.251`（Electron `37.10.3`） |
| `gpu_compositing` | `enabled` | `disabled_software` |
| `rasterization` | `enabled` | `disabled_software` |
| `webgl` | `enabled` | `unavailable_software` |
| `glImplementationParts` | `(gl=egl-angle,angle=opengl)` | `(gl=egl-angle,angle=swiftshader)` |
| `glRenderer` | `ANGLE (freedreno, Adreno (TM) 830, OpenGL ES 3.2 Mesa 27.0.0-devel ...)` | ANGLE SwiftShader；少数短暂运行也能枚举 Qualcomm/Turnip，但无法持续运行 |
| `processCrashCount` | `0` | 原生 GPU 模式 `3–6` 次（不同参数组） |

ChatGPT A/B 采用全新测试 profile，**同机真实启动**，不存在复用过期记录或仅以 `glxinfo` 推断成功的情况；实验 profile 和本机 CDP 端口不必暴露到其它设备。它使用 ANGLE OpenGL ES 而非 Vulkan，证明 NewHome Wayland socket 与客户端硬件加速在这台机上可以协同工作。

WorkBuddy 原版还测试了 `--use-gl=angle --use-angle=gl --disable-gpu-memory-buffer-compositor-resources --disable-gpu-memory-buffer-video-frames` + `FD_KGSL_ENABLE_DMABUF=1`，仍然因 `gbm_bo_get_fd`、`CreateSharedImage` 报错、GPU process 重启，回退 SwiftShader。其 Chromium 138 Wayland/GBM buffer export/SharedImage 路径是**主要嫌疑**。现在已用完整官方 WorkBuddy + Electron 45 的隔离实测证明替换整套运行时足以在当前设备上稳定开启 GPU；但这不能仅凭 A/B 推定唯一修复点属于哪一个 Chromium commit。

同机 `wayland-info` 验证 NewHome 的 `zwp_linux_dmabuf_v1` v3 只发布线性 `XB24/XR24/AB24/AR24` 四种格式，保留 `wl_shm` v2。因此并非缺少 GPU DMA-BUF 协议，也未冒充不存在的 v4 DRM feedback；WorkBuddy 失败发生在**客户端 GBM pixmap 分配/FD 导出阶段**，尚未产生有效 DMA-BUF 可供 Smithay 导入。仍需检查 compositor 广告格式与 Chromium 138 的隐式 allocation/usage 之间是否存在协商偏差，但这并不支持“NewHome 合成器整体无法加速”的说法。

**已完成这条路线**：Electron 45 自动选择了与 ChatGPT 一致的 **ANGLE → OpenGL ES → Freedreno/KGSL**，无需修改 NewHome 的 DMA-BUF 广告、Mesa 或官方 `.deb`。后续关注真实账号登录、agent 任务执行、窗口生命周期及长期 GPU 稳定性，不应再把原 Chromium 138 的故障当成当前默认运行时仍存在的故障。

仅用于**原版 Electron 37** 复现的实验参数：`WORKBUDDY_GPU_MODE=kgsl-experimental WORKBUDDY_CDP_PORT=9332 workbuddy`；它仍不应当作为默认。新默认 `auto` 使用 Electron 45，未验证或源文件变化则软件回退。

本次已满足 Chromium `gpu_compositing/rasterization/webgl=enabled`、GPU device=Adreno 830、GPU 进程无崩溃且真实持有 KGSL FD、WorkBuddy 页面 DOM/截图非空的本机验证条件；仍需正常使用场景下长期稳定性及用户业务验收。保留 Electron 37 软件回退，不通过修改 XWayland 绕过问题。

当前用户配置和 Git 未提交修改均保留。该任务没有为 `newhome` 仓库作无关修改。
