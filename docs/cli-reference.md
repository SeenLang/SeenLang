# CLI Reference

This page documents the current **0.26.0 development source (unreleased)**.
The latest published compiler is **0.25.0**. Both use `seen compile`; the
legacy build subcommand is unsupported.

## Commands

### Global flags

```bash
seen --version
seen -v
seen --help
seen -h
```

`--version` prints the selected compiler's version and exits successfully.
`--help` prints the supported command surface and exits successfully.
Every supported command also accepts `-h` and `--help`. Command parsing is
strict: unknown flags, missing values, conflicting options, wrong arity, and
extra operands are usage errors. Use `--` before an input or output path that
starts with `-`.

### `seen compile`

Compile a Seen source file to a native binary or target artifact.

```bash
seen compile <input.seen> [output] [options]
```

Common options:

| Option | Description |
|--------|-------------|
| `--profile deterministic` | Enable semantic determinism checks without changing code-generation policy |
| `--no-cache` | Disable incremental compilation caching |
| `--verbose` | Show full per-module compiler progress and expanded warning diagnostics |
| `--locked` | Require the existing `Seen.lock` to match `Seen.toml`; do not rewrite it |
| `--offline` | Prohibit package-network access and use only verified local metadata and blobs |
| `--frozen` | Apply both `--locked` and `--offline` |
| `--language <lang>` / `-l <lang>` | Source keyword language: `en`, `ar`, `es`, `ru`, `zh`, `ja` |
| `--target=<platform>` / `--target <platform>` / `-t <platform>` | Cross-compile target |
| `--target-cpu=<cpu>` | CPU baseline: `native`, `x86-64`, `x86-64-v3`, `x86-64-v4`, `rv64gc` |
| `--simd=<policy>` | SIMD policy: `auto`, `none`, `sse4.2`, `avx2`, `avx512` |
| `--simd-report` / `--simd-report=full` | Show LLVM vectorization reports |
| `--backend=<name>` / `--backend <name>` | Codegen backend selector (`auto`, `llvm`, `tpde`, `inprocess`). Default `auto` uses TPDE-LLVM (`tpde-llc`) or in-process `libLLVM` for non-deterministic `--fast` compiles when available, and LLVM `opt`/`llc` for `--release`, cross-targets, and deterministic builds |
| `--linker=<name>` / `--linker <name>` | Linux linker selector (`lld`, `mold`, `wild`; also via `SEEN_LINKER`). Non-deterministic `--fast` builds auto-detect `wild` → `mold` → `lld` |
| `--timings` | Print per-phase compilation timings (Pass 2b backend/codegen and Pass 3 link) in milliseconds |
| `--deterministic` | Enable the deterministic semantic profile and force `--simd=none` |
| `--sanitize=<policy>` | Sanitizer policy: `address`, `undefined`, `thread`, `memory` |
| `-g` / `--debug` | Emit Seen source-level debug information (functions, lines, parameters, locals) for modules, runtime and ABI shims; with `--fast`, build at `-O0` without forced inlining. See [Debugging Seen Programs](tooling.md#debugging-seen-programs) |
| `--coverage` | Emit LLVM coverage instrumentation |
| `--instrumentation-report <path>` | Write canonical source/compile/hardware evidence JSON |
| `--pgo-generate` | Build with profile-generation instrumentation (requires host `compiler-rt` / `libclang_rt.profile.a` matching `clang`; not bundled in the portable tarball) |
| `--pgo-use=<path>` | Use a merged PGO profile |
| `--ml-log=<path>` | Collect optimization training data |
| `--ml-decision-log=<path>` | Write optimization decision logs as JSONL |
| `--pic` | Emit PIC objects suitable for shared-library links |
| `--object-manifest <path>` | Write an object-to-module TSV manifest and skip final executable link |
| `--release` | Enable the release optimization/LTO path |
| `--fast` | Use the lightweight optimization path used by bootstrap verification |
| `--lto=<mode>` | Release LTO policy: `full` or bounded per-module `thin` |
| `--emit-llvm` | Preserve per-module LLVM IR beside the requested output |
| `--emit-module-ir-dir <dir>` | Emit raw per-module LLVM IR into `<dir>` for packaging/cross-build tools |
| `--stop-after-ir` | Stop after `--emit-module-ir-dir`; requires an IR output directory |
| `--bounds-check` | Accepted for compatibility. Bounds checks are always on and cannot be switched off for a build. Still enables `debug_assert` |
| `--null-safety` | Accepted and ignored: null-dereference checks are always on |
| `--panic-on-overflow` | Stop the program on `+`, `-` and `*` integer overflow instead of wrapping |
| `--checked` | Checked build: integer overflow traps (`--panic-on-overflow`) and `debug_assert`. Use it for development and test runs; release builds keep wrapping arithmetic |
| `--fast-math` | Relax floating point for the whole program (reassociation, fused multiply-add, no NaN/infinity/signed-zero guarantees). Off by default; prefer `@fast_math` on individual functions |
| `--no-fork` | Disable parallel IR/optimization steps |
| `--jobs <n>` | Bound parallel IR-generation workers |
| `--opt-jobs <n>` | Bound parallel optimizer workers |
| `--projectprefix <n>` | Large-project validation prefix hint |
| `--feature <name>` | Enable a feature for `@cfg("<name>")` declarations; repeatable |
| `--warn-unused-result` | Warn when a call's result is ignored |
| `--emit-compile-db` | Write `compile_commands.json` for the emitted objects |
| `--O2` | Moderate optimization, used by bootstrap stages |
| `--gpu-backend <none\|spirv\|cuda\|hip\|metal>`, `--gpu-target <target>`, `--gpu-entry <name>` (repeatable), `--gpu-fallback <error\|cpu>`, `--gpu-manifest <Seen.toml>` | GPU kernel options; see [GPU](api-reference/gpu.md) |
| `--emit-glsl` | Deprecated (`W_GPU_LEGACY_GLSL`); use `seen gpu reflect` |

Memory-safety checks have no flags. Ownership, the reference check, bounds,
null and `unsafe` rules apply to every build; see [Memory Model](memory-model.md).

Supported target platforms in the compiler help are:

```text
linux-x86_64, linux-arm64, linux-riscv64,
windows-x86_64, macos-x86_64, macos-arm64,
ios-arm64, ios-sim-arm64, android-arm64
```

See [Compilation Targets](targets.md) for target triples, aliases, and
RISC-V/QEMU verification commands.

`--sanitize=address` and `--sanitize=undefined` also support Linux ARM64, with
optional `--debug` but without `--coverage`. Coverage, thread/memory sanitizers,
and debug-only instrumentation remain Linux-x86-64-only; unsupported combinations
fail with `core.rel.002.platform` rather than dropping instrumentation.

By default, `seen compile` prints bounded progress at useful phase checkpoints
instead of one line per internal action. Warning diagnostics remain visible, and
`--verbose` expands progress and warnings when debugging a specific module.

`--profile deterministic` and `--deterministic` are intentionally different
contracts. The profile is semantic analysis only. `--deterministic` is the
compile/run policy and resolves to the deterministic profile plus scalar SIMD
before frontend or cache work. An explicit `--profile default` or any explicit
SIMD policy other than `none` conflicts with `--deterministic` and fails with a
`core.004c.conflict` diagnostic. Unknown profiles, missing values, and values
attached to the flag fail with `core.004c.invalid`.

This CLI policy does not make normalized bootstrap comparison equivalent to raw
user-program artifact equality. Runtime-input validation and raw artifact
reproducibility remain separate contracts even though `--deterministic` is the
single public mode that selects them.

Deterministic compile and run require an explicit execution context:
`SOURCE_DATE_EPOCH` and `SEEN_DETERMINISTIC_SEED` must be valid integers,
`TZ` must be `UTC`, and the effective locale must be `C`, `POSIX`, or
`C.UTF-8`. If `SEEN_HASH_SEED` is supplied it must equal the deterministic
seed. Missing, malformed, or conflicting inputs fail with stable
`core.004e.*` diagnostics; ambient time, random, environment, and external
input are not silently substituted.

Examples:

```bash
seen compile hello.seen hello
seen compile deterministic.seen deterministic --deterministic
seen compile app.seen app --target=linux-arm64 --target-cpu=x86-64
seen compile app.seen app-rv64 --target=linux-riscv64
seen compile plugin.seen plugin_host --pic --no-cache --no-fork \
  --object-manifest .seen/agent-tools/plugin.objects.tsv
```

When `--object-manifest` is present, `seen compile` stops after object emission
and records one tab-separated row per emitted module object:

```text
.seen/agent-tools/compiler/seen_compile_<id>/seen_module_0.o	src/plugin.seen
```

Compiler-owned scratch and cache output defaults to the current project's
ignored `.seen/agent-tools/compiler/` directory. `SEEN_ARTIFACT_ROOT` may select
a different directory inside the same project, but it must be below `.seen/`
or be verified as Git-ignored, and it must not traverse symbolic links.

### `seen check`

Run frontend/type checks without building an executable.

```bash
seen check <input.seen> [--profile deterministic|--deterministic] [--language <lang>] \
  [--explain-conventions] [--write-conventions] [--locked|--offline|--frozen]
```

Package resolution modes have the same meaning as for `seen compile`.

`--explain-conventions` prints every parameter, receiver and result convention
(`borrow`, `ref`, `own`) the compiler inferred, with the line that forced it.
`--write-conventions` inserts the inferred words into the source, which is how
a library author fixes a public API. See [Memory Model](memory-model.md#parameters-receivers-and-results).
For `check`, `--deterministic` is an alias for `--profile deterministic`; no
artifact is produced and no code-generation claim is made.

Deterministic semantic checking covers the complete resolved program graph,
including imported project modules and verified path/package dependencies. A
nondeterministic facility fails before code generation with a stable
`core.004d.*` diagnostic containing its canonical declaration and bounded call
path. Use ordered collections and fixed-point numerics where applicable, or put
the exact escape declaration behind one argument-free, non-conflicting
`@nondeterministic` boundary. Unresolved calls/effects fail closed in this mode.

### `seen run`

Compile and execute a Seen source file.

```bash
seen run <input.seen> [--deterministic] [--aot] [--no-cache] [--verbose] [--language <lang>] [--locked|--offline|--frozen]
```

By default `seen run` uses the JIT path. Pass `--aot` to compile an executable
first, `--no-cache` to force a fresh compile, and `--verbose` to show compiler
diagnostics during the run. Run flags may appear before or after the input path.
`--deterministic` selects the deterministic semantic and scalar-SIMD policy and
uses the AOT pipeline because the JIT path does not accept a SIMD policy.

### `seen test`

Run the canonical deterministic test inventory on Linux x86-64.

```bash
seen test <project> [--filter <text>] \
  [--profile default|ci|coverage|sanitizer-undefined|sanitizer-thread] \
  [--jobs 1] [--timeout <duration>] \
  [--include-ignored] [--include-slow] [--allow-privileged] \
  [--report json:<path>] [--report junit:<path>]
```

The default profile is `default`, with one worker and a 600-second per-test
timeout. Durations accept seconds or an `s`, `m`, or `h` suffix, from one second
through one hour. Ignored, slow and privileged tests require their explicit
opt-ins. Reports are repeatable and must stay below the project's `.seen_cache/test/`
or `.seen/` directory without symlinks or parent traversal; per-test logs stay
below `.seen_cache/test/run/`.

Exit codes are `0` for all selected tests passing, `1` for test failure, `2`
for invalid CLI or selection, `3` for infrastructure/report failure, and `130`
for cancellation. Timeouts fail tests without an implicit retry. Coverage
requires `llvm-profdata` and `llvm-cov`. A sanitizer profile name is not execution
certification: production/Seen TSan remains uncertified, and ASan/MSan are not
general runnable test profiles. See [Testing](testing.md) for the containment,
instrumentation and acceptance contracts.

### Offline Developer Commands

These commands are offline, need no external dependencies, and reuse the
existing formatter, frontend diagnostics, compiler artifact root, and process
primitives. They share one exit-code contract:

| Exit code | Meaning |
|-----------|---------|
| `0` | Success, or nothing to report |
| `1` | Usage, input, or diagnostic failure |
| `2` | The command found something: `fmt --check` differences, lint findings, a failing bench run, or a saved fuzz crash repro |

Unknown options, missing values, wrong arity, and extra operands are usage
errors with exit code `1` and the command usage text.

#### `seen guide`

```bash
seen guide [--list] [--topic <name>]
```

Prints the guide embedded in the compiler. The first line is
`Seen guide <version>`, so the guide is versioned with the compiler, and the
same text is tracked in `skills/seen/SKILL.md` between its `seen-guide`
markers. `--list` prints the topic names; `--topic <name>` prints one topic.
An unknown topic fails with `[guide.002.unknown_topic]` and lists the known
topics; combining `--list` with `--topic` fails with `[guide.001.conflict]`.

#### `seen fmt`

```bash
seen fmt <input.seen>... [--check] [--language <lang>] [--indent <n>] [--tabs]
         [--line-width <n>] [--no-sort-imports] [--no-trailing-comma]
```

Formats each file in place with the same formatter the language server uses,
so CLI and editor output agree. A file is only rewritten when the formatted
text differs, and the rewrite is atomic. At most 64 paths may be given.

`--check` never writes: it prints `would reformat <path>` for every file that
needs formatting and exits `2`. Without `--check`, each changed file prints
`formatted <path>` and the command exits `0`. Both modes end with a summary
line (`fmt: <n> file(s) checked, <m> need formatting` or
`fmt: <n> file(s) processed, <m> formatted`).

Manifest `[format]` settings (`indent`, `line-width`, `trailing-comma`,
`sort-imports`) apply unless a command option overrides them. `--indent`
accepts 1 through 16 and `--line-width` accepts 20 through 1000; out-of-range
values fail with `[fmt.001.invalid]`. Unreadable inputs fail with
`[fmt.002.unreadable]`, a missing language pack with `[fmt.003.language]`, and
a failed write with `[fmt.004.write]`.

#### `seen lint`

```bash
seen lint <input.seen>... [--language <lang>] [--rules-only] [--max-findings <n>]
```

Reports frontend diagnostics (printed exactly as `seen check` prints them) plus
deterministic textual rules. Rule findings use the stable form
`<path>:<line>:<column>: warning[<code>]: <message>` with these codes:

| Code | Rule |
|------|------|
| `lint.001.trailing-whitespace` | A line ends with a space or tab |
| `lint.002.tab-indent` | Indentation contains a tab |
| `lint.003.missing-final-newline` | The file does not end with a newline |
| `lint.004.mixed-line-endings` | The file mixes CRLF and LF line endings |
| `lint.005.todo-marker` | A line contains `TODO`, `FIXME`, or `XXX` |

`--rules-only` skips the frontend pass. `--max-findings` bounds printed rule
findings per file (1 through 1000, default 100) and prints a truncation notice
when more exist. The command exits `2` when it reports findings, `1` for an
unreadable input, a missing language pack, or a frontend error, and `0` when
nothing is reported.

#### `seen bench`

```bash
seen bench <input.seen> [--iterations <n>] [--warmup <n>] [--language <lang>] [--no-cache]
```

Compiles the program once into compiler scratch and executes it a bounded
number of times. `--iterations` accepts 1 through 100 (default 5) and
`--warmup` accepts 0 through 10 (default 1). Each measured run prints
`bench: run <i>: <nanoseconds> ns`, followed by `min`, `median`, `mean`, and
`max` lines in nanoseconds taken from the runtime monotonic clock. The scratch
binary is removed before the command returns. A non-zero program exit is
reported and makes the command exit `2`; a failed compile exits `1` with
`[bench.002.compile]`.

#### `seen fuzz`

```bash
seen fuzz <input.seen> [--seed <n>] [--iterations <n>] [--max-bytes <n>]
          [--corpus-dir <name>] [--repro-dir <name>] [--language <lang>]
          [--keep-scratch]
```

Runs coverage-guided, seeded, bounded fuzzing on `<input.seen>` with zero
external dependencies. The compiler builds `<input.seen>` once with built-in
statement/branch edge-coverage instrumentation (`seen_fuzz_record_edge`),
evaluates inputs from `--corpus-dir` (default `fuzz/corpus` inside compiler
scratch), and mutates corpus entries (byte replace, insert, delete, duplicate,
splice, append). Each candidate is passed to the target both as `argv[1]` and
on standard input; inputs that discover new AFL-style edge/hit-count buckets
are added to `--corpus-dir` and queued for further mutation.

`--seed` accepts 1 through 2147483647 (default 1), `--iterations` accepts 1
through 10000 (default 32), and `--max-bytes` accepts 64 through 65536 (default
4096). Any non-zero target exit (including `abort()` and bounds-check traps)
is saved to `--repro-dir` (a safe relative path inside compiler scratch,
default `fuzz/repro`), and makes the command exit `2`. Candidate scratch files
are removed unless `--keep-scratch` is given; corpus and repro files are kept.

### Packaging Commands

```bash
seen pkg add|remove|fetch|update [options]
seen pkg tree [--lock <Seen.lock>]
seen pkg audit [--lock <Seen.lock>]
seen pkg pack [options]
seen pkg publish [project-dir-or-manifest] [--registry <origin>] [--token-file <mode-0600-file>] [--source-forge github|gitlab] [source options]
seen pkg prebuild [project-dir-or-manifest] [output-dir]
```

`seen pkg prebuild -h` and `seen pkg prebuild --help` print the
compiler-owned subcommand help. It accepts no flags; use `--` before a project
or output path beginning with `-`. Unknown flags and more than two operands are
compiler usage errors with exit code 1. Other `seen pkg` subcommands are
validated and executed by the matching version of the package sidecar.

- `add` and `remove` edit dependencies in `Seen.toml`.
- `fetch` resolves the complete dependency graph, verifies signed metadata and
  archives, installs read-only project views, and atomically writes `Seen.lock`.
- `update` ignores lock preference and selects the newest eligible graph.
- `tree` prints a canonical lock graph; `audit` validates the lock graph and
  capability bindings and lists the locked package digests. Both accept an
  explicit lock path.
- `pack` creates a validated source archive for the current package.
- `publish` submits a source package with an authorized internal credential and
  bound source forge, repository, installation, ref, commit, and SPDX license
  metadata. Development submissions complete as quarantined and unavailable;
  the public delay begins only after source verification and the first scan pass.
- `prebuild` emits a local prebuilt artifact containing `Seen.pkg.toml`,
  `objects.tsv`, `interface.index.tsv`, object files, and interface sources.

`fetch` accepts `--locked`, `--offline`, and `--frozen`. Normal mode prefers a
valid locked candidate and may update the lock. `--locked` requires the existing
lock and never changes it; `--offline` permits only unexpired, previously
verified local metadata and blobs; `--frozen` applies both. `update` cannot be
combined with `--locked` or `--frozen`.

The official development registry uses its embedded root and needs no manual
`--trusted-root` flags. The first fetch from a custom signed registry must
establish its out-of-band root and immutable signing identity:

```bash
seen pkg fetch \
  --trusted-root custom=/secure/custom.root.json \
  --trusted-root-sha256 custom=<sha256> \
  --environment custom=development \
  --repository-id custom=seen-dev-custom-v1
```

The alias must match the key under `[registries]`. After the pinned root is
verified, its signed `environment` and `repository_id` are retained in private
trusted state. Later `fetch` calls—and automatic fetches issued by
`compile`, `check`, or `run`—need only the manifest and resolution mode.
Supplying an environment or repository ID that conflicts with the trusted root
is rejected. Deleting the package metadata cache intentionally removes this
local trust state and makes a new explicit pinned-root bootstrap necessary for
custom origins; the official development root remains available from the
client.

Controlled internal publishing is available through:

```bash
seen pkg publish [project-dir-or-manifest] \
  --token-file <mode-0600-file> \
  --source-forge github \
  --source-repository-id <id> \
  --source-installation-id <id> \
  --source-ref refs/heads/<branch> \
  --source-commit <full-commit> \
  --license-spdx <identifier>
```

`--source-forge` accepts exactly `github` or `gitlab`. The equivalent
`SEEN_SOURCE_FORGE` environment variable has the same validation and defaults
to `github` when neither form is supplied.

On Linux and macOS, a token file must be one private regular file and must not
be selected by the package's `include` or `assets` patterns. Windows rejects
`--token-file`; inject `SEEN_REGISTRY_TOKEN` through the trusted publisher
process environment instead.

The development service accepts the bound submission as quarantined and
unavailable. Successful immutable-source verification and the first isolated
scan start the exact 72-hour public delay; a fresh source proof and second scan
are required before promotion into catalog, resolution, and download metadata.
The CLI still reserves these hosted operations:

```bash
seen pkg login|logout|whoami [options]
seen pkg yank|report [options]
```

The service exposes authenticated report, yank, appeal, and emergency-security
workflows, while their CLI commands and private-package access remain inactive
in current 0.23.0 development as well as published 0.22.13. The development
service and embedded trust root are live; production remains absent and fails
closed.

### Platform Packaging Commands

```bash
seen bundle <executable> <AppName> [--icon=<icon.icns>] [--version=<1.0>]
seen sign <path> [--identity=<identity>]
seen notarize <path> --apple-id=<email> --team-id=<id> --password=<pwd>
seen lipo <x86_64_binary> <arm64_binary> [--output=<universal>]
seen lipo --from-source <source.seen> [--output=<universal>]
seen ipa <executable> <AppName> [--bundle-id=...] [--version=...] [--provisioning-profile=...]
```

### GPU Commands

```bash
seen gpu reflect <input.seen> --output <reflection.json> [--gpu-entry <name>]
seen gpu emit <input.seen> --gpu-backend <backend> --gpu-target <target> --output <artifact>
```

`reflect` writes typed kernel reflection metadata; `emit` writes a kernel
artifact (SPIR-V, PTX, AMDGPU LLVM or Metal). See [GPU](api-reference/gpu.md)
for backends, targets and the `[gpu]` manifest section.

### Other Commands

```bash
seen translate <file> --from <lang> --to <lang> [-o <output>]
seen import-c <header.h>
seen lsp
```

`translate` requires `--to`; `--from` defaults to `en`, and omitting `-o`
writes translated source to standard output. It rewrites lexer-activated
keywords and recognized standard-library aliases while preserving strings,
comments, unrelated identifiers, and layout. Input and language-pack failures
are errors, and `-o` uses an atomic same-directory replacement. Use `--` before
a dash-prefixed input path and `--output=--name.seen` for a dash-prefixed output
path.
`import-c` generates Seen `extern fun` declarations from C headers.
`lsp` starts the built-in stdio language server for editor clients; it is not
an interactive shell command. The standalone `seen fmt` command uses the same
formatter as the language server.

## PGO Workflow

PGO requires Linux x86-64 and a complete LLVM host toolchain: `opt`, `llc`,
`clang`, and the compiler-rt profile runtime (`libclang_rt.profile-x86_64.a`)
matching the active LLVM major version, plus a matching `llvm-profdata`. A
missing profile runtime is an environment/link failure, not a compiler bug:
clang reports the absent library when linking the instrumented executable.

Check the toolchain before the first PGO build:

```bash
clang --version
llvm-profdata --version
PROFILE_RT="$(clang -print-resource-dir)/lib/linux/libclang_rt.profile-x86_64.a"
test -r "$PROFILE_RT" || echo "install compiler-rt for this clang: missing $PROFILE_RT"
```

On Debian/Ubuntu the profile runtime comes from the matching `libclang-rt-<major>-dev`
(or `compiler-rt`) package; on Arch it is shipped by the `clang`/`compiler-rt`
packages with the installed LLVM. A clang built without compiler-rt, or a
different LLVM major selected by `PATH`, fails at the link step before any
profile is collected.

Instrument, train, merge, and rebuild with one consistent compiler/toolchain:

```bash
# 1. Instrumented build (Seen IR, runtime objects, and ABI shims carry counters)
seen compile prog.seen prog_gen --release --lto=thin --pgo-generate

# 2. Train on the real workload; %p keeps concurrent runs separate
LLVM_PROFILE_FILE="default_%p.profraw" ./prog_gen

# 3. Merge raw profiles relative to the repository/working directory
llvm-profdata merge -o default.profdata default_*.profraw

# 4. Profile-use rebuild (same source, flags, and toolchain)
seen compile prog.seen prog --release --lto=thin --pgo-use=default.profdata
```

PGO modes require `--release`. Profile-use accepts only a canonical relative
`.profdata` path and fails closed when it is missing or invalid. Select
`--lto=full` for merged whole-program optimization or `--lto=thin` for bounded
per-module ThinLTO; no mode silently falls back to the other. The compiler keys
its optimizations, runtime objects, and merged-LTO cache on the profile bytes,
so edit the profile and rebuild rather than reusing a profile-use cache entry.
PGO and explicit `--lto` options currently require Linux x86-64. Plain native
`--release` retains full merged optimization on eligible targets, including ARM64,
without requesting that explicit-selection policy. Cross-target, object-manifest
and exported-module full-LTO eligibility restrictions are unchanged.

## Unsupported Source-Wrapper Commands

The compiler intentionally does not expose the legacy source-wrapper commands
`build`, `init`, or `clean`. These commands fail with a clear diagnostic. Use
`seen compile` for builds and project-specific scripts for scaffolding and
cleanup. `seen fmt` and its `format` alias are supported offline formatter
commands; see [Offline Developer Commands](#offline-developer-commands).

The compiler is LLVM-only. Passing `--backend=c` to `seen compile` fails with an
explicit unsupported-backend diagnostic.

## Cache Locations

- `.seen/views/` -- project-local read-only package views
- `.seen/package-map.tsv` -- authoritative alias-to-package-view mapping for the project
- `.seen_cache/` -- source-level incremental cache
- `.seen/agent-tools/compiler/seen_ir_cache/` -- IR content-addressed cache
- `.seen/agent-tools/compiler/seen_thinlto_cache/` -- ThinLTO linker cache
- `target/seen-build/runtime-objects/` -- signature-keyed runtime objects
- `target/seen-build/release-lto/` -- merged release-LTO object cache
- `target/seen-build/perf-baselines/` -- performance gate baselines
- `target/seen-build/package-artifacts/` -- release package artifact caches
