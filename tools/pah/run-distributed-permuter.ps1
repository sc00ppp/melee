param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string] $Nonmatching,
    [string] $Distro = "Ubuntu",
    [string[]] $PermuterArgs = @(),
    [int] $TimeoutSeconds = 0
)

$ErrorActionPreference = "Stop"

function ConvertTo-WslPath {
    param([string] $WindowsPath)

    $Resolved = (Resolve-Path $WindowsPath).Path
    $Drive = $Resolved.Substring(0, 1).ToLowerInvariant()
    $Rest = $Resolved.Substring(2).Replace("\", "/")
    return "/mnt/$Drive$Rest"
}

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
$RepoWsl = ConvertTo-WslPath $RepoRoot

if ([System.IO.Path]::IsPathRooted($Nonmatching)) {
    $Target = ConvertTo-WslPath $Nonmatching
} else {
    $Target = $Nonmatching.Replace("\", "/")
}

$LinuxPath = "$RepoWsl/build-linux/pah-shims:$RepoWsl/build-linux/binutils:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
$PermuterCommand = @(
    "env",
    "PATH=$LinuxPath",
    "$RepoWsl/vendor/decomp-permuter/.venv-linux/bin/python",
    "$RepoWsl/vendor/decomp-permuter/permuter.py",
    $Target,
    "-J",
    "-j",
    "0"
)

foreach ($Arg in $PermuterArgs) {
    $PermuterCommand += $Arg
}

if ($TimeoutSeconds -gt 0) {
    $PermuterCommand = @("timeout", "${TimeoutSeconds}s") + $PermuterCommand
}

$WslArgs = @("-d", $Distro, "--") + $PermuterCommand
& wsl.exe @WslArgs
if ($LASTEXITCODE -ne 0) {
    if ($TimeoutSeconds -gt 0 -and $LASTEXITCODE -eq 124) {
        Write-Warning "Distributed permuter timed out after $TimeoutSeconds seconds."
        exit 0
    }
    throw "Distributed permuter exited with code $LASTEXITCODE."
}
