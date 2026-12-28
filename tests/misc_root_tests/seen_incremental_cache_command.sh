#!/usr/bin/env bash
# Focused coverage for git-free transitive incremental caching in `seen check`
# and `seen test`: cold miss -> warm hit, unrelated edit preserves hit,
# transitive import edit invalidates, and --incremental force/off work.
set -euo pipefail

ROOT_DIR="$(cd -P -- "${BASH_SOURCE[0]%/*}/../.." && pwd -P)"
CAPPED_ENTRY="$ROOT_DIR/scripts/run_capped_regression.sh"
SCOPE=seen-incremental-cache-command
COMPILER="${COMPILER:-$ROOT_DIR/compiler_seen/target/seen}"
if [ "${SEEN_CAPPED_REGRESSION_ACTIVE:-0}" != 1 ]; then
    exec bash "$CAPPED_ENTRY" "$SCOPE" --compiler "$COMPILER" -- bash "$0" "$@"
fi
bash "$CAPPED_ENTRY" --verify-active "$SCOPE" --compiler "$COMPILER"
COMPILER="${SEEN_CAPPED_REGRESSION_COMPILER:-$COMPILER}"
ATTESTED_SEEN="${SEEN_ATTESTED_COMPILER_RUNNER:?}"
run_compiler() { bash "$ATTESTED_SEEN" "$COMPILER" "$@"; }

TMP_DIR="$(mktemp -d "$SEEN_ARTIFACT_ROOT/incremental-cache.XXXXXX")"
cleanup() {
    case "$TMP_DIR" in
        "$SEEN_ARTIFACT_ROOT"/incremental-cache.*) rm -rf -- "$TMP_DIR" ;;
        *) echo "Refusing to remove unexpected test path: $TMP_DIR" >&2; return 1 ;;
    esac
}
trap cleanup EXIT

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

PROJ="$TMP_DIR/proj"
mkdir -p "$PROJ/src"
cat >"$PROJ/Seen.toml" <<'EOF'
manifest-version = 1

[project]
name = "inc_probe"
version = "0.1.0"
language = "en"
EOF

cat >"$PROJ/src/helper.seen" <<'EOF'
pub fun helperValue() r: Int {
    return 41
}
EOF

cat >"$PROJ/src/main.seen" <<'EOF'
import helper.{helperValue}

fun main() r: Int {
    let x = helperValue() + 1
    if x == 42 { return 0 }
    return 1
}
EOF

printf 'initial notes\n' >"$PROJ/notes.md"

# 1. Cold check populates incremental record in non-git project.
run_compiler check "$PROJ/src/main.seen" >"$TMP_DIR/check-cold.txt" 2>&1 || {
    cat "$TMP_DIR/check-cold.txt" >&2
    fail "cold seen check failed"
}
grep -Fq "[OK] Check passed" "$TMP_DIR/check-cold.txt" || fail "missing OK on cold check"
COLD_RECORDS=$(find "$PROJ/.seen_cache/incremental/check" -name '*.record' -type f | wc -l)
[ "$COLD_RECORDS" -eq 1 ] || fail "expected 1 check cache record after cold run, got $COLD_RECORDS"

# 2. Editing an unrelated file does NOT create a new cache key (warm hit).
printf 'updated unrelated notes\n' >"$PROJ/notes.md"
run_compiler check "$PROJ/src/main.seen" >"$TMP_DIR/check-warm.txt" 2>&1 || {
    cat "$TMP_DIR/check-warm.txt" >&2
    fail "warm seen check failed"
}
grep -Fq "[OK] Check passed" "$TMP_DIR/check-warm.txt" || fail "missing OK on warm check"
WARM_RECORDS=$(find "$PROJ/.seen_cache/incremental/check" -name '*.record' -type f | wc -l)
[ "$WARM_RECORDS" -eq 1 ] || fail "unrelated file edit invalidated check cache (records=$WARM_RECORDS)"

# 3. Breaking a transitive imported module MUST invalidate the cache and fail.
cat >"$PROJ/src/helper.seen" <<'EOF'
pub fun helperValue() r: String {
    return "broken"
}
EOF
set +e
run_compiler check "$PROJ/src/main.seen" >"$TMP_DIR/check-broken.txt" 2>&1
BROKEN_RC=$?
set -e
[ "$BROKEN_RC" -ne 0 ] || fail "transitive import type error was wrongly skipped by cache"

# 4. Fixing the transitive import produces a new valid record (2 distinct keys).
cat >"$PROJ/src/helper.seen" <<'EOF'
pub fun helperValue() r: Int {
    return 41 + 0
}
EOF
run_compiler check "$PROJ/src/main.seen" >"$TMP_DIR/check-fixed.txt" 2>&1 || {
    cat "$TMP_DIR/check-fixed.txt" >&2
    fail "check after transitive fix failed"
}
FIXED_RECORDS=$(find "$PROJ/.seen_cache/incremental/check" -name '*.record' -type f | wc -l)
[ "$FIXED_RECORDS" -eq 2 ] || fail "expected 2 check cache records after transitive edit, got $FIXED_RECORDS"

# 5. --incremental force and --incremental off succeed cleanly; invalid value fails.
run_compiler check "$PROJ/src/main.seen" --incremental force >"$TMP_DIR/check-force.txt" 2>&1 || fail "force check failed"
run_compiler check "$PROJ/src/main.seen" --incremental off >"$TMP_DIR/check-off.txt" 2>&1 || fail "off check failed"
set +e
run_compiler check "$PROJ/src/main.seen" --incremental bogus >"$TMP_DIR/check-bad.txt" 2>&1
BAD_RC=$?
set -e
[ "$BAD_RC" -ne 0 ] || fail "invalid --incremental mode was accepted"
grep -Fq "[check.incremental.invalid]" "$TMP_DIR/check-bad.txt" || fail "missing invalid incremental diagnostic"

echo "PASS: transitive git-free incremental check cache reuses on unrelated edits and invalidates on transitive changes"
