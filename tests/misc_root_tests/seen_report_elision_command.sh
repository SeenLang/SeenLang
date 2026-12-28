#!/usr/bin/env bash
# Focused coverage for `seen compile --report-elision` and bounds-trap preservation.
set -euo pipefail

ROOT_DIR="$(cd -P -- "${BASH_SOURCE[0]%/*}/../.." && pwd -P)"
CAPPED_ENTRY="$ROOT_DIR/scripts/run_capped_regression.sh"
SCOPE=seen-report-elision-command
COMPILER="${COMPILER:-$ROOT_DIR/compiler_seen/target/seen}"
if [ "${SEEN_CAPPED_REGRESSION_ACTIVE:-0}" != 1 ]; then
    exec bash "$CAPPED_ENTRY" "$SCOPE" --compiler "$COMPILER" -- bash "$0" "$@"
fi
bash "$CAPPED_ENTRY" --verify-active "$SCOPE" --compiler "$COMPILER"
COMPILER="${SEEN_CAPPED_REGRESSION_COMPILER:-$COMPILER}"
ATTESTED_SEEN="${SEEN_ATTESTED_COMPILER_RUNNER:?}"
run_compiler() { bash "$ATTESTED_SEEN" "$COMPILER" "$@"; }

TMP_DIR="$(mktemp -d "$SEEN_ARTIFACT_ROOT/report-elision.XXXXXX")"
cleanup() {
    case "$TMP_DIR" in
        "$SEEN_ARTIFACT_ROOT"/report-elision.*) rm -rf -- "$TMP_DIR" ;;
        *) echo "Refusing to remove unexpected test path: $TMP_DIR" >&2; return 1 ;;
    esac
}
trap cleanup EXIT

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

SRC="$TMP_DIR/elision_probe.seen"
cat >"$SRC" <<'EOF'
fun sumProven(arr: Array<Int>) r: Int {
    var total = 0
    for i in 0..arr.length() {
        total = total + arr[i]
    }
    return total
}

fun readDynamic(arr: Array<Int>, idx: Int) r: Int {
    return arr[idx]
}

fun main() r: Int {
    let arr = [10, 20, 30, 40]
    let s = sumProven(arr)
    let v = readDynamic(arr, 2)
    if s == 100 and v == 30 { return 0 }
    return 1
}
EOF

BIN="$TMP_DIR/elision_probe"
run_compiler compile "$SRC" "$BIN" --report-elision >"$TMP_DIR/report.txt" 2>&1 || {
    cat "$TMP_DIR/report.txt" >&2
    fail "compile --report-elision failed"
}
grep -Fq "bounds-report " "$TMP_DIR/report.txt" || { cat "$TMP_DIR/report.txt" >&2; fail "missing bounds-report summary"; }
grep -Fq "canonical-zero-to-stable-length" "$TMP_DIR/report.txt" || { cat "$TMP_DIR/report.txt" >&2; fail "expected canonical-zero-to-stable-length elision proof"; }
grep -Fq "runtime-length-check" "$TMP_DIR/report.txt" || { cat "$TMP_DIR/report.txt" >&2; fail "expected retained runtime-length-check for dynamic index"; }

"$BIN" || fail "compiled elision_probe exited non-zero"

# Verify out-of-bounds access still traps (exit 134) even with --report-elision.
OOB_SRC="$TMP_DIR/oob_probe.seen"
cat >"$OOB_SRC" <<'EOF'
fun readAt(arr: Array<Int>, idx: Int) r: Int {
    return arr[idx]
}
fun main() r: Int {
    let arr = [1, 2, 3]
    return readAt(arr, 5)
}
EOF
OOB_BIN="$TMP_DIR/oob_probe"
run_compiler compile "$OOB_SRC" "$OOB_BIN" --report-elision >"$TMP_DIR/oob-report.txt" 2>&1 || fail "oob compile failed"
set +e
"$OOB_BIN" >/dev/null 2>&1
OOB_RC=$?
set -e
[ "$OOB_RC" -eq 134 ] || fail "expected bounds trap exit 134, got $OOB_RC"

echo "PASS: seen compile --report-elision proves elided & retained accesses while preserving exit-134 bounds trap"
