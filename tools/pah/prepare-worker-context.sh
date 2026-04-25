#!/usr/bin/env bash
set -euo pipefail

context_dir="${1:-build-linux/pah-worker-context}"
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
build_linux="$repo_root/build-linux"
context="$repo_root/$context_dir"

[[ -f "$build_linux/wibo" ]] || {
  echo "Missing build-linux/wibo. Run the normal Linux/WSL configure/build first." >&2
  exit 1
}
[[ -d "$build_linux/compilers/GC" ]] || {
  echo "Missing build-linux/compilers/GC. Run the normal Linux/WSL configure/build first." >&2
  exit 1
}
[[ -d "$build_linux/binutils" ]] || {
  echo "Missing build-linux/binutils. Run the normal Linux/WSL configure/build first." >&2
  exit 1
}

case "$(realpath -m "$context")" in
  "$(realpath "$build_linux")"/*) rm -rf "$context" ;;
  *) echo "Refusing to remove context outside build-linux: $context" >&2; exit 1 ;;
esac

mkdir -p "$context/build-linux/tools" "$context/build-linux/compilers"
cp "$repo_root/tools/pah/Dockerfile.worker" "$context/Dockerfile"
cp -R "$repo_root/vendor/decomp-permuter/perm_pycparser" "$context/perm_pycparser"
cp "$repo_root/vendor/decomp-permuter/default_weights.toml" "$context/default_weights.toml"
cp "$build_linux/wibo" "$context/build-linux/wibo"
cp "$build_linux/tools/sjiswrap.exe" "$context/build-linux/tools/sjiswrap.exe"
cp -R "$build_linux/binutils" "$context/build-linux/binutils"
cp -R "$build_linux/compilers/GC" "$context/build-linux/compilers/GC"

echo "Prepared Docker context: $context"
