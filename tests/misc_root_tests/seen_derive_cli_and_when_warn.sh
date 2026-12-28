#!/usr/bin/env bash
# Focused coverage for @derive(Cli) compile-time CLI parsing (no runtime
# reflection) and W006 unreachable `when` arm warnings.
set -euo pipefail

ROOT_DIR="$(cd -P -- "${BASH_SOURCE[0]%/*}/../.." && pwd -P)"
CAPPED_ENTRY="$ROOT_DIR/scripts/run_capped_regression.sh"
SCOPE=seen-derive-cli-when-warn
COMPILER="${COMPILER:-$ROOT_DIR/compiler_seen/target/seen}"
if [ "${SEEN_CAPPED_REGRESSION_ACTIVE:-0}" != 1 ]; then
    exec bash "$CAPPED_ENTRY" "$SCOPE" --compiler "$COMPILER" -- bash "$0" "$@"
fi
bash "$CAPPED_ENTRY" --verify-active "$SCOPE" --compiler "$COMPILER"
COMPILER="${SEEN_CAPPED_REGRESSION_COMPILER:-$COMPILER}"
ATTESTED_SEEN="${SEEN_ATTESTED_COMPILER_RUNNER:?}"
run_compiler() { bash "$ATTESTED_SEEN" "$COMPILER" "$@"; }

TMP_DIR="$(mktemp -d "$SEEN_ARTIFACT_ROOT/derive-cli-when.XXXXXX")"
cleanup() {
    case "$TMP_DIR" in
        "$SEEN_ARTIFACT_ROOT"/derive-cli-when.*) rm -rf -- "$TMP_DIR" ;;
        *) echo "Refusing to remove unexpected test path: $TMP_DIR" >&2; return 1 ;;
    esac
}
trap cleanup EXIT

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

# 1. @derive(Cli) end-to-end compile & execution test.
CLI_SRC="$TMP_DIR/cli_app.seen"
cat >"$CLI_SRC" <<'EOF'
@derive(Cli)
class AppConfig {
    var host: String
    var port: Int
    var verbose: Bool
    var tag: String?
}

fun main() r: Int {
    let okArgs = ["app", "--host", "localhost", "--port=8080", "--verbose", "--tag", "v1"]
    let parsed = AppConfig.fromArgs(okArgs)
    if parsed.isErr() {
        println("unexpected err: " + parsed.unwrapErr())
        return 1
    }
    let cfg = parsed.unwrap()
    if cfg.host != "localhost" or cfg.port != 8080 or not cfg.verbose { return 2 }
    if cfg.tag == null { return 3 }

    let minArgs = ["app", "--host=127.0.0.1", "--port", "9000"]
    let parsedMin = AppConfig.fromArgs(minArgs)
    if parsedMin.isErr() { return 4 }
    let minCfg = parsedMin.unwrap()
    if minCfg.verbose or minCfg.tag != null { return 5 }

    let missing = AppConfig.fromArgs(["app", "--host", "x"])
    if missing.isOk() { return 6 }
    if not missing.unwrapErr().contains("missing required option --port") { return 7 }

    let badInt = AppConfig.fromArgs(["app", "--host", "x", "--port", "abc"])
    if badInt.isOk() { return 8 }
    if not badInt.unwrapErr().contains("invalid integer") { return 9 }

    let unknown = AppConfig.fromArgs(["app", "--host", "x", "--port", "1", "--bogus"])
    if unknown.isOk() { return 10 }
    if not unknown.unwrapErr().contains("unknown") { return 11 }

    let help = AppConfig.cliHelp()
    if not help.contains("--host") or not help.contains("--port") or not help.contains("--verbose") {
        return 12
    }
    return 0
}
EOF

CLI_BIN="$TMP_DIR/cli_app"
run_compiler compile "$CLI_SRC" "$CLI_BIN" >"$TMP_DIR/cli-compile.txt" 2>&1 || {
    cat "$TMP_DIR/cli-compile.txt" >&2
    fail "@derive(Cli) compile failed"
}
"$CLI_BIN" || fail "@derive(Cli) runtime assertions failed (exit $?)"

# 2. W006 unreachable `when` arm warning via `seen lint`.
WARN_SRC="$TMP_DIR/when_warn.seen"
cat >"$WARN_SRC" <<'EOF'
enum Color {
    Red
    Green
    Blue
}

fun classify(c: Color) r: Int {
    return when c {
        is Red -> 1
        else -> 0
        is Blue -> 2
    }
}

fun main() r: Int {
    return classify(Color.Red) - 1
}
EOF

set +e
run_compiler lint "$WARN_SRC" >"$TMP_DIR/lint.txt" 2>&1
LINT_RC=$?
set -e
[ "$LINT_RC" -eq 2 ] || { cat "$TMP_DIR/lint.txt" >&2; fail "expected lint exit 2 for W006, got $LINT_RC"; }
grep -Fq "W006" "$TMP_DIR/lint.txt" || { cat "$TMP_DIR/lint.txt" >&2; fail "expected W006 unreachable when arm warning"; }

echo "PASS: @derive(Cli) parses/validates options at compile time and W006 flags unreachable when arms"
