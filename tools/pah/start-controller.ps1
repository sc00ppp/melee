param(
    [string] $ControllerImage = "melee-pah-controller:local",
    [string] $StateDir = "build-linux\pah-controller-state",
    [int] $Port = 12321,
    [string] $ListenHost = "0.0.0.0",
    [switch] $Detach,
    [string] $ContainerName = "melee-pah-controller"
)

$ErrorActionPreference = "Stop"

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
$StatePath = (Resolve-Path (Join-Path $RepoRoot $StateDir)).Path
$DockerStatePath = $StatePath -replace "\\", "/"

$DockerArgs = @("run")

if ($Detach) {
    $DockerArgs += @("-d", "--name", $ContainerName)
} else {
    $DockerArgs += "--rm"
}

$DockerArgs += @(
    "-p", "${Port}:${Port}",
    "-v", "${DockerStatePath}:/state",
    $ControllerImage,
    "run",
    "--listen-on", "${ListenHost}:${Port}",
    "--config", "/state/pah_config.toml",
    "--db", "/state/pah_db.json"
)

docker @DockerArgs
