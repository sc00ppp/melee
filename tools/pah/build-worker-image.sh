#!/usr/bin/env bash
set -euo pipefail

image_name="${1:-melee-pah-worker:local}"
context_dir="${2:-build-linux/pah-worker-context}"
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

"$repo_root/tools/pah/prepare-worker-context.sh" "$context_dir"
docker build -t "$image_name" "$repo_root/$context_dir"
