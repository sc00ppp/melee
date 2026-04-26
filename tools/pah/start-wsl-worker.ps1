param(
    [string] $Distro = "Ubuntu",
    [int] $Cores = 0,
    [int] $Memory = 0,
    [string] $DockerSocket = "/mnt/wsl/docker-desktop/shared-sockets/guest-services/docker.sock",
    [string] $LogDir = "build-linux",
    [string] $PidName = "pah-worker-wsl-root.pid"
)

$ErrorActionPreference = "Stop"

function ConvertTo-WslPath {
    param([string] $WindowsPath)

    $Resolved = (Resolve-Path $WindowsPath).Path
    $Drive = $Resolved.Substring(0, 1).ToLowerInvariant()
    $Rest = $Resolved.Substring(2).Replace("\", "/")
    return "/mnt/$Drive$Rest"
}

function ConvertTo-BashArg {
    param([string] $Value)

    $Single = [string] [char] 39
    $Escaped = $Value.Replace($Single, "$Single\$Single$Single")
    return "$Single$Escaped$Single"
}

function Resolve-WorkerCores {
    param([int] $Requested)

    if ($Requested -gt 0) {
        return $Requested
    }
    return [Math]::Max(1, [Environment]::ProcessorCount)
}

function Resolve-WorkerMemory {
    param([int] $Requested)

    if ($Requested -gt 0) {
        return $Requested
    }

    try {
        $TotalBytes = (Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory
        return [Math]::Max(1, [int] [Math]::Floor(($TotalBytes / 1GB) * 0.75))
    } catch {
        return 4
    }
}

$WorkerCores = Resolve-WorkerCores $Cores
$WorkerMemory = Resolve-WorkerMemory $Memory

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
$RepoWsl = ConvertTo-WslPath $RepoRoot
$LogWsl = "$RepoWsl/" + $LogDir.Replace("\", "/").Trim("/")
$PidFile = "$LogWsl/$PidName"
$OutLog = "$LogWsl/pah-worker-wsl-root.out.log"
$ErrLog = "$LogWsl/pah-worker-wsl-root.err.log"
$Python = "$RepoWsl/vendor/decomp-permuter/.venv-linux/bin/python"
$Pah = "$RepoWsl/vendor/decomp-permuter/pah.py"
$DockerSocketPath = $DockerSocket
if ($DockerSocketPath.StartsWith("unix://")) {
    $DockerSocketPath = $DockerSocketPath.Substring("unix://".Length)
}

$QRepo = ConvertTo-BashArg $RepoWsl
$QDockerSocket = ConvertTo-BashArg $DockerSocketPath
$QLogWsl = ConvertTo-BashArg $LogWsl
$QPidFile = ConvertTo-BashArg $PidFile
$QOutLog = ConvertTo-BashArg $OutLog
$QErrLog = ConvertTo-BashArg $ErrLog
$QPython = ConvertTo-BashArg $Python
$QPah = ConvertTo-BashArg $Pah

$ScriptDir = Join-Path $RepoRoot "build-linux\pah-scripts"
$ScriptPath = Join-Path $ScriptDir "start-wsl-worker.sh"
New-Item -ItemType Directory -Force -Path $ScriptDir | Out-Null

$WorkerCmd = @"
cd $QRepo
docker_socket=$QDockerSocket
requested_docker_socket="`$docker_socket"
if [ ! -S "`$docker_socket" ] && [ -S /var/run/docker.sock ]; then
  docker_socket=/var/run/docker.sock
fi
if [ ! -S "`$docker_socket" ] && [ -S /mnt/wsl/docker-desktop/shared-sockets/guest-services/docker.sock ]; then
  docker_socket=/mnt/wsl/docker-desktop/shared-sockets/guest-services/docker.sock
fi
if [ ! -S "`$docker_socket" ]; then
  found_socket="`$(find /mnt/wsl /run -type s -name docker.sock 2>/dev/null | head -n 1 || true)"
  if [ -n "`$found_socket" ]; then
    docker_socket="`$found_socket"
  fi
fi
if [ ! -S "`$docker_socket" ]; then
  echo "Docker socket not found for WSL p@h worker."
  echo "Requested: `$requested_docker_socket"
  echo "Open Docker Desktop, enable Settings > Resources > WSL Integration for $Distro, apply/restart, then retry."
  echo "Manual check: wsl -d $Distro -- ls -l /mnt/wsl/docker-desktop/shared-sockets/guest-services/docker.sock"
  exit 1
fi
export DOCKER_HOST="unix://`$docker_socket"
echo "Using Docker socket: `$docker_socket"
mkdir -p $QLogWsl
if [ -f $QPidFile ] && kill -0 `$(cat $QPidFile) 2>/dev/null; then
  echo "Worker already running: `$(cat $QPidFile)"
  exit 0
fi
rm -f $QOutLog $QErrLog $QPidFile
echo "Starting worker with $WorkerCores cores and ${WorkerMemory}GB memory"
nohup $QPython $QPah run-server --cores $WorkerCores --memory $WorkerMemory > $QOutLog 2> $QErrLog &
echo `$! > $QPidFile
sleep 3
cat $QOutLog 2>/dev/null || true
cat $QErrLog 2>/dev/null || true
if ! kill -0 `$(cat $QPidFile) 2>/dev/null; then
  echo "Worker exited during startup"
  exit 1
fi
echo "Worker pid: `$(cat $QPidFile)"
"@

$WorkerCmd = $WorkerCmd -replace "`r?`n", "`n"
[System.IO.File]::WriteAllText($ScriptPath, $WorkerCmd, [System.Text.Encoding]::ASCII)
$ScriptWsl = ConvertTo-WslPath $ScriptPath

& wsl.exe -d $Distro -u root -- bash $ScriptWsl
if ($LASTEXITCODE -ne 0) {
    throw "Failed to start WSL p@h worker."
}
