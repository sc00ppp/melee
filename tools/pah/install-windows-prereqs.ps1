param(
    [string] $Distro = "Ubuntu",
    [switch] $InstallGit,
    [switch] $InstallDocker,
    [switch] $InstallWsl
)

$ErrorActionPreference = "Stop"

function Test-Command {
    param([string] $Name)
    return [bool] (Get-Command $Name -ErrorAction SilentlyContinue)
}

if ($InstallGit -and -not (Test-Command git)) {
    if (-not (Test-Command winget)) {
        throw "winget is required to install Git automatically."
    }
    winget install --id Git.Git -e --source winget
}

if ($InstallWsl) {
    if (-not (Test-Command wsl.exe)) {
        throw "wsl.exe is missing from this Windows install."
    }

    $DistroList = & wsl.exe -l -q 2>$null
    if ($LASTEXITCODE -ne 0 -or ($DistroList -notcontains $Distro)) {
        Write-Host "Installing WSL distro $Distro. This may require admin approval or a reboot."
        & wsl.exe --install -d $Distro
        if ($LASTEXITCODE -ne 0) {
            throw "WSL install did not complete. Reboot if Windows asks, then rerun the bootstrap."
        }
    }
}

if ($InstallDocker -and -not (Test-Command docker)) {
    if (-not (Test-Command winget)) {
        throw "winget is required to install Docker Desktop automatically."
    }
    winget install --id Docker.DockerDesktop -e --source winget
    Write-Host "Start Docker Desktop after install, finish its setup, enable WSL integration for $Distro, then rerun the bootstrap."
}

Write-Host "Windows prereq check complete."
