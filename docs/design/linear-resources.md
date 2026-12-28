# Opt-in `@linear` Resources

A class decorated with `@linear` opts into **linear resource checking**:

- **No implicit drop.** Code generation (`ir_drop_glue.seen`, `ir_autofree_state.seen`) never emits scope-exit, return-edge, loop-edge, overwrite, or discarded-temporary drops for a `@linear` owner.
- **Exactly-once consumption on every exit.** The ownership checker (`ownership_checker.seen`) verifies that every owned binding of a `@linear` class is consumed along every control-flow path leaving its scope (`return`, `break`, `continue`, `throw`, `?` error propagation, block/loop/closure/function end, and variable overwrite).
- **Direct whole-value moves only.** A `@linear` owner may be consumed only by moving it whole into:
  - an `own` parameter or consuming receiver of its exact class type,
  - a function or closure return of its exact class type,
  - another owned binding of its exact class type (`let`/`var`/reassignment after prior consumption), or
  - an explicit `.free()` (or `drop(x)`).
- **Region rule R5 preserved.** `region_checker.seen` rejects creating a `@linear` value region-bound (`E_REGION_DROP_TYPE`) because a region bulk-frees memory without executing per-resource consumption; construct `@linear` resources outside regions or inside `outside { }`.

## Diagnostics

| Code | Meaning |
| --- | --- |
| `E_LINEAR_LEAK` | A live `@linear` owner leaves its scope (naming the binding and exit site, e.g. `this return`, `this break`, `this continue`, `this throw`, `this '?' error propagation`, `the end of this block`/`function`) or is overwritten while still live. |
| `E_LINEAR_DOUBLE_CONSUME` | A `@linear` owner is used or consumed after it was already consumed (definitely, conditionally on another branch, or on an earlier loop iteration). |
| `E_LINEAR_ESCAPE` | A `@linear` resource is declared with `@c_resource` or a user `drop()` destructor, wrapped in a container/nullable/generic/tuple/etc., stored into a field/element/global, captured by an escaping closure, passed to `take`/`replace`/`swap`, partially moved by field, or produced as an unowned temporary. |
| `E_REGION_DROP_TYPE` | A `@linear` resource is created region-bound inside `region { }` (R5). |

## Boundary with `@c_resource`

`@c_resource` and `@linear` are mutually exclusive (`E_LINEAR_ESCAPE`):

- `@c_resource("destructor")` opts into **automatic** scope-exit destruction via drop glue.
- `@linear` disables implicit drop glue and requires **explicit** consumption on every exit path.
- Explicit `.free()` on a `@linear` owner still invokes the class's drop glue so any owned fields inside the resource (for example `Array<T>`) are released cleanly when the resource is explicitly freed.

## Tests

- Ownership happy fixture: `tests/fixtures/safety-own/happy/linear_basic_consume.seen`
- Ownership invalid fixtures:
  - `tests/fixtures/safety-own/invalid/linear_leak_scope_exit.seen`
  - `tests/fixtures/safety-own/invalid/linear_leak_early_return.seen`
  - `tests/fixtures/safety-own/invalid/linear_leak_branch_join.seen`
  - `tests/fixtures/safety-own/invalid/linear_leak_loop_break.seen`
  - `tests/fixtures/safety-own/invalid/linear_leak_overwrite.seen`
  - `tests/fixtures/safety-own/invalid/linear_double_consume.seen`
  - `tests/fixtures/safety-own/invalid/linear_double_consume_branch.seen`
  - `tests/fixtures/safety-own/invalid/linear_escape_container.seen`
  - `tests/fixtures/safety-own/invalid/linear_c_resource_conflict.seen`
  - `tests/fixtures/safety-own/invalid/linear_user_drop_conflict.seen` (expects `E_LINEAR_ESCAPE` **and** `E_LINEAR_LEAK`: the class is rejected for declaring `drop()`, and the `this` receiver of that already-invalid destructor is itself an unconsumed linear owner)
- Region R5 invalid fixture: `tests/fixtures/safety-region/invalid/drop_type_linear.seen`
- Runtime/memory test: `tests/memory/test_linear_resource.seen`
