param(
    [Parameter(Mandatory = $true)]
    [string] $KitUrl,
    [string] $RepoUrl = "https://github.com/davidfeira/meleeDecomp.git",
    [string] $CheckoutDir = "$env:USERPROFILE\projects\melee",
    [string] $Branch = "",
    [string] $Distro = "Ubuntu",
    [string] $UploadUrl = "",
    [int] $Cores = 0,
    [int] $Memory = 0,
    [switch] $InstallPrereqs,
    [switch] $InstallWslPackages,
    [switch] $SkipToolchain,
    [switch] $SkipImageBuild,
    [switch] $NoStart
)

$ErrorActionPreference = "Stop"

function Assert-Command {
    param(
        [string] $Name,
        [string] $Hint
    )

    if (-not (Get-Command $Name -ErrorAction SilentlyContinue)) {
        throw "Missing $Name. $Hint"
    }
}

function ConvertTo-WslPath {
    param([string] $WindowsPath)

    if (Test-Path $WindowsPath) {
        $Resolved = (Resolve-Path $WindowsPath).Path
    } elseif ([System.IO.Path]::IsPathRooted($WindowsPath)) {
        $Resolved = [System.IO.Path]::GetFullPath($WindowsPath)
    } else {
        $Resolved = [System.IO.Path]::GetFullPath((Join-Path (Get-Location).Path $WindowsPath))
    }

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

function Write-LinuxScript {
    param(
        [string] $Path,
        [string] $Content
    )

    $Content = $Content -replace "`r?`n", "`n"
    [System.IO.File]::WriteAllText($Path, $Content, [System.Text.Encoding]::ASCII)
}

function Send-WorkerLog {
    param(
        [string] $Path,
        [string] $Name
    )

    if (-not $UploadUrl -or -not (Test-Path $Path)) {
        return
    }

    try {
        $EscapedName = [uri]::EscapeDataString($Name)
        Invoke-WebRequest -Uri "${UploadUrl}?name=${EscapedName}" `
            -Method Post `
            -InFile $Path `
            -ContentType "text/plain" `
            -UseBasicParsing | Out-Null
        Write-Host "Uploaded bootstrap log: $Name"
    } catch {
        Write-Warning "Could not upload bootstrap log: $_"
    }
}

if (-not $UploadUrl -and $KitUrl) {
    try {
        $KitUri = [uri] $KitUrl
        $UploadUrl = "$($KitUri.Scheme)://$($KitUri.Authority)/upload"
        Write-Host "Derived upload URL: $UploadUrl"
    } catch {
        Write-Warning "Could not derive upload URL from KitUrl: $_"
    }
}

function Send-WorkerRuntimeLogs {
    param([string] $Root)

    Send-WorkerLog (Join-Path $Root "build-linux\pah-worker-wsl-root.out.log") "pah-worker-wsl-root-$env:COMPUTERNAME.out.log"
    Send-WorkerLog (Join-Path $Root "build-linux\pah-worker-wsl-root.err.log") "pah-worker-wsl-root-$env:COMPUTERNAME.err.log"
    Send-WorkerLog (Join-Path $Root "build-linux\pah-scripts\start-wsl-worker.sh") "start-wsl-worker-$env:COMPUTERNAME.sh"
    Send-WorkerLog (Join-Path $Root "build-linux\pah-scripts\start-wsl-worker.ps1.log") "start-wsl-worker-$env:COMPUTERNAME.ps1.log"
}

trap {
    $ErrorPath = Join-Path $env:TEMP "pah-bootstrap-error-$PID.txt"
    $_ | Format-List * -Force | Out-String | Set-Content -LiteralPath $ErrorPath
    Send-WorkerLog $ErrorPath "bootstrap-error-$env:COMPUTERNAME.txt"
    break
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

function Install-WindowsPrereqs {
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
        Write-Warning "winget not found; cannot auto-install Git or Docker Desktop."
    }

    if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
        if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
            throw "Missing git and winget is unavailable."
        }
        winget install --id Git.Git -e --source winget
    }

    if (Get-Command wsl.exe -ErrorAction SilentlyContinue) {
        $DistroList = & wsl.exe -l -q 2>$null
        if ($LASTEXITCODE -ne 0 -or ($DistroList -notcontains $Distro)) {
            Write-Host "Installing WSL distro $Distro. This can require admin approval or a reboot."
            & wsl.exe --install -d $Distro
            if ($LASTEXITCODE -ne 0) {
                throw "WSL install did not complete. Reboot if Windows asks, then rerun this bootstrap."
            }
        }
    } else {
        throw "wsl.exe is missing from this Windows install."
    }

    if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
        if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
            throw "Missing docker and winget is unavailable."
        }
        winget install --id Docker.DockerDesktop -e --source winget
        throw "Docker Desktop was installed or queued. Start Docker Desktop, finish its setup, enable WSL integration for $Distro, then rerun this bootstrap."
    }
}

if ($InstallPrereqs) {
    Install-WindowsPrereqs
}

Assert-Command git "Install Git for Windows first, or rerun with -InstallPrereqs."
Assert-Command wsl.exe "Install WSL and an Ubuntu distro first, or rerun with -InstallPrereqs."
Assert-Command docker "Install and start Docker Desktop first, or rerun with -InstallPrereqs."

docker info | Out-Null

$WorkerCores = Resolve-WorkerCores $Cores
$WorkerMemory = Resolve-WorkerMemory $Memory
Write-Host "Worker resource budget: $WorkerCores cores, ${WorkerMemory}GB memory"

$CheckoutParent = Split-Path -Parent $CheckoutDir
New-Item -ItemType Directory -Force -Path $CheckoutParent | Out-Null

if (Test-Path (Join-Path $CheckoutDir ".git")) {
    git -C $CheckoutDir pull --ff-only
} else {
    git clone $RepoUrl $CheckoutDir
}

if ($Branch) {
    git -C $CheckoutDir checkout $Branch
    git -C $CheckoutDir pull --ff-only
}

$TempRoot = Join-Path $env:TEMP ("pah-worker-kit-" + $PID)
$ZipPath = Join-Path $TempRoot "pah-worker-kit.zip"
$ExtractPath = Join-Path $TempRoot "extract"
New-Item -ItemType Directory -Force -Path $TempRoot | Out-Null

Invoke-WebRequest -Uri $KitUrl -OutFile $ZipPath
Expand-Archive -LiteralPath $ZipPath -DestinationPath $ExtractPath -Force

Copy-Item -LiteralPath (Join-Path $ExtractPath "tools\pah") `
    -Destination (Join-Path $CheckoutDir "tools") -Recurse -Force
Copy-Item -LiteralPath (Join-Path $ExtractPath "pah.conf") `
    -Destination (Join-Path $CheckoutDir "pah.conf") -Force

Push-Location $CheckoutDir
try {
    if ($InstallWslPackages) {
        & wsl.exe -d $Distro -u root -- bash -lc "apt-get update && apt-get install -y python3 python3-venv python3-pip ninja-build gcc"
        if ($LASTEXITCODE -ne 0) {
            throw "Failed to install WSL packages."
        }
    }

    $NeedsToolchain = -not (
        (Test-Path "build-linux\wibo") -and
        (Test-Path "build-linux\binutils") -and
        (Test-Path "build-linux\compilers\GC") -and
        (Test-Path "build-linux\tools\sjiswrap.exe")
    )

    if ($NeedsToolchain -and -not $SkipToolchain) {
        $RepoWsl = ConvertTo-WslPath $CheckoutDir
        $ScriptDir = Join-Path $CheckoutDir "build-linux\pah-scripts"
        New-Item -ItemType Directory -Force -Path $ScriptDir | Out-Null
        $ScriptPath = Join-Path $ScriptDir "bootstrap-toolchain.sh"
        $LogPath = Join-Path $ScriptDir "bootstrap-toolchain.log"
        $QRepo = ConvertTo-BashArg $RepoWsl
        $QLog = ConvertTo-BashArg ((ConvertTo-WslPath $LogPath))

        Write-LinuxScript $ScriptPath @"
set -euo pipefail
exec > >(tee $QLog) 2>&1
cd $QRepo
echo "Checking WSL toolchain prerequisites..."
command -v python3
mkdir -p build-linux/tools
echo "Downloading worker toolchain without requiring game files..."
rm -rf build-linux/wibo build-linux/tools/sjiswrap.exe build-linux/compilers build-linux/binutils
python3 tools/download_tool.py wibo build-linux/wibo --tag 0.7.0
python3 tools/download_tool.py sjiswrap build-linux/tools/sjiswrap.exe --tag v1.2.2
python3 tools/download_tool.py compilers build-linux/compilers --tag 20251118
python3 tools/download_tool.py binutils build-linux/binutils --tag 2.42-2
"@

        $ScriptWsl = ConvertTo-WslPath $ScriptPath
        & wsl.exe -d $Distro -- bash $ScriptWsl
        if ($LASTEXITCODE -ne 0) {
            if (Test-Path $LogPath) {
                Write-Host "---- build-linux toolchain log ----"
                Get-Content -LiteralPath $LogPath -Tail 80
                Write-Host "----------------------------------"
                Send-WorkerLog $LogPath "bootstrap-toolchain-$env:COMPUTERNAME.log"
            }
            throw "Failed to prepare build-linux toolchain. See $LogPath"
        }
    } elseif ($NeedsToolchain) {
        throw "Missing build-linux toolchain and -SkipToolchain was set."
    }

    if (-not $SkipImageBuild) {
        & .\tools\pah\build-worker-image.ps1
        if ($LASTEXITCODE -ne 0) {
            throw "Failed to build p@h worker image."
        }
    }

    & .\tools\pah\prepare-wsl-client.ps1 -Distro $Distro -InstallDeps
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to prepare WSL p@h client."
    }

    if (-not $NoStart) {
        $StartLogPath = Join-Path $CheckoutDir "build-linux\pah-scripts\start-wsl-worker.ps1.log"
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $StartLogPath) | Out-Null
        try {
            & .\tools\pah\start-wsl-worker.ps1 -Distro $Distro -Cores $WorkerCores -Memory $WorkerMemory *>&1 |
                Tee-Object -FilePath $StartLogPath
            if ($LASTEXITCODE -ne 0) {
                Send-WorkerRuntimeLogs $CheckoutDir
                throw "Failed to start WSL p@h worker."
            }
        } catch {
            Send-WorkerRuntimeLogs $CheckoutDir
            throw
        }
    }

    $RepoWsl = ConvertTo-WslPath $CheckoutDir
    Start-Sleep -Seconds 5
    $PingOutput = & wsl.exe -d $Distro -- "$RepoWsl/vendor/decomp-permuter/.venv-linux/bin/python" "$RepoWsl/vendor/decomp-permuter/pah.py" ping 2>&1
    $PingOutput | ForEach-Object { Write-Host $_ }
    if ($LASTEXITCODE -ne 0 -or -not (($PingOutput -join "`n") -match "[1-9][0-9]* servers? online")) {
        Send-WorkerRuntimeLogs $CheckoutDir
        throw "p@h worker did not stay online after startup."
    }

    Write-Host "p@h worker bootstrap complete."
} finally {
    Pop-Location
}
