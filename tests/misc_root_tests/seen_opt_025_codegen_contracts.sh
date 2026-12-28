#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
COMPILER="${COMPILER:-${SEEN_COMPILER:-$ROOT/compiler_seen/target/seen}}"
TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/seen_opt025_contracts.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT

cat > "$TMP_DIR/opt_contracts.seen" <<'EOF'
let G_W: Array<Float32> = Array<Float32>(64 * 64, 0.5 as Float32)

fun matvec_f32(out: Array<Float32>, w: Array<Float32>, x: Array<Float32>, rows: Int, cols: Int) {
    var r = 0
    while r < rows {
        var acc: Float32 = 0.0 as Float32
        var c = 0
        while c < cols {
            acc = acc + w[r * cols + c] * x[c]
            c = c + 1
        }
        out[r] = acc
        r = r + 1
    }
}

fun dot_f32x8(a: Array<f32x8>, b: Array<f32x8>, n: Int) r: Float32 {
    var acc = f32x8(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0)
    var i = 0
    while i < n {
        acc = acc + a[i] * b[i]
        i = i + 1
    }
    return acc.reduce_add()
}

fun sum_global_strided(n: Int) r: Float32 {
    var acc: Float32 = 0.0 as Float32
    var i = 0
    while i < n {
        acc = acc + G_W[i]
        i = i + 4
    }
    return acc
}

fun main() {
    var out = Array<Float32>(64, 0.0 as Float32)
    var w = Array<Float32>(64 * 64, 0.25 as Float32)
    var x = Array<Float32>(64, 2.0 as Float32)
    matvec_f32(out, w, x, 64, 64)

    var va = Array<f32x8>(16, f32x8(1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0))
    var vb = Array<f32x8>(16, f32x8(2.0, 2.0, 2.0, 2.0, 2.0, 2.0, 2.0, 2.0))
    let d = dot_f32x8(va, vb, 16)
    let gs = sum_global_strided(64)
    println("MV={out[0]} DOT={d} GS={gs}")
}
EOF

# Emit unoptimized IR to inspect compiler-emitted attributes/metadata/intrinsics
mkdir -p "$TMP_DIR/ir"
SEEN_COMPILER_SOURCE_ROOT="$ROOT" "$COMPILER" compile "$TMP_DIR/opt_contracts.seen" "$TMP_DIR/opt_ir" --emit-module-ir-dir "$TMP_DIR/ir" --stop-after-ir --bounds-check >/dev/null
IR_FILE="$TMP_DIR/ir/seen_module_0.ll"
if [ ! -f "$IR_FILE" ]; then
    echo "FAIL: could not locate emitted .ll file at $IR_FILE"
    ls -la "$TMP_DIR/ir"
    exit 1
fi

# Item 3: noalias + readonly on w/x parameters & !alias.scope / !noalias in matvec nest
rg -q "noalias readonly" "$IR_FILE" || { echo "FAIL: missing noalias readonly on read-only Array param"; exit 1; }
rg -q "llvm\.experimental\.noalias\.scope\.decl" "$IR_FILE" || { echo "FAIL: missing noalias.scope.decl on 2D matvec"; exit 1; }
rg -q "!tbaa !106" "$IR_FILE" || { echo "FAIL: missing float TBAA metadata (!tbaa !106)"; exit 1; }

# Item 4: vector contraction (f32x8) with NO fast-math flags; scalar
# contraction is never applied in a default strict-IEEE build (FEL-3121).
rg -q "@llvm\.fmuladd\.v8f32" "$IR_FILE" || { echo "FAIL: missing @llvm.fmuladd.v8f32"; exit 1; }
if rg -q "call (float|double) @llvm\.fmuladd\.(f32|f64)" "$IR_FILE"; then
    echo "FAIL: unexpected scalar multiply-add contraction in strict IEEE IR"
    exit 1
fi
if rg -q "fmul fast|fadd fast|reassoc|arcp" "$IR_FILE"; then
    echo "FAIL: unexpected fast-math / reassoc / arcp flag in strict IEEE IR"
    exit 1
fi

# Item 5: global array snapshot in sum_global_strided
rg -q "bounds-snapshot: G_W" "$IR_FILE" || { echo "FAIL: missing bounds-snapshot for module global G_W"; exit 1; }

# Item 6: align 32 on f32x8 loads and word-aligned loop snapshot assume
rg -q "load <8 x float>, ptr .*, align 32" "$IR_FILE" || { echo "FAIL: missing align 32 on <8 x float> load"; exit 1; }
rg -q '"align"\(ptr .*, i64 8\)' "$IR_FILE" || { echo "FAIL: missing llvm.assume align 8 on array snapshot"; exit 1; }

# Compile and run with --release --bounds-check
SEEN_COMPILER_SOURCE_ROOT="$ROOT" "$COMPILER" compile "$TMP_DIR/opt_contracts.seen" "$TMP_DIR/opt_contracts" --release --bounds-check >/dev/null
OUT="$("$TMP_DIR/opt_contracts")"
echo "$OUT"
case "$OUT" in
    *"MV=32"*"DOT=256"*"GS=8"*) ;;
    *) echo "FAIL: unexpected output: $OUT"; exit 1 ;;
esac

# Push-grown Array<Int> buffers must honor the same 32-byte alignment
# assumption the loop-nest snapshot emits, including on AVX2/FMA targets
# whose vectorizer turns the assumption into aligned vector stores.
cat > "$TMP_DIR/push_grown.seen" <<'EOF'
fun widenAndScale(source: Array<Int32>, target: Array<Int>) r: Void {
    var index = 0
    while index < source.length() {
        target[index] = (source[index] as Int) * 3
        index = index + 1
    }
}

fun main() {
    let source = Array<Int32>()
    let target = Array<Int>()
    var index = 0
    while index < 4096 {
        source.push((index % 97) as Int32)
        target.push(0)
        index = index + 1
    }
    widenAndScale(source, target)
    var total = 0
    index = 0
    while index < target.length() {
        total = total + target[index]
        index = index + 1
    }
    println("PUSH_OK {total}")
}
EOF
SEEN_COMPILER_SOURCE_ROOT="$ROOT" "$COMPILER" compile "$TMP_DIR/push_grown.seen" "$TMP_DIR/push_grown" --release --bounds-check --target-cpu=x86-64-v3 >/dev/null
OUT="$("$TMP_DIR/push_grown")"
case "$OUT" in
    *"PUSH_OK 587349"*) ;;
    *) echo "FAIL: push-grown aligned array output: $OUT"; exit 1 ;;
esac

# Verify bounds check still traps (exit 134)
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
SEEN_COMPILER_SOURCE_ROOT="$ROOT" "$COMPILER" compile "$TMP_DIR/oob_probe.seen" "$TMP_DIR/oob_probe" --release --bounds-check >/dev/null
set +e
"$TMP_DIR/oob_probe" >/dev/null 2>&1
RC=$?
set -e
if [ "$RC" -ne 134 ]; then
    echo "FAIL: expected OOB trap exit 134, got $RC"
    exit 1
fi
echo "PASS: codegen contracts (noalias/readonly, TBAA, fmuladd, global snapshots, align 32, push alignment, OOB trap 134)"
