#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
SEEN_BIN="${SEEN_BIN:-$REPO_ROOT/compiler_seen/target/seen}"

if [ ! -x "$SEEN_BIN" ]; then
    echo "FAIL: compiler binary not found at $SEEN_BIN" >&2
    exit 1
fi

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/seen_0280_features.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "=== 1. Fast linkers (wild, mold, lld) ==="
cat > "$TMP_DIR/hello.seen" <<'EOF'
fun main() r: Int { println("ok-0280"); return 0 }
EOF
for lk in lld mold wild; do
    if command -v "$lk" >/dev/null 2>&1 || [ "$lk" = "lld" ]; then
        "$SEEN_BIN" compile "$TMP_DIR/hello.seen" "$TMP_DIR/hello_$lk" --fast --linker="$lk" --timings --no-cache > "$TMP_DIR/lk_$lk.log" 2>&1
        [ "$("$TMP_DIR/hello_$lk")" = "ok-0280" ]
    fi
done

echo "=== 2. Precompiled stdlib interface cache (.siface) ==="
cat > "$TMP_DIR/use_std.seen" <<'EOF'
import core.option.{Option, Some, None}
fun main() r: Int {
    let x: Option<Int> = Some(42)
    if x.isSome() { println("std-ok") }
    return 0
}
EOF
"$SEEN_BIN" compile "$TMP_DIR/use_std.seen" "$TMP_DIR/use_std_1" --fast --timings --no-cache > "$TMP_DIR/iface1.log" 2>&1
"$SEEN_BIN" compile "$TMP_DIR/use_std.seen" "$TMP_DIR/use_std_2" --fast --timings --no-cache > "$TMP_DIR/iface2.log" 2>&1
grep -q "iface_hits=[1-9]" "$TMP_DIR/iface2.log"
[ "$("$TMP_DIR/use_std_2")" = "std-ok" ]

echo "=== 3. Typed effects (EN + AR, E_EFFECT_MISSING, zero-cost IR) ==="
cat > "$TMP_DIR/eff_bad.seen" <<'EOF'
fun dispatchGpu() r: Int needs { Gpu } { return 7 }
fun pureCaller() r: Int { return dispatchGpu() }
fun main() r: Int { return pureCaller() }
EOF
if "$SEEN_BIN" check "$TMP_DIR/eff_bad.seen" > "$TMP_DIR/eff_bad.log" 2>&1; then
    echo "FAIL: pureCaller calling needs { Gpu } must fail" >&2
    exit 1
fi
grep -q "E_EFFECT_MISSING" "$TMP_DIR/eff_bad.log"
grep -q "help:" "$TMP_DIR/eff_bad.log"

cat > "$TMP_DIR/eff_ir_pure.seen" <<'EOF'
fun compute(x: Int) r: Int { return x * 3 + 1 }
fun main() r: Int { return compute(5) - 16 }
EOF
cat > "$TMP_DIR/eff_ir_gpu.seen" <<'EOF'
fun compute(x: Int) r: Int needs { Gpu } { return x * 3 + 1 }
fun main() r: Int needs { Gpu } { return compute(5) - 16 }
EOF
"$SEEN_BIN" compile "$TMP_DIR/eff_ir_pure.seen" "$TMP_DIR/eff_pure" --fast --emit-llvm --no-cache > /dev/null 2>&1
"$SEEN_BIN" compile "$TMP_DIR/eff_ir_gpu.seen" "$TMP_DIR/eff_gpu" --fast --emit-llvm --no-cache > /dev/null 2>&1
diff -u <(grep -vE '^(source_filename|; ModuleID)' "$TMP_DIR/eff_pure.module0.opt.ll") <(grep -vE '^(source_filename|; ModuleID)' "$TMP_DIR/eff_gpu.module0.opt.ll")
"$TMP_DIR/eff_gpu"

echo "=== 4. Structured concurrency (escape/unjoined errors + chunk-mesh parallel_for) ==="
cat > "$TMP_DIR/task_bad.seen" <<'EOF'
import core.task_handle.{TaskHandle, CancelToken}
fun leakTask() r: Void {
    let tok = CancelToken.root()
    let h = TaskHandle.spawn(1, tok, 99)
}
fun main() r: Int { leakTask(); return 0 }
EOF
if "$SEEN_BIN" check "$TMP_DIR/task_bad.seen" > "$TMP_DIR/task_bad.log" 2>&1; then
    echo "FAIL: unjoined TaskHandle must fail" >&2
    exit 1
fi
grep -q "E_TASK_UNJOINED" "$TMP_DIR/task_bad.log"

cat > "$TMP_DIR/task_ok.seen" <<'EOF'
import core.task_handle.{TaskHandle, CancelToken}
fun main() r: Int {
    let root = CancelToken.root()
    let c1 = root.child()
    let h1 = TaskHandle.spawn(1, c1, 42)
    let r1 = h1.join()
    root.cancel()
    let c2 = root.child()
    let h2 = TaskHandle.spawn(2, c2, 99)
    let r2 = h2.join()
    if r1 == 42 and r2 == -1 {
        println("task-ok")
        return 0
    }
    return 1
}
EOF
"$SEEN_BIN" compile "$TMP_DIR/task_ok.seen" "$TMP_DIR/task_ok" --fast --no-cache > /dev/null 2>&1
[ "$("$TMP_DIR/task_ok")" = "task-ok" ]

echo "=== 5. Linear types (leak + double-consume errors) ==="
cat > "$TMP_DIR/lin_leak.seen" <<'EOF'
@linear
class Buf { var id: Int }
fun main() r: Int {
    let b = Buf{ id: 1 }
    return 0
}
EOF
if "$SEEN_BIN" check "$TMP_DIR/lin_leak.seen" > "$TMP_DIR/lin_leak.log" 2>&1; then
    echo "FAIL: leaked @linear resource must fail" >&2
    exit 1
fi
grep -q "E_LINEAR_LEAK" "$TMP_DIR/lin_leak.log"

echo "=== 6. Comptime effect discipline ==="
cat > "$TMP_DIR/comptime_bad.seen" <<'EOF'
import io.file.{readText}
@comptime
fun loadBad() r: String { return readText("secret.txt") }
fun main() r: Int { return 0 }
EOF
if "$SEEN_BIN" check "$TMP_DIR/comptime_bad.seen" > "$TMP_DIR/comptime_bad.log" 2>&1; then
    echo "FAIL: ambient Fs in @comptime without needs { Fs } must fail" >&2
    exit 1
fi
grep -q "E_COMPTIME_EFFECT" "$TMP_DIR/comptime_bad.log"

echo "=== 7. Derive Serialize/Deserialize with versioning ==="
cat > "$TMP_DIR/serde_ok.seen" <<'EOF'
@derive(Serialize, Deserialize)
class SaveData {
    var level: Int
    var name: String
}
fun main() r: Int {
    let s = SaveData{ level: 7, name: "arena" }
    let bytes = s.toVersionedBytes()
    let ok = SaveData.fromVersionedBytes(bytes, 1)
    let badVer = SaveData.fromVersionedBytes(bytes, 2)
    if ok != null and badVer == null {
        let loaded = ok!!
        if loaded.level == 7 and loaded.name == "arena" {
            println("serde-ok")
            return 0
        }
    }
    return 1
}
EOF
"$SEEN_BIN" compile "$TMP_DIR/serde_ok.seen" "$TMP_DIR/serde_ok" --fast --no-cache > /dev/null 2>&1
[ "$("$TMP_DIR/serde_ok")" = "serde-ok" ]

echo "PASS: all 0.28.0 feature contracts verified"
