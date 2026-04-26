param(
    [int] $Port = 8123,
    [string] $KitDir = "build-linux\pah-worker-kit",
    [string] $BootstrapBaseUrl = "",
    [string] $ServerAddress = ""
)

$ErrorActionPreference = "Stop"

try {
    $Addresses = Get-NetIPAddress -AddressFamily IPv4 |
        Where-Object {
            $_.IPAddress -notlike "127.*" -and
            $_.IPAddress -notlike "169.254.*" -and
            $_.IPAddress -notlike "172.*" -and
            $_.IPAddress -notlike "192.168.56.*" -and
            $_.PrefixOrigin -ne "WellKnown"
        } |
        Select-Object -ExpandProperty IPAddress
} catch {
    $Addresses = ipconfig |
        Select-String "IPv4 Address" |
        ForEach-Object { ($_ -split ":", 2)[1].Trim() } |
        Where-Object {
            $_ -notlike "127.*" -and
            $_ -notlike "169.254.*" -and
            $_ -notlike "172.*" -and
            $_ -notlike "192.168.56.*"
        }
}

if (-not $Addresses) {
    $Addresses = @("<controller-lan-ip>")
}

if (-not $ServerAddress -and $Addresses.Count -eq 1 -and $Addresses[0] -ne "<controller-lan-ip>") {
    $ServerAddress = "$($Addresses[0]):12321"
}

& (Join-Path $PSScriptRoot "prepare-worker-kit.ps1") -KitDir $KitDir -ServerAddress $ServerAddress

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
$KitPath = (Resolve-Path (Join-Path $RepoRoot $KitDir)).Path

if ($ServerAddress) {
    Write-Host "Worker kit server_address: $ServerAddress"
} else {
    Write-Warning "Worker kit is using the server_address already present in pah.conf."
}

Write-Host ""
Write-Host "Run one of these on a Windows worker laptop in PowerShell:"
foreach ($Address in $Addresses) {
    $BaseUrl = if ($BootstrapBaseUrl) { $BootstrapBaseUrl } else { "http://${Address}:${Port}" }
    $BootstrapUrl = "$BaseUrl/tools/pah/bootstrap-worker.ps1"
    $KitUrl = "http://${Address}:${Port}/pah-worker-kit.zip"
    $UploadUrl = "http://${Address}:${Port}/upload"
    Write-Host ""
    Write-Host "powershell -ExecutionPolicy Bypass -NoProfile -Command `"irm $BootstrapUrl -OutFile `$env:TEMP\pah-bootstrap.ps1; & `$env:TEMP\pah-bootstrap.ps1 -KitUrl $KitUrl -UploadUrl $UploadUrl -Cores 0 -Memory 0 -InstallPrereqs -InstallWslPackages`""
}

Write-Host ""
Write-Host "Run one of these on a Linux worker shell:"
foreach ($Address in $Addresses) {
    $BaseUrl = if ($BootstrapBaseUrl) { $BootstrapBaseUrl } else { "http://${Address}:${Port}" }
    $BootstrapUrl = "$BaseUrl/tools/pah/bootstrap-worker-linux.sh"
    $KitUrl = "http://${Address}:${Port}/pah-worker-kit.zip"
    $UploadUrl = "http://${Address}:${Port}/upload"
    Write-Host ""
    Write-Host "bash -c `"`$(curl -fsSL $BootstrapUrl)`" -- --kit-url $KitUrl --upload-url $UploadUrl --cores 0 --memory 0 --install-packages"
}

Write-Host ""
Write-Host "Serving $KitPath on http://0.0.0.0:$Port/"
Write-Host "Worker failure logs will be uploaded to $(Join-Path $KitPath 'uploads')"
Write-Host "Leave this window open until the laptop finishes bootstrapping."

Push-Location $KitPath
try {
    python (Join-Path $PSScriptRoot "pah-kit-server.py") --directory $KitPath --port $Port --bind 0.0.0.0
} finally {
    Pop-Location
}
