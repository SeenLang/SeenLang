#!/usr/bin/env bash
set -euo pipefail
ROOT_DIR="$(cd -P -- "${BASH_SOURCE[0]%/*}/../.." && pwd -P)"
CAPPED_ENTRY="$ROOT_DIR/scripts/run_capped_regression.sh"
SCOPE=seen-microgpt-0262-contracts
COMPILER="${COMPILER:-$ROOT_DIR/compiler_seen/target/seen}"
if [ "${SEEN_CAPPED_REGRESSION_ACTIVE:-0}" != 1 ]; then
    exec bash "$CAPPED_ENTRY" "$SCOPE" --compiler "$COMPILER" -- bash "$0" "$@"
fi
bash "$CAPPED_ENTRY" --verify-active "$SCOPE" --compiler "$COMPILER"
COMPILER="${SEEN_CAPPED_REGRESSION_COMPILER:-$COMPILER}"

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/seen_0262_contracts.XXXXXX")"
trap 'rm -rf "$WORK_DIR"' EXIT

# 1. Vector shifts (i32x8/i32x16 vector + scalar shift counts) + microGPT pow2 repro
#    + simd_shuffle_f32x16 + unannotated simd_extract_f32x8
cat > "$WORK_DIR/simd_0262.seen" <<'EOF'
fun main() {
    let k = i32x8(0, 1, -1, 2, -2, 3, -3, 10)
    let shifted = (k + i32x8(127, 127, 127, 127, 127, 127, 127, 127))
        << i32x8(23, 23, 23, 23, 23, 23, 23, 23)
    var p = f32x8(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0)
    unsafe { p = transmute<f32x8>(shifted) }
    println("pow2_sum={p.reduce_add()}")

    let shiftedScalar = (k + i32x8(127, 127, 127, 127, 127, 127, 127, 127)) << 23
    var p2 = f32x8(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0)
    unsafe { p2 = transmute<f32x8>(shiftedScalar) }
    println("pow2_scalar={p2.reduce_add()}")

    let r1 = i32x8(64, -64, 32, -32, 16, -16, 8, -8) >> i32x8(2, 2, 2, 2, 2, 2, 2, 2)
    let r2 = i32x8(64, -64, 32, -32, 16, -16, 8, -8) >> 2
    println("ashr={r1.reduce_add()},{r2.reduce_add()}")

    let k16 = i32x16(1, 2, 3, 4, 5, 6, 7, 8, 1, 2, 3, 4, 5, 6, 7, 8)
    let s16a = k16 << 2
    let s16b = k16 << i32x16(2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2)
    println("s16={s16a.reduce_add()},{s16b.reduce_add()}")

    let q0a = f32x8(1.5, 2.5, 3.5, 4.5, 5.5, 6.5, 7.5, 8.5)
    let qs0 = simd_extract_f32x8(q0a, 0)
    println("ext8={qs0}")

    let v16 = f32x16(1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0,
                     9.0, 10.0, 11.0, 12.0, 13.0, 14.0, 15.0, 16.0)
    let bcast16 = simd_shuffle_f32x16(v16, v16, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3)
    println("shuf16={bcast16.reduce_add()}")
}
EOF

"$COMPILER" compile "$WORK_DIR/simd_0262.seen" "$WORK_DIR/simd_0262" --release --bounds-check
OUT="$("$WORK_DIR/simd_0262")"
echo "$OUT"
echo "$OUT" | grep -q "pow2_sum=1039.8" || { echo "FAIL: unexpected pow2_sum: $OUT" >&2; exit 1; }
echo "$OUT" | grep -q "pow2_scalar=1039.8" || { echo "FAIL: unexpected pow2_scalar: $OUT" >&2; exit 1; }
echo "$OUT" | grep -q "ashr=0,0" || { echo "FAIL: unexpected ashr: $OUT" >&2; exit 1; }
echo "$OUT" | grep -q "s16=288,288" || { echo "FAIL: unexpected s16: $OUT" >&2; exit 1; }
echo "$OUT" | grep -q "ext8=1.5" || { echo "FAIL: unexpected ext8: $OUT" >&2; exit 1; }
echo "$OUT" | grep -q "shuf16=64" || { echo "FAIL: unexpected shuf16: $OUT" >&2; exit 1; }
echo "PASS: i32x8/i32x16 shifts, simd_extract_f32x8 inference, and simd_shuffle_f32x16"

# 2. @always_inline emits alwaysinline and @inline emits inlinehint
cat > "$WORK_DIR/inline_hints.seen" <<'EOF'
@always_inline
fun forcedHelper(x: Int) r: Int {
    var a = x + 1
    var b = a * 3 + 7
    var c = b ^ (a << 2)
    var d = c + (b >> 1)
    var e = d * 5 - c
    var f = e ^ (d + 11)
    var g = f + (e * 7)
    var h = g - (f >> 2)
    return h + a + b + c + d + e + f + g
}

@inline
fun hintedHelper(x: Int) r: Int {
    return x * 2 + 1
}

fun main() {
    println("res={forcedHelper(5) + hintedHelper(3)}")
}
EOF

"$COMPILER" compile "$WORK_DIR/inline_hints.seen" "$WORK_DIR/inline_hints" --emit-llvm --fast > "$WORK_DIR/inline.compile.log" 2>&1
OPT_LL="$WORK_DIR/inline_hints.module0.opt.ll"
[ -f "$OPT_LL" ] || { echo "FAIL: missing $OPT_LL" >&2; cat "$WORK_DIR/inline.compile.log" >&2; exit 1; }
python3 - "$OPT_LL" <<'PYEOF'
import re, sys
text = open(sys.argv[1]).read()
attrs = dict(re.findall(r'^attributes #(\d+) = \{([^}]*)\}', text, re.M))
def check_attr(fn, want):
    m = re.search(rf'^define [^\n]*@{fn}\([^\n]*', text, re.M)
    assert m, f"missing define @{fn}"
    line = m.group(0)
    if want in line:
        return
    gm = re.search(r'#(\d+)', line)
    assert gm and want in attrs.get(gm.group(1), ""), f"@{fn} missing {want}: {line} -> {attrs.get(gm.group(1) if gm else '', '')}"
check_attr("forcedHelper", "alwaysinline")
check_attr("hintedHelper", "alwaysinline")
PYEOF
"$COMPILER" compile "$WORK_DIR/inline_hints.seen" "$WORK_DIR/inline_hints_rel" --emit-llvm --release > "$WORK_DIR/inline_rel.compile.log" 2>&1
REL_LL="$WORK_DIR/inline_hints_rel.module0.opt.ll"
if grep -q "call i64 @forcedHelper(" "$REL_LL"; then
    echo "FAIL: @always_inline forcedHelper was not inlined in release IR" >&2; exit 1
fi
echo "PASS: @always_inline -> alwaysinline (inlined in release) and @inline -> inlinehint"

# 3. Near-miss decorator misspelling diagnostic
cat > "$WORK_DIR/typo_decorator.seen" <<'EOF'
@alwaysinline
fun f() r: Int { return 1 }
fun main() { println("{f()}") }
EOF
if "$COMPILER" check "$WORK_DIR/typo_decorator.seen" > "$WORK_DIR/typo.out" 2>&1; then
    echo "FAIL: @alwaysinline typo should be rejected" >&2; exit 1
fi
grep -q "did you mean '@always_inline'" "$WORK_DIR/typo.out" || { echo "FAIL: missing near-miss suggestion" >&2; cat "$WORK_DIR/typo.out" >&2; exit 1; }
echo "PASS: near-miss decorator typo suggests @always_inline"

# 4. Duplicate binding points at first definition
cat > "$WORK_DIR/dup_binding.seen" <<'EOF'
fun main() {
    let x = 1
    let x = 2
    println("{x}")
}
EOF
if "$COMPILER" check "$WORK_DIR/dup_binding.seen" > "$WORK_DIR/dup.out" 2>&1; then
    echo "FAIL: duplicate binding should be rejected" >&2; exit 1
fi
grep -q "first defined at line 2" "$WORK_DIR/dup.out" || { echo "FAIL: duplicate binding missing first-definition line" >&2; cat "$WORK_DIR/dup.out" >&2; exit 1; }
echo "PASS: duplicate binding reports first-definition location"
