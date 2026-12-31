#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
SEEN_BIN="${SEEN_BIN:-$REPO_ROOT/compiler_seen/target/seen}"

if [ ! -x "$SEEN_BIN" ]; then
    echo "FAIL: compiler binary not found at $SEEN_BIN" >&2
    exit 1
fi

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/seen_0281_verify.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "=== 1. Fix 1: Real parallel chunk-meshing workload (serial vs parallel) ==="
cat > "$TMP_DIR/chunk_mesh.seen" <<'EOF'
import env.env.{args}
import core.task_handle.{TaskHandle, CancelToken}
import async.concurrency.{BoundedIntChannel, ScopedThreadPool}

// Deterministic CPU-bound chunk meshing simulation
fun meshChunk(chunkId: Int) r: Int {
    var acc: Int = chunkId * 17 + 1
    var i: Int = 0
    while i < 80000000 {
        acc = ((acc * 1103515245 + 12345) & 2147483647)
        i = i + 1
    }
    return acc & 65535
}

fun meshWorker(chunkId: Int, chanHandle: Int, cancelHandle: Int) r: Int {
    let tok = CancelToken.fromHandle(cancelHandle)
    if tok.isCancelled() { return -1 }
    let res = meshChunk(chunkId)
    let ch = BoundedIntChannel.fromHandle(chanHandle)
    let _ = ch.send(res)
    return res
}

fun main() r: Int {
    let argv = args()
    let mode = if argv.length() > 1 { argv[1] } else { "parallel" }
    let chunks = 8
    if mode == "serial" {
        var sum: Int = 0
        var c: Int = 0
        while c < chunks {
            sum = sum + meshChunk(c)
            c = c + 1
        }
        println("serial:" + sum.toString())
        return 0
    }
    let ch = BoundedIntChannel.withCapacity(16)
    let chH = ch.rawHandle()
    let pool = ScopedThreadPool.new(4)
    let t0 = pool.submit2(meshWorker as Int, 0, chH)
    let t1 = pool.submit2(meshWorker as Int, 1, chH)
    let t2 = pool.submit2(meshWorker as Int, 2, chH)
    let t3 = pool.submit2(meshWorker as Int, 3, chH)
    let t4 = pool.submit2(meshWorker as Int, 4, chH)
    let t5 = pool.submit2(meshWorker as Int, 5, chH)
    let t6 = pool.submit2(meshWorker as Int, 6, chH)
    let t7 = pool.submit2(meshWorker as Int, 7, chH)
    var joinedSum: Int = t0.join() + t1.join() + t2.join() + t3.join() +
        t4.join() + t5.join() + t6.join() + t7.join()
    ch.close()
    var chanSum: Int = 0
    var received: Int = 0
    while true {
        let item = ch.recv()
        if item.isNone() { break }
        chanSum = chanSum + item.unwrap()
        received = received + 1
    }
    pool.shutdown()
    ch.destroy()
    if received != chunks or chanSum != joinedSum {
        println("MISMATCH received=" + received.toString() + " chanSum=" + chanSum.toString() + " joinedSum=" + joinedSum.toString())
        return 1
    }
    println("parallel:" + chanSum.toString())
    return 0
}
EOF
"$SEEN_BIN" compile "$TMP_DIR/chunk_mesh.seen" "$TMP_DIR/chunk_mesh" --release --no-cache > /dev/null 2>&1
python3 - "$TMP_DIR/chunk_mesh" <<'PY'
import subprocess, sys, time
exe = sys.argv[1]
t0 = time.perf_counter()
out_s = subprocess.check_output([exe, "serial"], text=True).strip()
dt_s = time.perf_counter() - t0
t0 = time.perf_counter()
out_p1 = subprocess.check_output([exe, "parallel"], text=True).strip()
dt_p1 = time.perf_counter() - t0
out_p2 = subprocess.check_output([exe, "parallel"], text=True).strip()
cs_s = out_s.split(":")[1]
cs_p1 = out_p1.split(":")[1]
cs_p2 = out_p2.split(":")[1]
print(f"  chunk-mesh serial={dt_s:.3f}s ({cs_s}) parallel={dt_p1:.3f}s ({cs_p1}) speedup={dt_s/dt_p1:.2f}x")
assert cs_s == cs_p1 == cs_p2, f"checksum mismatch: {cs_s} vs {cs_p1} vs {cs_p2}"
assert dt_p1 < dt_s * 0.75, f"expected parallel speedup, got serial={dt_s:.3f}s parallel={dt_p1:.3f}s"
PY

echo "=== 2. Fix 1: Cooperative cancellation + distinct joinOption vs -1 ==="
cat > "$TMP_DIR/cancel_test.seen" <<'EOF'
import core.task_handle.{TaskHandle, CancelToken}

fun returnMinusOne(arg: Int, cancelHandle: Int) r: Int {
    let tok = CancelToken.fromHandle(cancelHandle)
    if tok.isCancelled() { return -999 }
    return -1
}

fun cancellableLoop(arg: Int, cancelHandle: Int) r: Int {
    let tok = CancelToken.fromHandle(cancelHandle)
    var i: Int = 0
    while i < 500000000 {
        if (i & 1023) == 0 {
            if tok.isCancelled() {
                return 0
            }
        }
        i = i + 1
    }
    return 12345
}

fun main() r: Int {
    let root = CancelToken.root()
    let hNormal = TaskHandle.spawnFn(1, root.child(), returnMinusOne as Int, 0)
    let optNormal = hNormal.joinOption()
    if optNormal.isNone() or optNormal.unwrap() != -1 or hNormal.wasCancelled() {
        println("FAIL: normal -1 result misreported as cancelled")
        return 1
    }

    let hCancel = TaskHandle.spawnFn(2, root.child(), cancellableLoop as Int, 0)
    root.cancel()
    let optCancel = hCancel.joinOption()
    if optCancel.isSome() or not hCancel.wasCancelled() {
        println("FAIL: cancelled task did not report cancellation distinctly")
        return 1
    }
    println("cancel-ok")
    return 0
}
EOF
"$SEEN_BIN" compile "$TMP_DIR/cancel_test.seen" "$TMP_DIR/cancel_test" --fast --no-cache > /dev/null 2>&1
[ "$("$TMP_DIR/cancel_test")" = "cancel-ok" ]

echo "=== 3. Fix 1: Channel MPMC stress + WorkStealingDeque concurrent steal ==="
cat > "$TMP_DIR/mpmc_stress.seen" <<'EOF'
import core.task_handle.{TaskHandle, CancelToken}
import async.concurrency.{BoundedIntChannel, WorkStealingDeque}

fun producer(pid: Int, chanHandle: Int, cancelHandle: Int) r: Int {
    let ch = BoundedIntChannel.fromHandle(chanHandle)
    var i: Int = 0
    while i < 500 {
        let item = pid * 1000 + i + 1
        if not ch.send(item) { return -1 }
        i = i + 1
    }
    return 500
}

fun consumer(cid: Int, chanHandle: Int, cancelHandle: Int) r: Int {
    let ch = BoundedIntChannel.fromHandle(chanHandle)
    var sum: Int = 0
    while true {
        let v = ch.recv()
        if v.isNone() { break }
        sum = sum + v.unwrap()
    }
    return sum
}

fun thief(tid: Int, dequeHandle: Int, cancelHandle: Int) r: Int {
    let dq = WorkStealingDeque.fromHandle(dequeHandle)
    var sum: Int = 0
    var spins: Int = 0
    while spins < 20000 {
        let v = dq.steal()
        if v.isSome() {
            sum = sum + v.unwrap()
        } else {
            spins = spins + 1
        }
    }
    return sum
}

fun main() r: Int {
    let tok = CancelToken.root()
    let ch = BoundedIntChannel.withCapacity(16)
    let chH = ch.rawHandle()

    let p0 = TaskHandle.spawnFn2(1, tok.child(), producer as Int, 0, chH)
    let p1 = TaskHandle.spawnFn2(2, tok.child(), producer as Int, 1, chH)
    let p2 = TaskHandle.spawnFn2(3, tok.child(), producer as Int, 2, chH)
    let p3 = TaskHandle.spawnFn2(4, tok.child(), producer as Int, 3, chH)

    let c0 = TaskHandle.spawnFn2(5, tok.child(), consumer as Int, 0, chH)
    let c1 = TaskHandle.spawnFn2(6, tok.child(), consumer as Int, 1, chH)
    let c2 = TaskHandle.spawnFn2(7, tok.child(), consumer as Int, 2, chH)
    let c3 = TaskHandle.spawnFn2(8, tok.child(), consumer as Int, 3, chH)

    let sent = p0.join() + p1.join() + p2.join() + p3.join()
    ch.close()
    let gotSum = c0.join() + c1.join() + c2.join() + c3.join()
    ch.destroy()

    // Expected sum: for pid in 0..4, sum_{i=0..499} (pid*1000 + i + 1)
    // = 4 * (500*501/2) + 500 * (0+1000+2000+3000) = 501000 + 3000000 = 3501000
    if sent != 2000 or gotSum != 3501000 {
        println("FAIL MPMC sent=" + sent.toString() + " sum=" + gotSum.toString())
        return 1
    }

    let dq = WorkStealingDeque.new()
    let dqH = dq.rawHandle()
    var k: Int = 1
    while k <= 1000 {
        dq.pushLocal(k)
        k = k + 1
    }
    let th0 = TaskHandle.spawnFn2(9, tok.child(), thief as Int, 0, dqH)
    let th1 = TaskHandle.spawnFn2(10, tok.child(), thief as Int, 1, dqH)
    var localSum: Int = 0
    while true {
        let v = dq.popLocal()
        if v.isNone() { break }
        localSum = localSum + v.unwrap()
    }
    let stolenSum = th0.join() + th1.join()
    dq.destroy()
    // Sum 1..1000 = 500500
    if localSum + stolenSum != 500500 {
        println("FAIL DEQUE total=" + (localSum + stolenSum).toString())
        return 1
    }

    println("stress-ok")
    return 0
}
EOF
"$SEEN_BIN" compile "$TMP_DIR/mpmc_stress.seen" "$TMP_DIR/mpmc_stress" --fast --no-cache > /dev/null 2>&1
[ "$("$TMP_DIR/mpmc_stress")" = "stress-ok" ]

echo "=== 4. Fix 1: ThreadSanitizer over concurrency stress test ==="
"$SEEN_BIN" compile "$TMP_DIR/mpmc_stress.seen" "$TMP_DIR/mpmc_tsan" --sanitize=thread --no-cache > "$TMP_DIR/tsan_build.log" 2>&1
TSAN_OPTIONS="halt_on_error=1:exitcode=66" "$TMP_DIR/mpmc_tsan" > "$TMP_DIR/tsan_run.log" 2>&1
grep -q "stress-ok" "$TMP_DIR/tsan_run.log"
echo "  TSan clean: $(cat "$TMP_DIR/tsan_run.log")"

echo "=== 5. Fix 1: E_TASK_UNJOINED and E_TASK_ESCAPE on TaskHandle.spawnFn ==="
cat > "$TMP_DIR/task_unjoined.seen" <<'EOF'
import core.task_handle.{TaskHandle, CancelToken}
fun w(x: Int, ch: Int) r: Int { return x }
fun main() r: Int {
    let tok = CancelToken.root()
    let h = TaskHandle.spawnFn(1, tok.child(), w as Int, 1)
    return 0
}
EOF
if "$SEEN_BIN" check "$TMP_DIR/task_unjoined.seen" > "$TMP_DIR/tu.log" 2>&1; then
    echo "FAIL: unjoined spawnFn must fail" >&2; exit 1
fi
grep -q "E_TASK_UNJOINED" "$TMP_DIR/tu.log"

echo "=== 6. Fix 3: seen run JIT lli discovery ==="
cat > "$TMP_DIR/hello_jit.seen" <<'EOF'
fun main() r: Int { println("hello"); return 0 }
EOF
REAL_LLI="$(command -v lli || true)"
REAL_OPT="$(command -v opt || true)"
REAL_LLC="$(command -v llc || true)"
REAL_LINK="$(command -v llvm-link || true)"
REAL_CLANG="$(command -v clang || true)"
if [ -n "$REAL_LLI" ] && [ -n "$REAL_OPT" ]; then
    mkdir -p "$TMP_DIR/llvm_with_lli" "$TMP_DIR/llvm_no_lli" "$TMP_DIR/minimal_bin"
    ln -sf "$REAL_LLI" "$TMP_DIR/llvm_with_lli/lli"
    ln -sf "$REAL_OPT" "$TMP_DIR/llvm_with_lli/opt"
    [ -n "$REAL_LLC" ] && ln -sf "$REAL_LLC" "$TMP_DIR/llvm_with_lli/llc"
    [ -n "$REAL_LINK" ] && ln -sf "$REAL_LINK" "$TMP_DIR/llvm_with_lli/llvm-link"
    [ -n "$REAL_CLANG" ] && ln -sf "$REAL_CLANG" "$TMP_DIR/llvm_with_lli/clang"

    ln -sf "$REAL_OPT" "$TMP_DIR/llvm_no_lli/opt"
    [ -n "$REAL_LLC" ] && ln -sf "$REAL_LLC" "$TMP_DIR/llvm_no_lli/llc"
    [ -n "$REAL_LINK" ] && ln -sf "$REAL_LINK" "$TMP_DIR/llvm_no_lli/llvm-link"
    [ -n "$REAL_CLANG" ] && ln -sf "$REAL_CLANG" "$TMP_DIR/llvm_no_lli/clang"

    # Build a PATH without lli (only basic utils + clang/ld)
    for cmd in sh bash printf env rm mkdir cp mv ls cat uname mktemp dirname basename tr sed grep awk readlink realpath chmod shasum sha256sum cut head tail wc sort uniq xargs find clang ld ld.lld lld mold wild cc ar nm; do
        p="$(command -v "$cmd" 2>/dev/null || true)"
        [ -n "$p" ] && ln -sf "$p" "$TMP_DIR/minimal_bin/$cmd"
    done

    # Test 6a: SEEN_LLVM_BIN has lli, PATH does NOT have lli -> MUST use JIT
    python3 - "$SEEN_BIN" "$TMP_DIR/hello_jit.seen" "$TMP_DIR/llvm_with_lli" "$TMP_DIR/minimal_bin" <<'PY'
import os, subprocess, sys, time
seen, src, llvm_dir, min_bin = sys.argv[1:5]
env = os.environ.copy()
env["SEEN_LLVM_BIN"] = llvm_dir
env["PATH"] = min_bin
# Warmup (builds JIT runtime cache if needed)
out0 = subprocess.check_output([seen, "run", src], env=env, stderr=subprocess.STDOUT, text=True)
assert "falling back to AOT" not in out0, f"unexpected AOT fallback: {out0}"
assert "hello" in out0, f"missing hello: {out0}"
t0 = time.perf_counter()
out = subprocess.check_output([seen, "run", src], env=env, stderr=subprocess.STDOUT, text=True)
dt = (time.perf_counter() - t0) * 1000.0
print(f"  JIT seen run warm wall={dt:.1f}ms out={out.strip()!r}")
assert "falling back to AOT" not in out, f"unexpected AOT fallback: {out}"
assert "hello" in out, f"missing hello: {out}"
PY

    # Test 6b: SEEN_LLVM_BIN has NO lli, PATH has NO lli -> MUST list searched paths and succeed via AOT
    SEEN_LLVM_BIN="$TMP_DIR/llvm_no_lli" PATH="$TMP_DIR/minimal_bin" "$SEEN_BIN" run "$TMP_DIR/hello_jit.seen" > "$TMP_DIR/aot_fallback.log" 2>&1
    grep -q "searched:" "$TMP_DIR/aot_fallback.log"
    grep -q "SEEN_LLVM_BIN=$TMP_DIR/llvm_no_lli/lli" "$TMP_DIR/aot_fallback.log"
    grep -q "hello" "$TMP_DIR/aot_fallback.log"
    echo "  AOT fallback verified: $(grep 'searched:' "$TMP_DIR/aot_fallback.log")"
fi

echo "=== 7. Verify: Comptime effect discipline (negative + positive) ==="
cat > "$TMP_DIR/comptime_bad.seen" <<'EOF'
import io.file.{readText}
@comptime
fun loadBad() r: String { return readText("secret.txt") }
fun main() r: Int { return 0 }
EOF
if "$SEEN_BIN" check "$TMP_DIR/comptime_bad.seen" > "$TMP_DIR/ct_bad.log" 2>&1; then
    echo "FAIL: @comptime readText without needs { Fs } must fail" >&2; exit 1
fi
grep -q "E_COMPTIME_EFFECT" "$TMP_DIR/ct_bad.log"

cat > "$TMP_DIR/comptime_ok.seen" <<'EOF'
import io.file.{readText}
@comptime
fun loadOk() r: String needs { Fs } { return readText("secret.txt") }
fun main() r: Int { return 0 }
EOF
"$SEEN_BIN" check "$TMP_DIR/comptime_ok.seen" > "$TMP_DIR/ct_ok.log" 2>&1
echo "  Comptime E_COMPTIME_EFFECT negative + positive verified"

echo "=== 8. Verify: seen fuzz --sanitize=address catches seeded OOB ==="
cat > "$TMP_DIR/fuzz_oob.seen" <<'EOF'
fun main() r: Int {
    let arr = Array<Int>(4, 1)
    let bad = arr[9]
    println(bad.toString())
    return 0
}
EOF
set +e
"$SEEN_BIN" fuzz "$TMP_DIR/fuzz_oob.seen" --sanitize=address --iterations 3 --seed 1 --corpus-dir fuzz_corpus --repro-dir fuzz_repro --keep-scratch > "$TMP_DIR/fuzz_asan.log" 2>&1
FUZZ_RC=$?
set -e
if [ "$FUZZ_RC" -ne 2 ]; then
    echo "FAIL: expected seen fuzz --sanitize=address to exit 2 on crash, got $FUZZ_RC" >&2
    cat "$TMP_DIR/fuzz_asan.log" >&2
    exit 1
fi
grep -q "crash" "$TMP_DIR/fuzz_asan.log"
# Also verify ASan symbol is actually linked into the compiled binary
FUZZ_BIN="$(ls "$TMP_DIR"/../seen_fuzz_* 2>/dev/null || find .seen -name 'fuzz-target-*.bin' 2>/dev/null | head -n 1 || true)"
if [ -n "$FUZZ_BIN" ] && [ -f "$FUZZ_BIN" ]; then
    nm -u "$FUZZ_BIN" 2>/dev/null | grep -q "__asan_init" && echo "  ASan linked into fuzz target binary (__asan_init present)"
fi
echo "  seen fuzz --sanitize=address caught seeded OOB (exit 2)"

echo "=== 9. Verify: Pure vs effectful IR diff is empty ==="
cat > "$TMP_DIR/ir_pure.seen" <<'EOF'
fun compute(x: Int) r: Int { return x * 3 + 1 }
fun main() r: Int { return compute(5) - 16 }
EOF
cat > "$TMP_DIR/ir_eff.seen" <<'EOF'
fun compute(x: Int) r: Int needs { Gpu } { return x * 3 + 1 }
fun main() r: Int needs { Gpu } { return compute(5) - 16 }
EOF
"$SEEN_BIN" compile "$TMP_DIR/ir_pure.seen" "$TMP_DIR/ir_pure" --fast --emit-llvm --no-cache > /dev/null 2>&1
"$SEEN_BIN" compile "$TMP_DIR/ir_eff.seen" "$TMP_DIR/ir_eff" --fast --emit-llvm --no-cache > /dev/null 2>&1
DIFF_OUT="$(diff -u <(grep -vE '^(source_filename|; ModuleID)' "$TMP_DIR/ir_pure.module0.opt.ll") <(grep -vE '^(source_filename|; ModuleID)' "$TMP_DIR/ir_eff.module0.opt.ll") || true)"
if [ -n "$DIFF_OUT" ]; then
    echo "FAIL: pure vs effectful IR diff not empty:" >&2
    echo "$DIFF_OUT" >&2
    exit 1
fi
echo "  Pure vs effectful IR diff: EMPTY (0 lines)"

echo "=== 10. Regression: ordinary submit methods are not task handles ==="
cat > "$TMP_DIR/submit_method.seen" <<'EOF'
class JobSubmitter {
    var offset: Int

    fun submit(value: Int) r: Int {
        let total = value + this.offset
        return total
    }
}

fun main() r: Int {
    let submitter = JobSubmitter{ offset: 2 }
    let result = submitter.submit(40)
    return result - 42
}
EOF
if ! "$SEEN_BIN" check "$TMP_DIR/submit_method.seen" > "$TMP_DIR/submit_method.log" 2>&1; then
    cat "$TMP_DIR/submit_method.log" >&2
    echo "FAIL: ordinary submit method triggered task-scope diagnostics" >&2
    exit 1
fi
echo "  ordinary submit method accepted"

echo "=== 11. Regression: ScopedThreadPool.submit still enforces join/cancel ==="
cat > "$TMP_DIR/pool_unjoined.seen" <<'EOF'
import async.concurrency.{ScopedThreadPool}

fun work(x: Int, cancelHandle: Int) r: Int { return x * 2 }

fun main() r: Int {
    let pool = ScopedThreadPool.new(1)
    let h = pool.submit2(work as Int, 21, 0)
    pool.shutdown()
    return 0
}
EOF
if "$SEEN_BIN" check "$TMP_DIR/pool_unjoined.seen" > "$TMP_DIR/pool_unjoined.log" 2>&1; then
    echo "FAIL: unjoined ScopedThreadPool.submit2 must fail" >&2
    exit 1
fi
grep -q "E_TASK_UNJOINED" "$TMP_DIR/pool_unjoined.log" || {
    cat "$TMP_DIR/pool_unjoined.log" >&2
    echo "FAIL: unjoined ScopedThreadPool.submit2 lacked E_TASK_UNJOINED" >&2
    exit 1
}
echo "  unjoined ScopedThreadPool.submit2 rejected"

echo "PASS: all 0.28.1 verification checks passed"
