#!/usr/bin/env bash
# Three-finger tap spike (test only, not part of the app). Compiles main.swift and runs it.
# Effects: listen-only; never consumes or posts events; writes only under this folder's
# .build/ (binary, ignored by git) and runs/ (one small JSONL log per run).
# Usage: run.sh [--guided | --seconds N] [--route a|b|both] [--speak] [--verbose] [--self-test]
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN="$HERE/.build/tapspike"

if [[ ! -x "$BIN" || "$HERE/main.swift" -nt "$BIN" ]]; then
  mkdir -p "$HERE/.build"
  xcrun swiftc -O -swift-version 5 -framework AppKit "$HERE/main.swift" -o "$BIN"
fi

for arg in "$@"; do
  if [[ "$arg" == "--self-test" || "$arg" == "--help" || "$arg" == "-h" || "$arg" == "--out" ]]; then
    exec "$BIN" "$@"
  fi
done

mkdir -p "$HERE/runs"
exec "$BIN" --out "$HERE/runs/run-$(date +%Y%m%d-%H%M%S).jsonl" "$@"
