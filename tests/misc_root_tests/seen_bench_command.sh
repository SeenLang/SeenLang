#!/usr/bin/env bash
# Focused coverage for the offline `seen bench` command: bounded repeated
# runs, timing summary, scratch cleanup, help, and negative cases.
set -euo pipefail

ROOT_DIR="$(cd -P -- "${BASH_SOURCE[0]%/*}/../.." && pwd -P)"
CAPPED_ENTRY="$ROOT_DIR/scripts/run_capped_regression.sh"
SCOPE=seen-bench-command
COMPILER="${COMPILER:-$ROOT_DIR/compiler_seen/target/seen}"
if [ "${SEEN_CAPPED_REGRESSION_ACTIVE:-0}" != 1 ]; then
    exec bash "$CAPPED_ENTRY" "$SCOPE" --compiler "$COMPILER" -- bash "$0" "$@"
fi
bash "$CAPPED_ENTRY" --verify-active "$SCOPE" --compiler "$COMPILER"
COMPILER="${SEEN_CAPPED_REGRESSION_COMPILER:-$COMPILER}"
ATTESTED_SEEN="${SEEN_ATTESTED_COMPILER_RUNNER:?}"
run_compiler() { bash "$ATTESTED_SEEN" "$COMPILER" "$@"; }

TMP_DIR="$(mktemp -d "$SEEN_ARTIFACT_ROOT/bench-command.XXXXXX")"
cleanup() {
    case "$TMP_DIR" in
        "$SEEN_ARTIFACT_ROOT"/bench-command.*) rm -rf -- "$TMP_DIR" ;;
        *) echo "Refusing to remove unexpected test path: $TMP_DIR" >&2; return 1 ;;
    esac
}
trap cleanup EXIT

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

run_expect() {
    local label="$1" expected="$2" outfile="$3"
    shift 3
    local status=0
    set +e
    "$@" >"$outfile" 2>&1
    status=$?
    set -e
    if [ "$status" != "$expected" ]; then
        cat "$outfile" >&2
        fail "$label: expected exit $expected, got $status"
    fi
}

expect_contains() {
    local label="$1" needle="$2" outfile="$3"
    if ! grep -Fq -- "$needle" "$outfile"; then
        cat "$outfile" >&2
        fail "$label: expected output to contain '$needle'"
    fi
}

OK_PROGRAM="$TMP_DIR/ok.seen"
printf 'fun main() r: Int {\n    return 0\n}\n' >"$OK_PROGRAM"

FAILING_PROGRAM="$TMP_DIR/failing.seen"
printf 'fun main() r: Int {\n    return 3\n}\n' >"$FAILING_PROGRAM"

run_expect "bench help" 0 "$TMP_DIR/help.txt" run_compiler bench --help
expect_contains "bench help" "Usage: seen bench" "$TMP_DIR/help.txt"

run_expect "bench runs" 0 "$TMP_DIR/runs.txt" \
    run_compiler bench "$OK_PROGRAM" --iterations 2 --warmup 0
expect_contains "bench runs" "bench: iterations=2 warmup=0" "$TMP_DIR/runs.txt"
expect_contains "bench runs" "bench: run 1:" "$TMP_DIR/runs.txt"
expect_contains "bench runs" "bench: run 2:" "$TMP_DIR/runs.txt"
expect_contains "bench runs" "bench: min=" "$TMP_DIR/runs.txt"
expect_contains "bench runs" "bench: median=" "$TMP_DIR/runs.txt"
expect_contains "bench runs" "bench: mean=" "$TMP_DIR/runs.txt"
expect_contains "bench runs" "bench: max=" "$TMP_DIR/runs.txt"

if find "$TMP_DIR" -name 'bench-*.bin' -print -quit | grep -q .; then
    fail "bench left a scratch binary behind"
fi

run_expect "bench failing program" 2 "$TMP_DIR/failing.txt" \
    run_compiler bench "$FAILING_PROGRAM" --iterations 1 --warmup 0
expect_contains "bench failing program" "exited with code 3" "$TMP_DIR/failing.txt"

run_expect "bench invalid iterations" 1 "$TMP_DIR/iterations.txt" \
    run_compiler bench "$OK_PROGRAM" --iterations 0
expect_contains "bench invalid iterations" "[bench.001.invalid]" "$TMP_DIR/iterations.txt"

run_expect "bench invalid warmup" 1 "$TMP_DIR/warmup.txt" \
    run_compiler bench "$OK_PROGRAM" --warmup 11
expect_contains "bench invalid warmup" "[bench.001.invalid]" "$TMP_DIR/warmup.txt"

run_expect "bench unknown option" 1 "$TMP_DIR/unknown-option.txt" \
    run_compiler bench "$OK_PROGRAM" --bogus
expect_contains "bench unknown option" "unknown option" "$TMP_DIR/unknown-option.txt"

run_expect "bench missing operand" 1 "$TMP_DIR/missing.txt" run_compiler bench
expect_contains "bench missing operand" "missing a required operand" "$TMP_DIR/missing.txt"

echo 'PASS: seen bench times bounded runs, cleans scratch, and rejects bad input'
