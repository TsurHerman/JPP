# Running jpp

Prerequisite: **Zig 0.16** (`brew install zig` / zig.dev). Zig is the
only compiler dependency — it hosts the transpiler, executes the language's
semantics at comptime, and compiles the artifacts.

For **VS Code / Cursor syntax coloring** and standalone local HTML previews,
see [the JPP editor extension](editors/vscode/README.md). Its optional packaging
and rendering tools use Node.js 22+; the installed grammar needs no Node setup.
For **Zed language support** (Tree-sitter highlighting, outlines, indentation,
and embedded Zig grounds), see [`editors/zed/`](editors/zed/README.md).

## The pipeline

```
tests/*.jpp --(jppc: headers/import syntax -> parse -> staged macros -> ANF -> print)--> gen/*.zig --(zig + src/jpp.zig at comptime)--> native
```

Everything through `zig build`:

| command | what it does |
|---|---|
| `zig build transpile` | transpile the default case (`tests/dispatch`) -> `gen/` |
| `zig build demo` | transpile, compile, run the default case (ok-lines + verdict) |
| `zig build test` | inline machinery tests in src/jpp.zig + all language cases |
| `zig build lang-tests` | the language cases, each self-reporting `[case] PASS|FAIL` |
| `zig build probes` | the validated spike probes (interp, enum, binder, vec, scope) |
| `zig build scope-probe` | dispatched resource scopes with Zig defer (also in probes) |

Raw equivalents (no build system): `zig run src/jppc.zig -- [src_root]
[out_dir] [zig_executable]` (discovers `.jpp` recursively; a program is a root module
that defines `main`; `Base/` modules join every tree, the tree's own
shadow them), then `zig run <out_dir>/run.zig`.
`zig test src/jpp.zig`; `zig test spike/<probe>.zig`.
The scope probe imports the active machinery as a named module; use
`zig build scope-probe` for its module wiring and negative compilation check.

Imports are explicit. `using Base` selects the public facade at Base/Base.jpp;
it includes arithmetic, scalar comparisons, boolean words, equality, isOneOf, Any, Function, Tuple utilities and check. Leaf imports such as
`using Base.Arithmetic` and `using Base.Test` select narrower interfaces.
`export using Base.Arithmetic` both imports that leaf and re-exports all of its
public names, including their syntax. The shortcut also accepts folder and
wildcard paths; a facade's public boundary still applies.
Leading-dot paths are relative to the source file's folder: Base/Base.jpp uses
`export using .Member` for Base.Member. Unprefixed paths remain absolute.
`using folder.*` collects siblings excluding folder/folder.jpp; `using folder`
uses that facade when present. Mutual imports share a public interface while
retaining local-before-import precedence from the caller's first entry; private
definitions remain file-local. Generated module/unit names use injective
byte escaping so module identities survive case-insensitive filesystems.

Binary syntax follows the exported word. A library can declare
`@defineInfix(blend, 15)` and `export blend`; its importers can then write
`a blend b`. The optional third argument is `left` (default), `right`, or `none`;
larger precedence numbers bind more tightly. Put directives before methods and
constants. Headers are resolved before bodies are parsed, so re-exports and
cycles carry the same syntax while conflicting visible declarations error.
The standard operator declarations live beside their methods in Base.Arithmetic,
Base.Boolean, Base.Comparison and Base.Equality. Import the corresponding leaf
or `Base` to use its exported infix syntax; there is no global syntax prelude.
Independent providers and required-word interfaces declare their own syntax.
See README §4.

Direct source macros RUN. Define a macro with `@name(params) = body`, and export
`name` to carry
its interface through `using`. The private implementation remains `@name`;
ordinary same-spelled runtime methods are independent. `@name(expression, ...)`
passes positional syntax operands. Direct definitions are discovered anywhere
at module top level before body parsing, allowing forward references.
`@macro(name, ordinaryHandler)` explicitly maps a macro to a local ordinary
handler; this registration and `@defineInfix` remain header-only. `@macro`
replaces `@defineMacro` without a legacy alias.
`jppc` emits temporary Zig host sources and stage JSON in `<out_dir>/.macros/`
before final normalization. It compiles and runs content-addressed host sources
under `.zig-cache/jpp-macros/`. The build passes its actual Zig executable as the
third transpiler argument; direct runs default to `zig` when that argument is
omitted. Handlers use ordinary dispatch in their declaration module's lexical
context. Zig remains the only build dependency; generated host and transport
files are disposable build artifacts.

Import `Base.Member` (also exported by `Base`) for expression member syntax such
as `record.field` or `tuple.0`. Its direct definition
`@.(receiver, field) = syntaxProject(receiver, field)` constructs a core
projection using `Base.Syntax`. Dotted import paths and decimal literals are
independent of that import: `1.25` is one float token, while `pair.0.1` is a
projection chain. Write `0.25`, not `.25`; `1 . 25` is integer/dot/integer
syntax. See [the macro contract](design/macros.md) and the
[`macro_transform`](tests/macro_transform/test.md) and
[`macro_members`](tests/macro_members/test.md) cases for the interface and
its regression coverage. `zig build test demo --summary all -j4` passes the
language suite, including all 24 macro cases and `decimal_lexing`; editor
`npm test` passes 17 checks.

For a larger runnable example, read [the checkout case study](tests/checkout/test.md):

```sh
zig run src/jppc.zig -- tests/checkout tests/.gen/checkout
zig run tests/.gen/checkout/run.zig
```

It prices baskets through nested modules in two application contexts,
prints receipts, and checks the totals. It also runs under `zig build test`.

For injected variant tables and runtime traversal, read the
[JSON case study](tests/json_dispatch/test.md). Run it with
`zig run src/jppc.zig -- tests/json_dispatch tests/.gen/json_dispatch`, then
`zig run tests/.gen/json_dispatch/run.zig`. Its jpp modules consume the real
std.json.Value union, compare with Zig's serializer, and apply caller policies
inside nested arrays and objects. Types/reflection and IO still use Zig grounds.

For a small binary-reader example using native enum cases directly in signatures,
read [DWARF offsets](tests/dwarf_offsets/test.md):

```sh
zig run src/jppc.zig -- tests/dwarf_offsets tests/.gen/dwarf_offsets
zig run tests/.gen/dwarf_offsets/run.zig
```

The dwarf facade chooses the offset width; Binary.Input chooses byte order.
Two native IO leaves do the actual read. The case covers all four combinations,
truncated input, producer order and a caller's audit override in a second context.

For workload-driven language development, start with
[runtime inner products](tests/runtime_inner/test.md):

```sh
zig run src/jppc.zig -- tests/runtime_inner tests/.gen/runtime_inner
zig run tests/.gen/runtime_inner/run.zig
```

Runtime vector lengths select ordinary true/false methods: compute the inner
product or return ShapeMismatch. This example motivated Boolean dispatch.
[Owned matrix-vector multiplication](tests/owned_matvec/test.md) continues with
ordinary application code:

```jpp
A = matrix((1.0, 2.0, 3.0), (4.0, 5.0, 6.0))
x = vector(1.0, 2.0, 3.0)
y = A * x
```

Replace `runtime_inner` with `owned_matvec` in those commands to run it.
Construction, views, traversal and multiplication live in jpp; native leaves
allocate and access managed storage. Returned arrays, views and closures keep
their storage alive automatically. The validation root covers runtime sizes,
shared mutation, output reuse, failures and final cleanup. Source recursion is
bounded test infrastructure, with no constant-stack claim.
[Managed values](tests/managed_values/test.md) isolate the ownership contract.

The reusable storage layer is now `Base.Memory`:

```jpp
using Base
using Base.Memory
squares(count::int64) = buffer(int64, count) do i { i * i }
```

This example constructs typed, initialized storage with finite error
results. `read`, `write` and `view` operate on successful buffers. The
[owned storage case](tests/memory_owned/test.md) checks replacement and returned
views with managed elements; [failure tests](tests/memory_failures/test.md) force
partial initialization and allocator errors. Run these by replacing
`runtime_inner` with `memory_owned` or `memory_failures` in the commands above.
The [storage contract](design/memory.md) describes allocator selection, exact
element types and cleanup. Its lifecycle and error policy are source methods;
native leaves provide type facts, allocation and slot operations. Postfix brackets
RUN as ordinary `[]` dispatch: `a[i, j]` is the call `[](a, i, j)`, and a module
defines the word with `[](receiver, indices...) = ...` and `export []`.
`Base.FixedArray` and `Base.Memory` answer `storage[index]` for their own
storage; see the [`indexing`](tests/indexing/test.md) case. Array construction
and multidimensional arrays remain separate work.

`using Base.Iteration` exposes `tryFoldRange(count, initial) do state, index { ... }`.
It returns a record containing the last successful `state` and a `status` that is
either nothing or a finite callback error. The loop uses bounded traversal stack;
the callback retains its construction context. Run the `iteration` case for early
failure and owned accumulator examples, or `managed_finalizers` for source cleanup
callbacks whose captures survive until the final owner is released.

The earlier [scoped matvec](tests/runtime_matvec/test.md) remains a regression for
strided views, temporary outputs and caller-selected pooling. Its
`Base.Scope.withResource` boundary releases once and rejects results retaining
the closing borrow. [Scoped resources](tests/scoped_resource/test.md) and the
`scoped_*` rejection cases isolate that promise. Unique ownership and exclusive
borrowing remain unbuilt.
[Fixed-array linear algebra](tests/linear_algebra/test.md) and
[the two-qubit reference](tests/quantum/test.md) provide additional mathematical
tests, including complex interference and CHSH. Replace `runtime_inner` in the
commands with `linear_algebra` or `quantum` to run them. All run under
`zig build test`. General collection representation, iteration syntax and
ownership optimization remain open; see [the development plan](design/workload_driven_algebra.md).

Fixed-size storage and traversal are now source libraries:

```jpp
using Base
using Base.FixedArray
using Base.Collection
example() = {
    xs = vector(1, 2, 3)
    ys = map(xs) do x { x + 1 }
    (xs, ys)
}
```

`xs` remains unchanged and usable; explicit reference elements keep their identity.
`vector(; T = int64)` constructs empty typed storage. The
[memory model](design/memory_model.md) defines values, references, callable captures
and cleanup. Run the small `memory_model` case to exercise them.

For a small introduction to predicate-qualified dispatch, start with
[log labels](tests/log_labels/test.md):

```sh
zig run src/jppc.zig -- tests/log_labels tests/.gen/log_labels
zig run tests/.gen/log_labels/run.zig
```

Boolean predicates and classifier comparisons choose labels for incoming log
records. A typed default completes the runtime table, and a caller policy can
change the group. [File-header errors](tests/error_dispatch/test.md) applies the
same mechanism to a successful byte or a native error. [Packet routing](tests/value_guard_variant/test.md)
uses a selected tagged-union type without inspecting its runtime payload in a guard.

For first-class callable structs, read [do blocks](tests/do_blocks/test.md):

```sh
zig run src/jppc.zig -- tests/do_blocks tests/.gen/do_blocks
zig run tests/.gen/do_blocks/run.zig
```

`F(args) do x, y { body }` passes one anonymous callback first. Its input types
come from the receiver's calls; its captured dispatch context comes from
construction. Named functions and operators pass directly: `F(twice, 3)` and
`sort(<, V)` retain that same passing-site dispatch context. The
[named callback case](tests/callable_values/test.md) includes a generic sort
over native array fixtures and a receiver with deliberately different policies.
`bindword(name)` remains supported but is no longer required.
The [enum callback case](tests/do_enum/test.md) covers type-selection composition,
and [reflection](tests/reflection/test.md) exercises `Base.Reflection`'s
`reflect`, `analyze`, and `returnType` as ordinary language queries. Analysis is
selection evidence, not execution or a universal contract. Runtime word branch
plans remain unbuilt and are reported as incomplete.

**The case contract (unix, self-judging, ONE artifact):** jppc emits a
single `run.zig` per tree. Each program (root module defining `main`)
runs as a fresh root context; `check(name, got, want)` (from
`Base/Test.jpp`) compares with the ordinary `==` word in the caller's context,
prints `ok <name>` or `FAIL <name>: got X want Y` and
records failures; contrast cases print `[case/world] PASS|FAIL` then
`[case] PASS — N programs`. Exit **0 / 1**. No separate judge, no
output oracle — the program judges itself; CI and `zig build` trust
the exit code. `zig build lang-tests` walks `tests/` for case folders.
NEGATIVE cases: `expect.err` in the folder flips the contract — the
harness compiles the case expecting FAILURE and greps the error for
the file's text (error promises: ambiguity, declaration binding, type-only order, export gating).
Frontend-negative cases instead contain `expect.transpile.err`: jppc must
exit 1 with that diagnostic substring. These cover invalid local bindings,
pack syntax, and module paths; they do not reach Zig compilation.

## Layout

| path | what it is |
|---|---|
| `README.md` | THE language definition: every ratified decision, with rationale |
| `RUNNING.md` | this file |
| `build.zig` | orchestrator (ratified: zig build drives jpp) |
| `src/jpp.zig` | the machinery: methods-as-data interpreters, dispatch, `<:` order, collapse — executes at COMPTIME inside generated code; machinery tests live inline |
| `src/jppc.zig` | the transpiler: lexer -> headers/module graph/imported syntax -> body parser -> staged macro hosts -> ANF -> data-literal printer -> driver; body parsing/normalization stay file-local, dispatch stays in jpp.zig |
| `src/syntax.zig` | immutable expression storage and validated tree construction for the compiled macro hosts; exposed through Base.Syntax |
| `src/ast.zig` | the ratified three-layer AST model (Expr/Method/FlatBody); jppc does not consume it yet — acknowledged debt |
| `tests/` | the language cases: each folder a tree; programs are root modules that define `main` (see `tests/README.md`) |
| `Base/` | the jpp library namespace — foundation plus explicit Memory, Scope, Reflection, FixedArray, Collection, Complex and LinearAlgebra modules; source modules can shadow matching bundled paths. Explicit `using Base.Zig` exposes native namespaces/types/constants; native calls still use `zig{}`. |
| `design/` | rewritten design notebook: modules, packs, contracts, type families, numerics, binary artifacts and implementation sequence |
| `editors/vscode/` | JPP TextMate grammar, VS Code/Cursor extension, and local HTML renderer; optional Node tooling |
| `editors/zed/` | JPP Tree-sitter grammar and Zed language extension |
| `tests/README.md` | the promise catalog and suite conventions (machinery tests live inline in `src/jpp.zig`) |
| `spike/` | validated probes, each a self-contained proof of one mechanism (see below) |
| `gen/` | derived output — gitignored, regenerate anytime |

## Probe inventory (spike/)

| probe | proves |
|---|---|
| `interpprobe.zig` | methods as pure data: signature + body interpreters, policy word, delegation, collapse (11 tests) |
| `enumprobe.zig` | value dispatch + runtime enum bridge (`inline else`), nesting, int ranges (5) |
| `binderprobe.zig` | two-section packs, no cross-fill, permuted named args -> one instance (4) |
| `vecprobe.zig` | parametric type-words: pattern binding, unification, re-application provenance (5) |
| `scopeprobe.zig` + `scope.zig` | synchronous cleanup with Zig defer and the active jpp dispatcher: caller overrides, pooling, errors, nested scopes, and the escaping-view limit; cleanup-error rejection in `scope_cleanup_error.zig` |
| `lean_borrows/` | optional Lean 4.35 proof sidecar: disjoint views, non-escape, last-use cleanup insertion, and generated Zig with caller-selected pooling; run `sh spike/lean_borrows/run.sh` separately |
| `soprobe.zig` | dlopen/dlsym symbol probing — the symbol-name-as-cache-key venue |
| `tailcalls.zig` + `tailprobe*.zig` | guaranteed tail calls through the encoding; documents the comptime mutual-recursion landmine (§11) — slow to compile by design of the experiment |
| `jpp.zig` | historical method-struct encoding still used by `tailcalls.zig`; not the active runtime |

The obsolete v1 emitter, its generated harness, hand-transpiled demos, and
old `.jpp` design sketches were removed. They remain available in git history;
the retained probes each exercise a distinct mechanism.

The [Lean borrowing probe](spike/lean_borrows/README.md) is isolated from
`zig build probes` and the normal build. It additionally requires Lean 4.35.0;
set `LEAN_BIN=/path/to/lean` if Lean is not on PATH. Its runner checks proofs,
rejects unsafe toy programs, generates cleanup code, and tests that code through
the active jpp dispatcher. Lean is not a dependency of the jpp compiler.

## Developing with GPT-6 Astra

`AGENTS.md` describes the architecture, language promises, and validation
rules for coding agents. `.codex/config.toml` selects the repository's
Codex model and preserves the existing development reasoning setting:

```toml
model = "gpt-6-astra"
model_reasoning_effort = "xhigh"
```

Codex CLI and IDE load project configuration for trusted repositories.
Explicit launch overrides can take precedence. Check the active model in
the Codex client when starting work; a project default does not establish
the model of an already-running task. See the official OpenAI documentation
for [configuration](https://learn.chatgpt.com/docs/config-file/config-basic)
and [Astra migration guidance](https://developers.openai.com/api/docs/guides/latest-model).

For future model comparisons, use the same starting tree and task prompts:
explain `context_flip`, diagnose the intentional `lattice_gap` failure
against `lattice_bridge`, and make a bounded compiler change with a language
regression case. Compare correctness, adherence to the design, unnecessary
edits, elapsed time, and usage. Require no new suite failures and preserve
the negative-case diagnostics. Change effort or instructions in response to
observed problems. To roll back model selection, set the previous supported
model and effort explicitly; removing this file restores inherited defaults.
