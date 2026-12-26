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
    组装完成后打包为 zip（使用系统自带 tar.exe）。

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
$OutDir = [System.IO.Path]::GetFullPath($OutDir)
$work = Join-Path $env:TEMP "dsh-build-work"

$NodeVersion = $NodeVersion.Trim()
if ([string]::IsNullOrWhiteSpace($NodeVersion)) { Write-Host "NodeVersion 不能为空" -ForegroundColor Red; exit 1 }
if (-not $NodeVersion.StartsWith("v")) { $NodeVersion = "v$NodeVersion" }
$DshVersion = $DshVersion.Trim()
if ([string]::IsNullOrWhiteSpace($DshVersion)) { Write-Host "DshVersion 不能为空" -ForegroundColor Red; exit 1 }
if (-not $NodeMirror.EndsWith("/")) { $NodeMirror += "/" }

function Step([string]$msg) { Write-Host "`n==> $msg" -ForegroundColor Cyan }
function Ok([string]$msg)   { Write-Host "    $msg" -ForegroundColor Green }

# ── 0. 检查系统要求 ────────────────────────────────────────────────────────
$csc = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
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
if (Test-Path $cachedNodeExe) {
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
    # curl / npm 的进度与告警都写 stderr，而本脚本开头设了 $ErrorActionPreference = "Stop"，
    # PowerShell 会把原生命令的 stderr 升级成终止性错误（NativeCommandError）而中断构建，
    # 故这两步临时切回 Continue，成败一律改由 $LASTEXITCODE 判定。
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    curl.exe -L --fail --retry 3 -sS -o $nodeZip $nodeUrl
    $dlExit = $LASTEXITCODE
    $ErrorActionPreference = $prevEap
    if ($dlExit -ne 0) { Write-Host "下载 Node.js 失败，请检查网络或 -NodeMirror 参数" -ForegroundColor Red; exit 1 }
    # 解压到独立临时目录，避免旧版本的残留目录被误认成新版本。
    $extractDir = Join-Path $work "node-extract"
    if (Test-Path $extractDir) { Remove-Item $extractDir -Recurse -Force }
    Expand-Archive -Path $nodeZip -DestinationPath $extractDir -Force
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

# ── 2. npm 安装官方 dsh 运行时（扁平 node_modules）──────────────────────────
$nmDir = Join-Path $OutDir "node_modules"
$entryPath = Join-Path $nmDir "@deepseek-ai\dsh\lib\bin.js"
$installedManifestPath = Join-Path $nmDir "@deepseek-ai\dsh\package.json"
$manifestPath = Join-Path $OutDir "package.json"
$lockPath = Join-Path $OutDir "package-lock.json"
$installedVersion = ""
if (Test-Path $installedManifestPath) {
    try { $installedVersion = [string]((Get-Content -LiteralPath $installedManifestPath -Raw -Encoding UTF8 | ConvertFrom-Json).version) } catch { }
}
$manifest = @{
    name = "dsh-portable-runtime"
    private = $true
    dependencies = @{ "@deepseek-ai/dsh" = $DshVersion }
} | ConvertTo-Json
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
[System.IO.File]::WriteAllText(
    $manifestPath,
    $manifest,
    (New-Object System.Text.UTF8Encoding $false)
)
$needsInstall = -not ((Test-Path $entryPath) -and ($installedVersion -eq $DshVersion))
if ($needsInstall) {
    Step "安装官方包 @deepseek-ai/dsh@$DshVersion（npm，扁平安装，可能需要几分钟）"
    if ($installedVersion -and $installedVersion -ne $DshVersion) {
        Ok "发现旧运行时 @deepseek-ai/dsh@$installedVersion，清理后重装"
    }
    # 版本变化时清空旧 node_modules 与锁文件，避免扁平布局里的旧包残留。
    if (Test-Path $nmDir) { Remove-Item $nmDir -Recurse -Force }
    if (Test-Path $lockPath) { Remove-Item $lockPath -Force }
    # 用刚下载的 Node 自带 npm（node 目录加入 PATH）
    $npm = Join-Path $nodeRoot "npm.cmd"
    $env:PATH = "$nodeRoot;$env:PATH"
    $env:npm_config_registry = $Registry
    # npm 缓存默认落在 %LocalAppData%\npm-cache，企业终端管控机器上常因不可写而 EPERM，
    # 这里默认改到构建临时目录（可用 -CacheDir 覆盖）。
    if ([string]::IsNullOrWhiteSpace($CacheDir)) { $CacheDir = Join-Path $work "npm-cache" }
    New-Item -ItemType Directory -Path $CacheDir -Force | Out-Null
    $env:npm_config_cache = $CacheDir
    Ok "npm 缓存: $CacheDir"
    $oldCwd = (Get-Location).Path
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    Set-Location $OutDir
    try {
        & $npm install --ignore-scripts --no-audit --no-fund
        $npmExit = $LASTEXITCODE
    } finally { Set-Location $oldCwd; $ErrorActionPreference = $prevEap }
    if ($npmExit -ne 0) { Write-Host "npm install 失败，请检查网络或 -Registry 参数" -ForegroundColor Red; exit 1 }
    if (-not (Test-Path $entryPath)) {
        Write-Host "安装后未找到 @deepseek-ai/dsh 入口，构建中止" -ForegroundColor Red
        exit 1
    }
    $installedVersion = [string]((Get-Content -LiteralPath $installedManifestPath -Raw -Encoding UTF8 | ConvertFrom-Json).version)
    if ($installedVersion -ne $DshVersion) {
        Write-Host "安装后版本校验失败：期望 $DshVersion，实际 $installedVersion" -ForegroundColor Red
        exit 1
    }
    Ok "已安装 @deepseek-ai/dsh@$installedVersion"
} else {
    Ok "复用已安装的 @deepseek-ai/dsh@$installedVersion"
}
Ok "运行时: $((Get-ChildItem $nmDir -Directory -Force | Measure-Object).Count) 个顶层包（扁平，零链接）"

# ── 3. csc 编译启动器 ──────────────────────────────────────────────────────
$launcherExe = Join-Path $OutDir "启动 DeepSeek Harness.exe"
# 每次都重新编译，避免 launcher.cs 修改后仍复用旧 exe。
Step "编译启动器（csc）"
$prevEap = $ErrorActionPreference
$ErrorActionPreference = "Continue"
$cscArgs = @(
    "/nologo",
    "/target:winexe",
    "/codepage:65001",
    "/r:System.Windows.Forms.dll",
    "/out:$launcherExe",
    (Join-Path $scriptDir "launcher.cs")
)
& $csc @cscArgs
$cscExit = $LASTEXITCODE
$ErrorActionPreference = $prevEap
if ($cscExit -ne 0 -or -not (Test-Path $launcherExe)) { Write-Host "启动器编译失败" -ForegroundColor Red; exit 1 }
Ok "启动器: $launcherExe"

# ── 4. 组装 ────────────────────────────────────────────────────────────────
Step "组装便携目录"
Copy-Item $nodeExeSrc (Join-Path $OutDir "node.exe") -Force
Copy-Item (Join-Path $scriptDir "LICENSE") $OutDir -Force
Copy-Item (Join-Path $scriptDir "README.md") $OutDir -Force
Copy-Item (Join-Path $scriptDir "docs\使用说明.txt") $OutDir -Force
if (Test-Path (Join-Path $scriptDir "THIRD_PARTY_NOTICES.md")) {
    Copy-Item (Join-Path $scriptDir "THIRD_PARTY_NOTICES.md") $OutDir -Force
}
Ok "便携目录: $OutDir"
Ok "大小: $([math]::Round((Get-ChildItem $OutDir -Recurse -File -Force | Measure-Object -Property Length -Sum).Sum / 1MB)) MB"

# ── 5. 可选：打包 zip ──────────────────────────────────────────────────────
if ($Zip) {
    Step "打包 zip"
    $zipPath = Join-Path $scriptDir "DeepSeek-Harness-Portable-$DshVersion.zip"
    # 用 .NET ZipFile 而非系统 tar.exe：
    #   tar.exe 生成的 zip 不设 UTF-8 标志，中文文件名（启动 DeepSeek Harness.exe、
    #   使用说明.txt）会按本地代码页识别，解压后乱码；.NET ZipFile 以 UTF-8 写入
    #   条目名并置 UTF-8 标志，任何解压工具均正常。
    #   同时仅打包 dist 内容本身（不含 dist/ 顶层目录），解压即用。
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    if (Test-Path $zipPath) { Remove-Item $zipPath -Force }
    [System.IO.Compression.ZipFile]::CreateFromDirectory($OutDir, $zipPath)
    if (-not (Test-Path $zipPath)) { Write-Host "打包失败" -ForegroundColor Red; exit 1 }
    Ok "zip: $zipPath ($([math]::Round((Get-Item $zipPath).Length / 1MB)) MB)"
}

Write-Host "`n构建完成。把整个输出目录拷贝到任意 64 位 Windows 10/11 电脑，双击「启动 DeepSeek Harness.exe」即可使用（默认端口 3081）。" -ForegroundColor Green
