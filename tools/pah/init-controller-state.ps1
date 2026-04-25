param(
    [string] $ControllerImage = "melee-pah-controller:local",
    [string] $WorkerImage = "melee-pah-worker:local",
    [string] $StateDir = "build-linux\pah-controller-state",
    [string] $ServerAddress = "127.0.0.1:12321"
)

$ErrorActionPreference = "Stop"

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
$StatePath = Join-Path $RepoRoot $StateDir

New-Item -ItemType Directory -Force -Path $StatePath | Out-Null

$DbPath = Join-Path $StatePath "pah_db.json"
if (Test-Path $DbPath) {
    throw "Controller DB already exists: $DbPath"
}

$DockerStatePath = $StatePath -replace "\\", "/"
$SetupOutput = docker run --rm `
    -v "${DockerStatePath}:/state" `
    $ControllerImage `
    setup --db /state/pah_db.json

$SetupOutput | Set-Content -LiteralPath (Join-Path $StatePath "setup.txt")

$PrivSeed = ($SetupOutput | Select-String 'priv_seed = "([0-9a-f]+)"').Matches.Groups[1].Value
$SecretKey = ($SetupOutput | Select-String 'secret_key = "([0-9a-f]+)"').Matches.Groups[1].Value
$ServerPublicKey = ($SetupOutput | Select-String 'server_public_key = "([0-9a-f]+)"').Matches.Groups[1].Value

if (-not $PrivSeed -or -not $SecretKey -or -not $ServerPublicKey) {
    throw "Could not parse pahserver setup output. See $StatePath\setup.txt"
}

@"
docker_image = "$WorkerImage"
priv_seed = "$PrivSeed"
"@ | Set-Content -LiteralPath (Join-Path $StatePath "pah_config.toml")

@"
secret_key = "$SecretKey"
server_public_key = "$ServerPublicKey"
server_address = "$ServerAddress"
"@ | Set-Content -LiteralPath (Join-Path $RepoRoot "pah.conf")

Write-Host "Wrote controller state: $StatePath"
Write-Host "Wrote local client/worker config: $(Join-Path $RepoRoot 'pah.conf')"
