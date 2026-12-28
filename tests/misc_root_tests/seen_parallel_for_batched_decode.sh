#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
COMPILER="${COMPILER:-${SEEN_COMPILER:-$ROOT/compiler_seen/target/seen}}"
TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/seen_batch_decode.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT

SEEN_COMPILER_SOURCE_ROOT="$ROOT" "$COMPILER" compile \
    "$ROOT/examples/batched_decode_parallel_for.seen" "$TMP_DIR/batched_decode" \
    --release --bounds-check --no-cache >/dev/null
OUT="$("$TMP_DIR/batched_decode")"
echo "$OUT"
case "$OUT" in
    *"single_total=160000"*) ;;
    *) echo "FAIL: serial batched-decode-shaped total mismatch" >&2; exit 1 ;;
esac
case "$OUT" in
    *"total=160000"*) ;;
    *) echo "FAIL: parallel batched-decode-shaped total mismatch" >&2; exit 1 ;;
esac
case "$OUT" in
    *"single_tok_per_sec="*"tok_per_sec="*"speedup="*) ;;
    *) echo "FAIL: missing throughput report" >&2; exit 1 ;;
esac
echo "PASS: batched decode-shaped parallel_for example runs with per-index local state and AtomicInt aggregation"
