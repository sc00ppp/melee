param(
    [string] $Distro = "Ubuntu",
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

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
$RepoWsl = ConvertTo-WslPath $RepoRoot
$LogWsl = "$RepoWsl/" + $LogDir.Replace("\", "/").Trim("/")
$PidFile = "$LogWsl/$PidName"
$QPidFile = ConvertTo-BashArg $PidFile

$ScriptDir = Join-Path $RepoRoot "build-linux\pah-scripts"
$ScriptPath = Join-Path $ScriptDir "stop-wsl-worker.sh"
New-Item -ItemType Directory -Force -Path $ScriptDir | Out-Null

$StopCmd = @"
if [ -f $QPidFile ] && kill -0 `$(cat $QPidFile) 2>/dev/null; then
  kill `$(cat $QPidFile)
  echo "Stopped worker: `$(cat $QPidFile)"
  rm -f $QPidFile
else
  echo "No running worker found."
  rm -f $QPidFile
fi
"@

$StopCmd = $StopCmd -replace "`r?`n", "`n"
[System.IO.File]::WriteAllText($ScriptPath, $StopCmd, [System.Text.Encoding]::ASCII)
$ScriptWsl = ConvertTo-WslPath $ScriptPath

& wsl.exe -d $Distro -u root -- bash $ScriptWsl
if ($LASTEXITCODE -ne 0) {
    throw "Failed to stop WSL p@h worker."
}
