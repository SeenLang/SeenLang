#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
COMPILER="${COMPILER:-${SEEN_COMPILER:-$ROOT/compiler_seen/target/seen}}"
TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/seen_tile_bounds.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT

cat > "$TMP_DIR/tile.seen" <<'EOF'
// Compile-time trip counts over fixed-size tiles: scalar and f32x8 matvec.
fun matvec_while(out: Array<Float32>, w: Array<Float32>, x: Array<Float32>) {
    var r = 0
    while r < 64 {
        var acc: Float32 = 0.0 as Float32
        var c = 0
        while c < 64 {
            acc = acc + w[r * 64 + c] * x[c]
            c = c + 1
        }
        out[r] = acc
        r = r + 1
    }
}

fun tile_v8_while(out: Array<f32x8>, w: Array<f32x8>, x: Array<f32x8>) {
    var r = 0
    while r < 64 {
        var acc = f32x8(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0)
        var c = 0
        while c < 8 {
            acc = acc + w[r * 8 + c] * x[c]
            c = c + 1
        }
        out[r] = acc
        r = r + 1
    }
}

fun main() {
    var o = Array<Float32>(64, 0.0 as Float32)
    var w = Array<Float32>(4096, 0.25 as Float32)
    var x = Array<Float32>(64, 2.0 as Float32)
    matvec_while(o, w, x)
    let o8 = Array<f32x8>(64, f32x8(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0))
    let w8 = Array<f32x8>(512, f32x8(0.25, 0.25, 0.25, 0.25, 0.25, 0.25, 0.25, 0.25))
    let x8 = Array<f32x8>(8, f32x8(2.0, 2.0, 2.0, 2.0, 2.0, 2.0, 2.0, 2.0))
    tile_v8_while(o8, w8, x8)
    println("TILE_OK {o[0]} {o8[0].reduce_add()}")
}
EOF

SEEN_COMPILER_SOURCE_ROOT="$ROOT" "$COMPILER" compile \
    "$TMP_DIR/tile.seen" "$TMP_DIR/tile" \
    --release --bounds-check --no-cache --emit-llvm >/dev/null
OUT="$("$TMP_DIR/tile")"
[ "$OUT" = "TILE_OK 32 32" ] || { echo "FAIL: tile loop result: $OUT" >&2; exit 1; }

RAW_IR="$TMP_DIR/tile.module0.ll"
OPT_IR="$TMP_DIR/tile.module0.opt.ll"
[ -f "$RAW_IR" ] && [ -f "$OPT_IR" ] || { echo "FAIL: missing emitted LLVM IR" >&2; ls -la "$TMP_DIR" >&2; exit 1; }

python3 - "$RAW_IR" "$OPT_IR" <<'PY'
import re, sys
from pathlib import Path

raw = Path(sys.argv[1]).read_text()
opt = Path(sys.argv[2]).read_text()

def function(text, name):
    m = re.search(r'^define [^\n]+@' + re.escape(name) + r'\([^\n]*\n.*?^}', text, re.M | re.S)
    if not m:
        raise SystemExit(f'FAIL: missing function {name}')
    return m.group(0)

for name in ('matvec_while', 'tile_v8_while'):
    fn = function(raw, name)
    if '; loop-nest-version: r' not in fn:
        raise SystemExit(f'FAIL: {name} has no loop-nest fast/plain versioning')
    if 'nest_fast_' not in fn or 'nest_plain_' not in fn:
        raise SystemExit(f'FAIL: {name} missing nest fast/plain labels')
    fast = fn.split('nest_fast_', 1)[1].split('nest_plain_', 1)[0]
    plain = fn.split('nest_plain_', 1)[1]
    if 'seen_bounds_fail' in fast:
        raise SystemExit(f'FAIL: {name} proved fast tile loop still emits a bounds failure branch')
    if 'icmp uge' in fast:
        raise SystemExit(f'FAIL: {name} proved fast tile loop still emits a bounds comparison')
    if 'seen_bounds_fail' not in plain:
        raise SystemExit(f'FAIL: {name} fallback tile loop lost its runtime bounds check')
    if '; bounds-range: c' not in plain:
        raise SystemExit(f'FAIL: {name} fallback tile loop has no range predicate')

# After optimization the hot tile loops still contain vector FMA math and
# the only remaining bounds-failure calls belong to the cold fallback copy.
main = function(opt, 'main')
if 'llvm.fmuladd.v8f32' not in main:
    raise SystemExit('FAIL: optimized decoder lost vector FMA in tile loop')
if 'seen_bounds_fail' not in main:
    raise SystemExit('FAIL: optimized decoder lost the cold fallback bounds check')
print('PASS: proved tile loops emit no bounds branch; cold fallback keeps checks')
PY

# Safety bar unchanged: a real out-of-range access still traps with exit 134.
cat > "$TMP_DIR/oob_probe.seen" <<'EOF'
fun main() {
    var a = Array<Float32>(8, 1.0 as Float32)
    var i = 0
    var sum: Float32 = 0.0 as Float32
    while i < 9 {
        sum = sum + a[i]
        i = i + 1
    }
    println("{sum}")
}
EOF
SEEN_COMPILER_SOURCE_ROOT="$ROOT" "$COMPILER" compile \
    "$TMP_DIR/oob_probe.seen" "$TMP_DIR/oob_probe" \
    --release --bounds-check --no-cache >/dev/null
set +e
"$TMP_DIR/oob_probe" >/dev/null 2>&1
RC=$?
set -e
if [ "$RC" -ne 134 ]; then
    echo "FAIL: expected OOB trap exit 134, got $RC" >&2
    exit 1
fi
echo "PASS: SIMD/scalar tile bounds hoisting contract (no fast-loop checks, fallback checks, OOB trap 134)"
