$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$scratch = Join-Path $env:TEMP ('dsh-update-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch | Out-Null
Push-Location -LiteralPath $scratch
try {
    $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    & $csc /nologo /codepage:65001 /out:test.exe /r:System.Windows.Forms.dll /r:System.Web.Extensions.dll /r:System.IO.Compression.dll /r:System.IO.Compression.FileSystem.dll (Join-Path $root 'update.cs') (Join-Path $root 'pack.cs') (Join-Path $PSScriptRoot 'UpdateTests.cs')
    if ($LASTEXITCODE) { throw 'Compiler failed' }
    & .\test.exe
    if ($LASTEXITCODE) { throw 'Update test failed' }
} finally {
    Pop-Location
    if ((Resolve-Path -LiteralPath $scratch).Path -eq $scratch -and (Split-Path -Leaf $scratch) -match '^dsh-update-[a-f0-9]{32}$') {
        Remove-Item -LiteralPath $scratch -Recurse -Force
    }
}
