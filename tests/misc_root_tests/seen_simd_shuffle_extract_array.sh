#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
COMPILER="${COMPILER:-${SEEN_BIN:-$ROOT_DIR/compiler_seen/target/seen}}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/seen-simd-regression.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/simd_regression.seen" <<'EOF'
fun main() -> Int {
    // f32x4 shuffle and extract
    let v4 = f32x4(1.0, 2.0, 3.0, 4.0)
    let s4: f32x4 = simd_shuffle_f32x4(v4, v4, 1, 1, 1, 1)
    let e4: Float32 = simd_extract_f32x4(v4, 1)

    // f32x8 shuffle and extract
    let v8 = f32x8(1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0)
    let s8: f32x8 = simd_shuffle_f32x8(v8, v8, 1, 1, 1, 1, 1, 1, 1, 1)
    let e8: Float32 = simd_extract_f32x8(v8, 5)

    // f64x2 shuffle and extract
    let d2 = f64x2(1.0, 3.0)
    let sd2: f64x2 = simd_shuffle_f64x2(d2, d2, 1, 1)
    let ed2: Float = simd_extract_f64x2(d2, 1)

    // Array<f32x8> bulk init, index store, index load
    var wv8 = Array<f32x8>(16, f32x8(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0))
    wv8[0] = f32x8(1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0)
    let sum8 = wv8[0].reduce_add()

    // Array<f32x4> bulk init, index store, index load, push, for-in
    var wv4 = Array<f32x4>(8, f32x4(0.0, 0.0, 0.0, 0.0))
    wv4[3] = f32x4(1.0, 1.0, 1.0, 1.0)
    let sum4 = wv4[3].reduce_add()

    var pushed = Array<f32x4>()
    pushed.push(f32x4(0.5, 1.0, 1.5, 1.0))
    var pushedSum: Float32 = 0.0
    for item in pushed {
        pushedSum = pushedSum + item.reduce_add()
    }

    println("s4=" + (s4.reduce_add() as Int).toString())
    println("e4=" + (e4 as Int).toString())
    println("s8=" + (s8.reduce_add() as Int).toString())
    println("e8=" + (e8 as Int).toString())
    println("sd2=" + (sd2.reduce_add() as Int).toString())
    println("ed2=" + (ed2 as Int).toString())
    println("sum8=" + (sum8 as Int).toString())
    println("sum4=" + (sum4 as Int).toString())
    println("pushed=" + (pushedSum as Int).toString())
    return 0
}
EOF

SEEN_COMPILER_SOURCE_ROOT="$ROOT_DIR" SEEN_DATA_PATH="$ROOT_DIR/languages" \
    "$COMPILER" compile "$WORK/simd_regression.seen" "$WORK/simd_regression" --release --bounds-check

OUT="$("$WORK/simd_regression")"
EXPECTED=$'s4=8\ne4=2\ns8=16\ne8=6\nsd2=6\ned2=3\nsum8=8\nsum4=4\npushed=4'
if [ "$OUT" != "$EXPECTED" ]; then
    echo "FAIL: unexpected SIMD regression output:" >&2
    echo "$OUT" >&2
    exit 1
fi
echo "PASS: SIMD shuffle/extract (f32x4/f32x8/f64x2) and Array<f32x4/f32x8> under --release --bounds-check"
