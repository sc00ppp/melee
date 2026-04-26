# Decomp Investigation Notes

Living document of partial diagnoses on near-miss functions. Each entry is a
function we attempted but couldn't close to 100%. The point is to capture
the *diagnosis* so the next attempt (human, agent, or permuter) starts from
where we stopped instead of rediscovering.

**Format:** one section per function. Include the **target** (which symbols /
addresses the original wants), what fix worked partially, and what's blocking
the last few mismatches.

---

## ftCo_800D72A0 (`src/melee/ft/chara/ftCommon/ftCo_Attack100.c`)

- **Tags:** `regalloc`
- **Best fuzzy:** 97% (Opus mama, register allocation issue)
- **Structure:** correct. Function checks if `fp->motion_id` is in either of two ranges defined by `fp->x2D0->{x2C, x30, x28}`. C body produced is semantically right; both `if` blocks identical structure.
- **Blocker:** mwcc allocates registers differently for the two structurally-identical `if` blocks. Block 1 uses r5/r6/r0; block 2 should use r5/r6/r0 (target) but mwcc picks r4/r3/r0 (ours).
- **Tried:**
  - Sharing a `start` local across blocks: worse
  - `||` over both conditions: worse (89%)
  - PAD_STACK variants: no effect
  - Permuter ~95k iterations: no match found
- **Likely fix:** permuter with a different starting C shape, OR a real mwcc-internal trick (maybe `volatile` on motion_id reload).

## HSD_CObjGetViewingMtxPtr + HSD_CObjGetInvViewingMtxPtr (`src/sysdolphin/baselib/cobj.c`) — paired frame-size

- **Tags:** `stack-offset`, `frame-size`, `paired-siblings`
- **Best fuzzy:** 99.89% (Opus subagent — escalated, no commit)
- **Diagnosis:** Frame size delta — target wants `0x60`, base produces `0x48` (24 bytes short). All 11 mismatches are stwu / r31-save / Vec3-offsets shifted by `0x18`. Instruction count + opcodes already match — mwcc inlines `HSD_CObjSetupViewingMtx` correctly, just under-reserves stack by 24 bytes.
- **Tried:** manual inline of SetupViewingMtx body (regressed — mwcc also inlined `HSD_CObjGetUpVector`); 2 unused `Vec3 dummy` locals (frame grew to 0x60 but real Vec3 live locals stayed at low offsets, dummies took the high slots — 6 mismatches remained). Both reverted.
- **Likely fix:** an originally-referenced "unused" local that escapes DCE, or `FORCE_PAD_STACK_*` macro variant.
- **Sibling:** `HSD_CObjGetInvViewingMtxPtr` has identical 0x48-vs-0x60 frame diff — same fix should apply.

## ftCo_CapturePulledHi_Phys (`src/melee/ft/chara/ftCommon/ftCo_Attack100.c`)

- **Tags:** `stack-offset`, `frame-size`
- **Best fuzzy:** 78% (Opus mama)
- **Sibling pattern:** `fn_800DAC78` (line ~1797 in same file) is essentially identical, uses `PAD_STACK(8)` and matches at frame 0x40.
- **Our function frame:** target is **0x50** (16 bytes more than sibling). With our locals declared in same order as `fn_800DAC78`, the locals end up at the wrong stack offsets.
- **Blocker:** the extra 0x10 bytes of frame in target. Can't reproduce via PAD_STACK alone (`PAD_STACK(N)` declared in the body either fails to compile or pushes locals to wrong addresses). Adding an unused `Vec3` is DCE'd by mwcc.
- **Likely fix:** a specific local declaration the original had — maybe a `Vec3 unused` that's actually referenced somewhere in a way mwcc can't remove. Or `FORCE_PAD_STACK_*` (which creates fake .rodata).

## grVenom_802052E0 (`src/melee/gr/grvenom.c`)

- **Tags:** `stack-offset`, `float-literal`, `permuter-false-positive`
- **Best fuzzy:** 99.92% — confirmed unreachable from function-level mutations.
- **Permuter status:** found 125+ score-0 outputs (cluster, ~24k iterations). Tried 3 ports (declaration reorder, math rewrite `data_idx*12 → 6*(data_idx*2)`, double-promote `0.0F→0.0`). All compiled to byte-different output; fuzzy stayed 99.92% across attempts.
- **Why permuter helps less than expected:** the 99.92% ceiling comes from `0.0F` being emitted as `@275@sda21` instead of using extern `grVe_804DB740`. That's a literal-pool layout decision driven by what other floats this TU already references. Function-level rewrites can't move it.
- **NOT a gr/ TU-data-pattern function** — it has no OSReport call.
- **Tried fix that improved strict (NOT fuzzy):** caching `0.0F` extern in a local: `f32 zero = grVe_804DB740;`. Eliminated symbol-relocation diff for the float literal.
- **Blocker:** Vec3 stack offset shifted 4 bytes (target sp+0x24, ours sp+0x28). Frame 0x48 in both; extra unused locals get DCE'd. PAD_STACK shifted it the wrong direction.
- **Likely fix:** permuter — pure stack-offset register-allocation noise.

## fn_80185E34 + fn_80186080 (`src/melee/gm/gm_1832.c`) — paired by struct-split + data-symbols

- **Tags:** `struct-split`, `data-symbols-missing`, `paired-siblings`
- **Best fuzzy:** 99.93% / 99.987% (Opus subagents, escalated, no commits)
- **Shared blocker (gm_1832 TU-wide):**
  - Struct `lbl_804735E8` should split at offset 0xA4 → `lbl_804735E8` (0xA4 bytes) + `lbl_8047368C` (0x24 bytes, drop `pad_104[0x54]`). Mechanical fix; **fuzzy unchanged** because objdiff already treats these as equivalent.
  - Literal-pool floats `lbl_804DA540`, `lbl_804DA55C`, `lbl_804DA570`, `lbl_804DA574` need named static globals at exact addresses. Plus filler symbols `lbl_803D9420`, `lbl_803D942C`, `lbl_803D9438` (last has 0x24 bytes of unknown content).
- **Likely fix:** disassemble `.data` from `orig/GALE01/sys/main.dol` at the right offsets to recover the filler contents, then declare the named float globals in the file. Multi-symbol RE work; closes both functions (and probably more in this TU).

## fn_80186080 (`src/melee/gm/gm_1832.c`)

- **Tags:** `struct-split`, `data-symbols-missing`
- **Best fuzzy:** 99.987% (Opus subagent)
- **Structure improvement:** the unified `lbl_804735E8` struct should be split into two — `lbl_804735E8` (size 0xA4, fields x40..xE3) and `lbl_8047368C` (size 0x24, fields xE4..x103, dropping the obsolete `pad_104[0x54]`). Updating the 112 field references is mechanical. This fixes 3 strict mismatches but **fuzzy is unchanged** because objdiff already treated those as equivalent.
- **Remaining blocker (closes the 0.013% fuzzy gap):** inline literals `"SdIntro.dat"`, `"SIS_IntroData"`, `0.0f`, `640.0f`, `480.0f` need to become named static globals at exact addresses `0x803D945C`, `0x803D9468`, `0x804DA540`, `0x804DA570`, `0x804DA574`. Plus intermediate fillers `lbl_803D9420` (size 0x9 string), `lbl_803D942C` (size 0x9 string), `lbl_803D9438` (size 0x24, content unknown).
- **What's missing:** the contents of `lbl_803D9438` aren't in `config/GALE01/symbols.txt`. Reverse-engineering this requires inspecting the original game's data section directly (e.g., disassembling `.data` from `orig/GALE01/sys/main.dol` at the right offsets).

## grKinokoRoute_80208564 (`src/melee/gr/grkinokoroute.c`)

- **Tags:** `stack-offset`, `float-literal`, `rodata-typing`
- **Best fuzzy:** 99.97% (Opus subagent, eliminated 5 of 8 strict mismatches)
- **Float externs:** declare `extern f32 grNKr_804DB854; extern f32 grNKr_804DB878;` and replace inline `0.0F`/`7.0F` literals with these. Fixes 5 of the 8 mismatches.
- **Typed rodata symbol:** `static const grNKr_DepthArr grNKr_803B82F4 = {{1,...,51}};` (typedef'd struct), with local struct copy via cast. Eliminates the relocation diff for the depth array.
- **Blocker:** 3 remaining stack-offset shifts (4 bytes off — target sp+0x10, ours sp+0xc): `addi r6, r1, 0x4` should be `0x8`, `addi r28, r1, 0xc` should be `0x10`, plus a related `subi`. The depths-related local needs to start at `r1+0x10` instead of `r1+0xc`. mwcc DSE eats unused locals so padding doesn't help.
- **Likely fix:** permuter — this is stack-allocation noise.

## lbArchive_80017040 + lbArchive_800171CC (`src/melee/lb/lbarchive.c`) — paired regalloc

- **Tags:** `stack-offset`, `paired-siblings`
- **Best fuzzy:** 99.93% / 99.92% (Opus subagent — cluster permuter launched, identical structure)
- **Diagnosis:** Pure stack-offset shift, all 7 mismatches are exactly 4 bytes off (target wants 0x7c/0x80/0x84/0x88; base has 0x80/0x84/0x88/0x8c). The va_list area, length slot, and arg spill positions are uniformly off.
- **Tried:** `u8 _[4]` padding (grew frame wrong direction), inlining `lbArchive_LoadArchive` body (broke register allocation entirely). Both reverted.
- **Likely fix:** permuter (registered allocation territory). Sibling `lbArchive_800171CC` is structurally identical (only difference: calls `lbArchive_vLoadSections` vs `_vLoadSectionsFatal`) — same fix should apply once found.

## lb_8001BE30 + lb_8001BF04 + lb_8001BB48 (`src/melee/lb/lbcardnew.c`) — paired stack frame size

- **Tags:** `stack-offset`, `frame-size`, `paired-siblings`
- **Best fuzzy:** 99.91% / 99.91% / 96.15% (Opus subagent — cluster permuter dispatched on BE30)
- **Diagnosis:** Stack frame size delta — target wants `0x40`, base produces `0x48` (8 bytes excess from mwcc temp/spill behavior, not source shape). All three siblings share the same `setup_task(N, M) + assignments` pattern. BB48 also has register-naming diffs on top.
- **Tried (BE30):** `u8 _[8]` pad and hoisting `task` local — both pushed frame to `0x50` (wrong direction). Reverted.
- **Likely fix:** if permuter finds the right shape for BE30, it should port directly to BF04 (identical structure). BB48 is more complex but shares the stack-size delta. `lb_8001BA44` is a thin wrapper, unrelated.

## ftCo_80093BC0 (`src/melee/ft/chara/ftCommon/ftCo_Guard.c`) — stack-offset + float-literal

- **Tags:** `stack-offset`, `float-literal`, `permuter-false-positive`
- **Best fuzzy:** 99.91% (Opus subagent — cluster permuter dispatched, score=0 outputs are linker-equivalent but objdiff still flags reloc-symbol mismatch)
- **Diagnosis:** 10 mismatches across two issues:
  1. AbsorbDesc stack offset shifted by +4 (target `r1+0x14`, ours `r1+0x10`) from inlined `ftCo_80092450`.
  2. Float constants `1.0f`/`0.0f` use named SDA2 globals `ftCo_804D8568`/`ftCo_804D8538` in target vs anonymous `@289`/`@212` literal pool in ours.
- **Tried:** `u8 _[4] = {0}` filler — mwcc optimized away, no change. Cluster permuter dispatched.
- **Likely fix:** declare named float globals matching `ftCo_804D8538/8568` and refer to them; permuter for the stack-offset side.

## Exception_ReportStackTrace (`src/sysdolphin/baselib/particle.c`)

- **Tags:** `tu-data-osreport`, `data-symbols-missing`
- **Best fuzzy:** 99.94% (Opus subagent — escalated, no commit)
- **Diagnosis:** 5 ARG_MISMATCH on the OSReport string-pool anchor. Target anchors via existing `lbl_8040AB00` with offsets `0x8CC/0x904/0x924`; base anchors via `...data.0` with offsets `0x5B4/0x5E0/0x600`. Function source is correct.
- **Likely fix:** merge surrounding data declarations + the OSReport format strings into one combined struct so mwcc anchors via `lbl_8040AB00`. Multi-symbol restructure, beyond single-function scope. Similar to gr/ TU-data pattern but with a different anchor symbol.

## DevText_Create (`src/melee/if/textlib.c`) — cross-TU refactor

- **Tags:** `cross-tu-globals`
- **Best fuzzy:** 99.98% (Opus subagent — escalated, no commit)
- **Diagnosis:** 17 mismatches dominated by symbol relocations pointing to the wrong TU. Our build references `white`/`red`/`green`/`blue`/`devtext_drawlist`/`devtext_poolhead` (currently in `textlib.c`) while target wants `un_804DDC8C/90/94/98` and `un_804D6E18/38` plus `@163`/`@186`-`@190` literals. Plus a 1-byte PAD_STACK offset.
- **Root cause:** `config/GALE01/splits.txt:3982` shows `melee/if/textlib.c` has only `.text` + `.bss`. The `sdata2` range `0x804DDBA8..DCC8` (where white/red/green/blue live in target at DC8C-DC98 + floats at DC9C/DCA0) belongs to `melee/if/if_2FC93.c` (splits.txt:3949). OSReport/__assert string args and the drawlist/poolhead globals also belong there.
- **Likely fix:** move `GXColor white/red/green/blue` (textlib.c lines 55-58) plus `devtext_drawlist` and `devtext_poolhead` into `if_2FC93.c`, change to `extern` in textlib.c. Cross-TU edit — out of scope for single-function subagent.

## grIceMt_801F71E8 (`src/melee/gr/gricemt.c`) — TU-wide problem

- **Tags:** `tu-wide-data`
- **Best fuzzy:** 99.95% (Opus subagent, attempted gr/ pattern, no improvement)
- **Diagnosis:** NOT a single-function fix. The whole TU has ~1.1KB of missing data symbols — `grIm_803E40B0` should span 0x494 bytes (target) but source has only 30 bytes. This pushes ALL downstream symbols (`grIm_803E4544`, `grIm_803E4718`, format strings, etc) to wrong offsets, rippling through 20+ functions in this TU that are all below 100%.
- **Likely fix:** wholesale data section RE — populate `grIm_803E40B0` (s16 array per usage pattern), `grIm_803E4544` (0x1B4 bytes of s16 indices), and the actual StageData fields. Single-function attempts here are doomed; needs a multi-function effort.

## grOldPupupu_802108B4 (`src/melee/gr/groldpupupu.c`)

- **Tags:** `data-symbols-missing`
- **Best fuzzy:** 92.65% (Haiku subagent attempted, reverted)
- **NOT a clean gr/ pattern instance** — strings need to be at frame-relative offsets `r31+0xf4` and `r31+0x118` (very different layout from other gr/ functions). Standard global symbol declarations produce addresses at `r31+0x0` or `r31+0x24`.
- **Blocker:** no `StageData` global to wrap (vs other gr/ files that have one to extend). Layout requires understanding how the linker places strings in `groldpupupu.o` specifically.
- **Likely fix:** non-trivial reverse-engineering of the data section.

## grCorneria_801DD534 (`src/melee/gr/grcorneria.c`)

- **Tags:** `tu-data-osreport`, `stack-offset`
- **Best fuzzy:** 99.95% (Haiku subagent attempted, reverted x2)
- **Status:** Haiku failed twice to improve from baseline 99.78%. gr/ pattern partly applied but stack frame size + 2 data offsets remain wrong.
- **Likely path:** retry with Opus and the pattern from `940801c05` / `842c69cbb` references; structurally similar to the closed gr/ cases.

## it_8027B288 (`src/melee/it/it_2725.c`)

- **Tags:** `mwcc-aliasing`, `stack-offset`
- **Best fuzzy:** 99.93% (Sonnet subagent, escalated)
- **Blocker:** mwcc `-O4,p` merges two `union Struct2070` stack slots (`spC` and `sp14`) because it can prove `sp14 == spC`. Target keeps them separate, ours alias them. 3 strict mismatches all stack-offset related.
- **Cross-cutting:** the same issue affects `ft_800895E0` in `src/melee/ft/ft_0892.c` (identical 2-mismatch subset).
- **Likely fix:** permuter with a source shape mwcc can't alias-optimize, OR an `asm volatile` inline hint that breaks aliasing.

## it_802775F0 (`src/melee/it/it_2725.c`)

- **Tags:** `float-literal`
- **Best fuzzy:** 99.97% (mama tried, didn't push)
- **Blocker:** float literal `@293@sda21` should be `it_804DC73C@sda21` — needs a named float global with an explicit declaration so mwcc emits it as a separate symbol rather than a placeholder. Multiple float refs at related addresses.
- **Likely fix:** declare the floats as named externs (similar to grVenom/grKinokoRoute pattern), wire the C to use those.

## fn_80186EFC (`src/melee/gm/gm_1832.c`) — cross-tu-globals + permuter-false-positive

- **Tags:** `cross-tu-globals`, `permuter-false-positive`
- **Best fuzzy:** 99.8571%
- **Diagnosis:** 2 BSS-anchor mismatches: target uses lbl_804736B0@ha direct, ours emits ...bss.0@ha + 0x158 because lbl_804735A8 (0x40) and lbl_804735E8 (0x118) are grouped into same BSS group ahead of it. Strict-instruction reaches 100% with int* x4 = &state->x4 wrapper, but report.json fuzzy stays at 96.21% because reloc symbol differs.
- **Tried:** int* x4 = &state->x4 pointer-into-field hint (got strict 100% but not fuzzy); cluster permuter ran 40k+ iterations and emitted score=0 outputs that were linker-equivalent but objdiff still flagged reloc symbol mismatch.
- **Likely fix:** TU-wide BSS layout fix in gm_1832.c: declare lbl_8047368C (0x24) before lbl_804736B0; ensure lbl_804735E8 has size 0xA4. Multi-function cross-TU work.

## gm_80173754 (`src/melee/gm/gm_16F1.c`) — cross-tu-globals + permuter-false-positive

- **Tags:** `cross-tu-globals`, `permuter-false-positive`
- **Best fuzzy:** 99.8788%
- **Diagnosis:** 9 BSS-anchor mismatches all from MWCC choosing lbl_8046DBC8 (= bss.0, first BSS symbol) as anchor; target wants lbl_8046DBD8@ha + 0x0 (offset diff 0x10). Source already uses tmp = &lbl_8046DBD8 pointer trick — doesn't help because anchor is determined by BSS variable ordering, not pointer use.
- **Tried:** pointer trick already in source; permuter ran 19k+ iterations, found score=0 outputs that turned out linker-equivalent but objdiff flags reloc-symbol diff.
- **Likely fix:** reorder BSS so lbl_8046DBD8 lands before lbl_8046DBC8, OR insert intervening BSS variables that push lbl_8046DBD8 to offset 0x10 within bss.0. Cross-TU layout work.


## Cross-cutting observations (use these as priors)

- **Stack offset mismatches** (4-16 bytes off): mwcc DSE removes unused locals, so naive padding doesn't help. PAD_STACK has subtle placement effects. Almost always permuter territory.
- **Float literal `@NNN@sda21` placeholders:** the target wants a named global. Declare `extern f32 <name>;` near the function, or define a `static const f32 <name> = <value>;` at the right place in the file.
- **Float `0.0F` / `1.0F` etc.:** sometimes these need to be assigned to a local (`f32 zero = some_extern;`) rather than inlined, to match the compiler's caching of the SDA pool offset.
- **OSReport literals:** all `gr*.c` files where the function calls OSReport need the format string + filename inlined into the TU's data section. See the closed gr/ examples (`940801c05`, `842c69cbb`, `e68a70432`, `3105e21c5`, `d91b9cbed`).
- **Struct-split:** sometimes a single `lbl_XXXX` struct in a header should be two adjacent structs (e.g. fn_80186080's `lbl_804735E8` → `lbl_804735E8` + `lbl_8047368C`). Look for `pad_NNN` fields that mark a struct boundary the original had.
- **Aliasing optimization (`-O4,p`):** mwcc merges stack slots it can prove are aliased. If the target keeps them separate, the C needs a shape that defeats aliasing analysis (often via cast or volatile).
