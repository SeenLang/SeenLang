# Static-Length Arrays, Slices, and Bounds-Elision Reporting

## Static-length array and slice support boundary

Seen keeps bounds checks on by default with no `--no-bounds-check` opt-out; raw
pointer indexing inside `unsafe` is the only explicit unchecked form.

- **Fixed-length array type spelling (`T[N]`)**:
  - Parsed by `typechecker/type_ref.seen` as `TypeRef{ kind: "fixed_array", base: "FixedArray", arguments: [T, constant(N)] }`, including nullable `T[N]?` and fallible `T[N] ! E`.
  - Recognized by `local_types.seen`, `semantic_registry.seen`, `borrow_checker.seen`, `determinism.seen`, `lexical_semantic.seen`, and `specialization_identity.seen`.
  - Mapped in codegen by `ir_string_collect.seen` (`isSeenStaticArrayTypeImpl`, `parseSeenStaticArrayLengthImpl`, `parseSeenStaticArrayElementTypeImpl`), `ir_type_mapping.seen` (`[N x <llvm(T)>]`), `type_registry_core.seen` (`N * sizeof(T)`), `ir_index_element_types.seen` (`T`), and `ir_generic_aggregate_function_abi.seen` (`[N x abi(T)]`).
  - Current boundary: `T[N]` is a fixed-size aggregate/FFI layout type (for example C-header struct fields such as `Int32[4]`). General indexed collections use `Array<T>`.
- **Slice / range-view surfaces**:
  - `ByteArray.slice(start, end)` / `ByteBuffer.slice(start, end)` (`seen_std/src/collections/byte_buffer.seen`), `ByteSlice` (`seen_std/src/io/bytes.seen`), and `String.substring(start, end)` all perform runtime range validation.

## Conservative bounds proofs

- `proveRangeArrayBounds` (`codegen.ir_bounds_proof`): proves `for i in 0..arr.length()` on numeric `Array<T>` when the loop body contains only pure scalar/numeric array statements (`reason == "canonical-zero-to-stable-length"`). Shifted ranges (`1..arr.length()`), unknown indices (`arr[j]`), shifted subscripts (`arr[i - 1]`), other arrays, calls, and non-numeric types retain runtime checks.
- `planLoopArraySnapshot` / `planLoopRangePredicates` (`codegen.ir_bounds_proof`): hoists length/data snapshots for pure numeric `while` loops and proves affine indices (`k`, `k * s`, `k + c`, `c - k`, nested 2D sums) via a pre-loop range predicate. Only a predicate statically known `"true"` (in a versioned fast loop whose fallback retains checks) omits the branch; dynamic predicates retain a branch against the hoisted length.
- `proveStaticArrayConstantIndex` (`codegen.ir_bounds_proof`): pure helper that returns `"static-length-in-range"` only for non-nullable `T[N]` (`N > 0`) with a non-negative decimal `Int` literal strictly less than `N`. Out-of-range, negative, overflowing, non-constant, shifted, dynamic `Array<T>`, zero-length, and nullable `T[N]?` inputs return non-eliding reasons.

## Bounded elision report data path

`codegen.ir_bounds_proof_state` provides a data-only, bounded per-access report
that is **disabled by default** and emits nothing into LLVM IR:

- Bounds: `boundsElisionSiteLimit()` (`256` sites), `boundsElisionReasonLimit()` (`32` distinct reasons), `boundsElisionSiteKeyLimit()` (`512` chars; longer keys record `"(site-key-too-long)"`). Overflow accesses and dropped sites are counted rather than stored.
- Outcomes: `"elided"`, `"retained"`, `"delegated"`, `"unchecked"`, `"disabled"`.
- Reasons: `"canonical-zero-to-stable-length"`, `"proven-range-predicate"`, `"hoisted-range-predicate"`, `"loop-snapshot-length"`, `"runtime-length-check"`, `"structural-element-write"`, `"value-place-runtime-check"`, `"operator-index-call"`, `"raw-pointer-index"`, `"caller-disabled-checks"`.
- Control: `configureBoundsElisionReport(enabled: Bool)`, `boundsElisionReportEnabled() r: Bool`, `resetBoundsElisionReport() r: Void`.
- Recording (called by `ir_index_access_driver.seen` and `ir_assignment_driver.seen`): `recordBoundsAccessDecision(...)`, `recordBoundsElisionAccess(...)`.
- Readout: `boundsElisionAccessTotal()`, `boundsElisionElidedTotal()`, `boundsElisionRetainedTotal()`, `boundsElisionDelegatedTotal()`, `boundsElisionUncheckedTotal()`, `boundsElisionDisabledTotal()`, `boundsElisionSitesDropped()`, `boundsElisionSiteCount()`, `boundsElisionSiteText(i)`, `boundsElisionSiteReason(i)`, `boundsElisionSiteOutcome(i)`, `boundsElisionSiteLine(i)`, `boundsElisionReasonCount()`, `boundsElisionReasonName(i)`, `boundsElisionReasonAccesses(i)`, `boundsElisionReasonElided(i)`, `boundsElisionReasonAccessCount(name)`, `boundsElisionReasonElidedCount(name)`, `boundsElisionReasonLine(i)`, `boundsElisionReasonOverflowAccesses()`, `boundsElisionReasonOverflowElided()`, `boundsElisionSummaryLine()`.
