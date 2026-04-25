param(
    [string] $ContainerName = "melee-pah-controller"
)

$ErrorActionPreference = "Stop"

$Existing = docker ps -aq --filter "name=^/${ContainerName}$"
if (-not $Existing) {
    Write-Host "No controller container named $ContainerName is running."
    exit 0
}

docker rm -f $ContainerName
