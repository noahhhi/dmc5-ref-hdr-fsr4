# DMC5 REFramework · HDR + FSR4

## v1.1.0 — FSR4 lens-flare stabilization

The native VS patch aligns lens-flare occlusion queries with the **current** FSR4 jitter phase. The game's flare VS uses an unjittered VP while sampling depth rasterized with jitter; a solar occlusion tap at a sharp building edge could therefore change sharply between phases. The patch keeps FSR jitter and the lens flare, uses 16 ring samples when the original count is nonzero, and averages four linear-comparison depth taps at ±1 pixel. The earlier jitter-disabled projection-history correction is retained.

- `LensFlareStabilizer_Enabled=true` in `re2_fw_config.txt` (default enabled); the independent checkbox is under **HDR Tone Curve** in REF.
- Only the three exact known flare VS signatures are patched, with eight prebuilt phase variants each. No runtime shader compilation, scan modes, control JSON, or Lua override is used.
- Unsupported/non-FSR4 rendering, jitter disabled, unknown phase, non-native depth/output dimensions, or custom jitter scales use the original flare PSO.
- **Known issue:** slight residual flicker can remain. Denser occlusion sampling can make partially occluded flares dimmer. This is a mitigation, not a claim of complete temporal stability.
- Installers resolve the latest release and verify its published SHA256SUMS before installing. Existing per-file backup/uninstall behavior is unchanged.
- To disable only this feature, exit the game and set the option to `false`, or use the checkbox. Remove any old experimental `dmc5_lensflare_stability.lua` autorun; it is not part of this release.


针对 **Devil May Cry 5 / Steam AppID 601150** 的 REFramework 定制版。纯 REF `dinput8.dll`，不需要 ReShade 或 OptiScaler。非 Capcom、AMD、NVIDIA 或 Intel 官方项目。

> **已验证渲染平台：Steam Deck OLED、SteamOS、Proton 11、HDR 开启。Windows 未实测。** 安装脚本的假目录测试不等于 Windows 游戏兼容性验证。
> **AMD 驱动 DLL 不随包分发，但安装器可以帮你取得。** 交互菜单默认勾选 DirectFSR4 必需的 AMD 组件；先检测并复用本机兼容文件，没有才在你确认 EULA 后下载约 **43 MiB**。DLSS / XeSS 默认不勾选。安装器不修改 Steam 启动参数。

## 三步上手

### 1. 退出游戏，复制一键安装命令

Steam Deck 桌面模式 / Linux 终端：

```bash
curl -fsSL https://raw.githubusercontent.com/noahhhi/dmc5-ref-hdr-fsr4/main/install.sh | bash
```

Windows PowerShell：

```powershell
irm https://raw.githubusercontent.com/noahhhi/dmc5-ref-hdr-fsr4/main/install.ps1 | iex
```

先阅读脚本再运行。安装器自动找游戏 → 检查已有 AMD 文件 → 显示简短组件菜单。一般保留默认的 **AMD FSR4** 即可；确认 AMD 许可后完成下载和安装。Windows 若没有兼容 AMD 文件，下载步骤需要已有的 **Python 3.8+（含 lzma）**；不会替你安装 Python。仅安装核心、DLSS/XeSS，或复用本机 AMD 文件时，Windows 不需要 Python。

### 2. 设置 Steam 启动参数

Steam → DMC5 属性 → 通用 → 启动选项。Steam Deck / Linux 默认 Lite，直接复制：

```text
WINEDLLOVERRIDES="dxgi=n,b;amdxc64=n,b" %COMMAND%
```

**Windows 无需填写这一行，启动选项可留空。** Full 模型、兼容性 override 见后文；不要把 Linux 参数粘到 Windows。

### 3. 进游戏，按 Insert

新配置默认 **TemporalUpscaler → Direct FSR4 + Native AA**；已有配置会保留。HDR Tone Curve 默认 Balanced-Gentle。要切换 DLSS/XeSS：关闭 Direct FSR4 → 重启游戏 → Upscale Type。**这两种旧后端还需要自行提供兼容的 PDPerfPlugin.dll；只下载 NVIDIA/Intel DLL 并不能绕过这个依赖。**

卸载时运行安装命令并加 `--uninstall` / `-Uninstall`，或复制安装结束显示的卸载命令。脚本恢复最近一次备份，不删除存档。


## 功能

- **DirectFSR4 / Native AA（1:1）**：通过 FidelityFX API 在游戏 PostEffect 和 UI **之前**执行（PrePostEffect），UI 不被重采样。新配置默认 DirectFSR4 + Native AA；旧 `re2_fw_config.txt` 的选择不被覆盖。
- **HDR 色调曲线**：移植 RenoDX 的 DMC5 shader，通过 PSO 替换实现，不依赖 ReShade。提供 Default / Balanced / **Balanced-Gentle（默认）** / Gentle。
- **Gameplay Motion Blur**：战斗动态模糊，可在 REF 菜单独立开关。
- **jitter 修复**：不再向引擎标记 `jitter_disable` 的 SceneInfo 添加 jitter，修正光照抖动。
- mip bias、ring slot 回收和其他修复；完整代码差异见 `patches/`。
- **保留 DLSS、XeSS 和旧 FSR 路径**，未删减算法枚举。缺失 DLL 或硬件不支持的选项不会列入可用列表；后端缺失时提示并保留游戏自身渲染。DirectFSR4 不依赖 PDPerfPlugin。
- FSR 原生分辨率显示 **Native AA**；DLSS 显示 **DLAA**；XeSS 显示 **Native AA**（Intel API 对应 `XESS_QUALITY_SETTING_AA`，1.0 倍）。这只是 UI 文案，`UseNativeResolution` 配置键与枚举数值未改。

## 要求与文件布局

- 64 位 DMC5、DirectX 12。HDR 曲线须在游戏和系统 HDR 开启时使用。
- Linux 安装器需要 bash、curl、Python 3.8+；不需要 root，不改 Steam 系统配置。覆盖普通 Steam、额外库、Flatpak Steam。
- Windows 安装器兼容 PowerShell 5.1 / 7 语法，不需要管理员；在 Linux pwsh 7 上已进行模拟文件操作测试，Windows 5.1 运行时仍未实机验证。
- 安装前退出游戏。不要与其他注入器盲目叠加。检测到 `dxgi.dll` / OptiScaler 时会警告；交互安装可选择移入备份；默认回答为不移动，非交互模式也不会移动，除非显式指定。

包内文件安装在 `DevilMayCry5.exe` 同一目录：

```text
dinput8.dll
amd_fidelityfx_dx12.dll                 # 官方 SDK loader，沿用已有加载名称
amd_fidelityfx_upscaler_dx12.dll
amdxc64.dll                            # 未修改的 FSR4Injector LGPL shim
reframework/hdr_tone_curve.ini
LICENSES/                              # 许可证、NOTICE、shim 完整源码
README_INSTALL.txt
SHA256SUMS
```

不包含：`amdxcffx64.dll`、`amd_fidelityfx_framegeneration_dx12.dll`、`amd_fidelityfx_vk.dll`、`PDPerfPlugin.dll`、`nvngx_dlss.dll`、XeSS DLL、游戏文件、存档、用户配置或截图。DirectFSR4 代码只调用 loader/upscaler，不创建 frame generation 或 Vulkan 上下文，因此不需要后两种 AMD 库。

### AMD 组件：安装器获取或手动提供

参考 [FSR4Injector 官方说明](https://github.com/Rayekkk/FSR4Injector) 与 [AMD 驱动下载](https://www.amd.com/en/support/download/drivers.html)，遵守 [AMD Software EULA](https://www.amd.com/en/legal/eula/amd-software-eula.html)。可在安装器菜单勾选 AMD，或将合法获取的 `amdxcffx64.dll` 放在游戏根目录。本版本核实的组合是 AMD Adrenalin **26.10.1**、FidelityFX 驱动组件 **2.4.0.4370 / FSR 4.1.2**，SHA256：

```text
c33a287f3048bf02311cae430b6a977500b94ca7b315cd7bff751e6b03e483e3
```

安装器直接调用 FSR4Injector 固定 commit 的原样下载模块，只支持上面的 SHA；不会改用 4.1.1，也不会自动追随未验证的新驱动。它自己也不再分发该驱动 DLL。不要从不明 DLL 下载站获取。非 RDNA4 GPU 依赖 shim 与该驱动 DLL；不保证所有旧 AMD、Intel 或 NVIDIA GPU 能运行。所附 shim 来自 Proton 项目路线，Windows 原生硬件兼容性未验证。

## 一键安装

脚本默认解析最新正式 Release 的 SHA256SUMS，再下载其中指定版本的 ZIP 并核对 SHA256，解包后再校验全部文件。curl 管道是在执行远程脚本，请先审查脚本；更审慎的方式是先保存再执行。

### Linux / Steam Deck

```bash
curl -fsSL https://raw.githubusercontent.com/noahhhi/dmc5-ref-hdr-fsr4/main/install.sh | bash
```

手动指定游戏目录、预演或打印 Full 模型参数：

```bash
curl -fsSL https://raw.githubusercontent.com/noahhhi/dmc5-ref-hdr-fsr4/main/install.sh | bash -s -- --game-dir "$HOME/.local/share/Steam/steamapps/common/Devil May Cry 5" --dry-run
curl -fsSL https://raw.githubusercontent.com/noahhhi/dmc5-ref-hdr-fsr4/main/install.sh | bash -s -- --full
```

`--full` **仅改变安装结束时打印的建议**，不会修改配置、模型、环境变量或启动参数。

### Windows PowerShell

```powershell
irm https://raw.githubusercontent.com/noahhhi/dmc5-ref-hdr-fsr4/main/install.ps1 | iex
```

或先下载（此方式方便检查、传参）：

```powershell
curl.exe -fL https://raw.githubusercontent.com/noahhhi/dmc5-ref-hdr-fsr4/main/install.ps1 -o install.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1
# 可选预演
powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -GameDir 'D:\SteamLibrary\steamapps\common\Devil May Cry 5' -DryRun
```

`-NonInteractive` 不提问、不移动冲突文件；`-MoveConflicts` / Linux `--move-conflicts` 是明确授权把检测到的注入器移入备份。

## 可选组件与无人值守安装

交互模式下：AMD 默认勾选（DirectFSR4 依赖它），DLSS/XeSS 默认不勾选。Linux 有 whiptail/dialog 时用勾选菜单，否则用编号；Windows 使用相同的编号选择。已有精确匹配的 AMD 文件直接复制，不重复下载或要求再次确认下载许可。**非交互模式默认不选择任何可选组件**；可用下列参数明确指定：

| Linux | PowerShell | 作用 |
|---|---|---|
| `--with-amd-fsr4` | `-WithAmdFsr4` | 获取已验证的 AMD FSR4 4.1.2 |
| `--with-dlss` | `-WithDlss` | 获取 NVIDIA DLSS 单 DLL |
| `--with-xess` | `-WithXess` | 获取 Intel XeSS 单 DLL |
| `--with-all` | `-WithAll` | 选择上面三项，不包含 PDPerfPlugin |
| `--accept-eula` | `-AcceptEula` | 明确接受所有所选组件的厂商许可 |
| `--accept-amd-eula` | `-AcceptAmdEula` | 单独接受 AMD EULA |
| `--accept-dlss-license` | `-AcceptDlssLicense` | 单独接受 NVIDIA 许可 |
| `--accept-xess-license` | `-AcceptXessLicense` | 单独接受 Intel 许可 |
| `--non-interactive` | `-NonInteractive` | 不提问；无明确许可确认时拒绝下载 |
| `--component-source official\|swapper` | `-ComponentSource official\|swapper` | NVIDIA/Intel 来源，默认官方 |
| `--dlss-tag TAG` / `--xess-tag TAG` | `-DlssTag TAG` / `-XessTag TAG` | 官方 tag，或 Swapper 中的完整版本；默认 latest |

请先阅读 [AMD EULA](https://www.amd.com/en/legal/eula/amd-software-eula.html)、[NVIDIA 许可](https://github.com/NVIDIA/DLSS/blob/main/LICENSE.txt)、[Intel 许可](https://github.com/intel/xess/blob/main/LICENSE.txt)。**只有同意这些许可时才使用接受参数**。`--accept-eula` 只是合并所选厂商的确认，并不改变许可条款。

Deck / Linux，一条命令选择全部并明确接受许可：

```bash
curl -fsSL https://raw.githubusercontent.com/noahhhi/dmc5-ref-hdr-fsr4/main/install.sh | bash -s -- --with-all --accept-eula --non-interactive
```

Windows 对等命令：

```powershell
& ([scriptblock]::Create((irm 'https://raw.githubusercontent.com/noahhhi/dmc5-ref-hdr-fsr4/main/install.ps1'))) -WithAll -AcceptEula -NonInteractive
```

可加 `--dry-run` / `-DryRun` 预演；预演不下载可选 DLL、不接受许可、不改游戏文件。选择组件不会修改游戏内后端或覆盖现有配置。成功取得的 DLL 与核心文件进入**同一个**备份/回滚事务；备份记录来源 URL、来源版本、SHA256、下载量及校验信息。卸载恢复原 DLL，或删除此前不存在的新增文件。

### 下载来源与安全边界（技术细节）

- **AMD**：先检测游戏目录；Linux 也检查本游戏 Proton 前缀的 system32。Windows 额外检查 System32 / Sysnative、系统盘 AMD 解包目录、Program Files 下的 AMD 安装目录，**不扫描整个磁盘**。只接受 c33a… 的 85,684,104 字节文件。否则直接复用 `tools/fsr4_dll.py`，来自 [FSR4Injector 固定 commit](https://github.com/Rayekkk/FSR4Injector/blob/f218a59185f8e48db6670d0e56313b265ce0a3bf/fsr4_dll.py)，BSD-3-Clause，源码未修改，模块 SHA256 `39b73f0e9e77007d5c7d06a6f625a24b13f852ce2ce8fd05390ae63c553f33ca`。该模块从 AMD 官方 Adrenalin 26.10.1 的 1,782,243,424 字节驱动包按固定配方读取一段并解码；实测网络读取 **45,088,768 字节（43 MiB）**，只保留 85,684,104 字节（约82 MiB）DLL，**不下载完整驱动、不运行驱动安装器**。调用方只做输入校验、进度计数和事务封装，没有重写 Range 解码器。
- **NVIDIA / Intel 默认官方**：[NVIDIA/DLSS](https://github.com/NVIDIA/DLSS) 的 `lib/Windows_x86_64/rel/nvngx_dlss.dll`、[intel/xess](https://github.com/intel/xess) 的 `bin/libxess.dll`。latest 解析为发布 tag，再固定到 commit；下载后核对 Git blob SHA1，另记录 SHA256。来源 SDK tag 不一定等于 DLL 内部文件版本。不下载 FG、DX11 或 XeLL 文件，不宣称任意最新版本均兼容旧 PD 后端。
- **可选 DLSS Swapper 历史版本**：只读取 [正式维护的清单](https://github.com/beeradmoore/dlss-swapper-manifest-builder)，限制到其正式下载域名和 `beeradmoore/dlss-archive`；同时检查 ZIP 和 DLL 的大小、MD5，再记录 SHA256。MD5 仅用于清单完整性检查，不是密码学来源认证。**不读 issue 附件，不用随机 DLL 站点。** Windows 用户也可以直接使用 [DLSS Swapper](https://github.com/beeradmoore/dlss-swapper) 管理版本；本项目不控制它的行为，请遵守厂商许可。
- **签名**：Windows 必须通过 `Get-AuthenticodeSignature`，且签名者组织是 NVIDIA Corporation / Intel Corporation；Linux 装有 osslsigncode 时必须通过证书链/时间戳校验及相同厂商检查。Fedora 使用系统专用 object-signing CA 库，不下载新根证书、不关闭校验。没有 osslsigncode 时会明确提示只能进行 HTTPS/文件哈希校验。WSL 用户级 osslsigncode 2.12 实测两家官方 DLL 均通过，包括 Intel 已过期签名证书的有效历史时间戳；这不等于 Windows 实机测试。
- **辅助脚本**：作为 ZIP 的 `TOOLS/` 文件，先验证固定 ZIP SHA256 和全部文件哈希再调用；不执行未校验的远程代码。TOOLS 不安装进游戏目录，安装后的 SHA256SUMS 根据实际文件名（包括 `.new` 模板）生成。
- **GitHub 限流**：等待后重试，或在当前 shell 设置 `GITHUB_TOKEN`。凭据只发送给 `api.github.com`，跨域重定向移除，不打印、不写入备份；不要把 token 放进 URL。

### 常见问题

**为什么不直接把 amdxcffx64.dll 放进 ZIP？** 它是 AMD 驱动组件，SDK 的二进制再分发授权不自动覆盖它。安装器只在你的机器上、经确认后从 AMD 获取；本项目 Release 不再分发该 DLL。

**为什么不能换成社区提供的 4.1.1？** 随包 shim 的模型 hook 针对 `2.4.0.4370 / FSR4.1.2`。当前 proton-upscalers 清单的 4.0.0/4.1.1 不匹配，不作为默认或备用下载。未来适配必须重新验证，不是只改版本号。

**`PROTON_FSR4_UPGRADE=1` 能代替这一步吗？** 不保证。本包使用 native `amdxc64.dll`，其 `load_amdxcffx64()` 只按 shim 所在目录的完整路径加载驱动 DLL；不会搜索 Proton 管理的 amdprop 路径。[umu-protonfixes](https://github.com/Open-Wine-Components/umu-protonfixes/blob/master/upscalers.py) 的 FSR4 部署目标是 Proton 前缀 `drive_c/windows/system32/amdxcffx64.dll`，与本 shim 的加载位置不同。安装器可以在该位置找到**完全匹配的 c33a 文件后复制**，但不能仅加 GE-Proton / Proton-CachyOS 环境变量就宣称可替代同目录文件。

**下载失败、校验不符怎么办？** 先关闭游戏、确认网络和剩余空间，再重试。GitHub 限流按上面处理。AMD 官方包变化或哈希不符时安装器拒绝继续；不要跳过校验，等配方更新，或从官方合法取得上面指定的文件。Windows 提示缺 Python 时，可自行安装 Python 3.8+，或手动提供兼容 AMD 文件；NVIDIA/Intel 不需要 Python。签名验证失败时不要使用该 DLL，检查系统信任库/时间、网络或联系上游，不建议关闭签名验证。

**为什么下载 DLSS/XeSS 后仍没有对应选项？** 旧后端还依赖兼容且合法取得的 PDPerfPlugin.dll，以及支持的 GPU/驱动；重启游戏后再检查。安装器不会下载来源/授权不明的插件。直接接入 NGX / Streamline / XeSS 原生 API 需要独立后端开发和硬件验证，不是换一个 DLL 即可，本版本未实现。

## Steam 启动参数与模型

安装器**绝不自动修改 Steam 启动参数**。Steam → 游戏属性 → 通用 → 启动选项：

Linux / Proton，默认 Lite：

```text
WINEDLLOVERRIDES="dxgi=n,b;amdxc64=n,b" %COMMAND%
```

Full / INT8_NAVI2：

```text
FSR4I_FAMILY=143 FSR4I_REV=40 WINEDLLOVERRIDES="dxgi=n,b;amdxc64=n,b" %COMMAND%
```

`dxgi` 是已验证环境沿用的兼容 override，**不代表本包包含/需要 dxgi.dll**。已验证 Deck 的 Proton 11 环境没有额外设置 dinput8 override 也能加载 REF；这不是所有 Proton 版本的保证。上游建议显式 dinput8 override，若 REF 不加载，可改为：

```text
WINEDLLOVERRIDES="dinput8=n,b;dxgi=n,b;amdxc64=n,b" %COMMAND%
```

Full 时保留前面的两个 FSR4I 环境变量。Full 不是通用性能提升保证，可能更耗电；默认 Lite。

**Windows 不需要 WINEDLLOVERRIDES。** Windows Steam 启动选项不是 POSIX shell，不能直接粘贴 `FSR4I_FAMILY=143 FSR4I_REV=40 %COMMAND%`。需要 Full 时，通过“编辑帐户的环境变量”设置这两个用户变量，然后**完全退出并重新启动 Steam**，让游戏继承它们；恢复 Lite 时删除这两个变量并重启 Steam。用户变量会影响从新进程启动的其他应用，请自行决定作用域。安装器不修改这些变量，Windows Full/shim 路径未实测。

## DLSS / XeSS 可选路径

1. 自行取得兼容的 **PDPerfPlugin.dll（UpscalerPlugin / PureDark 接口）**，放在游戏根目录。此插件是旧 DLSS/XeSS/FSR2 后端的必要组件。
2. DLSS：可以勾选安装器的 DLSS，也可自行从 [NVIDIA DLSS SDK](https://github.com/NVIDIA/DLSS) 或合法持有的游戏/驱动配套组件取得 `nvngx_dlss.dll`；遵守 NVIDIA 许可与硬件要求。
3. XeSS：可以勾选安装器的 XeSS，也可从 [Intel XeSS SDK](https://github.com/intel/xess/releases) 取得 `libxess.dll`，按所用 SDK 版本要求一并放置其配套依赖。包内不提供任何 XeSS DLL。
4. **Insert → TemporalUpscaler → 关闭 Direct FSR4 → 重启游戏 → Upscale Type** 选择可用后端。显示 Native AA / DLAA 的 checkbox 控制原生分辨率；其他质量档在 Quality Level 中选择。

PDPerfPlugin 公开源码/再分发授权没有得到充分确认，因此不打包。请从 [REFramework 官方发布](https://github.com/praydog/REFramework/releases)、[官方 nightly](https://github.com/praydog/REFramework-nightly/releases) 的 **pd-upscaler 专用构建/相关说明**寻找；**普通 mainline nightly 并不保证包含此插件，当前最新资产不能被当作插件来源保证**。若官方页面没有可用的 pd-upscaler 包，请向上游询问合法获取方式，不要用 dummy DLL。不要用另一套 REF `dinput8.dll` 覆盖本包。

保留原算法路径，并新增缺失 SDK DLL 检测、插件导出校验、空列表/索引边界保护。DLL 缺失时不会调用不存在的延迟加载函数或越界访问选项列表。第三方插件自身、硬件/驱动异常仍可能导致失败；本版本未对 DLSS/XeSS 做游戏实机渲染验证。

## HDR 配置与菜单

按 **Insert** 打开 REF。HDR Tone Curve 和 Gameplay Motion Blur 可独立开关。

| 曲线 | 说明 |
|---|---|
| Default | 不加自定义曲线，但仍走 RenoDX LUT tonemap / HDR shoulder / Rec.2020-PQ。不是关闭整个 HDR 修改。 |
| Balanced | 较明显地抬升暗部与中间调。 |
| Balanced-Gentle | 默认，介于 Balanced 与 Gentle。 |
| Gentle | 较温和的调整。 |

编辑 `reframework/hdr_tone_curve.ini` 后**重启游戏**生效；菜单切换已载入的四档不需要重新编译。Default 段仅为说明，修改不生效；真正回到游戏原始 PSO，请关闭 HDR Tone Curve。

INI 的 InputN/OutputN 为最终 HDR shoulder **之前的场景 nit**，不是屏幕实测 nit；8 点输入严格递增、输出不递减、黑点和末端固定。Exposure/Gamma/Saturation 的范围、缺失字段和无效段回退规则见 INI 注释。游戏的纸白/峰值滑条仍有效。安装器始终保留已有 INI，并把新版模板存成 `.new`；不会写入游戏画质设置、存档或 `re2_fw_config.txt`。

## 手动安装、备份与卸载

手动安装：退出游戏，下载 Release ZIP 与 SHA256SUMS，验证 ZIP SHA256；备份同名文件，保留已有 HDR INI，把 ZIP 内文件（不必复制 TOOLS）放进 `DevilMayCry5.exe` 旁。手动安装不会生成脚本的卸载清单，手动卸载应恢复自己的备份。

脚本每次安装（包括重复安装）都会创建 `.dmc5-ref-hdr-backup-<UTC时间>/`，记录每个将覆盖/新增/移走的文件，并保存覆盖前的字节。失败会尝试回滚；若磁盘错误导致回滚失败，备份不会自动删除。拒绝软链接/路径穿越，不删除游戏文件。

脚本卸载会恢复**最近一次**成功备份；首次安装前不存在的文件会删除。它会把安装后的修改覆盖为该备份内容，请先另存自己安装后编辑过的文件。已完成的备份改名为 `.dmc5-ref-hdr-restored-*` 保留。重复安装后一次卸载恢复到上一次安装前的状态，若要逐层撤销可再次卸载。

```bash
curl -fsSL https://raw.githubusercontent.com/noahhhi/dmc5-ref-hdr-fsr4/main/install.sh | bash -s -- --uninstall
```

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -Uninstall
```

确认不再需要回滚后可自行删除备份/已恢复目录。不要删除不认识的用户文件。

## 源码与构建

上游：[praydog/REFramework](https://github.com/praydog/REFramework)，**pd-upscaler 基线 commit `8c209b1f79e27fbe96724bf1486b418646d11a77`**。`patches/reframework.patch` 包含完整自定义差异（包括原先未跟踪的源码、FFX API headers 和 `src/mods/hdr/` shader）。`patches/clang-compat.patch` 是 WSL clang-cl 的兼容 overlay 差异，构建脚本会从同样的规则生成 overlay，**使用配套 build.sh 时不要重复应用此补丁**。

推荐复用经过验证的 **Linux/WSL clang-cl + lld + xwin Windows SDK/CRT** 工具链。不在 macOS 原生构建。布局与命令：

```bash
mkdir dmc5-build && cd dmc5-build
git clone --recursive https://github.com/praydog/REFramework.git REFramework
git -C REFramework checkout 8c209b1f79e27fbe96724bf1486b418646d11a77
git -C REFramework submodule update --init --recursive
git -C REFramework apply /path/to/dmc5-ref-hdr-fsr4/patches/reframework.patch
cp -r /path/to/dmc5-ref-hdr-fsr4/build-support/toolchain .
cp /path/to/dmc5-ref-hdr-fsr4/build-support/build.sh .
# 安装 clang-cl/lld/llvm-rc/llvm-mt、cmake、ninja、Python3、wine64。
# 使用 xwin 按其说明将 Windows SDK/CRT splat 到 ./xwin/。
# 将合法取得的 fxc.exe 及 d3dcompiler_47.dll 放到 toolchain/fxc/，
# 将 Microsoft DXC Linux 发行版放到 toolchain/dxc/（含 bin/dxc 与 lib/）。
./build.sh
# 可选：重新生成 HDR shader（预生成头文件已在补丁中）
python3 -I toolchain/compile-hdr-shaders.py
./build.sh
```

工具链二进制、Windows SDK、游戏和第三方专有 DLL 不在源码仓库中。FXC/DXC 获取见 [DirectXShaderCompiler](https://github.com/microsoft/DirectXShaderCompiler/releases) 和微软 Windows SDK；xwin 见 [Jake-Shadle/xwin](https://github.com/Jake-Shadle/xwin)。在同一 WSL 工具链与生成元数据下完成两次构建（第二次清理后全量编译），产物 SHA256 完全一致；不声称空机器的工具链获取流程已测试。使用 file/macro/debug prefix map 与 FXC 中性路径去除本机路径；新旧 DLL 的 .text 逐字节一致。PE 时间戳使用内容哈希，不同工具链版本/生成元数据仍会影响产物。配套 CMake 改动面向 clang-cl，未验证 MSVC 干净构建。

本地打包（不上传）：将经核对的 DLL/INI 放入 `release/payload/`，确认 `release/binaries.json` 的固定哈希和来源，再运行：

```bash
python3 -I release/package.py --version v1.1.0
```

输出到 `release/dist/`；包内及包外 SHA256SUMS 自动生成，安装脚本的发布版本/hash 元数据同步更新（默认下载仍解析最新正式 Release）。ZIP 排序与时间固定，同输入可复现。DLL 与构建产物由 `.gitignore` 排除，未来通过 Release 分发，不放进 git 历史。

## 已知限制

- 最终 DLL 已在 Steam Deck OLED / Proton 11 上完成启动验证：DirectFSR4 4.1.2 创建成功、HDR=1、HDR 曲线三个目标替换成功、PrePost 到 4800 帧健康、recoveries=0。此项为无输入启动验证，不等同于完整剧情/所有硬件覆盖。
- Windows 未实测，PowerShell 5.1 未运行；Linux pwsh 测试跳过注册表，通过显式 GameDir 模拟。
- 安装器回归：原18项加新增26项通过，覆盖默认菜单、许可拒绝、双哈希错误、token隔离、真实厂商签名、本机AMD复制、三组件安装/卸载、写入中断回滚。Windows Authenticode策略另有模拟测试，但不替代Windows实机验证。DLSS Swapper路径以离线清单/ZIP夹具测试，未将社区镜像作为已验证游戏兼容组合。
- DX12 / HDR / Proton 11 是已知组合。不同驱动、GPU、游戏更新可能失效，先保留备份。
- Native AA 为默认推荐。Quality/Performance 使用另一条 late-scaler 替换路径，不能宣称与 Native AA 一样位于所有 PostEffect 之前；画质与耗电需要自行评估。
- ReShade/OptiScaler 叠加容易引入 hook 或输入冲突。默认安装不会替你删除它们。
- 不包含 frame generation。没有性能提升、画质、稳定性或通用兼容性保证。

## 致谢与许可证

- 本项目自有增量代码：[MITNC-1.0](LICENSE)，Copyright (c) 2026 **noahhhi**；不重新许可上游/第三方部分。
- REFramework：**praydog**，MIT；静态第三方依赖的原始许可证/内嵌 notices 见 `LICENSES/`。
- RenoDX：**clshortfuse / Carlos Lopez Jr.**，MIT；DMC5 原始移植与 tonemap 改进作者 **Musa Haji**（上游提交 `7d90dede7db293fee164a36581932cadd29f3fe4`、`3943ae51a2881e270b6903953ab53ff14959209b`）。DXBC hash 辅助代码继承 Microsoft/DXC 授权说明。
- AMD FidelityFX SDK **2.3.0**：loader 与 upscaler 从 [官方 SDK tag](https://github.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK/releases/tag/v2.3.0) 的 `Kits/FidelityFX/signedbin/` 逐字节校验。**这些二进制不是 MIT**；按其允许二进制再分发、禁止逆向的 AMD 许可原样提供，完整文见 `LICENSES/AMD-FidelityFX-*.txt`。SDK 中列明的开放源码/API headers 使用同一许可文件列出的例外授权。
- FSR4Injector `amdxc64.dll`：**Rayekkk**，源自 Wine/GE-Proton（Etaash Mathamsetty）和 vkd3d-proton 接口。实际 shim 是 **LGPL-2.1-or-later**，不是项目外围插件的 BSD 许可。上游 commit [`f218a59185f8e48db6670d0e56313b265ce0a3bf`](https://github.com/Rayekkk/FSR4Injector/tree/f218a59185f8e48db6670d0e56313b265ce0a3bf)，**未修改**；完整对应源码、构建脚本和测试位于 `src/shim/`，发布 ZIP 的 `LICENSES/FSR4Injector-source/` 也附一份，可自行修改/重建/替换动态库。NOTICE 和 LGPL 全文随包提供。
- FSR4Injector 下载模块 `fsr4_dll.py`：Rayekkk，BSD-3-Clause；与 LGPL shim 是不同授权，原样模块和许可证随包提供。
- NVIDIA DLSS、Intel XeSS、PDPerfPlugin 与 AMD 驱动 DLL 不随包分发；可选下载不改变厂商许可，用户应遵守各自条款。

文件精确 SHA/来源见 `release/binaries.json`。没有将 AMD EULA 驱动组件混用 SDK 开源许可证授权。

## English summary

A custom REFramework build for Devil May Cry 5 (Steam 601150), providing DirectFSR4 **Native AA** before post-processing/UI, native PSO-based RenoDX HDR curves, optional gameplay motion blur, and jitter/mip/ring-slot fixes. No ReShade or OptiScaler is required. DLSS/XeSS legacy paths remain available when their user-supplied backend DLLs and PDPerfPlugin are present. DLSS uses the DLAA label; FSR/XeSS use Native AA. Existing configuration keys are unchanged.

Verified rendering environment: Steam Deck OLED, SteamOS, Proton 11, HDR enabled. **Windows game compatibility is untested.** The installers back up overwritten files, preserve existing HDR INI files, verify the latest release SHA256SUMS, support dry-run and latest-backup uninstall, and never edit Steam launch options. Downloading a script and executing it is a trust decision; inspect it first.

The AMD driver component **amdxcffx64.dll is not redistributed**. Interactive installers select AMD by default (DLSS/XeSS remain unchecked), reuse a matching local file, or fetch only about 43 MiB from AMD after explicit EULA consent using the unmodified pinned FSR4Injector downloader. Unattended optional downloads require explicit component and acceptance flags. NVIDIA/Intel default to official GitHub DLLs; curated DLSS Swapper history is optional. All downloaded files join the same backup/rollback transaction. PDPerfPlugin is never downloaded. Windows only needs Python for the AMD fetch when no matching local file exists. SDK 2.3.0 loader/upscaler are distributed under AMD's binary redistribution terms; the unmodified FSR4Injector shim is LGPL-2.1-or-later with complete corresponding source included. Our independently owned changes are [MITNC-1.0](LICENSE); upstream and third-party licenses remain in force.
