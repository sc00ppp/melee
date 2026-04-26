#!/usr/bin/env python3
"""data_manifest.py — pre-extract per-TU data sections + relocations.

Builds a JSON manifest of every matched .o file's data sections (.data,
.sdata, .sdata2, .rodata, .bss) along with the relocation entries that
apply to each symbol. Subagents looking up missing TU-data symbols (the
grZebes pattern) can query this manifest instead of re-deriving each
value from objdump.

CRITICAL: a .data symbol containing function pointers stores zero bytes
plus relocation entries — bytes alone are misleading. The manifest
records relocations per symbol so consumers can reconstruct what each
slot points at.

Only fully-complete units (metadata.complete == True, i.e. both code AND
data 100%-matched) are included; an unmatched .o's bytes reflect current
source output, NOT the DOL. 14 units in this repo have matched code but
unmatched data — gating on code alone would expose stale data bytes.

Manifest path: build-linux/data-manifest.json (gitignored).

Usage:
    python tools/data_manifest.py build       # (re)build manifest
    python tools/data_manifest.py query <sym> # look up a symbol
"""

from __future__ import annotations

import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
WSL_DISTRO = "Ubuntu"
WSL_ROOT = "/mnt/c/Users/david/projects/melee"
REPORT = ROOT / "build-linux" / "GALE01" / "report.json"
OBJ_ROOT = ROOT / "build-linux" / "GALE01" / "obj"
MANIFEST = ROOT / "build-linux" / "data-manifest.json"
DATA_SECTIONS = (".data", ".sdata", ".sdata2", ".rodata", ".bss")
DELIM = "@@@DM_FILE@@@"


def wsl_run_script(script: str) -> subprocess.CompletedProcess:
    """Pipe a bash script into WSL Ubuntu via stdin (no -c).

    wsl.exe mangles $VAR in -c argument strings (Windows-side env subst), so
    we feed the script as bash stdin instead. Script runs cd'd to repo root.
    Bytes mode avoids subprocess turning \n into \r\n on Windows pipes
    (which would mangle here-doc terminators and paths).
    """
    full = (f"cd {WSL_ROOT}\n{script}\n").encode("utf-8")
    proc = subprocess.run(
        ["wsl", "-d", WSL_DISTRO, "--", "bash"],
        input=full,
        capture_output=True,
        check=False,
    )
    proc.stdout = proc.stdout.decode("utf-8", errors="replace")
    proc.stderr = proc.stderr.decode("utf-8", errors="replace")
    return proc


# ---------------------------------------------------------------------------
# report.json
# ---------------------------------------------------------------------------


def load_report() -> dict:
    if not REPORT.exists():
        sys.stderr.write(
            f"ERROR: {REPORT} does not exist. Run "
            "`wsl -d Ubuntu -- bash -lc \"cd /mnt/c/Users/david/projects/melee "
            "&& ninja build-linux/GALE01/report.json\"` first.\n"
        )
        sys.exit(1)
    return json.loads(REPORT.read_text())


def check_report_fresh() -> None:
    """Fail loudly if report.json is older than any .o under obj/."""
    report_mtime = REPORT.stat().st_mtime
    newest_obj = 0.0
    newest_path = ""
    for p in OBJ_ROOT.rglob("*.o"):
        m = p.stat().st_mtime
        if m > newest_obj:
            newest_obj = m
            newest_path = str(p)
    if newest_obj > report_mtime:
        sys.stderr.write(
            "report.json is stale (older than .o files). Run "
            "`wsl -d Ubuntu -- bash -lc \"cd /mnt/c/Users/david/projects/melee "
            "&& ninja build-linux/GALE01/report.json\"` first.\n"
        )
        sys.stderr.write(f"  newest .o: {newest_path}\n")
        sys.exit(1)


def matched_units(report: dict) -> list[dict]:
    """Return units with metadata.complete == True (both code and data 100%)."""
    out = []
    for u in report.get("units", []):
        if u.get("metadata", {}).get("complete") is True:
            out.append(u)
    return out


def unit_obj_path(unit: dict) -> Path:
    """Map report unit name (`main/melee/lb/lbcommand`) -> obj/melee/lb/lbcommand.o."""
    name = unit["name"]
    if name.startswith("main/"):
        rel = name[len("main/"):]
    else:
        rel = name
    return OBJ_ROOT / f"{rel}.o"


def unit_source_path(unit: dict) -> str:
    """Best-available source path for keying the manifest."""
    src = unit.get("metadata", {}).get("source_path")
    if src:
        return src
    # Fallback: synthesise from name (rare in this repo).
    name = unit["name"]
    rel = name[len("main/"):] if name.startswith("main/") else name
    return f"src/{rel}.c"


# ---------------------------------------------------------------------------
# objdump parser
# ---------------------------------------------------------------------------


# Symbol-table line: "<addr> <flags 7-cols> <section>\t<size> <name>"
# powerpc-eabi-objdump -t output. We want global object symbols ('O') in data
# sections. Format example:
#   00000000 g     O .data\t00000040 lbCommand_803B9840
#   00000000 l     O .sdata2\t00000008 @4
SYM_RE = re.compile(
    r"^([0-9a-fA-F]+)\s"      # value (offset within section in .o)
    r"([lgu! ])"               # local/global/unique/!
    r"([w ])"                  # weak
    r"([C ])"                  # constructor
    r"([W ])"                  # warning
    r"([Ii ])"                 # indirect/indirect-function
    r"([dD ])"                 # debugging
    r"([FfO ])"                # function/file/object
    r"\s(\S+)"                 # section
    r"\s+([0-9a-fA-F]+)"       # size
    r"\s(.*)$"                  # name (may include ".hidden " prefix or version)
)

RELOC_HEADER_RE = re.compile(r"^RELOCATION RECORDS FOR \[([^\]]+)\]:")
SECTION_HEADER_RE = re.compile(r"^Contents of section ([^:]+):")
HEX_LINE_RE = re.compile(
    r"^\s*([0-9a-fA-F]+)\s((?:[0-9a-fA-F]{2,8}\s){1,4})"
)
RELOC_ROW_RE = re.compile(
    r"^([0-9a-fA-F]+)\s+(\S+)\s+(.*)$"
)


def parse_objdump(text: str) -> dict:
    """Parse `objdump -t -s -r` output for a single .o file.

    Returns:
        {
          "symbols":   { section: [ {name, offset, size}, ... ] },
          "section_bytes": { section: hexstring },
          "relocs":    { section: [ {offset, type, target, addend}, ... ] },
          "section_addrs": { section: int  },  # virtual address per section if available
        }
    """
    symbols: dict[str, list[dict]] = {}
    section_bytes: dict[str, str] = {}
    relocs: dict[str, list[dict]] = {}

    lines = text.splitlines()
    i = 0
    n = len(lines)
    mode = None  # 'symtab' | 'section_contents' | 'relocs'
    cur_section = None

    while i < n:
        line = lines[i]
        stripped = line.strip()

        if stripped == "SYMBOL TABLE:":
            mode = "symtab"
            i += 1
            continue

        m = RELOC_HEADER_RE.match(stripped)
        if m:
            mode = "relocs"
            cur_section = m.group(1)
            relocs.setdefault(cur_section, [])
            i += 1
            # skip header row "OFFSET   TYPE   VALUE"
            if i < n and lines[i].lstrip().startswith("OFFSET"):
                i += 1
            continue

        m = SECTION_HEADER_RE.match(stripped)
        if m:
            mode = "section_contents"
            cur_section = m.group(1)
            section_bytes.setdefault(cur_section, "")
            i += 1
            continue

        if mode == "symtab":
            if not stripped:
                mode = None
                i += 1
                continue
            # Symbol line. Robust split: objdump uses fixed columns + tab before size.
            # Expected: "<value> <flags> <section>\t<size> <name>"
            # Split on tab first to separate size+name half.
            if "\t" in line:
                left, right = line.split("\t", 1)
                # left: "<value> <flags-7> <section>"
                left_parts = left.split()
                if len(left_parts) >= 2:
                    value_hex = left_parts[0]
                    section = left_parts[-1]
                    # right: "<size> <name>"
                    right_parts = right.split(None, 1)
                    if len(right_parts) == 2:
                        size_hex, name = right_parts
                        # Strip ".hidden " visibility prefix.
                        if name.startswith(".hidden "):
                            name = name[len(".hidden "):]
                        # objdump may append " (alias)" or version info; take first token-ish.
                        # For object names we keep the whole remainder minus visibility.
                        name = name.strip()
                        # Filter: only object symbols ('O') in flag block — column 7 of flag set.
                        # Easier: detect 'O' in the 7-char flag field between value and section.
                        # left == "value flag1 flag2 ... section". The flag chars sit right
                        # after the value. We require an 'O' or 'F' marker ("O" = object).
                        flag_blob = " ".join(left_parts[1:-1])
                        is_object = "O" in flag_blob.split() or " O " in f" {flag_blob} "
                        # Quick check: any standalone 'O' token
                        is_object = any(tok == "O" for tok in flag_blob.split())
                        if is_object and section in DATA_SECTIONS:
                            symbols.setdefault(section, []).append({
                                "name": name,
                                "offset": int(value_hex, 16),
                                "size": int(size_hex, 16),
                            })
            i += 1
            continue

        if mode == "section_contents":
            if not stripped or stripped.startswith("Contents of section"):
                # handled by SECTION_HEADER_RE next loop iteration; here just blank
                if stripped.startswith("Contents of section"):
                    continue  # don't advance
                i += 1
                continue
            hm = HEX_LINE_RE.match(line)
            if hm:
                hexgroups = hm.group(2).split()
                section_bytes[cur_section] += "".join(hexgroups)
                i += 1
                continue
            else:
                # Line that doesn't match — probably end of contents block.
                mode = None
                continue  # reprocess this line

        if mode == "relocs":
            if not stripped:
                mode = None
                i += 1
                continue
            rm = RELOC_ROW_RE.match(stripped)
            if rm:
                offset_hex, rtype, value = rm.group(1), rm.group(2), rm.group(3).strip()
                # value may be "<symbol>" or "<symbol>+0xN" or "<symbol>-0xN"
                addend = 0
                target = value
                # Look for trailing +0xNN / -0xNN
                am = re.search(r"^(.*?)([+-])0x([0-9a-fA-F]+)$", value)
                if am:
                    target = am.group(1)
                    sign = -1 if am.group(2) == "-" else 1
                    addend = sign * int(am.group(3), 16)
                relocs[cur_section].append({
                    "offset": int(offset_hex, 16),
                    "type": rtype,
                    "target": target,
                    "addend": addend,
                })
            i += 1
            continue

        i += 1

    return {
        "symbols": symbols,
        "section_bytes": section_bytes,
        "relocs": relocs,
    }


def assemble_unit(parsed: dict) -> dict:
    """Combine parsed objdump output into per-section, per-symbol entries."""
    out: dict[str, dict] = {}
    sec_bytes = parsed["section_bytes"]   # section -> long hex string (no spaces)
    sec_relocs = parsed["relocs"]         # section -> list[{offset,type,target,addend}]
    sec_syms = parsed["symbols"]          # section -> list[{name,offset,size}]

    for section in DATA_SECTIONS:
        syms = sec_syms.get(section, [])
        if not syms:
            continue
        # Sort by offset for deterministic ordering.
        syms.sort(key=lambda s: s["offset"])
        section_hex = sec_bytes.get(section, "")
        relocs_in_sec = sec_relocs.get(section, [])

        section_entry: dict[str, dict] = {}
        for s in syms:
            off = s["offset"]
            sz = s["size"]
            name = s["name"]

            if section == ".bss":
                # BSS has no bytes.
                section_entry[name] = {
                    "offset": off,
                    "size": sz,
                }
                continue

            byte_start = off * 2
            byte_end = (off + sz) * 2
            bytes_hex = section_hex[byte_start:byte_end]

            sym_relocs = []
            sym_end = off + sz
            for r in relocs_in_sec:
                if off <= r["offset"] < sym_end:
                    sym_relocs.append({
                        "offset": r["offset"] - off,
                        "type": r["type"],
                        "target": r["target"],
                        "addend": r["addend"],
                    })

            section_entry[name] = {
                "offset": off,
                "size": sz,
                "bytes_hex": bytes_hex,
                "relocs": sym_relocs,
            }

        if section_entry:
            out[section] = section_entry

    return out


# ---------------------------------------------------------------------------
# build / query
# ---------------------------------------------------------------------------


def build() -> None:
    print("[data_manifest] loading report.json...", file=sys.stderr)
    report = load_report()
    check_report_fresh()
    units = matched_units(report)
    print(f"[data_manifest] {len(units)} matched units (out of {len(report['units'])})",
          file=sys.stderr)

    # Filter to units whose .o exists.
    todo: list[tuple[dict, Path]] = []
    for u in units:
        op = unit_obj_path(u)
        if op.exists():
            todo.append((u, op))
        else:
            print(f"[data_manifest] WARN: missing .o for {u['name']} ({op})",
                  file=sys.stderr)
    print(f"[data_manifest] dumping {len(todo)} object files via WSL...",
          file=sys.stderr)

    # Build a single bash command that dumps all .o with delimiter prefix lines.
    obj_rels = []
    for _, op in todo:
        rel = op.relative_to(ROOT).as_posix()
        obj_rels.append(rel)

    # Build a script that embeds the file list inline (here-doc), iterates,
    # and prints delimiter-prefixed objdump output. Piped via stdin because
    # wsl.exe mangles $VAR in -c arguments.
    OBJDUMP = "build-linux/binutils/powerpc-eabi-objdump"
    file_list = "\n".join(obj_rels)
    script = (
        f"OBJDUMP={OBJDUMP}\n"
        f"DELIM='{DELIM}'\n"
        f"while IFS= read -r f; do\n"
        f"  echo \"${{DELIM}}${{f}}\"\n"
        f"  \"$OBJDUMP\" -t -s -r \"$f\"\n"
        f"done <<'__DM_EOF__'\n"
        f"{file_list}\n"
        f"__DM_EOF__\n"
    )
    proc = wsl_run_script(script)
    if proc.returncode != 0:
        print(f"[data_manifest] WARN: WSL objdump exited rc={proc.returncode}",
              file=sys.stderr)
        print(proc.stderr[:2000], file=sys.stderr)

    # Split stream by delimiter.
    chunks: dict[str, str] = {}
    cur_path = None
    cur_buf: list[str] = []
    for line in proc.stdout.splitlines():
        if line.startswith(DELIM):
            if cur_path is not None:
                chunks[cur_path] = "\n".join(cur_buf)
            cur_path = line[len(DELIM):].strip()
            cur_buf = []
        else:
            cur_buf.append(line)
    if cur_path is not None:
        chunks[cur_path] = "\n".join(cur_buf)

    print(f"[data_manifest] received {len(chunks)} dumps; parsing...",
          file=sys.stderr)

    manifest: dict = {
        "_metadata": {
            "schema_version": 1,
            "policy": "complete-only",
            "policy_note": (
                "Only units with metadata.complete == True (both code and "
                "data 100%-matched) are included. Unmatched .o bytes "
                "reflect current source output, not the DOL, and would "
                "mislead subagents."
            ),
            "obj_root": str(OBJ_ROOT.relative_to(ROOT).as_posix()),
            "units_total": len(report["units"]),
            "units_matched": len(units),
            "units_emitted": 0,
        },
        "units": {},
    }

    emitted = 0
    for unit, op in todo:
        rel = op.relative_to(ROOT).as_posix()
        text = chunks.get(rel)
        if not text:
            print(f"[data_manifest] WARN: no objdump output for {rel}",
                  file=sys.stderr)
            continue
        parsed = parse_objdump(text)
        sections = assemble_unit(parsed)
        if not sections:
            continue
        src_key = unit_source_path(unit)
        # If two units map to same source path (shouldn't, but be safe), keep first.
        if src_key in manifest["units"]:
            # Prefer to merge (rare); just key by unit name to disambiguate.
            src_key = f"{src_key}#{unit['name']}"
        manifest["units"][src_key] = {
            "unit_name": unit["name"],
            "obj_path": rel,
            "sections": sections,
        }
        emitted += 1

    manifest["_metadata"]["units_emitted"] = emitted
    print(f"[data_manifest] writing {MANIFEST} ({emitted} units)...",
          file=sys.stderr)
    MANIFEST.parent.mkdir(parents=True, exist_ok=True)
    with MANIFEST.open("w", encoding="utf-8") as f:
        json.dump(manifest, f, separators=(",", ":"))
    size_mb = MANIFEST.stat().st_size / (1024 * 1024)
    print(f"[data_manifest] done. {size_mb:.1f} MB", file=sys.stderr)


def query(symbol: str) -> int:
    if not MANIFEST.exists():
        sys.stderr.write(
            f"manifest not found: {MANIFEST}\nRun: python tools/data_manifest.py build\n"
        )
        return 1
    data = json.loads(MANIFEST.read_text(encoding="utf-8"))
    hits = []
    for src, unit in data["units"].items():
        for section, syms in unit["sections"].items():
            if symbol in syms:
                entry = syms[symbol]
                hits.append({
                    "tu": src,
                    "unit_name": unit["unit_name"],
                    "obj_path": unit["obj_path"],
                    "section": section,
                    "symbol": symbol,
                    **entry,
                })
    if not hits:
        print(json.dumps({"matches": [], "symbol": symbol}, indent=2))
        return 1
    print(json.dumps({"matches": hits, "symbol": symbol}, indent=2))
    return 0


# ---------------------------------------------------------------------------
# entry point
# ---------------------------------------------------------------------------


def main(argv: list[str]) -> int:
    if len(argv) < 2:
        print(__doc__)
        return 2
    cmd = argv[1]
    if cmd == "build":
        build()
        return 0
    if cmd == "query":
        if len(argv) < 3:
            sys.stderr.write("usage: data_manifest.py query <symbol>\n")
            return 2
        return query(argv[2])
    sys.stderr.write(f"unknown command: {cmd}\n")
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
