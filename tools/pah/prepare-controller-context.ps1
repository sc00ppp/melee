param(
    [string] $ContextDir = "build-linux\pah-controller-context"
)

$ErrorActionPreference = "Stop"

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
$Source = Join-Path $RepoRoot "vendor\decomp-permuter\src\net\controller"
$Context = Join-Path $RepoRoot $ContextDir
$BuildLinux = (Resolve-Path (Join-Path $RepoRoot "build-linux")).Path

if (Test-Path $Context) {
    $ResolvedContext = (Resolve-Path $Context).Path
    if (-not $ResolvedContext.StartsWith($BuildLinux, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing to remove controller context outside build-linux: $ResolvedContext"
    }
    Remove-Item -LiteralPath $ResolvedContext -Recurse -Force
}

New-Item -ItemType Directory -Force -Path $Context | Out-Null
Copy-Item -LiteralPath (Join-Path $PSScriptRoot "Dockerfile.controller") `
    -Destination (Join-Path $Context "Dockerfile")
Copy-Item -LiteralPath $Source -Destination (Join-Path $Context "controller") -Recurse

Write-Host "Prepared Docker context: $Context"
