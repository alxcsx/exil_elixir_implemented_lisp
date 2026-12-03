# Plan: recursive types (R1-R5 DONE; the soundness review is still pending)
## Design
- Self-contained terms: `{:Rec, key, body}` with `{:Self, key}` inside; `Type.unfold/1` substitutes.
  No global type table, so runtime descriptors in compiled code need nothing extra. key unique per declaration.
- Recursion is the default in `def-type`; previous binding only via `(Type/prev T)`.
- Contractive: Self must sit under a map, tuple, List or `->`; `(def-type T (U T Str))` is an error.
- Generic recursive aliases: self-reference only with the same parameters. No mutual recursion.
## Stages (each ends green)
| # | Work | Acceptance |
|---|---|---|
| R1 | parse + contractivity + format (print the name, never unfold) | valid/invalid definitions |
| R2 | subtype?/assignable?/consistent? with a visited-pair set (assume on revisit); Infer.step unfolds, uses its `seen`; extrude/coalesce treat Rec as closed | IntList, Tree, two equivalent recursive types, a non-subtype |
| R3 | refine/subtract/join/testable; runtime_test? and FFI boundary unfold as deep as the value | type-case over IntList, recursive sum, bad nested value rejected |
| R4 | RuntimeCast from Dynamic: no-function recursive types use one runtime test (no code generation by unfolding); recursive types containing `->` are a compile error | cast ok / cast fail |
| R5 | samples/recursive_types.exl, docs, slides; one adversarial soundness review by a non-OpenAI model | all tests |
## Known limits (document)
No mutual recursion; types with no finite value (`{:next T}`) are accepted; no Dynamic casts to recursive function types.
## Decided
`is?`/`type-case` accept a union when every member is testable (general rule, not only recursive types).
In R3, first check why unions were rejected (narrowing soundness) before changing `testable`.
`prev` / `Type/prev` replaces any other name for the previous binding.
