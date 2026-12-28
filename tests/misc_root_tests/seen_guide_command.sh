#!/usr/bin/env bash
# Focused coverage for the offline `seen guide` command: embedded versioned
# guide text, topic selection, help, negative cases, and agreement with the
# tracked skill copy in skills/seen/SKILL.md.
set -euo pipefail

ROOT_DIR="$(cd -P -- "${BASH_SOURCE[0]%/*}/../.." && pwd -P)"
CAPPED_ENTRY="$ROOT_DIR/scripts/run_capped_regression.sh"
SCOPE=seen-guide-command
COMPILER="${COMPILER:-$ROOT_DIR/compiler_seen/target/seen}"
if [ "${SEEN_CAPPED_REGRESSION_ACTIVE:-0}" != 1 ]; then
    exec bash "$CAPPED_ENTRY" "$SCOPE" --compiler "$COMPILER" -- bash "$0" "$@"
fi
bash "$CAPPED_ENTRY" --verify-active "$SCOPE" --compiler "$COMPILER"
COMPILER="${SEEN_CAPPED_REGRESSION_COMPILER:-$COMPILER}"
ATTESTED_SEEN="${SEEN_ATTESTED_COMPILER_RUNNER:?}"
run_compiler() { bash "$ATTESTED_SEEN" "$COMPILER" "$@"; }

TMP_DIR="$(mktemp -d "$SEEN_ARTIFACT_ROOT/guide-command.XXXXXX")"
cleanup() {
    case "$TMP_DIR" in
        "$SEEN_ARTIFACT_ROOT"/guide-command.*) rm -rf -- "$TMP_DIR" ;;
        *) echo "Refusing to remove unexpected test path: $TMP_DIR" >&2; return 1 ;;
    esac
}
trap cleanup EXIT

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

# run_expect <label> <expected-status> <output-file> <command...>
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

SKILL_FILE="$ROOT_DIR/skills/seen/SKILL.md"
[ -f "$SKILL_FILE" ] || fail "missing tracked skill copy: $SKILL_FILE"

run_expect_stdout() {
    local label="$1" expected="$2" outfile="$3"
    shift 3
    local status=0
    set +e
    "$@" >"$outfile" 2>"$outfile.err"
    status=$?
    set -e
    if [ "$status" != "$expected" ]; then
        cat "$outfile.err" >&2
        cat "$outfile" >&2
        fail "$label: expected exit $expected, got $status"
    fi
}

run_expect_stdout "version" 0 "$TMP_DIR/version.txt" run_compiler --version
version_line="$(head -1 "$TMP_DIR/version.txt")"
case "$version_line" in
    "Seen "*) ;;
    *)
        cat "$TMP_DIR/version.txt" >&2
        fail "unexpected version line: $version_line"
        ;;
esac
expected_header="Seen guide ${version_line#Seen }"

run_expect_stdout "guide help" 0 "$TMP_DIR/help.txt" run_compiler guide --help
expect_contains "guide help" "Usage: seen guide" "$TMP_DIR/help.txt"

run_expect_stdout "guide" 0 "$TMP_DIR/guide.txt" run_compiler guide
[ "$(head -1 "$TMP_DIR/guide.txt")" = "$expected_header" ] ||
    fail "guide header mismatch: expected '$expected_header'"
expect_contains "guide" "## commands" "$TMP_DIR/guide.txt"
expect_contains "guide" "## tools" "$TMP_DIR/guide.txt"

run_expect "guide list" 0 "$TMP_DIR/list.txt" run_compiler guide --list
expect_contains "guide list" "overview" "$TMP_DIR/list.txt"
expect_contains "guide list" "help" "$TMP_DIR/list.txt"

run_expect "guide topic" 0 "$TMP_DIR/topic.txt" \
    run_compiler guide --topic commands
expect_contains "guide topic" "seen fmt <input.seen>..." "$TMP_DIR/topic.txt"

run_expect "guide unknown topic" 1 "$TMP_DIR/unknown.txt" \
    run_compiler guide --topic not-a-topic
expect_contains "guide unknown topic" "[guide.002.unknown_topic]" "$TMP_DIR/unknown.txt"
expect_contains "guide unknown topic" "Known topics:" "$TMP_DIR/unknown.txt"

run_expect "guide conflict" 1 "$TMP_DIR/conflict.txt" \
    run_compiler guide --list --topic commands
expect_contains "guide conflict" "[guide.001.conflict]" "$TMP_DIR/conflict.txt"

run_expect "guide extra operand" 1 "$TMP_DIR/extra.txt" run_compiler guide extra
expect_contains "guide extra operand" "Error: unexpected extra operand" "$TMP_DIR/extra.txt"

run_expect "guide unknown option" 1 "$TMP_DIR/unknown-option.txt" \
    run_compiler guide --bogus
expect_contains "guide unknown option" "unknown option" "$TMP_DIR/unknown-option.txt"

# The embedded guide must match the tracked skill copy byte for byte.
awk '/<!-- seen-guide:begin -->/{flag=1;next} /<!-- seen-guide:end -->/{flag=0} flag' \
    "$SKILL_FILE" >"$TMP_DIR/skill-guide.txt"
if ! diff -u "$TMP_DIR/skill-guide.txt" "$TMP_DIR/guide.txt" >"$TMP_DIR/guide.diff"; then
    cat "$TMP_DIR/guide.diff" >&2
    fail "embedded guide differs from $SKILL_FILE"
fi

echo 'PASS: seen guide prints the versioned embedded guide and matches the tracked skill'
