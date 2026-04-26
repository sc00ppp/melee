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
  `python tools/permute.py budget`
- Current common work area: `nonmatchings/`.

## Multi-agent / swarm protocol

The "mama Claude" sets strategy and triages hard cases; **subagents** (spawned via the Agent tool) are responsible for individual function attempts in parallel. The expected flow when you (a subagent) are dispatched:

1. **Briefing**: you'll be given a target function name and any prior context. Run `python tools/permute.py prep <func> -q --m2c --similar 3 --examples 2` for the standard package.
2. **Manual attempts**: try at most **2-3 source-shape variants**. Use the Permuter Boundary rules. Don't grind on register-allocation noise.
3. **If you believe match is 100%**: do NOT run `git commit` yourself. Run `python tools/permute.py commit-match <func>` — it re-verifies 100% in both objdiff AND report.json and refuses to commit otherwise. If it refuses, you don't actually have a match — report back. If it succeeds, report the SHA.
   - You may NOT use raw `git commit` for a "Match X" message. The wrapper is the only authorized path.
4. **If near-miss (≤15 instr off)** AND the remaining diff is permuter territory (register allocation, instruction scheduling, expression order — see Permuter Boundary): fire-and-forget to the cluster:
   - `python tools/permute.py diff <func> --auto-permute --cluster` — dispatches to the local p@h cluster, uses near-zero local CPU, doesn't count against the 2-concurrent local cap.
   - Without `--cluster` it runs locally at `-j 4` and counts against the cap. Use the local form only if you know the cluster controller isn't running.
   - Report "permuter launched [cluster], pid=X" and move on. Do NOT keep iterating with your own tokens once you've handed off — that's the whole point of the dispatch.
5. **If stuck (structural blocker, beyond 2-attempt scope)**: BEFORE reporting back, you MUST run `python tools/permute.py log-stuck <func> --tags=tag1,tag2 --diagnosis="…" --tried="…" --likely-fix="…"` to capture the diagnosis. This appends a structured entry to `decomp-notes.md` so future subagents working on similar functions (same embedding cluster) see it. Skipping this step throws away the work you just did. Common tags: `stack-offset`, `frame-size`, `regalloc`, `float-literal`, `cross-tu-globals`, `tu-data-osreport`, `tu-wide-data`, `data-symbols-missing`, `struct-split`, `paired-siblings`, `mwcc-aliasing`, `permuter-false-positive`, `rodata-typing`. Run `python tools/permute.py notes` to see the live tag inventory. Then report back.

6. **Permuter false-positive class**: if the function's diff is dominated by `@ha/@l` reloc-symbol mismatches (BSS-anchor: `bss.0+0xN` vs `lbl_X+0`; sdata2 float: `@N@sda21` vs named global; data anchor: `.data.0+0xN` vs `lbl_X`), DO NOT dispatch to the permuter — its scorer treats those as equivalent (post-link bytes match) but `report.json fuzzy` does not. Tag as `permuter-false-positive` + the layout class and `log-stuck` with the diagnosis instead.

**Optional escape hatch:** before reporting "stuck", run `python tools/permute.py notes <func>`. Returns a direct entry if your target has prior diagnostic notes, plus entries for embedding-similar functions (likely same blocker pattern). Or `notes --blocker <tag>` to filter by category (`stack-offset`, `regalloc`, `mwcc-aliasing`, `tu-data-osreport`, `cross-tu-globals`, `paired-siblings`, etc — run `notes` with no args to see all tags). The tool only surfaces relevant entries; don't read the raw `decomp-notes.md`.

**Hard-stop rules for subagents:**
- Never push to origin without explicit user approval.
- Never edit files outside `src/melee/`, `src/sysdolphin/`, or your specific assigned function (no tool changes, no .gitignore edits, etc).
- Never kill a permuter you didn't launch.
- If `git status --short` shows unexpected changes you don't recognize, **stop and report**.
- **Never run destructive working-tree ops.** This means NO `git stash` (push or pop), `git restore`, `git checkout -- <file>`, `git checkout .`, `git reset --hard`, `git clean -f`, `rm` on tracked files. The working tree is shared with mama Claude and other subagents — those commands clobber other agents' uncommitted work. If your edit broke the build, find what your edit changed and revert it surgically with the Edit tool, not with git. If `git status` looks unfamiliar (other agents' work), don't touch it — leave it alone and proceed within your assigned function only.
- **`commit-match` only commits the `.c` file by design.** If your match also requires a `.h` / `.static.h` change, REPORT that explicitly (file path + 1-line summary of the change). Mama Claude will land it in a follow-up commit. Do NOT raw-commit the header yourself.

**CPU budget rules (current host: Ryzen 5 5600X, 6c/12t):**
- Max 2 concurrent **local** permuters at `-j 4` (uses 8 of 12 logical cores). Cluster permuters do NOT count — use `--cluster` to bypass the cap when you have permuter-territory work.
- Single-permuter wall-clock cap: 60 min (cluster) — enforced by `python tools/permute.py reap`.
- Mama Claude can spawn up to 3 subagents in parallel — they don't all hit the CPU at once (mostly think + read), but their compile bursts can stack with active permuters. If the build feels slow, drop to 2.
- `python tools/permute.py budget` distinguishes [local] from [cluster] active jobs.

**Permuter loop (mama Claude periodically — pair with /loop or run between dispatches):**
1. `python tools/permute.py reap` — kills any permuter past 60min wall-clock OR silent (no log + no new outputs) for 15min. Frees slots and the cluster.
2. `python tools/permute.py harvest` — reports per-function status:
   - **HIT 100%**: a matching candidate exists in `nonmatchings/<func>/output-100-N`. Manual step: diff against base.c, port the change to `src/<file>.c`, then `commit-match <func>`. (Permuter outputs are preprocessed source; can't be copied verbatim.)
   - **PLATEAU**: best is <100% and no new outputs for 15min. Worth dispatching a fresh subagent against this function with the new best as starting context.
   - **PROGRESSING**: leave alone.
3. For each PLATEAU entry, dispatch a subagent with brief: "permuter plateaued at N% on <func>; check `nonmatchings/<func>/output-NN-K` (highest N) for the best candidate, diff against base.c to see what permuter found, then try a manual rewrite layered on top".

Tunables: `reap --wall-cap-min N --silent-cap-min N`, `harvest --plateau-min N`. Defaults work for most cases.

**Model tiering — empirical (revisit as data accumulates):**

The bottleneck for subagents is **iteration count**, not raw model speed. Each compile+diff cycle is 3-5s; a subagent that needs 10 attempts spends most of its time in tool calls regardless of model. Pick the model that converges in fewest attempts:

- **Haiku 4.5** — only for fully mechanical tasks (apply pattern X to file Y) WHERE THE 100% VERIFICATION CHECK IS HARD-CODED. Haiku has been observed to commit partial matches; only dispatch with explicit "do not commit unless `match: 100.0` in BOTH `permute.py diff` AND `report.json`" reinforcement.
- **Sonnet 4.6** — observed to over-iterate on novel cases (50-85 tool uses, 7-17 min). Use for genuinely-easy near-misses where the bug is obvious from the diff (off-by-ones, swapped args, motion-ID typos).
- **Opus 4.7** — for novel structural diagnoses, multi-file pattern discovery, anything where a wrong first guess wastes a lot of compile cycles. Often faster end-to-end than Sonnet despite being slower per-token because it converges in 1-2 attempts.
- **Mama Claude (Opus)** doesn't dispatch Opus subagents — escalations route back to mama directly.

**Hard cap:** subagent budget is **2 source-shape attempts**, not 3. If neither works, report and escalate. The third attempt almost always overlaps the diagnostic territory where mama Claude or permuter is the right tool anyway.

**Coordination via filesystem:**
- Active permuter pidfiles: `build-linux/permuter-<func>.pid` (WSL pid) and `.winpid` (Windows pid).
- Active permuter logs: `build-linux/permuter-<func>.log`.
- `python tools/permute.py budget` is the single source of truth; reaps stale pidfiles automatically.
- Permuter scratch dirs: `nonmatchings/<func>/`. A subagent should never touch a `nonmatchings/<other-func>/` it didn't create.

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

## Local p@h Cluster

- Private permuter@home Docker/WSL helpers live in `tools/pah/`; read `tools/pah/README.md` before touching them.
- Controller image: `melee-pah-controller:local`. Worker image: `melee-pah-worker:local`.
- Local controller state is under `build-linux/pah-controller-state/`; root `pah.conf` is ignored by git and contains p@h secret material.
- LAN worker bootstrap is `tools/pah/serve-worker-kit.ps1` on the controller PC, then the printed one-liner on the worker laptop.
- Windows-native p@h workers currently fail on Docker Desktop named pipes; use `tools/pah/start-wsl-worker.ps1` for local workers.
- The vendored p@h worker maps WSL `/mnt/c/...` source bind mounts to Docker Desktop's `/run/desktop/mnt/host/c/...` path when needed.
- Never stop a p@h worker, controller, or distributed client you did not launch.

## Gotchas

- `tools/decomp.py` (project's m2c wrapper) uses `argparse.REMAINDER`, so flags like `--no-copy` after the function name get forwarded to m2c and crash. Either pass flags before the function name, or just use `permute.py prep --m2c` which handles this correctly.
- m2c regenerates `build/ctx.c` on every call by default (~5s). `permute.py prep --m2c` caches via header mtime check.
- `permute.py picker` reads `build-linux/GALE01/report.json` — if you don't see fresh numbers, run a ninja first.
- `/mnt/c` is slow vs ext4: a single-file rebuild via wibo+mwcc is ~18s. The first full WSL ninja takes 20-30 min; incremental is fast.
- `build.ninja` is overwritten by `configure.py`. The current one is WSL/wibo-mode. To switch to Windows-native, re-run `configure.py` without `--wrapper`.
- Game files (`Dolphin-x64/`, `*.iso`, `sys/`) are gitignored locally — don't commit them.
