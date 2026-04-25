param(
    [string] $ImageName = "melee-pah-controller:local",
    [string] $ContextDir = "build-linux\pah-controller-context"
)

$ErrorActionPreference = "Stop"

& (Join-Path $PSScriptRoot "prepare-controller-context.ps1") -ContextDir $ContextDir

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
$Context = Join-Path $RepoRoot $ContextDir

docker build -t $ImageName $Context
