#!/usr/bin/env bash
set -euo pipefail

kit_url=""
upload_url=""
repo_url="https://github.com/davidfeira/meleeDecomp.git"
checkout_dir="$HOME/projects/melee"
branch=""
cores="0"
memory="0"
install_packages="0"
skip_toolchain="0"
skip_image_build="0"
no_start="0"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --kit-url) kit_url="$2"; shift 2 ;;
    --upload-url) upload_url="$2"; shift 2 ;;
    --repo-url) repo_url="$2"; shift 2 ;;
    --checkout-dir) checkout_dir="$2"; shift 2 ;;
    --branch) branch="$2"; shift 2 ;;
    --cores) cores="$2"; shift 2 ;;
    --memory) memory="$2"; shift 2 ;;
    --install-packages) install_packages="1"; shift ;;
    --skip-toolchain) skip_toolchain="1"; shift ;;
    --skip-image-build) skip_image_build="1"; shift ;;
    --no-start) no_start="1"; shift ;;
    *) echo "Unknown argument: $1" >&2; exit 2 ;;
  esac
done

[[ -n "$kit_url" ]] || {
  echo "Usage: $0 --kit-url http://controller:8123/pah-worker-kit.zip [--install-packages]" >&2
  exit 2
}

tmp_dir="$(mktemp -d)"
log_file="$tmp_dir/pah-bootstrap-linux.log"

finish() {
  status=$?
  if [[ "$status" != "0" && -n "$upload_url" && -f "$log_file" ]]; then
    name="bootstrap-linux-$(hostname).log"
    curl -fsS -X POST --data-binary @"$log_file" "$upload_url?name=$name" || true
  fi
  rm -rf "$tmp_dir"
  exit "$status"
}

trap finish EXIT
exec > >(tee "$log_file") 2>&1

if [[ "$install_packages" == "1" ]]; then
  if command -v apt-get >/dev/null 2>&1; then
    sudo apt-get update
    sudo apt-get install -y git python3 python3-venv python3-pip ninja-build gcc curl unzip docker.io
  elif command -v dnf >/dev/null 2>&1; then
    sudo dnf install -y git python3 python3-pip ninja-build gcc curl unzip docker
    sudo systemctl enable --now docker || true
  elif command -v pacman >/dev/null 2>&1; then
    sudo pacman -Sy --needed git python python-pip ninja gcc curl unzip docker
    sudo systemctl enable --now docker || true
  else
    echo "Unknown package manager. Install git, python3-venv, ninja, gcc, curl, unzip, and Docker manually." >&2
  fi
fi

command -v git >/dev/null || { echo "Missing git." >&2; exit 1; }
command -v docker >/dev/null || { echo "Missing docker." >&2; exit 1; }
docker info >/dev/null

mkdir -p "$(dirname "$checkout_dir")"
if [[ -d "$checkout_dir/.git" ]]; then
  git -C "$checkout_dir" pull --ff-only
else
  git clone "$repo_url" "$checkout_dir"
fi

if [[ -n "$branch" ]]; then
  git -C "$checkout_dir" checkout "$branch"
  git -C "$checkout_dir" pull --ff-only
fi

zip_path="$tmp_dir/pah-worker-kit.zip"
if command -v curl >/dev/null 2>&1; then
  curl -fsSL "$kit_url" -o "$zip_path"
else
  wget -O "$zip_path" "$kit_url"
fi
unzip -o "$zip_path" -d "$tmp_dir/extract" >/dev/null
cp -R "$tmp_dir/extract/tools/pah" "$checkout_dir/tools/"
cp "$tmp_dir/extract/pah.conf" "$checkout_dir/pah.conf"

cd "$checkout_dir"

if [[ ! -f build-linux/wibo || ! -d build-linux/binutils || ! -d build-linux/compilers/GC || ! -f build-linux/tools/sjiswrap.exe ]]; then
  if [[ "$skip_toolchain" == "1" ]]; then
    echo "Missing build-linux toolchain and --skip-toolchain was set." >&2
    exit 1
  fi
  mkdir -p build-linux/tools
  echo "Downloading worker toolchain without requiring game files..."
  rm -rf build-linux/wibo build-linux/tools/sjiswrap.exe build-linux/compilers build-linux/binutils
  python3 tools/download_tool.py wibo build-linux/wibo --tag 0.7.0
  python3 tools/download_tool.py sjiswrap build-linux/tools/sjiswrap.exe --tag v1.2.2
  python3 tools/download_tool.py compilers build-linux/compilers --tag 20251118
  python3 tools/download_tool.py binutils build-linux/binutils --tag 2.42-2
fi

chmod +x tools/pah/*.sh

if [[ "$skip_image_build" != "1" ]]; then
  tools/pah/build-worker-image.sh
fi

tools/pah/prepare-linux-client.sh

if [[ "$no_start" != "1" ]]; then
  CORES="$cores" MEMORY="$memory" tools/pah/start-linux-worker.sh
fi

vendor/decomp-permuter/.venv-linux/bin/python vendor/decomp-permuter/pah.py ping
echo "p@h Linux worker bootstrap complete."
