#Requires -Version 5.1
# MIT, Copyright (c) 2026 noahhhi
[CmdletBinding()]
param(
    [string]$GameDir,
    [switch]$Uninstall,
    [switch]$DryRun,
    [switch]$Full,
    [switch]$MoveConflicts,
    [switch]$NonInteractive,
    [string]$ArchiveUrl,
    [string]$Sha256
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$Version = 'v1.0.0'
$PinnedSha256 = 'baf53cbe0478ea186ae16287485e6f60173f7da1c221b52274f5877924790dbc'
$Ini = 'reframework/hdr_tone_curve.ini'
$OnWindows = $env:OS -eq 'Windows_NT'

function Assert-GameStopped {
    if (Get-Process -Name 'DevilMayCry5' -ErrorAction SilentlyContinue) {
        throw 'DevilMayCry5 is running. Exit the game first.'
    }
    if (-not $OnWindows -and (Test-Path '/proc')) {
        foreach ($p in Get-ChildItem '/proc' -Directory | Where-Object Name -Match '^\d+$') {
            try { $cmd = [IO.File]::ReadAllText((Join-Path $p.FullName 'cmdline')) } catch { continue }
            foreach ($arg in $cmd.Split([char]0)) {
                if (($arg -split '[/\\]')[-1] -ieq 'DevilMayCry5.exe') { throw 'DevilMayCry5.exe is running.' }
            }
        }
    }
}
function Read-VdfPairs([string]$Path) {
    $text = [IO.File]::ReadAllText($Path)
    foreach ($m in [regex]::Matches($text, '"((?:\\.|[^"\\])*)"\s*"((?:\\.|[^"\\])*)"')) {
        [PSCustomObject]@{ Key = $m.Groups[1].Value; Value = $m.Groups[2].Value.Replace('\\','\').Replace('\"','"') }
    }
}
function Find-Game {
    if ($GameDir) { return (Resolve-Path -LiteralPath $GameDir).Path }
    if (-not $OnWindows) { throw 'Registry autodetection requires Windows; use -GameDir for cross-platform tests.' }
    $steam = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -Name SteamPath).SteamPath
    $libraries = @($steam)
    foreach ($file in @('steamapps/libraryfolders.vdf','config/libraryfolders.vdf')) {
        $vdf = Join-Path $steam $file
        if (Test-Path -LiteralPath $vdf -PathType Leaf) {
            foreach ($pair in Read-VdfPairs $vdf) {
                if ($pair.Key -eq 'path' -or ($pair.Key -match '^\d+$' -and $pair.Value -match '[/\\]')) {
                    $libraries += $pair.Value
                }
            }
        }
    }
    $found = @()
    foreach ($lib in ($libraries | Select-Object -Unique)) {
        $acf = Join-Path $lib 'steamapps/appmanifest_601150.acf'
        if (Test-Path -LiteralPath $acf -PathType Leaf) {
            $name = @(Read-VdfPairs $acf | Where-Object Key -EQ 'installdir' | Select-Object -ExpandProperty Value)
            if ($name.Count -eq 1 -and $name[0] -notmatch '[/\\]' -and $name[0] -notin @('.','..')) {
                $candidate = Join-Path (Join-Path $lib 'steamapps/common') $name[0]
                if (Test-Path -LiteralPath $candidate -PathType Container) { $found += (Resolve-Path -LiteralPath $candidate).Path }
            }
        }
    }
    $found = @($found | Select-Object -Unique)
    if ($found.Count -ne 1) { throw 'Cannot uniquely locate AppID 601150; use -GameDir.' }
    return $found[0]
}
function Get-SafePath([string]$Base, [string]$Relative) {
    if (-not $Relative -or $Relative -match '[\\:\x00-\x1f]' -or $Relative -match '(^|/)(\.|\.\.|)(/|$)') {
        throw "Unsafe path: $Relative"
    }
    $cur = $Base
    foreach ($part in $Relative.Split('/')) {
        # Windows normalizes trailing dots/spaces and special device names: reject them on all hosts.
        if ($part -match '[. ]$|[<>"|?*]' -or $part -match '^(?i:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)') { throw "Unsafe filename: $part" }
        $cur = Join-Path $cur $part
        if (Test-Path -LiteralPath $cur) {
            if ((Get-Item -LiteralPath $cur -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Refusing link: $cur" }
        }
    }
    return $cur
}
function Get-Sha([string]$Path) { return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }
function Copy-Safe([string]$Source, [string]$Dest) {
    [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Dest)) | Out-Null
    [IO.File]::Copy($Source, $Dest, $true)
}
function Restore-Backup([string]$Game, [string]$Backup, $Records) {
    foreach ($r in $Records) {
        $dest = Get-SafePath $Game $r.path
        if ((Test-Path -LiteralPath $dest) -and -not (Test-Path -LiteralPath $dest -PathType Leaf)) { throw "Not a file: $dest" }
        if ($r.existed) {
            $src = Get-SafePath (Join-Path $Backup 'files') $r.path
            if (-not (Test-Path -LiteralPath $src -PathType Leaf) -or (Get-Sha $src) -ne $r.original_sha256) { throw "Damaged backup: $src" }
        }
    }
    foreach ($r in $Records) {
        $dest = Get-SafePath $Game $r.path
        if ($r.existed) { Copy-Safe (Get-SafePath (Join-Path $Backup 'files') $r.path) $dest }
        elseif (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Force }
    }
}
Assert-GameStopped
$game = Find-Game
if (-not (Test-Path -LiteralPath (Join-Path $game 'DevilMayCry5.exe') -PathType Leaf)) { throw 'Game directory must contain DevilMayCry5.exe.' }
Write-Host "Game directory: $game"
$lock = Join-Path $game '.dmc5-ref-hdr-install.lock'
# New-Item without -Force provides an atomic lock compatible with install.sh.
New-Item -ItemType Directory -Path $lock -ErrorAction Stop | Out-Null
$temp = $null
try {
    if ($Uninstall) {
        $backups = @(Get-ChildItem -LiteralPath $game -Directory -Force | Where-Object {
            $_.Name -like '.dmc5-ref-hdr-backup-*' -and -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -and (Test-Path -LiteralPath (Join-Path $_.FullName 'complete') -PathType Leaf)
        } | Sort-Object Name)
        if ($backups.Count -eq 0) { throw 'No completed backup found.' }
        $backup = $backups[-1].FullName
        $records = @(Get-Content -LiteralPath (Get-SafePath $backup 'manifest.json') -Raw | ConvertFrom-Json)
        Write-Host "Restore backup: $backup"
        if (-not $DryRun) {
            Assert-GameStopped
            Restore-Backup $game $backup $records
            Rename-Item -LiteralPath $backup -NewName ($backups[-1].Name.Replace('-backup-','-restored-'))
        }
        Write-Host 'Uninstall complete (or validated dry-run).'
        return
    }
    if ($ArchiveUrl -or $Sha256) {
        if (-not $ArchiveUrl -or $Sha256 -notmatch '^[a-fA-F0-9]{64}$') { throw 'Override requires -ArchiveUrl and 64-digit -Sha256.' }
    } else {
        $ArchiveUrl = "https://github.com/noahhhi/dmc5-ref-hdr-fsr4/releases/download/$Version/dmc5-ref-hdr-fsr4-$Version.zip"
        $Sha256 = $PinnedSha256
    }
    $temp = Join-Path ([IO.Path]::GetTempPath()) ('dmc5-ref-download-' + [guid]::NewGuid().ToString('N'))
    [IO.Directory]::CreateDirectory($temp) | Out-Null
    $archive = Join-Path $temp 'release.zip'
    $uri = [uri]$ArchiveUrl
    if ($uri.Scheme -eq 'file') { [IO.File]::Copy($uri.LocalPath, $archive) }
    elseif ($uri.Scheme -in @('https','http')) {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -UseBasicParsing -Uri $ArchiveUrl -OutFile $archive
    } else { throw 'Unsupported archive URL scheme.' }
    if ((Get-Sha $archive) -ne $Sha256.ToLowerInvariant()) { throw 'SHA256 mismatch; installation refused.' }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $payload = Join-Path $temp 'payload'
    [IO.Directory]::CreateDirectory($payload) | Out-Null
    $zip = [IO.Compression.ZipFile]::OpenRead($archive)
    $names = @{}
    try {
        foreach ($entry in $zip.Entries) {
            if ($entry.FullName.EndsWith('/')) { continue }
            $name = $entry.FullName
            $dest = Get-SafePath $payload $name
            $allowed = $name -in @('dinput8.dll','amd_fidelityfx_dx12.dll','amd_fidelityfx_upscaler_dx12.dll','amdxc64.dll',$Ini,'README_INSTALL.txt','SHA256SUMS') -or $name.StartsWith('LICENSES/', [StringComparison]::Ordinal)
            if (-not $allowed -or $names.ContainsKey($name) -or (($entry.ExternalAttributes -shr 16) -band 0xf000) -eq 0xa000) { throw "Unexpected archive entry: $name" }
            if ($entry.Length -gt 256MB) { throw 'Oversized archive entry.' }
            $names[$name] = $true
            [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dest)) | Out-Null
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $dest, $false)
        }
    } finally { $zip.Dispose() }
    $listed = @{}
    foreach ($line in [IO.File]::ReadAllLines((Join-Path $payload 'SHA256SUMS'))) {
        if ($line -notmatch '^([a-f0-9]{64})  (.+)$') { throw 'Invalid payload manifest.' }
        $sha = $Matches[1]; $name = $Matches[2]
        if ($listed.ContainsKey($name) -or (Get-Sha (Get-SafePath $payload $name)) -ne $sha) { throw "Invalid payload SHA256: $name" }
        $listed[$name] = $true
    }
    if (-not $listed.ContainsKey('dinput8.dll') -or -not $listed.ContainsKey($Ini) -or $listed.Count -ne ($names.Count - 1)) { throw 'Incomplete payload manifest.' }
    foreach ($name in $names.Keys) { if ($name -ne 'SHA256SUMS' -and -not $listed.ContainsKey($name)) { throw 'Unlisted payload file.' } }
    $conflicts = @('dxgi.dll','OptiScaler.dll','OptiScaler.asi','OptiScaler.ini') | Where-Object { Test-Path -LiteralPath (Join-Path $game $_) }
    $move = [bool]$MoveConflicts
    if ($conflicts) {
        Write-Warning ('Possible ReShade/OptiScaler conflict: ' + ($conflicts -join ', '))
        if (-not $move -and -not $DryRun -and -not $NonInteractive -and [Environment]::UserInteractive -and -not [Console]::IsInputRedirected) {
            $move = (Read-Host 'Move these files into the backup? [y/N]') -match '^(?i:y|yes)$'
        }
        if (-not $move) { Write-Warning 'Conflicts left untouched; pure REF is recommended.' }
    }
    $operations = @()
    foreach ($name in ($names.Keys | Sort-Object)) {
        $destName = $name
        if ($name -eq $Ini -and (Test-Path -LiteralPath (Join-Path $game $Ini))) { $destName = $Ini + '.new' }
        $dest = Get-SafePath $game $destName
        if ((Test-Path -LiteralPath $dest) -and -not (Test-Path -LiteralPath $dest -PathType Leaf)) { throw "Not a file: $dest" }
        $operations += [PSCustomObject]@{ Path = $destName; Source = Join-Path $payload $name }
    }
    if ($move) { foreach ($name in $conflicts) { $null = Get-SafePath $game $name; $operations += [PSCustomObject]@{ Path = $name; Source = $null } } }
    Write-Host "Validated archive. Files to install: $($names.Count)"
    if ($DryRun) { Write-Host 'Dry-run: no game files changed.' }
    else {
        Assert-GameStopped
        $stamp = [DateTime]::UtcNow.ToString('yyyyMMddTHHmmssffffffZ')
        $backup = Join-Path $game ('.dmc5-ref-hdr-backup-' + $stamp)
        New-Item -ItemType Directory -Path $backup | Out-Null
        $records = @()
        foreach ($op in $operations) {
            $dest = Get-SafePath $game $op.Path
            $existed = Test-Path -LiteralPath $dest -PathType Leaf
            $hash = $null
            if ($existed) {
                $hash = Get-Sha $dest
                Copy-Safe $dest (Get-SafePath (Join-Path $backup 'files') $op.Path)
            }
            $records += [PSCustomObject]@{ path = $op.Path; existed = [bool]$existed; original_sha256 = $hash }
        }
        [IO.File]::WriteAllText((Join-Path $backup 'manifest.json'), (ConvertTo-Json -InputObject @($records) -Depth 5))
        try {
            foreach ($op in $operations) {
                $dest = Get-SafePath $game $op.Path
                if ($null -eq $op.Source) { Remove-Item -LiteralPath $dest -Force }
                else { Copy-Safe $op.Source $dest }
            }
            [IO.File]::WriteAllText((Join-Path $backup 'complete'), $Version)
        } catch { Restore-Backup $game $backup $records; throw }
        Write-Host "Installed. Backup: $backup"
        Write-Host 'Existing HDR INI preserved; updated template saved as hdr_tone_curve.ini.new.'
    }
    Write-Host 'Windows: no WINEDLLOVERRIDES needed. Steam launch options are not modified.'
    if ($Full) { Write-Host 'Full model requested: set user environment FSR4I_FAMILY=143 and FSR4I_REV=40, then fully exit/restart Steam. Windows hardware/shim support is untested.' }
    Write-Host 'Windows Steam launch options do NOT support POSIX VAR=value syntax. Use Windows Environment Variables, then restart Steam.'
    Write-Host 'Insert > TemporalUpscaler > disable Direct FSR4 > restart > Upscale Type for optional DLSS/XeSS.'
    Write-Host 'PDPerfPlugin.dll: praydog/REFramework-nightly upscaler build (check assets); nvngx_dlss.dll: NVIDIA DLSS SDK; libxess.dll: Intel XeSS SDK. Put DLLs next to DevilMayCry5.exe.'
    foreach ($name in @('PDPerfPlugin.dll','nvngx_dlss.dll','libxess.dll','amdxcffx64.dll')) {
        if (-not (Test-Path -LiteralPath (Join-Path $game $name) -PathType Leaf)) { Write-Warning "Missing optional/user-supplied $name" }
    }
    Write-Warning 'DirectFSR4 requires amdxcffx64.dll, NOT bundled (AMD driver EULA). Obtain legally from AMD Adrenalin 26.10.1 / https://github.com/Rayekkk/FSR4Injector . Never download random DLLs.'
} finally {
    if ($temp -and (Test-Path -LiteralPath $temp)) { Remove-Item -LiteralPath $temp -Recurse -Force }
    Remove-Item -LiteralPath $lock -Force
}
