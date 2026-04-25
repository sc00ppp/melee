#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
pid_file="$repo_root/build-linux/pah-worker-linux.pid"

if [[ -f "$pid_file" ]] && kill -0 "$(cat "$pid_file")" 2>/dev/null; then
  pid="$(cat "$pid_file")"
  kill "$pid"
  rm -f "$pid_file"
  echo "Stopped worker: $pid"
else
  rm -f "$pid_file"
  echo "No running worker found."
fi
