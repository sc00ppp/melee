# Decomp Investigation Notes

Living document of partial diagnoses on near-miss functions. Each entry is a
function we attempted but couldn't close to 100%. The point is to capture
the *diagnosis* so the next attempt (human, agent, or permuter) starts from
where we stopped instead of rediscovering.

**Format:** one section per function. Include the **target** (which symbols /
addresses the original wants), what fix worked partially, and what's blocking
the last few mismatches.

---

## grFlatzone_80216F48 (`src/melee/gr/grflatzone.c`) — regalloc + permuter-blocked

- **Tags:** `regalloc`, `permuter-blocked`
- **Best fuzzy:** 99.14% (12 strict mismatches, 58-instr function)
- **Diagnosis:** Pure r29/r30 register-allocation swap on the two main locals (`callbacks = &grFz_803E7940[gobj_id]` and `gobj = Ground_GetStageGObj(gobj_id)`). Target wants `callbacks→r29`, `gobj→r30`; base produces the opposite. r28 (saved arg0) and r31 (base array address) match. All 12 mismatches are the same swap repeated across the function body. The OSReport branch also shows `addi r3, r31, 0xf4 / addi r4, r31, 0x118` listed as DIFF_ARG_MISMATCH but the immediates and registers are identical — it's a fuzzy false-positive on the rodata pool relocation symbol. Structure semantically correct; matches m2c output and matches the `Ground_SetupStageCallbacks(gobj, callbacks)` helper-style pattern used in cross-TU siblings (grTFox_80220C2C, grTLink_802219D0, grTLuigi_80221CB4).
- **Tried:**
  - Reordering local declarations (`HSD_GObj* gobj;` declared first, callbacks computed first) — no effect.
  - Extracting a static-inline helper `grFlatzone_80216F48_inline(gobj, callbacks)` — same 12 mismatches.
- **Permuter blocker:** `import.py` exits 1 with `Error: unsupported relocation against cr1eq` at line 91 of target.s. The OSReport variadic call emits `crclr cr1eq` which binutils 2.x rejects as a relocation. Same blocker family as `fn_801652D8` and `un_80308354` notes — affects every PowerPC variadic-call near-miss.
- **Likely fix:** Either (a) patch `vendor/decomp-permuter/import.py` to translate `crclr cr1eq` → `crclr 6` (or strip the line) before assembly, then re-dispatch to permuter (this is regalloc-pure noise, low iteration count expected to land); or (b) discover a source-shape trick that flips the r29/r30 priority — possibly by restructuring so callbacks is computed inside the `if (gobj != NULL)` block (changes liveness of the array index across the call).
- **Sibling family:** grFlatzone_80218260 matched via inline-vs-local-var trick (commit daa19291b). grFlatzone_802181B4 has its own cluster permuter active. F48 doesn't fit the inline-vs-local trick because both r29/r30 candidates already span the call boundary.

## grAnime_801C84A4 (`src/melee/gr/granime.c`) — regalloc + permuter-blocked (varargs-cr1eq)

- **Tags:** `regalloc`, `permuter-blocked`, `varargs-cr1eq`
- **Best fuzzy:** 97.92% (3 strict mismatches, 53-instr function)
- **Diagnosis:** Pure register-allocation diff. Source structure mirrors matched sibling `grAnime_801C8318` (same TU) plus an `HSD_AObjGetFlags(result) & 0x04000000` post-check — same shape as already-matched `grAnime_801C83D0`. The 3 remaining mismatches form a single regalloc pattern around the join point feeding `HSD_AObjGetFlags`:
  - target: `li r0, 0x0` / `lwz r0, 0x14(r1)` / `mr r3, r0` / `bl HSD_AObjGetFlags`
  - base: `li r3, 0x0` / `lwz r3, 0x14(r1)` (no extra `mr`)
  Target keeps the result variable in r0 across both predecessor blocks of the join, base uses r3 directly. Stack frame, prologue, epilogue, body, and `__setjmp`/`HSD_ForeachAnim` call sequence all match perfectly. The local declaration list (`enum mask=0; HSD_JObj* jobj; u8 _[8]; HSD_AObj* sp14=NULL; HSD_AObj* result;`) is necessary to keep frame at 0x30 — removing the `u8 _[8]` padding drops the stack to 0x28 and explodes mismatch count.
- **Tried:** (1) Eliminate the `result` intermediate and use `sp14` directly in both branches — broke 13 mismatches because frame shrinks without padding; (2) Inline ternary `jobj == NULL ? NULL : sp14` directly into HSD_AObjGetFlags arg — dropped to 86.5% (10 mismatches), changed control-flow shape.
- **Permuter blocker:** `vendor/decomp-permuter/import.py` exits 1 with `Error: unsupported relocation against cr1eq` at line 78 of target.s. The variadic `HSD_ForeachAnim` call emits `crclr cr1eq` which binutils rejects as a relocation. Same blocker family as `grFlatzone_80216F48`, `grShrineRoute_8020AF38`, `fn_801652D8`, `un_80308354` — affects every PowerPC variadic-call near-miss.
- **Likely fix:** (a) tooling fix — patch decomp-permuter `import.py` to translate `crclr cr1eq` → `crclr 6` or strip the line before assembly, then dispatch a cluster permuter (3-instruction regalloc-pure noise; should land in low iterations); (b) source-shape — find a way to coax mwcc into preferring r3 directly across the early-return + fall-through join. Sibling `grAnime_801C83D0` matched with `result = grAnime_801C8318(gobj, arg1, arg2)` extracted as a separate call, but here the early-NULL exit needs to be expressed without the intermediate var.

## mpJointListAdd (`src/melee/mp/mplib.c`)

- **Tags:** `stack-offset`, `frame-size`
- **Best fuzzy:** 99.98% (5 mismatches — Sonnet subagent, no commit)
- **Diagnosis:** Frame size delta — target wants `0x18`, base produces `0x20` (8 bytes too large). All 5 mismatches are stwu/stw-r31/epilogue offsets. Instruction count and opcodes match perfectly — mwcc inlines `mpLib_80057424` in both target and base, the full unrolled vtx loop matches.
- **Permuter status:** 6000+ iterations (cluster), best score 6975. Permuter outputs use permuter hacks (`volatile unsigned int new_var`, comma operator, `if (!joint_id){}`); none port cleanly.
- **Root cause:** One extra 4-byte stack slot in compiled version vs target. The inlined `mpLib_80057424` body reuses `r4 = joint_id * 0x34` in the target, but mwcc in our version spills something extra. Permuter found `joint_id & 0xFF` (score 7355) and `volatile` parameter hacks (score 6975, 7000) as proxies — neither is a semantically clean fix.
- **Likely fix:** `volatile` qualifier on `joint_id` param (permuter territory), or a different variable declaration order that changes mwcc's spill decision. Cluster permuter still running.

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

## it_802B56E4 (`src/melee/it/items/itsamuschargeshot.c`) — cross-tu-globals + permuter-false-positive

- **Tags:** `cross-tu-globals`, `permuter-false-positive`
- **Best fuzzy:** 99.88%
- **Diagnosis:** 5 sdata2 reloc false-positives: target uses named it_804DD038/it_804DD040 anchors, base emits anonymous @177/@201. Both are 0.0f/double-conversion constants from the start of itsamuschargeshot.c sdata2 section (0x804DD038-0x804DD068). Plus 3 r3-vs-r4 register allocation mismatches at xE00 null check (pure permuter territory, but pointless while reloc noise blocks 100%).
- **Tried:** Verified reloc symbols in config/GALE01/symbols.txt and splits.txt; confirmed all 5 reloc diffs are equivalent-value sdata2 anchor naming differences.
- **Likely fix:** TU-wide sdata2 layout fix: ensure itsamuschargeshot.c emits named symbols at 0x804DD038 and 0x804DD040 rather than anonymous literals. Possibly requires adding explicit const float/double declarations to the TU or adjusting symbol definitions. Cross-TU work.

## lbColl_800077A0 (`src/melee/lb/lbcollision.c`) — cross-tu-globals + mwcc-const-fold

- **Tags:** `cross-tu-globals`, `mwcc-const-fold`, `stack-offset`, `regalloc`
- **Best fuzzy:** 99.89% (original source — all edits made things worse, source restored to git HEAD)
- **Diagnosis:** 25 mismatches (17 reloc + 4 reloc-derived + 4 instr). MWCC constant-folds float const lbColl_804D79F8=0 and similar globals into anonymous @252/@433/@702/@750/@751/@752/@753/@754 sdata2 entries instead of using named symbols. Target binary uses lbColl_804D79F8@sda21/lbColl_804D7A18@sda21 etc. for ALL 0.0f/0.5/3.0/2.0/4.0/pi constants. Stack offset diff: target NR-spill at 0x30/0x2c, base at 0x34/0x30 (extra float dist variable). Register diff: fmuls f4 vs f5 for dot_diff_cb.z.
- **Tried:** 1) Replacing inline 0.0f/1e-5/etc literals with named globals -- MWCC still generates @252 for comparisons, reduces frame from 0xa0 to 0x98. 2) Explicit __frsqrte rewrite with sp30/sp2C stack spills following m2c pattern -- 89% match (worse), frame 0x98, 98 mismatches. All structural rewrites hurt more than they help.
- **Likely fix:** Need to prevent MWCC constant folding. Try: 1) volatile const float lbColl_804D79F8 -- may prevent folding. 2) Accept as sdata2 layout blocker requiring TU-wide reorganization. 3) Check if the sdata2 anonymous entries happen to pack at same offsets as named ones at link time (might be permuter-false-positive after all).

## fn_80191154 (`src/melee/gm/gm_18A5.c`) — cross-tu-globals + permuter-false-positive

- **Tags:** `cross-tu-globals`, `permuter-false-positive`
- **Best fuzzy:** 99.8983% (9 mismatches — Opus subagent, no commit)
- **Diagnosis:** All 9 mismatches are BSS/sdata2 reloc-anchor naming. Target uses `lis r4, lbl_804799B8@ha; addi r30, r4, lbl_804799B8@l` then offsets `0xe`; base uses `...bss.0@ha/@l` (= some earlier anchor) then offsets `0x3c7a`. Plus 1 sdata2 anonymous-literal name swap (`@637` vs `@1164`) for the float in `fn_8019044C` arg. No instruction-level / regalloc / scheduling diffs at all — every diff is a reloc symbol name.
- **Function context:** The function does `xE_ptr = &lbl_804799B8.xE; fn_8019044C(jobj, (float)lbl_804799B8.xE); (*xE_ptr)++;` after some range-clamping branches. `lbl_804799B8` is `static struct Lbl804799B8_t` declared at line 1943, size 0x20.
- **Sonnet attempt (reverted):** Sonnet added `u8* xE_ptr2 = xE_ptr` duplicate-variable hack and used `xE_ptr2` for the increment. Pure cargo-cult — doesn't change codegen, doesn't address the BSS anchor issue. Reverted via Edit tool.
- **TU layout context:** `gm_18A5.c` BSS span 0x80473AB8–0x80479A58 (per splits.txt:1908). Target's `gm_80477738` (size 0x2280, scope:global) sits within this span at 0x80477738 between `gm_804771C4` and `lbl_804799B8`, but in source it's `extern MatchEnd gm_80477738` (line 6307) — defined-in-this-TU vs extern is irrelevant since linker addresses still align (build links). The blocker is purely which BSS symbol mwcc picks as anchor for this function's accesses.
- **Likely fix:** Same family as `fn_80186EFC`, `gm_80173754`, `lbColl_800077A0` — TU-wide BSS/sdata2 layout work. Single-function source-shape edits cannot redirect the anchor pick. Permuter is contraindicated per Permuter Boundary ("Do not use permuter for false diffs caused by equivalent BSS/global base symbols").

## gm_801A9B30_OnEnter (`src/melee/gm/gm_1A4C.c`) — data-symbols-missing + cross-tu-globals

- **Tags:** `data-symbols-missing`, `cross-tu-globals`, `mwcc-aliasing`
- **Best fuzzy:** 99.9748%
- **Diagnosis:** 99.97% fuzzy / 99.68% strict, 8 mismatches all in the switch-loaded thpfile lookup. Target uses named-symbol reloc 'lis r3, gm_803DB640@ha; addi r30, r3, gm_803DB640@l' with offsets 0x278/0x5B4/0x8D0 (which reach gm_803DB8B8/BBF4/BF10 from gm_803DB640+0x210 in the merged final .data). Base produces section-relative reloc 'lis r3, ...data.0@ha; addi r30, r3, ...data.0@l' with offsets 0x2D4/0x610/0x92C. Both resolve to the same final addresses, but the relocation symbol choice differs. In our compiled .o gm_803DB640 is at .data offset 0x5C (size 0x1A), while ...data.0 is the section anchor at 0x0; mwcc picks the section anchor because gm_803DB640+0x278 lies far outside the named symbol's declared range. Final binary identical, but objdiff sees the symbol-name mismatch and per-instruction strict diff penalizes it.
- **Tried:** (1) Sibling-style 'u8* data = (u8*) gm_803DB640;' anchor reassignment a la gm_801963B4_OnEnter dropped match to 94% (extra block scope spilled differently and added a separate lis/addi pair r4 used alongside r30). (2) Forward 'extern char gm_803DB640[];' before the definition - no effect (mwcc still uses ...data.0 anchor). Sonnet's existing pattern '((char**)(gm_803DB640 + 0x278))[temp_r31]' is the best 99.97% state and is preserved in working tree.
- **Likely fix:** Cross-TU. The sibling gm_801963B4_OnEnter matched because lbl_803D9F80 is genuinely *UND* in gm_18A5.o (defined in another TU) which forces mwcc to use the named reloc. To replicate here, gm_803DB640 needs to NOT be defined in gm_1A4C.c - extract its definition (the 'GmRegendSimpleCaptain.thp' string) plus likely the entire 0x210 bytes of preceding strings (assertion/character-name strings at .data:0x803DB430..0x803DB63F) into a separate TU/asm file so that gm_803DB640 appears extern in this TU. Same pattern as gricemt/itdosei tu-wide-data entries. Cannot be fixed at the function level.

## itDosei_UnkMotion0_Anim (`src/melee/it/items/itdosei.c`) — tu-wide-data + float-literal

- **Tags:** `tu-wide-data`, `float-literal`, `fuzzy-vs-strict`
- **Best fuzzy:** 99.9474%
- **Diagnosis:** Briefing assumed adding named sdata2 globals (it_804DC870..it_804DC8A0) would close 6+ dosei functions. Investigation shows the assumption is wrong. (1) Even with `volatile const f32 it_804DC878 = 0.0f` declared, mwcc emits ZERO references to it_804DC878 in compiled output — all 0.0f loads use anonymous @209 pool entry. The volatile qualifier does not survive const-folding for this case. (2) itlinkarrow.c uses the same named-global pattern (no volatile) and ALSO has zero refs to its named globals in our build, yet picker shows 100% fuzzy — proving the dashboard fuzzy metric ignores @sda21 anchor symbol differences. (3) The non-100% fuzzy functions in itdosei.c have OTHER blockers: itDosei_UnkMotion0_Anim 99.95% has 1 fmuls operand-order swap (f0,f2,f0 vs f0,f0,f2); it_3F14_Logic7_Dropped 99.7% has r28 vs r30 register allocation diffs; UnkMotion4/9_Anim are bigger structural mismatches. Adding named globals would only improve the strict-objdiff cosmetic score (99.85% -> closer to 100%) without moving the dashboard fuzzy score that commit-match gates on.
- **Tried:** Read git diff to see another agent already added ItemStateTable + made it_804DC878 volatile. Disasm of base build confirms zero it_804DC878 reloc entries (all references go to @209). Compared with itlinkarrow.o which has identical fuzzy/strict gap. Verified picker --mode all shows it_3F14_Logic7_PickedUp and Spawned at 100% fuzzy already; committing them via commit-match would also ship the ItemStateTable edits from the other agent which is out of scope. SHA1 OK confirmed via permute.py check.
- **Likely fix:** The named-global+literal-rewrite pattern (replace 0.0f with it_804DC878 in source) is what target itlinkarrow.o achieves but our build does not — that means mwcc treats `const f32 X = 0.0f; ... use(X);` as compile-time foldable. To force mwcc to emit a reference, declare without const (e.g. `f32 it_804DC878 = 0.0f;`) but then it goes to .sdata not .sdata2. Or use a cast/dereference trick (`*(volatile const f32*)&it_804DC878`). Even then, only the strict-objdiff score improves. The fuzzy score blockers are unrelated: fmuls operand order and register allocation — those are permuter territory or need a different decompilation approach. Recommend: dispatch permuter on itDosei_UnkMotion0_Anim for the fmuls swap; investigate UnkMotion4/9_Anim manually; itdosei.c needs the other agent finishes their ItemStateTable work before further investigation here.

## it_80274DAC (`src/melee/it/it_2725.c`) — tu-data-osreport + cross-tu-globals

- **Tags:** `tu-data-osreport`, `cross-tu-globals`
- **Best fuzzy:** 99.75%
- **Diagnosis:** Down to 2 mismatches from 3 with score=5 permuter candidate (temp_r4 = item / paired-store fusion via 'unk_y = (unk_x = 0.0F)'). Best fuzzy: 99.75%, strict: 99.5%. Remaining mismatches: (1) literal pool 0.0f anchor target=it_804DC708@sda21 base=@293@sda21; (2) register r3 vs r4 on lfs f0,0x4c — likely downstream of the literal pool fix.
- **Tried:** score=5 permuter source-shape applied (paired store + temp_r4=item assignment in one of three writes); merged variant without inner block regressed to 3 mismatches; single-var variant regressed to 3 mismatches
- **Likely fix:** TU-wide reconstruction of sdata2 statics. it_2725.c:4716 onward has it_804DC708/70C/710/714/718/720/728/72C/730/734/738/etc all commented as '///'. Asm at it_2725.s:17089 shows it_804DC708 is the global sdata2:0x0 anchor referenced from many functions. Need to uncomment/declare all sdata2 statics in correct order so MWCC stops generating local @NNN literals and the anchor symbol matches. Multi-symbol cross-function refactor, beyond single-function scope. Cluster permuter previously plateaued at score=5 after 70min idle — confirms register/scheduling-only nudge can't bridge the literal pool divergence.

## mpGetSpeed (`src/melee/mp/mplib.c`) — tu-data-osreport + cross-tu-globals

- **Tags:** `tu-data-osreport`, `cross-tu-globals`
- **Best fuzzy:** 99.9784%
- **Diagnosis:** 11 ARG_MISMATCH, all reloc-symbol false-positives. Target anchors OSReport string args via mpLib_803BD3D8 + offsets 0x20D8/0x20F4/0x211C; base uses proper inline 'mplib.c' + format-string locals. Float consts (0.0f / 10000.0f) anchor via mpLib_804D8050 / mpLib_804D80AC@sda21 in target vs @415/@3542 locals in base. Function instructions and control flow already match exactly; only relocs differ. Fuzzy 99.978%, strict 99.583%.
- **Tried:** Manual diff inspection only — no source-shape attempts since the function source is already correct (m2c output matches existing structure), and all mismatches are data-symbol references not bridgeable from inside a single function.
- **Likely fix:** TU-wide multi-symbol refactor: declare all mpLib_804Dxxxx sdata2 statics (the .0f / 10000.0f / etc literal anchors) and restructure the mpLib_803BD3D8 string pool so mwcc anchors OSReport's 'mplib.c' / format strings off the same symbol the target uses. Same pattern as it_80274DAC (it_2725.c sdata2 anchors) and Exception_ReportStackTrace (lbl_8040AB00 anchor). Beyond single-function scope.

## it_80274740 (`src/melee/it/it_2725.c`) — tu-data-osreport + cross-tu-globals

- **Tags:** `tu-data-osreport`, `cross-tu-globals`
- **Best fuzzy:** 99.9797%
- **Diagnosis:** 99.97% fuzzy / 99.27% strict, 21 ARG_MISMATCH, all on the same TU-wide sdata2/data symbol-pool divergence as it_80274DAC. Target uses named statics: it_804DC708@sda21 (0.0f sdata2 anchor), it_804D5188@sda21 ('jobj.h'), it_804D5190@sda21 ('jobj'), it_803F1F00 ('!(jobj->flags & JOBJ_USE_QUATERNION)' assertion string accessed via temp_r4='translate' / temp_r4+0xC). Base produces local pool symbols @293/@406/@407 and a merged ...data.0 blob (note offset 0x3c24 = 0x3c18 + 0xC vs target's 0xC, confirming base anchors data.0 0x3c18 below the asm-equivalent of it_803F1F00). Function source is structurally correct (m2c output is faithful and 21 mismatches are 100% literal-pool addressing).
- **Tried:** Diff inspection only; no source-shape attempts. Permuter cannot bridge literal-pool/anchor divergence (confirmed by it_80274DAC plateau at score=5 after 70min idle). Skipped per Permuter Boundary.
- **Likely fix:** Same as it_80274DAC: TU-wide reconstruction of the commented-out sdata2 statics block at it_2725.c:4716+ (it_804DC708/70C/710/714/718/720/728/72C/730/734/738/etc). Once the sdata2 anchor is declared, all 21 mismatches in this function should resolve simultaneously. The 'translate' string and 'jobj.h'/'jobj' literals also need to be hoisted into the proper sdata declarations matching it_803F1F00/it_804D5188/it_804D5190 ordering. Multi-symbol cross-function refactor — beyond single-function scope. When the TU-wide fix lands, this function will likely match for free (no source-shape changes needed).

## fn_801803FC (`src/melee/gm/gmregclear.c`) — tu-data-osreport + cross-tu-globals

- **Tags:** `tu-data-osreport`, `cross-tu-globals`
- **Best fuzzy:** 99.9716%
- **Diagnosis:** 99.97% fuzzy / 99.62% strict, 10 mismatches, all reloc-symbol false-positives. (1) 6 mismatches anchor via lbl_803D8B88 (the declared u16[10] array at gmregclear.c:164) at offsets +0xb8/+0xe8/+0xf8 vs base ...data.0 + 0xcc/+0xfc/+0x10c. The 0x14 delta = sizeof(lbl_803D8B88) (10 u16 = 20 bytes), confirming base merges the array into the rodata blob and indexes from before it instead of treating lbl_803D8B88 as a separate anchor. (2) 4 mismatches: target lfs f1, lbl_804DA478@sda21 (0.0f) and lbl_804DA4E0@sda21 (1.0f) vs base @644/@265 local compiler-generated literal pool. Function source is already correct; m2c output matches existing structure exactly.
- **Tried:** Manual diff inspection only. No source-shape attempts since the function is structurally correct and all mismatches are TU-wide data-symbol anchor divergence (same pattern as Exception_ReportStackTrace, mpGetSpeed, it_80274DAC, it_80274740 per existing tu-data-osreport notes). Permuter Boundary forbids permuter on literal-pool/anchor divergence.
- **Likely fix:** TU-wide multi-symbol refactor: declare lbl_804DA478 (0.0f) and lbl_804DA4E0 (1.0f) as named sdata2 statics so mwcc stops generating @644/@265 local literals. Restructure the rodata pool around lbl_803D8B88 + the OSReport format strings so the merged ...data.0 blob anchors via lbl_803D8B88 rather than a 0x14-earlier symbol. Same blocker class as the other 4 tu-data-osreport entries; beyond single-function scope. Once TU-wide sdata2/rodata is reconstructed, this function will match for free.

## mn_8022DDA8_OnEnter (`src/melee/mn/mnmain.c`) — stack-offset + float-literal

- **Tags:** `stack-offset`, `float-literal`, `tu-wide-data`, `permuter-false-positive`
- **Best fuzzy:** 99.9987%
- **Tags:** `stack-offset`, `float-literal`, `tu-wide-data`, `permuter-false-positive`
- **Best fuzzy:** 99.9987% (strict 99.9920%) — Opus subagent, 2 mismatches.
- **Function size:** 0xBA8 (746 instructions). Heavily inlines `mn_8022DDA8_inline`, `mn_8022BCF8`, `mn_8022BE34`, `mn_8022BEDC`, `mn_80229B2C` (all auto-inlined with `-inline auto`).
- **Diagnosis:** 2 mismatches remain after Opus attempts.
  1. `addi r4, r1, 0x2a8` vs `addi r4, r1, 0x294` — Vec3 from inlined `mn_8022BE34` (passed to `HSD_CObjGetEyePosition`) lives at sp+0x294 in our build vs sp+0x2A8 in target. 0x14 byte stack-offset shift below Vec3.
  2. `lfs f1, mn_804DBDA8@sda21` vs `lfs f1, @267@sda21` — the `0.0F` literal passed to `HSD_JObjReqAnimAll` in inlined `mn_80229B2C` (line 811) uses target's named sdata2 global `mn_804DBDA8` but our build uses an anonymous sdata2 entry `@267`.
- **Tried (Opus, 2 attempts):**
  1. `u8 _[0x14] → _[0x28]` and `_[0x14] → removed`. Both broke 179 mismatches because frame size changed (0x440/0x468 instead of 0x450). The current `_[0x14]` is correct for frame size; it just lands ABOVE Vec3 instead of BELOW where target wants it.
  2. **WORKED:** `static char mn_804D4B78[8] = "MnMaAll";` at file scope, used in place of inline `"MnMaAll"`. Eliminated 1 of 3 mismatches. This is the named sdata global pattern — the target had a globally-named string literal at 0x804D4B78. Persisted in commit-pending source.
  3. (NOT counted as separate attempt) `static const f32 mn_804DBDA8 = 0.0f` — MWCC constant-folded back to literal pool, no effect. `static f32 mn_804DBDA8 = 0.0f` — went to .sbss not .sdata2. Reverted.
- **Likely fix (NOT viable from this function alone):**
  - **Stack-offset:** Permuter not directly usable — `permute.py permute` fails with `Error: unsupported relocation against cr1eq` during target.s assembly (mwcc -O4,p emitted condition-register relocations the permuter as-tooling can't handle). Manual stack rewrites can't move Vec3 down 0x14 bytes without breaking frame-size constraints.
  - **Float literal:** Needs TU-wide sdata2 layout work to define `mn_804DBDA8 = 0.0f` (and probably the surrounding `mn_804DBDA0`, `mn_804DBDA4`, `mn_804DBDAC`, `mn_804DBDB0`, etc. globals listed in symbols.txt at 0x804DBD90-0x804DBDE0). All are scope:global named float symbols originally declared at file scope in mnmain.c. Defining them shifts every other anonymous `@N` float reference in the TU and would break other functions.
- **Classification:** This is the **shared-string/named-sdata-global** false-positive class — same family as `it_802B56E4`, `lbColl_800077A0`. Single-function source-shape edits cannot redirect the literal pool naming.
- **Improved partial fix kept in tree:** `static char mn_804D4B78[8] = "MnMaAll";` at file scope (mnmain.c line 62), `lbArchive_LoadSymbols(mn_804D4B78, ...)` at OnEnter call site. Strict went from 99.9853% to 99.9920%. SHA still passes.

## un_80317A60 (`src/melee/ty/tyfigupon.c`) — tu-data-osreport + cross-tu-globals

- **Tags:** `tu-data-osreport`, `cross-tu-globals`, `reloc-symbol-false-positive`
- **Best fuzzy:** 99.97%
- **Diagnosis:** 7 mismatches, all reloc-symbol false-positives at 99.97% fuzzy. Target compile produces (cam_desc + sdtoy strings + nget strings) inside merged data object un_803FEEE8, with cam_desc at .data 0x4ec, sdtoy_jp at 0x524, sdtoy_data_jp at 0x530, sdtoy_us at 0x53c, sdtoy_data_us at 0x548. Base symbol layout is individualized: sdtoy_jp at 0x438, sdtoy_data_jp at 0x444, sdtoy_us at 0x450, sdtoy_data_us at 0x45c, nget_joint at 0x46c through nget_shapeanim at 0x4cc, then tyfigupon_cam_desc at 0x4f4. Float load at 80317BF8 uses un_804DDEB0@sda21 (target) vs @345@sda21 (base): base @345 is .sdata2:0x4 = 1.0f; target un_804DDEB0 is .sdata2:0x10 also 1.0f, indicating 12 extra bytes of sdata2 emitted before. mwcc is reordering: putting cam_desc struct BEFORE the sdtoy/nget string literals inside the merged un_803FEEE8 data block, even though source order has strings at lines 105-112 and cam_desc at line 114.
- **Tried:** Manual diagnosis only - no source-shape attempts. Permuter Boundary: data-layout/symbol-emission issue, not register allocation or scheduling. Function semantics already match (99.97% fuzzy).
- **Likely fix:** TU-wide data reorganization. mwcc emits per-function string pool order as cam_desc-then-strings inside merged un_803FEEE8 - but base wants strings-then-cam_desc. Possibly need to reference all sdtoy/nget strings BEFORE cam_desc somewhere upstream so mwcc emits them earlier, OR merge cam_desc + adjacent strings into a combined struct/array (cross-TU pattern from notes). For sdata2 anchor (un_804DDEB0 vs @345), need to declare all sdata2 float literals in the right order TU-wide so mwcc stops generating @NNN locals. Multi-symbol cross-function refactor, beyond single-function scope. Function source itself appears correct. Same blocker pattern as it_80274DAC, mpGetSpeed, Exception_ReportStackTrace.

## fn_801652D8 (`src/melee/gm/gm_1601.c`) — regalloc + reloc-symbol-false-positive

- **Tags:** `regalloc`, `reloc-symbol-false-positive`
- **Best fuzzy:** 95.4545%
- **Diagnosis:** 95.45% fuzzy / 2 strict mismatches; pure mwcc instruction-scheduling diff. After the second sprintf prep, target schedules 'addi r5, r3, 0x0' (move return value from gm_801A4BB8 into the 4th sprintf arg slot) BEFORE 'lis r4, lbl_803D559C@ha' (load \ce0e0ff%5d format string), but base puts 'lis r4, @1137@ha' BEFORE 'addi r5, r3, 0x0'. Source structure is semantically correct; both sprintf calls and all data flow match. The relocation symbols also differ in name (target 'lbl_803D5590'/'lbl_803D559C' globals vs base auto-pool '@1136'/'@1137'), but that mismatch is fuzzy-tolerated and only the second one's position swap shows as strict diff. Both strings exist at the correct .data addresses regardless.
- **Tried:** (1) Inlining gm_801A4BB8() call into sprintf arg dropped match to ~89% by adding an extra register save. (2) Reverted to baseline. Permuter cannot be invoked: import.py fails on 'unsupported relocation against cr1eq' from binutils on the 'crclr cr1eq' opcodes preceding both sprintf calls (variadic call FPR-args bitmask); affects every PowerPC variadic call function.
- **Likely fix:** Either (a) patch decomp-permuter's binutils path / asm sanitizer to translate 'crclr cr1eq' -> 'crclr 6' before assembly so import.py succeeds, then run permuter on this 2-insn scheduling near-miss; or (b) source-level: try a tmpfile-style hold of the gm_801A4BB8 return so mwcc commits the r3->r5 move before the next string-load (e.g., introducing a volatile-temp sequence point). Same crclr-cr1eq import blocker likely affects all variadic-call near-misses across the codebase.

## lbMthp_8001F624 (`src/melee/lb/lbmthp.c`) — tu-data-osreport + cross-tu-globals

- **Tags:** `tu-data-osreport`, `cross-tu-globals`, `reloc-symbol-false-positive`, `paired-siblings`
- **Best fuzzy:** 89.36% (8 mismatches — Opus subagent, no commit)
- **Diagnosis:** All 8 mismatches are reloc-symbol/anchor false-positives. Target asm anchors via `str_arr_803BADB0@ha/@l + 0x238/0x23c/0x23e` (i.e. one named string-array symbol with offsets into the trailing `lbl_803BAFE8` struct), while base emits `lbl_803BAFE8@ha/@l + 0/4/6` directly. Per `lbmthp.o` objdump: target `.data` layout (per asm) is `str_arr_803BADB0(0x64) | str_Warning_frame_offsets(0x27) | gap(1) | str_arr_803BAE3C(0x1AC) | lbl_803BAFE8(0x18)` ending at 0x250. Base `.data` is 0x238 with all OSReport/assert literals as anonymous `@35..@230` symbols and NO `lbl_803BAFE8` definition (the C declares it `extern` in `lbmthp.static.h`). Because base lacks `lbl_803BAFE8` as an in-TU named symbol, mwcc emits a direct `lbl_803BAFE8@ha` reloc instead of anchoring on a nearby named string symbol.
- **Sibling:** `lbMthp8001F890` has the same shape (anchors via `lbl_804335B8.x88` to call `HSD_SObjLib_803A477C` then `lbl_804335B8.x90->x40 |= 0x10`), and is the originally-flagged BSS-anchor false-positive sibling per dispatch context. Same blocker family.
- **Tried:** Manual diagnosis only. Per Permuter Boundary ("Do not use permuter for false diffs caused by equivalent BSS/global base symbols"), permuter is contraindicated. No source-shape attempts.
- **Likely fix:** TU-wide data layout work — define `lbl_803BAFE8` as a real `static struct lbl_803BAFE8_t lbl_803BAFE8 = { 0, 0x280, 0x1E0, 6, 0, 0, 0 };` in `lbmthp.c` (m2c suggests this initializer), AND define the OSReport/assert literals as named arrays `static const char str_arr_803BADB0[] = ...; static const char str_arr_803BAE3C[] = ...;` so they emit as named symbols at `.data` offsets 0..0x238 with `lbl_803BAFE8` landing at 0x238. Then mwcc would anchor accesses to `lbl_803BAFE8` via `str_arr_803BADB0@ha + 0x238` (since `str_arr_803BADB0` is the section-start named anchor). Affects fn_8001E910, fn_8001ECF4, fn_8001F13C (all touch `str_arr_803BADB0`-region literals), fn_8001EB14, fn_8001F410, lbMthp_8001F624. Same family as `it_80274DAC`, `mpGetSpeed`, `it_80274740`, `fn_801803FC`, `un_80317A60`. Multi-function cross-cutting refactor, beyond single-function subagent scope.

## fn_802C5E18 (`src/melee/it/items/itmewtwoshadowball.c`) — dead-loads + dead-cmpw

- **Tags:** `dead-loads`, `dead-cmpw`
- **Best fuzzy:** 70.2941%
- **Diagnosis:** 17-instr leaf. Target reads xDEC (x18), xDF0 (x1C), emits cmpw r3,r0 with NO branch. Comparison result discarded; x18/x1C registers immediately overwritten by lis 0x5555 / addi 0x5556 (mod-3 reciprocal). Function only stores to x20. The 'addi r3, r4, 0x1' vs base 'addi r3, r3, 0x1' confirms target genuinely reads x18 first (claiming r3), forcing x20 into r4.
- **Tried:** (1) bare 'x18 == x1C;' — mwcc drops; (2) ternary with identical arms — emits both with branches (52% match); (3) empty-body if 'if (x18==x1C);' — mwcc drops.
- **Likely fix:** Unknown. Not HSD_ASSERT (would call __assert + frame). Not an inline helper (none defined in TU). Possibly a custom debug/range macro mwcc partially eliminates, or some struct-access pattern that side-effects loads. May need cross-TU look at how on_accessory dispatches at call site, or compare to other on_accessory callbacks.

## un_80300AF4 (`src/melee/if/soundtest.c`) — tu-data-osreport + cross-tu-globals

- **Tags:** `tu-data-osreport`, `cross-tu-globals`, `paired-siblings`
- **Best fuzzy:** 74.28%
- **Diagnosis:** Fuzzy 74.28%, strict 73.28%, 15 mismatches on a 25-instr function. 5 ARG_MISMATCH on un_803FA258 store offsets + prologue/epilogue divergence (r31 saved/restored, stack 0x18 vs 0x8). Target stores via un_803FA258@ha/@l directly: 'stw r0,0x8(r4)' '0x10(r4)' '0x28/0x2C/0x30(r4)'. Base hoists '...bss.0@l' into r31 and stores at 0x230/0x238/0x250/0x254/0x258(r31). 0x230-0x8 = 0x228 offset means the bss.0 anchor sits at un_803FA258-0x228 = 0x803FA030. Note the existing soundtest.c declarations have un_803FA128 with declared size 0x228 but next symbol un_803FA258 is only 0x130 later, so current static struct sizes overlap — the TU's BSS layout is wrong. Function source (if-arg-eq-1/store/call sequence) is already correct; divergence is purely mwcc's data-pool anchor choice driven by TU-wide BSS layout.
- **Tried:** Diff inspection only; no source-shape attempts. Permuter cannot bridge data-pool anchor symbol divergence per existing notes for it_80274DAC, mpGetSpeed, Exception_ReportStackTrace.
- **Likely fix:** TU-wide reconstruction of soundtest.c .bss/.data declarations into a unified pool symbol so mwcc picks ...bss.0 as the multi-store anchor and hoists base into r31. Sibling un_80300B58 at same fuzzy 74.3% has identical store pattern (x8/x10/x28/x2C/x30 on un_803FA258, only constants differ) — same TU-wide fix resolves both simultaneously. Multi-symbol cross-function refactor; beyond single-function scope.

## un_802FF7DC (`src/melee/if/soundtest.c`) — tu-wide-data-anchor

- **Tags:** `tu-data-osreport`, `cross-tu-globals`, `paired-siblings`
- **Best fuzzy:** 72.7619%
- **Diagnosis:** 42-instr LoadSymbols-style init. Target uses ONE base anchor `un_803F9F28` (data:string, size 0x10, at the start of soundtest.c .data) and addresses every other static via a fixed offset from it: `+0x1DC`="SmSt.dat", `+0x1E8`="smSoundTestLoadData", `+0xA8`=un_803F9FD0, `+0xB4`=un_803F9FDC, `+0x148`=un_803FA070, `+0x168`=un_803FA090, `+0x174`=un_803FA09C, `+0x188`=un_803FA0B0. Base emits separate `@ha/@l` pairs for "SmSt.dat"/"smSoundTestLoadData" string literals (rodata pool) and separate `@sda21`/`@ha+@l` for each global. Same TU-wide BSS/.data anchor blocker called out in CLAUDE.md and documented for sibling un_80300AF4. Source code itself (lbArchive_LoadSymbols call + 6 assignments from un_804D6DA8[0..5]) is semantically correct; the only divergence is the data-pool anchor strategy mwcc picks.
- **Tried:** Diff inspection only; no source-shape attempts (per Permuter Boundary, false diffs from equivalent BSS/global base symbols should not be permuted; per CLAUDE.md "Verify whether the source really needs changing first"). Permuter cannot bridge anchor-symbol divergence per prior soundtest/it_2725/mp/lbmthp notes.
- **Likely fix:** TU-wide refactor of soundtest.c .data layout. The strings "SmSt.dat" and "smSoundTestLoadData" must live as .data members at offsets +0x1DC/+0x1E8 from `un_803F9F28`, and all the un_803F9FXX/un_803FAXXX statics need to become fields of a single struct rooted at `un_803F9F28` (described as data:string size 0x10 in symbols.txt). This affects every other function in the TU (un_802FF88C, un_802FFB58, un_802FFBAC, …) so it's a multi-function cross-cutting refactor, beyond single-function scope. Pairs with un_80300AF4/un_80300B58 (same TU, same pattern) — one structural fix likely lifts all three simultaneously.

## un_80308354 (`src/melee/ty/toy.c`) — regalloc + permuter-blocked

- **Tags:** `regalloc`, `permuter-blocked`
- **Best fuzzy:** 83.7879%
- **Diagnosis:** Manual progress 68%->83.8% (17 strict mismatches remaining). Target asm: tight loop with mtctr/bdnz, target value held in r4 throughout (no r31 spill, frame -0x8). Base allocates r31 to preserve 'target' across post-loop OSReport+__assert calls (frame -0x18) and emits explicit subic./bne loop. Target also has unreachable 'b' after bl __assert that base elides. Function is structurally correct; pure register-allocation/loop-form differences.
- **Tried:** Variant 1: do{}while(--ctr) explicit down-counter -> 81.7%. Variant 2: do{}while(i!=0x125) -> 83.8%. Switched __assert(un_804D5A48,..,un_804D5A50) to string literals __assert('toy.c',0xC2A,'0') which fixed @ha/@l vs @sda21 mismatch. cr1eq relocation in target's OSReport call breaks permuter's import.py: 'Error: unsupported relocation against cr1eq' assembling target.s line 66, so --auto-permute --cluster cannot dispatch (silently fails after import.py exit 1).
- **Likely fix:** Either (a) patch vendor/decomp-permuter/import.py to strip/skip crclr cr1eq lines before assembling, then re-dispatch to permuter for the regalloc shuffle; or (b) find a source shape where mwcc keeps target in a volatile register - perhaps factoring the loop into a helper or reordering so 'target' is computed-on-demand for the assert path. mwcc not recognizing __assert as effectively-noreturn for liveness analysis is the root cause of the r31 spill.

## ftAction_80073008 (`src/melee/ft/ftaction.c`) — mwcc-aliasing + regalloc

- **Tags:** `mwcc-aliasing`, `regalloc`
- **Best fuzzy:** 68.6757%
- **Diagnosis:** 26 mismatches at 68.6% baseline. Target asm reads bitfields in reverse: lhz r5,0x2(r8) then lhz r6,0x0(r8), clrlwi from r6. Current source compiles to lhz r5,0x0 then lhz r7,0x2, clrlwi from r5 (opposite read order). Target also shows float-to-int round-trip for color_anim (lfd/fsubs/fctiwz/stfd/lwz pattern, ~6 extra instructions vs current direct lbz).
- **Tried:** (1) swap charge_frames/charge_rate args -> 56%; (2) f32 color_anim with explicit (u32) cast at call site -> 27%; (3) (u32)(s32)(f32)(u8) cast at field-read site -> 68.7% with stack frame growing 0x38->0x48 and DIFF_INSERTs. Reverted to baseline.
- **Likely fix:** Source likely needs intermediate float variable for color_anim with int->float->int dance, but the current attempts grow stack. May need a specific field-access pattern or different intermediate struct/var ordering. Permuter not viable: 26 mismatches exceeds 20-instr threshold; mismatches are insert/delete not just regalloc.

## fn_801FBEB8 (`src/melee/gr/grinishie1.c`) — tu-data-osreport + cross-tu-globals

- **Tags:** `tu-data-osreport`, `cross-tu-globals`, `paired-siblings`, `reloc-symbol-false-positive`
- **Best fuzzy:** 86.0222%
- **Diagnosis:** Fuzzy 86.0%, strict 82.3%, 15 mismatches on 45-instr function. All mismatches are TU-wide data-anchor divergence. Target asm anchors via grI1_803E48C8 with offsets: +0xF0=block_idx_table (19-entry s16[2] array), +0xE0='grinishie1.c' filename, +0x13C='%s:%d: oioi...' format string. Sdata2 anchor grI1_804DB5C8 holds the 0.7 const. Base TU emits block_idx_table as a separate BSS symbol, the OSReport strings as anonymous @330/@199 literal pool entries, and 0.7 as @331 sdata2 local. Function logic is structurally correct (loop+compare+OSReport+abs+threshold+gobj+two-call). Asm line number is 0x1F0, source has 0x1F9 in invalid_state macro - minor source fix matches the literal but the data-pool divergence dominates.
- **Tried:** Two source-shape attempts: (1) changed loop to walk forward with block_idx_table[idx] indexing instead of [i] (matches target's 'addi r6, 0x4' direction) and changed invalid_state(0x1F9)->0x1F0. Reduced mismatches 15->14 but dashboard fuzzy regressed 86.0%->83.1% due to mwcc shifting the literal pool. (2) Same indexing as for-loop variant: identical 14-mismatch result. Reverted to baseline since the loop-direction fix doesn't bridge the data-pool divergence. Permuter contraindicated per Permuter Boundary - reloc-symbol/anchor false-positives, not register/scheduling territory.
- **Likely fix:** TU-wide multi-symbol refactor of grinishie1.c: define grI1_803E48C8 as a real combined data struct containing block_idx_table at offset 0xF0, 'grinishie1.c' string at 0xE0, '%s:%d: oioi...' format string at 0x13C (and likely other strings used by other functions in the same TU - the invalid_state macro is also used at lines 345/350 with line numbers 0x217/0x21D, plus an OSReport at line 202). Declare grI1_804DB5C8 as a named static const f32 = 0.7f in sdata2 so mwcc stops emitting @331 local. Also the loop-direction fix (block_idx_table[idx] instead of [i], and 0x1F0 instead of 0x1F9) should land alongside the TU-wide fix - it's semantically more correct (current code is out-of-bounds at i=19) and matches target asm. Same blocker family as it_80274DAC, mpGetSpeed, Exception_ReportStackTrace, lbMthp_8001F624, un_80300AF4. Beyond single-function subagent scope. Siblings fn_801FBF6C and grInishie1_801FBC4C in cluster permuter - likely same blocker.


## grOnett_801E40E4 (`src/melee/gr/gronett.c`) — cross-tu-globals + mwcc-redundant-branch

- **Tags:** `cross-tu-globals`, `reloc-symbol-false-positive`, `paired-siblings`
- **Best fuzzy:** 98.0392% (3 mismatches, 51 instr — Opus subagent, no commit)
- **Diagnosis:** 3 mismatches on 51-instr function. (1) Extra `b 0xa74` at offset 2532 — our build emits two consecutive `b .L_801E41A8` after the `cmpwi r0, 0; beq case0` switch dispatch; base only has one. The duplicate is unreachable dead code mwcc emits as a "fall-through" branch after the switch's default exit even though the prior `b` already exited. (2,3) `lfd f2, grOt_804DB2B0@sda21` vs `lfd f2, @331@sda21` at offsets 2552/2624 — same address (0x804DB2B0), reloc-symbol-name only. The 0x4330000080000000 magic constant for u32→double conversion. Symbols.txt registers `grOt_804DB2B0` as a global double, so mwcc names the sdata2 entry that way; base TU produced an anonymous `@331` literal pool entry at the same address.
- **Tried:** (1) Replace `return` with `break` in case 0 — no change. (2) Remove PAD_STACK(8) — much worse (frame regressed to 0x28, 11 mismatches). (3) Drop trailing `break` after `case 3` body — no change.
- **Likely fix:** Reloc-name half is paired-sibling cross-TU work (same pattern as `it_802B56E4`): would need to remove the `grOt_804DB2B0` global from symbols.txt OR change the TU layout so the literal pool emits the named symbol instead of `@331`. The extra-branch half is an mwcc-internal switch-dispatch quirk; permuter unlikely to fix structurally without affecting unrelated layout. Not a single-function subagent fix.

- **Stack offset mismatches** (4-16 bytes off): mwcc DSE removes unused locals, so naive padding doesn't help. PAD_STACK has subtle placement effects. Almost always permuter territory.
- **Float literal `@NNN@sda21` placeholders:** the target wants a named global. Declare `extern f32 <name>;` near the function, or define a `static const f32 <name> = <value>;` at the right place in the file.
- **Float `0.0F` / `1.0F` etc.:** sometimes these need to be assigned to a local (`f32 zero = some_extern;`) rather than inlined, to match the compiler's caching of the SDA pool offset.
- **OSReport literals:** all `gr*.c` files where the function calls OSReport need the format string + filename inlined into the TU's data section. See the closed gr/ examples (`940801c05`, `842c69cbb`, `e68a70432`, `3105e21c5`, `d91b9cbed`).
- **Struct-split:** sometimes a single `lbl_XXXX` struct in a header should be two adjacent structs (e.g. fn_80186080's `lbl_804735E8` → `lbl_804735E8` + `lbl_8047368C`). Look for `pad_NNN` fields that mark a struct boundary the original had.
- **Aliasing optimization (`-O4,p`):** mwcc merges stack slots it can prove are aliased. If the target keeps them separate, the C needs a shape that defeats aliasing analysis (often via cast or volatile).

## fn_80122B54 (`src/melee/ft/chara/ftPopo/ftPp_SpecialS.c`) — tu-data-osreport + cross-tu-globals

- **Tags:** `tu-data-osreport`, `cross-tu-globals`, `reloc-symbol-false-positive`, `regalloc`
- **Best fuzzy:** 95.102%
- **Diagnosis:** Fuzzy 95.10% / strict 94.80%, 13 mismatches on a 49-instr function. All mismatches are reloc-symbol/anchor false-positives plus correlated r30/r31 register-allocation swap. Target asm anchors 1.0f and 0.0f via named ftPp_Init_804D9890 (0.0f) and ftPp_Init_804D9894 (1.0f) sdata2 globals (defined in ftPp_Init.s data block, used cross-TU within ftPopo). Base TU resolves these as anonymous local literal pool entries @212@sda21 and @306@sda21 because no source declaration declares them as named static const f32. Other functions in same TU (ftPp_SpecialS_8011F68C and friends) reference ftPp_Init_804D9848@sda21 = -1.0f, also undeclared in source. Coupled with the literal-pool divergence is a r30/r31 swap on every register reference (target r31=gobj, r30=fp; base r30=gobj, r31=fp), driven by mwcc reordering register assignments due to different literal-pool layout. Function source itself (fp=gobj->user_data; ftCommon_8007D7FC(fp); Fighter_ChangeMotionState(...); ftPp_set_cbs inline; cmd_vars[3] check; ftPartSetRotX/atan2f branch; accessory4_cb=fn_80122D2C) is structurally and semantically correct; m2c output matches existing source.
- **Tried:** Diff inspection only; no source-shape attempts. Per Permuter Boundary, permuter is contraindicated for reloc-symbol/anchor false-positives, and prior notes for this pattern (Exception_ReportStackTrace, mpGetSpeed, it_80274DAC, fn_801803FC, lbMthp_8001F624, fn_801FBEB8, soundtest siblings) all confirm permuter cannot bridge data-pool anchor divergence.
- **Likely fix:** TU-wide multi-symbol refactor: declare ftPp_Init_804D9890 (0.0f), ftPp_Init_804D9894 (1.0f), ftPp_Init_804D9848 (-1.0f) and any other cross-TU sdata2 anchors as named static const f32 in ftPp_Init.c (the originating TU) so mwcc emits them as named symbols and stops generating @NNN local literals in this TU. Once the anchor is declared, all 13 mismatches in fn_80122B54 should resolve simultaneously (the r30/r31 swap is downstream of literal-pool layout, not an independent issue). Affects all ftPp_Init/ftPp_SpecialN/ftPp_SpecialS functions referencing 804D984x/804D989x. Same blocker family as it_80274DAC, mpGetSpeed, lbMthp_8001F624. Beyond single-function subagent scope.

## grRCruise_801FF2C8 (`src/melee/gr/grrcruise.c`) — tu-data-osreport + cross-tu-globals

- **Tags:** `tu-data-osreport`, `cross-tu-globals`
- **Best fuzzy:** 94.8814%
- **Diagnosis:** 94.9% with 5 mismatches centered on OSReport call. Target asm: r31 = grRc_803E4DA8 (a separate 0x8C-byte data symbol that lives at .data+0x0 in the TU, BEFORE the StageCallbacks array grRc_803E4E34 at .data+0x8C). Function uses r31 as base for OSReport args: addi r3,r31,0x158 (format string) and addi r4,r31,0x17c (__FILE__ 'grrcruise.c'). The format string '%s:%d: couldn t get gobj(id=%d)\n' is embedded INSIDE grRc_803E4ECC (a 0x58-byte struct at .data+0x124 containing func ptrs and the format string starting at struct-offset 0x34). __FILE__ lives at .data+0x17C as grRc_803E4F24. Current source defines only StageCallbacks grRc_803E4E34[7] and uses string literals via __FILE__/format string — mwcc places these in @stringbase relative to grRc_803E4E34 (r31+0x8C and r31+0xB0), not relative to a separate prefixed data block. Diff is purely data-layout-driven, not permuter territory (no regalloc/scheduling noise).
- **Tried:** Read the diff output and traced asm vs base. Inspected build-linux/GALE01/asm/melee/gr/grrcruise.s data section (lines 3196-3346). Did not attempt source rewrite — needs TU-wide data refactor outside subagent budget.
- **Likely fix:** Define grRc_803E4DA8 as a global 35-u32 array (with the exact values from grrcruise.s lines 3198-3232) BEFORE the StageCallbacks definition. Replace OSReport call to compute strings via offsets from grRc_803E4DA8 base, with the format string defined as a struct field inside a grRc_803E4ECC struct that contains func ptr table refs + the literal format string at offset 0x34. Touches at minimum 3 OSReport sites in the TU (grRCruise_801FF2C8 here, grRCruise_801FF924 at 801FF928, plus offset uses at 80201424 and 802015A0). Likely a TU-data audit task for mama Claude rather than a single-function subagent.

## grOldKongo_8020F52C (`src/melee/gr/groldkongo.c`) — tu-data-osreport + cross-tu-globals

- **Tags:** `tu-data-osreport`, `cross-tu-globals`
- **Best fuzzy:** 94.8814%
- **Diagnosis:** 5 mismatches on 59-instr StageCallbacks dispatcher (essentially identical pattern to grRCruise_801FF2C8). Target asm: r31 = grOk_803E6580 (a 12-byte struct at .data+0x0 holding `0x3, 0x10001, 0x30002` — likely stage-id metadata) sitting BEFORE the StageCallbacks array grOk_803E658C at .data+0xC. r29 = r31 + arg0*0x14 + 0xC indexes into the array. OSReport string args resolve as `addi r3, r31, 0x9C` (format string `%s:%d: couldn t get gobj(id=%d)\n` embedded INSIDE grOk_803E65E8, a 0x58-byte cross-TU struct at .data+0x68 containing pointers to grOk_803E658C, grOk_803E65DC `/GrOk.dat`, grOldKongo_8020F46C, …, grOk_803E6580 itself, plus the inlined format string at struct-offset 0x34) and `addi r4, r31, 0xC0` (`groldkongo.c` at grOk_803E6640). Base produces 0x50/0x74 offsets via the StageCallbacks anchor `grOk_803E658C` directly, with `addi r29, r29, 0` (no pre-add) since base computes `&callbacks[arg0].callback0` at use-sites. Function source already uses the inline `Ground_SetupStageCallbacks` (matches sibling grBattle_80219D84/grTLink_802219D0 pattern). 5-mismatch shape: 2 ARG_MISMATCH on the OSReport offsets, 1 INSERT (`addi r29, r29, 0xc` pre-shift), 1 DELETE/INSERT pair on `addi r3, r28, 0x0` scheduling adjacent to the pre-shift.
- **Tried:** Diff inspection + groldkongo.s data-section trace (lines 1518-1620). Did not attempt source rewrite — same TU-data refactor scope as grRCruise_801FF2C8.
- **Likely fix:** Define `grOk_803E6580` (12-byte struct: `{ s32 = 3, s32 = 0x10001, s32 = 0x30002 }`), `grOk_803E65DC = "/GrOk.dat"`, and `grOk_803E65E8` (0x58-byte struct containing `{ 0x1E, &grOk_803E658C, &grOk_803E65DC, &grOldKongo_8020F46C, &grOldKongo_8020F468, &grOldKongo_8020F4E4, &grOldKongo_8020F4E8, &grOldKongo_8020F524, &grOldKongo_80210780, &grOldKongo_80210788, 0x1, &grOk_803E6580, 0x2, char[0x28] = "%s:%d: couldn t get gobj(id=%d)\n", 0x0 }`) so the format string lives inside the struct at offset 0x34. Then OSReport in grOldKongo_8020F52C should reference the format string and `groldkongo.c` via fields of these structs (likely via `grOk_803E65E8.fmtstr` and a separate `static const char[] grOk_803E6640 = "groldkongo.c"`). Also affects other OSReport sites in the TU at 8020F92C (grOk_803E6640) and 8020FC60 (grOk_803E6650 `!(jobj->flags & JOBJ_USE_QUATERNION)`) and 802105FC/80210754 (grOk_803E6678 `gp->u.taru.keep`). Same blocker family as grRCruise_801FF2C8, fn_80122B54, lbMthp_8001F624. Beyond single-function subagent scope; needs TU-wide data refactor.

## grBigBlueRoute_8020B9D4 (`src/melee/gr/grbigblueroute.c`) — tu-data-osreport + cross-tu-globals

- **Tags:** `tu-data-osreport`, `cross-tu-globals`, `regalloc`
- **Best fuzzy:** 89.4828% (28 mismatches on 58-instr StageCallbacks dispatcher)
- **Diagnosis:** Same family as grOldKongo_8020F52C / grRCruise_801FF2C8 / grKongo_801D5340 (already matched, see commit 35ca3ce00). The whole TU's `.data` segment (0x803E5E78..0x803E6278, splits.txt confirms) is currently fed from `build-linux/GALE01/asm/melee/gr/grbigblueroute.s`, with the .c file declaring just `extern StageCallbacks grBb_Route_803E5E78[];`. Target asm: r31 = grBb_Route_803E5E78 (the StageCallbacks array, .data:0x0, size 0x2F8 = 38 entries of 0x14 each), r29 = r31 + arg0*0x14 indexes into the array, OSReport string args resolve as `addi r3, r31, 0x338` (format string `%s:%d: couldn t get gobj(id=%d)\n` embedded INSIDE grBb_Route_803E617C, a 0x58-byte cross-TU struct at .data:0x304 containing `{0x22, &grBb_Route_803E5E78, &grBb_Route_803E6170 "/GrNBr.dat", &grBigBlueRoute_8020B89C, &grBigBlueRoute_8020B864, &grBigBlueRoute_8020B920, &grBigBlueRoute_8020B95C, &grBigBlueRoute_8020B9CC, &grBigBlueRoute_8020DF78, &grBigBlueRoute_8020DF80, 0x1, 0x0, 0x0, char[0x24] = "%s:%d: couldn t get gobj(id=%d)\n"}`, format string at struct-offset 0x34) and `addi r4, r31, 0x35c` (`grbigblueroute.c` at grBb_Route_803E61D4). Base uses `__FILE__` literal + raw format string → mwcc emits separate `lis/addi` for `@184/@185`, can't fold via the array-base SDA pool optimization, which cascades into r28→r29, r29→r30, r30→r31 register pressure shifts (most of the 28 mismatches are the same regalloc swap repeated). grBb_Route_803E617C is referenced by ground.c:113,136 — moving it out of the .s file changes the cross-TU symbol provider; verify the linker still picks the .c definition. grBb_Route_803E6200 (.data:0x388, 0x3C bytes) is already extern-declared and used by grBigBlueRoute_8020C140; grBb_Route_803E623C (.data:0x3C4, 0x3C bytes "gp->u.car.car_info\\0\\0!(jobj->flags & JOBJ_USE_QUATERNION)") is the HSD_ASSERT message source for grBigBlueRoute_8020BC68. Sdata symbols at 0x804D4850 ("jobj.h") and 0x804D4858 ("translate") and 0x804D4868 ("reb0_jobj") also part of the TU — these are referenced via @sda21 from currently-matched assert sites and should stay if/when data is moved to source.
- **Tried:** Diff inspection + grbigblueroute.s data-section trace (lines 2904-3176). m2c output makes the pattern explicit: `OSReport(grBb_Route_803E5E78 + 0x338, grBb_Route_803E5E78 + 0x35C, 0x117, arg0, ...)` — the offsets reveal the inline-format-string-in-wrapper-struct pattern. Did not attempt source rewrite — same TU-data refactor scope as grOldKongo_8020F52C.
- **Likely fix:** Move the entire TU `.data` segment into source: define `grBb_Route_803E5E78[38]` (StageCallbacks array, with the 4 non-NULL entries at indices 0, 5, 20, ~28 corresponding to grBigBlueRoute_8020BABC/BB68/C140/BC68 callback families plus a few flag entries — read full table from grbigblueroute.s lines 2910-3099), `grBb_Route_803E6170 = "/GrNBr.dat"`, `grBb_Route_803E617C` (0x58-byte wrapper struct with the inline format string at field offset 0x34, see grKongo `grKg_803E1800` template at commit 35ca3ce00), `grBb_Route_803E61D4 = "grbigblueroute.c"`, `grBb_Route_803E6200` (0x3C-byte u16 array of fzerocar params), `grBb_Route_803E623C` (assert message blob). Then OSReport call becomes `OSReport(grBb_Route_803E617C.fmt, grBb_Route_803E61D4, 0x117, gobj_id)` — mwcc folds these into r31-relative addi via the data-pool optimization triggered by the array's lis/addi. Also unblocks the rest of the TU (currently 55.46% fuzzy at TU level — many other functions in this TU likely depend on the same data definitions). Beyond single-function subagent scope; needs TU-wide data refactor identical in shape to the grKongo commit 35ca3ce00 just larger (38 entries vs 12). Sibling grBigBlueRoute_8020DD64 (98.6%, in-progress) is unrelated — pure float-literal externs.

## fn_80188644 (`src/melee/gm/gm_1832.c`) — tu-data-osreport + cross-tu-globals

- **Tags:** `tu-data-osreport`, `cross-tu-globals`, `reloc-symbol-false-positive`, `paired-siblings`
- **Best fuzzy:** 99.8197%
- **Diagnosis:** 14 ARG_MISMATCH at 99.82% fuzzy / 98.92% strict, all reloc-symbol false-positives. Target anchors via lbl_80473700@ha/@l directly with offsets 0/0x2f4/0x2f8/0x2fc/0x300/0x304/0x308/0x30c; base anchors via ...bss.0@ha/@l with offsets +0x1a4 (consistent across all 14 mismatches). The 0x1a4 delta means base merges lbl_80473700 into a combined bss.0 blob 0x1a4 below it. Plus 1 sdata2 anonymous-literal swap: lbl_804DA60C@sda21 (1.0f) vs @674@sda21. Function source is structurally correct (m2c output matches existing structure exactly: saved_count = lbl_80473700.count, then loop populating players[i].slot_type and resetting menu_values 0..7). No regalloc/scheduling/register diffs at all - every diff is a reloc symbol name.
- **Tried:** Manual diff inspection only. Per Permuter Boundary, false diffs from equivalent BSS/global base symbols should not be permuted; per CLAUDE.md, verify whether source really needs changing first. Permuter cannot bridge anchor-symbol divergence per prior fn_80186EFC (same TU!), gm_80173754, fn_80191154, soundtest, mp, it_2725 notes.
- **Likely fix:** TU-wide BSS layout fix in gm_1832.c: same family as sibling fn_80186EFC (already-noted same-TU blocker). Needs reordering / merging / explicit-sizing of BSS symbols so mwcc anchors via lbl_80473700@ha directly rather than picking an earlier symbol as the bss.0 anchor. Specifically lbl_80473700 needs to land 0x1a4 lower in the bss.0 blob, OR be split out so it gets its own anchor. Sibling fn_801884F8 in the same TU is already matched (same BSS-anchor family but different function shape) - per gm_1832.c TU notes the layout is partially-but-not-fully reconciled. The sdata2 @674 (1.0f) anchor also needs a named float static so mwcc stops emitting an anonymous local literal. Multi-symbol cross-function refactor; beyond single-function scope. When the TU-wide fix lands, this function should match for free.

## grOldYoshi_8020F31C (`src/melee/gr/groldyoshi.c`) — tu-data-osreport + cross-tu-globals

- **Tags:** `tu-data-osreport`, `cross-tu-globals`, `literal-pool`
- **Best fuzzy:** 79.7414%
- **Diagnosis:** 79.74% fuzzy (26 strict mismatches). Target uses named .sdata2 globals 'grOy_804DB9A8' (0.0f) and 'grOy_804DB9C0' (0.5f) as the fcmp/fmuls operands; base mwcc generates anonymous '@234'/'@415' literal-pool entries instead. Both resolve to same byte offsets in linked binary, but objdiff penalizes the symbol-name mismatch. Additionally, base sdata2 has 16 mystery bytes at the start (0x00=0.5(double), 0x08=3.0(double)) that target lacks (target sdata2=0x20, base=0x30); these unreferenced doubles are not produced by any visible source construct (rand_range, randi_between, HSD_Randf usage all checked). Beyond the symbol naming, the asm scheduling itself differs: target interleaves the abs(fVar1) computation with the multiplication chain (fmuls f7,f11,f7; fmuls f8,f9,f8; fcmpo f10,f0; fmuls f0,f8,f11; fmadds f0,f11,f0,f7; bge; fneg f10,f10) while base computes abs(fVar1) before the multiplications. Target uses register f7 for both abs(param1) and (fVar3*fVar2); base separates them as f9 and f0.
- **Tried:** (1) Reordered '+': '(fVar3 * fVar2) + fVar3 * (-param2 * 0.5f * fVar3)' instead of original lhs-first form -> dropped to 79.48%. (2) Removed dead static inline 'randi_between' (truly never called) -> sdata2 byte content unchanged, no effect. (3) Added named float globals 'f32 grOy_804DB9A8 = 0.0f' etc. as 'const'/non-const/'extern const' and rewrote function body to use them -> 'const' got constant-folded back to @234 literal (no improvement); without const dropped to 73.5% because mwcc hoists the global load into a single fmr (no reload per use) while target reloads from sda21 each time. The function only matches if mwcc TREATS '0.0f'/'0.5f' as anonymous literal-pool entries while LINK-time symbol resolution provides them as named extern globals.
- **Likely fix:** Likely cross-TU. The named sdata2 globals (grOy_804DB9A8/AC/B0/B8/C0/C4) probably need to be defined in a separate TU/asm file as ACTUAL globals while staying UNDEFINED (extern) in groldyoshi.c. Source-level use of '0.0f'/'0.5f' must remain so mwcc emits @nnn anonymous pool entries that the linker then merges with the named externs. Pattern is similar to gm_801A9B30_OnEnter (named-symbol vs section-anchor reloc) but inverted - here we need the linker to use the named symbol because dtk's asm extraction renamed the @nnn target to grOy_804DB9A8. The mystery 0.5(double)/3.0(double) at sdata2 offset 0x00/0x08 in base is also unexplained - they appear in base.o but not target.o; could be a header-include-order pollution or compiler artifact from -O4,p, source not yet identified. Could potentially be cracked manually by inspecting other gr/ TUs' source for the float-globals declaration pattern (grOy_8020F31C is the only F31C-style helper here).

## grShrineRoute_8020AF38 (`src/melee/gr/grshrineroute.c`) — regalloc + permuter-blocked

- **Tags:** `regalloc`, `permuter-blocked`, `varargs-cr1eq`
- **Best fuzzy:** 77.0517%
- **Diagnosis:** Best 77.05% match with 31 mismatches. Target uses 6 callee-saved regs (r26-r31), base uses 4 (r28-r31). Stack frame -0x38 vs base -0x30. After adding 'float unused1;' local, scale slot moved from 0x14 to 0x18 (matching target) and saved 4 bytes of frame. Remaining diff: target keeps ix*4 (r31), gp (r30), pgobj (r28), gobj (r26), arg1 (r27) ALL callee-saved AND derives &symbols[ix] in r29 inside the if-branch via 'addi r29, r4, 0x108'. Base computes &symbols[ix] once in r31 outside the branch and reuses r30 for pgobj after ix dies. Pure register-allocation territory.
- **Tried:** (1) HSD_GObj** sym_p alias rewrite using *sym_p three times - dropped to 72.22%; (2) reorder Ground* gp / s32 ix declarations - no change; (3) float unused1 added before ix decl - +0.08% (76.97% -> 77.05%), kept (matches similar functions in TU like grShrineRoute_8020AE08). PERMUTER BLOCKED: vendor/decomp-permuter/import.py fails to assemble target.s with 'unsupported relocation against cr1eq' from the 'crclr cr1eq' emitted for the varargs efSync_Spawn call - cluster permuter cannot be dispatched.
- **Likely fix:** Two paths: (a) tooling fix - patch decomp-permuter import.py / target.s post-processing to strip or rewrite the 'crclr cr1eq' reloc so binutils-as accepts it, then permuter can attempt regalloc shuffling locally/cluster; (b) source-level - find a shape that forces mwcc to keep both gp AND ix*4 separately as callee-saved without folding them into an &symbols[ix] alias. Possibly use index arithmetic that touches symbols[ix] through a different path each time, or split the function so the 4-bytes-of-extra-locals encourages 6-reg allocation. Current structure already mirrors the matched grKongo_801D5340/grOldKongo_8020F52C dispatch functions but those have different control flow.

## fn_801FC9AC (`src/melee/gr/grinishie1.c`) — tu-data-osreport + cross-tu-globals

- **Tags:** `tu-data-osreport`, `cross-tu-globals`
- **Best fuzzy:** 99.7812%
- **Diagnosis:** Best fuzzy 99.78%/strict 99.47% with 18 mismatches, all downstream of missing TU-wide sdata2 const declarations. Target grinishie1.o has 12 named sdata2 globals (grI1_804DB5C0..804DB608, mix of f32/f64, totaling 0x50 bytes) emitted as 'g' symbols. Base obj has only TU-local @NNN pool entries. Mismatch breakdown: 4x lfd reloc target=grI1_804DB608@sda21 (the s32->f32 magic cookie 0x4330000000000000) vs base=@840@sda21 (local pool); 14x stack offset deltas (0x30 vs 0x28 frame; 0x2c/0x28 vs 0x24/0x20 stores) - downstream of the magic cookie symbol-class change triggering different scratch slot layout. Function source itself is correct (matches m2c output and grZebes/sibling pattern).
- **Tried:** Manual diff inspection only - no source-shape attempts since the function is structurally correct and per Permuter Boundary 'Do not use permuter for false diffs caused by equivalent BSS/global base symbols'.
- **Likely fix:** TU-wide refactor: declare static const f32/f64 globals matching the 12 named sdata2 entries (grI1_804DB5C0/C4/C8/CC/D0/D4/D8/E0/E8/F0/F4/F8/600/604/608 - some referenced as 1.0f/4000.0f/5.0f in grInishie1_801FA90C, others throughout the TU per asm grep). Same pattern as it_80274DAC and Exception_ReportStackTrace. Beyond single-function scope - mama Claude or human refactor required. Sibling grInishie1_801FA9B4 matched (5b90a7064) by adding StageData/cb-table data declarations; this case needs the float-pool counterpart.

## un_80301964 (`src/melee/if/soundtest.c`) — tu-data-osreport + cross-tu-globals

- **Tags:** `tu-data-osreport`, `cross-tu-globals`, `paired-siblings`, `reloc-symbol-false-positive`
- **Best fuzzy:** 98.125%
- **Diagnosis:** Fuzzy 98.125%, strict 98.05%, 3 mismatches, all reloc-symbol false-positives. Target uses un_803FD274 with @ha/@l (full-address: lis r3,@ha; addi/stw via r3) and un_804D5990 with @sda21 (single 'li r4, un_804D5990@sda21'). Base inverts both: un_803FD274 via @sda21 ('stw r0, un_803FD274@sda21') and un_804D5990 via @ha/@l (lis r3,@ha; addi r4,r3,@l). Both symbols' SDA-range membership is inverted between target and base. un_803FD274 is declared at line 123 as 'extern void* un_803FD274;' (.data), un_804D5990 at line 169 as 'extern char un_804D5990[];' (.sdata-region but not declared as static within this TU). The function source itself (if-arg-eq-1, OSReport, lbSnap_8001E058, do/while loop, lbSnap_8001DE8C, GObj_Create, GObj_SetupGXLink, store, HSD_SObjLib_803A477C, store .x10/.x14/.x40 |= 2, store gobj) is semantically correct and matches m2c output exactly.
- **Tried:** Manual diff inspection only; no source-shape attempts. Per Permuter Boundary ('Do not use permuter for false diffs caused by equivalent BSS/global base symbols'), permuter is contraindicated. Per existing tu-data-osreport notes for sibling functions in same TU (un_802FF7DC at 72.76%, un_80300AF4 at 74.28%), the soundtest.c TU has known TU-wide BSS/.data/.sdata layout issues that cause mwcc to pick different anchor symbols and SDA-range membership; these cannot be bridged from inside a single function.
- **Likely fix:** TU-wide reconstruction of soundtest.c .data/.sdata layout. The two flipped anchors suggest un_803FD274 needs to be defined (not just extern'd) earlier in this TU so it lands inside the .data anchor pool, while un_804D5990 needs to be defined as a TU-local sdata extern/declaration so mwcc can reach it via @sda21. Pairs with un_802FF7DC (72.76%), un_80300AF4 (74.28%), and the as-yet-unmatched siblings un_80300B58 sharing the same TU-wide blocker. One unified data-pool restructure (declare un_803FD274/un_803FD28C/un_803FD29C/un_803FD2AC/un_803FD224/etc as static .data members with proper sizes/initializers, and un_804D5990 as a static sdata declaration anchored consistently) likely lifts all of these simultaneously. Beyond single-function scope.

## grMuteCity_801F2C10 (`src/melee/gr/grmutecity.c`) — tu-data-osreport + cross-tu-globals

- **Tags:** `tu-data-osreport`, `cross-tu-globals`, `reloc-symbol-false-positive`
- **Best fuzzy:** 99.3651%
- **Diagnosis:** 99.37% fuzzy / 99.29% strict, 7 ARG_MISMATCH, all reloc-symbol false-positives. The single root divergence is on lfs f0, grMc_804DB4F4@sda21 (target) vs lfs f0, @913@sda21 (base) for the 3.0f literal in 'pos->y > y - 3.0F'. grMc_804DB4F4 is .sdata2:0xFC = .float 3 in the asm dump (build-linux/GALE01/asm/melee/gr/grmutecity.s lines 4819-4822). The other 6 mismatches (f0/f1 register swap on the unkE4 / unkF0 lfs pair, and downstream fsubs/fcmpo argument order) are pure register-allocation cascade caused by mwcc loading the named global sdata2 anchor with different scheduling than the auto-generated @913 literal pool entry. The entire TU's sdata2 .float pool (grMc_804DB484/488/48C/490/4A0/4A4/4B8/4BC/4C0/4C4/4C8/4CC/4D0/4D4/4D8/4DC/4E0/4E4/4E8/4EC/4F0/4F4 ~22 anchors visible in asm 4700-4822) is unnamed in src/melee/gr/grmutecity.c. Function source is structurally correct (m2c output already matches existing structure).
- **Tried:** Manual diff inspection only. No source-shape attempts. Permuter Boundary forbids permuter on literal-pool/anchor divergence (confirmed across all sibling tu-data-osreport entries: it_80274DAC, mpGetSpeed, fn_801803FC, un_80317A60). Sibling grMuteCity_801EFD0C matched recently (8ebd28c24) via the grZebes data-symbol pattern but that was a u16[10] array reorganization in .data, not sdata2 floats. Sibling grMuteCity_801EFC6C is matched and uses grMc_804D69D0@sda21 directly, confirming named sda21 anchors work in this TU once declared.
- **Likely fix:** TU-wide sdata2 reconstruction: declare all grMc_804DB484..4F4 sdata2 statics as named static floats with the right values and ordering matching the asm pool (e.g. 'static const f32 grMc_804DB4F4 = 3.0f;' or whatever declaration shape mwcc emits as named sdata2). Once 3.0f is anchored via grMc_804DB4F4@sda21 in the source, all 7 mismatches collapse simultaneously (the register-allocation cascade is downstream of the literal load). Multi-symbol cross-function refactor since the same pool is referenced by ~22 other floats throughout grmutecity.c (3.0f x3 in spF4/F8/FC at line 1460-1462, 0.5f at line 1309, etc). Beyond single-function scope. Same blocker class as it_80274DAC, fn_801803FC, mpGetSpeed.

## hsd_80394950 (`src/sysdolphin/baselib/particle.c`) — tu-data-osreport + reloc-symbol-false-positive

- **Tags:** `tu-data-osreport`, `reloc-symbol-false-positive`, `regalloc`
- **Best fuzzy:** 94.3871%
- **Diagnosis:** Best fuzzy 96.16% / strict 95.76%, 17 mismatches. (1) 5 ARG_MISMATCH on the OSReport string-pool anchor: target uses lbl_8040AB00@ha/@l with offsets 0x784/0x7bc/0x7d4/0x80c; base uses ...data.0@ha/@l with offsets 0x528/0x554/0x56c/0x598. Same anchor symbol issue documented for Exception_ReportStackTrace in this same TU (particle.c). (2) 12 mismatches in loop 2: target uses r29=index r30=pointer (matching loop 1); base uses r30=index r29=pointer (swap). Plus a 3-instruction scheduling reorder of addi r3,r31,0x80c relative to crset cr1eq and mr r4,r29. These regalloc/scheduling differences appear downstream of the data-pool anchor choice driving register pressure differently in loop 2.
- **Tried:** (a) Added separate var names j/q for loop 2 to break aliasing - regressed to 30 mismatches (more reg shuffling). (b) Swapped init order in loop 2 (p=ctx; i=0) - same 17 mismatches but worse fuzzy score from order metric. (c) Manual diff inspection confirmed loop 1 source already matches base bit-for-bit; only loop 2 + reloc anchors diverge.
- **Likely fix:** Same TU-wide data-pool refactor needed for Exception_ReportStackTrace: reorganize particle.c .data so OSReport format strings anchor via lbl_8040AB00 with offsets 0x784/0x7bc/0x7d4/0x80c rather than mwcc's automatic ...data.0 + 0x528-region anchor. Multi-symbol cross-function refactor; beyond single-function scope. Once the anchor symbol matches, the loop 2 register-allocation differences will likely fall out (downstream of data-pool register pressure).


## ftKb_MsSpecialNEnd_Anim & ftKb_MsSpecialAirNEnd_Anim (`src/melee/ft/chara/ftKirby/ftKb_SpecialNYs.c`) — cross-tu-globals + paired-siblings

- **Tags:** `cross-tu-globals`, `reloc-symbol-false-positive`, `paired-siblings`, `regalloc`
- **Best fuzzy:** 98.23% (N) / 98.87% (Air), 22/18 mismatches on 62-instr functions
- **Diagnosis:** Two paired siblings, identical body shape, single-call divergence (`ft_8008A2BC` vs `ftCo_Fall_Enter`). All 22 (N) / 18 (Air) mismatches root in one issue: target uses `lfd f31, ftKb_Init_804D9578@sda21` (named cross-TU sdata2 global = `S32_TO_F32` magic = `0x4330000080000000`); base emits anonymous `@623@sda21` local literal with the same value. The named symbol `ftKb_Init_804D9578` is registered in symbols.txt (sdata2:0x804D9578, double, scope global) and per splits.txt this address falls *inside* `ftKb_SpecialNYs.c`'s own sdata2 range (0x804D9554-0x804D95B0). All other mismatches are downstream regalloc cascade: r27↔r31 (fp), r25↔r31 (lis 0x8889 magic), r29↔r30 (ms_da pointer), driven by different literal-pool register pressure when mwcc anchors via @623 vs the named symbol.
- **Tried:** (1) `extern double const ftKb_Init_804D9578;` declaration — mwcc dropped the extern (it's referenced only via internal s32→double conversion magic, not source-named) and kept emitting `@623`. Symbol absent from obj. (2) `double const ftKb_Init_804D9578 = S32_TO_F32;` definition — symbol is now defined in obj at sdata2 offset 0x8, but mwcc *also* emits a separate @623 at sdata2 offset 0x10 with the same value, AND uses @623 (not the named symbol) for the s32→double conversion. Both literals coexist; the function still references @623. Dashboard fuzzy unchanged (still 98.23%/22 mismatches). (3) Source-shape rewrite of the loop: replaced `HitCapsule* hit = fp->x914; ... hit++;` with `u8* walker = (u8*) fp; ... (HitCapsule*)(walker + 0x914); walker += sizeof(HitCapsule);` — successfully forced mwcc to emit `r28 = fp` and `addi r3, r28, 0x914` at the use site (matching target's `addi r28, r27, 0x0` / `lwz 0x914(r28)` / `addi r3, r28, 0x914` pattern). Combined with `(s32)` casts on `ms_da->base_damage` and `additional_damage_per_iteration` to force the s32→double (xoris+magic) conversion path instead of u32→double. Together these dropped mismatches 25→22 and fuzzy 96.32%→98.23%.
- **Permuter contraindicated:** Per Permuter Boundary, false diffs from equivalent BSS/global base symbols should not be permuted. The 22 remaining mismatches are all reloc-name + downstream regalloc cascade — permuter would shuffle registers without bridging the literal-pool anchor.
- **Likely fix:** TU-data refactor for `ftKb_SpecialNYs.c`'s sdata2 (range 0x804D9554-0x804D95B0). Need to define the magic constant at the *exact* address 0x804D9578 (sdata2 offset 0x24 from TU base 0x804D9554) by declaring the right sequence of named sdata2 globals in source so mwcc lays them out byte-aligned with the target. This may require declaring the surrounding floats/doubles at offsets 0x00-0x20 first, then `double const ftKb_Init_804D9578 = S32_TO_F32;` at the right slot. Prior matched siblings in this TU (e.g. ftKb_SpecialNYs_8010929C, ftKb_SpecialN_800Exxx family) emit only @NNN literals so the address-stable layout has never been required. Same family as `fn_80122B54`, `grOnett_801E40E4`, `it_802B56E4`. Beyond single-function subagent scope.
- **Sibling family:** Both `ftKb_MsSpecialNEnd_Anim` (98.23%) and `ftKb_MsSpecialAirNEnd_Anim` (98.87%) share the exact same blocker; one TU-data fix should resolve both.

## it_802799E4 (`src/melee/it/it_2725.c`) — tu-data-osreport + cross-tu-globals

- **Tags:** `tu-data-osreport`, `cross-tu-globals`, `paired-siblings`, `reloc-symbol-false-positive`
- **Best fuzzy:** 99.8507%
- **Diagnosis:** Fuzzy 99.85% / strict 99.63%, 5 mismatches on a 67-instr function. All mismatches reduce to TU-wide sdata2 anchor divergence: (1) 3 ARG_MISMATCH on it_804DC7B0@sda21 (F32_MAX) and it_804DC7AC@sda21 (0.0f) vs base @2545@sda21 / @293@sda21 anonymous compiler-generated literal pool entries. (2) 2 ARG_MISMATCH on lbz r28 vs r0 then extrwi r28, r28 vs extrwi r28, r0 at the opcode load before Command_Execute - this is a correlated register-alloc swap downstream of the literal-pool layout (mwcc moves the opcode lbz forward into r0 in base because the float-literal materialization shape differs). Function source itself is structurally and semantically correct: simple cmd-loop dispatcher reading opcodes from cmd->u, calling Command_Execute, dispatching it_803F22A8[opcode-10] table. m2c output matches the existing source.
- **Tried:** Manual diff inspection only; no source-shape attempts. Per Permuter Boundary rules ('Do not use permuter for false diffs caused by equivalent BSS/global base symbols'), permuter is contraindicated for reloc-symbol/anchor false-positives. Same blocker family as sibling it_80274DAC and it_80274740 in same TU; their notes confirm permuter cannot bridge literal-pool/anchor divergence (it_80274DAC plateaued at score=5 after 70min cluster idle).
- **Likely fix:** TU-wide reconstruction of the commented-out sdata2 statics block at it_2725.c:4716+ (the '/// static f32 it_804DC7AC = 0.0f;' / '/// static f32 it_804DC7B0 = F32_MAX;' comments at lines 4747-4748). Declaring these as real named static const f32 entries (in correct order with surrounding it_804DC708/77C/780/788/790/etc) should make mwcc anchor via the named symbols instead of generating @NNN local literals. Once declared, all 5 mismatches likely resolve simultaneously since the r28/r0 register swap is downstream of literal-pool layout (mwcc reschedules the lbz when literal materialization changes shape). Pairs with it_80274DAC, it_80274740 - same TU, same fix. Multi-symbol cross-function refactor, beyond single-function scope.

## fn_8024FC48 (`src/melee/mn/mndatadel.c`) — regalloc + permuter-blocked

- **Tags:** `regalloc`, `permuter-blocked`, `varargs-cr1eq`
- **Best fuzzy:** 98.339% (strict 97.694%, 20 mismatches on 62-instr function)
- **Diagnosis:** Function is structurally correct; m2c output matches existing source. Adding `PAD_STACK(8);` at end of locals (matching sibling fn_8024FBA4 style) brought match from 98.258%/25 mismatches to 98.339%/20 mismatches by aligning frame size to 0x30 and stmw at 0x1c. All 20 remaining mismatches are pure register-allocation shift: target uses gobj→r30, data→r29, user_data→r31, i→r27, loop_ptr→r28 with jobj at sp+0x10; base produces gobj→r27, data→r30, user_data→r31, i→r28, loop_ptr→r29 with jobj at sp+0xC. Same mwcc instruction sequence, all DIFF_ARG_MISMATCH (no INSERT/DELETE). Calls variadic `lb_80011E24` which emits `crclr cr1eq`.
- **Tried:** (1) Inlining `((u8*) gobj->user_data)[0]` instead of `user_data[0]` for the comparison — no effect (mwcc still hoists user_data load). (2) PAD_STACK(8) at end of locals — fixed frame size, dropped 5 mismatches. (3) `u8 _pad[8]` declared before jobj — placed below jobj (jobj at sp+0xC, target wants 0x10). (4) `u8 _pad[8]` after jobj — placed below jobj too (jobj at sp+0x14, target wants 0x10). Settled on canonical PAD_STACK(8) at end matching sibling fn_8024FBA4 shape.
- **Permuter blocker:** `import.py` exits 1 on `Error: unsupported relocation against cr1eq` from binutils when assembling target.s — the variadic `lb_80011E24` call emits `crclr cr1eq` (FPR-args bitmask) which binutils 2.x rejects as a relocation. `permute fn_8024FC48` confirms the blocker:
  - `target.s:82: Error: unsupported relocation against cr1eq`
  - `import.py failed (exit 1)`
  - Cluster dispatch via `--auto-permute --cluster` silently no-ops after import.py fails — no pidfile, no scratch dir, doesn't appear in `budget`.
- **Likely fix:** Same blocker family as fn_801652D8, un_80308354, grShrineRoute_8020AF38, grFlatzone_80216F48 (all `regalloc` + `permuter-blocked` + `varargs-cr1eq`). Either (a) patch `vendor/decomp-permuter/import.py` to translate `crclr cr1eq` → `crclr 6` (or strip the line) before assembly, then re-dispatch — pure regalloc shuffle, low iteration count expected to land; or (b) discover a source-shape trick that flips the priority order of gobj vs data live ranges (gobj currently gets lowest-priority callee-saved slot r27 because mwcc decides data has higher priority; would need gobj's effective live-range × frequency to dominate data's). Tried (b) variants did not move the allocator.

## hsd_80394434 (`src/sysdolphin/baselib/particle.c`) — tu-data-osreport + reloc-symbol-false-positive

- **Tags:** `tu-data-osreport`, `cross-tu-globals`, `reloc-symbol-false-positive`
- **Best fuzzy:** 94.10% (11 mismatches on 68-instr function)
- **Diagnosis:** All 11 mismatches are reloc-symbol false-positives at the BSS anchor. Target compile uses `lis r4, hsd_804CF810@ha; addi r31, r4, hsd_804CF810@l; addi r30, r31, 0x4` then loads via `0x0(r31), 0x0(r31), 0x4(r31), 0x8(r31), 0x4c(r31)` — i.e. anchors via the named struct symbol `hsd_804CF810`. Base compile emits `lis r4, ...bss.0@ha; addi r4, r4, ...bss.0@l; addi r31, r4, 0x28; addi r30, r4, 0x2c` then loads via `0x28(r4), 0x28(r4), 0x2c(r4), 0x30(r4), 0x74(r4)` — i.e. anchors on the bss-section start (`hsd_804CF7E8` is at `0x4CF7E8`, `hsd_804CF810` is at `0x4CF810`, delta = `0x28`). Linker resolves both forms to the same address; existing source comment confirms "linked code matches 100%". Same TU as fn_80393C14 (which used the *opposite* trick — adding pointer aliases to switch INTO bss.0 anchoring — to match). Function source is structurally and semantically correct; m2c output already matches the existing source.
- **Tried:** (1) Removed `s32* x4_ptr = (s32*) sp + 1;` and replaced `*x4_ptr` with `sp->x4` — regressed to 91.43% / 28 mismatches (lost the `addi r30, r31, 0x4`, plus regalloc cascade r25-r30). (2) Replaced `(s32*) sp + 1` with `&sp->x4` — regressed to 91.68% / 34 mismatches. Reverted both, back at baseline 94.10%.
- **Permuter contraindicated:** Per Permuter Boundary, false diffs from equivalent BSS/global base symbols should not be permuted. The 11 mismatches are 100% reloc-name divergence (lis/addi pair on `hsd_804CF810` vs `...bss.0+0x28`), which permuter cannot bridge.
- **Likely fix:** TU-wide BSS layout refactor for particle.c. The bss-section anchor needs to become `hsd_804CF7E8` (or moved earlier) so that mwcc anchors hsd_80394434's accesses via the named struct symbol rather than via a generic bss.0 + 0x28. Probably requires reordering or merging the BSS declarations in particle.static.h such that `hsd_804CF810` becomes the section start, OR introducing extra named statics so mwcc's anchor heuristic picks the named symbol over the section base. Same blocker family as Exception_ReportStackTrace, hsd_80394950 (both same TU). Sibling: this is the *inverse* problem from fn_80393C14 (matched by ADDING pointer aliases to switch INTO bss.0 anchor); here we'd need to switch OUT of bss.0. Multi-symbol cross-function refactor; beyond single-function scope.

## lb_800115F4 (`src/melee/lb/lb_00F9.c`) — tu-sdata2-globals + regalloc

- **Tags:** `tu-sdata2-globals`, `regalloc`, `float-literal`
- **Best fuzzy:** 99.2254%
- **Diagnosis:** 99.0% (13 mismatch). One mismatch is the float literal pool: target uses named global lb_804D7BE8 (= 0.1 as double in .sdata2 at 0x804D7BE8) for the > 0.1 comparison, but base emits an anonymous @687 literal. The lb_00F9 TU has many unused named .sdata2 globals (lb_804D7BA0=1.0f, lb_804D7BA8=0.5, lb_804D7BB0=3.0, lb_804D7BB8=1.0, lb_804D7BC0=0.05, lb_804D7BC8=4503601774854144, lb_804D7BE0=0.1f, lb_804D7BE8=0.1d, lb_804D7BF0=pi/2, lb_804D7BF4=1e-5, etc, all .double/.float) not yet declared in source. Base TU sdata2 = 0xC8 bytes vs target 0xE0; adding lb_804D7BE8 alone would shift literal pool ordering across all functions in TU. The other 12 mismatches are a persistent r3<->r5 register allocation swap in the inline node-removal block (prev / head pointers in the while-loop scanner) — likely also influenced by literal pool layout shifting how the inliner spills. Same inline pattern appears in lb_80011850 per @todo comments.
- **Tried:** Swapping declaration order of var_r3/prev (no change). The reg-alloc swap is mechanical and persists.
- **Likely fix:** TU-level fix: declare all named lb_804D7B[A0..C80] globals as 'const f32 lb_804D7BXX = ...' / 'const f64 lb_804D7BXX = ...' in lb_00F9.c in the right order matching the asm sdata2 layout. Reference lb_804D7BE8 directly in the > 0.1 comparison (e.g. via 'extern const double lb_804D7BE8;'). This will likely also resolve the r3<->r5 swap as a side effect of correct literal pool ordering. Pattern parallels lbcollision.c which already declares lbColl_804D7A* constants at top of file.

## ftCo_800BE6AC (`src/melee/ft/chara/ftCommon/ftCo_ThrownKirby.c`) — tu-data-osreport + mwcc-aliasing

- **Tags:** `tu-data-osreport`, `mwcc-aliasing`, `reloc-symbol-false-positive`
- **Best fuzzy:** 97.6812%
- **Diagnosis:** 7 mismatches at 97.32% fuzzy on 69-instr function. (1) lfs f0,ftCo_804D8BF4@sda21 vs @252@sda21 -- 1.0f anonymous sdata2 pool entry; 'float const ftCo_804D8BF4 = +1' declared at line 41 but mwcc still emits @252 instead. (2) Extra fmuls f1,f1,f3 + fadds f0,f0,f1 in target vs base fmadds f0,f3,f1,f0 -- mwcc fuses (1-xC) + ((..)/x10 * xC) into fmadds; target binary has them split. (3-6) li r3/r5 ftCo_804D3BE0/BE8@sda21 vs @249/@250 -- anonymous strings for __assert; 'extern char* ftCo_804D3BE0/BE8' declared at lines 42-43 but mwcc emits anonymous pool entries.
- **Tried:** 8 source-shape variants: (a) baseline natural form (1-xC) + ((..)*xC), 7 mismatches FMA-fused; (b) swapped order ((..)*xC) + (1-xC), same fusion; (c) explicit ftCo_804D8BF4 reference (no change to pool); (d) f32 t temp computing the multiplication separately (BROKE FMA but added 4 bytes, shifted frame 0x28->0x30, 28 mismatches at 95.84%); (e) f32 t declared after Vec3 scale (same frame shift); (f) scale.x=mul; scale.x=scale.y=scale.z=scale.x+(1-xC) (BROKE FMA but extra stfs at 0x14 from intermediate write, 8 mismatches at 97.90%); (g) scale.z=full expr; scale.x=scale.y=scale.z (similar); (h) 1.0f vs 1 literal types -- identical. Conclusion: cannot break FMA fusion without adding a stack write (temp variable shifts frame) or extra store (intermediate write to scale.x). Target asm has frame=0x28 with locals at 0x14/18/1C and a non-fused fmuls/fadds pair, which is unreachable in single-function source.
- **Likely fix:** tu-data-osreport family blocker. 5/7 mismatches are anonymous-vs-named sdata2/data pool divergence. Source declarations exist (lines 41-43) but mwcc still emits @252/@249/@250 anonymous pool entries -- the named symbols are 'extern' for strings or unreferenced literals not in the right pool position. The 2 FMA mismatches may be downstream of the literal-pool layout (mwcc's instruction scheduling depends on what's in the pool and its order). Need TU-wide pool reconstruction: declare all ftCo_804D8BD0..BF4 sdata2 floats and ftCo_804D3BE0..BF0 strings as real definitions in correct order so mwcc anchors via named symbols. Same blocker family as Exception_ReportStackTrace, mpGetSpeed, it_80274DAC, fn_801803FC, lbMthp_8001F624 -- beyond single-function scope.

## lbSnap_8001DF20 (`src/melee/lb/lbsnap.c`) — regalloc

- **Tags:** `regalloc`
- **Best fuzzy:** (unknown)
- **Diagnosis:** Pure r5<->r6 regalloc swap on 6 instructions (98.16% match). Target loads lbSnap_80433380.x0 into r5; base picks r6. The function uses the pointer 3 times (offset arithmetic, xC load, x1C store) — compiler CSEs the load into one base register slot regardless of source shape.
- **Tried:** (1) bind pointer to local void* p before reuse: CSE'd back, no change. (2) reorder x1C store before x14 derivation: regression to 14 mismatches (broke layout).
- **Likely fix:** Permuter cluster job — canonical regalloc territory. Reasonable RANDOMIZE_SCHED/RANDOMIZE_TYPE chance of flipping r5<->r6 selection. Cannot dispatch from this agent: harness build-linux dir empty in this worktree, 'target object missing' on auto-permute call. Mama Claude should dispatch from main repo cwd.

