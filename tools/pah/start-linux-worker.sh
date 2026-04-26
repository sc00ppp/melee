#!/usr/bin/env bash
set -euo pipefail

cores="${CORES:-${1:-0}}"
memory="${MEMORY:-${2:-0}}"
docker_host="${DOCKER_HOST:-unix:///var/run/docker.sock}"
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
pid_file="$repo_root/build-linux/pah-worker-linux.pid"
out_log="$repo_root/build-linux/pah-worker-linux.out.log"
err_log="$repo_root/build-linux/pah-worker-linux.err.log"

if [[ "$cores" == "0" ]]; then
  cores="$(nproc)"
fi

if [[ "$memory" == "0" ]]; then
  memory="$(awk '/MemTotal/ { gb=int(($2 / 1024 / 1024) * 0.75); if (gb < 1) gb=1; print gb }' /proc/meminfo)"
fi

mkdir -p "$repo_root/build-linux"
if [[ -f "$pid_file" ]] && kill -0 "$(cat "$pid_file")" 2>/dev/null; then
  echo "Worker already running: $(cat "$pid_file")"
  exit 0
fi

rm -f "$pid_file" "$out_log" "$err_log"
cd "$repo_root"
echo "Starting worker with $cores cores and ${memory}GB memory"
DOCKER_HOST="$docker_host" nohup \
  "$repo_root/vendor/decomp-permuter/.venv-linux/bin/python" \
  "$repo_root/vendor/decomp-permuter/pah.py" \
  run-server --cores "$cores" --memory "$memory" >"$out_log" 2>"$err_log" &
echo $! >"$pid_file"
sleep 3
cat "$out_log" 2>/dev/null || true
cat "$err_log" 2>/dev/null || true
echo "Worker pid: $(cat "$pid_file")"
