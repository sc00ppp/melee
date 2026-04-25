# Melee Decomp Agent Notes

## Environment

- Project root: `C:\Users\david\projects\melee` (also accessible from WSL at `/mnt/c/Users/david/projects/melee`).
- Build is WSL-backed and uses `build-linux/` (wibo + Linux PowerPC binutils). The checked-in `build.ninja` targets `build-linux`.
- For full builds, ninja must run inside WSL Ubuntu so wibo can launch the Windows mwcc binaries:
  `wsl -d Ubuntu -- bash -lc "cd /mnt/c/Users/david/projects/melee && ninja"`
- Native Windows tools (`build/tools/dtk.exe`, `build/tools/objdiff-cli.exe`) still live under `build/` — `permute.py` calls them directly from Windows.
- Python: use the system Python (`python` is on PATH after the user-PATH update). No top-level `.venv` exists; the only Python venvs are inside WSL (`vendor/decomp-permuter/.venv-linux/` and `.venv-embeddings/`).

## Health Check

- Full ninja:
  `wsl -d Ubuntu -- bash -lc "cd /mnt/c/Users/david/projects/melee && ninja"`
- Success line:
  `build-linux/GALE01/main.dol: OK`
- Quick "did our edit break anything" check:
  `python tools/permute.py check`
  (wraps the same ninja invocation; reports `SHA1 OK` or `SHA1 FAILED`).

## Daily-Driver: `tools/permute.py`

The wrapper for everything. Always invoked with system `python`, from the repo root.

- `python tools/permute.py prep <func>` — extract asm + show referenced symbol signatures. Pass `-q` to skip the asm dump, `--m2c` to include an m2c starting decompilation, `--examples N` for in-TU side-by-side examples, `--similar N` for embedding-based cross-TU matches. Usual briefing: `prep <func> -q --m2c --similar 3 --examples 2`.
- `python tools/permute.py diff <func>` — match% + per-instruction diff. `--auto-permute` launches background permuter when the near-miss is below `--permute-threshold` mismatched instructions (default 15).
- `python tools/permute.py picker [--mode untouched|in_progress|all] [--max-size N] [--limit N]` — list candidates from `report.json`, sorted by size. Use `--mode in_progress` to find near-misses (fastest wins).
- `python tools/permute.py permute <func>` — set up `nonmatchings/<func>/` and print the permuter run command (does not auto-launch).
- `python tools/permute.py permute-stop <func>` — kill a backgrounded permuter.
- `python tools/permute.py index-embeddings` — one-time, builds the function-similarity embedding index (~3-5 min on the GPU). Stored at `build-linux/embeddings.npz`.

## Permuter Boundary

- Do a short manual pass first: confirm the function's types, fields, constants, calls, and control flow are semantically right.
- Run a focused diff:
  `python tools/permute.py diff <function>`
- Switch to permuter after 2-4 manual source-shape attempts if the remaining diff is mostly register allocation, temp lifetimes, instruction scheduling, expression order, or hoisting/sinking small constants.
- Prefer mismatch count and mismatch kind over percentage. A tiny function at 80-95% can be permuter-ready if only a few register/order choices remain. A large function at 99% may still need manual work if structure is wrong.
- Do not keep hand-shuffling locals just to get `r4` vs `r7`, avoid `lhau`, or move `li r0, 0`; those are good permuter cases.
- Do not use permuter for false diffs caused by equivalent BSS/global base symbols. Verify whether the source really needs changing first.

## Concurrency

- Other agents may be editing files or running permuters.
- Always run `git status --short` before edits.
- Do not revert user or other-agent changes.
- Check existing background permuters before starting duplicate runs:
  `wsl -d Ubuntu -- bash -c 'pgrep -af permuter'`
- Current common work area: `nonmatchings/`.

## Installed Tooling

- WSL Ubuntu (with sudo password — see user)
- `build/tools/dtk.exe` — Windows-side dtk (used by `permute.py` for asm extraction)
- `build/tools/objdiff-cli.exe` — Windows-side objdiff (used by `permute.py diff`)
- `build-linux/wibo` — Linux PE loader, runs the Windows mwcc binaries inside WSL
- `build-linux/binutils/powerpc-eabi-*` — Linux PowerPC binutils (as, objdump, etc.)
- `build-linux/compilers/GC/<version>/mwcceppc.exe` — auto-fetched per-TU compilers
- `vendor/decomp-permuter/` — vendored, with patches for Windows path handling and PowerPC prelude. Linux venv at `vendor/decomp-permuter/.venv-linux/`.
- `.venv-embeddings/` — separate Linux venv with torch + transformers for the jina embedding model.
- System Python deps installed via `pip install --user`: `pyelftools`, `m2c`, `pcpp`, `pyperclip`, `pygments`, `graphviz`, `ninja`, `requests`.

## Gotchas

- `tools/decomp.py` (project's m2c wrapper) uses `argparse.REMAINDER`, so flags like `--no-copy` after the function name get forwarded to m2c and crash. Either pass flags before the function name, or just use `permute.py prep --m2c` which handles this correctly.
- m2c regenerates `build/ctx.c` on every call by default (~5s). `permute.py prep --m2c` caches via header mtime check.
- `permute.py picker` reads `build-linux/GALE01/report.json` — if you don't see fresh numbers, run a ninja first.
- `/mnt/c` is slow vs ext4: a single-file rebuild via wibo+mwcc is ~18s. The first full WSL ninja takes 20-30 min; incremental is fast.
- `build.ninja` is overwritten by `configure.py`. The current one is WSL/wibo-mode. To switch to Windows-native, re-run `configure.py` without `--wrapper`.
- Game files (`Dolphin-x64/`, `*.iso`, `sys/`) are gitignored locally — don't commit them.
