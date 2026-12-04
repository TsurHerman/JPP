# Working on jpp

Read `RUNNING.md` for commands and layout, `README.md` for the language
decisions, and `tests/README.md` for executable promises. Zig 0.16 is the
only build dependency. The repository's Codex defaults select GPT-6 Astra
with `xhigh` reasoning; model selection does not change the compiler.

## Design and implementation

The README is a design ledger. Distinguish RUNS (surface implementation),
VALIDATED (machinery or probes), RATIFIED (decided but unbuilt), and OPEN
(undecided). Check the current source and tests before claiming a feature
works. Report documentation conflicts and update status when implementing
a feature; preserve the ratified semantics unless the task changes them.

- Start with ordinary jpp definitions when adding language or library behavior.
  Use existing dispatch, packs and callables before adding native machinery;
  add syntax only after the underlying source interface earns it.
- `src/jppc.zig` is the active transpiler: lex, parse, read, normalize,
  and print Zig data literals. Keep parsing/normalization file-local and call
  semantics context-blind; module graph assembly handles paths, facades, and
  import-cycle units.
- Binary-word syntax belongs to a word's exported interface. Resolve header
  declarations through explicit imports before parsing bodies, including facades
  and cycles; caller context never changes grouping. Base declares its operators
  alongside their methods. There is no global operator-syntax prelude. Independent
  providers and required-word interfaces author their own syntax; a method or
  export-only word declaration does not implicitly make that word infix.
- Macro registration follows that same exported interface and retains its
  declaration home. Prefer direct `@name(params) = body` definitions; keep their
  private implementation name `@name` separate from ordinary `name` methods.
  Discover direct definitions throughout module top level before parsing bodies,
  preserving forward references. Explicit `@macro(name, ordinaryHandler)` and
  `@defineInfix` remain header-only; `@defineMacro` is not a legacy alias.
  Expand before final ANF with compiled Zig hosts invoking
  ordinary jpp handlers in that home's lexical STATIC; do not add a second
  interpreter or execute source while extracting headers. Preserve immutable
  input syntax, fresh generated binding identities and explicit caller capture.
  Require a local ordinary handler for explicit mappings, even when unused.
  Keep signature dependencies, including anonymous callbacks, in expansion
  stages; hidden dynamic jpp calls in raw Zig are not dependency declarations.
  Expand nested macros outside-in and reject unfinished stage/expansion cycles.
  Base.Member authors `@.(receiver, field)` over core projection. Preserve
  lexical decimal tokens independently of member imports: `1.25` is one float,
  `pair.0.1` a projection chain, and `.25` is not a float spelling. Member
  validation and Borrowed/Managed opacity remain core semantics. Definition-site quotation,
  generated imports/definitions and editable closure syntax remain unbuilt.
  See design/macros.md for the constructor and staging contract.
- `src/jpp.zig` owns dispatch, binding, context accumulation, specificity,
  and the order word. These execute at Zig comptime in generated code.
- Preserve caller-first accumulated context, pointwise dominance rather
  than summed ranks, context-position tie-breaking across modules, and
  ambiguity errors at calls with competing maxima in the winning module.
- A defined/imported name in a signature refers to its existing value; a
  fresh name binds an input. Never manufacture class identities from
  undefined names. Annotated inputs may be unused: their annotation gives
  them a signature role. Unused, unannotated inputs error, including `_`;
  `Any` is an ordinary Base predicate: import it and use `<:Any`, with
  ordinary predicate rank and authored order. Never special-case its name,
  input acceptance, or return type in the compiler. Type values retain their
  identity in comptime pack fields; an integer value and its type are
  different call arguments.
- Private helpers are lexical; exported words fuse through caller context.
  Preserve a method's declaration home when aggregating folders.
- The `<:` order is authored and queried pairwise between candidates.
  There is no implicit transitive closure. A negative test demonstrating
  a missing edge is a language promise, not a resolver bug.
  Mutual pairs do not imply a transitive equivalence relation. Keep losing
  candidates needed for other dominance decisions during context collapse.
- Keep Base's native code at leaves: one `<` per scalar domain, scalar `==`,
  arithmetic, representation, type facts and IO. Derived comparisons, Boolean
  words, kind predicates, tuple helpers and `check` are source compositions
  over ordinary dispatch; do not reintroduce native shortcuts for them. `check`
  compares with the caller's `==`. Derived words call exported words, so a
  caller's replacement reaches them; that is intended.
- `Base/` supplies qualified library modules. Imports are explicit: `using Base`
  selects Base/Base.jpp's facade, including Any; `using Base.Arithmetic` narrows
  the interface. Source paths can shadow bundled paths. `using Folder` uses
  Folder/Folder.jpp when present; `using Folder.*` gathers siblings excluding that
  facade. Otherwise folders aggregate automatically. Mutual imports share a
  public interface while preserving local-before-import precedence and authored
  import order from the caller's first entry. A cycle does not merge source
  modules into one ambiguity scope; private visibility remains file-local.
- `export word` without local methods re-exports public imported implementations,
  or declares a required word when none exist. It supplies no dummy candidate.
  Check lexical calls/gates even in unused bodies; caller context cannot repair
  a missing declaration. Preserve raw LOCAL methods and original homes through
  re-export cycles. Typed universal contracts remain unbuilt.
- Tuple/record construction and required named calls share one pack model.
  Preserve source evaluation order; match positionals by index and names by name,
  without cross-fill. Compare named specificity by name, not declaration index.
  Explicit static fields retain values; incidental source literals stay data.
  Each section allows one trailing rest. Splats require statically shaped packs
  and never cross sections or overwrite fields. Fixed coverage outranks rest;
  compare rest element constraints pointwise, then use structural shape only
  for otherwise tied coordinates. Uniform T needs a witness when empty;
  short predicate rest annotations check each element independently.
  `design/` is a design notebook, not runnable regression fixtures.
- Split direct runtime enum inputs only when applicability or a body's
  type-valued result needs their case. Generic forwarding retains runtime enums;
  independent enum inputs must not automatically form a Cartesian table. Preserve
  composed type selection, such as the DWARF reader's intermediate offset type.
  Resolve each needed arm with the normal caller-first context and specificity
  rules; evaluate producers once. A selected enum becomes a static field within
  that branch. Non-exhaustive enums may travel through generic code, but requested
  enumeration still rejects them. Interacting inputs can still need combinations;
  opaque calls and pack results can conservatively retain extra dependencies.
  This is not a claim of optimal table construction. Tagged-union/error-set/error-union
  inputs retain eager refinement in this increment; union inputs become
  Variant(owner, tag) values with .payload. Keep owner/tag identity, static known
  arm coverage, runtime exhaustiveness, and return joins into the owning union.
  Variant groups are ordinary predicates. Do not introduce JSON-specific compiler
  rules, implicit catch-alls, or automatically split fields hidden inside records.
- Boolean inputs use that same demand-driven finite dispatch. Literal true/false
  patterns and declared Boolean constants are exact cases; generic forwarding
  stays runtime. Only the Boolean becomes a branch fact, not a relationship among
  other arguments. Arguments stay eager and execute once; only the selected body
  runs. Exact anonymous callback patterns still bind directly and require known
  values. Preserve literal staging, return joins and incomplete runtime reflection.
  Runtime integer guards and short-circuit operators remain unbuilt.
- Value qualifiers in `where` are ordinary boolean expressions over one fixed
  input per condition. Evaluate them at comptime from known values or type/tag
  facts; never fabricate runtime payloads. Require bool, keep
  guards' lexical dependencies and declaration homes through context collapse,
  and cache applicability by context/expression/input facts. Guards refine their
  base signature coordinate; exact cases remain above typed guarded defaults.
  Compare conjunctions and direct authored predicate order pointwise. Unknown
  implication stays incomparable. Runtime scalar guards and correlated/whole-rest
  conditions remain unbuilt. Native predicates must receive known inputs.
  Validate member paths rooted in known module values even in unused guards and
  ordinary bodies, without executing calls or inspecting unknown parameters.
- Native error values keep their shared name identity across error sets. Validate
  qualified members against their declared finite set. Exact errors refine native
  set annotations, and narrower sets refine supersets. `E!T` input branches expose
  success T or a known native error. Compatible branch results rejoin native error
  unions/sets, including tagged-union payload joins; producers still execute once.
  Runtime anyerror is open and rejected for table injection. Dispatch never adds
  implicit error propagation/early return. Tagged unions represent payload sums;
  first-class Sum constructors and callable predicate factories remain unbuilt.
- The enum interface is to be a tight Zig wrapper authored in the jpp library:
  preserve native type identity, cases, tag values and layout. Shared enum/union
  dispatch does not require a new common value representation. The wrapper API
  and primitive set remain OPEN. Try generic native primitives beneath jpp-only
  wrapper bodies, deriving them from composed source examples. Base.Zig exposes
  native namespaces through generic static member access. Table injection still
  lives in the core; native calls still require grounds.
- Module constants and exact enum member-path patterns are lexical comptime
  values. Preserve native identity through aliases, facades and re-export cycles.
  Initializers admit names, member paths, scalar literals and explicit grounds;
  ordinary calls await a staging contract. Aggregate constants may coalesce only
  when identical; different values or value/method collisions must error. Private
  constants stay file-local. These bindings do not implement overridable `=`.
- The JSON case adapts Zig std types as a foreign test fixture. It does not choose
  jpp's array representation, collection/iteration model, allocation or ownership.
  Keep those language decisions open; the objective is dispatch replacing switches.
- Numerical workloads should expose language gaps rather than be narrowed to
  evade them. Base.FixedArray stores immutable source records and tuples;
  Base.Collection owns generic source traversal through items/fromItems. Complex and
  LinearAlgebra compose source mathematics through explicit callbacks. The
  quantum case is a small reference; runtime_inner uses borrowed native slices
  to exercise runtime shape decisions. Neither settles general tensor storage,
  ownership, iteration, promotion or fusion. See design/workload_driven_algebra.md.
- Scoped resources acquire inside a delayed callback, then invoke the consumer
  and release once on ordinary/error return; failed acquisition runs neither.
  Cleanup returns nothing. Keep finite error sets and each callback's captured
  context. Authenticate Borrowed region wrappers by constructor identity, keep
  their backing fields opaque to source projection/splats/pack extraction, and
  preserve regions in native reborrows. Reject current-region results recursively
  through aggregates, pointers and closure captures; permit independent and outer
  region results. Scope-specialization identity is conservative, not dynamic
  generativity. This result-boundary check assumes trusted native adapters and
  does not establish exclusive access, linear owners, transfer or last-use cleanup.
- Managed values use single-thread shared reference counts. Materialized ANF
  values own; parameters and temporary call packs borrow. Retain returned values,
  stored pack/projection copies and closure captures; release locals in reverse
  creation order on ordinary exit and release each driver main result. Aliases
  of one ANF value do not create extra owners. Traverse stored aggregates and
  active sum payloads, never raw pointer pointees or Borrowed values. Authenticate
  Managed handles, keep their fields opaque, and reject managed static fields
  and untagged managed unions. Managed containers cannot hide scoped escapes.
  Native grounds borrow inputs; ordinary results are retained, while jpp.owned
  transfers an existing owned result. Native call/apply results are owned and
  callback adapters must transfer or release them. Finalizers are fixed at creation
  and release raw resources before the core releases inline managed children.
  Source finalizers retain their captured context and managed captures in the
  same header allocation; allocation failure consumes neither payload nor captures.
  Reject scoped borrows in erased finalizer captures and require a nothing result.
  Ordinary source fields are immutable; explicit references preserve shared
  mutation and identity, including inside callable captures. Validate owning
  result layouts during typing/reflection, not only at retain/release execution.
  See design/memory_model.md. Cycles, concurrent counts, last-use optimization,
  exclusive access and arbitrary native alias safety remain outside this contract.
  See design/managed_values.md; tests/owned_matvec keeps array/view algorithms in
  source and uses native leaves for allocation and checked memory access.
- Base.Memory owns dynamic buffer elements as well as their allocation. Its
  initialized prefix is private until construction succeeds; failure drops that
  prefix in reverse order, including control-block allocation failure. Writes
  retain new contents before releasing old contents. Exact initializer result T
  is data; otherwise finite E!T is the explicit fallible-construction protocol.
  Reassemble only compatible dispatched sum branches on replacement, without
  implicit scalar conversion. Reject refined error names that could target more
  than one nested error layer; exact typed constructor data preserves its layers.
  Views share the full backing and validate ranges;
  native read/write validate metadata and bounds. Keep allocation-time allocator
  identity, authenticate buffer types, preserve scoped escape checks through
  stored elements, and leave test counters/failure injection in tests. Generic
  initialized storage is a library adapter, not a compiler array representation.
  Keep construction, rollback and destruction sequencing in jpp. Native leaves
  provide allocation, checked slot operations and representation/type facts;
  reusable bounded iteration and captured finalizers belong to generic machinery.
  Postfix indexing is ordinary `[](receiver, indices...)` dispatch with
  once-only evaluation in written order. Lower brackets to that call while
  parsing; never add a privileged array operation or an index-base setting.
  Brackets are structural and need no syntax declaration, but `[]` is lexically
  declared like any word. Prefix bracket construction, named index sections and
  indexed assignment remain OPEN; reject them rather than assign a meaning.
  Generic tryFoldRange owns its last successful state, returns failure status
  separately, and acquires each next state before releasing the previous one.
  Keep bounded traversal stack and ordinary callback dispatch/refinement rules.
- Local `name = expression` bindings are immutable aliases of ANF values.
  Preserve evaluation once and in source order, type identity, and the
  method-wide sequential binding environment. Rebinding and forward uses
  are frontend errors; mutable assignment remains unbuilt. Local callable values
  apply directly and must never fall back to a same-spelled module word.
- `do` blocks construct callable structs and pass them as argument one. Their
  anonymous body is fixed; actual invocation packs determine its specialization.
  Preserve shallow immutable captures, static facts, original lexical homes and
  the effective caller-first context at construction. Later receiver contexts do
  not enter the callback. Named functions/operators pass directly and capture
  that same dispatch context at body evaluation, including for internal calls;
  `bindword(name)` is an optional compatible spelling. Keep canonical word
  identity separate: exact word patterns preserve the actual callable, while
  explicit `::type` inputs project its identity. Module aliases acquire context
  at body use; forwarding/local aliases never rebind it. Callback scopes are separate,
  but signature-name and unused-input rules remain the same as methods.
  Reflection makes captured contexts observable: conservatively retain full
  contexts before reachable callable construction. Nested bodies participate in
  dependency/member/declaration checks even when never invoked. `Base.Reflection`
  queries the execution resolver, never a parallel matcher. Keep selection,
  return typing and universal contracts distinct; unresolved runtime word branch
  analysis reports incomplete. See `design/callables.md` for remaining limits.
- `src/ast.zig` describes the intended AST but is not yet consumed by
  jppc. `spike/jpp.zig` retains the historical encoding needed by the
  tail-call probe; it is not the active runtime. The obsolete emitter and
  hand-transpiled demos live in git history. See `RUNNING.md` for the probes.
- Regenerate `gen/` and `tests/.gen/` through the build. Edit their source
  inputs rather than generated files; do not commit build artifacts.

## Validation

For compiler or semantics changes, run `zig build test`. It includes inline
machinery tests and every language case. Run `zig build demo` when changing
the default transpilation or execution path. Run `zig build probes` when
changing a mechanism covered by those probes.

Each language case is a folder under `tests/`, with a `test.md` explaining
the promise. Root modules defining `main` are separate programs with fresh
contexts. Use `using Base.Test` (or `using Base`) and `check` for assertions.
A case with `expect.err` must fail compilation with the specified diagnostic substring;
making it compile is a regression. Add meaningful coverage for changed
behavior and update the promise catalog when needed. Documentation-only
changes need a consistency review, not a repeated full test run.
Frontend rejection cases use `expect.transpile.err` instead: jppc must fail
with the specified substring, and no Zig compilation is attempted.

## Working style

Complete the requested work within its scope, using reasonable assumptions
for routine choices. Ask when an answer would change semantics or scope.
Keep explanations concise and distinguish verified results from inference.
Inspect existing edits before changing files and preserve work outside the
task. Run the relevant checks once after the final change; repeat only for
new changes, failures, or unresolved concerns. Report what changed, the
checks performed, and any remaining limitations.

Use commit history as project memory. Commit completed, coherent increments;
prefer short, memorable subjects that capture the concrete idea, such as
"Methods become switches". Keep messages concise; add a brief body only when a
decision or limitation is needed to understand the change later.
