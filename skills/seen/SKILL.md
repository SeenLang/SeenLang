---
name: seen
description: Create, debug, test, package, and maintain Seen applications and libraries, or route Seen compiler, runtime, syntax, multilingual, and performance work. Use for .seen files, Seen.toml, Seen.lock, and the Seen toolchain; not the ordinary English word.
---

# Seen

Use this as the entry point for work **with Seen** and **on Seen**. The offline
guide below is embedded in the compiler and printed by `seen guide`; keep the
two copies identical. Every command in it accepts `-h` and `--help`, and the
compiler is offline: no command in this skill requires network access.

## Verify before you claim

- A manifest spelling, parser node, decorator, documentation example, or help
  entry alone does not prove end-to-end support. Verify the exact use and
  target with the compiler you actually have.
- Source and documentation can disagree. Resolve the active executable with
  `seen --version` before relying on any command listed here.
- Use `seen compile`, `seen check`, and `seen run` with explicit paths after
  capability discovery. Do not invent `build`, `init`, or a non-LLVM backend.
- Fix the first owning layer that violates a contract. Frontend, IR, ABI,
  ownership, cancellation, and resource cleanup are separate boundaries.
- Publishing, registry mutation, signing, system installation, and deployment
  need authorization for that action. Do authorized local preparation first.

## Embedded guide (`seen guide`)

The block between the markers is printed verbatim by `seen guide` and must stay
byte-identical to the embedded copy in `compiler_seen/src/main_compiler.seen`.
`seen guide --list` prints its topic names and `seen guide --topic <name>`
prints one topic. The first line carries the compiler version, so a version
bump must update both copies.

<!-- seen-guide:begin -->
Seen guide 0.29.0

## overview
Seen is a self-hosted systems language with an LLVM backend, always-on
memory safety, Vale-style regions, and a compiler written in Seen.
The shipped entry point is the seen command. No GC, no exceptions, no
runtime reflection, and no macro language.

## syntax
Functions use `fun name(a: Int) r: Int { return a }`. Bindings use `let`
(immutable) and `var` (mutable). Types use `class`, `enum`, `Result<T, E>`,
`Option<T>`, and nullable `T?` with `?` propagation and exhaustive `when`.
Compile-time synthesis uses `@derive(Clone, Eq, Hash, Debug, Json, Cli,
Serialize, Deserialize)`. Fixed-length arrays spell `T[N]`; general dynamic
collections use `Array<T>`.
Versioned derive serialization example (`core.serde`):
  @derive(Serialize, Deserialize) class SaveData { pub var hp: Int }
  let ver = SaveData.schemaVersion()
  let bytes = data.toVersionedBytes()
  let loaded = SaveData.fromVersionedBytes(bytes, ver) // null on version mismatch

## commands
seen compile <input.seen> [output]   build a binary or artifact
  --release, --target <triple>, --report-elision, --pgo-generate/--pgo-use
seen check <input.seen>              incremental frontend and type checks
seen run <input.seen>                compile and execute
seen test <project>                  incremental deterministic test runner
seen fmt <input.seen>...             format sources, verify with --check
seen lint <input.seen>...            report warnings and lint rules
seen bench <input.seen>              monotonic-clock repeated timing
seen fuzz <input.seen>               coverage-guided fuzzer with corpus
seen guide                           print this guide offline
seen lsp                             start the stdio language server
seen pkg <subcommand>                TUF-signed package client operations
Every command accepts -h and --help. Cross-targets include wasm32.

## projects
A project has a Seen.toml manifest and an optional Seen.lock. Sources use
the .seen extension. Dependencies are fetched into read-only .seen/views/
via `seen pkg fetch`. Compiler scratch and cache stay below .seen/ and
.seen_cache/.

## memory
Ownership is checked in every build. Parameters, receivers, and results are
borrow, ref, or own. Scoped `region { ... }` arenas bulk-free allocations;
opt-in `@linear` classes forbid implicit drop and require exactly-once
consumption on every exit path (E_LINEAR_LEAK / E_LINEAR_DOUBLE_CONSUME).
Bounds checks stay on; `seen compile --report-elision` audits proofs.
`seen check --explain-conventions` prints inferred parameter conventions.

## concurrency
Structured concurrency lives in stdlib (`core.task_handle`, `async.concurrency`).
Every spawned `TaskHandle` must be joined or cancelled before scope exit
(enforced by `E_TASK_UNJOINED` and `E_TASK_ESCAPE`). On native targets tasks
run on real OS threads; on `wasm32-unknown-unknown` they degrade explicitly
to synchronous inline execution.
Cooperative cancellation: worker functions receive `(arg: Int, cancelHandle: Int)`
and poll `CancelToken.fromHandle(cancelHandle).isCancelled()` at loop boundaries;
`joinOption()` returns `None()` when cancelled and `Some(val)` on completion.
Examples:
  // TaskHandle + CancelToken (`import core.task_handle.{TaskHandle, CancelToken}`)
  fun work(x: Int, ch: Int) r: Int { if CancelToken.fromHandle(ch).isCancelled() { return -1 }; return x * 2 }
  let tok = CancelToken.root()
  let h = TaskHandle.spawnFn(1, tok.child(), work as Int, 21)
  let res = h.joinOption() // Some(42)
  // BoundedIntChannel (`import async.concurrency.{BoundedIntChannel}`)
  let ch = BoundedIntChannel.withCapacity(16)
  ch.send(7); let v = ch.recv(); ch.close(); ch.destroy()
  // ScopedThreadPool (`import async.concurrency.{ScopedThreadPool}`)
  let pool = ScopedThreadPool.new(4)
  let t = pool.submit(work as Int, 10); let out = t.join(); pool.shutdown()
  // WorkStealingDeque (`import async.concurrency.{WorkStealingDeque}`)
  let dq = WorkStealingDeque.new()
  dq.pushLocal(1); let stolen = dq.steal(); dq.destroy()

## capabilities
Typed effects declare algebraic capabilities via `needs { Gpu, Fs, Net, Clock }`.
Pure functions declare nothing; calling an effectful function without declaring
its effect is a compile error (`E_EFFECT_MISSING`). Effects propagate across
callers and erase completely at codegen (zero runtime cost). Handler packages:
`seen/compute`, `seen/cuda`, `seen/vulkan-compute` (`Gpu`); `seen/platform-*`
(`Fs`, `Net`, `Clock`); `seen/hot-reload` validates effect declarations on reload.
Low-level OS capability tokens `@using(FileToken, NetToken, ProcessToken,
EnvToken, DynLoadToken, AllToken)` coexist with `needs`: `@using` validates
closed-vocabulary tokens (`E016`), while `needs` tracks domain effects
(`E_EFFECT_MISSING`); both are compile-time only and never widen implicitly.

## determinism
Deterministic mode rejects nondeterministic facilities with core.004d
diagnostics. It requires SOURCE_DATE_EPOCH, SEEN_DETERMINISTIC_SEED, TZ=UTC,
and a C locale. Use ordered collections instead of HashMap iteration order.

## testing
seen test runs one worker at a time with transitive content-hash caching
(`--incremental reuse|force|off`), explicit per-test timeouts, and opt-ins
for ignored, slow, and privileged tests. Exit codes: 0 pass, 1 fail,
2 invalid selection, 3 infrastructure failure.

## tools
seen fmt --check exits 2 when a file needs formatting. seen lint exits 2
on findings (including W006 unreachable when arms). seen bench uses the
monotonic clock and exits 2 on run failure. seen fuzz instruments edge
coverage (with optional --sanitize=address|undefined), grows --corpus-dir,
saves crash repros, and exits 2 on crashes. Formats live in packages
(seen/serde-json, seen/serde-bin, seen/fuzz); concurrency lives in seen_std
(core.task_handle, async.concurrency); traits live in core.serde.

## errors
Common codes: E008 / E_WHEN_NOT_EXHAUSTIVE (missing match arms), W006
(unreachable when arm), E016 (unknown capability token), E_EFFECT_MISSING
(add needs { Gpu|Fs|Net|Clock } or pass a handler), E_TASK_ESCAPE /
E_TASK_UNJOINED (call .join()/.cancel() before scope exit), E_COMPTIME_EFFECT
(add needs { Fs }), E_LINEAR_LEAK / E_LINEAR_DOUBLE_CONSUME / E_LINEAR_ESCAPE
(@linear contract), E_BORROW_* and E_OWNERSHIP_*. See docs/errors.md.

## multilingual
Seen supports keyword packs (`--language <lang>` or `language` in Seen.toml)
such as en, ar, es, ru, zh, ja, and fil, plus `seen translate --from --to`.
All language packs lower to the exact same AST, semantics, and LLVM IR.

## help
Run seen --help for the command surface and seen --version for the compiler
version. Diagnostics carry stable codes; look them up in docs/errors.md.

<!-- seen-guide:end -->
