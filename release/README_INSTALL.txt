DMC5 REFramework HDR + FSR4 — v1.0.0

Close DevilMayCry5.exe before installation. Back up all files with matching names.
Place this archive's contents (except TOOLS) next to DevilMayCry5.exe. Preserve an existing
reframework/hdr_tone_curve.ini; save the new template as hdr_tone_curve.ini.new.
Use install.sh / install.ps1 for SHA validation, backup and latest-backup rollback.
The scripts never edit Steam launch options or your re2_fw_config.txt.

IMPORTANT: amdxcffx64.dll is NOT included. It is an AMD driver component under the
AMD Software EULA, not the SDK redistribution license. Obtain legally from AMD
Adrenalin 26.10.1 / https://github.com/Rayekkk/FSR4Injector and place in game root.
Verified SHA256: c33a287f3048bf02311cae430b6a977500b94ca7b315cd7bff751e6b03e483e3
Without this file, DirectFSR4 cannot run. The installer defaults to selecting AMD
in interactive mode, reuses a matching local file, or downloads about 43 MiB from
AMD after your explicit EULA consent. It directly calls the unmodified BSD-licensed
FSR4Injector downloader; it does not download/run the complete AMD installer.
On Windows only this download step needs Python 3.8+ with lzma. Existing matching
AMD files and NVIDIA/Intel downloads do not require Python on Windows.
Unattended: --with-all --accept-eula (PowerShell: -WithAll -AcceptEula), only if you
agree to all selected publishers' terms. No components are selected by default
in unattended mode. No EULA is accepted on your behalf.

Linux / Proton launch options (Steam > Properties > General):
WINEDLLOVERRIDES="dxgi=n,b;amdxc64=n,b" %COMMAND%
Full model (INT8_NAVI2), rather than default Lite:
FSR4I_FAMILY=143 FSR4I_REV=40 WINEDLLOVERRIDES="dxgi=n,b;amdxc64=n,b" %COMMAND%
No dinput8 override was needed on the tested Proton 11 Deck; if REF fails to load,
add dinput8=n,b to WINEDLLOVERRIDES. dxgi.dll is not included or required by this pack.

Windows: no WINEDLLOVERRIDES. POSIX VAR=value syntax is not a Windows Steam launch
option. To request Full, set user environment variables FSR4I_FAMILY=143 and
FSR4I_REV=40 using Windows settings, then fully exit and restart Steam. Remove
them and restart Steam for Lite. Windows/shim/hardware compatibility is UNTESTED.

Insert opens REF. New installations default to DirectFSR4 Native AA (1:1), before
PostEffect and UI. Existing config is preserved. HDR Tone Curve defaults to
Balanced-Gentle; Default, Balanced, Balanced-Gentle and Gentle are available.
Edit reframework/hdr_tone_curve.ini and restart to load curves. Default section
is reference-only. Disable HDR Tone Curve to restore the game's original PSO.
Gameplay Motion Blur is independently switchable in REF.

Optional DLSS/XeSS remain available. Supply legal PDPerfPlugin.dll plus
nvngx_dlss.dll (NVIDIA DLSS SDK) / libxess.dll (Intel XeSS SDK) in game root.
PDPerfPlugin: consult praydog/REFramework official pd-upscaler release/nightly
instructions; ordinary mainline nightly is NOT guaranteed to include it.
Insert > TemporalUpscaler > disable Direct FSR4 > restart > Upscale Type.
FSR/XeSS display Native AA; DLSS displays DLAA. Missing optional DLLs are reported,
not silently installed. NVIDIA/Intel downloads are optional and default to official
GitHub releases; curated DLSS Swapper versions can be explicitly selected.
PDPerfPlugin is never downloaded. DLSS/XeSS rendering has not been tested here.
Downloaded components are recorded in the same backup with URL, version and SHA256;
uninstall restores original DLLs or deletes only newly introduced files.
TOOLS contains hash-verified installer helpers, not runtime game components.

Licenses: our independently owned increments MITNC-1.0 (noahhhi); REFramework MIT (praydog); RenoDX MIT
(clshortfuse / Carlos Lopez Jr.; DMC5 port Musa Haji). AMD SDK 2.3.0 loader and
upscaler use AMD's BINARY REDISTRIBUTION license, not MIT. amdxc64.dll is the
UNMODIFIED LGPL-2.1-or-later FSR4Injector shim from commit
f218a59185f8e48db6670d0e56313b265ce0a3bf. Its complete corresponding source and
build script accompany this binary under LICENSES/FSR4Injector-source/.
Read LICENSES for all original notices. You may rebuild and replace the shim.
No DLSS/XeSS/PDPerfPlugin/AMD driver DLL is bundled. No frame generation or Vulkan
DLL is needed by the DirectFSR4 code in this build.

中文完整说明：仓库 README.md。
Verified rendering platform: Steam Deck OLED / SteamOS / Proton 11 / HDR.
Final DLL passed no-input startup validation: DirectFSR4 4.1.2 created with HDR=1,
all three HDR shader replacements succeeded, PrePost healthy at 4800 frames,
recoveries=0. Windows game support remains untested.
Repository: https://github.com/noahhhi/dmc5-ref-hdr-fsr4

Lens flare stabilization (v1.1.0): LensFlareStabilizer_Enabled=true in re2_fw_config.txt, or REF > HDR Tone Curve > Enable Lens Flare Stabilizer. Independent of the HDR toggle. Keeps lens flare and FSR4 jitter; minor residual flicker may remain. Unsupported rendering falls back to original PSOs. Remove the old experimental dmc5_lensflare_stability.lua autorun if installed.
