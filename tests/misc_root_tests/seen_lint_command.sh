#!/usr/bin/env bash
# Focused coverage for the offline `seen lint` command: stable rule codes,
# exit codes, bounded findings, help, and negative cases.
set -euo pipefail

ROOT_DIR="$(cd -P -- "${BASH_SOURCE[0]%/*}/../.." && pwd -P)"
CAPPED_ENTRY="$ROOT_DIR/scripts/run_capped_regression.sh"
SCOPE=seen-lint-command
COMPILER="${COMPILER:-$ROOT_DIR/compiler_seen/target/seen}"
if [ "${SEEN_CAPPED_REGRESSION_ACTIVE:-0}" != 1 ]; then
    exec bash "$CAPPED_ENTRY" "$SCOPE" --compiler "$COMPILER" -- bash "$0" "$@"
fi
bash "$CAPPED_ENTRY" --verify-active "$SCOPE" --compiler "$COMPILER"
COMPILER="${SEEN_CAPPED_REGRESSION_COMPILER:-$COMPILER}"
ATTESTED_SEEN="${SEEN_ATTESTED_COMPILER_RUNNER:?}"
run_compiler() { bash "$ATTESTED_SEEN" "$COMPILER" "$@"; }

TMP_DIR="$(mktemp -d "$SEEN_ARTIFACT_ROOT/lint-command.XXXXXX")"
cleanup() {
    case "$TMP_DIR" in
        "$SEEN_ARTIFACT_ROOT"/lint-command.*) rm -rf -- "$TMP_DIR" ;;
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

DIRTY="$TMP_DIR/dirty.seen"
printf 'fun main() r: Int {\n\treturn 0 \n// TODO: revisit\n}' >"$DIRTY"

CLEAN="$TMP_DIR/clean.seen"
printf 'fun main() r: Int {\n    return 0\n}\n' >"$CLEAN"

BROKEN="$TMP_DIR/broken.seen"
printf 'fun main( r: Int { return 0 }\n' >"$BROKEN"

run_expect "lint help" 0 "$TMP_DIR/help.txt" run_compiler lint --help
expect_contains "lint help" "Usage: seen lint" "$TMP_DIR/help.txt"

run_expect "lint rules dirty" 2 "$TMP_DIR/dirty.txt" \
    run_compiler lint --rules-only "$DIRTY"
expect_contains "lint rules dirty" "lint.001.trailing-whitespace" "$TMP_DIR/dirty.txt"
expect_contains "lint rules dirty" "lint.002.tab-indent" "$TMP_DIR/dirty.txt"
expect_contains "lint rules dirty" "lint.003.missing-final-newline" "$TMP_DIR/dirty.txt"
expect_contains "lint rules dirty" "lint.005.todo-marker" "$TMP_DIR/dirty.txt"
expect_contains "lint rules dirty" "$DIRTY:2:1" "$TMP_DIR/dirty.txt"

run_expect "lint rules clean" 0 "$TMP_DIR/clean.txt" \
    run_compiler lint --rules-only "$CLEAN"
expect_contains "lint rules clean" "0 finding(s)" "$TMP_DIR/clean.txt"

run_expect "lint bounded findings" 2 "$TMP_DIR/bounded.txt" \
    run_compiler lint --rules-only --max-findings 1 "$DIRTY"
expect_contains "lint bounded findings" "rule findings truncated at 1" \
    "$TMP_DIR/bounded.txt"

run_expect "lint frontend error" 1 "$TMP_DIR/broken.txt" run_compiler lint "$BROKEN"
expect_contains "lint frontend error" "lint: " "$TMP_DIR/broken.txt"

run_expect "lint unreadable" 1 "$TMP_DIR/unreadable.txt" \
    run_compiler lint --rules-only "$TMP_DIR/does-not-exist.seen"
expect_contains "lint unreadable" "[lint.002.unreadable]" "$TMP_DIR/unreadable.txt"

run_expect "lint invalid max-findings" 1 "$TMP_DIR/invalid.txt" \
    run_compiler lint --rules-only --max-findings 0 "$CLEAN"
expect_contains "lint invalid max-findings" "[lint.001.invalid]" "$TMP_DIR/invalid.txt"

run_expect "lint unknown option" 1 "$TMP_DIR/unknown-option.txt" \
    run_compiler lint --rules-only "$CLEAN" --bogus
expect_contains "lint unknown option" "unknown option" "$TMP_DIR/unknown-option.txt"

run_expect "lint missing operand" 1 "$TMP_DIR/missing.txt" run_compiler lint
expect_contains "lint missing operand" "missing a required operand" "$TMP_DIR/missing.txt"

echo 'PASS: seen lint reports stable rule codes, bounds findings, and rejects bad input'
