# Plan: tidy the type checker and break big modules (DONE at dc47cba; leftovers in estado-atual.md)
Goal: legibility. Pure refactors, no behavior or message changes; one commit per stage.

## Problems (measured at 084575e)
- type_checker.ex 699: `check` is 377 lines / 21 clauses.
- The earlier split only moved files: TypeParser/CallChecker/Binding/DeclarationChecker call back into
  TypeChecker (30/19/7/12 refs), mostly `error` and lists; dependencies are cyclic.
- binding.ex `binding_for` 164 lines; type_parser.ex `parse_type` 137; macro_expander.ex `expand` 145.
- core/type.ex 783: subtyping, gradual, narrowing, formatting together.
- Facts travel in untyped `meta` keys and binding maps; Env mixes scope, forward refs and shadowing.

## Stages
| # | Work |
|---|---|
| M1 | `Midfield.Diagnostic` (error/format) and `Midfield.Language` (reserved names, special forms, primitives) as leaves; removes most back references |
| M2 | TypeChecker = entry + one-line dispatch per form; handlers in Checker.{Module,Fn,Let,Conditional,TypeForms,Literal} (def/spec/def-type, fn, let, if, `<:`/`_type`/Type/prev, data) |
| M3 | CallChecker -> Call (dispatch), Call.Overload, Call.Union, Call.Arguments; check_simple_call split |
| M4 | Binding: `binding_for` = lookup dispatch + small inference helpers per node kind |
| M5 | Core.Type -> Type (constructors, map_children), Type.Subtype, Type.Gradual, Type.Narrow, Type.Format |
| M6 | MacroExpander -> Expander, Quote; TypeParser -> TypeParser, SignatureParser, TypeAlias (incl. recursion) |
| M7 | document `meta` keys and the binding shape in one place (struct only if it deletes code); READMEs, slides diagram |

## Rules / acceptance
- No module over ~300 lines, no function (all clauses) over ~60, no dependency back into TypeChecker from
  leaves (`mix xref graph --format cycles` shows no new cycle; recursion into `check` is the one allowed).
- Move bodies verbatim; verify clause-by-clause against the previous commit (AST compare), because
  passing tests did not catch a rewritten function last time.
- `mix compile --warnings-as-errors`, `mix format --check-formatted`, all tests unchanged.
- Do not split: runtime.ex beyond boundary_* into Backend.Boundary (optional, last).
