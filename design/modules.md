# Modules, visibility, and compilation units

Status: RUNS — see the module cases in [the promise catalog](../tests/README.md).
The README's corrected cycle semantics supersede the original single-scope rule.

## Names come from paths

A file is a lexical home. `shop/tax.jpp` is `shop.tax`; `using shop.tax`
imports its exported words. Unprefixed paths are absolute within the source tree.
A leading dot uses the source file's folder: `using .tax` in `shop/quote.jpp`
means `using shop.tax`. At the tree root, `.tax` means `tax`. This also applies
to `export using` and named wildcard paths such as `.parts.*`.
`using shop` selects `shop/shop.jpp` as a package facade when it exists;
only its exports form the package interface. Otherwise shop aggregates its
children recursively. `using shop.*` explicitly imports the sibling files and
subfolder interfaces, excluding shop/shop.jpp. Child facades keep their own
public boundaries. The facade remains explicitly addressable as shop.shop.
A same-source `shop.jpp` and `shop/` collision is an error.

```text
# shop/shop.jpp
using shop.*
export create, quote
```

Exporting an imported word without a local body re-exports its implementations,
with original method homes intact. If there is no provider, the export is an
empty dependency declaration. Local method bodies remain the file's authored
contribution. No wrapper methods or synthetic fallback bodies are needed.

`export using shop.tax` is shorthand for importing that module and explicitly
exporting every name in its public interface. It also supports folder and
wildcard paths, preserves authored import order, and forwards constants,
required words, infix syntax and macro registrations. It does not expose private
names or bypass a facade. Re-exported interfaces reach a fixed point through
chains and cycles before body parsing. Repeated imports keep their first
position; overlapping export lists do not duplicate names.

The bundled library has a namespace: Base/Arithmetic.jpp is Base.Arithmetic;
Base/Base.jpp is the facade used by `using Base`. That facade explicitly imports
the foundation leaves and selects arithmetic, Any/order, Tuple utilities and check.
Numerical and reflection libraries are separate explicit imports; new sibling
modules do not silently add operators to Base. `using Base.*` remains available
when gathering all sibling interfaces is intended. No import is
hidden. Each program or library declares the foundation it needs; narrow leaf
imports remain useful for focused interfaces and tests.

Source definitions can replace bundled modules at the same qualified path.
A source `Base/Any.jpp` replaces that leaf. A source-root `Base.jpp` explicitly
replaces the bundled root interface; it is not combined with that interface.
This cross-root replacement is distinct from an ambiguous same-source collision.

## Visibility is a source fact

Private definitions belong to their file. Exported words are the public interface;
imports do not automatically re-export their dependencies. A sibling's words do
not appear merely because the sibling exists. Import that sibling, or declare
an intentional public dependency with `export word`.

```text
# shop/quote.jpp
using shop.tax
export quote
quote(net) = tax(net)
```

Importing shop in a program does not retrospectively declare tax in quote's
source. Declarations are checked even for bodies that are never called. A later
caller can choose an implementation of a declared word; it cannot cure a typo.

## Cycles share an interface and retain local precedence

Files connected by mutual imports share a public interface, including longer
cycles. Private visibility remains file-local. The caller's first entry orders
the component: local declarations precede authored imports, and direct imports
precede deeper imports. Thus entry through different members can select different
winners when specificity ties. A cycle does not combine source files into one
ambiguity scope; competing maxima in the winning source module remain ambiguous.
A facade retains its selected public view even when it participates in the unit;
internal visibility must not leak sibling exports through a restricted API.

Unit formation is about import connectivity, not the `<:` relation. It must
neither add type-order edges nor infer transitive predicate membership.

## Context and folder composition

Caller context remains first. A selected method brings its home dependencies
behind that context. Specificity is pointwise; position breaks ties across
separate source modules. A folder combines its descendants' exported methods;
it does not use alphabetical file order to resolve an ambiguity inside the
combined interface. Private helpers keep their original homes after aggregation.

Direct child enumeration is deterministic across files and subfolders. A folder
is an interface choice: importing two files separately retains separate context
positions, whereas importing their folder combines their public methods.

General qualified call syntax, separately persisted binary units, and hot
replacement remain future work. Dotted `using` paths already work.
