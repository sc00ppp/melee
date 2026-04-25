param(
    [string] $ImageName = "melee-pah-worker:local",
    [string] $CaseDir = "nonmatchings\ftCo_800D72A0"
)

$ErrorActionPreference = "Stop"

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
$CasePath = (Resolve-Path (Join-Path $RepoRoot $CaseDir)).Path
$DockerCasePath = $CasePath -replace "\\", "/"

docker run --rm `
    -v "${DockerCasePath}:/case:ro" `
    $ImageName `
    bash -c "cd / && sed '/^cd \/mnt\/c\//d' /case/compile.sh > /tmp/compile.sh && chmod +x /tmp/compile.sh && touch /tmp/out.o && /tmp/compile.sh /case/base.c -o /tmp/out.o && powerpc-eabi-objdump -dr -EB -mpowerpc -M broadway /tmp/out.o >/tmp/out.dump && test -s /tmp/out.dump"
