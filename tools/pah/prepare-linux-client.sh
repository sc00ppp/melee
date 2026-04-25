#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
venv="$repo_root/vendor/decomp-permuter/.venv-linux"
shim_dir="$repo_root/build-linux/pah-shims"

mkdir -p "$shim_dir"
cat >"$shim_dir/cpp" <<'EOF'
#!/usr/bin/env bash
exec gcc -E "$@"
EOF
chmod +x "$shim_dir/cpp"

if [[ ! -x "$venv/bin/python" ]]; then
  python3 -m venv "$venv"
fi

"$venv/bin/python" -m pip install pynacl docker toml Levenshtein
"$venv/bin/python" -c 'import nacl, docker, toml, Levenshtein; print(1)'
echo "Prepared Linux p@h client helpers."
