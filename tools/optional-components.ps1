#Requires -Version 5.1
# MIT, Copyright (c) 2026 noahhhi
[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$OutputDir,
    [string]$GameDir,
    [switch]$Interactive,
    [switch]$DryRun,
    [switch]$WithAmdFsr4, [switch]$WithDlss, [switch]$WithXess, [switch]$WithAll,
    [switch]$AcceptAmdEula, [switch]$AcceptDlssLicense, [switch]$AcceptXessLicense,
    [ValidateSet('official','swapper')][string]$ComponentSource = 'official',
    [string]$DlssTag = 'latest', [string]$XessTag = 'latest'
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$OnWindows = $env:OS -eq 'Windows_NT'
$AmdSha = 'c33a287f3048bf02311cae430b6a977500b94ca7b315cd7bff751e6b03e483e3'
$LicenseUrls = @{ amd='https://www.amd.com/en/legal/eula/amd-software-eula.html'; dlss='https://github.com/NVIDIA/DLSS/blob/main/LICENSE.txt'; xess='https://github.com/intel/xess/blob/main/LICENSE.txt' }
$OwnOutput = $false
function Get-Digest([string]$Path, [string]$Algorithm='SHA256') { (Get-FileHash -LiteralPath $Path -Algorithm $Algorithm).Hash.ToLowerInvariant() }
function Get-ComponentFile([string]$Url, [string]$Dest) {
    # Explicit redirects: tokens are attached only to api.github.com, never to CDN/raw hosts.
    Add-Type -AssemblyName System.Net.Http
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $handler = New-Object Net.Http.HttpClientHandler
    $handler.AllowAutoRedirect = $false
    $client = New-Object Net.Http.HttpClient($handler)
    $client.Timeout = [TimeSpan]::FromMinutes(10)
    try {
        for ($hop=0; $hop -lt 6; $hop++) {
            $uri = [uri]$Url
            if ($uri.Scheme -ne 'https' -or $uri.UserInfo) { throw 'Only credential-free HTTPS sources supported.' }
            $req = New-Object Net.Http.HttpRequestMessage([Net.Http.HttpMethod]::Get, $uri)
            $null = $req.Headers.TryAddWithoutValidation('User-Agent','DMC5-REF-optional-components/1.0')
            if ($uri.Host -eq 'api.github.com') {
                $null = $req.Headers.TryAddWithoutValidation('Accept','application/vnd.github+json')
                if ($env:GITHUB_TOKEN) { $null = $req.Headers.TryAddWithoutValidation('Authorization',('Bearer '+$env:GITHUB_TOKEN)) }
            }
            try { $response = $client.SendAsync($req,[Net.Http.HttpCompletionOption]::ResponseHeadersRead).GetAwaiter().GetResult() }
            catch { throw ('HTTPS request failed for '+$uri.Host+'; retry later. No credentials are logged.') }
            finally { $req.Dispose() }
            try {
                $code = [int]$response.StatusCode
                if ($code -in @(301,302,303,307,308)) {
                    if (-not $response.Headers.Location) { throw 'Redirect lacks Location.' }
                    $Url = (New-Object uri($uri,$response.Headers.Location)).AbsoluteUri
                    continue
                }
                if ($code -in @(403,429) -and $uri.Host -eq 'api.github.com') { throw 'GitHub API refused/rate limited. Retry later or set GITHUB_TOKEN (never printed).' }
                if ($code -ne 200) { throw ('HTTP '+$code+' from '+$uri.Host) }
                if ($response.Content.Headers.ContentLength -gt 256MB) { throw 'Oversized optional download.' }
                $source = $response.Content.ReadAsStreamAsync().GetAwaiter().GetResult()
                $out = [IO.File]::Open($Dest,[IO.FileMode]::CreateNew)
                try { $source.CopyTo($out) } finally { $out.Dispose(); $source.Dispose() }
                return (Get-Item -LiteralPath $Dest).Length
            } finally { $response.Dispose() }
        }
        throw 'Too many HTTPS redirects.'
    } finally { $client.Dispose(); $handler.Dispose() }
}
function Get-ComponentJson([string]$Url) {
    $path = Join-Path $OutputDir ('api-'+[guid]::NewGuid().ToString('N')+'.json')
    try { $null = Get-ComponentFile $Url $path; return ([IO.File]::ReadAllText($path) | ConvertFrom-Json) }
    finally { if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force } }
}
function Confirm-Component([string]$Vendor,[bool]$Accepted) {
    Write-Host ($Vendor.ToUpperInvariant()+' license: '+$LicenseUrls[$Vendor])
    if ($Accepted) { return }
    if ($Interactive -and (Read-Host ('Read the license. Type exactly yes to accept '+$Vendor)) -ceq 'yes') { return }
    throw ('Explicit license acceptance required for '+$Vendor+'. Use the corresponding -AcceptAmdEula/-AcceptDlssLicense/-AcceptXessLicense switch.')
}
function Test-ComponentPe([string]$Path) {
    $stream = [IO.File]::OpenRead($Path)
    try {
        $head = New-Object byte[] 4096
        $count = $stream.Read($head,0,$head.Length)
        if ($count -lt 64 -or $head[0] -ne 77 -or $head[1] -ne 90) { throw 'Not a PE DLL.' }
        $pos = [BitConverter]::ToUInt32($head,60)
        if ($pos+6 -gt $count -or [BitConverter]::ToUInt32($head,$pos) -ne 17744 -or [BitConverter]::ToUInt16($head,$pos+4) -ne 34404) { throw 'Expected a Windows x64 PE file.' }
    } finally { $stream.Dispose() }
}
function Test-ComponentSignature([string]$Path,[string]$Vendor) {
    $signer = if ($Vendor -eq 'dlss') {'NVIDIA Corporation'} else {'Intel Corporation'}
    $organization = '(?:^|[/,])\s*O\s*=\s*"?'+[regex]::Escape($signer)+'"?(?:[/,]|$)'
    if ($OnWindows) {
        $sig = Get-AuthenticodeSignature -LiteralPath $Path
        if ($sig.Status -ne 'Valid' -or -not $sig.SignerCertificate -or $sig.SignerCertificate.Subject -notmatch $organization) { throw 'Authenticode verification/vendor check failed; refusing DLL.' }
        return ('valid Authenticode; '+$sig.SignerCertificate.Subject)
    }
    $tool = Get-Command osslsigncode -CommandType Application -ErrorAction SilentlyContinue
    if ($tool) {
        $verifyArgs = @('verify','-in',$Path)
        if (Test-Path -LiteralPath '/etc/pki/ca-trust/extracted/pem/objsign-ca-bundle.pem') { $verifyArgs += @('-CAfile','/etc/pki/ca-trust/extracted/pem/objsign-ca-bundle.pem') }
        $text = (& $tool.Source @verifyArgs 2>&1 | Out-String)
        if ($LASTEXITCODE -ne 0 -or -not @($text -split "`n" | Where-Object { $_ -match 'Subject:' -and $_ -match $organization }).Count) { throw 'Authenticode verification/vendor check failed; refusing DLL.' }
        return 'verified with osslsigncode'
    }
    Write-Warning 'osslsigncode absent; Linux uses HTTPS + manifest/Git hashes only, not Authenticode trust validation.'
    return 'not-checked (osslsigncode unavailable)'
}
function Get-OfficialComponent([string]$Dest,[string]$Vendor,[string]$Tag) {
    $repo = if ($Vendor -eq 'dlss') {'NVIDIA/DLSS'} else {'intel/xess'}
    $api = 'https://api.github.com/repos/'+$repo
    if ($Tag -eq 'latest') { $Tag = (Get-ComponentJson ($api+'/releases/latest')).tag_name }
    $commit = (Get-ComponentJson ($api+'/commits/'+[uri]::EscapeDataString($Tag))).sha
    if ($commit -notmatch '^[a-f0-9]{40}$') { throw 'Invalid Git commit.' }
    $file = if ($Vendor -eq 'dlss') {'lib/Windows_x86_64/rel/nvngx_dlss.dll'} else {'bin/libxess.dll'}
    $blob = Get-ComponentJson ($api+'/contents/'+$file+'?ref='+$commit)
    $url = 'https://raw.githubusercontent.com/'+$repo+'/'+$commit+'/'+$file
    $count = Get-ComponentFile $url $Dest
    $sha = [Security.Cryptography.SHA1]::Create()
    $stream = [IO.File]::OpenRead($Dest)
    try {
        $header = [Text.Encoding]::ASCII.GetBytes(('blob '+$stream.Length+[char]0))
        $null = $sha.TransformBlock($header,0,$header.Length,$header,0)
        $buf = New-Object byte[] 1048576
        while (($n=$stream.Read($buf,0,$buf.Length)) -gt 0) { $null = $sha.TransformBlock($buf,0,$n,$buf,0) }
        $null = $sha.TransformFinalBlock((New-Object byte[] 0),0,0)
        $gitHash = ([BitConverter]::ToString($sha.Hash)).Replace('-','').ToLowerInvariant()
    } finally { $stream.Dispose(); $sha.Dispose() }
    if ($gitHash -ne $blob.sha) { throw 'Official Git blob integrity check failed.' }
    return @{ source_url=$url; version=$Tag; commit=$commit; sha256=(Get-Digest $Dest); git_blob_sha1=$gitHash; download_bytes=$count; method='official-github' }
}
function Get-SwapperComponent([string]$Dest,[string]$Vendor,[string]$Version) {
    $manifestUrl = 'https://raw.githubusercontent.com/beeradmoore/dlss-swapper-manifest-builder/main/manifest.json'
    $manifest = Get-ComponentJson $manifestUrl
    $entries = @($manifest.$Vendor | Where-Object { -not $_.is_dev_file -and ($Version -eq 'latest' -or $_.version -eq $Version) } | Sort-Object { [version]$_.version } -Descending)
    if ($entries.Count -eq 0) { throw 'Requested non-development version not in DLSS Swapper manifest.' }
    $entry = $entries[0]; $uri = [uri]$entry.download_url
    if ($uri.Scheme -ne 'https' -or $uri.Host -notin @('dlss-swapper-downloads.beeradmoore.com','github.com') -or ($uri.Host -eq 'github.com' -and -not $uri.AbsolutePath.StartsWith('/beeradmoore/dlss-archive/'))) { throw 'Community URL is outside approved hosting.' }
    if ($entry.md5_hash -notmatch '^[a-fA-F0-9]{32}$' -or $entry.zip_md5_hash -notmatch '^[a-fA-F0-9]{32}$') { throw 'Missing archive or DLL hash.' }
    Write-Host ('DLSS Swapper community download: '+$entry.version+'; '+[math]::Round($entry.zip_file_size/1MB,1)+' MiB. Not NVIDIA/Intel hosting.')
    $packed = Join-Path $OutputDir ('community-'+$Vendor+'.zip')
    try {
        $count = Get-ComponentFile $uri.AbsoluteUri $packed
        if ((Get-Digest $packed MD5) -ne $entry.zip_md5_hash.ToLowerInvariant() -or $count -ne $entry.zip_file_size) { throw 'Community archive hash/size mismatch.' }
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $zip = [IO.Compression.ZipFile]::OpenRead($packed)
        try {
            $rows = @($zip.Entries | Where-Object { ($_.FullName -split '[/\\]')[-1] -ieq [IO.Path]::GetFileName($Dest) })
            if ($rows.Count -ne 1 -or $rows[0].Length -ne $entry.file_size -or $rows[0].Length -gt 256MB) { throw 'DLL not uniquely present or wrong size.' }
            [IO.Compression.ZipFileExtensions]::ExtractToFile($rows[0],$Dest,$false)
        } finally { $zip.Dispose() }
        if ((Get-Digest $Dest MD5) -ne $entry.md5_hash.ToLowerInvariant()) { throw 'Community DLL hash mismatch.' }
    } finally { if (Test-Path -LiteralPath $packed) { Remove-Item -LiteralPath $packed -Force } }
    return @{ source_url=$uri.AbsoluteUri; version=$entry.version; sha256=(Get-Digest $Dest); download_bytes=$count; manifest_url=$manifestUrl; manifest_entry=$entry; method='community-manifest' }
}
function Get-AmdCandidates {
    if ($GameDir) { Join-Path $GameDir 'amdxcffx64.dll' }
    if (-not $OnWindows) { return }
    Join-Path $env:WINDIR 'System32/amdxcffx64.dll'
    if (-not [Environment]::Is64BitProcess) { Join-Path $env:WINDIR 'Sysnative/amdxcffx64.dll' }
    # Only AMD install/extract locations; do not recursively search the disk.
    foreach ($root in @((Join-Path $env:SystemDrive 'AMD'),(Join-Path $env:ProgramFiles 'AMD'))) {
        if (-not (Test-Path -LiteralPath $root -PathType Container)) { continue }
        $todo = New-Object 'Collections.Generic.Stack[string]'; $todo.Push($root)
        while ($todo.Count -gt 0) {
            foreach ($item in Get-ChildItem -LiteralPath $todo.Pop() -Force -ErrorAction SilentlyContinue) {
                if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
                if ($item.PSIsContainer) { $todo.Push($item.FullName) }
                elseif ($item.Name -ieq 'amdxcffx64.dll') { $item.FullName }
            }
        }
    }
}
function Get-AmdComponent([string]$Dest) {
    foreach ($candidate in Get-AmdCandidates) {
        if (-not (Test-Path -LiteralPath $candidate -PathType Leaf)) { continue }
        $item = Get-Item -LiteralPath $candidate
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint -or $item.Length -ne 85684104) { continue }
        if ((Get-Digest $candidate) -eq $AmdSha) {
            [IO.File]::Copy($candidate,$Dest)
            Write-Host ('Using SHA256-verified installed AMD DLL: '+$candidate)
            return @{ source_url=([uri]$item.FullName).AbsoluteUri; version='Adrenalin 26.10.1 / FSR 4.1.2'; file_version='2.4.0.4370'; sha256=$AmdSha; expected_sha256=$AmdSha; download_bytes=0; method='verified-local-copy' }
        }
    }
    Write-Host 'AMD FSR4 download: about 43 MiB; 82 MiB on disk. The driver installer will NOT run.'
    Confirm-Component 'amd' ([bool]$AcceptAmdEula)
    $python = $null; $prefix = @()
    foreach ($name in @('python3','python','py')) {
        $command = Get-Command $name -CommandType Application -ErrorAction SilentlyContinue
        if (-not $command -or $command.Source -match '[\\/]WindowsApps[\\/]') { continue }
        $probe = @(); if ($name -eq 'py') { $probe += '-3' }
        & $command.Source @probe -I -c 'import sys,lzma;sys.exit(0 if sys.version_info >= (3,8) else 1)' 2>$null
        if ($LASTEXITCODE -eq 0) { $python=$command.Source; $prefix=$probe; break }
    }
    if (-not $python) { throw 'AMD partial download reuses FSR4Injector and needs Python 3.8+ with lzma. Install Python yourself, or provide the exact c33a... DLL from AMD. Nothing is installed automatically. NVIDIA/Intel do not require Python.' }
    $amdOutput = Join-Path $OutputDir 'amd-stage'
    try {
        $args = @($prefix)+@('-I',(Join-Path $PSScriptRoot 'optional-components.py'),'--output',$amdOutput,'--with-amd-fsr4','--accept-amd-eula')
        if ($GameDir) { $args += @('--game-dir',$GameDir) }
        & $python @args | ForEach-Object { Write-Host $_ }
        if ($LASTEXITCODE -ne 0) { throw 'FSR4Injector AMD fetch failed; no game files were changed.' }
        $meta = @([IO.File]::ReadAllText((Join-Path $amdOutput 'components.json')) | ConvertFrom-Json)[0]
        $src = Join-Path $amdOutput 'amdxcffx64.dll'
        if ((Get-Digest $src) -ne $AmdSha) { throw 'AMD SHA256 mismatch.' }
        [IO.File]::Move($src,$Dest)
        $result = @{}; foreach ($property in $meta.PSObject.Properties) { $result[$property.Name]=$property.Value }
        return $result
    } finally { if (Test-Path -LiteralPath $amdOutput) { Remove-Item -LiteralPath $amdOutput -Recurse -Force } }
}
function Invoke-OptionalComponents {
    if (Test-Path -LiteralPath $OutputDir) {
        if (@(Get-ChildItem -LiteralPath $OutputDir -Force).Count -gt 0) { throw 'Output directory must start empty.' }
    } else { [IO.Directory]::CreateDirectory($OutputDir) | Out-Null }
    $script:OwnOutput = $true
    $selected = @()
    if ($WithAmdFsr4 -or $WithAll) { $selected += 'amd' }
    if ($WithDlss -or $WithAll) { $selected += 'dlss' }
    if ($WithXess -or $WithAll) { $selected += 'xess' }
    if ($selected.Count -eq 0 -and $Interactive) {
        $localFound = $false
        foreach ($candidate in Get-AmdCandidates) {
            if ((Test-Path -LiteralPath $candidate -PathType Leaf) -and (Get-Item -LiteralPath $candidate).Length -eq 85684104 -and (Get-Digest $candidate) -eq $AmdSha) { $localFound=$true; break }
        }
        if ($localFound) { Write-Host 'AMD FSR4: compatible local file found; no download needed.' }
        else { Write-Host 'AMD FSR4: required for DirectFSR4; about 43 MiB download, 82 MiB on disk.' }
        $choice = Read-Host 'Choose: 1 AMD FSR4 (recommended), 2 NVIDIA DLSS, 3 Intel XeSS. Space-separated; Enter = 1, 0 = none'
        if ([string]::IsNullOrWhiteSpace($choice)) { $choice='1' }
        if ($choice -match '(^|\s)1($|\s)') { $selected += 'amd' }
        if ($choice -match '(^|\s)2($|\s)') { $selected += 'dlss' }
        if ($choice -match '(^|\s)3($|\s)') { $selected += 'xess' }
    }
    $rows = @()
    foreach ($vendor in $selected) {
        if ($DryRun) { Write-Host ('Dry-run optional component: '+$vendor+'; license '+$LicenseUrls[$vendor]+'; no optional download or installation.'); continue }
        $accepted = switch ($vendor) { amd {[bool]$AcceptAmdEula} dlss {[bool]$AcceptDlssLicense} xess {[bool]$AcceptXessLicense} }
        if ($vendor -ne 'amd') { Confirm-Component $vendor $accepted }
        $name = switch ($vendor) { amd {'amdxcffx64.dll'} dlss {'nvngx_dlss.dll'} xess {'libxess.dll'} }
        $dest = Join-Path $OutputDir $name
        if ($vendor -eq 'amd') { $meta = Get-AmdComponent $dest }
        else {
            $tag = if ($vendor -eq 'dlss') {$DlssTag} else {$XessTag}
            if ($ComponentSource -eq 'swapper') { $meta=Get-SwapperComponent $dest $vendor $tag }
            else { $meta=Get-OfficialComponent $dest $vendor $tag }
            $meta['signature'] = Test-ComponentSignature $dest $vendor
        }
        Test-ComponentPe $dest
        $meta['path']=$name; $meta['license_url']=$LicenseUrls[$vendor]
        $rows += [PSCustomObject]$meta
        Write-Host ($name+': '+$meta.version+'; downloaded '+[math]::Round($meta.download_bytes/1MB,1)+' MiB')
    }
    if ('dlss' -in $selected -or 'xess' -in $selected) { Write-Warning 'PDPerfPlugin.dll is NOT downloaded. REF DLSS/XeSS require a compatible user-supplied PDPerfPlugin; missing backends are safely reported.' }
    [IO.File]::WriteAllText((Join-Path $OutputDir 'components.json'),(ConvertTo-Json -InputObject @($rows) -Depth 10))
}
try { Invoke-OptionalComponents }
catch {
    if ($OwnOutput) { Get-ChildItem -LiteralPath $OutputDir -Force | Remove-Item -Recurse -Force }
    throw ('Optional download failed: '+$_.Exception.Message+' No game files were changed. Check your connection and retry. For a verification error, do not use the file; retry later or obtain the supported DLL from its official publisher.')
}
