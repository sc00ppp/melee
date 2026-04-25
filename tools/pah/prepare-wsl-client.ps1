param(
    [string] $Distro = "Ubuntu",
    [switch] $InstallDeps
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
$ShimDir = Join-Path $RepoRoot "build-linux\pah-shims"
$ShimPath = Join-Path $ShimDir "cpp"

New-Item -ItemType Directory -Force -Path $ShimDir | Out-Null
Set-Content -LiteralPath $ShimPath -Encoding ASCII -NoNewline -Value "#!/usr/bin/env bash`nexec gcc -E `"`$@`"`n"

& wsl.exe -d $Distro -- chmod +x "$RepoWsl/build-linux/pah-shims/cpp"
if ($LASTEXITCODE -ne 0) {
    throw "Failed to chmod the WSL cpp shim."
}

$Python = "$RepoWsl/vendor/decomp-permuter/.venv-linux/bin/python"
$PythonPath = Join-Path $RepoRoot "vendor\decomp-permuter\.venv-linux\bin\python"

if (-not (Test-Path $PythonPath)) {
    & wsl.exe -d $Distro -- python3 -m venv "$RepoWsl/vendor/decomp-permuter/.venv-linux"
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to create WSL Python venv. In Ubuntu, install python3-venv, then retry."
    }
}

if ($InstallDeps) {
    & wsl.exe -d $Distro -- $Python -m pip install pynacl docker toml Levenshtein
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to install WSL p@h Python dependencies."
    }
}

& wsl.exe -d $Distro -- $Python -c 'import nacl, docker, toml, Levenshtein; print(1)'
if ($LASTEXITCODE -ne 0) {
    throw "Missing WSL p@h Python deps. Re-run with -InstallDeps."
}

Write-Host "Prepared WSL p@h client helpers."
