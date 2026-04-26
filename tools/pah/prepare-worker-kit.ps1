param(
    [string] $KitDir = "build-linux\pah-worker-kit",
    [string] $ServerAddress = ""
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
        throw "Refusing to update kit outside build-linux: $ResolvedKit"
    }
} else {
    New-Item -ItemType Directory -Force -Path $KitPath | Out-Null
}

Remove-Item -LiteralPath (Join-Path $KitPath "tools") -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath (Join-Path $KitPath "bootstrap-worker.ps1") -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath (Join-Path $KitPath "pah-worker-kit.zip") -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath (Join-Path $KitPath "pah.conf") -Force -ErrorAction SilentlyContinue

New-Item -ItemType Directory -Force -Path (Join-Path $KitPath "tools") | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $KitPath "uploads") | Out-Null
Copy-Item -LiteralPath (Join-Path $RepoRoot "tools\pah") `
    -Destination (Join-Path $KitPath "tools\pah") -Recurse
$KitPahConf = Join-Path $KitPath "pah.conf"
Copy-Item -LiteralPath $PahConf -Destination $KitPahConf

if ($ServerAddress) {
    $Config = Get-Content -LiteralPath $KitPahConf
    $Updated = $false
    $Config = $Config | ForEach-Object {
        if ($_ -match '^\s*server_address\s*=') {
            $Updated = $true
            "server_address = `"$ServerAddress`""
        } else {
            $_
        }
    }
    if (-not $Updated) {
        $Config += "server_address = `"$ServerAddress`""
    }
    $Config | Set-Content -LiteralPath $KitPahConf
}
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
