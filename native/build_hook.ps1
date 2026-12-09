$ErrorActionPreference = 'Stop'
$csc = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path $csc)) {
    throw "Windows built-in csc.exe not found at $csc"
}
$src = Join-Path $PSScriptRoot 'GlobalClickHook.cs'
$out = Join-Path $PSScriptRoot 'GlobalClickHook.exe'
& $csc /nologo /optimize+ /platform:x64 /target:winexe /out:$out $src
if ($LASTEXITCODE -ne 0) {
    throw "csc.exe failed with exit code $LASTEXITCODE"
}
Write-Output "Built $out ($((Get-Item $out).Length) bytes)"
