#!/usr/bin/env bash
# Focused coverage for the offline coverage-guided `seen fuzz` command:
# built-in edge instrumentation, --corpus-dir growth, crash repro saving,
# seeded determinism, help, and negative cases.
set -euo pipefail

ROOT_DIR="$(cd -P -- "${BASH_SOURCE[0]%/*}/../.." && pwd -P)"
CAPPED_ENTRY="$ROOT_DIR/scripts/run_capped_regression.sh"
SCOPE=seen-fuzz-command
COMPILER="${COMPILER:-$ROOT_DIR/compiler_seen/target/seen}"
if [ "${SEEN_CAPPED_REGRESSION_ACTIVE:-0}" != 1 ]; then
    exec bash "$CAPPED_ENTRY" "$SCOPE" --compiler "$COMPILER" -- bash "$0" "$@"
fi
bash "$CAPPED_ENTRY" --verify-active "$SCOPE" --compiler "$COMPILER"
COMPILER="${SEEN_CAPPED_REGRESSION_COMPILER:-$COMPILER}"
ATTESTED_SEEN="${SEEN_ATTESTED_COMPILER_RUNNER:?}"
run_compiler() { bash "$ATTESTED_SEEN" "$COMPILER" "$@"; }

TMP_DIR="$(mktemp -d "$SEEN_ARTIFACT_ROOT/fuzz-command.XXXXXX")"
cleanup() {
    case "$TMP_DIR" in
        "$SEEN_ARTIFACT_ROOT"/fuzz-command.*) rm -rf -- "$TMP_DIR" ;;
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

OK_TARGET="$TMP_DIR/ok_target.seen"
cat >"$OK_TARGET" <<'EOF'
fun main() r: Int {
    let value = 1 + 2
    if value == 3 {
        return 0
    }
    return 1
}
EOF

COV_CRASH_TARGET="$TMP_DIR/cov_crash_target.seen"
cat >"$COV_CRASH_TARGET" <<'EOF'
import env.env.{args}
import io.file.{readText}

fun main() r: Int {
    let argv = args()
    if argv.length() < 2 { return 0 }
    let data = readText(argv[1])
    if data.length() == 0 { return 0 }
    let first = data.byteAt(0)
    if first >= 65 and first <= 90 {
        if data.length() >= 2 {
            abort("fuzz-target-crash")
        }
        return 0
    }
    if first >= 48 and first <= 57 {
        return 0
    }
    return 0
}
EOF

run_expect "fuzz help" 0 "$TMP_DIR/help.txt" run_compiler fuzz --help
expect_contains "fuzz help" "Usage: seen fuzz" "$TMP_DIR/help.txt"
expect_contains "fuzz help" "--corpus-dir" "$TMP_DIR/help.txt"

run_expect "fuzz bounded run" 0 "$TMP_DIR/first.txt" \
    run_compiler fuzz "$OK_TARGET" --seed 7 --iterations 3 --max-bytes 128 \
    --corpus-dir fuzz/corpus-a
expect_contains "fuzz bounded run" "fuzz: seed=7 iterations=3 max-bytes=128" \
    "$TMP_DIR/first.txt"
expect_contains "fuzz bounded run" "3 iteration(s) completed, 0 crash(es)" \
    "$TMP_DIR/first.txt"
expect_contains "fuzz bounded run" "edge(s) covered" "$TMP_DIR/first.txt"

run_expect "fuzz repeat determinism" 0 "$TMP_DIR/second.txt" \
    run_compiler fuzz "$OK_TARGET" --seed 7 --iterations 3 --max-bytes 128 \
    --corpus-dir fuzz/corpus-b
grep '^fuzz: 3 iteration' "$TMP_DIR/first.txt" >"$TMP_DIR/first-summary.txt"
grep '^fuzz: 3 iteration' "$TMP_DIR/second.txt" >"$TMP_DIR/second-summary.txt"
if ! diff -u "$TMP_DIR/first-summary.txt" "$TMP_DIR/second-summary.txt" \
    >"$TMP_DIR/repeat.diff"; then
    cat "$TMP_DIR/repeat.diff" >&2
    fail "same seed produced different coverage/crash summaries"
fi

run_expect "fuzz coverage-guided corpus growth and crash repro" 2 "$TMP_DIR/crash.txt" \
    run_compiler fuzz "$COV_CRASH_TARGET" --seed 11 --iterations 64 --max-bytes 64 \
    --corpus-dir fuzz/cov-corpus --repro-dir fuzz/cov-repro
expect_contains "fuzz crash repro saved" "crash (exit" "$TMP_DIR/crash.txt"
expect_contains "fuzz crash edges" "edge(s) covered" "$TMP_DIR/crash.txt"

CORPUS_COUNT=$(find "$SEEN_ARTIFACT_ROOT" -path '*/fuzz/cov-corpus/*.input' -type f | wc -l)
REPRO_COUNT=$(find "$SEEN_ARTIFACT_ROOT" -path '*/fuzz/cov-repro/*.input' -type f | wc -l)
if [ "$CORPUS_COUNT" -lt 2 ]; then
    cat "$TMP_DIR/crash.txt" >&2
    fail "expected coverage-guided corpus growth (>= 2 entries), got $CORPUS_COUNT"
fi
if [ "$REPRO_COUNT" -lt 1 ]; then
    cat "$TMP_DIR/crash.txt" >&2
    fail "expected at least 1 saved crash reproducer, got $REPRO_COUNT"
fi

run_expect "fuzz invalid seed" 1 "$TMP_DIR/seed-invalid.txt" \
    run_compiler fuzz "$OK_TARGET" --seed 0
expect_contains "fuzz invalid seed" "[fuzz.001.invalid]" "$TMP_DIR/seed-invalid.txt"

run_expect "fuzz invalid iterations" 1 "$TMP_DIR/iterations-invalid.txt" \
    run_compiler fuzz "$OK_TARGET" --iterations 10001
expect_contains "fuzz invalid iterations" "[fuzz.001.invalid]" "$TMP_DIR/iterations-invalid.txt"

run_expect "fuzz invalid max-bytes" 1 "$TMP_DIR/max-bytes-invalid.txt" \
    run_compiler fuzz "$OK_TARGET" --max-bytes 10
expect_contains "fuzz invalid max-bytes" "[fuzz.001.invalid]" "$TMP_DIR/max-bytes-invalid.txt"

run_expect "fuzz absolute corpus dir" 1 "$TMP_DIR/corpus-absolute.txt" \
    run_compiler fuzz "$OK_TARGET" --corpus-dir /tmp/seen-fuzz-corpus
expect_contains "fuzz absolute corpus dir" "[fuzz.001.invalid]" \
    "$TMP_DIR/corpus-absolute.txt"

run_expect "fuzz escaping corpus dir" 1 "$TMP_DIR/corpus-escape.txt" \
    run_compiler fuzz "$OK_TARGET" --corpus-dir ../escape
expect_contains "fuzz escaping corpus dir" "[fuzz.001.invalid]" \
    "$TMP_DIR/corpus-escape.txt"

run_expect "fuzz absolute repro dir" 1 "$TMP_DIR/repro-absolute.txt" \
    run_compiler fuzz "$OK_TARGET" --repro-dir /tmp/seen-fuzz-repro
expect_contains "fuzz absolute repro dir" "[fuzz.001.invalid]" \
    "$TMP_DIR/repro-absolute.txt"

run_expect "fuzz escaping repro dir" 1 "$TMP_DIR/repro-escape.txt" \
    run_compiler fuzz "$OK_TARGET" --repro-dir ../escape
expect_contains "fuzz escaping repro dir" "[fuzz.001.invalid]" \
    "$TMP_DIR/repro-escape.txt"

run_expect "fuzz unreadable seed" 1 "$TMP_DIR/unreadable.txt" \
    run_compiler fuzz "$TMP_DIR/does-not-exist.seen"
expect_contains "fuzz unreadable seed" "[fuzz.002.unreadable]" \
    "$TMP_DIR/unreadable.txt"

run_expect "fuzz unknown option" 1 "$TMP_DIR/unknown-option.txt" \
    run_compiler fuzz "$OK_TARGET" --bogus
expect_contains "fuzz unknown option" "unknown option" "$TMP_DIR/unknown-option.txt"

run_expect "fuzz missing operand" 1 "$TMP_DIR/missing.txt" run_compiler fuzz
expect_contains "fuzz missing operand" "missing a required operand" \
    "$TMP_DIR/missing.txt"

echo "PASS: seen fuzz is coverage-guided (corpus=$CORPUS_COUNT, repros=$REPRO_COUNT), seeded, bounded, and rejects bad input"
