<#
.SYNOPSIS
    一键构建 DeepSeek Harness 免安装便携版（Windows）。

.DESCRIPTION
    从官方渠道获取全部组件并组装出可独立运行的便携目录：
      1) 下载官方 Node.js（node.exe 运行时）
      2) 用 npm 安装官方发布包 @deepseek-ai/dsh（扁平 node_modules，零链接）
      3) 用 Windows 自带 csc 编译启动器（launcher.cs）
      4) 复制文档，组装为便携目录；可选打包 zip

    构建产物可直接拷贝到任意 64 位 Windows 10/11 电脑使用，
    双击「启动 DeepSeek Harness.exe」即可运行（默认端口 3081）。

.PARAMETER NodeVersion
    Node.js 版本，默认 v24.24.0。
    DSH 0.3 起要求 Node.js 24.22.3+（24.x）或 26.13.1+。

.PARAMETER DshVersion
    官方 dsh 包版本，默认 0.3.0-rc.4（官方 npm latest 标签）。
    如需改用预览版本，传具体的发布号（如 -DshVersion "0.4.0-alpha.1"）。

.PARAMETER Registry
    npm 镜像源。国内网络可传 https://registry.npmmirror.com/。

.PARAMETER NodeMirror
    Node.js 下载镜像。国内网络可传 https://npmmirror.com/mirrors/node/。

.PARAMETER CacheDir
    npm 缓存目录，默认 <临时目录>\dsh-build-work\npm-cache。
    受限环境（企业终端管控导致 AppData 不可写）下 npm 默认缓存会 EPERM 失败，
    故默认改用构建临时目录。

.PARAMETER OutDir
    输出目录，默认 <脚本目录>\dist。

.PARAMETER Zip
    组装完成后打包为 zip（只收录发布清单和依赖，排除本机数据）。

.EXAMPLE
    # 默认构建（官方源）
    powershell -ExecutionPolicy Bypass -File .\build.ps1 -Zip

.EXAMPLE
    # 国内网络加速构建
    powershell -ExecutionPolicy Bypass -File .\build.ps1 -Zip `
        -Registry "https://registry.npmmirror.com/" `
        -NodeMirror "https://npmmirror.com/mirrors/node/"
#>
param(
    [string]$NodeVersion = "v24.24.0",
    [string]$DshVersion = "0.3.0-rc.4",
    [string]$Registry = "https://registry.npmjs.org/",
    [string]$NodeMirror = "https://nodejs.org/dist/",
    [string]$CacheDir = "",
    [string]$OutDir = "",
    [switch]$Zip
)

$ErrorActionPreference = "Stop"
$scriptDir = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($OutDir)) { $OutDir = Join-Path $scriptDir "dist" }
$OutDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutDir)
if ($CacheDir) { $CacheDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($CacheDir) }
$work = Join-Path $env:TEMP "dsh-build-work"

$NodeVersion = $NodeVersion.Trim()
if ([string]::IsNullOrWhiteSpace($NodeVersion)) { Write-Host "NodeVersion 不能为空" -ForegroundColor Red; exit 1 }
if (-not $NodeVersion.StartsWith("v")) { $NodeVersion = "v$NodeVersion" }
$DshVersion = $DshVersion.Trim()
if ([string]::IsNullOrWhiteSpace($DshVersion)) { Write-Host "DshVersion 不能为空" -ForegroundColor Red; exit 1 }
if ($NodeVersion -cnotmatch '^v[0-9]+\.[0-9]+\.[0-9]+$' -or
    $DshVersion -cnotmatch '^[0-9]+\.[0-9]+\.[0-9]+(-[a-zA-Z0-9.-]+)?$') { throw '请提供准确的 Node 和 DSH 发布版本号。' }
$manifestPath = Join-Path $OutDir "package.json"
if (Test-Path -LiteralPath $OutDir) {
    $dir = Get-Item -LiteralPath $OutDir -Force
    if (-not $dir.PSIsContainer -or -not $dir.Parent -or ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw '输出路径必须是独立的普通目录。' }
    if (Get-ChildItem -LiteralPath $OutDir -Force | Select-Object -First 1) {
        if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf) -or
            (Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json).name -cne 'dsh-portable-runtime') {
            throw '非空目录不是本项目的构建产物，已停止以保护原有文件。请指定空目录。'
        }
    }
}
if (-not $NodeMirror.EndsWith("/")) { $NodeMirror += "/" }

function Step([string]$msg) { Write-Host "`n==> $msg" -ForegroundColor Cyan }
function Ok([string]$msg)   { Write-Host "    $msg" -ForegroundColor Green }

# ── 0. 检查系统要求 ────────────────────────────────────────────────────────
$csc = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if (-not (Test-Path $csc)) {
    Write-Host "未找到 Windows 自带 C# 编译器（$csc）。需要 64 位 Windows 10 及以上系统。" -ForegroundColor Red
    exit 1
}
Step "系统检查"
Ok "csc 编译器: $csc"

# ── 1. 下载并解压官方 Node.js ──────────────────────────────────────────────
$nodeZip = Join-Path $work "node.zip"
$nodeRoot = Join-Path $work "node-root"
$cachedNodeExe = Join-Path $nodeRoot "node.exe"
$reuseNode = $false
if ((Test-Path -LiteralPath $cachedNodeExe) -and (Test-Path -LiteralPath (Join-Path $nodeRoot "node_modules\npm\bin\npm-cli.js"))) {
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $cachedVersion = (& $cachedNodeExe --version 2>$null | Select-Object -First 1)
    $ErrorActionPreference = $prevEap
    if ($cachedVersion -and $cachedVersion.Trim() -eq $NodeVersion) {
        $reuseNode = $true
    } else {
        Write-Host "    缓存 Node.js 版本不符（$cachedVersion -> $NodeVersion），重新下载" -ForegroundColor Yellow
    }
}
if (-not $reuseNode) {
    Step "下载 Node.js $NodeVersion"
    $nodeUrl = "$NodeMirror$NodeVersion/node-$NodeVersion-win-x64.zip"
    New-Item -ItemType Directory -Path $work -Force | Out-Null
    Write-Host "    下载: $nodeUrl"
    # 下载结果以 curl 的退出码为准。
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    curl.exe -L --fail --retry 3 -sS -o $nodeZip $nodeUrl
    $dlExit = $LASTEXITCODE
    $ErrorActionPreference = $prevEap
    if ($dlExit -ne 0) { Write-Host "下载 Node.js 失败，请检查网络或 -NodeMirror 参数" -ForegroundColor Red; exit 1 }
    # 解压到独立临时目录，避免旧版本的残留目录被误认成新版本。
    $extractDir = Join-Path $work "node-extract"
    if (Test-Path $extractDir) { Remove-Item $extractDir -Recurse -Force }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::ExtractToDirectory($nodeZip, $extractDir)
    # zip 内是 node-vX.Y.Z-win-x64 子目录，整目录作为 Node 根（含 node.exe 与 npm）
    $inner = Join-Path $extractDir "node-$NodeVersion-win-x64"
    if (-not (Test-Path (Join-Path $inner "node.exe"))) { Write-Host "Node.js 解压后未找到 $NodeVersion 的可执行文件" -ForegroundColor Red; exit 1 }
    Remove-Item $nodeRoot -Recurse -Force -ErrorAction SilentlyContinue
    Move-Item $inner $nodeRoot
    Remove-Item $extractDir -Recurse -Force -ErrorAction SilentlyContinue
}
$nodeExeSrc = Join-Path $nodeRoot "node.exe"
$actualNodeVersion = (& $nodeExeSrc --version).Trim()
if ($actualNodeVersion -ne $NodeVersion) {
    Write-Host "Node.js 版本校验失败：期望 $NodeVersion，实际 $actualNodeVersion" -ForegroundColor Red
    exit 1
}
Ok "Node.js: $actualNodeVersion"

# 只对构建清单内的路径操作。构建、压缩全部成功后才替换原件。
function Publish-Runtime($stage, $destination, $names) {
    $backup = Join-Path $stage 'previous'
    [IO.Directory]::CreateDirectory($backup) | Out-Null
    $saved = @()
    $published = @()
    try {
        foreach ($name in $names) {
            $target = Join-Path $destination $name
            if (Test-Path -LiteralPath $target) {
                Move-Item -LiteralPath $target -Destination (Join-Path $backup $name) -ErrorAction Stop
                $saved += $name
            }
            Move-Item -LiteralPath (Join-Path $stage $name) -Destination $target -ErrorAction Stop
            $published += $name
        }
    } catch {
        foreach ($name in $published) {
            Move-Item -LiteralPath (Join-Path $destination $name) -Destination (Join-Path $stage $name) -ErrorAction Stop
        }
        foreach ($name in $saved) {
            Move-Item -LiteralPath (Join-Path $backup $name) -Destination (Join-Path $destination $name) -ErrorAction Stop
        }
        throw
    }
}

# 只递归 node_modules。拒绝链接，防止跟随联接点收录目录外的内容。
function Add-ReleaseItem($archive, [string]$path, [string]$name) {
    $attributes = [IO.File]::GetAttributes($path)
    if ($attributes -band [IO.FileAttributes]::ReparsePoint) { throw "发布目录中存在链接：$name" }
    if ($attributes -band [IO.FileAttributes]::Directory) {
        foreach ($child in [IO.Directory]::EnumerateFileSystemEntries($path)) {
            Add-ReleaseItem $archive $child ($name + "/" + [IO.Path]::GetFileName($child))
        }
    } else {
        [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $path, $name) | Out-Null
    }
}

function New-ReleaseZip($path, $stage, $files, $modules) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    Add-Type -AssemblyName System.IO.Compression
    $archive = [IO.Compression.ZipFile]::Open($path, [IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($name in $files) { Add-ReleaseItem $archive (Join-Path $stage $name) $name }
        Add-ReleaseItem $archive $modules 'node_modules'
    } finally { $archive.Dispose() }
}

function Install-Dsh($stage) {
    Step "安装 @deepseek-ai/dsh@$DshVersion"
    $manifest = @{
        name = "dsh-portable-runtime"
        private = $true
        dependencies = @{ "@deepseek-ai/dsh" = $DshVersion }
    } | ConvertTo-Json
    [IO.File]::WriteAllText((Join-Path $stage "package.json"), $manifest, [Text.UTF8Encoding]::new($false))
    if (-not $CacheDir) { $CacheDir = Join-Path $work "npm-cache" }
    $npm = Join-Path $nodeRoot "node_modules\npm\bin\npm-cli.js"
    Push-Location -LiteralPath $stage
    try {
        & $nodeExeSrc $npm install --registry $Registry --cache $CacheDir --ignore-scripts --no-audit --no-fund --engine-strict --package-lock=true --workspaces=false
        if ($LASTEXITCODE -ne 0) { throw "npm 安装失败，请检查镜像、网络及 Node 版本。" }
    } finally { Pop-Location }
}

[IO.Directory]::CreateDirectory($OutDir) | Out-Null
$id = [Guid]::NewGuid().ToString("N")
$stage = Join-Path $OutDir (".build-" + $id)
$zipTemp = Join-Path $scriptDir (".release-" + $id + ".tmp")
$zipPath = Join-Path $scriptDir "DeepSeek-Harness-Portable-$DshVersion.zip"
$launcher = "启动 DeepSeek Harness.exe"
$files = @($launcher, 'node.exe', 'LICENSE', 'README.md', '使用说明.txt', 'THIRD_PARTY_NOTICES.md', 'package.json', 'package-lock.json')
$success = $false
New-Item -ItemType Directory -Path $stage -ErrorAction Stop | Out-Null
try {
    foreach ($name in ($files + 'node_modules')) {
        $path = Join-Path $OutDir $name
        if ((Test-Path -LiteralPath $path) -and ([IO.File]::GetAttributes($path) -band [IO.FileAttributes]::ReparsePoint)) { throw "不支持链接：$path" }
    }
    $modules = Join-Path $OutDir 'node_modules'
    $lock = Join-Path $OutDir 'package-lock.json'
    $reuse = $false
    if ((Test-Path -LiteralPath $lock) -and (Test-Path -LiteralPath (Join-Path $modules '@deepseek-ai\dsh\lib\bin.js'))) {
        try {
            $installed = Get-Content -LiteralPath (Join-Path $modules '@deepseek-ai\dsh\package.json') -Raw -Encoding UTF8 | ConvertFrom-Json
            $manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
            $reuse = $installed.version -ceq $DshVersion -and $manifest.dependencies.'@deepseek-ai/dsh' -ceq $DshVersion
        } catch { $reuse = $false }
    }
    $publish = $files
    if ($reuse) {
        Ok "复用已安装的 @deepseek-ai/dsh@$DshVersion"
        Copy-Item -LiteralPath $manifestPath, $lock -Destination $stage
    } else {
        Install-Dsh $stage
        $modules = Join-Path $stage 'node_modules'
        $publish += 'node_modules'
    }
    $entry = Join-Path $modules '@deepseek-ai\dsh\lib\bin.js'
    $actual = & $nodeExeSrc $entry --version
    if ($LASTEXITCODE -ne 0 -or [string]$actual -cne $DshVersion) { throw "DSH 版本校验失败，预期 $DshVersion，实际 $actual" }
    Step "编译启动器并组装便携目录"
    $exe = Join-Path $stage $launcher
    & $csc /nologo /target:winexe /codepage:65001 /r:System.Windows.Forms.dll "/out:$exe" (Join-Path $scriptDir "launcher.cs")
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $exe)) { throw "启动器编译失败" }
    Copy-Item -LiteralPath $nodeExeSrc -Destination (Join-Path $stage 'node.exe')
    foreach ($name in 'LICENSE', 'README.md', 'docs\使用说明.txt', 'THIRD_PARTY_NOTICES.md') {
        Copy-Item -LiteralPath (Join-Path $scriptDir $name) -Destination $stage
    }
    if ($Zip) {
        Step "打包干净的 ZIP"
        New-ReleaseZip $zipTemp $stage $files $modules
    }
    Publish-Runtime $stage $OutDir $publish
    $success = $true
    if ($Zip) {
        if ([IO.File]::Exists($zipPath)) {
            $oldZip = $zipTemp + ".previous"
            [IO.File]::Replace($zipTemp, $zipPath, $oldZip)
            [IO.File]::Delete($oldZip)
        }
        else { [IO.File]::Move($zipTemp, $zipPath) }
        Ok "ZIP: $zipPath"
    }
    Ok "便携目录: $OutDir（DSH $actual / Node.js $actualNodeVersion）"
} finally {
    if ([IO.File]::Exists($zipTemp)) { [IO.File]::Delete($zipTemp) }
    $backup = Join-Path $stage 'previous'
    if (-not $success -and (Test-Path -LiteralPath $backup) -and (Get-ChildItem -LiteralPath $backup -Force | Select-Object -First 1)) {
        Write-Warning "回滚未完成，旧文件保留在 $backup"
    } elseif ((Resolve-Path -LiteralPath $stage).Path -eq $stage -and (Split-Path -Leaf $stage) -eq (".build-" + $id)) {
        Remove-Item -LiteralPath $stage -Recurse -Force
    }
}
