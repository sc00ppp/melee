#!/usr/bin/env python3
"""Embedding-based similarity search for already-matched functions.

Two subcommands:

  build   Index every matched function in build-linux/GALE01/asm/*.s into
          a single embeddings file (.npz). One-time, ~30 min for ~18k fns.

  query   Given a function name, embed its asm and return the top-N most
          similar matched functions by cosine similarity.

Run inside the .venv-embeddings venv (torch + transformers + numpy + einops).
The model is jina-embeddings-v2-base-code, downloaded on first use to
~/.cache/huggingface/.
"""
from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parent.parent
ASM_ROOTS = [ROOT / "build-linux" / "GALE01" / "asm", ROOT / "build" / "GALE01" / "asm"]
INDEX_PATH = ROOT / "build-linux" / "embeddings.npz"
MODEL_NAME = "jinaai/jina-embeddings-v2-base-code"
# jina-v2 supports up to 8192, but BERT is quadratic in seq length. 512 is
# enough to capture the gist of most decomp asm functions (a few hundred
# instructions). The longest functions get truncated; the embedding still
# captures the prologue + early body, which is usually enough for similarity.
MAX_LEN = 512


def normalize_asm(body: str, char_cap: int = 3000) -> str:
    """Strip address/byte prefix comments so two functions at different
    addresses still embed similarly. Drops empty lines. Hard cap at
    `char_cap` chars to keep tokenization fast — beyond a few hundred
    instructions, the embedding signal is dominated by the prologue and
    early body anyway, and very long inputs make batched encoding crawl.
    """
    out: list[str] = []
    total = 0
    for line in body.splitlines():
        line = re.sub(r"/\*[^*]*\*/", "", line).strip()
        if not line:
            continue
        if line.startswith(".") and line.split()[0] in {".fn", ".endfn", ".file", ".include", ".text", ".balign"}:
            continue
        out.append(line)
        total += len(line) + 1
        if total >= char_cap:
            break
    return "\n".join(out)


def collect_matched_functions() -> list[tuple[str, str]]:
    """Return [(name, normalized_asm)] for every fully-matched function."""
    report_paths = [ROOT / "build-linux" / "GALE01" / "report.json", ROOT / "build" / "GALE01" / "report.json"]
    report_path = next((p for p in report_paths if p.exists()), None)
    if report_path is None:
        sys.exit("no report.json — run ninja first")
    data = json.loads(report_path.read_text())

    asm_root = next((r for r in ASM_ROOTS if r.is_dir()), None)
    if asm_root is None:
        sys.exit("no asm/ directory found — needs build-linux/GALE01/asm/ or build/GALE01/asm/")

    # Cache the parsed .s files so we don't re-read each per function
    asm_cache: dict[str, str] = {}

    fn_block_rx_template = r"^\.fn\s+{name},\s*\w+\s*\n(.*?)^\.endfn\s+{name}"
    out: list[tuple[str, str]] = []
    skipped = 0
    for unit in data.get("units", []):
        unit_name = unit.get("name", "")
        if unit_name.startswith("main/"):
            unit_name = unit_name[len("main/"):]
        s_path = asm_root / (unit_name + ".s")
        if not s_path.exists():
            skipped += sum(1 for fn in (unit.get("functions") or []) if fn.get("fuzzy_match_percent") == 100.0)
            continue
        try:
            text = asm_cache.setdefault(str(s_path), s_path.read_text(encoding="utf-8", errors="replace"))
        except OSError:
            skipped += sum(1 for fn in (unit.get("functions") or []) if fn.get("fuzzy_match_percent") == 100.0)
            continue
        for fn in unit.get("functions", []) or []:
            if fn.get("fuzzy_match_percent") != 100.0:
                continue
            name = fn.get("name")
            if not name:
                continue
            m = re.search(
                fn_block_rx_template.format(name=re.escape(name)),
                text,
                re.DOTALL | re.MULTILINE,
            )
            if not m:
                skipped += 1
                continue
            asm = normalize_asm(m.group(1))
            if asm:
                out.append((name, asm))
    if skipped:
        print(f"[index] skipped {skipped} functions (no asm in pre-split files)", file=sys.stderr, flush=True)
    return out


def load_model():
    from transformers import AutoModel
    import torch
    print(f"[index] loading {MODEL_NAME} (downloads on first run)…", file=sys.stderr, flush=True)
    model = AutoModel.from_pretrained(MODEL_NAME, trust_remote_code=True)
    if torch.cuda.is_available():
        model = model.cuda()
        print("[index] using CUDA", file=sys.stderr, flush=True)
    return model


def embed_batch(model, texts: list[str]) -> np.ndarray:
    # Pass batch_size to jina's encode — its internal default is 32 and it
    # also re-sorts sentences DESC by length, putting the longest in the
    # first internal batch. Setting batch_size=len(texts) keeps our outer
    # length-sorted chunking intact.
    return model.encode(
        texts,
        batch_size=len(texts),
        max_length=MAX_LEN,
        show_progress_bar=False,
    )


def cmd_build(args: argparse.Namespace) -> None:
    pairs = collect_matched_functions()
    print(f"[index] {len(pairs)} matched functions to embed", file=sys.stderr, flush=True)

    # Sort by asm length so each batch pads to a similar (small) max — huge
    # speedup vs random order where one long function pads the whole batch.
    # We re-stitch the original order at the end so we don't have to track
    # indices through the loop.
    indexed_pairs = sorted(enumerate(pairs), key=lambda kv: len(kv[1][1]))

    model = load_model()

    # Pre-allocate by index so we can write back into original order
    matrix: np.ndarray | None = None
    names: list[str] = [p[0] for p in pairs]
    batch_size = 128  # bigger now that sequences are bucketed + max_len lower
    import time
    t0 = time.time()
    last_progress = t0
    done = 0
    for i in range(0, len(indexed_pairs), batch_size):
        chunk = indexed_pairs[i : i + batch_size]
        chunk_idx = [c[0] for c in chunk]
        chunk_asms = [c[1][1] for c in chunk]
        try:
            chunk_embs = embed_batch(model, chunk_asms)
        except Exception as e:
            print(f"[index] batch {i} failed: {e!r}; skipping", file=sys.stderr, flush=True)
            continue
        emb_arr = np.asarray(chunk_embs, dtype=np.float32)
        if matrix is None:
            matrix = np.zeros((len(pairs), emb_arr.shape[1]), dtype=np.float32)
        for k, orig_idx in enumerate(chunk_idx):
            matrix[orig_idx] = emb_arr[k]
        done += len(chunk)

        now = time.time()
        if now - last_progress >= 5.0 or done == len(pairs):
            last_progress = now
            elapsed = now - t0
            rate = done / max(elapsed, 1e-6)
            eta = (len(pairs) - done) / max(rate, 1e-6)
            print(
                f"[index] {done}/{len(pairs)} ({rate:.1f}/s, eta {eta/60:.1f}m)",
                file=sys.stderr,
                flush=True,
            )

    INDEX_PATH.parent.mkdir(parents=True, exist_ok=True)
    np.savez(INDEX_PATH, names=np.array(names), embeddings=matrix)
    print(
        f"[index] wrote {INDEX_PATH} ({matrix.shape[0]} vectors of dim {matrix.shape[1]})",
        file=sys.stderr,
        flush=True,
    )


def cmd_query(args: argparse.Namespace) -> None:
    if not INDEX_PATH.exists():
        sys.exit(f"no index at {INDEX_PATH} — run `embed_index.py build` first")

    data = np.load(INDEX_PATH, allow_pickle=False)
    names = data["names"]
    matrix = data["embeddings"].astype(np.float32)

    # Embed the query asm
    asm_text = sys.stdin.read() if args.asm == "-" else Path(args.asm).read_text(encoding="utf-8", errors="replace")
    asm_norm = normalize_asm(asm_text)
    if not asm_norm:
        sys.exit("empty asm after normalization")

    model = load_model()
    q = np.asarray(model.encode([asm_norm], max_length=MAX_LEN), dtype=np.float32)[0]

    # Cosine similarity (matrix is already L2-normalized by jina; query may not be)
    matrix_norm = matrix / (np.linalg.norm(matrix, axis=1, keepdims=True) + 1e-9)
    q_norm = q / (np.linalg.norm(q) + 1e-9)
    scores = matrix_norm @ q_norm

    top_k = np.argsort(-scores)[: args.top]
    for idx in top_k:
        print(f"{scores[idx]:.4f}\t{names[idx]}")


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)

    pb = sub.add_parser("build", help="index every matched function")
    pb.set_defaults(handler=cmd_build)

    pq = sub.add_parser("query", help="find top-N most similar matched functions")
    pq.add_argument("asm", help="path to .s file with the query asm (or - for stdin)")
    pq.add_argument("--top", type=int, default=5)
    pq.set_defaults(handler=cmd_query)

    args = p.parse_args()
    args.handler(args)


if __name__ == "__main__":
    main()
