# Plan: destructuring in type-case (not started; awaiting approval)
## Surface
    (type-case xs
      (case :nil _ 0)
      (case {:head Int :tail IntList} {:head h :tail t} (+ h (sum-list t))))
Binder position accepts an identifier (today) or a pattern: map `{:k p}`, tuple `[p q]`, `_`, nested.
## Design
- Generalize `let` binders to patterns; `type-case` stays a Prelude macro and only emits `(let [pattern tmp] body)`.
- Patterns are irrefutable: the checker requires the value's static type to guarantee every key/arity,
  and gives each name the field type. No literal patterns (the case type does the testing).
- Unions: every member must have the shape; the name gets the union of the field types. Rec unfolds once.
- Dynamic/Unknown values are rejected (narrow first). No special accessor; FFI accessors remain valid.
- Emitter: native BEAM match.
## Stages (each committed)
| D1 | pattern parsing + checker typing for `let` (maps, tuples, nested, errors) | focused tests |
| D2 | Emitter, macro hygiene/inspection (`--expand`) | differential tests |
| D3 | type-case binder, samples/recursive_types.exl, docs, slides | sample runs |
## Out of scope
Patterns in `fn` parameters; literal/guard patterns; variadic tuple patterns.
