# Source macros and imported member syntax

Status: RUNS, 2026-10-25. Validation on an isolated `d168c03` snapshot plus the
direct-definition increment passed `zig build test demo --summary all -j4`
with a separate Zig global cache: 690/690 build steps and 64/64 inline tests.
All 24 macro cases and the three `decimal_lexing` programs passed alongside the
existing language suite. Editor `npm test` passed all 17 checks. The source
cases live in `tests/macro_*`, with tree representation checks in `src/syntax.zig`.

## Registration belongs to the exported interface

Define a macro directly, using the same signature and body forms as methods:

```jpp
using Base.Syntax
export identity

@identity(expression) = expression
```

An importing file can write `@identity(expression)`. The handler receives the
operand's expression tree before that operand is evaluated and must return one
expression handle. Returning an integer value is not shorthand for constructing
integer syntax: use `syntaxInteger(value)` for that result.

The implementation keeps its internal name `@identity` and remains private to
the defining module. An ordinary method `identity(value) = value` is a separate
runtime word; defining one does not define the other. `export identity` carries
the macro interface without publishing its private implementation method.
Multiple direct definitions of one macro use ordinary method dispatch, including
fixed and rest signatures. Punctuation names work the same way:
`@.(receiver, field) = ...` and `@+(left, right) = ...` define macros, invoked as
`@.(record, field)` and `@+(first, second)`. Infix use still requires an imported
or local `@defineInfix` declaration.

For an explicit association with an existing ordinary handler, write:

```jpp
@macro(identity, identitySyntax)
export identity

identitySyntax(expression) = expression
```

The mapped handler must have an ordinary definition in the registration's own
source module. An imported handler or export-only requirement is insufficient,
even when the macro is unused. `@macro` replaces the earlier `@defineMacro`
spelling; there is no legacy declaration alias.

The registration follows the exported word through explicit `using`, reexports,
folder facades, aggregates and public import cycles. A private registration
stays in its declaring file. Importing a helper that uses a private macro does
not make that macro available to the caller. Compatible registrations retain
their original home; conflicting visible registrations are errors, even when
no invocation uses them. Import order does not resolve a syntax conflict.

Direct macro definitions may appear anywhere at module top level, including
after ordinary methods or `main`. Interface discovery records them before
parsing bodies, so earlier bodies can invoke later macro definitions. Definitions
inside bodies are not allowed. The explicit `@macro` and `@defineInfix`
declarations remain header-only, before methods or module constants.
Interface discovery records names and import relationships; it does not execute
handlers or arbitrary source calls. Ordinary runtime calls and macro invocations
remain distinct.

The first invocation form accepts positional operands only:
`@name(first, second, ...)`. Here the ellipsis describes additional written
arguments, not a splat; named arguments and splats at the macro invocation are
unsupported. Macro handlers remain ordinary source methods and may use ordinary
dispatch, private helpers, explicit imports and rest parameters.

## Expansion executes compiled jpp handlers

The active pipeline is:

```text
headers and imports -> parse expression trees -> expand macros
                    -> normalize to ANF -> emit final Zig -> compile program
```

For an expansion stage, `jppc` gathers the handlers' reachable implementation
dependencies and emits a temporary Zig host under the output tree's `.macros/`
directory. Generated host sources are copied into a content-addressed directory
under `.zig-cache/jpp-macros/`, allowing identical hosts to share Zig's compile
cache. Per-stage JSON inputs/results and temporary sources remain in `.macros/`.
Zig compiles and runs the cached host. It invokes each handler through
`jpp.call` using the registration's declaration module `STATIC`, so handlers use
the existing dispatch machinery and their lexical import context. A caller's
competing runtime method cannot change a library's expansion context.
The build passes its actual Zig executable as `jppc`'s third argument, after
the source root and output directory. Direct invocation may supply that path;
omitting it uses `zig` from the executable search path.

There is no second source interpreter. Handler code is ordinary generated jpp
code, with native leaves for syntax storage and construction. The host returns
expression rows to the transpiler; the transpiler validates and reconstructs
the result before normalizing the expanded program. Hosts, transport files and
generated program files are build artifacts, not authored source.

The execution is a compile-time stage relative to the resulting program, but
the handler runs in the compiled host. It is not a requirement that every
syntax inspection occur inside Zig's comptime evaluator. Dispatch selection
uses the same Zig-comptime machinery as other generated jpp calls.
Dependency collection includes source calls, ordinary method signatures and
anonymous callback signatures, including private type aliases and predicates.
Native leaves must expose their source dependencies: dynamic `jpp.call` or
similar source calls hidden inside raw Zig are not discovered by this pass.
This restriction applies to preparing macro implementation stages, rather than
claiming arbitrary native-code dependency analysis.

## Syntax values and construction

`using Base.Syntax` exposes immutable `Expr` handles backed by the expansion
host. Handles identify tree nodes, not evaluated program values. Input syntax
retains its source provenance; constructors append nodes without mutating the
input. The storage and transport boundary lives in `src/syntax.zig`.
These handles adapt the current parser nodes. `src/ast.zig` still describes the
intended uniform AST and is not consumed by the active transpiler; this macro
increment does not complete that AST migration.

| Interface | Meaning |
|---|---|
| `SyntaxKind`, `syntaxKind(expr)` | Inspect the node kind through an ordinary native enum. |
| `syntaxText(expr)` | Inspect the node's stored text. |
| `syntaxCount(expr)`, `syntaxChild(expr, index)` | Inspect children by zero-based position. |
| `syntaxProject(receiver, selector)` | Construct a core projection; selector syntax must be a name or nonnegative integer. |
| `syntaxApply(target, args...)` | Construct application of target syntax to positional argument syntax. |
| `syntaxPack(args...)`, `syntaxBlock(args...)` | Construct a positional pack or an ordered expression block. |
| `syntaxInteger(value)`, `syntaxString(value)`, `syntaxBoolean(value)` | Construct literal syntax from host values. |
| `syntaxFreshName(hint)`, `syntaxBind(name, value)` | Create a fresh binding identity and a binding expression. |
| `syntaxCapture(anchor, text)` | Explicitly construct a name resolved in the caller scope represented by the anchor. |

These are tree constructors, not textual quotation or splice operations.
`syntaxString("x + y")` constructs a string literal containing those characters;
it does not parse a sum. The first constructor set does not generate module
imports, declarations or definitions. Closure syntax can be returned unchanged
as an opaque input handle; this API does not expose closure construction or
rewrite its body through child inspection.

Ordinary source dispatch can inspect syntax kinds. For example, a handler can
call `classify(syntaxKind(expression), expression)` and define cases for
`SyntaxKind.int`, `SyntaxKind.name` and `SyntaxKind.call`. Inspection and
selection consume syntax without evaluating the corresponding program operand.

## Evaluation, staging and binding

Nested macro calls expand from the outside inward. The outer handler receives
raw operands, including any nested macro syntax. If it discards an operand,
that operand's nested macros are not expanded and its runtime effects do not
occur. Syntax still has to parse and name a visible macro registration.
Returned syntax is revisited for further expansion before ANF normalization.

An implementation dependency may itself contain macros. The transpiler first
expands ready implementation dependencies, then compiles handlers whose
reachable code is ready. A handler that depends on its own unfinished stage
is rejected. Expansion is bounded to 64 rounds; no-progress stage cycles and
nonterminating expansion cycles are errors.

Returning input syntax preserves the caller's original bindings. Reusing an
operand twice in the resulting tree can evaluate it twice: macros choose their
output structure. To guarantee one evaluation, bind it to a fresh generated
name and reuse that name:

```jpp
using Base.Syntax
export twiceOnce

@twiceOnce(expression) = {
    temporary = syntaxFreshName("temporary")
    syntaxBlock(
        syntaxBind(temporary, expression),
        syntaxApply(syntaxCapture(expression, "combine"), temporary, temporary)
    )
}
```

`syntaxFreshName` produces an identity ordinary source cannot spell, preventing
collisions with caller locals or other expansions, including later rounds of
nested expansion. `syntaxCapture` is deliberate
caller-scope lookup: a caller's local callable named `combine` is respected.
Fresh-name hygiene and preserved input bindings do not constitute a general
quotation system. Definition-site quoting and implicit definition-site name
insertion remain unbuilt.

## Dot is a library macro over a core operation

`Base.Member` authors the syntax and transformation:

```jpp
using Base.Syntax
@defineInfix(., 255, left, name)
export .

@.(receiver, field) = syntaxProject(receiver, field)
```

The fourth infix argument is the right-operand mode: `expression` is the
default; `name` consumes one unevaluated name or numeric selector. With the
macro registration, `point.x` passes syntax for `point` and `x` to the handler.
It does not read a caller variable named `x`. Numeric tuple selectors such as
`pair.0` follow the same transformation. The receiver occurs once in the
constructed projection, so an effectful receiver executes once. Left-associated
chains and application of projected callables retain ordinary evaluation order.
Name mode supports `left` or `none` association. A right-associated tree would
require the right operand to contain another infix application, violating its
single-selector contract; `right` plus `name` is therefore rejected.

The mode is available to any declared infix word. A library can pair
`@defineInfix(selectField, 40, left, name)` with a source macro using
`syntaxProject`, and its importer can write `record selectField field` without
importing `Base.Member`. Operand mode is part of the exported syntax identity:
otherwise identical `name` and `expression` declarations conflict.

Import `Base.Member`, `Base`, or an interface reexporting `.` to use this syntax.
The library import does not change dotted module paths in `using`, decimal
literal tokenization, or the `...` rest/splat token. Those remain lexical or
header grammar. `1.25` is one float token, whether or not `Base.Member` is
imported. `record.field` and `pair.0.1` contain separate dot tokens and use the
visible member syntax; the latter is a projection chain. There is no leading-dot
float spelling: write `0.25`, not `.25`. Whitespace distinguishes `1 . 25` from
`1.25`: the former has an integer receiver and an integer selector separated by
the dot operator, subject to ordinary projection semantics.

The macro only constructs the existing core projection operation. The core
still validates native members, tuple bounds, static values, field visibility,
and the opaque fields of Borrowed and Managed values. Exposing member syntax
through a library does not weaken those semantic checks.

## Coverage and remaining scope

The validated case set records these promises:

| Cases | Promise |
|---|---|
| `macro_definitions` | Forward direct definitions, independent ordinary names, fixed/rest overloads, return annotations, private signature predicates and macro calls in guards, interface discovery after multiline callback signatures, imported interfaces and explicit `@macro` mapping. |
| `macro_direct_punctuation` | Direct definitions and invocations of punctuation macros, including `@.` and `@+`. |
| `macro_definition_nested`, `macro_definition_name`, `macro_definition_parameters`, `macro_registration_late`, `macro_definition_conflict` | Module-level definition scope, valid names/signatures, header-only explicit registration and incompatible direct/mapped definitions. |
| `decimal_lexing` | Decimal literals independent of member imports, chained numeric selectors and decimal/string receivers with independent dot syntax. |
| `macro_transform` | Raw operands, syntax inspection and construction, and dropping a nested macro before its invalid handler result is expanded. |
| `macro_hygiene`, `macro_hygiene_nested` | Fresh bindings, explicit caller capture and once-only evaluation across separate and nested expansion rounds. |
| `macro_imports`, `macro_private` | Exported interfaces, declaration homes, reexports/cycles and private registration boundaries. |
| `macro_order` | Ordinary predicate applicability, authored order and caller-first context accumulation inside the compiled host. |
| `macro_closure_dependencies` | Private aliases and predicates referenced only in callback signatures remain stage dependencies. |
| `macro_members`, `macro_member_missing` | Imported dot syntax, named/numeric selectors, chains, projected calls and receiver evaluation once. |
| `macro_infix`, `macro_infix_mode_conflict`, `macro_name_right` | Generic name-mode infix macros, operand-mode conflicts and rejected right association. |
| `macro_missing`, `macro_handler_missing`, `macro_conflict` | Absent registrations, missing local handlers even when unused, and conflicting visible handlers. |
| `macro_result`, `macro_stage_cycle` | Non-expression results and unfinished implementation stages are rejected. |

General quotation/splicing, definition-site references, generated declarations
or imports, named/splat macro invocation packs and editable closure trees remain
unbuilt. This increment does not add assignment staging, short-circuit runtime
operators, postfix indexing or arbitrary grammar extension.
