# Local permuter@home Setup

This folder contains a local `permuter@home` setup for using spare LAN machines
as private `decomp-permuter` workers.

## Build Images

Build the worker image from the repo root in PowerShell:

```powershell
.\tools\pah\build-worker-image.ps1
```

Smoke test the image against an imported nonmatching:

```powershell
.\tools\pah\smoke-worker-image.ps1
```

Build the controller image:

```powershell
.\tools\pah\build-controller-image.ps1
```

The build context is generated under `build-linux\pah-worker-context`, which is
ignored by git. It copies only the Linux-side permuter toolchain needed inside
the sandbox:

- `build-linux/wibo`
- `build-linux/binutils`
- `build-linux/tools/sjiswrap.exe`
- `build-linux/compilers/GC`
- `vendor/decomp-permuter/perm_pycparser`
- `vendor/decomp-permuter/default_weights.toml`

The image intentionally mirrors the relative `build-linux/...` paths used by
the generated `nonmatchings/<func>/compile.sh` scripts. It also puts
`/build-linux/binutils` on `PATH` so `powerpc-eabi-objdump` is available to the
permuter scorer.

Do not publish this image. It contains proprietary compiler binaries.

## Controller

Initialize local controller state and root `pah.conf`. For same-PC testing, the
default loopback address is fine:

```powershell
.\tools\pah\init-controller-state.ps1
```

For LAN workers, initialize with this PC's LAN address instead:

```powershell
.\tools\pah\init-controller-state.ps1 -ServerAddress "192.168.x.x:12321"
```

Start the controller in the foreground:

```powershell
.\tools\pah\start-controller.ps1
```

Or run it detached so it is easy to stop later:

```powershell
.\tools\pah\start-controller.ps1 -Detach
.\tools\pah\stop-controller.ps1
```

## WSL Worker On This PC

Windows-native `pah.py run-server` currently fails against Docker Desktop's
named pipe, so run workers through WSL/Linux.

Prepare the WSL client helpers once:

```powershell
.\tools\pah\prepare-wsl-client.ps1 -InstallDeps
```

Start and stop a local WSL worker:

```powershell
.\tools\pah\start-wsl-worker.ps1 -Cores 0 -Memory 0
.\tools\pah\stop-wsl-worker.ps1
```

`-Cores 0` means all logical cores. `-Memory 0` means about 75% of system RAM.

Check controller/worker health:

```powershell
vendor\decomp-permuter\.venv\Scripts\python.exe vendor\decomp-permuter\pah.py ping
```

Run a distributed permuter client from WSL:

```powershell
.\tools\pah\run-distributed-permuter.ps1 nonmatchings\ftCo_800D72A0 -PermuterArgs @("--best-only")
```

For a bounded smoke test, add a timeout:

```powershell
.\tools\pah\run-distributed-permuter.ps1 nonmatchings\ftCo_800D72A0 -TimeoutSeconds 25 -PermuterArgs @("--best-only", "--pah-debug")
```

For a real long-running job, omit `--best-only` and `-TimeoutSeconds`, then stop
it the same way you stop normal permuters.

## Other LAN Machines

Each worker machine needs Docker, Python, this repo checkout, the normal
`build-linux` toolchain, and a copy of `pah.conf` whose `server_address` points
at the controller PC's LAN IP.

On a Windows worker, the host-side p@h process runs through WSL:

```powershell
.\tools\pah\build-worker-image.ps1
.\tools\pah\prepare-wsl-client.ps1 -InstallDeps
.\tools\pah\start-wsl-worker.ps1 -Cores 0 -Memory 0
```

On a Linux worker, no WSL is involved:

```bash
tools/pah/build-worker-image.sh
tools/pah/prepare-linux-client.sh
CORES=0 MEMORY=0 tools/pah/start-linux-worker.sh
```

No router access is needed for same-LAN workers. You only need the controller
PC's local firewall to allow inbound TCP on the controller port, default
`12321`.

## One-command LAN Bootstrap

On the controller PC, initialize `pah.conf` with this PC's LAN IP, then serve a
small worker kit:

```powershell
.\tools\pah\init-controller-state.ps1 -ServerAddress "192.168.x.x:12321"
.\tools\pah\start-controller.ps1 -Detach
.\tools\pah\serve-worker-kit.ps1
```

If controller state already exists, you can skip reinitializing and pass the LAN
address when serving the worker kit:

```powershell
.\tools\pah\start-controller.ps1 -Detach
.\tools\pah\serve-worker-kit.ps1 -ServerAddress "192.168.x.x:12321"
```

`serve-worker-kit.ps1` prints a PowerShell one-liner for the laptop. Run that
one-liner on the Windows worker laptop. It will:

- fetch `bootstrap-worker.ps1` from this controller PC over LAN
- fetch the private `pah.conf` kit from this controller PC over LAN
- try to install missing Git/WSL/Docker prerequisites when run with
  `-InstallPrereqs`
- clone or update `https://github.com/davidfeira/meleeDecomp.git`
- overlay the current local `tools/pah` scripts from the LAN kit
- copy the generated `pah.conf`
- prepare the WSL worker toolchain if needed, without requiring `orig/GALE01/sys/main.dol`
- build `melee-pah-worker:local`
- prepare the WSL Python p@h environment
- start the WSL worker

The printed worker commands pass `0` for cores and memory. That means "use all
logical CPU cores" and "cap the evaluator around 75% of system RAM" on the
worker machine.

Use `-InstallWslPackages` on the laptop bootstrap if Ubuntu still needs
`python3-venv`, `ninja`, or `gcc`.

The same server also prints a Linux one-liner. On a Linux worker, that command
fetches `bootstrap-worker-linux.sh` from this controller PC over LAN, downloads the private LAN kit,
optionally installs packages, builds the same Docker worker image, and starts
`pah.py run-server` directly against the host Docker daemon.

The kit server accepts failure-log uploads. If a worker bootstrap fails, check:

```powershell
build-linux\pah-worker-kit\uploads\
```

For Windows workers, failed post-start health checks also upload
`pah-worker-wsl-root-*.out.log` and `pah-worker-wsl-root-*.err.log`.

If you want the worker to fetch bootstrap scripts from GitHub instead of the
LAN server, pass:

```powershell
.\tools\pah\serve-worker-kit.ps1 -BootstrapBaseUrl "https://raw.githubusercontent.com/davidfeira/meleeDecomp/master" -ServerAddress "192.168.x.x:12321"
```

## Notes

- Docker/Desktop or the Linux Docker daemon must be running before building the
  image.
- For WSL-based workers, enable Docker Desktop WSL integration for Ubuntu. The
  start script auto-detects the Docker socket, but Docker Desktop still needs to
  expose one inside that distro.
- On Windows, Docker handles the sandbox, but the p@h worker host process still
  runs in WSL. Native Windows workers currently fail on Docker Desktop's named
  pipe path.
- Native Linux worker machines do not need WSL; they need Docker, Python, and
  the same repo/toolchain layout.
- Docker makes the evaluator sandbox mostly system-agnostic. It does not remove
  the need for a small host-side p@h process, a Docker daemon/socket, and the
  repo/toolchain files used to build the worker image.
- `prepare-wsl-client.ps1` creates a local `cpp` shim because the WSL permuter
  expects `cpp` on `PATH`; the shim forwards to `gcc -E`.
- The vendored p@h worker path handling maps WSL `/mnt/c/...` bind mounts to
  Docker Desktop's `/run/desktop/mnt/host/c/...` path when `DOCKER_HOST` points
  at Docker Desktop.
- `pah.conf` is local secret material and is intentionally ignored by git.
