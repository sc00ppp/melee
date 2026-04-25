param(
    [string] $ContextDir = "build-linux\pah-worker-context"
)

$ErrorActionPreference = "Stop"

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
$BuildLinux = Join-Path $RepoRoot "build-linux"
$Context = Join-Path $RepoRoot $ContextDir
$ContextParent = (Resolve-Path $BuildLinux).Path

if (-not (Test-Path (Join-Path $BuildLinux "wibo"))) {
    throw "Missing build-linux\wibo. Run the normal WSL configure/build first."
}

if (-not (Test-Path (Join-Path $BuildLinux "compilers\GC"))) {
    throw "Missing build-linux\compilers\GC. Run the normal WSL configure/build first."
}

if (-not (Test-Path (Join-Path $BuildLinux "binutils"))) {
    throw "Missing build-linux\binutils. Run the normal WSL configure/build first."
}

if (Test-Path $Context) {
    $ResolvedContext = (Resolve-Path $Context).Path
    if (-not $ResolvedContext.StartsWith($ContextParent, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing to remove context outside build-linux: $ResolvedContext"
    }
    Remove-Item -LiteralPath $ResolvedContext -Recurse -Force
}

New-Item -ItemType Directory -Force -Path $Context | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $Context "build-linux") | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $Context "build-linux\tools") | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $Context "build-linux\compilers") | Out-Null

Copy-Item -LiteralPath (Join-Path $PSScriptRoot "Dockerfile.worker") `
    -Destination (Join-Path $Context "Dockerfile")
Copy-Item -LiteralPath (Join-Path $RepoRoot "vendor\decomp-permuter\perm_pycparser") `
    -Destination (Join-Path $Context "perm_pycparser") -Recurse
Copy-Item -LiteralPath (Join-Path $RepoRoot "vendor\decomp-permuter\default_weights.toml") `
    -Destination (Join-Path $Context "default_weights.toml")
Copy-Item -LiteralPath (Join-Path $BuildLinux "wibo") `
    -Destination (Join-Path $Context "build-linux\wibo")
Copy-Item -LiteralPath (Join-Path $BuildLinux "tools\sjiswrap.exe") `
    -Destination (Join-Path $Context "build-linux\tools\sjiswrap.exe")
Copy-Item -LiteralPath (Join-Path $BuildLinux "binutils") `
    -Destination (Join-Path $Context "build-linux\binutils") -Recurse
Copy-Item -LiteralPath (Join-Path $BuildLinux "compilers\GC") `
    -Destination (Join-Path $Context "build-linux\compilers\GC") -Recurse

Write-Host "Prepared Docker context: $Context"
