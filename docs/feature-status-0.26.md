# Seen 0.26.0 feature notes

This file records the design decisions and the evidence boundary for the
0.26.0 feature set. It is deliberately explicit about what is a language
feature, what is an existing compiler/runtime contract, and what remains a
boundary rather than an invented guarantee.

## Design stance

- The core stays small: no batteries, no garbage collector, no exceptions, no
  inheritance, no runtime reflection, and no macro language.
- Exact arithmetic and bounds checks remain mandatory. A proof may remove a
  redundant check only when the compiler has a source-level reason; fallback
  paths retain their checks and out-of-range probes must still trap.
- Effects are closed capability tokens, not refinement types or effect
  handlers. A capability is a compile-time declaration and propagation rule,
  with no runtime dispatch or widening by inference.
- Resource ownership remains move/borrow/region based. A linear contract must
  be opt-in and must fail closed; an ownership checker that silently drops a
  resource is not a linear type.
- `Result`/`Option` and payload enums remain the ADT/error surface. No null
  escape hatch, exception channel, or unchecked cast is added.
- Comptime and derive are source synthesis/evaluation at compile time. They do
  not grant filesystem/network access, reflection at runtime, or a second
  macro language.

## Tier 1 — distribution and daily use

### 1. Agent skill and `seen guide`

Design: `skills/seen/SKILL.md` is the canonical agent-facing guide. `seen
guide` embeds the same versioned text in the compiler, so an installed binary
can answer offline without a checkout, network, or package registry. The guide
teaches syntax, regions, packages, capability annotations, diagnostics, and
the supported build/test commands; it does not claim unsupported commands.

Evidence: the command is tested for deterministic output, no network/file
dependency, and a fresh hello-world/CLI walkthrough. The skill and guide must
be updated together.

### 2. Incremental check and test results

Design: a result record is keyed by a content hash of the transitive source
and manifest inputs plus compiler identity, profile, flags, target, and test
selection. A fresh record may skip execution; any changed input, toolchain,
profile, or explicit `--force` invalidates it. Records are bounded, atomic,
and stored under the existing ignored cache roots. A cache hit is a result
reuse decision, never a weaker check.

Evidence: cold/warm timings on this repository, an invalidation test, a
`--force` test, and a test that proves a changed transitive input is not
skipped.

### 3. One-tool commands

Design:

- `seen fmt` uses the existing lossless formatter. `--check` reports drift
  without rewriting; rewriting is deterministic and never repairs unparsable
  source by guessing.
- `seen lint` runs the existing frontend/semantic diagnostics and convention
  checks, returning a stable nonzero status when findings exist. It adds no
  second rule language.
- `seen bench` is a bounded wrapper around the existing compile/run path using
  `seen_time_monotonic_nanos()`. It reports monotonic nanosecond timings
  (`min`/`median`/`mean`/`max`) and exit status honestly.
- `seen fuzz` compiles `<input.seen>` once with built-in statement/branch edge
  coverage (`seen_fuzz_record_edge`, zero external dependencies), maintains an
  AFL-style hit-count bucket map, grows `--corpus-dir` on new edge coverage,
  and saves crash reproducers to `--repro-dir`.

All four commands are offline and dependency-free.

## Tier 2 — language features

### 4. Typed effects/capabilities per function

Design: production `@using(Token)`/`effect(Token)` declarations remain the
function-level capability surface. The token vocabulary is closed and
validated; propagation through same-module and imported calls is compile-time
only. Widening is an explicit declaration, so a capability grant is auditable.
There are no parametric locations, effect handlers, or refinement predicates.

Evidence: positive propagation, missing-token rejection, unknown-token
rejection, imported-call propagation, and a check that a caller cannot gain a
capability merely by calling an annotated callee.

### 5. Linear resources

Design: opt-in `@linear` classes forbid implicit drop glue in codegen
(`ir_drop_glue.seen`, `ir_autofree_state.seen`) and require every owner to be
consumed exactly once on every exit path (`ownership_checker.seen`), including
early returns, branch joins, loop breaks/continues, overwrites, and `?`
propagation. Diagnostics (`E_LINEAR_LEAK`, `E_LINEAR_DOUBLE_CONSUME`,
`E_LINEAR_ESCAPE`) name the binding and exit path; region rule R5 rejects
creating `@linear` resources region-bound (`E_REGION_DROP_TYPE`). Full contract
and fixture matrix in `docs/design/linear-resources.md`.

### 6. Exhaustive pattern matching

Design: value-position `when` requires an unguarded catch-all, complete Bool
arms, a complete nullable/type test, or every enum variant (`E008` and
`E_WHEN_NOT_EXHAUSTIVE`). Guarded arms never count as coverage. Unreachable
arms (after an unguarded catch-all or duplicate unguarded patterns) emit `W006`
(`dead_code.seen`). A statement `when` remains intentionally non-exhaustive.

### 7. ADT and Result/Option audit

Design: payload enums are the ADT form; `Result<T,E>` and `T?` remain the
error/absence forms. `?` consumes/propagates the wrapper, combinators preserve
ownership, and no null or exception path is added. Pattern payload names must
resolve to declared fields; an unknown field is an error, not an untyped
binding.

### 8. Comptime execution

Design: comptime evaluates the existing bounded literal/operator/branch/loop,
`sizeof`/`alignof`/`offsetof`, target predicates, and comptime parameters. It
has a step budget, deterministic inputs, and blocked-operation diagnostics.
It does not call arbitrary user functions, perform I/O, or become a macro
language. A future user-function interpreter requires a concrete consumer and
must preserve the same sandbox and cache identity.

### 9. Derive codegen

Design: `@derive` writes ordinary Seen methods at compile time; it is source
synthesis, not runtime reflection or a macro language. `Clone`, `Hash`, `Eq`,
`Debug`, `Json`, `Serialize`, `Deserialize`, `Cli` (synthesizing
`fromArgs(argv)` and `cliHelp()`), `Reflect`, `@binary`, and `@packet` derives
are field/type checked at compile time.

### 10. Structured concurrency

Design: `async.mod`/`async.structured` scopes own spawn/join/cancel/close,
with bounded queues, cancellation trees, race/select/timeout combinators, and
move-only handles. A scope waits for its children; no detached task is
implicit. Region values cannot escape a task scope. This is an executor
contract, not a claim that `@async` syntax alone starts OS threads.

### 11. Static-length slices

Design: fixed-length array spellings (`T[N]`) retain their length in the type;
constant in-range indices on non-nullable `T[N]` prove `static-length-in-range`
and elide their check, while unknown, shifted, nullable, or dynamic accesses
keep checks. `seen compile --report-elision` prints the bounded per-module
elision summary, reason counts, and access sites (`docs/design/bounds-elision-and-static-arrays.md`).
No `--no-bounds-check` mode is added; out-of-range probes still trap exit 134.

## Tier 3 — compiler and tooling

### 12. Deterministic builds and content-hash cache

Design: cache identity binds source/module content, compiler/toolchain,
target, profile, LTO/PGO/sanitizer flags, runtime payload, and package graph.
Cold, warm, no-cache, and interrupted writes remain distinguishable. A cache
hit never changes emitted semantics; deterministic claims require byte
comparison, not merely a semantic profile pass.

### 13. Cross compilation

Design: `--target=<canonical-name>` is the one flag for supported targets,
including Linux x86-64/arm64/riscv64, Windows, macOS, iOS, Android, and the
existing WASM path where its toolchain/runtime is present. Host compilation
does not certify target execution. Target docs must state sysroot, linker,
runtime, emulator, and signing requirements.

### 14. Debug sanitizer modes

Design: existing address/undefined/thread/memory sanitizer modes remain
debug-build instrumentation. Region handles already fail closed on destroyed
or reset regions; that runtime check is not relabeled as a new detector.
Leak/race claims require an executed sanitizer run with a clean control and a
reproducer, not compilation alone.

### 15. PGO

Design: instrument, train, merge, and rebuild with one LLVM major and the
matching compiler-rt profile runtime plus `llvm-profdata`. On Linux,
`seen compile --pgo-generate` probes clang's default `libclang_rt.profile.a`
lookup and automatically falls back to `<resource-dir>/lib/linux/libclang_rt.profile-x86_64.a`
(and sibling triple paths) when a distro splits clang's runtime layout, or
fails early with `[core.rel.003.pgo_runtime]` if compiler-rt is absent.
Profile bytes key the compiler/runtime/LTO caches; profile-use never silently
falls back to an unprofiled mode.

## Verification contract

Every feature change must preserve or explain:

- safety-corpus outcomes and the bounds probe trap;
- the benchmark gate (no regression beyond measured noise, no RSS loss);
- focused positive, negative, and diagnostic-quality tests;
- bootstrap/module-list compatibility;
- docs, `seen guide`, and `skills/seen/SKILL.md` parity.

Anything that cannot meet that bar is reported as an explicit boundary, not
quietly shipped as a partial feature.
