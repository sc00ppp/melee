param(
    [string] $KitDir = "build-linux\pah-worker-kit"
)

$ErrorActionPreference = "Stop"

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
$BuildLinux = (Resolve-Path (Join-Path $RepoRoot "build-linux")).Path
$KitPath = Join-Path $RepoRoot $KitDir
$PahConf = Join-Path $RepoRoot "pah.conf"

if (-not (Test-Path $PahConf)) {
    throw "Missing pah.conf. Run init-controller-state.ps1 with the controller LAN address first."
}

if (Test-Path $KitPath) {
    $ResolvedKit = (Resolve-Path $KitPath).Path
    if (-not $ResolvedKit.StartsWith($BuildLinux, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing to remove kit outside build-linux: $ResolvedKit"
    }
    Remove-Item -LiteralPath $ResolvedKit -Recurse -Force
}

New-Item -ItemType Directory -Force -Path (Join-Path $KitPath "tools") | Out-Null
Copy-Item -LiteralPath (Join-Path $RepoRoot "tools\pah") `
    -Destination (Join-Path $KitPath "tools\pah") -Recurse
Copy-Item -LiteralPath $PahConf -Destination (Join-Path $KitPath "pah.conf")
Copy-Item -LiteralPath (Join-Path $PSScriptRoot "bootstrap-worker.ps1") `
    -Destination (Join-Path $KitPath "bootstrap-worker.ps1")

$ZipPath = Join-Path $KitPath "pah-worker-kit.zip"
Compress-Archive -LiteralPath @(
    (Join-Path $KitPath "pah.conf"),
    (Join-Path $KitPath "tools"),
    (Join-Path $KitPath "bootstrap-worker.ps1")
) -DestinationPath $ZipPath -Force

Write-Host "Prepared worker kit: $KitPath"
Write-Host "Zip: $ZipPath"
