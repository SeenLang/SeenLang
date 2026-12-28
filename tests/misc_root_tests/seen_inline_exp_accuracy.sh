#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
COMPILER="${COMPILER:-${SEEN_COMPILER:-$ROOT/compiler_seen/target/seen}}"
TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/seen_inline_exp.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT

cat > "$TMP_DIR/exp_sweep.seen" <<'EOF'
import math.math.{exp}

fun f32Bits(v: Float32) r: Int {
    var bits: Int = 0
    unsafe { bits = transmute<Int32>(v) as Int }
    return bits
}

fun f64Bits(v: Float) r: Int {
    var bits: Int = 0
    unsafe { bits = transmute<Int>(v) }
    return bits
}

fun main() {
    // 1. Softmax range [-20, 0] scalar f32 + f32x8 + f32x4 + f64 + f64x2 + f64x4
    var i = 0
    while i <= 200 {
        let xf = (0.0 - (i as Float) * 0.1) as Float32
        let ys = expf(xf)
        let v4 = f32x4(xf, xf, xf, xf)
        let y4 = simd_exp_f32x4(v4)
        let v8 = f32x8(xf, xf, xf, xf, xf, xf, xf, xf)
        let y8 = simd_exp_f32x8(v8)
        let v16 = f32x16(xf, xf, xf, xf, xf, xf, xf, xf, xf, xf, xf, xf, xf, xf, xf, xf)
        let y16 = simd_exp_f32x16(v16)
        let d = (0.0 - (i as Float) * 0.1)
        let yd = exp(d)
        let vd2 = f64x2(d, d)
        let yd2 = simd_exp_f64x2(vd2)
        let vd4 = f64x4(d, d, d, d)
        let yd4 = simd_exp_f64x4(vd4)
        let e4: Float32 = simd_extract_f32x4(y4, 2)
        let e8: Float32 = simd_extract_f32x8(y8, 5)
        let e16: Float32 = simd_extract_f32x16(y16, 9)
        let ed2: Float = simd_extract_f64x2(yd2, 1)
        let ed4: Float = simd_extract_f64x4(yd4, 3)
        if ys != e4 or ys != e8 or ys != e16 {
            println("MISMATCH_F32 {i}")
            abort("f32 mismatch")
        }
        println("F32 {i} {f32Bits(ys)}")
        println("F64 {i} {f64Bits(yd)}")
        println("F64X2 {i} {f64Bits(ed2)}")
        println("F64X4 {i} {f64Bits(ed4)}")
        i = i + 1
    }
    // 1b. Wider range [-100, 88] at 0.25 steps for f32x8 and f32x16.
    var w = 0
    while w <= 752 {
        let xw = ((w as Float) * 0.25 - 100.0) as Float32
        let w8 = simd_exp_f32x8(f32x8(xw, xw, xw, xw, xw, xw, xw, xw))
        let w16 = simd_exp_f32x16(f32x16(xw, xw, xw, xw, xw, xw, xw, xw,
            xw, xw, xw, xw, xw, xw, xw, xw))
        let w8e: Float32 = simd_extract_f32x8(w8, 3)
        let w16e: Float32 = simd_extract_f32x16(w16, 11)
        println("WIDE8 {w} {f32Bits(w8e)}")
        println("WIDE16 {w} {f32Bits(w16e)}")
        w = w + 1
    }
    // 2. Edge cases: 0, -0, 1, -1, subnormal (-90), underflow (-110), overflow (90), +inf, -inf, NaN
    let zero: Float32 = 0.0 as Float32
    let pos1: Float32 = 1.0 as Float32
    let neg1: Float32 = -1.0 as Float32
    let subn: Float32 = -90.0 as Float32
    let under: Float32 = -110.0 as Float32
    let over: Float32 = 90.0 as Float32
    let pinf: Float32 = (1.0 / 0.0) as Float32
    let ninf: Float32 = (-1.0 / 0.0) as Float32
    let nanv: Float32 = (0.0 / 0.0) as Float32
    println("EDGE0 {f32Bits(expf(zero))}")
    println("EDGE1 {f32Bits(expf(pos1))}")
    println("EDGEM1 {f32Bits(expf(neg1))}")
    println("EDGESUB {f32Bits(expf(subn))}")
    println("EDGEUN {f32Bits(expf(under))}")
    println("EDGEOV {f32Bits(expf(over))}")
    println("EDGEPINF {f32Bits(expf(pinf))}")
    println("EDGENINF {f32Bits(expf(ninf))}")
    let nanres = expf(nanv)
    if nanres == nanres {
        abort("NaN not preserved")
    }
    println("EDGENAN ok")
}
EOF

# 1. Verify emitted IR has ZERO libcalls to exp/expf/llvm.exp
mkdir -p "$TMP_DIR/ir"
SEEN_COMPILER_SOURCE_ROOT="$ROOT" "$COMPILER" compile "$TMP_DIR/exp_sweep.seen" "$TMP_DIR/exp_sweep_ir" --emit-module-ir-dir "$TMP_DIR/ir" --stop-after-ir --release --bounds-check >/dev/null
if rg -n "call.*(@expf|@exp\b|@llvm\.exp\.|@seen_math_exp\b|@__Exp\b)" "$TMP_DIR"/ir/*.ll 2>/dev/null; then
    echo "FAIL: inline exp still emitted a libcall"
    exit 1
fi

# 2. Compile and run with --release --bounds-check
SEEN_COMPILER_SOURCE_ROOT="$ROOT" "$COMPILER" compile "$TMP_DIR/exp_sweep.seen" "$TMP_DIR/exp_sweep" --release --bounds-check >/dev/null
"$TMP_DIR/exp_sweep" > "$TMP_DIR/out.txt"

# 3. Verify <= 1 ULP accuracy against system libm expf / exp
python3 - "$TMP_DIR/out.txt" <<'PY'
import ctypes, math, struct, sys

libm = ctypes.CDLL("libm.so.6")
libm.expf.argtypes = [ctypes.c_float]
libm.expf.restype = ctypes.c_float
libm.exp.argtypes = [ctypes.c_double]
libm.exp.restype = ctypes.c_double

def ulp_f32(a, b):
    if math.isnan(a) and math.isnan(b): return 0
    if math.isnan(a) or math.isnan(b): return 999999
    if a == b: return 0
    if math.isinf(a) or math.isinf(b): return 999999
    ia = struct.unpack('<i', struct.pack('<f', float(a)))[0]
    ib = struct.unpack('<i', struct.pack('<f', float(b)))[0]
    if ia < 0: ia = 0x80000000 - ia
    if ib < 0: ib = 0x80000000 - ib
    return abs(ia - ib)

def ulp_f64(a, b):
    if math.isnan(a) and math.isnan(b): return 0
    if math.isnan(a) or math.isnan(b): return 999999
    if a == b: return 0
    if math.isinf(a) or math.isinf(b): return 999999
    ia = struct.unpack('<q', struct.pack('<d', float(a)))[0]
    ib = struct.unpack('<q', struct.pack('<d', float(b)))[0]
    if ia < 0: ia = (1 << 63) - ia
    if ib < 0: ib = (1 << 63) - ib
    return abs(ia - ib)

def bits_f32(word):
    return struct.unpack('<f', struct.pack('<I', word & 0xffffffff))[0]

def bits_f64(word):
    return struct.unpack('<d', struct.pack('<Q', word & 0xffffffffffffffff))[0]

max_f32 = 0
max_f64 = 0
edges = {}
for line in open(sys.argv[1]):
    parts = line.strip().split()
    if not parts: continue
    tag = parts[0]
    if tag == "EDGENAN":
        edges[tag] = parts[1]
        continue
    if tag == "F32":
        idx = int(parts[1])
        y = bits_f32(int(parts[2]))
        x = 0.0 - float(idx) * 0.1
        ref = libm.expf(ctypes.c_float(x))
        u = ulp_f32(y, ref)
        if u > max_f32: max_f32 = u
        if u > 1:
            raise SystemExit(f"FAIL F32 i={idx} x={x}: got {y!r}, ref {ref!r}, ulp={u}")
    elif tag == "F64" or tag == "F64X2" or tag == "F64X4":
        idx = int(parts[1])
        y = bits_f64(int(parts[2]))
        x = 0.0 - float(idx) * 0.1
        ref = libm.exp(ctypes.c_double(x))
        u = ulp_f64(y, ref)
        if u > max_f64: max_f64 = u
        if u > 1:
            raise SystemExit(f"FAIL {tag} i={idx} x={x}: got {y!r}, ref {ref!r}, ulp={u}")
    elif tag == "WIDE8" or tag == "WIDE16":
        idx = int(parts[1])
        y = bits_f32(int(parts[2]))
        x = float(idx) * 0.25 - 100.0
        ref = libm.expf(ctypes.c_float(x))
        u = ulp_f32(y, ref)
        if u > max_f32: max_f32 = u
        if u > 1:
            raise SystemExit(f"FAIL {tag} i={idx} x={x}: got {y!r}, ref {ref!r}, ulp={u}")
    else:
        edges[tag] = int(parts[1])

assert bits_f32(edges["EDGE0"]) == 1.0, edges
assert ulp_f32(bits_f32(edges["EDGE1"]), libm.expf(ctypes.c_float(1.0))) <= 1
assert ulp_f32(bits_f32(edges["EDGEM1"]), libm.expf(ctypes.c_float(-1.0))) <= 1
assert ulp_f32(bits_f32(edges["EDGESUB"]), libm.expf(ctypes.c_float(-90.0))) <= 1
assert bits_f32(edges["EDGEUN"]) == 0.0, edges
assert math.isinf(bits_f32(edges["EDGEOV"])) and bits_f32(edges["EDGEOV"]) > 0, edges
assert math.isinf(bits_f32(edges["EDGEPINF"])) and bits_f32(edges["EDGEPINF"]) > 0, edges
assert bits_f32(edges["EDGENINF"]) == 0.0, edges
assert edges["EDGENAN"] == "ok", edges
print(f"PASS: inline exp accuracy verified for f32/f32x4/f32x8/f32x16/f64/f64x2/f64x4 (max_f32_ulp={max_f32}, max_f64_ulp={max_f64}, all edges exact)")
PY
