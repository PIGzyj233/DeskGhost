$ErrorActionPreference = 'Stop'

$root = $PSScriptRoot
$toolsDir = Join-Path (Split-Path $root -Parent) 'tools'
$godot = if ($env:GODOT_EXE) {
    $env:GODOT_EXE
} else {
    Join-Path $toolsDir 'godot-4.7.2\Godot_v4.7.2-stable_win64_console.exe'
}
if (-not (Test-Path $godot)) {
    throw "Godot console binary not found: $godot"
}

$rcedit = Join-Path $toolsDir 'rcedit-x64.exe'
if (-not (Test-Path $rcedit)) {
    throw "rcedit-x64.exe not found: $rcedit"
}

$isccCandidates = @(
    $env:ISCC_EXE,
    (Join-Path $env:LOCALAPPDATA 'Programs\Inno Setup 6\ISCC.exe'),
    'C:\Program Files (x86)\Inno Setup 6\ISCC.exe',
    'C:\Program Files\Inno Setup 6\ISCC.exe'
) | Where-Object { $_ -and (Test-Path $_) }
$iscc = $isccCandidates | Select-Object -First 1
if (-not $iscc) {
    throw "Inno Setup 6 (ISCC.exe) not found."
}

$templateExe = Join-Path $env:APPDATA 'Godot\export_templates\4.7.2.stable\windows_release_x86_64.exe'
if (-not (Test-Path $templateExe)) {
    throw "Godot 4.7.2 Windows release export template not found: $templateExe"
}

# Ensure Godot knows where rcedit lives before embedding the PCK tail.
$editorSettings = Join-Path $env:APPDATA 'Godot\editor_settings-4.7.tres'
$rceditGodotPath = $rcedit.Replace('\', '/')
if (Test-Path $editorSettings) {
    $cfg = [System.IO.File]::ReadAllText($editorSettings)
    $entry = "export/windows/rcedit = `"$rceditGodotPath`""
    if ($cfg -match '(?m)^export/windows/rcedit\s*=.*$') {
        $updated = [regex]::Replace($cfg, '(?m)^export/windows/rcedit\s*=.*$', $entry)
    } else {
        $updated = $cfg.TrimEnd() + "`n" + $entry + "`n"
    }
    if ($updated -ne $cfg) {
        [System.IO.File]::WriteAllText($editorSettings, $updated)
    }
}

Write-Output '==> Building GlobalClickHook.exe...'
& (Join-Path $root 'native\build_hook.ps1')

Write-Output '==> Refreshing Godot import cache...'
& $godot --headless --path $root --import --quit | Out-Null
if ($LASTEXITCODE -ne 0) {
    throw "Godot --import failed with exit code $LASTEXITCODE"
}

$stageDir = Join-Path $root 'dist\DeskGhost'
if (Test-Path $stageDir) {
    Remove-Item $stageDir -Recurse -Force
}
New-Item -ItemType Directory -Force -Path (Join-Path $stageDir 'native') | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $stageDir 'models\props') | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $stageDir 'licenses') | Out-Null

$outExe = Join-Path $stageDir 'DeskGhost.exe'
Write-Output '==> Exporting DeskGhost.exe (embed_pck)...'
& $godot --headless --path $root --export-release 'Windows Desktop' $outExe
if ($LASTEXITCODE -ne 0 -or -not (Test-Path $outExe)) {
    throw "Godot --export-release failed with exit code $LASTEXITCODE"
}

Write-Output '==> Staging runtime assets...'
Copy-Item (Join-Path $root 'native\GlobalClickHook.exe') (Join-Path $stageDir 'native\GlobalClickHook.exe') -Force
Copy-Item (Join-Path $root 'models\00_ghost_pet.vrm') (Join-Path $stageDir 'models\00_ghost_pet.vrm') -Force
Copy-Item (Join-Path $root 'models\props\*.glb') (Join-Path $stageDir 'models\props\') -Force
Copy-Item (Join-Path $root 'assets\fonts\LICENSE.txt') (Join-Path $stageDir 'licenses\FONTS-OFL-1.1.txt') -Force

Write-Output '==> Compiling Inno Setup installer...'
& $iscc (Join-Path $root 'installer\DeskGhost.iss')
if ($LASTEXITCODE -ne 0) {
    throw "ISCC failed with exit code $LASTEXITCODE"
}

$installer = Get-ChildItem (Join-Path $root 'dist\DeskGhost-Setup-*.exe') | Sort-Object LastWriteTime -Descending | Select-Object -First 1
$stageBytes = (Get-ChildItem $stageDir -Recurse -File | Measure-Object Length -Sum).Sum
Write-Output ''
Write-Output "Portable folder : $stageDir ($([math]::Round($stageBytes / 1MB, 2)) MB)"
Write-Output "Installer binary: $($installer.FullName) ($([math]::Round($installer.Length / 1MB, 2)) MB)"
