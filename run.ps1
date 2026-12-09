param(
    [switch]$Editor,
    [switch]$Console
)

$ErrorActionPreference = 'Stop'
$toolsDir = Join-Path (Split-Path $PSScriptRoot -Parent) 'tools\godot-4.7.2'
$exeName = if ($Console) { 'Godot_v4.7.2-stable_win64_console.exe' } else { 'Godot_v4.7.2-stable_win64.exe' }

$godot = $env:GODOT_EXE
if (-not $godot) {
    $candidate = Join-Path $toolsDir $exeName
    if (Test-Path $candidate) { $godot = $candidate }
}
if (-not $godot) {
    $cmd = Get-Command godot -ErrorAction SilentlyContinue
    if ($cmd) { $godot = $cmd.Source }
}
if (-not $godot) {
    throw "Godot 4.7.2 not found. Expected at $(Join-Path $toolsDir $exeName) or in GODOT_EXE."
}

$hookExe = Join-Path $PSScriptRoot 'native\GlobalClickHook.exe'
if (-not (Test-Path $hookExe)) {
    & (Join-Path $PSScriptRoot 'native\build_hook.ps1')
}

$argsList = @('--path', $PSScriptRoot)
if ($Editor) {
    $argsList += '--editor'
}

if ($Console) {
    & $godot @argsList
} else {
    Start-Process -FilePath $godot -ArgumentList $argsList
}
