param(
    [string] $ImageName = "melee-pah-worker:local",
    [string] $ContextDir = "build-linux\pah-worker-context"
)

$ErrorActionPreference = "Stop"

& (Join-Path $PSScriptRoot "prepare-worker-context.ps1") -ContextDir $ContextDir

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
$Context = Join-Path $RepoRoot $ContextDir

docker build -t $ImageName $Context
