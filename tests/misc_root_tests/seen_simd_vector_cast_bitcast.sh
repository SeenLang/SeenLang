#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
COMPILER="${COMPILER:-${SEEN_COMPILER:-$ROOT/compiler_seen/target/seen}}"
TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/seen_simd_cast.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT

cat > "$TMP_DIR/cast_bitcast.seen" <<'EOF'
// Vector numeric casts (as) and exact bit reinterpretation (transmute).
// Lanes are printed as signed integers / IEEE-754 bit patterns so truncation,
// sign, zero, and bit identity are checked exactly by the Python verifier.

fun f32Bits(x: Float32) r: Int {
    var b: Int = 0
    unsafe { b = transmute<Int32>(x) as Int }
    return b
}

fun extract8_i(v: i32x8, i: Int) r: Int {
    return simd_extract_i32x8(v, i) as Int
}

fun extract16_i(v: i32x16, i: Int) r: Int {
    return simd_extract_i32x16(v, i) as Int
}

fun main() {
    // 8-lane numeric cast: fractional truncation toward zero and signed range.
    let fv8 = f32x8(1.9, -2.75, 0.0, 3.25, -0.5, 7.0, 100.9, -100.2)
    let iv8: i32x8 = fv8 as i32x8
    var line = "CAST8"
    var i = 0
    while i < 8 {
        line = line + " " + extract8_i(iv8, i).toString()
        i = i + 1
    }
    println(line)

    // 8-lane reverse cast and round trip through values exactly representable
    // in Float32 (including negative and large magnitudes).
    let back8: f32x8 = iv8 as f32x8
    line = "BACK8"
    i = 0
    while i < 8 {
        let x: Float32 = simd_extract_f32x8(back8, i)
        line = line + " " + f32Bits(x).toString()
        i = i + 1
    }
    println(line)

    let wide8 = i32x8(-2147483648, -16777216, -1, 0, 1, 16777216, 2147483520, 42)
    let wide8f: f32x8 = wide8 as f32x8
    let wide8rt: i32x8 = wide8f as i32x8
    line = "WIDE8"
    i = 0
    while i < 8 {
        line = line + " " + extract8_i(wide8rt, i).toString()
        i = i + 1
    }
    println(line)

    // Bitcast f32x8 -> i32x8: exact IEEE-754 words, including +0, -0, and
    // negative values. Then bitcast back to f32x8 and compare bit patterns.
    let bits8 = f32x8(-0.0, 0.0, 1.0, -1.0, 123.5, -2.75, 1048576.0, -65536.0)
    let raw8: i32x8 = unsafe { transmute<i32x8>(bits8) }
    line = "BITS8"
    i = 0
    while i < 8 {
        line = line + " " + extract8_i(raw8, i).toString()
        i = i + 1
    }
    println(line)
    let round8: f32x8 = unsafe { transmute<f32x8>(raw8) }
    line = "ROUND8"
    i = 0
    while i < 8 {
        let x: Float32 = simd_extract_f32x8(round8, i)
        line = line + " " + f32Bits(x).toString()
        i = i + 1
    }
    println(line)

    // Construct raw i32x8 bit patterns and reinterpret as f32x8.
    let pattern8 = i32x8(1065353216, -1073741824, 0, -2147483648, 1120403456, -1068498944, 1233125376, -1074266112)
    let fromBits8: f32x8 = unsafe { transmute<f32x8>(pattern8) }
    line = "FROM8"
    i = 0
    while i < 8 {
        let x: Float32 = simd_extract_f32x8(fromBits8, i)
        line = line + " " + f32Bits(x).toString()
        i = i + 1
    }
    println(line)

    // 16-lane numeric cast and round trip.
    let fv16 = f32x16(1.9, -2.75, 0.0, 3.25, -0.5, 7.0, 100.9, -100.2,
        8.99, -8.99, 0.99, -0.99, 16.5, -16.5, 1024.75, -1024.75)
    let iv16: i32x16 = fv16 as i32x16
    line = "CAST16"
    i = 0
    while i < 16 {
        line = line + " " + extract16_i(iv16, i).toString()
        i = i + 1
    }
    println(line)
    let back16: f32x16 = iv16 as f32x16
    line = "BACK16"
    i = 0
    while i < 16 {
        let x: Float32 = simd_extract_f32x16(back16, i)
        line = line + " " + f32Bits(x).toString()
        i = i + 1
    }
    println(line)

    // 16-lane bitcast both ways.
    let bits16 = f32x16(-0.0, 0.0, 1.0, -1.0, 123.5, -2.75, 1048576.0, -65536.0,
        0.1, -0.1, 3.5, -3.5, 1e20, -1e20, 1e-20, -1e-20)
    let raw16: i32x16 = unsafe { transmute<i32x16>(bits16) }
    line = "BITS16"
    i = 0
    while i < 16 {
        line = line + " " + extract16_i(raw16, i).toString()
        i = i + 1
    }
    println(line)
    let round16: f32x16 = unsafe { transmute<f32x16>(raw16) }
    line = "ROUND16"
    i = 0
    while i < 16 {
        let x: Float32 = simd_extract_f32x16(round16, i)
        line = line + " " + f32Bits(x).toString()
        i = i + 1
    }
    println(line)

    // 4-lane is the same lowering family.
    let fv4 = f32x4(1.9, -2.75, 0.0, -100.2)
    let iv4: i32x4 = fv4 as i32x4
    let back4: f32x4 = iv4 as f32x4
    let raw4: i32x4 = unsafe { transmute<i32x4>(fv4) }
    println("CAST4 " + (simd_extract_i32x4(iv4, 0) as Int).toString() + " " +
        (simd_extract_i32x4(iv4, 1) as Int).toString() + " " +
        (simd_extract_i32x4(iv4, 2) as Int).toString() + " " +
        (simd_extract_i32x4(iv4, 3) as Int).toString())
    println("BACK4 " + f32Bits(simd_extract_f32x4(back4, 0)).toString() + " " +
        f32Bits(simd_extract_f32x4(back4, 1)).toString() + " " +
        f32Bits(simd_extract_f32x4(back4, 2)).toString() + " " +
        f32Bits(simd_extract_f32x4(back4, 3)).toString())
    println("BITS4 " + (simd_extract_i32x4(raw4, 0) as Int).toString() + " " +
        (simd_extract_i32x4(raw4, 1) as Int).toString() + " " +
        (simd_extract_i32x4(raw4, 2) as Int).toString() + " " +
        (simd_extract_i32x4(raw4, 3) as Int).toString())
}
EOF

mkdir -p "$TMP_DIR/ir"
SEEN_COMPILER_SOURCE_ROOT="$ROOT" "$COMPILER" compile \
    "$TMP_DIR/cast_bitcast.seen" "$TMP_DIR/cast_bitcast_ir" \
    --emit-module-ir-dir "$TMP_DIR/ir" --stop-after-ir --bounds-check >/dev/null
IR_FILE="$TMP_DIR/ir/seen_module_0.ll"
[ -f "$IR_FILE" ] || { echo "FAIL: missing emitted IR $IR_FILE"; exit 1; }
for pat in \
    'fptosi <8 x float>' 'sitofp <8 x i32>' 'bitcast <8 x float>' 'bitcast <8 x i32>' \
    'fptosi <16 x float>' 'sitofp <16 x i32>' 'bitcast <16 x float>' 'bitcast <16 x i32>' \
    'fptosi <4 x float>' 'sitofp <4 x i32>' 'bitcast <4 x float>' 'bitcast <4 x i32>'; do
    if ! rg -q -F "$pat" "$IR_FILE"; then
        echo "FAIL: emitted IR missing '$pat'" >&2
        exit 1
    fi
done

SEEN_COMPILER_SOURCE_ROOT="$ROOT" "$COMPILER" compile \
    "$TMP_DIR/cast_bitcast.seen" "$TMP_DIR/cast_bitcast" \
    --release --bounds-check --no-cache >/dev/null
"$TMP_DIR/cast_bitcast" > "$TMP_DIR/out.txt"

python3 - "$TMP_DIR/out.txt" <<'PY'
import struct, sys

def f32(word):
    return struct.unpack('<f', struct.pack('<I', word & 0xffffffff))[0]

def bits(x):
    return struct.unpack('<I', struct.pack('<f', x))[0]

rows = {}
for line in open(sys.argv[1]):
    parts = line.strip().split()
    if parts:
        rows[parts[0]] = [int(v) for v in parts[1:]]

def check(name, got, expected):
    if got != expected:
        raise SystemExit(f"FAIL {name}: got {got}, expected {expected}")

def signed32(v):
    return v - (1 << 32) if v >= (1 << 31) else v

def trunc(x):
    return int(x)

fv8 = [1.9, -2.75, 0.0, 3.25, -0.5, 7.0, 100.9, -100.2]
check('CAST8', rows['CAST8'], [trunc(x) for x in fv8])
check('BACK8', rows['BACK8'], [signed32(bits(float(trunc(x)))) for x in fv8])
wide8 = [-2147483648, -16777216, -1, 0, 1, 16777216, 2147483520, 42]
check('WIDE8', rows['WIDE8'], wide8)

bits8 = [-0.0, 0.0, 1.0, -1.0, 123.5, -2.75, 1048576.0, -65536.0]
want_bits8 = [signed32(bits(x)) for x in bits8]
check('BITS8', rows['BITS8'], want_bits8)
check('ROUND8', rows['ROUND8'], [signed32(bits(x)) for x in bits8])
pattern8 = [1065353216, -1073741824, 0, -2147483648, 1120403456, -1068498944, 1233125376, -1074266112]
check('FROM8', rows['FROM8'], [signed32(bits(f32(w))) for w in pattern8])

fv16 = [1.9, -2.75, 0.0, 3.25, -0.5, 7.0, 100.9, -100.2,
        8.99, -8.99, 0.99, -0.99, 16.5, -16.5, 1024.75, -1024.75]
check('CAST16', rows['CAST16'], [trunc(x) for x in fv16])
check('BACK16', rows['BACK16'], [signed32(bits(float(trunc(x)))) for x in fv16])
bits16 = [-0.0, 0.0, 1.0, -1.0, 123.5, -2.75, 1048576.0, -65536.0,
          0.1, -0.1, 3.5, -3.5, 1e20, -1e20, 1e-20, -1e-20]
check('BITS16', rows['BITS16'], [signed32(bits(x)) for x in bits16])
check('ROUND16', rows['ROUND16'], [signed32(bits(x)) for x in bits16])

fv4 = [1.9, -2.75, 0.0, -100.2]
check('CAST4', rows['CAST4'], [trunc(x) for x in fv4])
check('BACK4', rows['BACK4'], [signed32(bits(float(trunc(x)))) for x in fv4])
check('BITS4', rows['BITS4'], [signed32(bits(x)) for x in fv4])
print('PASS: vector casts/bitcasts round-trip (f32/i32 x4/x8/x16), negatives, zero, -0, large magnitudes exact')
PY

# Mismatched lane counts and unsupported vector lane pairs are frontend errors.
for bad in "f32x8 as i32x16" "f32x8 as f32x16" "f32x8 as i32x4"; do
    cat > "$TMP_DIR/bad.seen" <<EOF
fun main() {
    let v = f32x8(1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0)
    let x = v as ${bad##* as }
    println("{x}")
}
EOF
    if SEEN_COMPILER_SOURCE_ROOT="$ROOT" "$COMPILER" check "$TMP_DIR/bad.seen" > "$TMP_DIR/bad.log" 2>&1; then
        echo "FAIL: compiler accepted invalid vector cast: $bad" >&2
        exit 1
    fi
    grep -Fq 'E_CAST_TYPE' "$TMP_DIR/bad.log" || {
        echo "FAIL: invalid vector cast did not report E_CAST_TYPE: $bad" >&2
        cat "$TMP_DIR/bad.log" >&2
        exit 1
    }
done
echo "PASS: incompatible SIMD vector casts are rejected with E_CAST_TYPE"

# f32x16 intrinsic coverage at AVX-512 (x86-64-v4): constructor, arithmetic,
# FMA, permute, typed shuffle (needs its result annotation), extract, select,
# exact exp, reductions, and Array<f32x16> load/store.
cat > "$TMP_DIR/f32x16.seen" <<'EOF'
fun f32Bits(x: Float32) r: Int {
    var b: Int = 0
    unsafe { b = transmute<Int32>(x) as Int }
    return b
}
fun main() {
    let a = f32x16(1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0, 11.0, 12.0, 13.0, 14.0, 15.0, 16.0)
    let b = f32x16(16.0, 15.0, 14.0, 13.0, 12.0, 11.0, 10.0, 9.0, 8.0, 7.0, 6.0, 5.0, 4.0, 3.0, 2.0, 1.0)
    let sum = a + b
    let f = simd_fma_f32x16(a, b, a)
    let idx = i32x16(15, 14, 13, 12, 11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0)
    let perm = simd_permute_f32x16(a, b, idx)
    let shuf: f32x16 = simd_shuffle_f32x16(a, b, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15)
    let ex: Float32 = simd_extract_f32x16(shuf, 15)
    let m = mask16(true, false, true, false, true, false, true, false, true, false, true, false, true, false, true, false)
    let sel = simd_select(m, a, b)
    let ex2: Float32 = simd_extract_f32x16(sel, 1)
    let e = simd_exp_f32x16(f32x16(-1.0, -2.0, -3.0, -4.0, -5.0, -6.0, -7.0, -8.0, -9.0, -10.0, -11.0, -12.0, -13.0, -14.0, -15.0, -16.0))
    let ee: Float32 = simd_extract_f32x16(e, 15)
    var arr = Array<f32x16>(4, a)
    arr[2] = shuf
    let loaded: f32x16 = arr[2]
    let le: Float32 = simd_extract_f32x16(loaded, 0)
    println("sum={sum.reduce_add()} f={f.reduce_add()} p={perm.reduce_add()} e={ex} s={ex2} l={le} expbits={f32Bits(ee)}")
}
EOF
SEEN_COMPILER_SOURCE_ROOT="$ROOT" "$COMPILER" compile \
    "$TMP_DIR/f32x16.seen" "$TMP_DIR/f32x16" \
    --release --bounds-check --target-cpu=x86-64-v4 --no-cache >/dev/null
OUT="$("$TMP_DIR/f32x16")"
echo "$OUT"
python3 - "$OUT" <<'PY'
import ctypes, math, struct, sys
line = sys.argv[1].strip()
values = dict(kv.split('=', 1) for kv in line.split())
assert values['sum'] == '272', values
assert values['f'] == '952', values
assert values['p'] == '136', values
assert values['e'] == '16' and values['s'] == '15' and values['l'] == '1', values
bits = int(values['expbits'])
got = struct.unpack('<f', struct.pack('<I', bits & 0xffffffff))[0]
libm = ctypes.CDLL('libm.so.6')
libm.expf.argtypes = [ctypes.c_float]
libm.expf.restype = ctypes.c_float
ref = libm.expf(ctypes.c_float(-16.0))
ig = struct.unpack('<i', struct.pack('<f', got))[0]
ir = struct.unpack('<i', struct.pack('<f', ref))[0]
assert abs(ig - ir) <= 1, (got, ref)
print('PASS: f32x16 intrinsic coverage at x86-64-v4 (arithmetic, fma, permute, shuffle, extract, select, exp, reduce, Array load/store)')
PY
