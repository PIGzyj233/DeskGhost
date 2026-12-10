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

$templateApk = Join-Path $env:APPDATA 'Godot\export_templates\4.7.2.stable\android_debug.apk'
if (-not (Test-Path $templateApk)) {
    throw "Godot 4.7.2 Android debug export template not found: $templateApk"
}

$distDir = Join-Path $root 'dist'
New-Item -ItemType Directory -Force -Path $distDir | Out-Null
$distIgnore = Join-Path $distDir '.gdignore'
if (-not (Test-Path $distIgnore)) {
    Set-Content -Path $distIgnore -Value '' -NoNewline
}

$outApk = Join-Path $distDir 'DeskGhost-android.apk'
$stageModels = Join-Path $root 'android_models'
$stageProps = Join-Path $stageModels 'props'

try {
    # Stage raw runtime models with a .bytes suffix so Godot packs them without scanning models/.gdignore or importing scenes.
    if (Test-Path $stageModels) {
        Remove-Item $stageModels -Recurse -Force
    }
    New-Item -ItemType Directory -Force -Path $stageProps | Out-Null
    Copy-Item (Join-Path $root 'models\00_ghost_pet.vrm') (Join-Path $stageModels '00_ghost_pet.vrm.bytes') -Force
    foreach ($prop in @('microphone.glb', 'keyboard.glb', 'drum_kit.glb')) {
        $src = Join-Path $root "models\props\$prop"
        if (-not (Test-Path $src)) {
            throw "Missing stage prop: $src"
        }
        Copy-Item $src (Join-Path $stageProps "$prop.bytes") -Force
    }

    if (Test-Path $outApk) {
        Remove-Item $outApk -Force
    }

    Write-Output '==> Exporting DeskGhost-android.apk (arm64-v8a debug-signed)...'
    & $godot --headless --path $root --export-debug 'Android' $outApk
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $outApk)) {
        throw "Godot --export-debug Android failed with exit code $LASTEXITCODE"
    }
}
finally {
    if (Test-Path $stageModels) {
        Remove-Item $stageModels -Recurse -Force
    }
}

$sizeMb = [math]::Round((Get-Item $outApk).Length / 1MB, 2)
Write-Output ''
Write-Output "Android APK: $outApk ($sizeMb MB)"
