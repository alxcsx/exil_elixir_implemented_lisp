# Current state (2026-12-03) — read this first
Branch feat/sistema-de-tipos. 383 tests pass, format and compile clean at dc47cba. No PR yet.

## Done today
Legibility refactor (`_ffi` core form, old unification removed, Checker/Call/Binding/Type split),
positional shadowing with `prev`/`Type/prev` (repeated `spec` replaces), recursive types (R1-R5),
module cleanup M1-M7.

## Pending
1. Destructuring in `type-case`: plano-destructuring.md (planned, NOT approved yet; extends `let`).
2. Soundness review of recursive types + refactors, by a non-Gemini model (agy wrote most of it).
3. Open the PR to master after the review.

## Decisions
FFI accessors made safe by literal-key `spec`s (no field-access form). `is?`/`type-case` accept unions
of testable types. No mutual recursion; closures keep the binding seen at definition.

## Leftovers
Over 300 lines: runtime.ex, module_manager.ex, infer.ex, macro_expander/expander.ex.
Over 60 lines: Emitter.expression, Subtype.subtype?, Runtime.boundary_result, Infer.step.
Long REPL/macro sessions cap at 4096 BEAM modules.

## Warning when delegating
agy repeatedly rewrote code it reported as moved verbatim, and tests missed it (check_composite_call,
def-macro empty body, malformed import / Type/prev). Compare clause ASTs against the previous commit.

## Working preferences
Lecture prototype in Portuguese; breaking changes OK. Code and identifiers in English; Portuguese only in
comments, docs and error messages. Minimal code, no special rules; FFI without `spec` is `Unknown`.
Commit after each verified step.

## On another machine
`git switch feat/sistema-de-tipos && git pull && mise install && mix deps.get && mix test`
Only this file and the three plans were published; other `.agents/` notes stay on the original machine.
