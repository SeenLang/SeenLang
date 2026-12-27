#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
COMPILER="${COMPILER:-${SEEN_BIN:-$ROOT_DIR/compiler_seen/target/seen}}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/seen-translate-interp.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/repro_en.seen" <<'EOF'
fun main() -> Int {
    let rate = 491294.0
    println("rate {rate as Int} tok/sec")
    return 0
}
EOF

SEEN_COMPILER_SOURCE_ROOT="$ROOT_DIR" SEEN_DATA_PATH="$ROOT_DIR/languages" \
    "$COMPILER" translate "$WORK/repro_en.seen" --from en --to ar -o "$WORK/repro_ar.seen"

if grep -q 'rate as Int' "$WORK/repro_ar.seen"; then
    echo "FAIL: 'as' inside string interpolation was not translated to Arabic:" >&2
    cat "$WORK/repro_ar.seen" >&2
    exit 1
fi

SEEN_COMPILER_SOURCE_ROOT="$ROOT_DIR" SEEN_DATA_PATH="$ROOT_DIR/languages" \
    "$COMPILER" compile "$WORK/repro_ar.seen" "$WORK/repro_ar" --language ar --release --bounds-check

OUT_AR="$("$WORK/repro_ar")"
if [ "$OUT_AR" != "rate 491294 tok/sec" ]; then
    echo "FAIL: Arabic binary output mismatch: $OUT_AR" >&2
    exit 1
fi

SEEN_COMPILER_SOURCE_ROOT="$ROOT_DIR" SEEN_DATA_PATH="$ROOT_DIR/languages" \
    "$COMPILER" translate "$WORK/repro_ar.seen" --from ar --to en -o "$WORK/repro_roundtrip.seen"

if ! grep -q 'rate as Int' "$WORK/repro_roundtrip.seen"; then
    echo "FAIL: round-trip ar -> en did not restore 'rate as Int':" >&2
    cat "$WORK/repro_roundtrip.seen" >&2
    exit 1
fi

SEEN_COMPILER_SOURCE_ROOT="$ROOT_DIR" SEEN_DATA_PATH="$ROOT_DIR/languages" \
    "$COMPILER" compile "$WORK/repro_roundtrip.seen" "$WORK/repro_roundtrip" --language en --release --bounds-check

OUT_RT="$("$WORK/repro_roundtrip")"
if [ "$OUT_RT" != "rate 491294 tok/sec" ]; then
    echo "FAIL: round-trip English binary output mismatch: $OUT_RT" >&2
    exit 1
fi

echo "PASS: seen translate handles casts inside string interpolation (en -> ar -> en round-trip)"
