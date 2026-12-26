# 先用默认参数成功构建一次，以便本测试复用 npm 离线缓存。
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$scratch = Join-Path $env:TEMP ('dsh-test 便携-' + [guid]::NewGuid().ToString('N'))
$out = Join-Path $scratch 'dist-full'
$exe = Join-Path $out '启动 DeepSeek Harness.exe'
$portFile = Join-Path $out 'port.txt'
$log = Join-Path $out 'dsh-console.log'
$opened = Join-Path $out 'opened.txt'
$oldOffline = $env:npm_config_offline
$first = $null
$listener = $null
function Assert-True($ok, $message) { if (-not $ok) { throw $message } }
function Build-Test([string[]]$options, [switch]$expectFailure) {
    $previous = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $output = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scratch "build.ps1") @options 2>&1
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $previous }
    if (($code -ne 0) -ne [bool]$expectFailure) { throw ($output | Out-String) }
}
function Start-TestLauncher {
    return Start-Process -FilePath $exe -WorkingDirectory $out -PassThru
}
function Check-Exit($expected) {
    $p = Start-TestLauncher
    if (-not $p.WaitForExit(10000)) { $p.Kill(); throw "启动器未及时退出" }
    Assert-True ($p.ExitCode -eq $expected) "预期退出码 $expected，实际 $($p.ExitCode)"
}
function Wait-Opened($count) {
    $deadline = [datetime]::UtcNow.AddSeconds(90)
    while ([datetime]::UtcNow -lt $deadline) {
        if ($first.HasExited) { throw "DSH 提前退出" }
        if ((Test-Path -LiteralPath $opened) -and @([IO.File]::ReadAllLines($opened)).Count -ge $count) { return }
        Start-Sleep -Milliseconds 250
    }
    throw "等待第 $count 次本机登录超时"
}

try {
    $env:npm_config_offline = 'true'
    New-Item -ItemType Directory -Path $scratch | Out-Null
    foreach ($name in 'build.ps1', 'pack.cs', 'update.cs', 'docs', 'LICENSE', 'README.md', 'THIRD_PARTY_NOTICES.md') {
        Copy-Item -LiteralPath (Join-Path $root $name) -Destination $scratch -Recurse
    }
    # 只在临时副本替换界面交互：不打开浏览器、不输出 token，实际请求 DSH 首页。
    $cs = [IO.File]::ReadAllText((Join-Path $root 'launcher.cs'))
    $request = @'
{
                var request = (System.Net.HttpWebRequest)System.Net.WebRequest.Create(url);
                request.Proxy = null;
                request.CookieContainer = new System.Net.CookieContainer();
                request.Timeout = 10000;
                using (var response = (System.Net.HttpWebResponse)request.GetResponse())
                using (var reader = new StreamReader(response.GetResponseStream()))
                {
                    if ((int)response.StatusCode == 200 && reader.ReadToEnd().Contains("DeepSeek Harness"))
                        File.AppendAllText("opened.txt", "OK" + Environment.NewLine);
                }
            }
'@
    $cs = $cs.Replace('Process.Start(psi);', $request)
    $cs = $cs -replace 'System\.Windows\.Forms\.MessageBox\.Show\([^;]+;', 'File.WriteAllText("error.txt", message);'
    Assert-True ($cs.Contains('opened.txt') -and $cs.Contains('error.txt')) '测试界面替换失效'
    [IO.File]::WriteAllText((Join-Path $scratch 'launcher.cs'), $cs)
    Build-Test -options @()
    [IO.File]::WriteAllText((Join-Path $out 'disable-auto-update.txt'), '')
    $manifest = Join-Path $out 'package.json'
    $before = (Get-FileHash -LiteralPath $manifest).Hash
    $data = New-Item -ItemType Directory -Path (Join-Path $out 'data') -Force
    $private = Join-Path $data.FullName 'test-only.txt'
    [IO.File]::WriteAllText($private, 'KEEP')
    [IO.File]::WriteAllText($log, 'dsh web: http://127.0.0.1:3081/?token=TEST')
    [IO.File]::WriteAllText($portFile, '0')
    [IO.File]::WriteAllText((Join-Path $out 'private.txt'), 'TEST')
    Build-Test -options @('-DshVersion','0.0.0-offline-test','-CacheDir',(Join-Path $scratch 'empty-cache')) -expectFailure
    Assert-True ((Get-FileHash -LiteralPath $manifest).Hash -eq $before) '升级失败改写了旧清单'
    Assert-True (Test-Path -LiteralPath (Join-Path $out 'node_modules\@deepseek-ai\dsh\lib\bin.js')) '升级失败丢失原运行时'
    Build-Test -options @('-OutDir', $scratch) -expectFailure
    Write-Host 'PASS: 全新安装、升级失败保护、非构建目录保护'
    Build-Test -options @('-Zip')
    Assert-True ([IO.File]::ReadAllText($private) -eq 'KEEP') '用户数据被覆盖'
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipFile]::OpenRead((Get-ChildItem -LiteralPath $scratch -Filter '*.zip').FullName)
    try {
        $names = $zip.Entries.FullName
        Assert-True ($names -contains '启动 DeepSeek Harness.exe' -and $names -contains '使用说明.txt' -and $names -contains 'node_modules/@deepseek-ai/dsh/lib/bin.js') '发布包缺文件'
        Assert-True (-not ($names -match '^(data[/\\]|private\.txt|port\.txt|dsh-console\.log)')) 'ZIP 收录了本机数据'
        Assert-True ($names -contains 'portable.json') '缺少更新元数据'
        Assert-True ($names -contains 'node_modules/@deepseek-ai/libreoffice-kit-win32-x64/bin/dsoffice.exe') '缺少原生 Office 引擎'
        Assert-True (@($names -match '\.js\.map$').Count -gt 0) '完整版缺少源码映射'
        $meta = Get-Content -LiteralPath (Join-Path $out 'portable.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        Assert-True ($meta.edition -ceq 'Full') '发布元数据应保留 Full 标识'
        $index = Get-Content -LiteralPath (Join-Path $scratch 'portable-Full.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        $file = "DeepSeek-Harness-Portable-$($meta.version)-Full.zip"
        Assert-True ($index.assets.Count -eq 1 -and $index.assets[0].name -ceq $file) '完整包与更新清单名称不匹配'
        $hash = (Get-FileHash -LiteralPath (Join-Path $scratch $file) -Algorithm SHA256).Hash.ToLowerInvariant()
        Assert-True ($index.assets[0].digest -ceq "sha256:$hash") '更新清单摘要与 ZIP 不一致'
    } finally { $zip.Dispose() }
    Write-Host 'PASS: 发布包排除用户数据并保留中文文件名'
    $assembly = [Reflection.Assembly]::Load([IO.File]::ReadAllBytes($exe))
    $parse = $assembly.GetType('DshLauncher').GetMethod('ExtractLoginUrl', [Reflection.BindingFlags]'Static,NonPublic')
    $good = 'dsh web: http://127.0.0.1:3081/?token=TEST_xyz-ABC'
    Assert-True ($parse.Invoke($null, @($good, 3081)) -ceq $good.Substring(9)) '有效地址被拒绝'
    foreach ($bad in 'dsh web: http://example.invalid:3081/?token=TEST', $good.Replace(':3081/', ':3090/'), ($good + '&extra=1'), ('debug: ' + $good)) {
        Assert-True ($null -eq $parse.Invoke($null, @($bad, 3081))) '误识别无关登录地址'
    }
    Check-Exit 1
    $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
    $listener.Start()
    $port = $listener.LocalEndpoint.Port
    [IO.File]::WriteAllText($portFile, [string]$port)
    Check-Exit 1
    $listener.Stop()
    Assert-True (-not (Test-Path -LiteralPath $opened)) '错误端口不应打开浏览器'
    Write-Host 'PASS: 非法端口、其他程序占用端口'
    $first = Start-TestLauncher
    Wait-Opened 1
    Check-Exit 0
    Wait-Opened 2
    Assert-True ([IO.File]::ReadAllLines($opened).Count -eq 2) '重复打开首页'
    # 启动器仍在写日志，读取方需要允许文件共享写入。
    $stream = [IO.File]::Open($log, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
    try {
        $reader = [IO.StreamReader]::new($stream, [Text.Encoding]::UTF8)
        try { $text = $reader.ReadToEnd() } finally { $reader.Dispose() }
    } finally { $stream.Dispose() }
    Assert-True ($text.Contains('token=[已隐藏]') -and $text -notmatch 'token=[A-Za-z0-9_-]+') '启动日志未正确脱敏'
    Assert-True (Test-Path -LiteralPath (Join-Path $out 'data\profiles\web')) 'DSH_HOME 隔离失败'
    Write-Host 'PASS: 本机真实登录、重复启动、日志脱敏、便携数据目录'
} finally {
    $env:npm_config_offline = $oldOffline
    if ($listener) { $listener.Stop() }
    if ($first -and -not $first.HasExited) {
        & taskkill.exe /PID $first.Id /T /F | Out-Null
        $first.WaitForExit(10000) | Out-Null
    }
    if ((Test-Path -LiteralPath $scratch) -and (Resolve-Path -LiteralPath $scratch).Path -eq $scratch -and
        (Split-Path -Leaf $scratch) -match '^dsh-test 便携-[a-f0-9]{32}$') {
        Remove-Item -LiteralPath $scratch -Recurse -Force
    }
}
