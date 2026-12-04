# tests/ — the language's promises, as executable claims

Each folder is a CASE: a complete jpp tree whose PROGRAMS validate
one language aspect. A program is a root module that defines `main`
(filename is free). Assertions run in the language: `using Base.Test` (or `using Base`) and
`check(name, got, want)` printing `ok <name>` / `FAIL <name>: got X
want Y`. Check names name the ASPECT, never the probe data. `check` is source:
it compares with the ordinary `==` word, so both values share a type that has
an `==` method in the calling context.

Start with [log labels](log_labels/test.md) for grouped enum dispatch and typed
defaults, [file-header errors](error_dispatch/test.md) for success/error dispatch,
or [packet routing](value_guard_variant/test.md) for tagged-union guards. These
examples state the application problem and expected outcomes before explaining
the machinery. Small rejection cases deliberately fail; their test.md names the
missing rule or invalid operation.

[Independent log records](enum_demand/test.md) shows where enum tables belong:
a generic coordinator keeps twelve levels runtime and invokes independent
classifiers. It does not enumerate their Cartesian product.

The [readability review](READABILITY.md) records the review of all 147 original
cases and the deliberate complexity retained in mathematical examples.

**Why more than one program?** `using` is the module's root context.
A nested call still accumulates, so two worlds cannot share one
`main` without leaking each other's imports. The harness starts a
fresh context at each program — libraries are shared files; worlds
are separate roots. Contrast cases (`override`, `depth_override`)
are two programs, same calls, different `using` lists.

**Self-judging, one artifact (unix):** jppc emits a single `run.zig`
per case. Each program runs under its own STATIC; failed checks
count themselves; a contrast case prints `[case/world] PASS|FAIL`
then `[case] PASS — N programs`. Exit 0/1. No separate judge, no
output oracle. `zig build lang-tests` walks `tests/` (no list to
edit) and trusts exit codes. Adding a case = one folder.

**Negative cases (error promises):** a case folder containing
`expect.err` never runs — the promise IS a compile error. jppc
transpiles it, then the harness compiles `run.zig` EXPECTING failure;
the file's content is the substring the error must contain. The
build step judges here (a program cannot self-judge its own refusal
to exist); compiling successfully FAILS the case.

**Frontend rejection cases:** `expect.transpile.err` instead requires jppc
to exit 1 with the specified substring. These cases test lexical syntax and
normalization errors before generated Zig exists. Use one failure-stage
marker per case; both stages are included in `zig build test`.

Cases: `dispatch` (selection + the specificity ladder, as values),
`caller_context` (generic arithmetic with explicit providers and explicit
Base imports), `override` (position shadowing through a library),
`depth_override` (surgical override through two
modules), `context_flip` (opposite orders, flipped winner),
`folder_modules` (facade, wildcard siblings, dotted addressing),
`where_gate` (predicate gates on `where`, the gated binder's rung, gate
composed with binder identity), `order_injection` (one `<:` fact cures a
gated clash — this folder is `where_gate_clash` plus a single line),
`order_refines` (the same edge injected from a separate module; reverse
it and the winner flips), `order_variables` (`<:` over variables ranging
over classes; a specific fact overrides a general rule by rank, not by
position), `lattice` (a diamond: one class below two incomparable
classes, which no single-inheritance tree can express), `lattice_bridge`
(the caller closes a gap in someone else's order with one fact),
`pred_join` (predicates defined as joins/meets of other predicates;
`||` and `&&` as ordinary words, and their precedence),
`ambiguity` (negative: same-module crossing errors at the call),
`where_gate_clash` (negative: overlapping gates, no edge declared),
`lattice_gap` (negative: an authored chain does NOT conduct across a
class with no method of its own),
`export_gate` (negative: an unexported word is invisible).

`export_using` checks the import-and-re-export shortcut through chains, facades,
cycles, wildcard siblings and automatic folder aggregation. Methods retain
their private homes, constants retain native identity, required words remain
requirements, and infix/macro interfaces arrive before body parsing. Overlapping
exports and repeated imports are idempotent.
Leading-dot paths resolve from the source file's folder and share identity with
their absolute spelling, including root paths, cyclic siblings and wildcards.
`export_using_private` and
`export_using_facade` reject private or facade-hidden calls;
`export_using_required` rejects a requirement without an implementation, and
`export_using_unknown` rejects an unknown import path in the frontend.

Binary-word declarations have their own syntax promises. `binary_keywords`
checks authored precedence and association, identifier and punctuation words,
prefix/callback uses, guards, source evaluation order, explicit parentheses,
and unchanged standard grouping. `binary_conflict`, `binary_precedence`,
`binary_associativity`, `binary_reserved`, `binary_late`, `binary_malformed`
and `binary_unknown_directive` reject invalid declarations.
`binary_nonassoc`, `binary_mixedassoc` and `binary_mixedassoc_right` require parentheses for conflicting
same-precedence chains. `binary_undeclared` rejects infix syntax without a
declaration; `binary_missing_word` proves syntax supplies no implementation or
lexical word declaration. `binary_imports` carries syntax with exported words
through imports, facades, reexports, cycles and wildcard aggregation while
retaining lexical grouping and ordinary caller overrides. `binary_private_syntax`
rejects syntax leaked from a private word; `binary_import_conflict` rejects
incompatible declarations exposed by imports, and `binary_wildcard_conflict`
checks the same rule through a sibling aggregate. An unused aggregate cannot
introduce such a conflict into a facade that selects only one provider.

Standard operators have the same visibility rules. `binary_standard_imports`
checks `Base`, owning leaf imports, and explicit operator reexports.
`binary_standard_custom` imports an independent `+` provider with different
precedence and associativity while unrelated Base leaves remain usable;
`binary_standard_conflict` rejects importing it alongside `Base.Arithmetic`.
`binary_standard_missing`, `binary_standard_local`, and
`binary_standard_unrelated` reject infix `+` without imported or authored syntax,
including when a local method exists. `binary_standard_narrow` and
`binary_standard_hidden` reject syntax leaking through private dependencies or
helper reexports. `binary_standard_caller` rejects attempts to supply a library's
syntax through its caller context. Standard binary syntax has no implicit
global prelude.

Direct source macros RUN. `macro_definitions` covers forward
`@name(params) = body` definitions,
ordinary same-spelled runtime methods, fixed/rest overloads, imports and explicit
`@macro(name, handler)` mapping, plus return annotations, private signature
predicates, macro calls in ordinary/direct-definition guards and interface
discovery after multiline callback signatures. `macro_direct_punctuation`
covers direct `@.`
and `@+` definitions/invocations. `macro_definition_nested`,
`macro_definition_name`, `macro_definition_parameters`, `macro_registration_late`
and `macro_definition_conflict` reject nested definitions, invalid names or
signatures, late explicit mappings and incompatible direct/mapped registrations.
`decimal_lexing` separates decimal tokens from imported dot syntax and checks
numeric projection chains without treating selectors as decimals.
`macro_transform` covers raw operands, source handler dispatch, syntax inspection,
literal/pack/call construction and dropped runtime effects. `macro_hygiene`
checks fresh bindings, once-only evaluation and explicit caller capture.
`macro_hygiene_nested` preserves those guarantees across later expansion rounds.
`macro_closure_dependencies` retains private aliases and predicates used only
in callback signatures. `macro_order` exercises ordinary predicate applicability,
authored order and accumulated dispatch context inside the expansion host.
`macro_imports` carries registrations through facades, reexports and cycles while
preserving the handler's declaration context; `macro_private` rejects importing
a private registration through an exported helper. `macro_members` exercises
the source-defined `Base.Member` dot macro, named/numeric selectors, receiver
evaluation, chained projections and projected calls. `macro_member_missing`
requires an explicit imported member interface. `macro_missing`,
`macro_conflict`, `macro_result` and `macro_stage_cycle` reject absent or
conflicting registrations, non-expression results and unfinished handler-stage
cycles. `macro_handler_missing` rejects a registration lacking a local ordinary
handler even when unused. `macro_infix` applies name operand mode to an ordinary
custom infix spelling; `macro_infix_mode_conflict` rejects incompatible imported
operand modes and `macro_name_right` rejects right association for a single
literal selector. [The macro contract](../design/macros.md) records the staged host,
constructor interface and remaining quotation limits.

The declaration and type-value boundary cases are `declaration_names`,
`type_values`, `type_bindings`, `undeclared_order`, `unused_input`,
`unused_ground`, `unused_untyped_ground`, `unused_anonymous`, `any`, and
`unbound_where`. They separate lexical definitions from fresh variables,
allow unused annotated inputs while rejecting unused unannotated inputs
(including `_`), and preserve comptime type identity through binding and
calls. `order_type_only` and
`order_bool` reject invalid order queries/answers; `order_negative` checks
negative facts and context position. `pointwise_gap` rejects dominance with
an incomparable coordinate; `gate_conjunction` checks every conjunct.
`order_cycle` diagnoses a strict cycle with no maximum.
`collapse_dependencies` keeps a losing method needed for another decision.
`collapse_imports` keeps caller overrides needed behind deeper imports
without making those imports visible early. `ground_records` preserves runtime
data, static type fields, and runtime branch inference across ground boundaries.
`private_helpers`, `private_downstream`, and `folder_scope` test lexical
privacy and declaration homes through module aggregation. `equality_scope`
checks the same import rule for equality gates; `undefined_export` now proves that a declaration-only export does not invent
an implementation. The old rejection of all export-only words was superseded.

`Any` is an ordinary predicate from Base.Any, also exported by the Base facade. `any` checks direct calls, retained
types, predicate rank, and the authored Base order. `any_override` and
`any_shadow` check caller overrides and source-tree replacement;
`any_order_gap` and `any_unimported` reject hidden order and builtin names.

[checkout](checkout/test.md) is an application case study: twenty source
modules, twenty baskets in two contexts, and 161 assertions covering
discounts, rounding, delivery, tax, records, and accounting identities.
It uses explicit Base imports, immutable bindings, tuple basket storage, named
quote construction and surface field access. Domain imports and deep policy
overrides remain explicit. Rest capture now supports zero/one/many heterogeneous
physical and digital lines. Nominal record declarations remain unbuilt.

`base_import` compares explicit Base, caller overrides, import position,
and priority through deeper imports. `base_shadow` replaces the
foundation; `base_missing` and `base_mixed` reject hidden implementations and
implicit promotion. `module_encoding` keeps case, dotted-path, and underscore
identities distinct and prevents source modules from overwriting the runtime.

`local_bindings` tests evaluation once, effects in source order, aliases of
type and record values, discarded results, and nested blocks. Frontend cases
`binding_duplicate`, `binding_parameter`, `binding_type_parameter`,
`binding_forward`, and `binding_self` pin invalid binding forms. `binding_call`
rejects applying a non-callable local value at compilation.

`do_blocks` exercises callable structs, first-argument do notation, generic
invocation, nested/returned captures, private homes and context isolation.
`do_types` covers annotated/named/rest inputs, type captures, exact value patterns
and callback scopes. `do_enum` keeps generic enum transport runtime while allowing
type-selection demand through callback inputs and captured values consumed within
the callback. `do_captured_type_escape` records the unsupported escape of a type
selected by an enum hidden inside a callable environment.
`do_no_fallback` prevents an invalid callback from retrying a less preferred
receiver method. `do_member` and `do_undeclared` validate dormant callback bodies;
`do_scope_leak` rejects escaping body locals. `do_guard_undeclared` preserves
lexical validation in unused guards, while `do_guard_runtime` rejects evaluating
a runtime callback in a guard.

`reflection` describes callable provenance, captures and contexts, then inspects
the real resolver's candidates, winners and rejection evidence without invoking
the callback. Missing and ambiguous selections are ordinary query results;
`returnType` checks the selected body's type separately. Runtime word branch-plan
reflection remains incomplete and is explicitly reported as such.
`reflection_pack` rejects a return-type query without an argument pack.

`callable_values` passes named functions and operators directly, including
`F(twice, 3)` and `sort(<, V)`. Named callbacks and equivalent do blocks agree
despite receiver-only comparison and internal policy overrides. It covers
Base scalar comparisons, aliases, forwarding, private callbacks, reflection,
runtime type-selection composition, and generic open-enum transport.
`callable_identity` preserves exact word patterns, ordinary Function membership,
predicate/order identity and explicit `::type` views across distinct captured
contexts, module aliases, returned references, and pack storage.

[Runtime inner products](runtime_inner/test.md) use tensor/quantum computation
to expose a language gap: runtime dimensions need Boolean method selection.
`bool_dispatch` covers exact literal/constant patterns, guards, caller position,
generic forwarding, independent decisions, intermediate types, callbacks and
reflection. `bool_missing`, `bool_ambiguity`, `bool_callback_mismatch`,
`bool_callback_runtime`, `bool_order_pattern`, `bool_named_literal` and
`bool_annotated_literal` pin compilation/frontend boundaries. Arguments remain
eager; exact callback entries still require known facts.

`fixed_array` checks source tuple-backed storage and Collection traversal, evaluation order and
callback return inference. Its `fixed_array_*` rejections pin shape, homogeneous
construction, empty inference, callback-array and accumulator-type constraints.
`linear_algebra` checks independent real/complex results and tensor indexing;
`linear_algebra_shape` and `linear_algebra_scalar` reject incompatible dimensions
and implicit promotion. `quantum` checks basis ordering, phase, Bell correlations
and CHSH. Runtime-sized immutable storage and general tensors remain open.

`scoped_resource` connects source do blocks to `Base.Scope.withResource`.
It checks delayed acquisition, request forwarding, scalar and independent
pointer-backed results, finite acquisition/body errors, reverse nested cleanup,
caller-selected callbacks, and an outer borrow returned through an inner scope.
`scoped_escape`, `scoped_nested_escape`, `scoped_closure_escape`,
`scoped_error_escape` and `scoped_reborrow_escape` reject current-region result
dependencies. `scoped_projection`, `scoped_splat`, `scoped_static_projection`
and `scoped_tuple_extraction` prevent source extraction of raw borrow fields,
including unused static member paths and ordinary tuple helpers.
`scoped_cleanup_result` rejects non-void release callbacks.
`scoped_acquire_error` and `scoped_acquire_type` require a possible runtime owner;
`scoped_acquire_anyerror` and `scoped_body_anyerror` require finite error sets.
These are structural result-boundary checks with trusted native adapters, not
general alias analysis or linear ownership.

[Runtime matvec](runtime_matvec/test.md) drives that scope boundary with real
allocation and source row contractions. It exercises runtime rectangular shapes,
offset/strided/transposed views, empty axes, output reuse, shape and alias
rejection before writes, acquisition/body errors, caller-selected pooling and
allocator leak checks. The fixture's native view checks do not choose a general
array ABI, prove arbitrary disjoint strides, or establish transferable owners.

[Owned matvec](owned_matvec/test.md) takes the next step: ordinary `y = A * x`
returns a managed vector. View records, constructors, runtime generation,
transpose, row extraction and contraction live in source. Runtime/empty shapes,
returned views and closures, shared mutation, output reuse, alias rejection,
explicit errors and final allocator cleanup exercise the new lifetime model.
This workload's source loops still use annotated recursion. The bounded
`Base.Iteration` primitive below now offers a path to replacing that traversal;
a general tensor ABI remains open.

`managed_values` isolates automatic shared ownership across aliases, aggregates,
projections, closures, active sums, native returns and generic array callbacks.
It checks exactly-once finalization and no allocator leaks. `managed_main_result`
and `managed_multi_main_result` require the generated driver to release each main
result before judging checks. `managed_projection` and `managed_splat` reject
unbranding a handle; `managed_static_value`, `managed_static_field` and
`managed_untagged_union` reject unsupported storage. `managed_reborrow` prevents
passing a managed handle as a scoped lease; `managed_scoped_escape` and
`managed_scoped_container` preserve scope escape checks through owned containers.
The contract uses single-thread reference counts and shared mutation, with native
adapters responsible for raw resources and explicit transfer results.

`memory_model` checks immutable transformed fields, a still-usable input,
explicit mutable reference identity, returned stateful callable captures, cleanup
on success/error return, and a second entirely source-defined storage provider.
`memory_reflect_union` and `memory_reflect_static` reject invalid owning result
types during reflection even though the functions are never executed.

`managed_finalizers` stores source callbacks as finalizers, retaining their
creation context and managed captures through the last owner's release. It
checks captured/payload aliases, allocation failure and allocator cleanup.
`managed_finalizer_borrow` rejects scoped borrows hidden in erased finalizer
captures; `managed_finalizer_result` requires cleanup to return nothing.

`iteration` exercises explicit `Base.Iteration.tryFoldRange`: bounded traversal,
ordered indices, empty input, callback contexts, owned state replacement and
early failure with the last successful state available to source cleanup.
`iteration_callback_type` and `iteration_callback_anyerror` reject changed
state types and open failure sets. Ordinary calls acquire no implicit error
propagation from this library protocol.

`memory_owned` exercises `Base.Memory` with managed, record and closure elements:
replacement, self-replacement, surviving reads/views, shared mutation and failed
construction. `memory_failures` forces payload and ownership-header allocation
failures, checks reverse prefix cleanup, and tests empty and large runtime-sized
buffers. `memory_sums` distinguishes error-valued elements from constructor
failure and reconstructs dispatched sum branches during replacement. Debug
allocators and finalizer counts verify storage and owned contents are released.
`memory_initializer_type`, `memory_initializer_anyerror`, `memory_initializer_error`,
`memory_element_type`, `memory_write_type`, `memory_write_ambiguous_error` and
`memory_scoped_escape` reject invalid callback results, non-runtime elements,
unsupported open failures, element conversion, ambiguous nested error layers and
escaped scoped dependencies.
Construction, rollback and finalization are source algorithms using the generic
bounded fold; native leaves supply allocation and checked slot operations.
`derived_order` gives a type only `<` and `==`; Base's source compositions
supply `>`, `<=`, `>=`, membership, `check` and a library's choice, and a second
program flips all of them by replacing that one `<` method.

`indexing` checks postfix `a[i, j]` as the ordinary call `[](a, i, j)`:
evaluation order, chaining, splats, type-valued indices and three coexisting
providers. `indexing_context` flips a caller's convention through a library that
only declares the word. `indexing_undeclared` and `indexing_missing` show that
syntax supplies neither a declaration nor a method; `indexing_prefix`,
`indexing_named`, `indexing_do` and `indexing_unclosed` pin frontend boundaries.
Array construction and multidimensional shape remain separate layers.

## Promise catalog and coverage

| # | Promise (README ref) | Covered today | Boundary tests to write |
|---|---|---|---|
| 1 | Specificity ladder: exact type value > exact input type > pred > bare; dominance, never sum (§4, §9) | `type_values` (type value versus input type); `dispatch` (exact/predicate); `where_gate` (long and short predicate spellings, authored Any fallback); `any` (predicate above bare); `pointwise_gap`, `gate_conjunction`; machinery tests (bar lattice, full ladder) | — |
| 2 | Ambiguity: same-module crossing = comptime error at the call; intersection cures (§9) | `ambiguity`, `cycle_local_ambiguity`, `where_gate_clash`, `pointwise_gap`, `order_cycle` (negative cases); machinery tests | — |
| 3 | Ordered context: position breaks ties; flip flips (§1, §9) | `override`, `context_flip`, `cycle_ambiguity`, `cycle_facade_ambiguity`; machinery tests | — |
| 4 | Context accumulation: caller ahead, callee STATIC behind (§1) | `depth_override`, `caller_context`, `equality_scope` | direct extendAll-ordering test |
| 5 | Depth overrides: surgical, unlimited (§1, §10.5) | `depth_override`, `collapse_imports`; `checkout` (4+ levels, discount and freight overrides at different depths) | recursive call graphs |
| 6 | Delegation `M.f` (§1) | machinery tests | surface `M.f` (parser) then a case |
| 7 | Collapse: resolving module owns the instance (§9) | `collapse_dependencies`, `collapse_imports`, `checkout`; machinery tests | symbol-hash stability once hashes land |
| 8 | Exports gate everything (§1) | `export_gate`, `private_downstream` (negative); `private_helpers`; machinery tests (fixture) | `M.f` qualification path once surface lands |
| 9 | The `<:` order word (§9) | `order_injection`, `order_refines`, `order_variables`, `order_negative`, `type_bindings`, `lattice` (diamond), `lattice_bridge` (caller closes a gap); machinery tests (7 ironing cases) | transitive closure: `lattice_gap` pins that there is none, and that the gap is an ambiguity |
| 16 | Operators are ordinary words: infix syntax follows export and using (§4) | `binary_keywords`, `binary_imports`, `binary_standard_*` (declarations, grouping and visibility); `pred_join` (`\|\|`, `&&` and precedence); `value_equality` (`==`); `base_import`, `base_shadow`, `base_missing`, `base_mixed`; `checkout` (Base arithmetic); machinery tests (`+` shadowed) | more widths and promotion |
| 10 | Binder: packs, named args (§4) | named_arguments, named_specificity, named_context, named_instances; varargs, varargs_dispatch, varargs_forward; binderprobe | defaults |
| 11 | Demand-driven enum tables and injected variant tables (§4) | native resolver tests; enum_demand; variant_dispatch; variant_static; enum_members; dwarf_offsets; enum_pattern_*; json_dispatch; variant rejection cases, enum_open, enum_missing_member, enum_member_non_enum | arbitrary static pattern expressions; general result joins; optimal decisions for interacting inputs |
| 12 | Parametric type-words (§4) | vecprobe (spike) | surface braces |
| 13 | Folders are modules: facade, wildcard, dotted (§1) | folder_modules, folder_scope, cycle_folder, private_helpers | binary artifact boundaries |
| 14 | Tier invariance (§9) | — | needs tier infrastructure |
| 15 | Library resolution: modules from `Base/`, tree shadows Base | all check-based cases; `base_import`, `base_shadow`, `base_missing`, `any_shadow`, `module_encoding` | — |
| 17 | Defined signature names require lexical definitions/imports | `declaration_names`, `undeclared_order`, `undefined_export`, `static_bindings`, `enum_pattern_*` | general static application |
| 18 | Annotated inputs may be unused; anonymous universal predicate inputs use `<:Any` | `unused_ground`, `any` (positive); `unused_input`, `unused_untyped_ground`, `unused_anonymous` (negative) | richer pattern syntax |
| 19 | Type values and bound return types survive calls | `type_values`, `type_bindings`; machinery pack test | general static computation and braces |
| 20 | Every where variable must bind somewhere | `unbound_where` | arbitrary where expressions |
| 21 | Ground inference preserves runtime data and intentional static fields (§7) | `ground_records`; `checkout` (native record pipeline and void statement emission) | richer record surface |
| 22 | Immutable local bindings alias ANF values (§6) | `local_bindings`, `checkout`, `do_blocks`; `binding_*` rejection cases | typed local annotations |
| 23 | Module constants and native member paths preserve lexical identity | `static_bindings`, `dwarf_offsets`; `static_binding_*` rejection cases | calls/callable construction in static initializers |
| 24 | Value qualifiers use known branch facts, ordinary predicates and classifier comparisons | `log_labels`, `enum_guard_order`, `enum_guard_runtime_ambiguous`, `value_guard_variant`, `value_guard_static`, `value_guard_named_type`; guard rejection cases | runtime numeric intervals; correlated inputs; whole-rest guards |
| 25 | Native error sets/unions inject exhaustive tables and rejoin compatible results | `error_dispatch`; `error_*` rejection cases; native join tests | open anyerror dispatch; unrelated success-type joins |
| 26 | Equality and finite membership remain ordinary library words | `value_equality`, `log_labels`, `error_dispatch` | mixed numeric promotion; general record/collection equality; predicate factories |
| 27 | Do blocks retain creation context and infer inputs at each direct invocation (§6) | `do_blocks`, `do_types`, `do_enum`; `do_arity`, `do_annotation`, `do_unused`, `do_undeclared`, `do_duplicate`, `do_no_fallback`, `do_member`, `do_scope_leak`, `do_guard_undeclared`, `do_guard_runtime`; frontend `do_forward`, `do_rebind`, `do_parameter_syntax`, `do_bindword_local`; `do_captured_type_escape` | captured-type annotations, dotted callback value patterns; general callable structs and call-once ownership |
| 28 | Reflection is structured evidence from the actual resolver (§5) | `reflection`, `reflection_pack`; native resolver/reflection tests; ordinary ambiguity tests retain strict errors | complete runtime word branch plans, general AST quotation, external inspection protocol |
| 29 | Named functions/operators are callable in their passing-site context, with stable canonical identity (§6) | `callable_values`, `callable_identity`; native identity-view tests | general callable equality; module-scope callable construction |
| 30 | Boolean patterns use the ordinary finite-dispatch resolver, preserve runtime forwarding and join branch results (§4) | `bool_dispatch`, `runtime_inner`; Boolean rejection cases; machinery tests | runtime integer intervals and correlated facts; full reflected branch plans |
| 31 | Numerical algorithms compose through source callbacks with explicit storage adapters | `fixed_array`, `linear_algebra`, `quantum`, `runtime_inner`, `runtime_matvec`, `owned_matvec`; shape/scalar rejection cases | migrate array traversal to bounded folds, source type construction and tensor fusion |
| 32 | Scoped resources clean up once and reject current-region borrowed results | `scoped_resource`; `scoped_*` rejection cases; native scope tests | arbitrary native escapes, dynamic affine permissions, panic/cancellation semantics |
| 33 | Source values automatically retain managed contents and release on ordinary exit (§6) | `managed_values`, `managed_main_result`, `managed_multi_main_result`, `owned_matvec`; `managed_*` rejection cases; native ownership tests | cycles, threads, last-use elision, unique ownership and exclusive mutation |
| 34 | Typed buffers own stored elements, shared views and partial-construction cleanup (§6) | `memory_owned`, `memory_failures`, `memory_sums`; `memory_*` rejection cases | bracket dispatch surface, array construction/layout, resizing and exclusive access |
| 35 | Bounded folds retain their last successful state; source finalizers retain their construction context | `iteration`, `managed_finalizers`; `iteration_callback_*`, `managed_finalizer_*` rejection cases | inferred last-use cleanup and general iteration syntax |

`variant_static` preserves known results from static union arms through helpers,
named calls and rest forwarding. A returned known tag needs only its selected
method at the next call. Runtime effects execute once, while runtime payloads
remain data even alongside static coordinates.

`enum_members` selects defined members from known enum types, including through
type-returning calls and local aliases. Static values and enum owner identity
survive forwarding. `enum_missing_member` and `enum_member_non_enum` reject
undefined members and invalid owners.

`static_bindings` covers native namespaces/public constant members, module value
bindings, enum aliases, repeated fixed patterns, sparse native tags, lexical
declaration homes, forward value dependencies, facades, re-exports, identical
aggregate values and public import-cycle units. Its negative companions reject
private access, rebinding, value/method collisions, differing aggregate values,
value cycles, builtin replacement, calling constants and unstaged initializers.
`enum_pattern_member`, `enum_pattern_missing`, `enum_pattern_owner` and
`enum_pattern_order` enforce declared cases even in unused signatures, runtime
coverage, native owner identity and the type-only order word.
[enum_pattern_missing](enum_pattern_missing/test.md) illustrates runtime coverage
with a log viewer: labels exist for error, info and debug, but the forgotten
warning label makes compilation fail. Its explanation shows the one-line fix.

`dwarf_offsets` replaces a real binary-reader switch with composed width and
endianness methods. It uses native enums through Base.Zig, covers all four runtime
combinations and native error results, and verifies single producer evaluation,
cursor advancement, static type selection and a nested caller audit override.
Its composed `readUnsigned(reader, offsetType(format), endian)` body still works:
the need for a comptime offset type brings the format decision into that body.

`enum_demand` keeps twelve independently processed enum fields runtime until
their individual classifier calls need a case. Its guard witness requires
comptime execution, and producer counters enforce evaluation once. Named/rest
forwarding, interacting cases and pruning after known false facts exercise the
coordinate mapping. `type_selection` decodes native 32/64-bit offsets while
keeping unrelated log policies runtime through the type-producing call.
Its `open_transport` program forwards an unnamed value of
a non-exhaustive native enum without requesting enumeration; `enum_open` still
rejects case-sensitive dispatch on such a type. Tagged unions and native error
inputs retain eager refinement; genuinely interacting enums can still require
combinations.

`log_labels` checks every log level, a boolean qualifier, an explicit string
comparison, exact-case specialization, a typed default, a nested caller policy,
known-case-only coverage and input producers evaluated once. `enum_guard_order`
checks direct predicate precedence, conjunction and named argument alignment
across all four runtime levels as well as known cases.
`enum_guard_missing` preserves full runtime coverage. `enum_guard_ambiguous`
rejects overlapping qualifiers for a known case; `enum_guard_runtime_ambiguous`
rejects an ambiguous error-level branch even when the runtime fixture returns
info. Needed splits therefore retain all-arm ambiguity checks. The remaining
guard negatives enforce boolean results, lexical declarations, known inputs and
the single-fixed-input scope.

`value_guard_multi_input`, `value_guard_rest` and `value_guard_runtime` are
general guard limits, not enum behavior. The first compares account-number
values, not their int64 types. These cases record current implementation
boundaries; they do not ratify a permanently unary guard language. General
predicates on several known bound types are also still unimplemented.

`value_guard_named_type` preserves named predicate arguments; `value_guard_named_multi`
rejects a named comparison over two inputs instead of silently interpreting it
as legacy type equality. `value_guard_static` selects sensor configuration from
known integer/float thresholds. `enum_guard_member`, `error_guard_member` and
`enum_body_member` reject misspelled members in unused methods: projections from
known module values are lexical declarations, independent of execution.

`value_guard_variant` routes packet variants using their known types/tags while
leaving the payload for the chosen method. `value_guard_payload` rejects runtime
payload inspection during matching, and `value_guard_runtime_state` rejects
freezing mutable runtime policy into the dispatch table.

`error_dispatch` handles a byte or a native reader failure through ordinary
methods. It checks finite set groups and predicate qualifiers, shared native error
identity, known/error-only arms, named/rest forwarding, caller overrides, input
evaluation once, and a header validator that adds a new error to the result.
Native error-set/union joins retain compatible payloads without mixed numeric
promotion. Runtime anyerror and missing possible outcomes are rejected.

Lexical call/gate validation and export-only declarations now RUN. Typed input/
result contracts remain OPEN. `declaration_tunnel` and repaired `override` prove
source-visible requirements with caller-selected implementations;
`undeclared_call`, `undeclared_unused_call`, and `undeclared_gate` reject missing
names before instantiation. `reexport_chain`, `reexport_hidden` and
`reexport_empty_cycle` check forwarded implementations, privacy and empty cycles.

New pack promises:

- `pack_values`: empty/singleton/grouping, heterogeneous and named values, static
  projection, canonical named identity, and source-order effects.
- `pack_static`: non-type static fields survive projection, packing and calls;
  static results do not remove preceding runtime effects.
- `named_arguments`, `named_specificity`, `named_context`, `named_instances`:
  name-based binding and dominance, gates, deep caller overrides, and actual
  bound pack identity independent of permutation/runtime data.
- `named_missing`, `named_unknown`, `named_to_positional`,
  `positional_to_named`, `named_crossing`, `named_type_mismatch`: compilation
  rejects missing/extra fields, cross-fill, competing maxima and inconsistent
  explicit/inferred type witnesses.
- `named_duplicate`, `named_anonymous`, `pack_duplicate_field`, `pack_malformed`:
  frontend grammar and duplicate-label boundaries. `pack_missing_field`,
  `pack_out_of_bounds`, `pack_non_record`, `pack_empty_tail`: invalid projection
  and tuple operations fail during compilation.

Rest/splat promises:

- `varargs`: positional/named capture and construction, type values, uniform T
  versus independent predicate membership, empty witnesses, and named identity.
- `varargs_dispatch`: fixed/rest coverage, named coordinates, authored order,
  and shape tie-breaking; `varargs_empty_ambiguity` and `varargs_crossing` reject
  empty-rest and crossing maxima.
- `varargs_forward`: deep overrides, static forwarding, producer order, bound
  identity, and multiline library functions (the grammar is shared with main).
- `varargs_scale`: separate 0/1/2/8/32-element reductions; `varargs_binary_gap`
  pins the missing binary-operation diagnostic.
- `varargs_empty_unbound`, `varargs_uniform_mixed`, `varargs_type_mismatch`,
  `varargs_predicate_reject`, `varargs_sections_mismatch`, `varargs_named_type`:
  failed element constraints and type witnesses. `varargs_named_empty_ambiguity`
  checks the empty named-rest boundary. `varargs_type_pack_witness` rejects
  treating a rest of type values as one where-bound type.
- `splat_non_pack`, `splat_named_to_positional`, `splat_positional_to_named`,
  `splat_duplicate`: expansion boundaries; `varargs_not_last`,
  `varargs_two_named`, `splat_labelled`: frontend grammar boundaries.

Module promises now include `base_folder`, explicit facade/wildcard cases,
`folder_collision`, and `cycle_*` cases. Mutual imports share a public interface
while keeping local-before-import precedence and authored import order from the
caller's first entry. `cycle_ambiguity` and `cycle_facade_ambiguity` now succeed:
crossing methods in different cycle members use context position. Reversing the
entry reverses their winner; specificity and caller overrides still take priority.
`cycle_local_ambiguity` rejects competing maxima within one source module.
Private names remain file-local, and package facades control exports.
Each case's test.md specifies the exact positive or negative boundary.

The build regenerates trees and reruns negative compilation checks; cached
process results must not conceal edits to source cases or the copied machinery.

Shared foundations used by Memory have separate cases: `integer` checks ordinary
arithmetic, wraparound and comparisons across signed and unsigned widths;
`reflection_types` checks static type facts without executing callbacks;
`value_operations` checks explicit runtime staging and the nothing value;
`value_runtime_type` and `value_runtime_comptime` reject values without a
runtime representation or chosen integer width.

## Where machinery tests live

NOT here. `tests/` is the language suite — cases only. Machinery-level
promise tests are INLINE in `src/jpp.zig` (zig convention), including
collapse, delegation, and export gating (cross-file fixture:
`src/mixed_vis_fixture.zig`). A machinery test migrates to a case when
the surface learns to express its promise.

The original [resource-scope experiment](../design/resource_scopes.md) is a native probe
under `spike/`, run with `zig build scope-probe` or `zig build probes`. It checks
dispatched cleanup with Zig defer, errors, nesting and caller overrides, plus a
compile rejection for fallible cleanup. Its raw native callback API still allows
an escaping slice descriptor. The active source `Base.Scope` library adds branded
borrows, source field opacity, and recursive current-region result rejection;
`scoped_resource` and its rejection cases exercise that narrower protection.
Neither interface claims a general ownership or borrow checker for native code.

## Injected tables and serialization

- `enum_demand`: preserve runtime forwarding and independent case decisions,
  known-fact pruning, named/rest routing, producer effects once, precise type-result
  demand for direct arguments and generic open-enum transport.
- `enum_guard_runtime_ambiguous`: every arm of a needed runtime split must have
  an unambiguous winner under ordinary caller-first context and specificity.
- `variant_dispatch`: ordinary calls split tagged unions before selection;
  owner/tag identity, shared predicates and authored order, named/rest forwarding,
  static selected-arm coverage and type results, runtime union identity rejoining,
  and producer evaluation once.
- `variant_missing`, `variant_result`, `variant_runtime_type`, `variant_crossing`,
  `variant_owner`, `enum_open`: missing runtime coverage, incompatible results,
  escaping runtime-selected types, pointwise ambiguity, unrelated union identity,
  and rejection of requested enumeration over a non-exhaustive enum.
- [json_dispatch](json_dispatch/test.md): a modular serializer consuming the real
  std.json.Value. Four scalar variants share one method; arrays and objects share
  the container body and runtime cursor traversal. Two independent policy modules
  specialize strings/integers for Masked writers, including nested values. The
  default path is compared with std on all eight variants, escaping, raw numbers,
  empty containers and arrays of 0/1/8/128 elements. A bounded writer exposes the
  first failure and stops subsequent output/iteration. General error syntax and
  a full JSON library are outside this case.

Inline machinery tests also exercise plain enum value patterns, static/runtime
selection, named multi-enum tables, rest capture, delegation with separate selection
and execution contexts, and enum-value signature inclusion/intersection. Static
union payloads retain slice values; variant metadata cannot forge native identity.
