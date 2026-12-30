#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
SEEN_BIN="${SEEN_BIN:-$REPO_ROOT/compiler_seen/target/seen}"

if [ ! -x "$SEEN_BIN" ]; then
    echo "FAIL: compiler binary not found at $SEEN_BIN" >&2
    exit 1
fi

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/seen_compile_speedups_0270.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT

SRC="$TMP_DIR/hello.seen"
cat > "$SRC" <<'EOF'
fun sumRange(n: Int) r: Int {
    var acc = 0
    var i = 1
    while i <= n {
        acc = acc + i
        i = i + 1
    }
    return acc
}

fun main() r: Int {
    println("sum=" + sumRange(100).toString())
    return 0
}
EOF

echo "=== 1. --fast --backend=llvm --timings ==="
OUT_LLVM="$TMP_DIR/hello_llvm"
LOG_LLVM="$TMP_DIR/llvm.log"
"$SEEN_BIN" compile "$SRC" "$OUT_LLVM" --fast --backend=llvm --timings --no-cache > "$LOG_LLVM" 2>&1
grep -q "\[timings\] Pass 2b (backend=llvm" "$LOG_LLVM"
grep -q "\[timings\] Pass 3 (link" "$LOG_LLVM"
[ "$("$OUT_LLVM")" = "sum=5050" ]

echo "=== 2. --fast --backend=inprocess --timings ==="
OUT_IP="$TMP_DIR/hello_inproc"
LOG_IP="$TMP_DIR/inproc.log"
"$SEEN_BIN" compile "$SRC" "$OUT_IP" --fast --backend=inprocess --timings --no-cache > "$LOG_IP" 2>&1
grep -q "\[timings\] Pass 2b (backend=" "$LOG_IP"
[ "$("$OUT_IP")" = "sum=5050" ]

echo "=== 2b. global constructor (.init_array) safe under --backend=inprocess and --backend=tpde ==="
CTOR_SRC="$TMP_DIR/global_ctor.seen"
cat > "$CTOR_SRC" <<'EOF'
var items: Array<String> = Array<String>()
fun main() r: Int {
    items.push("ok")
    println(items[0])
    return 0
}
EOF
"$SEEN_BIN" compile "$CTOR_SRC" "$TMP_DIR/ctor_inproc" --fast --backend=inprocess --no-cache > "$TMP_DIR/ctor_inproc.log" 2>&1
[ "$("$TMP_DIR/ctor_inproc")" = "ok" ]
"$SEEN_BIN" compile "$CTOR_SRC" "$TMP_DIR/ctor_tpde" --fast --backend=tpde --no-cache > "$TMP_DIR/ctor_tpde.log" 2>&1
[ "$("$TMP_DIR/ctor_tpde")" = "ok" ]

echo "=== 3. --fast --backend=tpde --timings ==="
OUT_TPDE="$TMP_DIR/hello_tpde"
LOG_TPDE="$TMP_DIR/tpde.log"
"$SEEN_BIN" compile "$SRC" "$OUT_TPDE" --fast --backend=tpde --timings --no-cache > "$LOG_TPDE" 2>&1
if [ -x "${SEEN_TPDE_LLC:-}" ] || [ -x "$REPO_ROOT/.seen/toolchains/tpde/bin/tpde-llc" ] || command -v tpde-llc >/dev/null 2>&1; then
    grep -q "\[timings\] Pass 2b (backend=tpde" "$LOG_TPDE"
fi
[ "$("$OUT_TPDE")" = "sum=5050" ]

echo "=== 4. --release --timings (binary bitcode pipeline) ==="
OUT_REL="$TMP_DIR/hello_rel"
LOG_REL="$TMP_DIR/rel.log"
"$SEEN_BIN" compile "$SRC" "$OUT_REL" --release --timings --no-cache > "$LOG_REL" 2>&1
grep -q "\[timings\] Pass 2b" "$LOG_REL"
[ "$("$OUT_REL")" = "sum=5050" ]

echo "=== 5. --emit-llvm preserves .opt.ll text IR ==="
OUT_IR="$TMP_DIR/hello_ir"
"$SEEN_BIN" compile "$SRC" "$OUT_IR" --fast --emit-llvm --no-cache > "$TMP_DIR/ir.log" 2>&1
[ -f "${OUT_IR}.module0.opt.ll" ]
grep -q "define " "${OUT_IR}.module0.opt.ll"
[ "$("$OUT_IR")" = "sum=5050" ]

echo "=== 6. --linker=lld ==="
OUT_LLD="$TMP_DIR/hello_lld"
"$SEEN_BIN" compile "$SRC" "$OUT_LLD" --fast --linker=lld --no-cache > "$TMP_DIR/lld.log" 2>&1
[ "$("$OUT_LLD")" = "sum=5050" ]

echo "=== 7. seen run (JIT bitcode path) ==="
RUN_OUT="$("$SEEN_BIN" run "$SRC" --no-cache)"
echo "$RUN_OUT" | grep -q "sum=5050"

echo "=== 8. invalid --backend rejected cleanly ==="
if "$SEEN_BIN" compile "$SRC" "$TMP_DIR/hello_bad" --backend=bogus > "$TMP_DIR/bad.log" 2>&1; then
    echo "FAIL: expected --backend=bogus to fail" >&2
    exit 1
fi
grep -q "Supported backend: llvm" "$TMP_DIR/bad.log"

echo "PASS: 0.27.0 compile speedups (bitcode, TPDE-LLVM, in-process libLLVM, --linker, --timings, JIT) verified"
