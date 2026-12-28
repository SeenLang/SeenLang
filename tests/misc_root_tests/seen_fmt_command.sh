#!/usr/bin/env bash
# Focused coverage for the offline `seen fmt` command: in-place formatting,
# --check exit codes, idempotence, help, and negative cases.
set -euo pipefail

ROOT_DIR="$(cd -P -- "${BASH_SOURCE[0]%/*}/../.." && pwd -P)"
CAPPED_ENTRY="$ROOT_DIR/scripts/run_capped_regression.sh"
SCOPE=seen-fmt-command
COMPILER="${COMPILER:-$ROOT_DIR/compiler_seen/target/seen}"
if [ "${SEEN_CAPPED_REGRESSION_ACTIVE:-0}" != 1 ]; then
    exec bash "$CAPPED_ENTRY" "$SCOPE" --compiler "$COMPILER" -- bash "$0" "$@"
fi
bash "$CAPPED_ENTRY" --verify-active "$SCOPE" --compiler "$COMPILER"
COMPILER="${SEEN_CAPPED_REGRESSION_COMPILER:-$COMPILER}"
ATTESTED_SEEN="${SEEN_ATTESTED_COMPILER_RUNNER:?}"
run_compiler() { bash "$ATTESTED_SEEN" "$COMPILER" "$@"; }

TMP_DIR="$(mktemp -d "$SEEN_ARTIFACT_ROOT/fmt-command.XXXXXX")"
cleanup() {
    case "$TMP_DIR" in
        "$SEEN_ARTIFACT_ROOT"/fmt-command.*) rm -rf -- "$TMP_DIR" ;;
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

SOURCE="$TMP_DIR/unformatted.seen"
printf 'fun main() r: Int {\n        return 0   \n}\n' >"$SOURCE"
cp "$SOURCE" "$TMP_DIR/unformatted.orig"

run_expect "fmt help" 0 "$TMP_DIR/help.txt" run_compiler fmt --help
expect_contains "fmt help" "Usage: seen fmt" "$TMP_DIR/help.txt"

run_expect "fmt check unformatted" 2 "$TMP_DIR/check-dirty.txt" \
    run_compiler fmt --check "$SOURCE"
expect_contains "fmt check unformatted" "would reformat" "$TMP_DIR/check-dirty.txt"
expect_contains "fmt check unformatted" "need formatting" "$TMP_DIR/check-dirty.txt"
cmp -s "$SOURCE" "$TMP_DIR/unformatted.orig" ||
    fail "fmt --check must not rewrite the input"

run_expect "fmt write" 0 "$TMP_DIR/write.txt" run_compiler fmt "$SOURCE"
expect_contains "fmt write" "formatted $SOURCE" "$TMP_DIR/write.txt"
if cmp -s "$SOURCE" "$TMP_DIR/unformatted.orig"; then
    fail "fmt did not rewrite the unformatted input"
fi
grep -Fq -- '    return 0' "$SOURCE" ||
    fail "fmt did not normalize indentation to four spaces"

run_expect "fmt check clean" 0 "$TMP_DIR/check-clean.txt" \
    run_compiler fmt --check "$SOURCE"
expect_contains "fmt check clean" "0 need formatting" "$TMP_DIR/check-clean.txt"

run_expect "fmt idempotent" 0 "$TMP_DIR/idempotent.txt" run_compiler fmt "$SOURCE"
expect_contains "fmt idempotent" "0 formatted" "$TMP_DIR/idempotent.txt"

run_expect "fmt alias" 0 "$TMP_DIR/alias.txt" run_compiler format --check "$SOURCE"
expect_contains "fmt alias" "0 need formatting" "$TMP_DIR/alias.txt"

run_expect "fmt unreadable" 1 "$TMP_DIR/unreadable.txt" \
    run_compiler fmt "$TMP_DIR/does-not-exist.seen"
expect_contains "fmt unreadable" "[fmt.002.unreadable]" "$TMP_DIR/unreadable.txt"

run_expect "fmt missing operand" 1 "$TMP_DIR/missing.txt" run_compiler fmt
expect_contains "fmt missing operand" "missing a required operand" "$TMP_DIR/missing.txt"

run_expect "fmt unknown option" 1 "$TMP_DIR/unknown-option.txt" \
    run_compiler fmt "$SOURCE" --bogus
expect_contains "fmt unknown option" "unknown option" "$TMP_DIR/unknown-option.txt"

run_expect "fmt invalid indent" 1 "$TMP_DIR/indent.txt" \
    run_compiler fmt --check --indent 0 "$SOURCE"
expect_contains "fmt invalid indent" "[fmt.001.invalid]" "$TMP_DIR/indent.txt"

echo 'PASS: seen fmt formats in place, verifies with --check, and rejects bad input'
