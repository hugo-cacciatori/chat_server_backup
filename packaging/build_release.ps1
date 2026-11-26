$ErrorActionPreference = "Stop"

$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

$env:PATH = "$env:USERPROFILE\.cargo\bin;$env:PATH"

$PkgJson = Get-Content "$Root\package.json" -Raw | ConvertFrom-Json
$Version = $PkgJson.version

# Ensure src-tauri/icons/icon.ico and icon.png exist for Tauri Windows resource compiler
$IconsDir = "$Root\src-tauri\icons"
if (-not (Test-Path "$IconsDir\icon.ico")) {
    New-Item -ItemType Directory -Force -Path $IconsDir | Out-Null
    python -c "from PIL import Image, ImageDraw; img = Image.new('RGBA', (256, 256), (30, 41, 59, 255)); d = ImageDraw.Draw(img); d.rounded_rectangle([32, 32, 224, 224], radius=40, fill=(99, 102, 241, 255)); d.rectangle([72, 88, 184, 112], fill=(255, 255, 255, 255)); d.rectangle([72, 132, 156, 156], fill=(224, 231, 255, 255)); img.save(r'$IconsDir\icon.png'); img.save(r'$IconsDir\icon.ico', sizes=[(256, 256), (64, 64), (32, 32), (16, 16)])"
}

Write-Output "Building frontend (Vite + React 19 + TypeScript) and native Rust Tauri v2 release binary..."
npx tauri build --no-bundle
if ($LASTEXITCODE -ne 0) {
    throw "npx tauri build --no-bundle failed with exit code $LASTEXITCODE"
}

$BuiltExe = "$Root\src-tauri\target\release\chat_server_backup.exe"
if (-not (Test-Path $BuiltExe)) {
    throw "Expected compiled executable not found at $BuiltExe"
}

# Standalone gate: embedded UI assets and default paths, checked from a folder outside the repository
Write-Output "Running standalone self-test..."
& "$PSScriptRoot\self_test.ps1" -Exe $BuiltExe

$ReleaseDir = "$Root\dist\v$Version"
$AppDir = "$ReleaseDir\ChatServerBackup"
if (Test-Path $ReleaseDir) {
    Remove-Item -Recurse -Force $ReleaseDir
}
New-Item -ItemType Directory -Force -Path $AppDir | Out-Null

$DestExe = "$AppDir\ChatServerBackup.exe"
Copy-Item $BuiltExe $DestExe -Force

$ZipPath = "$ReleaseDir\ChatServerBackup-v$Version-win64.zip"
Compress-Archive -Path $AppDir -DestinationPath $ZipPath -Force

$ZipSha = (Get-FileHash -Path $ZipPath -Algorithm SHA256).Hash.ToLower()
$ExeSha = (Get-FileHash -Path $DestExe -Algorithm SHA256).Hash.ToLower()

$ChecksumsPath = "$ReleaseDir\SHA256SUMS.txt"
# UTF-8 without a byte-order mark and LF line endings, so `sha256sum -c` reads it
$Checksums = "$ZipSha  ChatServerBackup-v$Version-win64.zip`n$ExeSha  ChatServerBackup/ChatServerBackup.exe`n"
[System.IO.File]::WriteAllText($ChecksumsPath, $Checksums, (New-Object System.Text.UTF8Encoding $false))

# Remove superseded local dist/v* folders and the front-end build output. The Rust build folder stays for the next
# build, which then recompiles only what changed; it is cleaned only past 10 GiB (global rules §5.2).
Get-ChildItem -Path "$Root\dist" -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne "v$Version" } | Remove-Item -Recurse -Force
Remove-Item -Recurse -Force "$Root\build-frontend" -ErrorAction SilentlyContinue
$TargetSize = (Get-ChildItem "$Root\src-tauri\target" -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
if ($TargetSize -gt 10GB) {
    Write-Output ("Build folder at {0:N1} GiB: cleaning it" -f ($TargetSize / 1GB))
    cargo clean --manifest-path "$Root\src-tauri\Cargo.toml"
}

Write-Output "Local release built at: $ReleaseDir"
Write-Output "  Executable: $DestExe ($([math]::Round((Get-Item $DestExe).Length / 1MB, 2)) MiB)"
Write-Output "  Zip: $ZipPath"
Write-Output "  Checksums: $ChecksumsPath"
