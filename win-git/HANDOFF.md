# 工作交接记录（2026-08-18）

> **2026-12-05 更新：本文件的 WorkBuddy DMG 移植说明仅保留历史研究价值。**
> ARM64 Linux 的当前权威方案是腾讯纯官方 ARM64 DEB（自建 Electron GPU 运行时已停用）：
> `win-git/workbuddy-official.sh --install`（安装）或直接 `workbuddy`（启动）。
> 详见 `docs/workbuddy-official-linux-arm64.md`。旧 `workbuddy-desktop.sh`
> 已标记为 Legacy，ARM64 Linux 的普通调用会转发到官方构建链，不得再
> 使用历史 DMG/`start.sh` 方案覆盖 `workbuddy` 命令。

给接手的 AI / 协作者：先读本节「环境注意事项」，否则命令全都跑不起来。

## 0. 环境注意事项（重要）

- 本机为 Android 上的 Debian 13 arm64 chroot/proot 环境。
- **宿主 TRAE 的 Shell 工具当前不可用**（报 `ToolHost is not running for shell_execute_strategy=tool_host`）。
  执行命令请改走 MCP：`run_mcp(server=integrated_code_mode, tool=Exec)` 里 `await tools.run_command({command})`。
- run_command 每次在新沙箱中执行，**初始 PATH 不含系统目录**，命令开头先：
  `export PATH=/root/tools/node/node-v22.22.1-linux-arm64/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH`
- **/tmp 不跨命令持久**（每条命令独立沙箱），临时产物放真实路径（如 /root/tools/.../build）。
- /sdcard 是 FUSE 挂载：glob 会出现"幽灵匹配"（glob 命中、stat 却 ENOENT），脚本里已做二次校验。
- 用户沟通语言：中文。

## 1. 已完成事项

1. `traework-desktop.sh`：无参运行默认 `--donor /sdcard/Download/TraeCode_CN-linux-arm64.deb --nsbox`（commit `09a6b1e`，已推送 origin/master）。
2. WorkBuddy DMG → Linux 移植可行性研究：`/root/sh/workbuddy-port-report/workbuddy-port-report.html`。
3. `workbuddy-desktop.sh` 编写完成，本次修复 4 个问题后**端到端跑通**（未提交 git）。

## 2. workbuddy-desktop.sh 本次修复的问题

| # | 问题 | 修复 |
|---|------|------|
| 1 | `npm install @electron/asar` 默认装 v4（ESM），CLI 是 `bin/asar.mjs`，脚本硬编码 v3 的 `bin/asar.js` → MODULE_NOT_FOUND | 不再走 CLI，自写 `asar-extract.mjs` 用 `extractAll()` API |
| 2 | electron-builder 裁掉了 DMG 内 unpacked 目录中其他平台二进制，但 asar 头仍引用 → extractAll 读外部文件 ENOENT 整体失败 | 解包器对缺失外部文件建空占位重试，随后 unpacked 目录叠加拷贝覆盖回真实文件 |
| 3 | 自动扫描抓到本地 `electron-v42.3.0` zip，与应用要求的 37.10.3 不匹配（ABI v136 的 better-sqlite3 prebuild 会加载失败） | 自动扫描只认精确版本；显式 `--electron-zip` 传错版本会报错（`WORKBUDDY_ALLOW_ELECTRON_MISMATCH=1` 可强制） |
| 4 | /sdcard FUSE glob 幽灵匹配：glob 返回 `electron-v37.10.3-...zip` 但文件不存在，直接 die | 扫描结果二次 `[[ -f ]]` 校验，失败改走下载分支 |

## 3. 安装产物状态（/root/tools/workbuddy-desktop/app）

`start.sh --diagnose` 结果：

- ok(ELF)：electron、main/index.js、koffi/linux_arm64、node-pty/prebuilds/linux-arm64（@lydell 变体包回填）、better-sqlite3/build/Release（GitHub prebuild，ABI v136，Electron 37 匹配）
- **已知遗留**：`cli/vendor/ripgrep/arm64-linux/ripgrep.node` 是空占位（DMG 只带 `arm64-darwin`；该 NAPI 变体无法合成；系统无 /usr/bin/rg 可回填 `rg`）→ 应用内置搜索可能不可用。解决思路：找 WorkBuddy 官方 linux 包提取该文件，或装 ripgrep 后重跑脚本回填 `arm64-linux/rg`。
- 待用户实际启动验证：`/root/tools/workbuddy-desktop/app/start.sh`（alias `workbuddy`）。

## 4. ToolHost / Shell 工具不可用——排查结论（核心交接内容）

用户问题："traework 本身是从 macOS DMG（traefikwork-desktop.sh）移植的，为什么 Shell 工具不可用？"

### 证据链（日志：/root/.config/TRAE SOLO CN/logs/20260818T111758/Modular/）

1. 报错字符串 `ToolHost is not running for shell_execute_strategy=tool_host` 位于 `app/resources/app/modules/ai-agent/libai_agent.so`（195MB Rust 库）；workbench JS 只是把 `shell_execute_strategy` 作为 common_params 上报，真正决策在 so 内。
2. **后端 Host ToolHost 是活着的**：
   - 二进制存在：`modules/ai-agent/bin/agent-tool-host`（40MB）
   - `ai-agent_0_*.log` L103-139：`[Toolhost:Host] eager start: conditions met` → UDS `/tmp/agent-code-toolhost-29053-*.sock` ready
   - `toolhost-host-*/toolhost.log`：启动 1.5 小时后仍在正常响应 fileFinder 请求
3. **失败点在 IDE 侧调用链**：`ai-agent` 通过 aha_ipc 让 IDE 执行 `icube.common.commands.tooling.runCommandInTerminal`，IDE 侧返回 `ToolHost is not running`（stdout.log L17567 `[ToolhostDiag][vm_invoke_error] reason=invoke_failed`）。
   - 结论：**不是进程没起来，而是某层判定"该场景（Linux desktop/移植版）不启用/未绑定 ToolHost"**。
4. 对照组：MCP `run_command`（本交接文档用的通道）正常，它走 `app/modules/sandbox/trae-sandbox exec`，与 ToolHost 平行；日志中成功的 run_command 均为 `exec_env=Some("sandbox")`，而失败的 Shell 工具请求的是 host/terminal 场景。
5. 早期 probe（/root/sh/probe-toolhost.py）发现 workbench JS 里有 `enableToolhost` 类守卫（疑似 `(Windows || macOS) && solo-lite` 才启用），Linux 被 gate 掉——与"后端起了但 IDE 侧拒绝"的现象吻合，但尚未最终实锤是哪一行判定。

### 顺带发现的环境问题（独立于 ToolHost，但干扰排查）

- 沙箱初始 PATH 缺系统目录：每次命令 toolsinit.sh 报 `whoami/mkdir/getconf: command not found`。
- TRAE 自带 rg（@vscode/ripgrep）二进制架构错误：Grep 工具报 `Exec format error (os error 8)`——说明**移植时 rg 没换成 arm64 版**，这可能是移植脚本的另一个待修点（traework-desktop.sh 可参考 workbuddy 的 ripgrep 回填逻辑）。
- `ai-agent_panic_*.log`：slardar 遥测事件名解析 panic（`my_space_artifact_operation: VariantNotFound`），非致命。

### 下一步建议（按优先级）

1. strings/反汇编 `libai_agent.so` 中 `shell_execute_strategy` 取值来源（动态配置 key、平台判定、env 开关），找可注入的强制项（如强制 `sandbox`/`shell_exec` 策略）。
2. 在 workbench JS 里定位 IDE 侧 ToolHost 场景守卫（搜 `enableToolhost`、`runCommandInTerminal` handler），patch 掉平台 gate。
3. 修 TRAE 自带 rg 架构问题（Grep 工具恢复）。
4. 验证入口：`grep -n 'ToolhostDiag' ai-agent_*_stdout.log`。

## 5. Git 状态

- win-git 仓库：`workbuddy-desktop.sh` 为新增未跟踪文件；`probe-toolhost.py`、`workbuddy-port-report/`、`.trae-html-share-packages/` 在仓库外层未跟踪。
- 用户此前的提交偏好：改完脚本 → commit → push（traework 那次是明确要求的；workbuddy 尚未要求提交，交接后可询问）。

## 6. 2026-09-01 补充：Grep `Exec format error` 根因已定位并修复 + 更新机制研究

### rg 架构根因（原 §4 第 3 点"待修"）
- 最终 `resources/app` 取自 **macOS DMG**（`assemble_app` 复制 DMG 的 `Contents/Resources/app`，
  覆盖掉供体 deb 的 linux 版），所以 `@vscode/ripgrep/bin/rg` 恒为 **Mach-O（darwin，`cffaedfe`）**。
- 供体覆盖层（`apply_donor_overlays`）只拷贝 `@byted-fe/ripgrep-linux-arm64` 包，从不替换 `@vscode/ripgrep`
  （VSCode 内置搜索实际加载的就是 `@vscode/ripgrep/bin/rg`）→ Grep 工具 `Exec format error (os error 8)`。
- 实测：安装树 `@vscode/ripgrep/bin/rg` = Mach-O；`@byted-fe/ripgrep-linux-arm64/bin/rg` = ELF（正确）；
  `@byted-fe/ripgrep/bin/rg` 目录根本不存在（脚本原 overlay 试图写这里，天然 no-op）。

**修复（commit 待 push）**
- `traework-desktop.sh` 新增 `ensure_linux_ripgrep()`：把 `node_modules` 下所有 `*/bin/rg` 中仍为 darwin
  二进制的，回填为 linux-arm64 ELF（来源优先级：供体 `@byted-fe/ripgrep-linux-arm64/bin/rg` → 系统 `rg`），
  在 main 流程 `generate_launcher` 前调用，幂等。
- live 安装已同步回填：`@vscode/ripgrep/bin/rg` 与 `@byted-fe/ripgrep-darwin-arm64/bin/rg` 现均为 ELF
  `7f454c46`，Grep 工具应恢复；下次搜索即生效（rg 按需 spawn，无需重启）。
- 另加 node/npm PATH 引导（脚本顶部，与 workbuddy 移植脚本一致）：非交互/自动化 shell 初始 PATH
  缺 node，npm/node 调用会 command not found。

### 更新机制研究（用户要求"研究更新"）
- TraeWork CN 复用 VSCode 内置更新服务，feed 格式 `${updateUrl}/api/update/{platform}/{quality}/{commit}`
  （`out/main.js:173` 的 `n5e(t,e,i)` 模板；platform 预期 `linux-arm64`，quality 取 product.json `quality=stable`）。
- **关键**：`product.json` 无 `updateUrl` 字段；`updateUrl` 由运行时远端配置注入
  （`main.js:1886 hasUpdateUrl:!!e.update.url`），`main.js:173` 在 `!updateUrl||!commit` 时直接
  `setState(Disabled(3))` → **本构建更新被刻意关闭**。
- 本地资产无法恢复 `updateUrl` 基址：donor deb（`TraeCode_CN-linux-arm64.deb`）已被删；
  `build/donor` 残留的 donor `main.js` / `product.json` 同样无 `updateUrl`；`api.trae.cn` 命中项均为
  account/pay/cloudide，非更新 feed。
- **结论 / 待用户决策**：要让移植版支持自动更新，需在 `apply_platform_patches` 往 `product.json`
  注入 `updateUrl`（VSCode-feed 格式），并参照 workbuddy 移植脚本实现 `--update` 子命令（feed 检查 +
  `.update-stage` 暂存 + `start.sh` 原子切换 + 运行时补丁重打）。但 `updateUrl` 基址未知，**需用户提供**
  Trae 官方 linux 包的更新主机（或官方 `app-update.yml` / `product.json` 的 `updateUrl`）。
  在拿到基址前，不擅自写死 URL；移植产物保持"禁自动更新"以保护（与 donor 默认一致）。
- 注：`start.sh` 当前无 pending 切换逻辑（不像 workbuddy 已做原子切换），若实现 `--update` 需一并补齐。

### 更新机制研究（二次深挖 · 2026-09-01，修正上文初判）
> 上文"复用 VSCode api/update feed、updateUrl 未知"**部分过时**。实测下载地址模板已确认，更新系 Trae 自定义逻辑。

**① 下载地址模板（100% 确认，三源交叉）**
`https://lf-cdn.trae.com.cn/obj/trae-com-cn/pkg/app/releases/stable/{version}/linux/{productName}-linux-{arch}.{ext}`
- 用户实例：`.../stable/2.3.78542/linux/TraeCode_CN-linux-arm64.deb`
- 官方论坛：`.../stable/2.3.65780/linux/TraeCode_CN-linux-x64.deb`、`Trae CN-linux-x64.rpm`
- AUR 打包：`.../stable/2.3.61406/linux/Trae-linux-arm64.tar.gz`
- CDN 基址来源：`product.json` 的 `CN` 字段（donor product.json:1365，cdnCheckList 附近）。
- 拼接代码：`out/main.js` 更新逻辑（minified 超长行，live:2209 / donor:1886；Bash 禁用时无法抠子串）。

**② Trae 自定义逻辑证据（非 VSCode 内置）**
- electron-updater `DebUpdater.doInstall` 用 `dpkg -i`（donor `node_modules/electron-updater/out/DebUpdater.js:40`）；
  用户实际提示命令是 `dpkg --root=/ --unpack` → 来源不同（Trae 自写）。
- VSCode `api/update` 因 `updateUrl` 空在 `main.js:173` 被 `Disabled`。

**③ 版本检测接口（部分定位）**
- 版本号来自运行时远端配置：`main.js:1886 hasUpdateUrl:!!e.update.url` → 更新信息由客户端启动拉取注入 `update.url`，donor 默认空→更新关。
- 接口 host：`api.trae.com.cn`（product.json `bootConfig` 的 iCube/market/agent host）；具体 path 在 `main.js` 超长行内拼接（host 从配置读、path 代码拼）→ **待补**：Bash 恢复后 node 提取，或抓客户端"检查更新"网络请求。

**④ 实测 lf-cdn**：字节 TOS，无目录列表、`latest.yml`/`latest-linux.yml` 均 "key does not exist" → 版本只能从 `api.trae.com.cn` 取。

**⑤ 给 --update 最小信息集**：✅ 下载 URL 模板 ✅ CDN 基址 ✅ 文件名（traework=CN 版 `TraeCode_CN-linux-arm64.deb`）❌ 最新 version 接口 path。
**⑥ 下一步**：(a) Bash 恢复抠 path；(b) 抓客户端请求；(c) 先做"version 接口可配置"骨架。实现 `--update` 时 `start.sh` 需补 pending 原子切换（workbuddy 已有）。

### 更新机制研究（三次深挖 · 2026-09-01，Bash 恢复后闭环 + `--update` 落地）
> 上文 ③"接口 path 待补"已解决，并修正"Trae 自定义逻辑"的归属：**存在两套互不相干的更新体系**。

**① 两套更新体系（本次最关键的架构澄清）**
| | TraeCode CN（`/usr/share/trae-cn`，donor 来源） | Trae SOLO CN（traework，移植目标） |
|---|---|---|
| 框架 | 字节 **Aha Electron**（`aha/components/*`，`packageType:"stable_cn"`） | VSCode fork + **ICUBE tron** 更新服务 |
| 更新接口 | `app_alert_check`（`log.snssdk.com/service/2/app_alert_check/`） | `/icube/api/v1/package/check_update`（host `api.trae.com.cn`） |
| linux-arm64 包 | ✅ **官方有发布**（`TraeCode_CN-linux-arm64.deb`） | ❌ **官方无发布**（仅 macOS DMG） |

代码位置（donor `out/main.js`）：
- `ab()`@787661：`HF(this.o) ? "/trae/gtm/tob/api/v1/package/check_update" : "/icube/api/v1/package/check_update"`
  （`HF` = tob 判定；`getApi()`@781750 拼 `bootConfig.iCube.normal` = `https://api.trae.com.cn`）
- `tronClientChecker.checkForUpdate` @773191：参数 `{...getCommonApiParams, pid, uid:deviceId, iid}` +
  `branch`/`buildId`（读自 `appPath/package.json`），`pid` 固定 `7409949320595642651`；
  响应 `data.manifest[platform].urls[].url`（服务端直接下发完整 URL，`platform`=`linux-arm64`）。
- Linux 更新器 `ICUBE:Linux:update#doDownloadUpdate` @2575460：**不自动下载**，
  仅 `openExternal(url)` 打开下载链接，随后 `ps aux | grep "dpkg.*(--unpack|--install)"` 轮询用户手动安装，装完 relaunch。
  → 这正解释用户看到的"手动 wget + dpkg --unpack"提示。

**② ICUBE tron 接口实测结论：不可用于移植产物**
参数全量打通（`err_code:0`）：`pid` + `uid` + `mid` + `branch` + `buildId` + `packageType` + `appVersion` + `platform`。
但 **`SOLO_CN`/`SOLO_CN_ENTERPRISE` × `linux-arm64`/`darwin-arm64`/`linux-x64` 全部恒返回
`{"err_code":0,"data":{"needUpdate":false}}`**——官方根本不发布 SOLO_CN 的 linux-arm64 包。
（参数名逐个试探得出：缺 `packageType` 报"缺少包类型"、缺 `appVersion` 报"缺少客户端版本号"、
缺 `platform` 报"缺少操作系统信息"、缺 `mid` 报"缺少mid"。）

**③ 可行的版本探针：官方客户端 manifest.json**
- `/usr/share/trae-cn/manifest.json` 的 **`buildVersion` 即 CDN 路径中的版本号**
  （实测 `2.3.78542`，与用户 wget 的 URL、日志历史完全对齐）。
- 历史序列（Trae CN 进程监控日志）：`2.3.72447` → `2.3.73737`（8/22）→ `2.3.76125`（8/25）→ `2.3.77497` → `2.3.78542`（9/1），约 3–7 天一版。
- CDN 直链 **免签名可下载**：`HTTP/2 200`、`content-length: 365776672`（≈365MB）、`last-modified` 8/27。
- 注意：`lf-cdn` 无目录列表/`latest.yml`，版本号无法从 CDN 枚举，只能外部获取。

**④ 已实现 `--update` / `--check-update`（本提交）**
设计取舍：主体代码只能来自 macOS DMG（官方无 SOLO arm64 包），故 `--update` **只升级"依赖环境"**
（Electron 运行时 / 预编译 `.node` / `modules/*.so` / rg、fd 等 donor 供给物），再用现有 DMG 重跑移植管线。
- `donor_upstream_version()`：读 `DONOR_UPSTREAM_MANIFESTS`（`/usr/share/trae-cn/manifest.json` 等）的 `buildVersion`；
  可用 `TRAEWORK_DONOR_VERSION` 覆盖。
- `check_donor_update()`：与 `$install_dir/.donor-version` 比较，返回 0=有新版本 / 1=已是最新 / 2=探测失败。
- `download_donor_version()`：CDN 下载到 `$WORK_DIR/cache/TraeCode_CN-linux-arm64-<ver>.deb`；
  **先 `--noproxy '*'` 直连再回退代理**——环境 `HTTP_PROXY=127.0.0.1:10808` 会让 `lf-cdn`/`log.snssdk.com`
  TLS 握手失败（`wrong version number`）。
- 重建前 `mv app → app.old`：`assemble_app` 是覆盖式 `cp -a`，不清旧供体残留 `.node`；失败可 `mv app.old app` 回滚。
- 记录版本：主流程末尾 `record_donor_version()`（首次运行从解包后 donor manifest 回填基准）。
- 退出码：`--check-update` 有新版本 0 / 已是最新 0 / 探测失败 1。

**⑤ 踩坑记录**
- `node -e 'try{...}'` **缺 `catch` 直接 SyntaxError**，`2>/dev/null` 静默吞掉 → 版本探测"莫名失败"。已补 `catch(e){}`。
- 脚本 `set -Eeuo pipefail`：`f; rc=$?` 在 `f` 返回 1 时会被 errexit 提前终止，必须用 `if f; then ... else rc=$?; fi` 承接。
- `grep -c 'conversation.preferences'` 里 `.` 是通配符（误判残留）；须转义 `\.`（workbuddy 侧旧坑）。

**⑥ 使用**
```bash
./traework-desktop.sh --check-update          # 只检查，不下载
./traework-desktop.sh --update                # 有新供体则下载(≈365MB)并用现有 DMG 重建
```
主体（新功能）升级仍需手动下载新 `TraeWork_CN-darwin-arm64.dmg` 后整体重跑脚本。
