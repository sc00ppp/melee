param(
    [string] $ImageName = "melee-pah-controller:local"
)

$ErrorActionPreference = "Stop"

& (Join-Path $PSScriptRoot "build-controller-image.ps1") -ImageName $ImageName
