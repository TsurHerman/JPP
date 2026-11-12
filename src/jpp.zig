// jpp.zig — the runtime library. THE only magic:
//   call(ctx, "f", raw) = resolve(collapse(ctx), "f", @TypeOf(raw)) -> bind -> interpret
//
// methods are FIVE FACTS, all data (name, signature, body, hash, span);
// the machinery interprets them: the SIGNATURE interpreter (construct)
// and the BODY interpreter (exec — comptime-unrolled, compiles to the
// same code as hand-written zig). specificity is a shadowable WORD with
// a ground default (pointwise dominance); the judge is chosen by
// seniority, not by judging. contexts collapse to the resolving module
// before memoization (decl-level canon — validated in spike/).
//
// encoding (what the transpiler emits per module file):
//   pub const STATIC = .{ @This(), ...usings in order };
//   const G0 = struct { pub fn Ret(comptime B: type) type ...
//                       pub fn run(bound: anytype) Ret(@TypeOf(bound)) ... };
//   pub const @"print" = jpp.MultiMethod("print", &.{ ...five-fact data... });

const std = @import("std");

// --- test support (used by Base/Test.jpp's grounds) ----------------------------------
// the program judges itself: checks record failures here; the generated
// harness prints the verdict and exits 0/1. DCE'd when unused.

pub var test_failures: usize = 0;

pub fn testFail() void {
    test_failures += 1;
}

// --- the data model: a method is five facts ---------------------------------------

pub const Qual = union(enum) {
    type_value: type, //    int64: this particular type VALUE, not an integer
    enum_value: type, // EnumValue(E.tag): a particular declared enum value
    bool_value: bool, // an exact boolean case, known within its selected branch
    error_value: type, // ErrorValue(error.Name): a native error shared across sets
    exact: type, //          x::int64
    pred: fn (type) bool, // x<:Integer (predicate on the slot's type)
    bare, //                 x
    tvar: []const u8, //     x::T  (T declared in `where`; unconstrained per slot)
};

pub fn EnumValue(comptime value: anytype) type {
    if (@typeInfo(@TypeOf(value)) != .@"enum") @compileError("jpp: enum value pattern requires a typed enum value.");
    return struct {
        pub const Value = value;
    };
}

fn ErrorCase(comptime name: [:0]const u8) type {
    return Constant(@field(anyerror, name));
}

pub fn ErrorValue(comptime value: anytype) type {
    if (@typeInfo(@TypeOf(value)) != .error_set) @compileError("jpp: error value pattern requires a native error.");
    return ErrorCase(@errorName(value));
}

fn errorSetHas(comptime E: type, comptime name: []const u8) bool {
    const fields = @typeInfo(E).error_set orelse return true;
    for (fields) |field| if (std.mem.eql(u8, field.name, name)) return true;
    return false;
}

/// Native error sets share identities by name; this is representation inclusion,
/// not an inferred edge in the authored `<:` relation.
pub fn exactTypeLeq(comptime A: type, comptime B: type) bool {
    if (A == B) return true;
    if (@typeInfo(A) != .error_set or @typeInfo(B) != .error_set) return false;
    const fields = @typeInfo(A).error_set orelse return false;
    inline for (fields) |field| if (!errorSetHas(B, field.name)) return false;
    return true;
}

pub const Section = enum { positional, named };

pub const Slot = struct {
    name: []const u8,
    section: Section = .positional,
    rest: bool = false,
    elementwise: bool = false, // short predicate annotation checks each captured element
    qual: Qual,
};

pub const ValRef = union(enum) {
    bound_type: []const u8, // a uniform type binding, including empty-rest witnesses
    param_type: usize, // a where-bound type, obtained from an input field
    type_value: type,
    constant: type, // Constant(value): an explicitly static module value
    param: usize, //  bound pack field, by slot index
    local: usize, //  result of an earlier op
    lit_i: i64, //    integer literal (jpp default: int64)
    lit_f: f64, //    float literal   (jpp default: float64)
    lit_s: []const u8, // string literal (jpp string = []const u8)
    lit_b: bool, //    boolean literal (`<:` facts are the motivating use)
};

pub const Op = struct {
    kind: enum { call, pack, project, closure, apply, bind_word, word_value } = .call,
    callee: []const u8 = "",
    args: []const ValRef,
    // Empty labels are positional. Written order is retained through ANF.
    labels: []const []const u8 = &.{},
    splats: []const enum { none, positional, named } = &.{},
    field: []const u8 = "", // project: one operand, statically named field
    closure: ?*const ClosureDef = null,
    target: ?ValRef = null, // apply: one already evaluated callable value
    source: Source = .{},
};
pub const Flat = struct { ops: []const Op, result: ValRef };

/// One lexical body, never a contribution to a multimethod's candidates.
/// Body parameters precede captured fields; type-binding metadata follows both.
pub const ClosureDef = struct {
    id: []const u8,
    home: ?type = null,
    signature: []const Slot,
    captures: []const []const u8 = &.{},
    body: Flat,
    gates: []const Gate = &.{},
    variables: []const []const u8 = &.{},
    eqs: []const Eq = &.{},
    source: Source = .{},
};

pub const Body = union(enum) {
    ops: Flat, //   jpp-level: vector of Expr in ANF
    ground: type, // axiom: printed zig fn struct (Ret(B) + run(bound))
};

/// a `where T == S` equality constraint: types bound to T and S must
/// satisfy both direct `<:` queries (identity, or an authored mutual pair).
pub const Eq = struct { a: []const u8, b: []const u8 };

/// a `where T <: Integer` predicate gate. SUGAR for `Integer(T)`: the
/// predicate is an ordinary word resolved through the CALLER's context,
/// so applicability is caller-derived like everything else. the gate is
/// METHOD data, not a slot qual — that is what lets it compose with
/// repeated-binder identity (`f(a::T, b::T) where T <: Integer` keeps
/// both the same-type constraint and the gate).
pub const Gate = struct { tvar: []const u8, word: []const u8 };

/// A boolean expression on one supplied coordinate. The frontend normalizes
/// its input to parameter 0; direct unary calls retain their ordinary word
/// identity so an authored `<:` edge can compare predicate qualifiers.
pub const ValueGuard = struct {
    input: []const u8,
    body: Flat,
    predicate: ?[]const u8 = null,
};

pub const Source = struct {
    file: []const u8 = "",
    line: usize = 0,
    column: usize = 0,
    offset: usize = 0,
};

pub const Method = struct {
    declaration_home: ?type = null, // preserved when a folder merges methods
    name: []const u8,
    signature: []const Slot,
    shape: ?[]const Slot = null, // original shape when comparing supplied coordinates
    ret_variable: ?[]const u8 = null,
    ret: ?type = null, // declared return; null = inferred (bodies AND grounds)
    body: Body,
    eqs: []const Eq = &.{}, // `where T == S` pairs; empty = none
    variables: []const []const u8 = &.{},
    gates: []const Gate = &.{}, // `where T <: Integer` gates; empty = none
    value_guards: []const ValueGuard = &.{}, // boolean facts about one input value
    hash: u64 = 0,
    span: [2]u32 = .{ 0, 0 },
    source: Source = .{},
};

fn hasTypeBinding(comptime m: Method, comptime name: []const u8) bool {
    for (m.signature) |slot| {
        if (slot.qual == .tvar and std.mem.eql(u8, slot.qual.tvar, name)) return true;
        if (!slot.rest and slot.qual == .exact and slot.qual.exact == type and std.mem.eql(u8, slot.name, name)) return true;
    }
    return false;
}

pub fn MultiMethod(comptime word: []const u8, comptime list: []const Method) type {
    @setEvalBranchQuota(1_000_000);
    for (list) |m| {
        if (m.body == .ops) validateStaticProjections(m.body.ops);
        for (m.signature, 0..) |slot, i| {
            for (m.signature[0..i]) |previous| if (previous.rest and previous.section == slot.section)
                @compileError("jpp: rest input must be last in its section.");
            for (m.signature[0..i]) |previous| if (std.mem.eql(u8, slot.name, previous.name) and
                !(slot.section == .positional and previous.section == .positional and
                    (slot.qual == .type_value or slot.qual == .enum_value or slot.qual == .bool_value or slot.qual == .error_value) and
                    (previous.qual == .type_value or previous.qual == .enum_value or previous.qual == .bool_value or previous.qual == .error_value)))
                @compileError("jpp: duplicate input '" ++ slot.name ++ "'; use distinct inputs and an explicit type constraint.");
        }
        for (m.variables) |v| if (!hasTypeBinding(m, v))
            @compileError("jpp: unbound where variable '" ++ v ++ "' in '" ++ word ++ "'.");
        for (m.gates) |g| if (!hasTypeBinding(m, g.tvar))
            @compileError("jpp: unbound gate variable '" ++ g.tvar ++ "' in '" ++ word ++ "'.");
        for (m.eqs) |e| if (!hasTypeBinding(m, e.a) or !hasTypeBinding(m, e.b))
            @compileError("jpp: unbound equality variable in '" ++ word ++ "'.");
        for (m.value_guards) |guard| {
            validateStaticProjections(guard.body);
            const slot = guardSlot(m, guard.input) orelse
                @compileError("jpp: unbound value qualifier input '" ++ guard.input ++ "' in '" ++ word ++ "'.");
            if (m.signature[slot].rest)
                @compileError("jpp: value qualifiers require a fixed input, not a rest input.");
        }
        if (std.mem.eql(u8, word, "<:")) {
            if (m.signature.len != 2) @compileError("jpp: '<:' requires two type-value inputs.");
            for (m.signature) |slot| {
                if (slot.rest) @compileError("jpp: '<:' requires two fixed type-value inputs.");
                if (slot.qual == .enum_value or slot.qual == .bool_value or slot.qual == .error_value or slot.qual == .pred or (slot.qual == .exact and slot.qual.exact != type))
                    @compileError("jpp: '<:' input domains must be type values.");
            }
        }
        if (std.mem.eql(u8, word, "<:") and m.eqs.len > 0)
            @compileError("jpp: '<:' cannot use an equality gate derived from itself; use a type-identity predicate.");
    }
    return struct {
        pub const is_mm = true;
        pub const name = word;
        pub const methods = list;
    };
}

/// Composition follows raw authored methods, never another forwarded field.
/// This prevents recursive declaration aliases in import cycles and preserves
/// each method's original lexical home. A word with no provider remains empty.
pub fn ReexportWord(comptime word: []const u8, comptime roots: anytype) type {
    comptime {
        @setEvalBranchQuota(1_000_000);
        if (findConstant(roots, word)) |C| return C;
        var pending: [512]type = undefined;
        var n: usize = 0;
        for (roots) |mod| {
            if (contains(pending[0..n], mod)) continue;
            if (n == pending.len) @compileError("jpp: reexport module limit exceeded.");
            pending[n] = mod;
            n += 1;
        }
        var list: []const Method = &.{};
        var i: usize = 0;
        while (i < n) : (i += 1) {
            const mod = pending[i];
            if (@hasDecl(mod, "LOCAL") and @hasDecl(mod.LOCAL, word)) {
                list = list ++ @field(mod.LOCAL, word).methods;
                continue;
            }
            // Legacy native fixtures have direct methods and no source metadata.
            if (!@hasDecl(mod, "EXPORTED")) {
                if (@hasDecl(mod, word)) {
                    const MM = @field(mod, word);
                    if (@TypeOf(MM) == type and @hasDecl(MM, "is_mm")) list = list ++ MM.methods;
                }
                continue;
            }
            if (!exportedName(mod, word)) continue;
            const is_sources = @hasDecl(mod, "SOURCES");
            const raw_members = @hasDecl(mod, "IS_DISPATCH_UNIT");
            const next = if (is_sources) mod.SOURCES else if (@hasDecl(mod, "STATIC")) mod.STATIC else .{};
            for (next) |source| {
                if (!is_sources and source == mod) continue;
                const target = if (raw_members) source else dispatchUnit(source);
                if (contains(pending[0..n], target)) continue;
                if (n == pending.len) @compileError("jpp: reexport module limit exceeded.");
                pending[n] = target;
                n += 1;
            }
        }
        return MultiMethod(word, list);
    }
}

/// Static declarations travel through the same public graph as words, but
/// never fuse into method tables. Read raw declarations to terminate cycles.
pub fn Constant(comptime value: anytype) type {
    return struct {
        pub const is_constant = true;
        pub const Value = value;
    };
}

pub fn moduleConstant(comptime name: []const u8, comptime value: anytype) type {
    if (builtinType(name) != null) @compileError("jpp: cannot redefine builtin type '" ++ name ++ "'.");
    return Constant(value);
}

fn findConstant(comptime roots: anytype, comptime name: []const u8) ?type {
    comptime {
        var pending: [512]type = undefined;
        var n: usize = 0;
        for (roots) |mod| {
            if (contains(pending[0..n], mod)) continue;
            if (n == pending.len) @compileError("jpp: constant module limit exceeded.");
            pending[n] = mod;
            n += 1;
        }
        var result: ?type = null;
        var methods = false;
        var i: usize = 0;
        while (i < n) : (i += 1) {
            const mod = pending[i];
            if (@hasDecl(mod, "VALUES") and @hasDecl(mod.VALUES, name)) {
                const C = @field(mod.VALUES, name);
                if (result) |previous| {
                    if (previous != C) @compileError("jpp: conflicting exported values '" ++ name ++ "'.");
                }
                result = C;
                continue;
            }
            if (@hasDecl(mod, "LOCAL") and @hasDecl(mod.LOCAL, name)) {
                methods = true;
                continue;
            }
            if (!@hasDecl(mod, "EXPORTED") or !exportedName(mod, name)) continue;
            const sources = @hasDecl(mod, "SOURCES");
            const raw_members = @hasDecl(mod, "IS_DISPATCH_UNIT");
            const next = if (sources) mod.SOURCES else if (@hasDecl(mod, "STATIC")) mod.STATIC else .{};
            for (next) |source| {
                if (!sources and source == mod) continue;
                const target = if (raw_members) source else dispatchUnit(source);
                if (contains(pending[0..n], target)) continue;
                if (n == pending.len) @compileError("jpp: constant module limit exceeded.");
                pending[n] = target;
                n += 1;
            }
        }
        if (result != null and methods) @compileError("jpp: value and methods share exported name '" ++ name ++ "'.");
        return result;
    }
}

pub fn MergedWord(comptime word: []const u8, comptime mods: anytype) type {
    return ReexportWord(word, extendAll(.{}, mods));
}

pub fn UnitWord(comptime word: []const u8, comptime mods: anytype) type {
    return ReexportWord(word, mods);
}

// --- signature interpreter ----------------------------------------------------------

fn positionOf(comptime name: []const u8) ?usize {
    return std.fmt.parseInt(usize, name, 10) catch null;
}

fn qualOk(comptime q: Qual, comptime f: std.builtin.Type.StructField) bool {
    const T = f.type;
    return switch (q) {
        .type_value => |V| if (isBoundWord(T)) T.Identity == V else T == type and f.is_comptime and f.defaultValue().? == V,
        .enum_value => |V| T == @TypeOf(V.Value) and f.is_comptime and f.defaultValue().? == V.Value,
        .bool_value => |V| T == bool and f.is_comptime and f.defaultValue().? == V,
        .error_value => |V| @typeInfo(T) == .error_set and f.is_comptime and f.defaultValue().? == V.Value,
        .exact => |E| if (E == type and isBoundWord(T)) true else if (@typeInfo(E) == .error_set and @typeInfo(T) == .error_set and f.is_comptime)
            errorSetHas(E, @errorName(f.defaultValue().?))
        else
            exactTypeLeq(T, E),
        .pred => |P| P(T),
        .bare, .tvar => true,
    };
}

// A contextual word keeps its environment in ordinary input slots. An explicit
// ::type slot asks for its canonical identity, just as an authored word pattern
// compares that identity without replacing the callable in its bound slot.
fn qualifiedInfo(comptime qualifier: Qual, comptime field: std.builtin.Type.StructField) ValueInfo {
    if (qualifier == .exact and qualifier.exact == type and isBoundWord(field.type))
        return staticInfo(field.type.Identity);
    return fieldInfo(field);
}

/// Route a supplied coordinate to its fixed slot or its section's rest.
fn slotFor(comptime sig: []const Slot, comptime name: []const u8) ?usize {
    if (positionOf(name)) |position| {
        var ordinal: usize = 0;
        for (sig, 0..) |slot, i| {
            if (slot.section != .positional) continue;
            if (slot.rest or ordinal == position) return i;
            ordinal += 1;
        }
    } else {
        for (sig, 0..) |slot, i| {
            if (slot.section == .named and !slot.rest and std.mem.eql(u8, slot.name, name)) return i;
        }
        for (sig, 0..) |slot, i| if (slot.section == .named and slot.rest) return i;
    }
    return null;
}

fn variableKey(comptime name: []const u8) []const u8 {
    return "#type#" ++ name;
}

pub fn boundType(comptime B: type, comptime name: []const u8) type {
    if (@hasField(B, variableKey(name))) return @field(@as(B, undefined), variableKey(name));
    if (@hasField(B, name)) return @field(@as(B, undefined), name);
    @compileError("jpp: unbound type variable '" ++ name ++ "'.");
}

/// raw call-site pack type -> bound pack type (declared slot order) or null.
pub fn construct(comptime sig: []const Slot, comptime Raw: type) ?type {
    comptime {
        @setEvalBranchQuota(1_000_000);
        rejectBorrowExtraction(Raw);
        const rf = @typeInfo(Raw).@"struct".fields;
        var names: [sig.len * 2][]const u8 = undefined;
        var ts: [sig.len * 2]type = undefined;
        var attrs: [sig.len * 2]std.builtin.Type.StructField.Attributes = @splat(.{});
        var vars: []const []const u8 = &.{};
        for (sig) |slot| {
            if (slot.qual == .tvar and !slot.elementwise and !containsWord(vars, slot.qual.tvar))
                vars = vars ++ .{slot.qual.tvar};
        }
        var bindings: [sig.len]?type = @splat(null);
        for (rf) |f| {
            const i = slotFor(sig, f.name) orelse return null;
            const slot = sig[i];
            if (!qualOk(slot.qual, f)) return null;
            for (vars, 0..) |v, vi| {
                const value = if (slot.qual == .tvar and !slot.elementwise and std.mem.eql(u8, slot.qual.tvar, v))
                    f.type
                else if (!slot.rest and slot.qual == .exact and slot.qual.exact == type and std.mem.eql(u8, slot.name, v)) blk: {
                    const info = qualifiedInfo(slot.qual, f);
                    if (info.value == null) return null;
                    break :blk staticValue(info);
                } else continue;
                if (bindings[vi]) |previous| {
                    if (previous != value) return null;
                } else bindings[vi] = value;
            }
        }
        for (sig, 0..) |slot, i| {
            names[i] = slot.name;
            for (names[0..i]) |previous| if (std.mem.eql(u8, previous, slot.name)) {
                names[i] = std.fmt.comptimePrint("__fixed{d}", .{i});
                break;
            };
            var infos: []const ValueInfo = &.{};
            var labels: []const []const u8 = &.{};
            for (rf) |f| {
                if (slotFor(sig, f.name).? != i) continue;
                infos = infos ++ .{qualifiedInfo(slot.qual, f)};
                labels = labels ++ .{if (slot.section == .named) f.name else ""};
            }
            if (slot.rest) {
                ts[i] = namedInfoPack(infos, labels, true);
            } else {
                if (infos.len != 1) return null;
                ts[i] = infos[0].T;
                if (infos[0].value) |ptr| attrs[i] = .{ .@"comptime" = true, .default_value_ptr = ptr };
            }
        }
        for (vars, 0..) |v, vi| {
            const T = bindings[vi] orelse return null; // an empty rest cannot invent T
            names[sig.len + vi] = variableKey(v);
            ts[sig.len + vi] = type;
            attrs[sig.len + vi] = .{ .@"comptime" = true, .default_value_ptr = &T };
        }
        return @Struct(.auto, null, names[0 .. sig.len + vars.len], ts[0 .. sig.len + vars.len], attrs[0 .. sig.len + vars.len]);
    }
}

/// Value routing follows the same coordinate map as construction.
pub fn bindValues(comptime sig: []const Slot, comptime B: type, raw: anytype) B {
    var out: B = undefined;
    inline for (sig, 0..) |slot, i| {
        const f = @typeInfo(B).@"struct".fields[i];
        if (comptime slot.rest) {
            var rest: f.type = undefined;
            comptime var ordinal: usize = 0;
            inline for (@typeInfo(@TypeOf(raw)).@"struct".fields) |source| {
                if (comptime slotFor(sig, source.name).? != i) continue;
                const name = comptime if (slot.section == .named) source.name else std.fmt.comptimePrint("{d}", .{ordinal});
                const destination = comptime @typeInfo(f.type).@"struct".fields[std.meta.fieldIndex(f.type, name).?];
                if (comptime !destination.is_comptime) @field(rest, name) = @field(raw, source.name);
                ordinal += 1;
            }
            @field(out, f.name) = rest;
        } else if (comptime !f.is_comptime) {
            inline for (@typeInfo(@TypeOf(raw)).@"struct".fields) |source| {
                if (comptime slotFor(sig, source.name).? == i) @field(out, f.name) = @field(raw, source.name);
            }
        }
    }
    return out;
}

// --- specificity: a shadowable word, ground default = pointwise dominance -----------

// --- the order is a WORD: `<:` -------------------------------------------------------
// implication between predicates is AUTHORED, never proven: modules
// declare edges under the decl name @"<:" and the machinery consults
// them through the context (entitlement extends to the order itself).
// reflexivity is free (P == Q); transitivity is NOT automatic — declared
// pairs only (closure: future nicety). undeclared pairs stay ties.
// deciding <:(F1, F2) dispatches on function IDENTITY — it never needs
// pred-implication itself, so no circularity (judge-by-seniority again).
// Legacy Zig probes use edge data. Surface modules use ordinary methods
// with exact type-value constraints and type-domain binders.

/// a FACT: may hold or explicitly NOT hold — negative facts are how a
/// context shadows an edge OFF (first answer by position wins).
pub const Edge = struct { sub: fn (type) bool, sup: fn (type) bool, holds: bool = true };

/// a GATED rule: bare binders + where. never quantified over by the
/// system — predLeq queries arrive with BOTH arguments concrete, so the
/// gate is point-evaluated at the query's witnesses (decidable,
/// memoized). tri-valued: true/false are ANSWERS (stop the search),
/// null is "not my domain" (keep looking). gates receive only (P, Q) —
/// no ctx BY SIGNATURE: a rule physically cannot recurse into
/// resolution; stratification enforced by type, not discipline.
pub const OrderRule = struct { when: fn (fn (type) bool, fn (type) bool) ?bool };

pub fn Order(comptime fact_list: []const Edge, comptime rule_list: []const OrderRule) type {
    return struct {
        pub const is_edges = true;
        pub const edges = fact_list;
        pub const rules = rule_list;
    };
}

pub fn Edges(comptime list: []const Edge) type {
    return Order(list, &.{});
}

/// P <: Q — "any type answering P is below any type answering Q" —
/// authored order. REFLEXIVITY (P <: P) is an UNSHADOWABLE machinery
/// axiom: the two arguments are the same predicate (Zig identity of
/// the fn values). It is NOT jpp `==` — that word is defined FROM
/// `<:` (`=={T,S} = T<:S && S<:T`); writing `<:(P,Q) where P == Q`
/// would be circular. Then, module by module in context order: facts
/// first (they beat rules within a module), then rules; the FIRST
/// ANSWER wins. miss everywhere = false (the no-prover floor). no
/// transitive closure — chains must be authored.
pub fn predLeq(comptime ctx: anytype, comptime P: fn (type) bool, comptime Q: fn (type) bool) bool {
    comptime {
        if (P == Q) return true; // reflexivity of <:  (same predicate)
        for (0..ctx.len) |i| {
            if (!@hasDecl(ctx[i], "<:")) continue;
            const E = @field(ctx[i], "<:");
            if (@TypeOf(E) != type or !@hasDecl(E, "is_edges")) continue;
            for (E.edges) |e| if (e.sub == P and e.sup == Q) return e.holds;
            for (E.rules) |r| if (r.when(P, Q)) |answer| return answer;
        }
        return false;
    }
}

/// interned "exactly this type" predicate — type-literal `<:` facts and
/// `=={T,S}` share these, so function identity matches.
pub fn Exact(comptime X: type) fn (type) bool {
    return struct {
        fn p(comptime Y: type) bool {
            return Y == X;
        }
    }.p;
}

/// Mutual direct relation, derived from `<:`. Without transitive closure this
/// is not a general equivalence relation and cannot justify quotienting types.
pub fn typesEquiv(comptime ctx: anytype, comptime T: type, comptime S: type) bool {
    return typeLeq(ctx, T, S) and typeLeq(ctx, S, T);
}

// A word has a stable type-level identity across module contributions. Only a
// declaration or exported import introduces that value into a source scope.
pub fn Word(comptime name: []const u8) type {
    return struct {
        pub const word_name = name;
    };
}

pub fn isWordIdentity(comptime T: type) bool {
    if (@typeInfo(T) != .@"struct" or !@hasDecl(T, "word_name")) return false;
    if (@TypeOf(T.word_name) != []const u8) return false;
    return T == Word(T.word_name);
}

fn wordValueName(comptime op: Op) ?[]const u8 {
    const target = op.target orelse @compileError("jpp: missing lexical word value.");
    if (target != .constant) @compileError("jpp: lexical word value requires a declared constant.");
    const value = target.constant.Value;
    if (@TypeOf(value) != type or !isWordIdentity(value)) return null;
    return value.word_name;
}

fn WordValue(comptime name: []const u8) type {
    return struct {
        pub const is_word_value = true;
        pub const Value = Word(name);
    };
}

pub fn builtinType(comptime name: []const u8) ?type {
    const names = .{ "int64", "int32", "int16", "int8", "uint64", "uint32", "uint16", "uint8", "float64", "float32", "bool", "nothing", "string", "type" };
    const types = .{ i64, i32, i16, i8, u64, u32, u16, u8, f64, f32, bool, void, []const u8, type };
    inline for (names, types) |n, T| if (std.mem.eql(u8, name, n)) return T;
    return null;
}

fn exportedName(comptime mod: type, comptime name: []const u8) bool {
    inline for (mod.EXPORTED) |n| if (std.mem.eql(u8, name, n)) return true;
    return false;
}

fn unitScopeHas(comptime mod: type, comptime name: []const u8) bool {
    if (@hasDecl(mod, "DISPATCH_HOME")) return exportedName(mod.DISPATCH_HOME, name);
    if (@hasDecl(mod, "UNIT")) return exportedName(dispatchUnit(mod.UNIT), name);
    return false;
}

/// Exporting a word declares its identity, not a fallback implementation.
/// Check lexical dependencies independently of whether a body is instantiated.
/// Only the source module and its direct imports supply declarations; caller
/// context selects implementations later and cannot repair misspellings.
pub fn validateCalls(comptime scope: anytype, comptime owner: []const u8, comptime words: []const []const u8) void {
    @setEvalBranchQuota(1_000_000);
    for (words) |word| {
        if (declaredValue(scope, word)) |C| {
            if (!@hasDecl(C, "is_word_value"))
                @compileError("jpp: constant '" ++ word ++ "' is not callable.");
        }
        const found = blk: {
            inline for (scope, 0..) |mod, i| {
                const names = if (i == 0) mod.DECLARED else dispatchUnit(mod).EXPORTED;
                inline for (names) |n| if (std.mem.eql(u8, word, n)) break :blk true;
                if (i == 0 and unitScopeHas(mod, word)) break :blk true;
            }
            break :blk false;
        };
        if (!found) @compileError("jpp: undeclared call '" ++ word ++ "' in '" ++ scope[0].MODULE_NAME ++ "." ++ owner ++ "' (define, import, or export the word).");
    }
}

pub fn declaredValue(comptime scope: anytype, comptime name: []const u8) ?type {
    return DeclaredValue(scope, name).value;
}

// Each lexical query has immutable scope/name inputs. Memoize misses as well as
// hits so fresh signature binders do not rescan every import for every method.
fn DeclaredValue(comptime scope: anytype, comptime name: []const u8) type {
    return struct {
        const value = findDeclaredValue(scope, name);
    };
}

fn findDeclaredValue(comptime scope: anytype, comptime name: []const u8) ?type {
    if (builtinType(name)) |T| return Constant(T);
    inline for (scope, 0..) |mod, i| {
        const names = if (i == 0) mod.DECLARED else dispatchUnit(mod).EXPORTED;
        inline for (names) |n| if (std.mem.eql(u8, name, n)) {
            const key = if (i == 0 and !exportedName(mod, name) and !std.mem.eql(u8, name, "main")) mod.MODULE_NAME ++ "#" ++ name else name;
            if (findConstant(.{if (i == 0) mod else dispatchUnit(mod)}, key)) |C| return C;
            return WordValue(key);
        };
        if (i == 0 and unitScopeHas(mod, name)) {
            const unit = if (@hasDecl(mod, "DISPATCH_HOME")) mod.DISPATCH_HOME else dispatchUnit(mod.UNIT);
            if (findConstant(.{unit}, name)) |C| return C;
            return WordValue(name);
        }
    }
    return null;
}

pub fn requireConstant(comptime scope: anytype, comptime name: []const u8) type {
    @setEvalBranchQuota(1_000_000);
    return declaredValue(scope, name) orelse @compileError("jpp: undefined value '" ++ name ++ "' (define it or import its definition).");
}

pub fn requireValue(comptime scope: anytype, comptime name: []const u8) @TypeOf(requireConstant(scope, name).Value) {
    return requireConstant(scope, name).Value;
}

pub fn requireType(comptime scope: anytype, comptime name: []const u8) type {
    const value = requireValue(scope, name);
    if (@TypeOf(value) != type) @compileError("jpp: type annotation requires a type value: '" ++ name ++ "'.");
    return value;
}

pub fn valueQual(comptime value: anytype) Qual {
    if (@TypeOf(value) == type) return .{ .type_value = value };
    if (@TypeOf(value) == bool) return .{ .bool_value = value };
    if (@typeInfo(@TypeOf(value)) == .@"enum") return .{ .enum_value = EnumValue(value) };
    if (@typeInfo(@TypeOf(value)) == .error_set) return .{ .error_value = ErrorValue(value) };
    @compileError("jpp: static patterns currently require type, enum, bool or error values.");
}

/// Declaration lookup is lexical; dispatch remains caller-contextual. A fresh
/// name binds an input. An explicit annotation gives it a signature role even
/// when the body ignores its value. Unused, unannotated slots error, including
/// anonymous ones; a misspelled class must not silently become a generic rule.
pub fn declarationQual(comptime scope: anytype, comptime name: ?[]const u8, comptime q: Qual, comptime used: bool) Qual {
    if (name) |n| {
        if (declaredValue(scope, n)) |C| {
            if (q != .bare and !(q == .exact and q.exact == type))
                @compileError("jpp: defined value '" ++ n ++ "' cannot be rebound by an input annotation.");
            if (q == .exact and @TypeOf(C.Value) != type)
                @compileError("jpp: defined value '" ++ n ++ "' is not a type value.");
            return valueQual(C.Value);
        }
    }
    if (!used and q == .bare) {
        const label = if (name) |n| "'" ++ n ++ "'" else "(anonymous)";
        @compileError("jpp: unused input " ++ label ++ "; annotate its type or predicate, or define/import the intended value.");
    }
    return q;
}

/// Pairwise order, with an identity floor and no implicit closure. Both
/// arguments are type values; a class word's identity comes from a definition.
fn wordLeq(comptime ctx: anytype, comptime a: []const u8, comptime b: []const u8) bool {
    return typeLeq(ctx, Word(a), Word(b));
}

pub fn typeLeq(comptime ctx: anytype, comptime a: type, comptime b: type) bool {
    comptime {
        if (a == b) return true;
        const args = .{ a, b };
        if (resolve(canon(ctx, "<:"), "<:", @TypeOf(args)) == null) return predLeq(ctx, Exact(a), Exact(b));
        return call(ctx, "<:", args);
    }
}

fn gatesAt(comptime m: Method, comptime i: usize) []const Gate {
    comptime {
        const slot = m.signature[i];
        var result: []const Gate = &.{};
        for (m.gates) |g| {
            const bound = if (slot.qual == .tvar) slot.qual.tvar else if (slot.qual == .exact and slot.qual.exact == type) slot.name else continue;
            if (std.mem.eql(u8, bound, g.tvar)) result = result ++ .{g};
        }
        return result;
    }
}

/// A conjunction entails another when each required predicate has a direct
/// witness. Never infer transitivity or treat an unknown relation as equality.
fn gatesLeq(comptime ctx: anytype, comptime a: []const Gate, comptime b: []const Gate) bool {
    comptime {
        for (b) |required| {
            const found = for (a) |given| {
                if (wordLeq(ctx, given.word, required.word)) break true;
            } else false;
            if (!found) return false;
        }
        return true;
    }
}

fn guardSlot(comptime m: Method, comptime name: []const u8) ?usize {
    for (m.signature, 0..) |slot, i| if (std.mem.eql(u8, slot.name, name)) return i;
    return null;
}

fn valueGuardsAt(comptime m: Method, comptime i: usize) []const ValueGuard {
    var result: []const ValueGuard = &.{};
    for (m.value_guards) |guard| {
        if (std.mem.eql(u8, guard.input, m.signature[i].name)) result = result ++ .{guard};
    }
    return result;
}

fn refEqual(comptime a: ValRef, comptime b: ValRef) bool {
    if (std.meta.activeTag(a) != std.meta.activeTag(b)) return false;
    return switch (a) {
        .bound_type => |v| std.mem.eql(u8, v, b.bound_type),
        .lit_s => |v| std.mem.eql(u8, v, b.lit_s),
        .lit_f => |v| @as(u64, @bitCast(v)) == @as(u64, @bitCast(b.lit_f)),
        inline else => |v, tag| v == @field(b, @tagName(tag)),
    };
}

// ANF equality is structural: two independently allocated syntax trees with
// the same calls, arguments and literals denote the same qualifier.
fn flatEqual(comptime a: Flat, comptime b: Flat) bool {
    if (a.ops.len != b.ops.len or !refEqual(a.result, b.result)) return false;
    for (a.ops, b.ops) |x, y| {
        if (x.kind != y.kind or !std.mem.eql(u8, x.callee, y.callee) or
            !std.mem.eql(u8, x.field, y.field) or x.args.len != y.args.len or
            x.labels.len != y.labels.len or x.splats.len != y.splats.len) return false;
        if (x.closure != y.closure or (x.target == null) != (y.target == null)) return false;
        if (x.target) |target| if (!refEqual(target, y.target.?)) return false;
        for (x.args, y.args) |xr, yr| if (!refEqual(xr, yr)) return false;
        for (x.labels, y.labels) |xl, yl| if (!std.mem.eql(u8, xl, yl)) return false;
        for (x.splats, y.splats) |xs, ys| if (xs != ys) return false;
    }
    return true;
}

fn valueGuardsLeq(comptime ctx: anytype, comptime a: []const ValueGuard, comptime b: []const ValueGuard, comptime authored: bool) bool {
    for (b) |required| {
        const found = for (a) |given| {
            if (flatEqual(given.body, required.body)) break true;
            if (authored and given.predicate != null and required.predicate != null and
                wordLeq(ctx, given.predicate.?, required.predicate.?)) break true;
        } else false;
        if (!found) return false;
    }
    return true;
}

fn valueGuardOk(comptime ctx: anytype, comptime guard: ValueGuard, comptime field: std.builtin.Type.StructField) bool {
    const Input = infoPack(&.{fieldInfo(field)});
    const result = GuardEvaluation(ctx, guard.body, Input).value;
    if (result.T != bool) @compileError("jpp: value qualifier must return bool.");
    if (result.value == null)
        @compileError("jpp: value qualifier depends on runtime data; use a predicate on the selected type or tag.");
    return staticValue(result);
}

fn valueGuardsOk(comptime ctx: anytype, comptime m: Method, comptime B: type) bool {
    // A known false conjunct rejects the candidate before an unresolved finite
    // guard needs its case. This agrees with bridgeField's branch pruning.
    for (m.value_guards) |guard| {
        const slot = guardSlot(m, guard.input).?;
        const field = @typeInfo(B).@"struct".fields[slot];
        if (isFiniteSelector(field.type) and !field.is_comptime) continue;
        if (!valueGuardOk(ctx, guard, field)) return false;
    }
    for (m.value_guards) |guard| {
        const field = @typeInfo(B).@"struct".fields[guardSlot(m, guard.input).?];
        if (!isFiniteSelector(field.type) or field.is_comptime) continue;
        if (!valueGuardOk(ctx, guard, field)) return false;
    }
    return true;
}

fn typeOfVar(comptime sig: []const Slot, comptime B: type, comptime name: []const u8) ?type {
    comptime {
        if (@hasField(B, variableKey(name))) return boundType(B, name);
        for (sig, 0..) |s, i| {
            const f = @typeInfo(B).@"struct".fields[i];
            if (std.mem.eql(u8, s.name, name) and f.type == type) return f.defaultValue().?;
            switch (s.qual) {
                .tvar => |v| if (std.mem.eql(u8, v, name)) return fieldTypeAt(B, i),
                else => {},
            }
        }
        return null;
    }
}

fn eqsOk(comptime ctx: anytype, comptime m: Method, comptime B: type) bool {
    comptime {
        for (m.eqs) |e| {
            const Ta = typeOfVar(m.signature, B, e.a) orelse return false;
            const Tb = typeOfVar(m.signature, B, e.b) orelse return false;
            if (!typesEquiv(ctx, Ta, Tb)) return false;
        }
        return true;
    }
}

/// `where T <: Integer` — run the predicate WORD on the type bound to T,
/// resolved through the caller's context. the predicate's slot is qualed
/// on `type`, so the bound type travels as an ordinary argument value.
fn gatesOk(comptime ctx: anytype, comptime m: Method, comptime B: type) bool {
    comptime {
        for (m.gates) |g| {
            const each: ?usize = for (m.signature, 0..) |slot, i| {
                if (slot.elementwise and slot.qual == .tvar and std.mem.eql(u8, slot.qual.tvar, g.tvar)) break i;
            } else null;
            if (each) |i| {
                for (@typeInfo(fieldTypeAt(B, i)).@"struct".fields) |f| {
                    if (!call(ctx, g.word, .{f.type})) return false;
                }
            } else {
                const T = typeOfVar(m.signature, B, g.tvar) orelse return false;
                if (!call(ctx, g.word, .{T})) return false;
            }
        }
        return true;
    }
}

// Compare the same supplied coordinate, not parallel declaration indices.
fn alignedSlot(comptime a: []const Slot, comptime i: usize, comptime b: []const Slot) ?usize {
    if (a[i].section == .positional) {
        var ordinal: usize = 0;
        for (a[0..i]) |slot| if (slot.section == .positional) {
            ordinal += 1;
        };
        var seen: usize = 0;
        for (b, 0..) |slot, j| {
            if (slot.section != .positional) continue;
            if (seen == ordinal) return j;
            seen += 1;
        }
    } else {
        for (b, 0..) |slot, j| if (slot.section == .named and std.mem.eql(u8, slot.name, a[i].name)) return j;
    }
    return null;
}

fn positionalMinimum(comptime sig: []const Slot) usize {
    var n: usize = 0;
    for (sig) |s| if (s.section == .positional and !s.rest) {
        n += 1;
    };
    return n;
}

fn hasRest(comptime sig: []const Slot, comptime section: Section) bool {
    for (sig) |s| if (s.section == section and s.rest) return true;
    return false;
}

fn requiredName(comptime sig: []const Slot, comptime name: []const u8) bool {
    for (sig) |s| if (s.section == .named and !s.rest and std.mem.eql(u8, s.name, name)) return true;
    return false;
}

fn shapeLeq(comptime a: []const Slot, comptime b: []const Slot) bool {
    const amin = positionalMinimum(a);
    const bmin = positionalMinimum(b);
    if (amin < bmin) return false;
    if (!hasRest(b, .positional) and (hasRest(a, .positional) or amin != bmin)) return false;
    for (b) |s| if (s.section == .named and !s.rest and !requiredName(a, s.name)) return false;
    if (!hasRest(b, .named)) {
        if (hasRest(a, .named)) return false;
        for (a) |s| if (s.section == .named and !s.rest and !requiredName(b, s.name)) return false;
    }
    return true;
}

fn shapeNarrower(comptime a: []const Slot, comptime b: []const Slot) bool {
    return shapeLeq(a, b) and !shapeLeq(b, a);
}

// Give a policy the actual coordinates, retaining original shape and coverage.
fn suppliedMethod(comptime m: Method, comptime Raw: type) Method {
    var out = m;
    var sig: []const Slot = &.{};
    for (@typeInfo(Raw).@"struct".fields) |f| {
        var slot = m.signature[slotFor(m.signature, f.name).?];
        // Positional names are irrelevant; named-rest labels belong to the call.
        if (slot.section == .named) slot.name = f.name;
        sig = sig ++ .{slot};
    }
    out.shape = m.signature;
    out.signature = sig;
    return out;
}

// STRATUM 0: the bare ladder — rank-only dominance, no edge refinement,
// no policy word. the machinery's own words resolve HERE, because the
// order must never consult itself (the recursion-break pattern, third
// instance: matcher is ground; judge by seniority; order by bare ladder).
const stratum0_policy = struct {
    pub fn moreSpecific(comptime ctx: anytype, comptime a: Method, comptime b: Method) bool {
        comptime {
            if (a.signature.len != b.signature.len) return false;
            var strictly: bool = false;
            for (0..a.signature.len) |i| {
                const ra = effRank(a, i);
                const j = alignedSlot(a.signature, i, b.signature) orelse return false;
                const rb = effRank(b, j);
                if (ra < rb) return false;
                if (ra > rb) {
                    strictly = true;
                    continue;
                }
                const ga = valueGuardsAt(a, i);
                const gb = valueGuardsAt(b, j);
                if (!valueGuardsLeq(ctx, ga, gb, false)) return false;
                if (!valueGuardsLeq(ctx, gb, ga, false)) strictly = true;
            }
            return strictly or shapeNarrower(a.shape orelse a.signature, b.shape orelse b.signature);
        }
    }
};

const ground_policy = struct {
    pub fn moreSpecific(comptime ctx: anytype, comptime a: Method, comptime b: Method) bool {
        comptime {
            if (a.signature.len != b.signature.len) return false;
            var strictly: bool = false;
            for (a.signature, 0..) |sa, i| {
                const ra = effRank(a, i);
                const j = alignedSlot(a.signature, i, b.signature) orelse return false;
                const rb = effRank(b, j);
                const sb = b.signature[j];
                if (ra < rb) return false;
                if (ra > rb) {
                    strictly = true;
                    continue;
                }
                // equal rank: pred-vs-pred refines through the <: word —
                // f(x<:Integer) beats f(x<:Real) where the edge is declared
                if (sa.qual == .pred and sb.qual == .pred) {
                    const ab = predLeq(ctx, sa.qual.pred, sb.qual.pred);
                    const ba = predLeq(ctx, sb.qual.pred, sa.qual.pred);
                    if (ab and !ba) {
                        strictly = true;
                    }
                    if (!ab) return false; // worse OR incomparable in this coordinate
                }
                if (sa.qual == .exact and sb.qual == .exact) {
                    const ab = exactTypeLeq(sa.qual.exact, sb.qual.exact);
                    const ba = exactTypeLeq(sb.qual.exact, sa.qual.exact);
                    if (!ab) return false;
                    if (!ba) strictly = true;
                }
                const ga = gatesAt(a, i);
                const gb = gatesAt(b, j);
                if (ga.len > 0 or gb.len > 0) {
                    // Legacy function predicates and surface word predicates
                    // have no authored identity bridge: keep them incomparable.
                    if (sa.qual == .pred or sb.qual == .pred) return false;
                    const ab = gatesLeq(ctx, ga, gb);
                    const ba = gatesLeq(ctx, gb, ga);
                    if (!ab) return false;
                    if (!ba) strictly = true;
                }
                const va = valueGuardsAt(a, i);
                const vb = valueGuardsAt(b, j);
                if (!valueGuardsLeq(ctx, va, vb, true)) return false;
                if (!valueGuardsLeq(ctx, vb, va, true)) strictly = true;
            }
            return strictly or shapeNarrower(a.shape orelse a.signature, b.shape orelse b.signature);
        }
    }
};

fn slotRank(comptime q: Qual) u32 {
    return switch (q) {
        .type_value, .enum_value, .bool_value, .error_value => 4,
        .exact => 3,
        .pred => 2,
        .bare, .tvar => 1,
    };
}

/// specificity is a property of the METHOD, not of the slot alone: a
/// binder carrying a `where` gate sits on the predicate rung, because
/// `x<:Integer` and `x::T where T <: Integer` are the same statement
/// (README §4) and must therefore rank the same.
fn effRank(comptime m: Method, comptime i: usize) u32 {
    comptime {
        const s = m.signature[i];
        const coverage: u32 = if (s.rest) 0 else 4;
        switch (s.qual) {
            .tvar => |v| {
                for (m.gates) |g| {
                    if (std.mem.eql(u8, g.tvar, v)) return coverage + 2;
                }
                return coverage + 1;
            },
            else => return coverage + slotRank(s.qual),
        }
    }
}

/// the judge is chosen by SENIORITY, not by judging.
fn policyOf(comptime ctx: anytype) type {
    comptime {
        for (0..ctx.len) |i| {
            if (@hasDecl(ctx[i], "specificity")) return @field(ctx[i], "specificity");
        }
        return ground_policy;
    }
}

// --- context building ----------------------------------------------------------------

pub fn dispatchUnit(comptime mod: type) type {
    return if (@hasDecl(mod, "UNIT")) dispatchUnit(mod.UNIT) else mod;
}

fn dispatchHome(comptime mod: type) type {
    return if (@hasDecl(mod, "DISPATCH_HOME")) mod.DISPATCH_HOME else mod;
}

fn componentOf(comptime mod: type) type {
    return if (@hasDecl(mod, "COMPONENT")) mod.COMPONENT else mod;
}

fn containsUnit(comptime ctx: anytype, comptime mod: type) bool {
    inline for (ctx) |m| if (componentOf(m) == componentOf(mod)) return true;
    return false;
}

pub fn contains(comptime ctx: anytype, comptime mod: type) bool {
    inline for (ctx) |m| if (m == mod) return true;
    return false;
}

fn ExtendAllT(comptime ctx: anytype, comptime mods: anytype, comptime i: usize) type {
    if (i == mods.len) return @TypeOf(ctx);
    if (containsUnit(ctx, dispatchUnit(mods[i]))) return ExtendAllT(ctx, mods, i + 1);
    return ExtendAllT(ctx ++ .{dispatchUnit(mods[i])}, mods, i + 1);
}

fn extendAllFrom(comptime ctx: anytype, comptime mods: anytype, comptime i: usize) ExtendAllT(ctx, mods, i) {
    if (i == mods.len) return ctx;
    if (comptime containsUnit(ctx, dispatchUnit(mods[i]))) return extendAllFrom(ctx, mods, i + 1);
    return extendAllFrom(ctx ++ .{dispatchUnit(mods[i])}, mods, i + 1);
}

fn Extended(comptime ctx: anytype, comptime mods: anytype) type {
    // A declaration caches the value as well as its type. Return-type mirrors
    // otherwise repeat the same context construction through deep inference.
    return struct {
        const value = blk: {
            @setEvalBranchQuota(1_000_000);
            break :blk extendAllFrom(extendAllFrom(.{}, ctx, 0), mods, 0);
        };
    };
}

pub fn extendAll(comptime ctx: anytype, comptime mods: anytype) @TypeOf(Extended(ctx, mods).value) {
    return Extended(ctx, mods).value;
}

fn StaticOf(comptime home: type) if (@hasDecl(home, "STATIC")) @TypeOf(home.STATIC) else @TypeOf(.{home}) {
    if (comptime @hasDecl(home, "STATIC")) return home.STATIC;
    return .{home};
}

// --- context collapse (decl-level canon — validated) ---------------------------------

fn containsWord(comptime words: []const []const u8, comptime w: []const u8) bool {
    for (words) |x| if (std.mem.eql(u8, x, w)) return true;
    return false;
}

fn addDependency(comptime words: *[]const []const u8, comptime word: []const u8) void {
    if (containsWord(words.*, word)) return;
    words.* = words.* ++ .{word};
}

fn flatDependencies(comptime flat: Flat, comptime words: *[]const []const u8) void {
    for (flat.ops) |op| switch (op.kind) {
        .call, .bind_word => addDependency(words, op.callee),
        .word_value => if (wordValueName(op)) |word| addDependency(words, word),
        .closure => {
            const definition = op.closure orelse @compileError("jpp: missing closure definition.");
            for (definition.gates) |gate| addDependency(words, gate.word);
            flatDependencies(definition.body, words);
        },
        // An applied value already owns its creation context.
        .apply, .pack, .project => {},
    };
}

fn flatCreatesCallable(comptime flat: Flat) bool {
    for (flat.ops) |op| {
        if (op.kind == .closure or op.kind == .bind_word) return true;
        if (op.kind == .word_value and wordValueName(op) != null) return true;
    }
    return false;
}

fn footprintCreatesCallable(comptime ctx: anytype, comptime words: []const []const u8) bool {
    for (DependencyModules(ctx).value) |mod| for (words) |word| {
        if (!@hasDecl(mod, word)) continue;
        const MM = @field(mod, word);
        if (@TypeOf(MM) != type or !@hasDecl(MM, "is_mm")) continue;
        for (MM.methods) |method| {
            if (method.body == .ops and flatCreatesCallable(method.body.ops)) return true;
            for (method.value_guards) |guard| if (flatCreatesCallable(guard.body)) return true;
        }
    };
    return false;
}

fn DependencyModules(comptime ctx: anytype) type {
    return struct {
        // Only a discovery universe: these imports do NOT enter the caller's
        // resolution context until the corresponding method is entered.
        const value = blk: {
            @setEvalBranchQuota(1_000_000);
            var mods: [512]type = undefined;
            var n: usize = 0;
            for (ctx) |mod| {
                if (contains(mods[0..n], mod)) continue;
                if (n == mods.len) @compileError("jpp: dependency module limit exceeded.");
                mods[n] = mod;
                n += 1;
            }
            var i: usize = 0;
            while (i < n) : (i += 1) {
                for (StaticOf(mods[i])) |mod| {
                    if (contains(mods[0..n], mod)) continue;
                    if (n == mods.len) @compileError("jpp: dependency module limit exceeded.");
                    mods[n] = mod;
                    n += 1;
                }
            }
            break :blk mods[0..n].*;
        };
    };
}

fn footprint(comptime ctx: anytype, comptime word: []const u8) []const []const u8 {
    comptime {
        @setEvalBranchQuota(1_000_000);
        // The judge and the order can themselves call ordinary words.
        var words: []const []const u8 = &.{ word, "<:", "specificity" };
        const mods = DependencyModules(ctx).value;
        // Scan each discovered word once. Repeatedly rescanning the entire
        // prefix made ordinary deep module graphs exhaust the comptime quota.
        var wi: usize = 0;
        while (wi < words.len) : (wi += 1) {
            const w = words[wi];
            for (mods) |mod| {
                if (!@hasDecl(mod, w)) continue;
                const MM = @field(mod, w);
                if (@TypeOf(MM) != type or !@hasDecl(MM, "is_mm")) continue;
                for (MM.methods) |m| {
                    // a gate is a dependency edge like any call: the
                    // predicate word must survive context collapse or
                    // matching itself becomes unresolvable.
                    for (m.gates) |gt| addDependency(&words, gt.word);
                    for (m.value_guards) |guard| flatDependencies(guard.body, &words);
                    if (m.body != .ops) continue;
                    flatDependencies(m.body.ops, &words);
                }
            }
        }
        return words;
    }
}

fn keeps(comptime mod: type, comptime words: []const []const u8) bool {
    comptime {
        if (@hasDecl(mod, "specificity")) return true; // the judge travels
        if (@hasDecl(mod, "<:")) return true; // and so does the order
        for (words) |w| {
            if (!@hasDecl(mod, w)) continue;
            const MM = @field(mod, w);
            if (@TypeOf(MM) == type and @hasDecl(MM, "is_mm")) return true;
        }
        return false;
    }
}

fn CanonT(comptime acc: anytype, comptime ctx: anytype, comptime words: []const []const u8, comptime i: usize) type {
    if (i == ctx.len) return @TypeOf(acc);
    if (keeps(ctx[i], words)) return CanonT(acc ++ .{ctx[i]}, ctx, words, i + 1);
    return CanonT(acc, ctx, words, i + 1);
}

fn canonFrom(comptime acc: anytype, comptime ctx: anytype, comptime words: []const []const u8, comptime i: usize) CanonT(acc, ctx, words, i) {
    if (i == ctx.len) return acc;
    if (comptime keeps(ctx[i], words)) return canonFrom(acc ++ .{ctx[i]}, ctx, words, i + 1);
    return canonFrom(acc, ctx, words, i + 1);
}

fn Canonical(comptime ctx: anytype, comptime word: []const u8) type {
    return struct {
        const value = blk: {
            @setEvalBranchQuota(1_000_000);
            const units = extendAll(.{}, ctx);
            const words = footprint(units, word);
            // Captured contexts are observable through reflection. Retain the
            // full effective context before any reachable callable is created.
            if (footprintCreatesCallable(units, words)) break :blk units;
            break :blk canonFrom(.{}, units, words, 0);
        };
    };
}

pub fn canon(comptime ctx: anytype, comptime word: []const u8) @TypeOf(Canonical(ctx, word).value) {
    return Canonical(ctx, word).value;
}

// --- resolution ------------------------------------------------------------------------

pub const Resolved = struct { m: Method, B: type, home: type, unit: ?type = null };

pub const ResolutionStatus = enum { selected, missing, ambiguous, cyclic_order };
pub const Applicability = enum { applicable, shape_or_qualifier, equality, predicate, guard };
pub const ResolutionCandidate = struct {
    method: Method,
    home: type,
    unit: ?type = null,
    context_position: usize,
    method_position: usize,
    binding: ?type = null,
    applicability: Applicability,
    /// Index in this report, not a summed rank or an inferred order edge.
    dominated_by: ?usize = null,
    maximal: bool = false,
};
pub const Resolution = struct {
    status: ResolutionStatus,
    selected: ?Resolved = null,
    selected_index: ?usize = null,
    candidates: []const ResolutionCandidate = &.{},
};

fn methodUnit(comptime method: Method) ?type {
    const home = method.declaration_home orelse return null;
    if (@hasDecl(home, "DISPATCH_HOME")) return componentOf(home.DISPATCH_HOME);
    if (@hasDecl(home, "UNIT")) return componentOf(dispatchUnit(home.UNIT));
    return null;
}

/// julia-parity ambiguity semantics, jpp deviation where ratified:
/// collect ALL constructing candidates, compute the MAXIMA under the
/// policy's dominance; two maxima in the SAME module = comptime
/// ambiguity error at the call (julia's MethodError venue — ambiguity
/// may exist harmlessly until a call actually hits it); maxima across
/// DIFFERENT modules = context position, earliest wins (the ordered
/// context doing its ratified job).
pub fn inspectCall(comptime ctx: anytype, comptime word: []const u8, comptime Raw: type) Resolution {
    comptime {
        @setEvalBranchQuota(1_000_000);
        if (std.mem.eql(u8, word, "<:")) {
            const fields = @typeInfo(Raw).@"struct".fields;
            if (fields.len != 2) @compileError("jpp: '<:' requires two type values.");
            for (fields) |f| if (!isOrderField(f))
                @compileError("jpp: '<:' requires two type values.");
        }
        var cands: [64]Resolved = undefined;
        var indices: [64]usize = undefined;
        var candidates: []const ResolutionCandidate = &.{};
        var n: usize = 0;
        for (0..ctx.len) |i| {
            const mod = ctx[i];
            if (!@hasDecl(mod, word)) continue;
            const MM = @field(mod, word);
            if (@TypeOf(MM) != type or !@hasDecl(MM, "is_mm")) continue;
            const earlier_candidates = candidates.len;
            for (MM.methods, 0..) |m, mi| {
                const unit = methodUnit(m);
                // A cycle shares visibility, not an ambiguity scope. Keep
                // each declaration's module, even through a facade or folder.
                const candidate_home = if (unit != null) m.declaration_home.? else dispatchHome(mod);
                // A facade view and its full unit can both be present. They
                // may expose the same authored method, which is one candidate.
                const duplicate = for (candidates[0..earlier_candidates]) |prior| {
                    // Source methods have a fixed declaration home. Legacy
                    // native views without one may use distinct STATIC imports
                    // for their gates, so a contextual rejection is not yet a
                    // duplicate of a later view which could be applicable.
                    const same_applicability = m.declaration_home != null or prior.applicability == .applicable or prior.applicability == .shape_or_qualifier;
                    if (same_applicability and (prior.home == candidate_home or (unit != null and prior.unit == unit)) and std.meta.eql(prior.method, m)) break true;
                } else false;
                if (duplicate) continue;
                const binding = construct(m.signature, Raw);
                const candidate_ctx = extendAll(ctx, StaticOf(m.declaration_home orelse mod));
                // gates resolve caller-first with the home's static as
                // fallback — the same reach a BODY gets. applicability
                // stays caller-derived (a caller extending `Integer` leads
                // by position) without forcing every caller to import the
                // predicate module.
                const applicability: Applicability = if (binding) |B|
                    if (!eqsOk(candidate_ctx, m, B)) .equality else if (!gatesOk(candidate_ctx, m, B)) .predicate else if (!valueGuardsOk(candidate_ctx, m, B)) .guard else .applicable
                else
                    .shape_or_qualifier;
                const ci = candidates.len;
                candidates = candidates ++ .{ResolutionCandidate{
                    .method = m,
                    .home = candidate_home,
                    .unit = unit,
                    .context_position = i,
                    .method_position = mi,
                    .binding = binding,
                    .applicability = applicability,
                }};
                if (applicability != .applicable) continue;
                if (n == cands.len) @compileError("jpp: applicable candidate limit exceeded.");
                const B = binding.?;
                indices[n] = ci;
                cands[n] = .{ .m = m, .B = B, .home = candidate_home, .unit = unit };
                n += 1;
            }
        }
        if (n == 0) return .{ .status = .missing, .candidates = candidates };

        // stratification: the machinery's own words resolve at stratum 0 —
        // resolving `<:` must not consult `<:` (or any shadowable policy).
        const P = if (std.mem.eql(u8, word, "<:") or std.mem.eql(u8, word, "specificity"))
            stratum0_policy
        else
            policyOf(ctx);
        // maxima: candidates no other candidate strictly dominates
        var first_max: ?Resolved = null;
        var first_index: ?usize = null;
        var same_home_clash = false;
        var dominators: [64]?usize = @splat(null);
        for (0..n) |i| {
            var dominated = false;
            for (0..n) |j| {
                if (i == j) continue;
                if (P.moreSpecific(ctx, suppliedMethod(cands[j].m, Raw), suppliedMethod(cands[i].m, Raw))) {
                    dominated = true;
                    dominators[i] = indices[j];
                    break;
                }
            }
            if (dominated) continue;
            if (first_max == null) {
                first_max = cands[i]; // gather order = context order = position
                first_index = indices[i];
            } else if (cands[i].home == first_max.?.home) {
                same_home_clash = true;
            }
        }
        var explained: []const ResolutionCandidate = &.{};
        for (candidates, 0..) |original, ci| {
            var candidate = original;
            for (indices[0..n], 0..) |index, ai| {
                if (index != ci) continue;
                candidate.dominated_by = dominators[ai];
                candidate.maximal = dominators[ai] == null;
                break;
            }
            explained = explained ++ .{candidate};
        }
        return .{
            .status = if (same_home_clash) .ambiguous else if (first_max == null) .cyclic_order else .selected,
            .selected = if (same_home_clash) null else first_max,
            .selected_index = if (same_home_clash) null else first_index,
            .candidates = explained,
        };
    }
}

/// Strict calls and inspectable reflection share exactly one selection pass.
pub fn resolve(comptime ctx: anytype, comptime word: []const u8, comptime Raw: type) ?Resolved {
    const result = comptime inspectCall(ctx, word, Raw);
    switch (result.status) {
        .selected => return result.selected,
        .missing => return null,
        .ambiguous => @compileError("jpp: call of '" ++ word ++ "' is AMBIGUOUS — " ++
            "two maximally specific methods in one module (define the intersection method)." ++
            variantDescription(Raw) ++ candidatesText(ctx, word)),
        .cyclic_order => @compileError("jpp: call of '" ++ word ++ "' has no maximal method (cyclic strict order)."),
    }
}

// Reflection is data about explicit callable values. These helpers receive no
// ambient execution context, and selection analysis never evaluates a body.
fn reflectedModuleName(comptime module: type) []const u8 {
    return if (@hasDecl(module, "MODULE_NAME")) module.MODULE_NAME else @typeName(module);
}

fn ReflectedContext(comptime ctx: anytype) type {
    var fields: [ctx.len]ValueInfo = undefined;
    for (ctx, 0..) |module, i| fields[i] = staticInfo(.{
        .name = @as([]const u8, reflectedModuleName(module)),
        .Module = module,
    });
    return infoPack(&fields);
}

fn ReflectedFields(comptime T: type, comptime names: []const []const u8) type {
    const native = @typeInfo(T).@"struct".fields;
    var fields: [native.len]ValueInfo = undefined;
    for (native, 0..) |field, i| fields[i] = staticInfo(.{
        .name = @as([]const u8, if (names.len > i) names[i] else field.name),
        .Type = field.type,
        .is_static = field.is_comptime,
        // A wrapper preserves the exact known value, including type values.
        .StaticValue = if (field.is_comptime) @as(?type, Constant(field.defaultValue().?)) else @as(?type, null),
    });
    return infoPack(&fields);
}

fn ReflectedSignature(comptime signature: []const Slot) type {
    var fields: [signature.len]ValueInfo = undefined;
    for (signature, 0..) |slot, i| fields[i] = staticInfo(.{
        .name = @as([]const u8, slot.name),
        .section = @as([]const u8, @tagName(slot.section)),
        .rest = slot.rest,
        .elementwise = slot.elementwise,
        .qualifier = @as([]const u8, @tagName(slot.qual)),
        .qual = slot.qual,
    });
    return infoPack(&fields);
}

fn ReflectedCandidates(comptime resolution: Resolution) type {
    var fields: [resolution.candidates.len]ValueInfo = undefined;
    for (resolution.candidates, 0..) |candidate, i| fields[i] = staticInfo(.{
        .name = @as([]const u8, candidate.method.name),
        .home = @as([]const u8, reflectedModuleName(candidate.method.declaration_home orelse candidate.home)),
        .source = candidate.method.source,
        .context_position = candidate.context_position,
        .method_position = candidate.method_position,
        .signature = @as(ReflectedSignature(candidate.method.signature), undefined),
        .applicability = @as([]const u8, @tagName(candidate.applicability)),
        .Bound = candidate.binding,
        .dominated_by = candidate.dominated_by,
        .maximal = candidate.maximal,
        .selected = resolution.selected_index != null and resolution.selected_index.? == i,
        .reason = @as([]const u8, if (candidate.applicability != .applicable) switch (candidate.applicability) {
            .shape_or_qualifier => "argument shape or coordinate qualifier does not match",
            .equality => "a required type equality does not hold",
            .predicate => "a signature predicate does not hold",
            .guard => "a value guard does not hold for the known input facts",
            .applicable => unreachable,
        } else if (candidate.dominated_by != null)
            "another applicable candidate dominates this candidate pointwise"
        else if (resolution.status == .ambiguous)
            "maximal; competing maxima remain in the winning context module"
        else if (resolution.selected_index != null and resolution.selected_index.? == i)
            "maximal in the first context module containing a maximum"
        else
            "maximal but a previous context module wins"),
    });
    return infoPack(&fields);
}

fn ReflectedMethods(comptime ctx: anytype, comptime word: []const u8) type {
    var fields: []const ValueInfo = &.{};
    var seen: []const Method = &.{};
    var homes: []const type = &.{};
    for (ctx, 0..) |module, position| {
        if (!@hasDecl(module, word)) continue;
        const MM = @field(module, word);
        if (@TypeOf(MM) != type or !@hasDecl(MM, "is_mm")) continue;
        for (MM.methods) |method| {
            const home = method.declaration_home orelse dispatchHome(module);
            const duplicate = for (seen, homes) |previous, previous_home| {
                if (home == previous_home and std.meta.eql(method, previous)) break true;
            } else false;
            if (duplicate) continue;
            seen = seen ++ .{method};
            homes = homes ++ .{home};
            fields = fields ++ .{staticInfo(.{
                .name = @as([]const u8, method.name),
                .home = @as([]const u8, reflectedModuleName(home)),
                .source = method.source,
                .context_position = position,
                .signature = @as(ReflectedSignature(method.signature), undefined),
                .declared_return = method.ret,
                .return_variable = method.ret_variable,
            })};
        }
    }
    return infoPack(fields);
}

pub fn CallableReflection(comptime F: type) type {
    if (!isFunction(F)) @compileError("jpp: reflection requires a callable value.");
    const closure = @hasDecl(F, "closure_definition");
    const callable_identity = if (closure) F.closure_definition.id else F.word_name;
    const location = if (closure) F.closure_definition.source else F.source;
    const home_name = if (closure and F.closure_definition.home != null)
        reflectedModuleName(F.closure_definition.home.?)
    else
        "";
    const Captures = if (closure) ReflectedFields(F.Capture, F.closure_definition.captures) else @TypeOf(.{});
    const Signature = if (closure) ReflectedSignature(F.closure_definition.signature) else @TypeOf(.{});
    const Methods = if (closure) @TypeOf(.{}) else ReflectedMethods(F.captured_context, F.word_name);
    return struct {
        comptime kind: []const u8 = if (closure) "closure" else "word",
        comptime identity: []const u8 = callable_identity,
        comptime source: Source = location,
        comptime home: []const u8 = home_name,
        comptime effective_context: ReflectedContext(F.captured_context) = undefined,
        comptime captures: Captures = undefined,
        comptime signature: Signature = undefined,
        comptime methods: Methods = undefined,
        comptime context_is_collapsed: bool = false,
    };
}

pub fn reflectCallable(comptime F: type) CallableReflection(F) {
    return .{};
}

fn unresolvedReflectionInput(comptime Raw: type) bool {
    for (@typeInfo(Raw).@"struct".fields) |field| switch (@typeInfo(field.type)) {
        .@"enum", .bool => if (!field.is_comptime) return true,
        .@"union" => |u| if (u.tag_type != null) return true,
        .error_union => return true,
        .error_set => if (!field.is_comptime) return true,
        else => {},
    };
    return false;
}

fn reflectedOrderInputs(comptime Raw: type) bool {
    const fields = @typeInfo(Raw).@"struct".fields;
    if (fields.len != 2) return false;
    for (fields) |field| if (!isOrderField(field)) return false;
    return true;
}

pub fn CallableAnalysis(comptime F: type, comptime Raw: type) type {
    if (!isFunction(F)) @compileError("jpp: reflection requires a callable value.");
    if (@typeInfo(Raw) != .@"struct") @compileError("jpp: call analysis requires an argument pack.");
    const closure = @hasDecl(F, "closure_definition");
    const order_word = !closure and std.mem.eql(u8, F.word_name, "<:");
    const invalid_order = order_word and !reflectedOrderInputs(Raw);
    const order_identity = order_word and !invalid_order and orderIdentity(Raw);
    // A closure selects its single body by shape. A word may require injected
    // branches before selection, so never report its unsplit fallback as final.
    const incomplete = !closure and !invalid_order and unresolvedReflectionInput(Raw);
    const binding = if (closure) closureBinding(F, Raw) else null;
    const resolution: Resolution = if (closure or incomplete or invalid_order or order_identity)
        .{ .status = if (binding != null or order_identity) .selected else .missing }
    else
        inspectCall(F.captured_context, F.word_name, Raw);
    const Candidates = ReflectedCandidates(resolution);
    const order_default = order_word and !invalid_order and !incomplete and resolution.status == .missing;
    const explanation: []const u8 = if (incomplete)
        "runtime enum/bool/sum inputs require a branch-demand plan; selection was not attempted"
    else if (invalid_order)
        "the order operation requires two known type values"
    else if (order_identity)
        "type identity is the intrinsic, unshadowable order floor"
    else if (order_default)
        "no authored method matches; the intrinsic pairwise order fallback answers"
    else if (closure)
        if (binding != null) "one fixed body accepts this argument pack; body typing is a separate query" else "the argument pack does not bind the fixed body signature"
    else switch (resolution.status) {
        .selected => "pointwise dominance leaves maxima; the first context module wins, with one maximum there",
        .missing => "no candidate passes argument binding and applicability conditions",
        .ambiguous => "the winning context module contains competing maximal candidates",
        .cyclic_order => "every applicable candidate is dominated; the strict order has no maximum",
    };
    return struct {
        comptime status: []const u8 = if (incomplete) "incomplete" else if (order_default) "selected" else @tagName(resolution.status),
        comptime selection_kind: []const u8 = if (incomplete) "unresolved_branches" else if (closure) "fixed_body" else if (order_identity) "order_identity" else if (order_default) "order_default" else "word_methods",
        comptime reason: []const u8 = explanation,
        comptime complete: bool = !incomplete,
        comptime body_checked: bool = false,
        comptime input_facts: ReflectedFields(Raw, &.{}) = undefined,
        comptime candidates: Candidates = undefined,
        comptime selected_index: ?usize = resolution.selected_index,
        comptime Bound: ?type = if (closure) binding else if (resolution.selected) |r| r.B else null,
    };
}

pub fn analyzeCallable(comptime F: type, comptime Raw: type) CallableAnalysis(F, Raw) {
    return .{};
}

test "reflection shares selection and preserves missing and ambiguous outcomes" {
    const Fixture = struct {
        pub const MODULE_NAME = "reflection_fixture";
        pub const choose = MultiMethod("choose", &.{
            .{ .name = "choose", .signature = &.{.{ .name = "x", .qual = .bare }}, .body = .{ .ground = struct {} }, .source = .{ .file = "fixture.jpp", .line = 3 } },
            .{ .name = "choose", .signature = &.{.{ .name = "x", .qual = .{ .exact = i64 } }}, .body = .{ .ground = struct {} }, .source = .{ .file = "fixture.jpp", .line = 4 } },
        });
        pub const clash = MultiMethod("clash", &.{
            .{ .name = "clash", .signature = &.{ .{ .name = "x", .qual = .{ .exact = i64 } }, .{ .name = "y", .qual = .bare } }, .body = .{ .ground = struct {} } },
            .{ .name = "clash", .signature = &.{ .{ .name = "x", .qual = .bare }, .{ .name = "y", .qual = .{ .exact = i64 } } }, .body = .{ .ground = struct {} } },
        });
    };
    const Raw = struct { @"0": i64 };
    const selected = comptime inspectCall(.{Fixture}, "choose", Raw);
    try std.testing.expectEqual(ResolutionStatus.selected, selected.status);
    try std.testing.expectEqual(@as(?usize, 1), selected.selected_index);
    try std.testing.expectEqual(@as(?usize, 1), selected.candidates[0].dominated_by);
    try std.testing.expect(selected.candidates[1].maximal);
    try std.testing.expectEqual(@as(usize, 4), selected.selected.?.m.source.line);
    try std.testing.expectEqual(ResolutionStatus.missing, comptime inspectCall(.{Fixture}, "absent", Raw).status);
    const ambiguous = comptime inspectCall(.{Fixture}, "clash", struct { @"0": i64, @"1": i64 });
    try std.testing.expectEqual(ResolutionStatus.ambiguous, ambiguous.status);
    try std.testing.expect(ambiguous.selected == null);
    try std.testing.expect(ambiguous.candidates[0].maximal and ambiguous.candidates[1].maximal);

    // The bodies deliberately have no Ret/run members. Describing or selecting
    // candidates must not instantiate their body or claim to type-check it.
    const W = BoundWord(.{Fixture}, "choose", .{ .file = "caller.jpp", .line = 9 });
    const description = reflectCallable(W);
    try std.testing.expectEqualStrings("word", description.kind);
    try std.testing.expectEqualStrings("choose", description.identity);
    try std.testing.expectEqualStrings("reflection_fixture", description.effective_context.@"0".name);
    const analysis = analyzeCallable(W, Raw);
    try std.testing.expectEqualStrings("selected", analysis.status);
    try std.testing.expect(!analysis.body_checked);
    try std.testing.expectEqualStrings("fixture.jpp", analysis.candidates.@"1".source.file);
    const E = enum { first, second };
    const deferred = analyzeCallable(W, struct { @"0": E });
    try std.testing.expectEqualStrings("incomplete", deferred.status);
    try std.testing.expect(!deferred.complete);
    const Inert = struct {};
    const WithInert = BoundWord(.{ Inert, Fixture }, "choose", .{});
    try std.testing.expectEqual(
        reflectCallable(WithInert).methods.@"0".context_position,
        analyzeCallable(WithInert, Raw).candidates.@"0".context_position,
    );
    const Alias = struct {
        pub const DISPATCH_HOME = Fixture;
        pub const choose = Fixture.choose;
    };
    const rejected = comptime inspectCall(.{ Fixture, Alias }, "choose", struct { @"0": bool, @"1": bool });
    try std.testing.expectEqual(@as(usize, 2), rejected.candidates.len);
    const Cyclic = struct {
        pub const specificity = struct {
            pub fn moreSpecific(comptime ctx: anytype, comptime a: Method, comptime b: Method) bool {
                _ = ctx;
                _ = a;
                _ = b;
                return true;
            }
        };
    };
    try std.testing.expectEqual(ResolutionStatus.cyclic_order, comptime inspectCall(.{ Cyclic, Fixture }, "choose", Raw).status);
}

test "reflection preserves legacy native view gate contexts" {
    const Reject = struct {
        pub const gate = MultiMethod("gate", &.{.{
            .name = "gate",
            .signature = &.{.{ .name = "T", .qual = .{ .exact = type } }},
            .body = .{ .ops = .{ .ops = &.{}, .result = .{ .lit_b = false } } },
        }});
    };
    const Accept = struct {
        pub const gate = MultiMethod("gate", &.{.{
            .name = "gate",
            .signature = &.{.{ .name = "T", .qual = .{ .exact = type } }},
            .body = .{ .ops = .{ .ops = &.{}, .result = .{ .lit_b = true } } },
        }});
    };
    const Home = struct {};
    const First = struct {
        pub const DISPATCH_HOME = Home;
        pub const STATIC = .{Reject};
        pub const choose = MultiMethod("choose", &.{.{
            .name = "choose",
            .signature = &.{.{ .name = "x", .qual = .{ .tvar = "T" } }},
            .variables = &.{"T"},
            .gates = &.{.{ .tvar = "T", .word = "gate" }},
            .body = .{ .ground = struct {} },
        }});
    };
    const Second = struct {
        pub const DISPATCH_HOME = Home;
        pub const STATIC = .{Accept};
        pub const choose = First.choose;
    };
    const result = comptime inspectCall(.{ First, Second }, "choose", struct { @"0": i64 });
    try std.testing.expectEqual(ResolutionStatus.selected, result.status);
    try std.testing.expectEqual(Applicability.predicate, result.candidates[0].applicability);
    try std.testing.expectEqual(@as(?usize, 1), result.selected_index);
}

fn candidatesText(comptime ctx: anytype, comptime word: []const u8) []const u8 {
    comptime {
        var msg: []const u8 = "";
        for (0..ctx.len) |i| {
            if (!@hasDecl(ctx[i], word)) continue;
            const MM = @field(ctx[i], word);
            if (@TypeOf(MM) != type or !@hasDecl(MM, "is_mm")) continue;
            for (MM.methods) |m| {
                msg = msg ++ "\n  candidate: " ++ m.name ++ "(";
                for (m.signature, 0..) |s, k| {
                    if (k > 0) msg = msg ++ ", ";
                    msg = msg ++ s.name;
                    switch (s.qual) {
                        .type_value => |V| msg = msg ++ "=" ++ @typeName(V),
                        .enum_value => |V| msg = msg ++ "=" ++ @typeName(@TypeOf(V.Value)) ++ "." ++ @tagName(V.Value),
                        .bool_value => |V| msg = msg ++ if (V) "=true" else "=false",
                        .error_value => |V| msg = msg ++ "=error." ++ @errorName(V.Value),
                        .exact => |E| msg = msg ++ "::" ++ @typeName(E),
                        .pred => msg = msg ++ "<:pred",
                        .bare => {},
                        .tvar => |v| msg = msg ++ "::" ++ v,
                    }
                    if (s.rest) msg = msg ++ "...";
                }
                msg = msg ++ ")";
                for (m.gates, 0..) |g, k| {
                    msg = msg ++ (if (k == 0) " where " else ", ") ++ g.tvar ++ " <: " ++ g.word;
                }
                for (m.value_guards, 0..) |guard, k| {
                    msg = msg ++ (if (k == 0 and m.gates.len == 0) " where " else ", ") ++
                        (guard.predicate orelse "boolean expression") ++ "(" ++ guard.input ++ ")";
                }
            }
        }
        return msg;
    }
}

// --- injected variant tables -------------------------------------------------------

/// A selected tagged-union arm. Identity includes the owning union and tag,
/// even when several variants have the same payload type. This is a value
/// snapshot; it does not borrow mutable storage from the original union.
pub fn Variant(comptime U: type, comptime tag: std.meta.Tag(U)) type {
    return struct {
        pub const Union = U;
        pub const Tag = tag;
        payload: @FieldType(U, @tagName(tag)),
    };
}

pub fn isVariantOf(comptime T: type, comptime U: type) bool {
    if (@typeInfo(T) != .@"struct" or @typeInfo(U) != .@"union") return false;
    if (@typeInfo(U).@"union".tag_type == null) return false;
    if (!@hasDecl(T, "Union") or !@hasDecl(T, "Tag")) return false;
    if (@TypeOf(T.Union) != type or T.Union != U) return false;
    if (@TypeOf(T.Tag) != std.meta.Tag(U)) return false;
    return T == Variant(U, T.Tag);
}

pub fn isVariant(comptime T: type, comptime U: type, comptime tag: std.meta.Tag(U)) bool {
    return isVariantOf(T, U) and T.Tag == tag;
}

fn isFiniteSelector(comptime T: type) bool {
    return T == bool or @typeInfo(T) == .@"enum";
}

// Match a possible finite selector branch without enumerating its values.
// Known cases constrain the candidate; only unresolved patterns are widened.
fn possibleSelectorBinding(comptime m: Method, comptime Raw: type) ?type {
    var sig: [m.signature.len]Slot = undefined;
    @memcpy(&sig, m.signature);
    for (@typeInfo(Raw).@"struct".fields) |f| {
        const i = slotFor(m.signature, f.name) orelse return null;
        const q = m.signature[i].qual;
        if (q == .enum_value and !f.is_comptime and @typeInfo(f.type) == .@"enum") {
            sig[i].qual = .{ .exact = @TypeOf(q.enum_value.Value) };
        } else if (q == .bool_value and !f.is_comptime and f.type == bool) {
            sig[i].qual = .{ .exact = bool };
        } else if (!qualOk(q, f)) return null;
    }
    return construct(&sig, Raw);
}

/// Split bool/enum coordinates needed for applicability or a type-valued result.
/// Generic methods retain runtime selectors; calls in their bodies decide locally
/// whether a case is needed. Sum inputs still require their payload refinement.
fn bridgeField(comptime ctx: anytype, comptime word: []const u8, comptime Raw: type) ?usize {
    return bridgeFieldIn(ctx, ctx, word, Raw);
}

fn bridgeFieldIn(comptime ctx: anytype, comptime execution_ctx: anytype, comptime word: []const u8, comptime Raw: type) ?usize {
    return BridgeDemand(ctx, execution_ctx, word, Raw).field;
}

fn BridgeDemand(comptime ctx: anytype, comptime execution_ctx: anytype, comptime word: []const u8, comptime Raw: type) type {
    // Return inference, static-result tracking and execution ask the same
    // question. Cache its value at a declaration, as for LocalInfos, instead
    // of repeatedly walking an entire body for ordinary runtime selectors.
    return struct {
        const field = computeBridgeDemand(ctx, execution_ctx, word, Raw);
    };
}

fn computeBridgeDemand(comptime ctx: anytype, comptime execution_ctx: anytype, comptime word: []const u8, comptime Raw: type) ?usize {
    var has_selector = false;
    for (@typeInfo(Raw).@"struct".fields, 0..) |f, i| {
        switch (@typeInfo(f.type)) {
            .@"enum" => |e| if (!f.is_comptime) {
                if (e.fields.len == 0 and e.is_exhaustive) return i;
                has_selector = true;
            },
            .bool => if (!f.is_comptime) {
                has_selector = true;
            },
            .@"union" => |u| if (u.tag_type != null) return i,
            .error_union => return i,
            .error_set => if (!f.is_comptime or f.type != @TypeOf(ErrorValue(f.defaultValue().?).Value)) return i,
            else => {},
        }
    }
    if (!has_selector) return null;
    var needed: ?usize = null;
    for (ctx) |mod| {
        if (!@hasDecl(mod, word)) continue;
        const MM = @field(mod, word);
        if (@TypeOf(MM) != type or !@hasDecl(MM, "is_mm")) continue;
        candidates: for (MM.methods) |m| {
            const B = possibleSelectorBinding(m, Raw) orelse continue;
            const candidate_ctx = extendAll(ctx, StaticOf(m.declaration_home orelse mod));
            if (!eqsOk(candidate_ctx, m, B) or !gatesOk(candidate_ctx, m, B)) continue;
            // Facts established by an earlier split can rule this method out,
            // removing its demand for any remaining finite selector cases.
            for (m.value_guards) |guard| {
                const field = @typeInfo(B).@"struct".fields[guardSlot(m, guard.input).?];
                if (isFiniteSelector(field.type) and !field.is_comptime) continue;
                if (!valueGuardOk(candidate_ctx, guard, field)) continue :candidates;
            }
            for (@typeInfo(Raw).@"struct".fields, 0..) |f, i| {
                if (f.is_comptime or !isFiniteSelector(f.type)) continue;
                const slot = slotFor(m.signature, f.name).?;
                if (m.signature[slot].qual != .enum_value and m.signature[slot].qual != .bool_value and valueGuardsAt(m, slot).len == 0) continue;
                if (needed == null or i < needed.?) needed = i;
            }
        }
    }
    if (needed) |i| return i;

    // Type-valued intermediate results cannot escape a runtime branch. Lift
    // only their finite selector dependencies to this call, keeping the continuation in
    // the specialized body (e.g. read(reader, offsetType(format), endian)).
    const r = resolve(ctx, word, Raw) orelse return null;
    const xctx = extendAll(execution_ctx, StaticOf(r.m.declaration_home orelse r.home));
    if (r.m.body == .ground) {
        if (methodRet(xctx, r.m, r.B) == type) {
            for (@typeInfo(Raw).@"struct".fields, 0..) |f, i|
                if (isFiniteSelector(f.type) and !f.is_comptime) return i;
        }
        return null;
    }
    return bodySelectorDemand(xctx, r.m, r.B, Raw);
}

fn selectorOrigins(comptime ref: ValRef, comptime m: Method, comptime Raw: type, comptime locals: anytype) [@typeInfo(Raw).@"struct".fields.len]bool {
    const fields = @typeInfo(Raw).@"struct".fields;
    var result: [fields.len]bool = @splat(false);
    switch (ref) {
        .param => |p| for (fields, 0..) |f, j| {
            if (isFiniteSelector(f.type) and !f.is_comptime and slotFor(m.signature, f.name).? == p)
                result[j] = true;
        },
        .local => |l| result = locals[l],
        else => {},
    }
    return result;
}

fn bodySelectorDemand(comptime ctx: anytype, comptime m: Method, comptime B: type, comptime Raw: type) ?usize {
    const flat = m.body.ops;
    const fields = @typeInfo(Raw).@"struct".fields;
    var infos: [flat.ops.len]ValueInfo = undefined;
    var origins: [flat.ops.len][fields.len]bool = undefined;
    for (flat.ops, 0..) |op, i| {
        origins[i] = @splat(false);
        for (op.args) |ref| {
            for (selectorOrigins(ref, m, Raw, origins[0..i]), 0..) |from, j| {
                origins[i][j] = origins[i][j] or from;
            }
        }
        if (op.target) |target| for (selectorOrigins(target, m, Raw, origins[0..i]), 0..) |from, j| {
            origins[i][j] = origins[i][j] or from;
        };
        if (op.kind == .call) {
            const Args = argPack(op, B, infos[0..i]);
            const c = canon(ctx, op.callee);
            if (RetOf(c, op.callee, Args) == type) {
                if (bridgeField(c, op.callee, Args)) |split| {
                    if (!@typeInfo(Args).@"struct".fields[split].is_comptime) {
                        const entries = expandedEntries(op, B, infos[0..i]);
                        const demanded = selectorOrigins(op.args[entries[split].source], m, Raw, origins[0..i]);
                        for (demanded, 0..) |from, j| if (from) return j;
                    }
                }
            }
        }
        if (op.kind == .apply) {
            const F = refInfo(op.target.?, B, infos[0..i]).T;
            const Args = argPack(op, B, infos[0..i]);
            if (ApplyRet(F, Args) == type) {
                if (isBoundWord(F)) {
                    if (bridgeField(F.captured_context, F.word_name, Args)) |split| {
                        const entries = expandedEntries(op, B, infos[0..i]);
                        const demanded = selectorOrigins(op.args[entries[split].source], m, Raw, origins[0..i]);
                        for (demanded, 0..) |from, j| if (from) return j;
                    }
                } else {
                    const ArgsBound = closureArguments(F, Args);
                    const BodyPack = closureBodyPack(F, ArgsBound);
                    if (directDemand(F.captured_context, F.closure_definition.body, BodyPack)) |split| {
                        const definition = F.closure_definition;
                        if (split >= definition.signature.len) {
                            const demanded = selectorOrigins(op.target.?, m, Raw, origins[0..i]);
                            for (demanded, 0..) |from, j| if (from) return j;
                        } else {
                            const entries = expandedEntries(op, B, infos[0..i]);
                            for (@typeInfo(Args).@"struct".fields, 0..) |field, ai| {
                                if (slotFor(definition.signature, field.name).? != split) continue;
                                const demanded = selectorOrigins(op.args[entries[ai].source], m, Raw, origins[0..i]);
                                for (demanded, 0..) |from, j| if (from) return j;
                            }
                        }
                    }
                }
            }
        }
        infos[i] = switch (op.kind) {
            .call => callInfo(ctx, op.callee, argPack(op, B, infos[0..i])),
            .pack => .{ .T = argPack(op, B, infos[0..i]) },
            .project => projectedInfo(refInfo(op.args[0], B, infos[0..i]), op.field),
            .closure => closureInfo(ctx, op, B, infos[0..i]),
            .apply => applyInfo(refInfo(op.target.?, B, infos[0..i]), argPack(op, B, infos[0..i])),
            .bind_word => staticInfo(@as(BoundWord(ctx, op.callee, op.source), .{})),
            .word_value => lexicalValueInfo(ctx, op, B, infos[0..i]),
        };
    }
    return null;
}

fn bridgeTagType(comptime T: type) type {
    if (T == bool) return bool;
    const E = if (@typeInfo(T) == .@"union") std.meta.Tag(T) else T;
    if (!@typeInfo(E).@"enum".is_exhaustive)
        @compileError("jpp: injected switch requires an exhaustive enum.");
    return E;
}

fn bridgeCases(comptime T: type) []const bridgeTagType(T) {
    const E = bridgeTagType(T);
    if (E == bool) return &.{ false, true };
    const fields = @typeInfo(E).@"enum".fields;
    var cases: [fields.len]E = undefined;
    for (fields, 0..) |field, i| cases[i] = @enumFromInt(field.value);
    const frozen = cases;
    return &frozen;
}

const ErrorSuccess = enum { value };

fn branchRaw(comptime Raw: type, comptime i: usize, comptime tag: anytype) type {
    const fields = @typeInfo(Raw).@"struct".fields;
    var infos: [fields.len]ValueInfo = undefined;
    var names: [fields.len][]const u8 = undefined;
    for (fields, 0..) |f, j| {
        names[j] = f.name;
        infos[j] = fieldInfo(f);
        if (i != j) continue;
        switch (@typeInfo(f.type)) {
            .@"enum", .bool => infos[j] = staticInfo(tag),
            .error_set => infos[j] = staticInfo(ErrorValue(tag).Value),
            .error_union => |eu| {
                if (@TypeOf(tag) == ErrorSuccess) {
                    infos[j] = if (f.is_comptime)
                        staticInfo(f.defaultValue().? catch unreachable)
                    else
                        .{ .T = eu.payload };
                } else infos[j] = staticInfo(ErrorValue(tag).Value);
            },
            .@"union" => {
                const V = Variant(f.type, tag);
                infos[j] = if (f.is_comptime)
                    staticInfo(V{ .payload = @field(f.defaultValue().?, @tagName(tag)) })
                else
                    .{ .T = V };
            },
            else => unreachable,
        }
    }
    return namedInfoPack(&infos, &names, false);
}

fn knownBranchRaw(comptime Raw: type, comptime i: usize) type {
    const f = @typeInfo(Raw).@"struct".fields[i];
    const value = f.defaultValue().?;
    return switch (@typeInfo(f.type)) {
        .@"enum", .bool => branchRaw(Raw, i, value),
        .error_union => if (value) |_| branchRaw(Raw, i, ErrorSuccess.value) else |err| branchRaw(Raw, i, err),
        .error_set => branchRaw(Raw, i, value),
        .@"union" => branchRaw(Raw, i, std.meta.activeTag(value)),
        else => unreachable,
    };
}

fn branchPack(raw: anytype, comptime i: usize, comptime tag: anytype, payload: anytype) branchRaw(@TypeOf(raw), i, tag) {
    const Next = branchRaw(@TypeOf(raw), i, tag);
    const SourceType = @typeInfo(@TypeOf(raw)).@"struct".fields[i].type;
    var next: Next = undefined;
    inline for (@typeInfo(Next).@"struct".fields, 0..) |f, j| {
        if (comptime f.is_comptime) continue;
        @field(next, f.name) = if (comptime i != j)
            @field(raw, f.name)
        else if (comptime @typeInfo(SourceType) == .error_union)
            payload
        else
            .{ .payload = payload };
    }
    return next;
}

fn knownBranchPack(raw: anytype, comptime i: usize) knownBranchRaw(@TypeOf(raw), i) {
    const Next = knownBranchRaw(@TypeOf(raw), i);
    var next: Next = undefined;
    inline for (@typeInfo(Next).@"struct".fields) |f| {
        if (comptime !f.is_comptime) @field(next, f.name) = @field(raw, f.name);
    }
    return next;
}

fn selectedRet(comptime rctx: anytype, comptime xctx: anytype, comptime word: []const u8, comptime Raw: type, comptime delegated: bool) type {
    return if (delegated) DelegateRet(rctx, xctx, word, Raw) else RetOf(rctx, word, Raw);
}

fn selectedCall(comptime rctx: anytype, comptime xctx: anytype, comptime word: []const u8, raw: anytype, comptime delegated: bool) selectedRet(rctx, xctx, word, @TypeOf(raw), delegated) {
    return if (delegated) delegate(rctx, xctx, word, raw) else call(rctx, word, raw);
}

fn variantOwner(comptime T: type) ?type {
    if (@typeInfo(T) != .@"struct" or !@hasDecl(T, "Union")) return null;
    if (@TypeOf(T.Union) != type or !isVariantOf(T, T.Union)) return null;
    return T.Union;
}

fn joinedVariantResult(comptime A: type, comptime B: type) ?type {
    if (A == B or B == noreturn) return A;
    if (A == noreturn) return B;
    const a = variantOwner(A);
    const b = variantOwner(B);
    if (a != null and b != null and a.? == b.?) return a.?;
    if (a != null and a.? == B) return B;
    if (b != null and b.? == A) return A;
    const ai = @typeInfo(A);
    const bi = @typeInfo(B);
    if (ai == .error_union) {
        if (bi == .error_union) {
            const payload = joinedVariantResult(ai.error_union.payload, bi.error_union.payload) orelse return null;
            return (ai.error_union.error_set || bi.error_union.error_set)!payload;
        }
        if (bi == .error_set) return (ai.error_union.error_set || B)!ai.error_union.payload;
        const payload = joinedVariantResult(ai.error_union.payload, B) orelse return null;
        return ai.error_union.error_set!payload;
    }
    if (bi == .error_union) return joinedVariantResult(B, A);
    if (ai == .error_set and bi == .error_set) return A || B;
    if (ai == .error_set) return A!B;
    if (bi == .error_set) return B!A;
    return null;
}

fn addBridgeResult(comptime result: type, comptime R: type, comptime word: []const u8) type {
    if (R == noreturn) return result;
    // Describe type-valued branches during demand analysis. Execution still
    // rejects them unless an enclosing specialization keeps the result static.
    if (R == type and (result == noreturn or result == type)) return type;
    if (@typeInfo(R) == .comptime_int or @typeInfo(R) == .comptime_float)
        @compileError("jpp: runtime variant selection cannot return a comptime-only value.");
    return joinedVariantResult(result, R) orelse
        @compileError("jpp: injected switch arms require one result type in '" ++ word ++ "' (" ++ @typeName(result) ++ " versus " ++ @typeName(R) ++ ").");
}

fn finiteErrors(comptime E: type) []const std.builtin.Type.Error {
    return @typeInfo(E).error_set orelse
        @compileError("jpp: injected switch requires a finite error set; narrow anyerror before dispatch.");
}

fn finiteErrorSubset(comptime Narrow: type, comptime Wide: type) bool {
    const narrow = @typeInfo(Narrow).error_set orelse return false;
    const wide = @typeInfo(Wide).error_set orelse return false;
    for (narrow) |item| {
        var found = false;
        for (wide) |candidate| {
            if (std.mem.eql(u8, item.name, candidate.name)) {
                found = true;
                break;
            }
        }
        if (!found) return false;
    }
    return true;
}

fn errorInjectionPaths(comptime R: type, comptime name: []const u8) usize {
    return switch (@typeInfo(R)) {
        .error_set => |errors| blk: {
            for (errors orelse break :blk 0) |candidate| {
                if (std.mem.eql(u8, name, candidate.name)) break :blk 1;
            }
            break :blk 0;
        },
        .error_union => |info| errorInjectionPaths(info.error_set, name) + errorInjectionPaths(info.payload, name),
        else => 0,
    };
}

fn ambiguousErrorInjection(comptime R: type, comptime V: type) bool {
    if (@typeInfo(V) != .error_set) return false;
    const errors = @typeInfo(V).error_set orelse return false;
    inline for (errors) |item| {
        if (errorInjectionPaths(R, item.name) > 1) return true;
    }
    return false;
}

/// Whether a dispatch-refined value can be put back into its owning sum.
/// This relation permits exact values, authentic variants and finite error
/// branches with a unique nesting layer; it deliberately does not perform Zig's
/// scalar coercions. A refined error cannot recover a discarded nesting layer.
pub fn canInjectBranch(comptime R: type, comptime V: type) bool {
    if (R == V or isVariantOf(V, R)) return true;
    if (ambiguousErrorInjection(R, V)) return false;
    if (@typeInfo(R) == .error_union) {
        const info = @typeInfo(R).error_union;
        if (V == info.payload) return true;
        if (@typeInfo(V) == .error_set and finiteErrorSubset(V, info.error_set)) return true;
        if (@typeInfo(V) == .error_union) {
            const source = @typeInfo(V).error_union;
            return finiteErrorSubset(source.error_set, info.error_set) and canInjectBranch(info.payload, source.payload);
        }
        return canInjectBranch(info.payload, V);
    }
    return @typeInfo(R) == .error_set and @typeInfo(V) == .error_set and finiteErrorSubset(V, R);
}

/// Reassemble one compatible branch without changing ownership. Native
/// consumers still retain borrowed inputs or transfer owned results normally.
pub fn injectBranch(comptime R: type, value: anytype) R {
    const V = @TypeOf(value);
    if (comptime !canInjectBranch(R, V)) @compileError("jpp: value is not a compatible branch of the requested type.");
    if (comptime V == R) return value;
    if (comptime isVariantOf(V, R)) return @unionInit(R, @tagName(V.Tag), value.payload);
    if (comptime @typeInfo(R) == .error_union) {
        const info = @typeInfo(R).error_union;
        if (comptime V == info.payload) return @as(R, value);
        if (comptime @typeInfo(V) == .error_set and finiteErrorSubset(V, info.error_set)) return value;
        if (comptime @typeInfo(V) == .error_union) {
            if (value) |payload| return @as(R, injectBranch(info.payload, payload)) else |err| return err;
        }
        return @as(R, injectBranch(info.payload, value));
    }
    return value;
}

fn bridgeResult(comptime R: type, value: anytype) R {
    if (comptime @TypeOf(value) == R) return value;
    if (comptime @typeInfo(R) == .error_union) {
        const Payload = @typeInfo(R).error_union.payload;
        // A successful payload can itself be an error union. Preserve that
        // layer instead of accidentally returning its failure as an outer one.
        if (comptime @TypeOf(value) == Payload) return @as(R, value);
        if (comptime @typeInfo(@TypeOf(value)) == .error_union) {
            if (value) |payload| return @as(R, bridgeResult(Payload, payload)) else |err| return err;
        }
        if (comptime isVariantOf(@TypeOf(value), Payload))
            return @unionInit(Payload, @tagName(@TypeOf(value).Tag), value.payload);
    }
    if (comptime isVariantOf(@TypeOf(value), R))
        return @unionInit(R, @tagName(@TypeOf(value).Tag), value.payload);
    return value;
}

fn bridgeRet(comptime rctx: anytype, comptime xctx: anytype, comptime word: []const u8, comptime Raw: type, comptime i: usize, comptime delegated: bool) type {
    comptime {
        const f = @typeInfo(Raw).@"struct".fields[i];
        if (f.is_comptime) return selectedRet(rctx, xctx, word, knownBranchRaw(Raw, i), delegated);
        var result: type = noreturn;
        const info = @typeInfo(f.type);
        if (info == .error_set or info == .error_union) {
            const E = if (info == .error_union) info.error_union.error_set else f.type;
            const errors = finiteErrors(E);
            if (info == .error_union and info.error_union.payload != noreturn) {
                result = addBridgeResult(result, selectedRet(rctx, xctx, word, branchRaw(Raw, i, ErrorSuccess.value), delegated), word);
            }
            for (errors) |field| {
                const R = selectedRet(rctx, xctx, word, branchRaw(Raw, i, ErrorCase(field.name).Value), delegated);
                result = addBridgeResult(result, R, word);
            }
        } else {
            for (bridgeCases(f.type)) |tag| {
                const R = selectedRet(rctx, xctx, word, branchRaw(Raw, i, tag), delegated);
                result = addBridgeResult(result, R, word);
            }
        }
        return result;
    }
}

fn bridgeCall(comptime rctx: anytype, comptime xctx: anytype, comptime word: []const u8, raw: anytype, comptime i: usize, comptime delegated: bool) bridgeRet(rctx, xctx, word, @TypeOf(raw), i, delegated) {
    const f = comptime @typeInfo(@TypeOf(raw)).@"struct".fields[i];
    const R = bridgeRet(rctx, xctx, word, @TypeOf(raw), i, delegated);
    if (comptime f.is_comptime)
        return selectedCall(rctx, xctx, word, knownBranchPack(raw, i), delegated);
    if (comptime R == type) @compileError("jpp: runtime variant selection cannot return a comptime-only value.");
    const info = comptime @typeInfo(f.type);
    if (comptime info == .error_union) {
        if (@field(raw, f.name)) |payload| {
            if (comptime info.error_union.payload == noreturn) {
                unreachable;
            } else {
                return bridgeResult(R, selectedCall(rctx, xctx, word, branchPack(raw, i, ErrorSuccess.value, payload), delegated));
            }
        } else |err| {
            if (comptime finiteErrors(info.error_union.error_set).len == 0) unreachable;
            switch (err) {
                inline else => |tag| return bridgeResult(R, selectedCall(rctx, xctx, word, branchPack(raw, i, tag, {}), delegated)),
            }
        }
    } else if (comptime info == .error_set) {
        if (comptime finiteErrors(f.type).len == 0) unreachable;
        switch (@field(raw, f.name)) {
            inline else => |tag| return bridgeResult(R, selectedCall(rctx, xctx, word, branchPack(raw, i, tag, {}), delegated)),
        }
    } else {
        if (comptime bridgeCases(f.type).len == 0) unreachable;
        if (comptime info == .@"enum" or info == .bool) {
            switch (@field(raw, f.name)) {
                inline else => |tag| return bridgeResult(R, selectedCall(rctx, xctx, word, branchPack(raw, i, tag, {}), delegated)),
            }
        } else {
            switch (@field(raw, f.name)) {
                inline else => |payload, tag| return bridgeResult(R, selectedCall(rctx, xctx, word, branchPack(raw, i, tag, payload), delegated)),
            }
        }
    }
}

fn variantDescription(comptime Raw: type) []const u8 {
    var description: []const u8 = "";
    for (@typeInfo(Raw).@"struct".fields) |f| {
        if (@typeInfo(f.type) == .@"enum" and f.is_comptime)
            description = description ++ " Input " ++ f.name ++ " = " ++ @typeName(f.type) ++ "." ++ @tagName(f.defaultValue().?) ++ ".";
        if (f.type == bool and f.is_comptime)
            description = description ++ " Input " ++ f.name ++ " = " ++ (if (f.defaultValue().?) "true." else "false.");
        if (@typeInfo(f.type) == .error_set and f.is_comptime)
            description = description ++ " Input " ++ f.name ++ " = error." ++ @errorName(f.defaultValue().?) ++ ".";
        if (variantOwner(f.type)) |U|
            description = description ++ " Input " ++ f.name ++ " = " ++ @typeName(U) ++ "." ++ @tagName(f.type.Tag) ++ ".";
    }
    return description;
}

// --- body interpreter ---------------------------------------------------------------

fn closureMethod(comptime definition: *const ClosureDef) Method {
    return .{
        .name = definition.id,
        .declaration_home = definition.home,
        .signature = definition.signature,
        .body = .{ .ops = definition.body },
        .gates = definition.gates,
        .variables = definition.variables,
        .eqs = definition.eqs,
        .source = definition.source,
    };
}

/// The code, retained creation context and static capture facts are type data;
/// runtime capture values are shallow immutable value snapshots in the instance.
pub fn Closure(comptime ctx: anytype, comptime definition: *const ClosureDef, comptime Captures: type) type {
    if (@typeInfo(Captures) != .@"struct" or @typeInfo(Captures).@"struct".fields.len != definition.captures.len)
        @compileError("jpp: invalid closure capture pack.");
    _ = MultiMethod(definition.id, &.{closureMethod(definition)});
    return ClosureType(ctx, definition, Captures);
}

fn ClosureType(comptime ctx: anytype, comptime definition: *const ClosureDef, comptime Captures: type) type {
    return struct {
        pub const closure_definition = definition;
        pub const captured_context = ctx;
        pub const Capture = Captures;
        captures: Captures,
    };
}

pub fn BoundWord(comptime ctx: anytype, comptime word: []const u8, comptime location: Source) type {
    return struct {
        pub const is_bound_word = true;
        pub const word_name = word;
        pub const Identity = Word(word);
        pub const captured_context = ctx;
        pub const source = location;
    };
}

pub fn isBoundWord(comptime T: type) bool {
    if (@typeInfo(T) != .@"struct" or !@hasDecl(T, "is_bound_word") or
        !@hasDecl(T, "word_name") or !@hasDecl(T, "captured_context") or !@hasDecl(T, "source")) return false;
    if (@TypeOf(T.word_name) != []const u8 or @TypeOf(T.source) != Source) return false;
    return T == BoundWord(T.captured_context, T.word_name, T.source);
}

pub fn isClosure(comptime T: type) bool {
    if (@typeInfo(T) != .@"struct" or !@hasDecl(T, "closure_definition") or
        !@hasDecl(T, "captured_context") or !@hasDecl(T, "Capture")) return false;
    if (@TypeOf(T.closure_definition) != *const ClosureDef or @TypeOf(T.Capture) != type) return false;
    if (@typeInfo(T.Capture) != .@"struct" or @typeInfo(T.Capture).@"struct".fields.len != T.closure_definition.captures.len) return false;
    // Membership must decline malformed lookalikes without instantiating their
    // body or turning metadata validation into an unrelated compilation error.
    return T == ClosureType(T.captured_context, T.closure_definition, T.Capture);
}

pub fn isFunction(comptime T: type) bool {
    return isClosure(T) or isBoundWord(T);
}

fn requireFunction(comptime F: type) void {
    if (!isFunction(F)) @compileError("jpp: value is not callable (expected a function value).");
}

fn closureContext(comptime ctx: anytype, comptime definition: *const ClosureDef) @TypeOf(if (definition.home) |home| extendAll(ctx, StaticOf(home)) else ctx) {
    return if (comptime definition.home) |home| extendAll(ctx, StaticOf(home)) else ctx;
}

fn closureInfo(comptime ctx: anytype, comptime op: Op, comptime B: type, comptime locals: []const ValueInfo) ValueInfo {
    const definition = op.closure orelse @compileError("jpp: missing closure definition.");
    return .{ .T = Closure(closureContext(ctx, definition), definition, argPack(op, B, locals)) };
}

fn lexicalValueInfo(comptime ctx: anytype, comptime op: Op, comptime B: type, comptime locals: []const ValueInfo) ValueInfo {
    if (wordValueName(op)) |word| return staticInfo(@as(BoundWord(ctx, word, op.source), .{}));
    return refInfo(op.target.?, B, locals);
}

pub fn closureBinding(comptime F: type, comptime Raw: type) ?type {
    requireFunction(F);
    if (@typeInfo(Raw) != .@"struct") return null;
    const definition = F.closure_definition;
    const B = construct(definition.signature, Raw) orelse return null;
    const method = closureMethod(definition);
    if (!eqsOk(F.captured_context, method, B) or !gatesOk(F.captured_context, method, B)) return null;
    return B;
}

fn closureArguments(comptime F: type, comptime Raw: type) type {
    return closureBinding(F, Raw) orelse @compileError("jpp: arguments do not match anonymous function '" ++ F.closure_definition.id ++ "'.");
}

fn closureBodyPack(comptime F: type, comptime Args: type) type {
    const definition = F.closure_definition;
    const af = @typeInfo(Args).@"struct".fields;
    const cf = @typeInfo(F.Capture).@"struct".fields;
    var infos: [af.len + cf.len]ValueInfo = undefined;
    var names: [af.len + cf.len][]const u8 = undefined;
    const count = definition.signature.len;
    for (af[0..count], 0..) |f, i| {
        infos[i] = fieldInfo(f);
        names[i] = f.name;
    }
    for (cf, 0..) |f, i| {
        infos[count + i] = fieldInfo(f);
        names[count + i] = "#capture#" ++ definition.captures[i];
    }
    for (af[count..], count + cf.len..) |f, i| {
        infos[i] = fieldInfo(f);
        names[i] = f.name;
    }
    return namedInfoPack(&infos, &names, false);
}

fn closureBodyValues(f: anytype, args: anytype) closureBodyPack(@TypeOf(f), @TypeOf(args)) {
    const F = @TypeOf(f);
    const BodyPack = closureBodyPack(F, @TypeOf(args));
    const count = F.closure_definition.signature.len;
    const captures = @typeInfo(F.Capture).@"struct".fields;
    var bound: BodyPack = undefined;
    inline for (@typeInfo(BodyPack).@"struct".fields, 0..) |field, i| {
        if (comptime field.is_comptime) continue;
        @field(bound, field.name) = if (comptime i >= count and i < count + captures.len)
            @field(f.captures, captures[i - count].name)
        else
            @field(args, field.name);
    }
    return bound;
}

// Reuse the demand walk over a bound pack, without resolving a fabricated word.
fn directMethod(comptime flat: Flat, comptime B: type) Method {
    const fields = @typeInfo(B).@"struct".fields;
    var signature: [fields.len]Slot = undefined;
    for (fields, 0..) |field, i| signature[i] = .{ .name = field.name, .section = .named, .qual = .bare };
    const frozen = signature;
    return .{ .name = "anonymous function", .signature = &frozen, .body = .{ .ops = flat } };
}

fn directDemand(comptime ctx: anytype, comptime flat: Flat, comptime B: type) ?usize {
    for (@typeInfo(B).@"struct".fields) |field| {
        if (!field.is_comptime and isFiniteSelector(field.type))
            return bodySelectorDemand(ctx, directMethod(flat, B), B, B);
    }
    return null;
}

fn directRet(comptime ctx: anytype, comptime flat: Flat, comptime B: type) type {
    if (directDemand(ctx, flat, B)) |index| {
        const field = @typeInfo(B).@"struct".fields[index];
        var result: type = noreturn;
        for (bridgeCases(field.type)) |tag| {
            result = addBridgeResult(result, directRet(ctx, flat, branchRaw(B, index, tag)), "anonymous function");
        }
        return result;
    }
    return flatRet(ctx, flat, B);
}

fn directExec(comptime ctx: anytype, comptime flat: Flat, bound: anytype) directRet(ctx, flat, @TypeOf(bound)) {
    if (comptime directDemand(ctx, flat, @TypeOf(bound))) |index| {
        const field = comptime @typeInfo(@TypeOf(bound)).@"struct".fields[index];
        const R = directRet(ctx, flat, @TypeOf(bound));
        if (comptime R == type) @compileError("jpp: runtime function application cannot return a comptime-only value.");
        switch (@field(bound, field.name)) {
            inline else => |tag| return bridgeResult(R, directExec(ctx, flat, branchPack(bound, index, tag, {}))),
        }
    }
    return exec(ctx, flat, bound);
}

pub fn ApplyRet(comptime F: type, comptime Raw: type) type {
    requireFunction(F);
    if (@typeInfo(Raw) != .@"struct") @compileError("jpp: function application requires an argument pack.");
    if (isBoundWord(F)) return RetOf(F.captured_context, F.word_name, Raw);
    return directRet(F.captured_context, F.closure_definition.body, closureBodyPack(F, closureArguments(F, Raw)));
}

/// Apply a callable using its retained creation context. The callable and raw
/// arguments are borrowed for this call; the ordinary result is owned. Native
/// consumers must transfer that result or release it after their final use.
pub fn apply(f: anytype, raw: anytype) ApplyRet(@TypeOf(f), @TypeOf(raw)) {
    const F = @TypeOf(f);
    if (comptime isBoundWord(F)) return call(F.captured_context, F.word_name, raw);
    const args = bindValues(F.closure_definition.signature, closureArguments(F, @TypeOf(raw)), raw);
    return directExec(F.captured_context, F.closure_definition.body, closureBodyValues(f, args));
}

fn FoldRangeResult(comptime S: type, comptime Errors: type) type {
    return struct { state: S, status: Errors!void };
}

fn FoldRangeProtocol(comptime F: type, comptime S: type) type {
    switch (@typeInfo(S)) {
        .type, .comptime_int, .comptime_float, .enum_literal, .@"fn", .@"opaque", .noreturn => @compileError("jpp: tryFoldRange requires a runtime state type."),
        else => {},
    }
    const R = ApplyRet(F, std.meta.Tuple(&.{ S, i64 }));
    const fallible = R != S;
    const Errors = if (!fallible) error{} else blk: {
        if (@typeInfo(R) != .error_union or @typeInfo(R).error_union.payload != S)
            @compileError("jpp: tryFoldRange callback must return the state type or a finite error union containing it.");
        const E = @typeInfo(R).error_union.error_set;
        if (@typeInfo(E).error_set == null)
            @compileError("jpp: tryFoldRange callback requires a finite error set.");
        break :blk E;
    };
    return struct {
        const may_fail = fallible;
        const Result = FoldRangeResult(S, Errors);
    };
}

pub fn TryFoldRangeResult(comptime F: type, comptime S: type) type {
    return FoldRangeProtocol(F, S).Result;
}

/// A bounded-stack left fold over indices [0, count). Arguments are borrowed;
/// the result owns its last successful state, including after callback failure.
/// An exact state-typed result is data, even when that type contains errors.
pub fn tryFoldRange(f: anytype, count: i64, initial: anytype) TryFoldRangeResult(@TypeOf(f), @TypeOf(initial)) {
    const Protocol = FoldRangeProtocol(@TypeOf(f), @TypeOf(initial));
    if (count < 0) @panic("jpp: tryFoldRange requires a nonnegative count.");
    var state = retain(initial);
    var index: i64 = 0;
    while (index < count) : (index += 1) {
        const next = if (comptime Protocol.may_fail)
            apply(f, .{ state, index }) catch |err| return .{ .state = state, .status = err }
        else
            apply(f, .{ state, index });
        // apply already owns next, including when it aliases the old state.
        release(state);
        state = next;
    }
    return .{ .state = state, .status = {} };
}

fn ManagedControl(comptime P: type) type {
    return struct {
        references: usize,
        allocator: std.mem.Allocator,
        payload: P,
        dispose: *const fn (*@This()) void,
    };
}

fn NativeManagedHeader(comptime P: type) type {
    return struct {
        control: ManagedControl(P),
        finalizer: *const fn (P) void,

        fn dispose(control: *ManagedControl(P)) void {
            const self: *@This() = @fieldParentPtr("control", control);
            const allocator = control.allocator;
            self.finalizer(control.payload);
            release(control.payload);
            allocator.destroy(self);
        }
    };
}

fn CallableManagedHeader(comptime P: type, comptime F: type) type {
    return struct {
        control: ManagedControl(P),
        finalizer: F,

        fn dispose(control: *ManagedControl(P)) void {
            const self: *@This() = @fieldParentPtr("control", control);
            const allocator = control.allocator;
            apply(self.finalizer, .{control.payload});
            release(control.payload);
            release(self.finalizer);
            allocator.destroy(self);
        }
    };
}

/// A shared, single-threaded owning handle. Source fields are opaque; native
/// adapters explicitly borrow the payload through `managedValue`.
pub fn Managed(comptime P: type) type {
    return struct {
        pub const Payload = P;
        control: *ManagedControl(P),
    };
}

pub fn isManaged(comptime T: type) bool {
    if (@typeInfo(T) != .@"struct" or !@hasDecl(T, "Payload") or @TypeOf(T.Payload) != type) return false;
    const fields = @typeInfo(T).@"struct".fields;
    if (fields.len != 1 or !std.mem.eql(u8, fields[0].name, "control") or fields[0].is_comptime) return false;
    if (@typeInfo(fields[0].type) != .pointer) return false;
    return T == Managed(T.Payload);
}

fn ManagedPayload(comptime T: type) type {
    if (!isManaged(T)) @compileError("jpp: managedValue requires a managed handle.");
    return T.Payload;
}

pub fn managedValue(handle: anytype) *ManagedPayload(@TypeOf(handle)) {
    return &handle.control.payload;
}

/// Success owns a new control and retains managed children of the supplied
/// payload. Failure consumes nothing. The stable finalizer releases native
/// resources; managed children are released afterward, before the control.
pub fn createManaged(allocator: std.mem.Allocator, payload: anytype, finalizer: *const fn (@TypeOf(payload)) void) std.mem.Allocator.Error!Managed(@TypeOf(payload)) {
    const Header = NativeManagedHeader(@TypeOf(payload));
    const header = try allocator.create(Header);
    header.* = .{ .control = .{ .references = 1, .allocator = allocator, .payload = retain(payload), .dispose = Header.dispose }, .finalizer = finalizer };
    return .{ .control = &header.control };
}

/// Store a callable finalizer with its captured context and values in the same
/// control allocation. Allocation failure consumes nothing. Its erased capture
/// type cannot carry scoped borrows; otherwise Managed(P) would hide the region.
pub fn createManagedWith(allocator: std.mem.Allocator, payload: anytype, finalizer: anytype) std.mem.Allocator.Error!Managed(@TypeOf(payload)) {
    const P = @TypeOf(payload);
    const F = @TypeOf(finalizer);
    if (comptime containsScopedBorrow(F, &.{}))
        @compileError("jpp: managed finalizer cannot capture a scoped borrow.");
    if (comptime ApplyRet(F, std.meta.Tuple(&.{P})) != void)
        @compileError("jpp: managed finalizer must return void.");
    const Header = CallableManagedHeader(P, F);
    const header = try allocator.create(Header);
    header.* = .{ .control = .{ .references = 1, .allocator = allocator, .payload = retain(payload), .dispose = Header.dispose }, .finalizer = retain(finalizer) };
    return .{ .control = &header.control };
}

fn Owned(comptime T: type) type {
    return struct {
        pub const OwnedPayload = T;
        value: T,
    };
}

fn isOwned(comptime T: type) bool {
    if (@typeInfo(T) != .@"struct" or !@hasDecl(T, "OwnedPayload") or @TypeOf(T.OwnedPayload) != type) return false;
    const fields = @typeInfo(T).@"struct".fields;
    if (fields.len != 1 or !std.mem.eql(u8, fields[0].name, "value") or fields[0].is_comptime or fields[0].type != T.OwnedPayload) return false;
    return T == Owned(T.OwnedPayload);
}

/// A native return transfers this owned value. Unmarked native returns borrow
/// their contents, so the call boundary retains a copy for its source caller.
pub fn owned(value: anytype) Owned(@TypeOf(value)) {
    return .{ .value = value };
}

fn nativeResultType(comptime T: type) type {
    return ownedValueType(if (isOwned(T)) T.OwnedPayload else T);
}

// Ownership legality is a typing rule, including during return reflection.
// Do not defer this check until execution happens to retain or release a value.
fn ownedValueType(comptime T: type) type {
    _ = hasManaged(T);
    return T;
}

fn nativeResult(value: anytype) nativeResultType(@TypeOf(value)) {
    return if (comptime isOwned(@TypeOf(value))) value.value else retain(value);
}

fn hasManaged(comptime T: type) bool {
    return ManagedContents(T).value;
}

fn ManagedContents(comptime T: type) type {
    return struct {
        const value = managedContents(T);
    };
}

fn managedContents(comptime T: type) bool {
    if (isManaged(T)) return true;
    if (isBorrowed(T)) return false;
    return switch (@typeInfo(T)) {
        .@"struct" => |info| blk: {
            var found = false;
            for (info.fields) |field| {
                if (!hasManaged(field.type)) continue;
                if (field.is_comptime) @compileError("jpp: managed values cannot be stored in comptime fields.");
                found = true;
            }
            break :blk found;
        },
        .@"union" => |info| blk: {
            var found = false;
            for (info.fields) |field| if (hasManaged(field.type)) {
                if (info.tag_type == null) @compileError("jpp: managed values require a tagged union.");
                found = true;
            };
            break :blk found;
        },
        .array => |info| info.len != 0 and hasManaged(info.child),
        .optional => |info| hasManaged(info.child),
        .error_union => |info| hasManaged(info.payload),
        // Native pointers and slices are borrowed transport, not containers
        // whose pointees are implicitly owned by every copy of the address.
        else => false,
    };
}

/// Retain a borrowed value and return an owned copy. Aggregates own their stored
/// managed members; borrowed scopes and raw native pointers remain nonowning.
pub fn retain(value: anytype) @TypeOf(value) {
    retainContents(value);
    return value;
}

fn retainContents(value: anytype) void {
    const T = @TypeOf(value);
    if (comptime !hasManaged(T)) return;
    if (comptime isManaged(T)) {
        if (value.control.references == std.math.maxInt(usize)) @panic("jpp: managed reference count overflow");
        value.control.references += 1;
    } else switch (@typeInfo(T)) {
        .@"struct" => |info| inline for (info.fields) |field| {
            if (comptime !field.is_comptime) retainContents(@field(value, field.name));
        },
        .array => for (value) |element| {
            retainContents(element);
        },
        .optional => if (value) |payload| {
            retainContents(payload);
        },
        .error_union => if (value) |payload| {
            retainContents(payload);
        } else |_| {},
        .@"union" => switch (value) {
            inline else => |payload| {
                retainContents(payload);
            },
        },
        else => unreachable,
    }
}

/// Drop one owned value. Finalization uses its creation-time native callback,
/// never the dispatch context of the last caller. Reference cycles are not
/// collected; these counts are intentionally single-threaded.
pub fn release(value: anytype) void {
    const T = @TypeOf(value);
    if (comptime !hasManaged(T)) return;
    if (comptime isManaged(T)) {
        const control = value.control;
        std.debug.assert(control.references != 0);
        control.references -= 1;
        if (control.references == 0) {
            control.dispose(control);
        }
    } else switch (@typeInfo(T)) {
        .@"struct" => |info| inline for (0..info.fields.len) |reverse| {
            const field = info.fields[info.fields.len - 1 - reverse];
            if (comptime !field.is_comptime) release(@field(value, field.name));
        },
        .array => |info| {
            var i: usize = info.len;
            while (i != 0) {
                i -= 1;
                release(value[i]);
            }
        },
        .optional => if (value) |payload| release(payload),
        .error_union => if (value) |payload| release(payload) else |_| {},
        .@"union" => switch (value) {
            inline else => |payload| release(payload),
        },
        else => unreachable,
    }
}

/// A native adapter may read `.value` or derive another branded view with
/// `reborrow`. Ordinary source projection and splats cannot remove this brand.
pub fn Borrowed(comptime RegionType: type, comptime PayloadType: type) type {
    return struct {
        pub const Region = RegionType;
        pub const Payload = PayloadType;
        value: PayloadType,
    };
}

pub fn isBorrowed(comptime T: type) bool {
    if (@typeInfo(T) != .@"struct" or !@hasDecl(T, "Region") or !@hasDecl(T, "Payload")) return false;
    if (@TypeOf(T.Region) != type or @TypeOf(T.Payload) != type) return false;
    const fields = @typeInfo(T).@"struct".fields;
    if (fields.len != 1 or !std.mem.eql(u8, fields[0].name, "value") or
        fields[0].type != T.Payload or fields[0].is_comptime) return false;
    return T == Borrowed(T.Region, T.Payload);
}

fn rejectBorrowExtraction(comptime T: type) void {
    if (comptime isBorrowed(T)) @compileError("jpp: scoped borrow fields are opaque.");
    if (comptime isManaged(T)) @compileError("jpp: managed handle fields are opaque.");
    if (comptime isOwned(T)) @compileError("jpp: native ownership markers are opaque.");
}

fn Reborrowed(comptime Parent: type, comptime Payload: type) type {
    if (!isBorrowed(Parent)) @compileError("jpp: reborrow requires a scoped borrow.");
    return Borrowed(Parent.Region, Payload);
}

pub fn reborrow(parent: anytype, value: anytype) Reborrowed(@TypeOf(parent), @TypeOf(value)) {
    return .{ .value = value };
}

// Regions are identities of scope specializations, not runtime allocations.
// Reentrant uses of one specialization consequently share a conservative brand.
fn ResourceRegion(comptime F: type, comptime Acquire: type, comptime Release: type) type {
    return struct {
        const Body = F;
        const Acquisition = Acquire;
        const Cleanup = Release;
    };
}

fn retainsRegion(comptime T: type, comptime Region: type, comptime seen: []const type) bool {
    if (isBorrowed(T) and T.Region == Region) return true;
    for (seen) |previous| if (T == previous) return false;
    const visited = seen ++ .{T};
    return switch (@typeInfo(T)) {
        .@"struct" => |info| blk: {
            for (info.fields) |field| if (retainsRegion(field.type, Region, visited)) break :blk true;
            break :blk false;
        },
        .@"union" => |info| blk: {
            for (info.fields) |field| if (retainsRegion(field.type, Region, visited)) break :blk true;
            break :blk false;
        },
        .array => |info| retainsRegion(info.child, Region, visited),
        .vector => |info| retainsRegion(info.child, Region, visited),
        .optional => |info| retainsRegion(info.child, Region, visited),
        .error_union => |info| retainsRegion(info.payload, Region, visited),
        .pointer => |info| retainsRegion(info.child, Region, visited),
        else => false,
    };
}

fn containsScopedBorrow(comptime T: type, comptime seen: []const type) bool {
    if (isBorrowed(T)) return true;
    for (seen) |previous| if (T == previous) return false;
    const visited = seen ++ .{T};
    return switch (@typeInfo(T)) {
        .@"struct" => |info| blk: {
            for (info.fields) |field| if (containsScopedBorrow(field.type, visited)) break :blk true;
            break :blk false;
        },
        .@"union" => |info| blk: {
            for (info.fields) |field| if (containsScopedBorrow(field.type, visited)) break :blk true;
            break :blk false;
        },
        .array => |info| containsScopedBorrow(info.child, visited),
        .vector => |info| containsScopedBorrow(info.child, visited),
        .optional => |info| containsScopedBorrow(info.child, visited),
        .error_union => |info| containsScopedBorrow(info.payload, visited),
        .pointer => |info| containsScopedBorrow(info.child, visited),
        else => false,
    };
}

fn scopedFiniteErrors(comptime E: type) void {
    if (@typeInfo(E).error_set == null) @compileError("jpp: scoped resource callbacks require finite error sets.");
}

fn requireResourceValue(comptime T: type, comptime role: []const u8) void {
    switch (@typeInfo(T)) {
        .type, .comptime_int, .comptime_float, .enum_literal, .@"fn", .@"opaque" => @compileError("jpp: scoped resource " ++ role ++ " requires a runtime value."),
        else => {},
    }
}

fn ScopedResource(comptime F: type, comptime Acquire: type, comptime Release: type) type {
    const Acquired = ApplyRet(Acquire, @TypeOf(.{}));
    if (@typeInfo(Acquired) == .error_set or Acquired == noreturn)
        @compileError("jpp: scoped resource acquisition requires an owner or a finite error union containing an owner.");
    const Owner = if (@typeInfo(Acquired) == .error_union) @typeInfo(Acquired).error_union.payload else Acquired;
    requireResourceValue(Owner, "acquisition");
    if (Owner == noreturn) @compileError("jpp: scoped resource acquisition requires an owner.");
    if (@typeInfo(Acquired) == .error_union) scopedFiniteErrors(@typeInfo(Acquired).error_union.error_set);
    const Region = ResourceRegion(F, Acquire, Release);
    const Borrow = Borrowed(Region, Owner);
    const Args = std.meta.Tuple(&.{Borrow});
    const Result = ApplyRet(F, Args);
    requireResourceValue(Result, "callback result");
    if (retainsRegion(Result, Region, &.{})) @compileError("jpp: scoped borrow escapes its resource scope.");
    if (ApplyRet(Release, Args) != void) @compileError("jpp: scoped resource release must return void.");
    if (@typeInfo(Result) == .error_set) scopedFiniteErrors(Result);
    if (@typeInfo(Result) == .error_union) scopedFiniteErrors(@typeInfo(Result).error_union.error_set);
    const Return = if (@typeInfo(Acquired) == .error_union) blk: {
        const Errors = @typeInfo(Acquired).error_union.error_set;
        break :blk switch (@typeInfo(Result)) {
            .error_set => Errors || Result,
            .error_union => |info| (Errors || info.error_set)!info.payload,
            .noreturn => Errors,
            else => Errors!Result,
        };
    } else Result;
    return struct {
        const AcquiredType = Acquired;
        const BorrowType = Borrow;
        const ReturnType = Return;
    };
}

pub fn ScopedResourceRet(comptime F: type, comptime Acquire: type, comptime Release: type) type {
    return ScopedResource(F, Acquire, Release).ReturnType;
}

/// Acquisition failure invokes neither callback nor release. After acquisition,
/// release runs once on normal completion, including a returned native error.
/// Arbitrary native adapters remain trusted: this is not general alias analysis.
pub fn withScopedResource(f: anytype, acquire: anytype, cleanup: anytype) ScopedResourceRet(@TypeOf(f), @TypeOf(acquire), @TypeOf(cleanup)) {
    const Scope = ScopedResource(@TypeOf(f), @TypeOf(acquire), @TypeOf(cleanup));
    const owner = if (comptime @typeInfo(Scope.AcquiredType) == .error_union) try apply(acquire, .{}) else apply(acquire, .{});
    defer release(owner);
    const borrow = Scope.BorrowType{ .value = owner };
    defer apply(cleanup, .{borrow});
    return apply(f, .{borrow});
}

fn applyInfo(comptime target: ValueInfo, comptime Raw: type) ValueInfo {
    const F = target.T;
    if (isBoundWord(F)) return callInfo(F.captured_context, F.word_name, Raw);
    const T = ApplyRet(F, Raw);
    if (T == type) return staticInfo(apply(if (target.value != null) staticValue(target) else @as(F, undefined), @as(Raw, undefined)));
    const B = closureBodyPack(F, closureArguments(F, Raw));
    if (directDemand(F.captured_context, F.closure_definition.body, B) != null) return .{ .T = T };
    const infos = localInfo(F.captured_context, F.closure_definition.body, B);
    const result = refInfo(F.closure_definition.body.result, B, &infos);
    return if (result.T == T) result else .{ .T = T };
}

fn fieldTypeAt(comptime B: type, comptime i: usize) type {
    return @typeInfo(B).@"struct".fields[i].type;
}

fn fieldAt(s: anytype, comptime i: usize) fieldTypeAt(@TypeOf(s), i) {
    return @field(s, @typeInfo(@TypeOf(s)).@"struct".fields[i].name);
}

// Static availability belongs to fields, not to incidental constant folding.
// A static field carries its actual value in the pack type; a runtime field
// carries only its type. This also preserves non-type selectors from grounds.
const ValueInfo = struct { T: type, value: ?*const anyopaque = null };

fn staticInfo(comptime value: anytype) ValueInfo {
    if (hasManaged(@TypeOf(value))) @compileError("jpp: managed values cannot be stored in comptime fields.");
    return .{ .T = @TypeOf(value), .value = @ptrCast(&value) };
}

fn staticValue(comptime info: ValueInfo) info.T {
    return @as(*const info.T, @ptrCast(@alignCast(info.value.?))).*;
}

fn fieldInfo(comptime f: std.builtin.Type.StructField) ValueInfo {
    if (f.is_comptime and hasManaged(f.type)) @compileError("jpp: managed values cannot be stored in comptime fields.");
    return .{ .T = f.type, .value = if (f.is_comptime) f.default_value_ptr else null };
}

// Declaration checks may inspect literal/module values without executing a
// method. Unknown arguments, type binders and call results remain deferred.
fn lexicalInfo(comptime ref: ValRef, comptime locals: []const ?ValueInfo, comptime params: []const ?ValueInfo) ?ValueInfo {
    return switch (ref) {
        .type_value => |T| staticInfo(T),
        .constant => |C| staticInfo(C.Value),
        .lit_i => |v| staticInfo(@as(i64, v)),
        .lit_f => |v| staticInfo(@as(f64, v)),
        .lit_s => |v| staticInfo(@as([]const u8, v)),
        .lit_b => |v| staticInfo(v),
        .local => |i| locals[i],
        .param => |i| if (i < params.len) params[i] else null,
        .bound_type, .param_type => null,
    };
}

fn validateStaticProjections(comptime flat: Flat) void {
    validateLexicalFlat(flat, &.{});
}

fn validateLexicalFlat(comptime flat: Flat, comptime params: []const ?ValueInfo) void {
    var locals: [flat.ops.len]?ValueInfo = @splat(null);
    for (flat.ops, 0..) |op, i| {
        if (op.kind == .word_value and wordValueName(op) == null)
            locals[i] = lexicalInfo(op.target.?, locals[0..i], params);
        if (op.kind == .closure) {
            const definition = op.closure.?;
            _ = MultiMethod(definition.id, &.{closureMethod(definition)});
            var captures: [definition.signature.len + definition.captures.len]?ValueInfo = @splat(null);
            for (op.args, definition.signature.len..) |arg, j|
                captures[j] = lexicalInfo(arg, locals[0..i], params);
            validateLexicalFlat(definition.body, &captures);
        }
        if (op.kind != .project) continue;
        if (lexicalInfo(op.args[0], locals[0..i], params)) |parent|
            locals[i] = projectedInfo(parent, op.field);
    }
}

fn refInfo(comptime r: ValRef, comptime B: type, comptime locals: []const ValueInfo) ValueInfo {
    return switch (r) {
        .bound_type => |name| staticInfo(boundType(B, name)),
        .param_type => |p| staticInfo(fieldTypeAt(B, p)),
        .type_value => |V| staticInfo(V),
        .constant => |C| staticInfo(C.Value),
        .param => |p| fieldInfo(@typeInfo(B).@"struct".fields[p]),
        .local => |l| locals[l],
        .lit_i => .{ .T = i64 },
        .lit_f => .{ .T = f64 },
        .lit_s => .{ .T = []const u8 },
        .lit_b => .{ .T = bool },
    };
}

fn allFieldsKnown(comptime B: type) bool {
    for (@typeInfo(B).@"struct".fields) |field| if (!field.is_comptime) return false;
    return true;
}

fn GuardEvaluation(comptime ctx: anytype, comptime flat: Flat, comptime B: type) type {
    return struct {
        const value = blk: {
            @setEvalBranchQuota(1_000_000);
            break :blk guardFlatInfo(ctx, flat, B);
        };
    };
}

// Guard expressions run at compilation, so their own literals are known. This
// does not change the ordinary body's rule that incidental literals stay data.
fn guardRef(comptime ref: ValRef) ValRef {
    return switch (ref) {
        .lit_i => |v| .{ .constant = Constant(@as(i64, v)) },
        .lit_f => |v| .{ .constant = Constant(@as(f64, v)) },
        .lit_s => |v| .{ .constant = Constant(@as([]const u8, v)) },
        .lit_b => |v| .{ .constant = Constant(v) },
        else => ref,
    };
}

fn guardCallInfo(comptime ctx: anytype, comptime word: []const u8, comptime Raw: type) ValueInfo {
    // A native ground may run only with real, known values. Zig's comptime
    // execution also prevents it from observing or mutating runtime state.
    if (allFieldsKnown(Raw)) return staticInfo(call(ctx, word, @as(Raw, undefined)));
    const c = canon(ctx, word);
    if (bridgeField(c, word, Raw) != null)
        @compileError("jpp: value qualifier depends on a runtime value; only selected type/tag facts are available.");
    const r = resolve(c, word, Raw) orelse
        @compileError("jpp: no method '" ++ word ++ "' matches in value qualifier." ++ variantDescription(Raw) ++ candidatesText(ctx, word));
    if (r.m.body == .ground)
        @compileError("jpp: value qualifier cannot pass runtime data to ground '" ++ word ++ "'; pass the selected type or tag instead.");
    const xctx = extendAll(c, StaticOf(r.m.declaration_home orelse r.home));
    const result = guardFlatInfo(xctx, r.m.body.ops, r.B);
    const T = methodRet(xctx, r.m, r.B);
    if (result.value != null) return staticInfo(@as(T, staticValue(result)));
    return .{ .T = T };
}

/// Interpret applicability without inventing values for runtime payloads.
/// Unknown fields retain only type information; pure jpp helpers may dispatch
/// on that type or pass it to a native predicate. Reading a payload never makes
/// it known merely because its enclosing tag has been selected.
fn guardFlatInfo(comptime ctx: anytype, comptime flat: Flat, comptime B: type) ValueInfo {
    var infos: [flat.ops.len]ValueInfo = undefined;
    for (flat.ops, 0..) |original, i| {
        var op = original;
        var args: [original.args.len]ValRef = undefined;
        for (original.args, 0..) |ref, j| args[j] = guardRef(ref);
        op.args = &args;
        infos[i] = switch (op.kind) {
            .call => guardCallInfo(ctx, op.callee, argPack(op, B, infos[0..i])),
            .pack => blk: {
                const T = argPack(op, B, infos[0..i]);
                break :blk if (allFieldsKnown(T)) staticInfo(@as(T, undefined)) else .{ .T = T };
            },
            .project => projectedInfo(refInfo(op.args[0], B, infos[0..i]), op.field),
            .closure => closureInfo(ctx, op, B, infos[0..i]),
            .apply => applyInfo(refInfo(op.target.?, B, infos[0..i]), argPack(op, B, infos[0..i])),
            .bind_word => staticInfo(@as(BoundWord(ctx, op.callee, op.source), .{})),
            .word_value => lexicalValueInfo(ctx, op, B, infos[0..i]),
        };
    }
    return refInfo(guardRef(flat.result), B, &infos);
}

fn entryName(comptime labels: []const []const u8, comptime i: usize) []const u8 {
    if (labels.len > 0 and labels[i].len > 0) return labels[i];
    return std.fmt.comptimePrint("{d}", .{i});
}

fn namedInfoPack(comptime infos: []const ValueInfo, comptime labels: []const []const u8, comptime canonical: bool) type {
    comptime {
        if (labels.len != 0 and labels.len != infos.len) @compileError("jpp: invalid pack labels.");
        var names: [infos.len][]const u8 = undefined;
        var ts: [infos.len]type = undefined;
        var attrs: [infos.len]std.builtin.Type.StructField.Attributes = @splat(.{});
        var named = false;
        for (infos, 0..) |info, i| {
            names[i] = entryName(labels, i);
            const is_named = positionOf(names[i]) == null;
            if (named and !is_named) @compileError("jpp: positional field after named section.");
            named = named or is_named;
            for (names[0..i]) |prior| if (std.mem.eql(u8, prior, names[i])) @compileError("jpp: duplicate pack field.");
            ts[i] = info.T;
            if (info.value) |ptr| attrs[i] = .{ .@"comptime" = true, .default_value_ptr = ptr };
        }
        // Positional indices retain their order. Named value identity is
        // independent of spelling order; this does not promise a foreign ABI.
        if (canonical) {
            for (0..infos.len) |i| {
                if (positionOf(names[i]) != null) continue;
                for (i + 1..infos.len) |j| {
                    if (std.mem.lessThan(u8, names[j], names[i])) {
                        std.mem.swap([]const u8, &names[i], &names[j]);
                        std.mem.swap(type, &ts[i], &ts[j]);
                        std.mem.swap(std.builtin.Type.StructField.Attributes, &attrs[i], &attrs[j]);
                    }
                }
            }
        }
        return @Struct(.auto, null, &names, &ts, &attrs);
    }
}

fn infoPack(comptime infos: []const ValueInfo) type {
    return namedInfoPack(infos, &.{}, false);
}

/// Native representation boundary used by the ordinary Tuple library.
pub fn tupleLen(comptime T: type) i64 {
    rejectBorrowExtraction(T);
    if (@typeInfo(T) != .@"struct") @compileError("jpp: tuple operation requires positional fields.");
    const fields = @typeInfo(T).@"struct".fields;
    inline for (fields, 0..) |f, i| {
        if (comptime !std.mem.eql(u8, f.name, std.fmt.comptimePrint("{d}", .{i})))
            @compileError("jpp: tuple operation requires positional fields.");
    }
    return @intCast(fields.len);
}

fn TailType(comptime T: type) type {
    const n = tupleLen(T);
    if (n == 0) @compileError("jpp: tail requires a nonempty tuple.");
    const fields = @typeInfo(T).@"struct".fields;
    var infos: [fields.len - 1]ValueInfo = undefined;
    for (fields[1..], 0..) |f, i| infos[i] = fieldInfo(f);
    return infoPack(&infos);
}

pub fn tupleTail(value: anytype) TailType(@TypeOf(value)) {
    const T = TailType(@TypeOf(value));
    var out: T = undefined;
    inline for (@typeInfo(T).@"struct".fields, 0..) |f, i| {
        if (comptime !f.is_comptime) @field(out, f.name) = fieldAt(value, i + 1);
    }
    return out;
}

const ExpandedEntry = struct { source: usize, field: ?[]const u8 = null, label: []const u8, info: ValueInfo };

fn expandedEntries(comptime op: Op, comptime B: type, comptime locals: []const ValueInfo) []const ExpandedEntry {
    comptime {
        var entries: []const ExpandedEntry = &.{};
        for (op.args, 0..) |r, i| {
            const info = refInfo(r, B, locals);
            const splat = if (op.splats.len == 0) .none else op.splats[i];
            if (splat == .none) {
                entries = entries ++ .{ExpandedEntry{ .source = i, .label = if (op.labels.len == 0) "" else op.labels[i], .info = info }};
            } else {
                rejectBorrowExtraction(info.T);
                if (@typeInfo(info.T) != .@"struct") @compileError("jpp: splat requires a statically shaped tuple or record.");
                for (@typeInfo(info.T).@"struct".fields, 0..) |f, fi| {
                    const positional = positionOf(f.name) != null;
                    if ((splat == .positional) != positional) @compileError("jpp: splat cannot cross positional and named sections.");
                    if (positional and positionOf(f.name).? != fi) @compileError("jpp: positional splat requires contiguous tuple fields.");
                    entries = entries ++ .{ExpandedEntry{
                        .source = i,
                        .field = f.name,
                        .label = if (positional) "" else f.name,
                        .info = projectedInfo(info, f.name),
                    }};
                }
            }
        }
        return entries;
    }
}

fn argPack(comptime op: Op, comptime B: type, comptime locals: []const ValueInfo) type {
    comptime {
        const entries = expandedEntries(op, B, locals);
        var infos: [entries.len]ValueInfo = undefined;
        var labels: [entries.len][]const u8 = undefined;
        for (entries, 0..) |entry, i| {
            infos[i] = entry.info;
            labels[i] = entry.label;
        }
        return namedInfoPack(&infos, &labels, op.kind == .pack);
    }
}

fn projectedInfo(comptime parent: ValueInfo, comptime field: []const u8) ValueInfo {
    rejectBorrowExtraction(parent.T);
    if (parent.T == type and parent.value != null) {
        return staticInfo(memberValue(staticValue(parent), field));
    }
    if (@typeInfo(parent.T) != .@"struct") @compileError("jpp: field projection requires a tuple or record.");
    for (@typeInfo(parent.T).@"struct".fields) |f| {
        if (std.mem.eql(u8, f.name, field)) {
            if (parent.value != null) return staticInfo(@field(staticValue(parent), field));
            return fieldInfo(f);
        }
    }
    @compileError("jpp: no field '" ++ field ++ "' in tuple or record.");
}

/// Generic native member access. Enum cases use the same operation as public
/// namespace/type declarations; the returned value keeps its native identity.
fn Member(comptime owner: anytype, comptime name: []const u8) type {
    rejectBorrowExtraction(@TypeOf(owner));
    if (@TypeOf(owner) == type) {
        switch (@typeInfo(owner)) {
            .@"struct", .@"union", .@"enum", .@"opaque" => {
                if (@hasDecl(owner, name)) return Constant(@field(owner, name));
                if (@typeInfo(owner) == .@"enum" and @hasField(owner, name)) return Constant(@field(owner, name));
            },
            .error_set => |fields| {
                if (fields) |cases| for (cases) |case| {
                    if (std.mem.eql(u8, case.name, name)) return ErrorCase(case.name);
                };
            },
            else => {},
        }
    } else if (@typeInfo(@TypeOf(owner)) == .@"struct" and @hasField(@TypeOf(owner), name)) {
        return Constant(@field(owner, name));
    }
    @compileError("jpp: no static member '" ++ name ++ "'.");
}

pub fn memberValue(comptime owner: anytype, comptime name: []const u8) @TypeOf(Member(owner, name).Value) {
    return Member(owner, name).Value;
}

fn callInfo(comptime ctx: anytype, comptime word: []const u8, comptime Raw: type) ValueInfo {
    const T = RetOf(ctx, word, Raw);
    if (T == type) return staticInfo(call(ctx, word, @as(Raw, undefined)));
    const c = canon(ctx, word);
    if (bridgeField(c, word, Raw)) |i| {
        const f = @typeInfo(Raw).@"struct".fields[i];
        // A known arm has the same result information as its refined call.
        // Follow metadata only: exec still runs the call's runtime effects.
        if (f.is_comptime) {
            return callInfo(ctx, word, knownBranchRaw(Raw, i));
        }
        return .{ .T = T };
    }
    const r = resolve(c, word, Raw) orelse return .{ .T = T };
    if (r.m.body == .ops) {
        const flat = r.m.body.ops;
        const infos = localInfo(extendAll(c, StaticOf(r.m.declaration_home orelse r.home)), flat, r.B);
        const result = refInfo(flat.result, r.B, &infos);
        if (result.T == T) return result;
    }
    return .{ .T = T };
}

fn localInfo(comptime ctx: anytype, comptime flat: Flat, comptime B: type) [flat.ops.len]ValueInfo {
    return LocalInfos(ctx, flat, B).value;
}

fn LocalInfos(comptime ctx: anytype, comptime flat: Flat, comptime B: type) type {
    return struct {
        const value = blk: {
            @setEvalBranchQuota(1_000_000);
            var infos: [flat.ops.len]ValueInfo = undefined;
            for (flat.ops, 0..) |op, i| {
                infos[i] = switch (op.kind) {
                    .call => callInfo(ctx, op.callee, argPack(op, B, infos[0..i])),
                    .pack => .{ .T = argPack(op, B, infos[0..i]) },
                    .project => projectedInfo(refInfo(op.args[0], B, infos[0..i]), op.field),
                    .closure => closureInfo(ctx, op, B, infos[0..i]),
                    .apply => applyInfo(refInfo(op.target.?, B, infos[0..i]), argPack(op, B, infos[0..i])),
                    .bind_word => staticInfo(@as(BoundWord(ctx, op.callee, op.source), .{})),
                    .word_value => lexicalValueInfo(ctx, op, B, infos[0..i]),
                };
            }
            break :blk infos;
        };
    };
}

fn flatRet(comptime ctx: anytype, comptime flat: Flat, comptime B: type) type {
    const infos = comptime localInfo(ctx, flat, B);
    return comptime ownedValueType(refInfo(flat.result, B, &infos).T);
}

fn methodRet(comptime xctx: anytype, comptime m: Method, comptime B: type) type {
    if (m.ret_variable) |v| return ownedValueType(typeOfVar(m.signature, B, v) orelse @compileError("jpp: unbound return type variable."));
    if (m.ret) |T| return ownedValueType(T); // declared wins, ownership still applies
    return switch (m.body) {
        .ground => |G| nativeResultType(G.Ret(B)), // the transfer marker is native-only
        .ops => |flat| flatRet(xctx, flat, B),
    };
}

fn isOrderField(comptime field: std.builtin.Type.StructField) bool {
    return isBoundWord(field.type) or (field.type == type and field.is_comptime);
}

fn orderType(comptime field: std.builtin.Type.StructField) type {
    if (isBoundWord(field.type)) return field.type.Identity;
    if (field.type != type or !field.is_comptime) @compileError("jpp: '<:' requires two type values.");
    return field.defaultValue().?;
}

fn orderIdentity(comptime Raw: type) bool {
    const fields = @typeInfo(Raw).@"struct".fields;
    if (fields.len != 2) @compileError("jpp: '<:' requires two type values.");
    inline for (fields) |f| if (comptime !isOrderField(f))
        @compileError("jpp: '<:' requires two type values.");
    return orderType(fields[0]) == orderType(fields[1]);
}

/// Return type of a call; inferred returns are context-derived.
pub fn RetOf(comptime ctx: anytype, comptime word: []const u8, comptime Raw: type) type {
    if (comptime std.mem.eql(u8, word, "<:") and orderIdentity(Raw)) return bool;
    const c = comptime canon(ctx, word);
    if (comptime bridgeField(c, word, Raw)) |i| return bridgeRet(c, c, word, Raw, i, false);
    const r = comptime resolve(c, word, Raw) orelse {
        if (std.mem.eql(u8, word, "<:")) return bool;
        @compileError("jpp: no method '" ++ word ++ "' matches in context." ++ variantDescription(Raw) ++ candidatesText(ctx, word));
    };
    const Ret = methodRet(extendAll(c, StaticOf(r.m.declaration_home orelse r.home)), r.m, r.B);
    if (std.mem.eql(u8, word, "<:") and Ret != bool) @compileError("jpp: '<:' must return bool.");
    return Ret;
}

fn refValue(comptime r: ValRef, bound: anytype, locals: anytype) refInfo(r, @TypeOf(bound), &packInfo(@TypeOf(locals))).T {
    return switch (r) {
        .bound_type => |name| boundType(@TypeOf(bound), name),
        .param_type => |p| fieldTypeAt(@TypeOf(bound), p),
        .type_value => |V| V,
        .constant => |C| C.Value,
        .param => |p| fieldAt(bound, p),
        .local => |l| fieldAt(locals, l),
        .lit_i => |v| @as(i64, v),
        .lit_f => |v| @as(f64, v),
        .lit_s => |v| @as([]const u8, v),
        .lit_b => |v| v,
    };
}

fn packInfo(comptime B: type) [@typeInfo(B).@"struct".fields.len]ValueInfo {
    comptime {
        const fields = @typeInfo(B).@"struct".fields;
        var infos: [fields.len]ValueInfo = undefined;
        for (fields, 0..) |f, i| infos[i] = fieldInfo(f);
        return infos;
    }
}

/// Static type values remain in pack types through every ANF call boundary.
/// Ordinary fields remain runtime data; incidental literals do not specialize
/// an instance. A type result may depend only on information known at comptime.
fn exec(comptime ctx: anytype, comptime flat: Flat, bound: anytype) flatRet(ctx, flat, @TypeOf(bound)) {
    const B = @TypeOf(bound);
    const infos = comptime localInfo(ctx, flat, B);
    var locals: infoPack(&infos) = undefined;
    var initialized: usize = 0;
    defer releaseLocals(&locals, initialized);
    inline for (flat.ops, 0..) |op, i| {
        // Static results need no value storage, but calls may still have
        // runtime effects before returning a static field. Execute those calls.
        if (comptime infos[i].value == null or ((op.kind == .call or op.kind == .apply) and infos[i].T != type)) {
            if (comptime op.kind == .project) {
                @field(locals, std.fmt.comptimePrint("{d}", .{i})) = retain(@field(refValue(op.args[0], bound, locals), op.field));
            } else {
                const Raw = argPack(op, B, &infos);
                var raw: Raw = undefined;
                inline for (comptime expandedEntries(op, B, &infos), 0..) |entry, j| {
                    const name = comptime if (entry.label.len == 0) std.fmt.comptimePrint("{d}", .{j}) else entry.label;
                    const f = comptime @typeInfo(Raw).@"struct".fields[std.meta.fieldIndex(Raw, name).?];
                    if (comptime !f.is_comptime) {
                        const source = refValue(op.args[entry.source], bound, locals);
                        @field(raw, name) = if (comptime entry.field) |field| @field(source, field) else source;
                    }
                }
                const value = switch (comptime op.kind) {
                    .pack => retain(raw),
                    .call => call(ctx, op.callee, raw),
                    .apply => apply(refValue(op.target.?, bound, locals), raw),
                    .closure => infos[i].T{ .captures = retain(raw) },
                    .bind_word, .word_value, .project => unreachable,
                };
                if (comptime infos[i].value == null) @field(locals, std.fmt.comptimePrint("{d}", .{i})) = value else release(value);
            }
        }
        initialized = i + 1;
    }
    const result = comptime refInfo(flat.result, B, &infos);
    if (comptime result.value != null) return staticValue(result);
    return retain(refValue(flat.result, bound, locals));
}

fn releaseLocals(locals: anytype, initialized: usize) void {
    const fields = @typeInfo(@TypeOf(locals.*)).@"struct".fields;
    inline for (0..fields.len) |reverse| {
        const i = fields.len - 1 - reverse;
        const field = fields[i];
        if (comptime !field.is_comptime) {
            if (i < initialized) release(@field(locals.*, field.name));
        }
    }
}

/// THE call: collapse, resolve, bind, interpret. entering a resolved
/// method, the effective context is caller ++ home STATIC (dedup,
/// caller ahead) — context reaches downward and accumulates.
/// Arguments are borrowed; the ordinary result is owned, including when a
/// source body returns an argument alias. Native callers must transfer or drop it.
pub fn call(comptime ctx: anytype, comptime word: []const u8, raw: anytype) RetOf(ctx, word, @TypeOf(raw)) {
    const c = comptime canon(ctx, word);
    if (comptime bridgeField(c, word, @TypeOf(raw))) |i| return bridgeCall(c, c, word, raw, i, false);
    if (comptime std.mem.eql(u8, word, "<:") and orderIdentity(@TypeOf(raw))) return true;
    const resolved = comptime resolve(c, word, @TypeOf(raw));
    const r = resolved orelse {
        if (comptime std.mem.eql(u8, word, "<:")) {
            const fields = @typeInfo(@TypeOf(raw)).@"struct".fields;
            return comptime typeLeq(ctx, orderType(fields[0]), orderType(fields[1]));
        }
        unreachable;
    };
    const bound = bindValues(r.m.signature, r.B, raw);
    if (comptime r.m.body == .ground) {
        return nativeResult(r.m.body.ground.run(bound)); // axioms take no context
    } else {
        return exec(comptime extendAll(c, StaticOf(r.m.declaration_home orelse r.home)), r.m.body.ops, bound);
    }
}

/// delegation: M.f(x) — resolve the word in M's context (selection),
/// execute with the caller's accumulated context (propagation).
/// As with call/apply, arguments are borrowed and the result is owned.
pub fn delegate(comptime rctx: anytype, comptime xctx: anytype, comptime word: []const u8, raw: anytype) DelegateRet(rctx, xctx, word, @TypeOf(raw)) {
    if (comptime bridgeFieldIn(rctx, xctx, word, @TypeOf(raw))) |i| return bridgeCall(rctx, xctx, word, raw, i, true);
    const r = comptime resolve(rctx, word, @TypeOf(raw)) orelse
        @compileError("jpp: no method '" ++ word ++ "' in delegated context");
    const bound = bindValues(r.m.signature, r.B, raw);
    if (comptime r.m.body == .ground) {
        return nativeResult(r.m.body.ground.run(bound));
    } else {
        return exec(comptime extendAll(xctx, StaticOf(r.m.declaration_home orelse r.home)), r.m.body.ops, bound);
    }
}

fn DelegateRet(comptime rctx: anytype, comptime xctx: anytype, comptime word: []const u8, comptime Raw: type) type {
    if (comptime bridgeFieldIn(rctx, xctx, word, Raw)) |i| return bridgeRet(rctx, xctx, word, Raw, i, true);
    const r = comptime resolve(rctx, word, Raw) orelse
        @compileError("jpp: no method '" ++ word ++ "' in delegated context");
    return methodRet(extendAll(xctx, StaticOf(r.m.declaration_home orelse r.home)), r.m, r.B);
}

// --- signature order (STATIC half: ledger, audits, intersection hints) ---------------
// signatures denote SETS of packs; <= is inclusion ("smaller = more
// specific"). resolution never needs this — at a call the pack itself
// witnesses the intersection, and dominance-on-projections answers "who
// is smaller HERE". the static order serves tooling: enumerate ambiguous
// pairs without calls, check a disambiguator covers the meet, print the
// fix. three-valued: pred<=pred is IMPLICATION — undecidable for
// arbitrary predicates (the honest price of predicates replacing the
// type tree; recovery: implication declarations as data, later).
// unknown never changes semantics — it only widens a lint.

pub const Tri = enum { yes, no, unknown };

fn triAll(comptime acc: Tri, comptime x: Tri) Tri {
    if (acc == .no or x == .no) return .no;
    if (acc == .unknown or x == .unknown) return .unknown;
    return .yes;
}

pub fn qualLeq(comptime ctx: anytype, comptime a: Qual, comptime b: Qual) Tri {
    return switch (b) {
        .bare, .tvar => .yes,
        .type_value => |S| switch (a) {
            .type_value => |T| if (T == S) .yes else .no,
            else => .no,
        },
        .enum_value => |S| switch (a) {
            .enum_value => |T| if (T == S) .yes else .no,
            else => .no,
        },
        .bool_value => |S| switch (a) {
            .bool_value => |T| if (T == S) .yes else .no,
            else => .no,
        },
        .error_value => |S| switch (a) {
            .error_value => |T| if (T == S) .yes else .no,
            else => .no,
        },
        .exact => |S| switch (a) {
            .type_value => if (S == type) .yes else .no,
            .bool_value => if (S == bool) .yes else .no,
            .enum_value => |T| if (@TypeOf(T.Value) == S) .yes else .no,
            .error_value => |T| if (exactTypeLeq(@TypeOf(T.Value), S)) .yes else .no,
            .exact => |T| if (exactTypeLeq(T, S)) Tri.yes else Tri.no,
            .pred => .unknown, // P could denote exactly {S} — unknowable
            .bare, .tvar => .no,
        },
        .pred => |Q| switch (a) {
            .type_value => if (Q(type)) .yes else .no,
            .bool_value => if (Q(bool)) .yes else .no,
            .enum_value, .error_value => |T| if (Q(@TypeOf(T.Value))) .yes else .no,
            .exact => |T| if (@typeInfo(T) == .error_set) errorPredicateLeq(T, Q) else if (Q(T)) Tri.yes else Tri.no,
            .pred => |P| if (predLeq(ctx, P, Q)) Tri.yes else Tri.unknown,
            .bare, .tvar => .unknown, // bare <= Q iff Q is total — unknowable
        },
    };
}

/// sig_a <= sig_b (pack-set inclusion), pointwise over aligned slots.
pub fn sigLeq(comptime ctx: anytype, comptime a: []const Slot, comptime b: []const Slot) Tri {
    comptime {
        @setEvalBranchQuota(1_000_000);
        if (!shapeLeq(a, b)) return .no;
        var acc: Tri = .yes;
        for (0..positionalMinimum(a) + @intFromBool(hasRest(a, .positional))) |i| {
            const name = std.fmt.comptimePrint("{d}", .{i});
            acc = triAll(acc, qualLeq(ctx, a[slotFor(a, name).?].qual, b[slotFor(b, name).?].qual));
        }
        for (a) |slot| {
            if (slot.section != .named) continue;
            const name = if (slot.rest) "#unknown#" else slot.name;
            acc = triAll(acc, qualLeq(ctx, slot.qual, b[slotFor(b, name).?].qual));
        }
        return acc;
    }
}

fn conj(comptime P: fn (type) bool, comptime Q: fn (type) bool) fn (type) bool {
    return struct {
        fn h(comptime T: type) bool {
            return P(T) and Q(T);
        }
    }.h;
}

fn errorPredicateLeq(comptime E: type, comptime P: fn (type) bool) Tri {
    const fields = @typeInfo(E).error_set orelse return .unknown;
    inline for (fields) |field| if (!P(@TypeOf(ErrorCase(field.name).Value))) return .no;
    return .yes;
}

fn errorPredicateMeet(comptime E: type, comptime P: fn (type) bool) ?Qual {
    const fields = @typeInfo(E).error_set orelse return .{ .pred = struct {
        fn accepts(comptime T: type) bool {
            return exactTypeLeq(T, E) and P(T);
        }
    }.accepts };
    var result: type = error{};
    for (fields) |field| {
        const T = @TypeOf(ErrorCase(field.name).Value);
        if (P(T)) result = result || T;
    }
    return if (@typeInfo(result).error_set.?.len == 0) null else .{ .exact = result };
}

fn qualMeet(comptime a: Qual, comptime b: Qual) ?Qual {
    return switch (a) {
        .type_value => |T| switch (b) {
            .type_value => |S| if (T == S) a else return null,
            .enum_value, .bool_value, .error_value => null,
            .exact => |S| if (S == type) a else return null,
            .pred => |Q| if (Q(type)) a else return null,
            .bare, .tvar => a,
        },
        .enum_value => |T| switch (b) {
            .type_value, .bool_value, .error_value => null,
            .enum_value => |S| if (T == S) a else null,
            .exact => |S| if (@TypeOf(T.Value) == S) a else null,
            .pred => |Q| if (Q(@TypeOf(T.Value))) a else null,
            .bare, .tvar => a,
        },
        .bool_value => |T| switch (b) {
            .type_value, .enum_value, .error_value => null,
            .bool_value => |S| if (T == S) a else null,
            .exact => |S| if (S == bool) a else null,
            .pred => |Q| if (Q(bool)) a else null,
            .bare, .tvar => a,
        },
        .error_value => |T| switch (b) {
            .type_value, .enum_value, .bool_value => null,
            .error_value => |S| if (T == S) a else null,
            .exact => |S| if (exactTypeLeq(@TypeOf(T.Value), S)) a else null,
            .pred => |Q| if (Q(@TypeOf(T.Value))) a else null,
            .bare, .tvar => a,
        },
        .exact => |T| switch (b) {
            .type_value => if (T == type) b else return null,
            .bool_value => if (T == bool) b else null,
            .enum_value => |S| if (@TypeOf(S.Value) == T) b else null,
            .error_value => |S| if (exactTypeLeq(@TypeOf(S.Value), T)) b else null,
            .exact => |S| if (T == S) a else if (@typeInfo(T) == .error_set and @typeInfo(S) == .error_set) blk: {
                if (exactTypeLeq(T, S)) break :blk a;
                if (exactTypeLeq(S, T)) break :blk b;
                var E: type = error{};
                for (@typeInfo(T).error_set.?) |field| {
                    if (errorSetHas(S, field.name)) E = E || @TypeOf(ErrorCase(field.name).Value);
                }
                break :blk if (@typeInfo(E).error_set.?.len == 0) null else Qual{ .exact = E };
            } else null,
            .pred => |Q| if (@typeInfo(T) == .error_set) errorPredicateMeet(T, Q) else if (Q(T)) a else null,
            .bare, .tvar => a,
        },
        .pred => |P| switch (b) {
            .type_value => if (P(type)) b else return null,
            .bool_value => if (P(bool)) b else null,
            .enum_value, .error_value => |S| if (P(@TypeOf(S.Value))) b else null,
            .exact => |S| if (@typeInfo(S) == .error_set) errorPredicateMeet(S, P) else if (P(S)) b else null,
            .pred => |Q| if (P == Q) a else Qual{ .pred = conj(P, Q) },
            .bare, .tvar => a,
        },
        .bare, .tvar => b,
    };
}

/// Structural intersection, including an empty-only overlap of disjoint rests.
/// Gates and repeated-variable correlations need Method-level analysis.
pub fn sigMeet(comptime a: []const Slot, comptime b: []const Slot) ?[]const Slot {
    comptime {
        @setEvalBranchQuota(1_000_000);
        const amin = positionalMinimum(a);
        const bmin = positionalMinimum(b);
        if ((!hasRest(a, .positional) and amin < bmin) or (!hasRest(b, .positional) and bmin < amin)) return null;
        var out: []const Slot = &.{};
        const count = @max(amin, bmin);
        for (0..count) |i| {
            const name = std.fmt.comptimePrint("{d}", .{i});
            const sa = a[slotFor(a, name) orelse return null];
            const sb = b[slotFor(b, name) orelse return null];
            out = out ++ .{Slot{ .name = name, .qual = qualMeet(sa.qual, sb.qual) orelse return null }};
        }
        if (hasRest(a, .positional) and hasRest(b, .positional)) {
            const name = std.fmt.comptimePrint("{d}", .{count});
            if (qualMeet(a[slotFor(a, name).?].qual, b[slotFor(b, name).?].qual)) |q|
                out = out ++ .{Slot{ .name = "#rest#", .rest = true, .qual = q }};
        }
        for (a ++ b) |slot| {
            if (slot.section != .named or slot.rest or requiredName(out, slot.name)) continue;
            const sa = a[slotFor(a, slot.name) orelse return null];
            const sb = b[slotFor(b, slot.name) orelse return null];
            out = out ++ .{Slot{ .name = slot.name, .section = .named, .qual = qualMeet(sa.qual, sb.qual) orelse return null }};
        }
        if (hasRest(a, .named) and hasRest(b, .named)) {
            if (qualMeet(a[slotFor(a, "#unknown#").?].qual, b[slotFor(b, "#unknown#").?].qual)) |q|
                out = out ++ .{Slot{ .name = "#named-rest#", .section = .named, .rest = true, .qual = q }};
        }
        return out;
    }
}

fn hasAnyRest(comptime sig: []const Slot) bool {
    return hasRest(sig, .positional) or hasRest(sig, .named);
}

/// ledger primitive: is (a, b) an ambiguous pair? (neither contains the
/// other, intersection not provably empty.) .unknown widens the lint.
pub fn ambiguousPair(comptime ctx: anytype, comptime a: []const Slot, comptime b: []const Slot) Tri {
    comptime {
        // Inclusion alone cannot certify rest preference: empty captures have
        // no element witness. Actual calls use suppliedMethod and full gates.
        if (hasAnyRest(a) or hasAnyRest(b)) return if (sigMeet(a, b) == null) .no else .unknown;
        if (sigLeq(ctx, a, b) == .yes or sigLeq(ctx, b, a) == .yes) return .no;
        if (sigMeet(a, b) == null) return .no; // disjoint — no overlap to fight over
        if (sigLeq(ctx, a, b) == .unknown or sigLeq(ctx, b, a) == .unknown) return .unknown;
        return .yes;
    }
}

/// does c resolve the (a, b) ambiguity? c must contain the whole meet
/// and sit inside both.
pub fn resolves(comptime ctx: anytype, comptime c: []const Slot, comptime a: []const Slot, comptime b: []const Slot) Tri {
    comptime {
        const m = sigMeet(a, b) orelse return .yes; // nothing to resolve
        if (hasAnyRest(a) or hasAnyRest(b) or hasAnyRest(c)) return .unknown;
        var acc = triAll(sigLeq(ctx, c, a), sigLeq(ctx, c, b));
        acc = triAll(acc, sigLeq(ctx, m, c));
        return acc;
    }
}

// --- tests: julia's dispatch patterns, from the manual --------------------------------

const bridge_mode = enum { text, raw, skip };
const bridge_enum_base = struct {
    pub const choose = MultiMethod("choose", &.{
        .{ .name = "choose", .signature = &.{.{ .name = "mode", .qual = .{ .exact = bridge_mode } }}, .body = .{ .ground = GroundConst(1) } },
        .{ .name = "choose", .signature = &.{.{ .name = "mode", .qual = .{ .enum_value = EnumValue(bridge_mode.raw) } }}, .body = .{ .ground = GroundConst(2) } },
    });
    pub const relay = MultiMethod("relay", &.{.{ .name = "relay", .signature = &.{.{ .name = "mode", .qual = .bare }}, .body = .{ .ops = .{
        .ops = &.{.{ .callee = "choose", .args = &.{.{ .param = 0 }} }},
        .result = .{ .local = 0 },
    } } }});
};
const bridge_enum_override = struct {
    pub const choose = MultiMethod("choose", &.{.{ .name = "choose", .signature = &.{.{ .name = "mode", .qual = .{ .enum_value = EnumValue(bridge_mode.raw) } }}, .body = .{ .ground = GroundConst(9) } }});
};

test "enum table uses the resolver before broad fallback, including deep overrides" {
    var mode = bridge_mode.text;
    try std.testing.expectEqual(1, call(.{bridge_enum_base}, "relay", .{mode}));
    mode = .raw;
    try std.testing.expectEqual(2, call(.{bridge_enum_base}, "relay", .{mode}));
    try std.testing.expectEqual(9, call(.{ bridge_enum_override, bridge_enum_base }, "relay", .{mode}));
    try std.testing.expectEqual(2, call(.{ bridge_enum_base, bridge_enum_override }, "relay", .{mode}));
    try std.testing.expectEqual(2, delegate(.{bridge_enum_base}, .{ bridge_enum_override, bridge_enum_base }, "choose", .{mode}));
    try std.testing.expectEqual(9, delegate(.{bridge_enum_base}, .{ bridge_enum_override, bridge_enum_base }, "relay", .{mode}));
    try std.testing.expectEqual(2, comptime call(.{bridge_enum_base}, "choose", .{bridge_mode.raw}));
    const Facade = struct {
        pub const UNIT = bridge_enum_base;
    };
    try std.testing.expectEqual(2, call(.{Facade}, "choose", .{mode}));
}

test "enum demand handles rest patterns and known mismatches" {
    const M = struct {
        pub const allRaw = MultiMethod("allRaw", &.{
            .{ .name = "allRaw", .signature = &.{.{ .name = "modes", .rest = true, .qual = .{ .exact = bridge_mode } }}, .body = .{ .ground = GroundConst(0) } },
            .{ .name = "allRaw", .signature = &.{.{ .name = "modes", .rest = true, .qual = .{ .enum_value = EnumValue(bridge_mode.raw) } }}, .body = .{ .ground = GroundConst(1) } },
        });
    };
    var mode = bridge_mode.raw;
    try std.testing.expectEqual(1, call(.{M}, "allRaw", .{ mode, mode }));
    mode = .text;
    try std.testing.expectEqual(0, call(.{M}, "allRaw", .{ bridge_mode.raw, mode }));
    try std.testing.expectEqual(0, call(.{M}, "allRaw", .{ mode, bridge_mode.raw }));
}

test "nested enum table preserves named coordinates, static fields, and rest binding" {
    const ReadAnswer = struct {
        pub fn Ret(comptime B: type) type {
            const Extras = @FieldType(B, "extras");
            if (!@hasField(Extras, "T")) @compileError("named rest lost its type field");
            for (@typeInfo(Extras).@"struct".fields) |field| {
                if (std.mem.eql(u8, field.name, "T") and !field.is_comptime)
                    @compileError("named rest lost its static type field");
            }
            if (@field(@as(Extras, undefined), "T") != i64)
                @compileError("named rest changed its captured type");
            return i64;
        }
        pub fn run(bound: anytype) i64 {
            return bound.extras.answer;
        }
    };
    const M = struct {
        pub const choose = MultiMethod("choose", &.{
            .{ .name = "choose", .signature = &.{
                .{ .name = "first", .qual = .{ .exact = bridge_mode } },
                .{ .name = "second", .section = .named, .qual = .{ .exact = bridge_mode } },
                .{ .name = "extras", .section = .named, .rest = true, .qual = .bare },
            }, .body = .{ .ground = GroundConst(1) } },
            .{ .name = "choose", .signature = &.{
                .{ .name = "first", .qual = .{ .enum_value = EnumValue(bridge_mode.raw) } },
                .{ .name = "second", .section = .named, .qual = .{ .enum_value = EnumValue(bridge_mode.text) } },
                .{ .name = "extras", .section = .named, .rest = true, .qual = .bare },
            }, .body = .{ .ground = ReadAnswer } },
        });
    };
    var a = bridge_mode.raw;
    var b = bridge_mode.text;
    const first = .{ .@"0" = a, .second = b, .answer = @as(i64, 42), .T = i64 };
    try std.testing.expectEqual(42, call(.{M}, "choose", first));
    b = .raw;
    try std.testing.expectEqual(1, call(.{M}, "choose", .{ .@"0" = a, .T = i64, .answer = @as(i64, 42), .second = b }));
    a = .text;
    try std.testing.expectEqual(1, call(.{M}, "choose", .{ .@"0" = a, .second = b, .answer = @as(i64, 42), .T = i64 }));
}

test "tagged union refinement preserves owner, same-type tags, and static payloads" {
    const U = union(enum) { text: []const u8, raw: []const u8 };
    const Other = union(enum) { text: []const u8, raw: []const u8 };
    const M = struct {
        pub const classify = MultiMethod("classify", &.{
            .{ .name = "classify", .signature = &.{.{ .name = "v", .qual = .{ .exact = Variant(U, .text) } }}, .body = .{ .ground = GroundConst(1) } },
            .{ .name = "classify", .signature = &.{.{ .name = "v", .qual = .{ .exact = Variant(U, .raw) } }}, .body = .{ .ground = GroundConst(2) } },
        });
        pub const payload = MultiMethod("payload", &.{.{ .name = "payload", .signature = &.{.{ .name = "v", .qual = .bare }}, .body = .{ .ops = .{
            .ops = &.{.{ .kind = .project, .field = "payload", .args = &.{.{ .param = 0 }} }},
            .result = .{ .local = 0 },
        } } }});
    };
    var value: U = .{ .text = "17" };
    try std.testing.expectEqual(1, call(.{M}, "classify", .{value}));
    value = .{ .raw = "17" };
    try std.testing.expectEqual(2, call(.{M}, "classify", .{value}));
    try std.testing.expectEqualStrings("17", call(.{M}, "payload", .{value}));
    try std.testing.expectEqualStrings("static", comptime call(.{M}, "payload", .{U{ .text = "static" }}));
    try std.testing.expect(isVariant(Variant(U, .text), U, .text));
    try std.testing.expect(!isVariant(Variant(U, .text), U, .raw));
    try std.testing.expect(!isVariantOf(Variant(U, .text), Other));
    const Forged = struct {
        pub const Union = U;
        pub const Tag = std.meta.Tag(U).text;
        payload: []const u8,
    };
    try std.testing.expect(!isVariantOf(Forged, U));
}

test "enum value signature ledger agrees with inclusion and disjointness" {
    const a: Qual = .{ .enum_value = EnumValue(bridge_mode.text) };
    const b: Qual = .{ .enum_value = EnumValue(bridge_mode.raw) };
    const wide: Qual = .{ .exact = bridge_mode };
    try std.testing.expectEqual(Tri.yes, qualLeq(.{}, a, wide));
    try std.testing.expectEqual(Tri.no, qualLeq(.{}, wide, a));
    try std.testing.expectEqual(Tri.no, qualLeq(.{}, a, b));
    try std.testing.expect(qualMeet(a, b) == null);
    try std.testing.expect(std.meta.eql(a, qualMeet(a, wide).?));
}

fn isNum(comptime T: type) bool {
    return T == i64 or T == f64;
}

fn GroundStr(comptime s: []const u8) type {
    return struct {
        pub fn Ret(comptime B: type) type {
            _ = B;
            return []const u8;
        }
        pub fn run(bound: anytype) []const u8 {
            _ = bound;
            return s;
        }
    };
}

// manning's `bar` lattice: the full specificity ladder in one module.
//   bar(x, y)                 = "none"    (bare, bare)
//   bar(x<:Num, y)            = "first"   (pred, bare)
//   bar(x, y<:Num)            = "second"  (bare, pred)
//   bar(x<:Num, y<:Num)       = "both"    (pred, pred — the intersection:
//                                          without it, (i64,i64) would be
//                                          julia's MethodError, our comptime
//                                          ambiguity error at the call)
const bar_mod = struct {
    pub const bar = MultiMethod("bar", &.{
        .{ .name = "bar", .signature = &.{
            .{ .name = "x", .qual = .bare },
            .{ .name = "y", .qual = .bare },
        }, .body = .{ .ground = GroundStr("none") } },
        .{ .name = "bar", .signature = &.{
            .{ .name = "x", .qual = .{ .pred = isNum } },
            .{ .name = "y", .qual = .bare },
        }, .body = .{ .ground = GroundStr("first") } },
        .{ .name = "bar", .signature = &.{
            .{ .name = "x", .qual = .bare },
            .{ .name = "y", .qual = .{ .pred = isNum } },
        }, .body = .{ .ground = GroundStr("second") } },
        .{ .name = "bar", .signature = &.{
            .{ .name = "x", .qual = .{ .pred = isNum } },
            .{ .name = "y", .qual = .{ .pred = isNum } },
        }, .body = .{ .ground = GroundStr("both") } },
    });
};

test "julia's bar lattice: every cell picks by dominance" {
    const CTX = .{bar_mod};
    var b: bool = true;
    b = !!b;
    var n: i64 = 1;
    n += 0;
    try std.testing.expectEqualStrings("none", call(CTX, "bar", .{ b, b }));
    try std.testing.expectEqualStrings("first", call(CTX, "bar", .{ n, b }));
    try std.testing.expectEqualStrings("second", call(CTX, "bar", .{ b, n }));
    // the intersection method dominates BOTH generals: no ambiguity error
    try std.testing.expectEqualStrings("both", call(CTX, "bar", .{ n, n }));
}

// julia's manual crossing — g(x::Float64, y) vs g(x, y::Float64) — split
// across two modules: julia raises MethodError (no module order exists);
// jpp resolves by position, and flipping the context flips the winner.
// the same crossing in ONE module is a comptime ambiguity error at the
// call site (julia parity — cannot be a passing test, verified by hand).
const gm_a = struct {
    pub const g = MultiMethod("g", &.{.{ .name = "g", .signature = &.{
        .{ .name = "x", .qual = .{ .exact = f64 } },
        .{ .name = "y", .qual = .bare },
    }, .body = .{ .ground = GroundStr("float-first") } }});
};
const gm_b = struct {
    pub const g = MultiMethod("g", &.{.{ .name = "g", .signature = &.{
        .{ .name = "x", .qual = .bare },
        .{ .name = "y", .qual = .{ .exact = f64 } },
    }, .body = .{ .ground = GroundStr("float-second") } }});
};

test "two generals collide across modules: position decides, flip flips" {
    var x: f64 = 2.0;
    x += 0;
    try std.testing.expectEqualStrings("float-first", call(.{ gm_a, gm_b }, "g", .{ x, x }));
    try std.testing.expectEqualStrings("float-second", call(.{ gm_b, gm_a }, "g", .{ x, x }));
    // mixed calls are NOT ambiguous — only one general constructs:
    var n: i64 = 3;
    n += 0;
    try std.testing.expectEqualStrings("float-first", call(.{ gm_a, gm_b }, "g", .{ x, n }));
    try std.testing.expectEqualStrings("float-second", call(.{ gm_a, gm_b }, "g", .{ n, x }));
}

// aqua.jl's mixed-rank crossing: f(x::Int, y<:Integer) vs f(x<:Integer,
// y::Int) — ranks (3,2) vs (2,3), incomparable. across modules: position.
const aq_a = struct {
    pub const f = MultiMethod("f", &.{.{ .name = "f", .signature = &.{
        .{ .name = "x", .qual = .{ .exact = i64 } },
        .{ .name = "y", .qual = .{ .pred = isNum } },
    }, .body = .{ .ground = GroundStr("exact-pred") } }});
};
const aq_b = struct {
    pub const f = MultiMethod("f", &.{.{ .name = "f", .signature = &.{
        .{ .name = "x", .qual = .{ .pred = isNum } },
        .{ .name = "y", .qual = .{ .exact = i64 } },
    }, .body = .{ .ground = GroundStr("pred-exact") } }});
};

test "aqua's mixed-rank crossing across modules: position, not arithmetic" {
    // under SUM these would be 5 vs 5 "tied" by coincidence; under
    // dominance they are incomparable BY STRUCTURE — position decides.
    var n: i64 = 1;
    n += 0;
    try std.testing.expectEqualStrings("exact-pred", call(.{ aq_a, aq_b }, "f", .{ n, n }));
    try std.testing.expectEqualStrings("pred-exact", call(.{ aq_b, aq_a }, "f", .{ n, n }));
}

test "signature order: julia's g-pair is ambiguous, the intersection resolves it" {
    const sig_a = &[_]Slot{ // g(x::f64, y)
        .{ .name = "x", .qual = .{ .exact = f64 } },
        .{ .name = "y", .qual = .bare },
    };
    const sig_b = &[_]Slot{ // g(x, y::f64)
        .{ .name = "x", .qual = .bare },
        .{ .name = "y", .qual = .{ .exact = f64 } },
    };
    // neither contains the other; overlap exists -> ambiguous pair
    try std.testing.expect(comptime sigLeq(.{}, sig_a, sig_b) == .no);
    try std.testing.expect(comptime sigLeq(.{}, sig_b, sig_a) == .no);
    try std.testing.expect(comptime ambiguousPair(.{}, sig_a, sig_b) == .yes);

    // the meet IS julia's printed fix: (x::f64, y::f64)
    const m = comptime sigMeet(sig_a, sig_b).?;
    try std.testing.expect(m[0].qual.exact == f64);
    try std.testing.expect(m[1].qual.exact == f64);

    // and the intersection method resolves the pair
    try std.testing.expect(comptime resolves(.{}, m, sig_a, sig_b) == .yes);
    // an off-target method does NOT (covers (f64,i64), not the meet)
    const off = &[_]Slot{
        .{ .name = "x", .qual = .{ .exact = f64 } },
        .{ .name = "y", .qual = .{ .exact = i64 } },
    };
    try std.testing.expect(comptime resolves(.{}, off, sig_a, sig_b) != .yes);
}

test "signature order: decidable and honest cells" {
    const ex = Qual{ .exact = i64 };
    const pn = Qual{ .pred = isNum };
    // exact <= pred: decided by RUNNING the predicate on the type —
    // the point-witness cell; the only cell dispatch ever needs
    try std.testing.expect(comptime qualLeq(.{}, ex, pn) == .yes);
    try std.testing.expect(comptime qualLeq(.{}, .{ .exact = bool }, pn) == .no);
    // pred <= pred: identity yes, implication otherwise UNKNOWN
    try std.testing.expect(comptime qualLeq(.{}, pn, pn) == .yes);
    const other = Qual{ .pred = struct {
        fn h(comptime T: type) bool {
            return T == f64;
        }
    }.h };
    try std.testing.expect(comptime qualLeq(.{}, other, pn) == .unknown);
    // disjoint exacts: provably empty meet -> not an ambiguous pair
    const sa = &[_]Slot{.{ .name = "x", .qual = .{ .exact = i64 } }};
    const sb = &[_]Slot{.{ .name = "x", .qual = .{ .exact = f64 } }};
    try std.testing.expect(comptime sigMeet(sa, sb) == null);
    try std.testing.expect(comptime ambiguousPair(.{}, sa, sb) == .no);
}

fn isInt(comptime T: type) bool {
    return T == i64;
}

test "the order is a word: a declared <: edge refines pred-vs-pred dispatch" {
    // narrow and wide in ONE module: without the edge, an i64 call hits
    // two same-rank maxima in one module = comptime ambiguity error
    // (verified by hand); WITH the edge, narrow strictly dominates.
    const sizes = struct {
        pub const size = MultiMethod("size", &.{
            .{ .name = "size", .signature = &.{.{ .name = "x", .qual = .{ .pred = isNum } }}, .body = .{ .ground = GroundStr("wide") } },
            .{ .name = "size", .signature = &.{.{ .name = "x", .qual = .{ .pred = isInt } }}, .body = .{ .ground = GroundStr("narrow") } },
        });
    };
    const num_edges = struct {
        pub const @"<:" = Edges(&.{.{ .sub = isInt, .sup = isNum }});
    };
    const CTX = .{ num_edges, sizes };
    var n: i64 = 1;
    n += 0;
    var x: f64 = 1.0;
    x += 0;
    try std.testing.expectEqualStrings("narrow", call(CTX, "size", .{n}));
    try std.testing.expectEqualStrings("wide", call(CTX, "size", .{x}));
    // the static order sees the edge too: isInt <= isNum becomes YES
    try std.testing.expect(comptime qualLeq(CTX, .{ .pred = isInt }, .{ .pred = isNum }) == .yes);
    try std.testing.expect(comptime qualLeq(.{}, .{ .pred = isInt }, .{ .pred = isNum }) == .unknown);
}

test "gated order rule: where evaluated at the query's witnesses" {
    // `<:(P, Q) where rankOf(P) < rankOf(Q) = true` — a rule, not facts
    // (where sits BEFORE `=`: the gate is part of the constructor).
    // the tower ranks live in ordinary comptime code; the gate runs at
    // each concrete (P, Q) query — point evaluation, never quantified.
    const tower = struct {
        fn rankOf(comptime F: fn (type) bool) ?u8 {
            if (F == isInt) return 1;
            if (F == isNum) return 2;
            return null;
        }
        fn below(comptime P: fn (type) bool, comptime Q: fn (type) bool) ?bool {
            const rp = rankOf(P) orelse return null; // not my domain
            const rq = rankOf(Q) orelse return null;
            return rp < rq; // an ANSWER, either way
        }
        pub const @"<:" = Order(&.{}, &.{.{ .when = below }});
    };
    try std.testing.expect(comptime predLeq(.{tower}, isInt, isNum));
    try std.testing.expect(comptime !predLeq(.{tower}, isNum, isInt));
    // and it refines dispatch exactly like a fact would
    const sizes = struct {
        pub const size = MultiMethod("size", &.{
            .{ .name = "size", .signature = &.{.{ .name = "x", .qual = .{ .pred = isNum } }}, .body = .{ .ground = GroundStr("wide") } },
            .{ .name = "size", .signature = &.{.{ .name = "x", .qual = .{ .pred = isInt } }}, .body = .{ .ground = GroundStr("narrow") } },
        });
    };
    var n: i64 = 1;
    n += 0;
    try std.testing.expectEqualStrings("narrow", call(.{ tower, sizes }, "size", .{n}));
}

test "ironing: negative facts — a context shadows an edge OFF by position" {
    const on = struct {
        pub const @"<:" = Edges(&.{.{ .sub = isInt, .sup = isNum }});
    };
    const off = struct {
        pub const @"<:" = Edges(&.{.{ .sub = isInt, .sup = isNum, .holds = false }});
    };
    try std.testing.expect(comptime predLeq(.{ on, off }, isInt, isNum));
    try std.testing.expect(comptime !predLeq(.{ off, on }, isInt, isNum));
}

test "ironing: within a module, a fact beats a rule" {
    const contrarian = struct {
        fn always(comptime P: fn (type) bool, comptime Q: fn (type) bool) ?bool {
            _ = P;
            _ = Q;
            return true; // rule would order EVERYTHING
        }
        pub const @"<:" = Order(
            &.{.{ .sub = isInt, .sup = isNum, .holds = false }}, // fact says NO
            &.{.{ .when = always }},
        );
    };
    // the fact answers first: isInt is NOT below isNum here
    try std.testing.expect(comptime !predLeq(.{contrarian}, isInt, isNum));
    // outside the fact's pair, the rule speaks
    try std.testing.expect(comptime predLeq(.{contrarian}, isNum, isInt));
}

fn isAny(comptime T: type) bool {
    _ = T;
    return true;
}

test "ironing: no transitive closure — chains must be authored" {
    const chain = struct {
        pub const @"<:" = Edges(&.{
            .{ .sub = isInt, .sup = isNum },
            .{ .sub = isNum, .sup = isAny },
        });
    };
    try std.testing.expect(comptime predLeq(.{chain}, isInt, isNum));
    try std.testing.expect(comptime predLeq(.{chain}, isNum, isAny));
    // the composite is NOT derived: author it or live without it
    try std.testing.expect(comptime !predLeq(.{chain}, isInt, isAny));
}

test "ironing: a mutual pair ties; identity is unshadowable" {
    const cyclic = struct {
        pub const @"<:" = Edges(&.{
            .{ .sub = isInt, .sup = isNum },
            .{ .sub = isNum, .sup = isInt }, // mutual edges tie this pair
        });
    };
    // These two direct answers tie specificity. No transitive equivalence
    // closure or structural type identity is inferred from the pair.
    try std.testing.expect(comptime predLeq(.{cyclic}, isInt, isNum));
    try std.testing.expect(comptime predLeq(.{cyclic}, isNum, isInt));

    const denier = struct {
        pub const @"<:" = Edges(&.{.{ .sub = isInt, .sup = isInt, .holds = false }});
    };
    // identity short-circuits BEFORE tables: self-facts are dead letters
    try std.testing.expect(comptime predLeq(.{denier}, isInt, isInt));
}

test "tvar: repeating T is identity; T == S queries a mutual pair" {
    const diag = [_]Slot{
        .{ .name = "a", .qual = .{ .tvar = "T" } },
        .{ .name = "b", .qual = .{ .tvar = "T" } },
    };
    const Same = struct { @"0": i64, @"1": i64 };
    const Diff = struct { @"0": i64, @"1": f64 };
    try std.testing.expect(comptime construct(&diag, Same) != null);
    try std.testing.expect(comptime construct(&diag, Diff) == null);

    const mix = struct {
        pub const @"<:" = Edges(&.{
            .{ .sub = Exact(i64), .sup = Exact(u64) },
            .{ .sub = Exact(u64), .sup = Exact(i64) },
        });
        pub const check = MultiMethod("check", &.{.{
            .name = "check",
            .signature = &.{
                .{ .name = "a", .qual = .{ .tvar = "T" } },
                .{ .name = "b", .qual = .{ .tvar = "S" } },
            },
            .eqs = &.{.{ .a = "T", .b = "S" }},
            .body = .{ .ground = GroundConst(1) },
        }});
    };
    const IU = struct { @"0": i64, @"1": u64 };
    const IF = struct { @"0": i64, @"1": f64 };
    try std.testing.expect(comptime typesEquiv(.{mix}, i64, u64));
    try std.testing.expect(comptime !typesEquiv(.{mix}, i64, f64));
    try std.testing.expect(comptime typesEquiv(.{}, i64, i64)); // T<:T via reflexivity, no shortcut
    try std.testing.expect(comptime resolve(.{mix}, "check", IU) != null);
    try std.testing.expect(comptime resolve(.{mix}, "check", IF) == null);
}

// --- boundary tests: promises pinned on THIS machinery ------------------------

fn GroundConst(comptime v: i64) type {
    return struct {
        pub fn Ret(comptime B: type) type {
            _ = B;
            return i64;
        }
        pub fn run(bound: anytype) i64 {
            _ = bound;
            return v;
        }
    };
}

const GroundIsInt = struct {
    pub fn Ret(comptime B: type) type {
        _ = B;
        return bool;
    }
    pub fn run(bound: anytype) bool {
        return switch (@typeInfo(bound.T)) {
            .int => true,
            else => false,
        };
    }
};

// a predicate is an ordinary word whose slot is qualed on `type`, so the
// ARGUMENT is a type carried as a value. this is the whole basis of
// `where T <: Integer` desugaring to the gate `Integer(T)`.
test "a `type`-qualed slot carries a type as a value" {
    const preds = struct {
        pub const Integer = MultiMethod("Integer", &.{.{
            .name = "Integer",
            .signature = &.{.{ .name = "T", .qual = .{ .exact = type } }},
            .ret = bool,
            .body = .{ .ground = GroundIsInt },
        }});
    };
    try std.testing.expect(comptime call(.{preds}, "Integer", .{i32}));
    try std.testing.expect(comptime !call(.{preds}, "Integer", .{f64}));
}

fn GroundAdd(comptime T: type) type {
    return struct {
        pub fn Ret(comptime B: type) type {
            _ = B;
            return T;
        }
        pub fn run(bound: anytype) T {
            return @field(bound, "a") +% @field(bound, "b");
        }
    };
}

fn GroundAuditedAdd(comptime T: type) type {
    return struct {
        pub var calls: usize = 0;
        pub fn Ret(comptime B: type) type {
            _ = B;
            return T;
        }
        pub fn run(bound: anytype) T {
            calls += 1;
            return @field(bound, "a") +% @field(bound, "b");
        }
    };
}

const t_ints = struct {
    pub const @"+" = MultiMethod("+", &.{.{
        .name = "+",
        .signature = &.{
            .{ .name = "a", .qual = .{ .exact = i64 } },
            .{ .name = "b", .qual = .{ .exact = i64 } },
        },
        .body = .{ .ground = GroundAdd(i64) },
    }});
};

const t_lib = struct { // double(x) = x + x — meaning of `+` from context
    pub const double = MultiMethod("double", &.{.{
        .name = "double",
        .signature = &.{.{ .name = "x", .qual = .bare }},
        .body = .{ .ops = .{ .ops = &.{
            .{ .callee = "+", .args = &.{ .{ .param = 0 }, .{ .param = 0 } } },
        }, .result = .{ .local = 0 } } },
    }});
};

const R1 = struct { i64 };

fn Inst(comptime ctx: anytype, comptime word: []const u8, comptime Raw: type) type {
    return struct {
        fn go(raw: Raw) RetOf(ctx, word, Raw) {
            return call(ctx, word, raw);
        }
    };
}

test "export gating: a non-pub word is invisible to resolution" {
    const fixture = @import("mixed_vis_fixture.zig");
    var n: i64 = 1;
    n += 0;
    try std.testing.expectEqualStrings("from fixture", call(.{fixture}, "visible", .{n}));
    try std.testing.expect(comptime resolve(.{fixture}, "hidden", R1) == null);
}

test "collapse: an inert caller converges to the library's own instance" {
    const inert = struct {
        pub const unrelated = 17;
    };
    const full = canon(.{ inert, t_ints, t_lib }, "double");
    const own = canon(.{ t_ints, t_lib }, "double");
    try std.testing.expect(&Inst(full, "double", R1).go == &Inst(own, "double", R1).go);

    const shadow = struct {
        pub const @"+" = MultiMethod("+", &.{.{
            .name = "+",
            .signature = &.{
                .{ .name = "a", .qual = .{ .exact = i64 } },
                .{ .name = "b", .qual = .{ .exact = i64 } },
            },
            .body = .{ .ground = GroundAuditedAdd(i64) },
        }});
    };
    const shadowed = canon(.{ shadow, t_ints, t_lib }, "double");
    try std.testing.expect(&Inst(shadowed, "double", R1).go != &Inst(own, "double", R1).go);
}

test "delegation: M.f picks M's method, the body speaks the caller's language" {
    const AuditDouble = struct {
        pub var calls: usize = 0;
        pub fn Ret(comptime _: type) type {
            return i64;
        }
        pub fn run(bound: anytype) i64 {
            calls += 1;
            return bound.x *% 2;
        }
    };
    const my_double = struct {
        pub const double = MultiMethod("double", &.{.{
            .name = "double",
            .signature = &.{.{ .name = "x", .qual = .{ .exact = i64 } }},
            .body = .{ .ground = AuditDouble },
        }});
    };
    const audited_add = struct {
        pub const @"+" = MultiMethod("+", &.{.{
            .name = "+",
            .signature = &.{
                .{ .name = "a", .qual = .{ .exact = i64 } },
                .{ .name = "b", .qual = .{ .exact = i64 } },
            },
            .body = .{ .ground = GroundAuditedAdd(i64) },
        }});
    };
    const CALLER = .{ my_double, audited_add, t_ints, t_lib };

    var n: i64 = 21;
    n += 0;
    AuditDouble.calls = 0;
    GroundAuditedAdd(i64).calls = 0;
    try std.testing.expectEqual(@as(i64, 42), call(CALLER, "double", .{n}));
    try std.testing.expectEqual(@as(usize, 1), AuditDouble.calls);
    try std.testing.expectEqual(@as(usize, 0), GroundAuditedAdd(i64).calls);
    try std.testing.expectEqual(@as(i64, 42), delegate(.{ t_ints, t_lib }, CALLER, "double", .{n}));
    try std.testing.expectEqual(@as(usize, 1), AuditDouble.calls);
    try std.testing.expectEqual(@as(usize, 1), GroundAuditedAdd(i64).calls);
}

test "specificity ladder: exact > pred > bare, all three rungs" {
    const ladder = struct {
        pub const h = MultiMethod("h", &.{
            .{ .name = "h", .signature = &.{.{ .name = "x", .qual = .bare }}, .body = .{ .ground = GroundStr("bare") } },
            .{ .name = "h", .signature = &.{.{ .name = "x", .qual = .{ .pred = isNum } }}, .body = .{ .ground = GroundStr("pred") } },
            .{ .name = "h", .signature = &.{.{ .name = "x", .qual = .{ .exact = i64 } }}, .body = .{ .ground = GroundStr("exact") } },
        });
    };
    const CTX = .{ladder};
    var b: bool = true;
    b = !!b;
    var x: f64 = 1.5;
    x += 0;
    var n: i64 = 7;
    n += 0;
    try std.testing.expectEqualStrings("bare", call(CTX, "h", .{b})); // only bare fits
    try std.testing.expectEqualStrings("pred", call(CTX, "h", .{x})); // pred beats bare
    try std.testing.expectEqualStrings("exact", call(CTX, "h", .{n})); // exact beats both
}

test "bound packs preserve type values but erase incidental data constants" {
    const sig = [_]Slot{
        .{ .name = "T", .section = .named, .qual = .{ .exact = type } },
        .{ .name = "x", .section = .named, .qual = .{ .exact = i64 } },
    };
    // Specify runtime fields at the native boundary, as the surface emitter
    // does. A Zig anonymous literal may itself create comptime fields.
    const first: struct { x: i64, comptime T: type = i64 } = .{ .x = 1 };
    const second: struct { comptime T: type = i64, x: i64 } = .{ .x = 2 };
    const other: struct { x: i64, comptime T: type = u64 } = .{ .x = 1 };
    const B = comptime construct(&sig, @TypeOf(first)).?;
    try std.testing.expect(B == comptime construct(&sig, @TypeOf(second)).?);
    try std.testing.expect(B != comptime construct(&sig, @TypeOf(other)).?);
    const bound = bindValues(&sig, B, first);
    try std.testing.expect(bound.T == i64);
    try std.testing.expectEqual(@as(i64, 1), bound.x);
    try std.testing.expect(@typeInfo(B).@"struct".fields[0].is_comptime);
    try std.testing.expect(!@typeInfo(B).@"struct".fields[1].is_comptime);
}

test "type-value signature inclusion and intersection agree with construction" {
    const literal = [_]Slot{.{ .name = "v", .qual = .{ .type_value = i64 } }};
    const domain = [_]Slot{.{ .name = "v", .qual = .{ .exact = type } }};
    const other = [_]Slot{.{ .name = "v", .qual = .{ .type_value = f64 } }};
    const data = [_]Slot{.{ .name = "v", .qual = .{ .exact = i64 } }};
    try std.testing.expectEqual(Tri.yes, comptime sigLeq(.{}, &literal, &domain));
    try std.testing.expectEqual(Tri.no, comptime sigLeq(.{}, &domain, &literal));
    const meet = comptime sigMeet(&literal, &domain).?;
    try std.testing.expect(comptime construct(meet, @TypeOf(.{i64})) != null);
    try std.testing.expect(comptime construct(meet, @TypeOf(.{f64})) == null);
    try std.testing.expect(comptime sigMeet(&literal, &other) == null);
    try std.testing.expect(comptime sigMeet(&literal, &data) == null);
}

test "an explicit surface negative is not replaced by a legacy positive" {
    const negative = struct {
        pub const @"<:" = MultiMethod("<:", &.{.{
            .name = "<:",
            .signature = &.{
                .{ .name = "a", .qual = .{ .type_value = i32 } },
                .{ .name = "b", .qual = .{ .type_value = u32 } },
            },
            .body = .{ .ops = .{ .ops = &.{}, .result = .{ .lit_b = false } } },
        }});
    };
    const legacy = struct {
        pub const @"<:" = Edges(&.{
            .{ .sub = Exact(i32), .sup = Exact(u32) },
            .{ .sub = Exact(u32), .sup = Exact(i32) },
        });
    };
    const ctx = .{ negative, legacy };
    try std.testing.expect(!comptime typesEquiv(ctx, i32, u32));
    try std.testing.expect(!call(ctx, "<:", .{ i32, u32 }));
    try std.testing.expect(call(ctx, "<:", .{ u32, i32 }));
}

test "rest dispatch compares supplied coordinates then accepted shape" {
    const empty: Method = .{ .name = "choose", .signature = &.{}, .body = .{ .ground = GroundStr("empty") } };
    const any: Method = .{ .name = "choose", .signature = &.{.{ .name = "xs", .rest = true, .qual = .bare }}, .body = .{ .ground = GroundStr("rest") } };
    const ints: Method = .{ .name = "choose", .signature = &.{.{ .name = "xs", .rest = true, .qual = .{ .exact = i64 } }}, .body = .{ .ground = GroundStr("ints") } };
    const floats: Method = .{ .name = "choose", .signature = &.{.{ .name = "xs", .rest = true, .qual = .{ .exact = f64 } }}, .body = .{ .ground = GroundStr("floats") } };
    const fixed: Method = .{ .name = "choose", .signature = &.{.{ .name = "x", .qual = .bare }}, .body = .{ .ground = GroundStr("fixed") } };
    const Raw0 = @TypeOf(.{});
    const Raw1 = struct { i64 };
    const Raw2 = struct { i64, i64 };
    try std.testing.expect(comptime ground_policy.moreSpecific(.{}, suppliedMethod(empty, Raw0), suppliedMethod(any, Raw0)));
    try std.testing.expect(comptime ground_policy.moreSpecific(.{}, suppliedMethod(fixed, Raw1), suppliedMethod(ints, Raw1)));
    try std.testing.expect(comptime ground_policy.moreSpecific(.{}, suppliedMethod(ints, Raw2), suppliedMethod(any, Raw2)));
    try std.testing.expect(comptime !ground_policy.moreSpecific(.{}, suppliedMethod(ints, Raw0), suppliedMethod(floats, Raw0)));
    try std.testing.expect(comptime !ground_policy.moreSpecific(.{}, suppliedMethod(floats, Raw0), suppliedMethod(ints, Raw0)));
    const crossing: Method = .{ .name = "choose", .signature = &.{
        .{ .name = "x", .qual = .bare }, .{ .name = "xs", .rest = true, .qual = .bare },
    }, .body = .{ .ground = GroundStr("crossing") } };
    try std.testing.expect(comptime !ground_policy.moreSpecific(.{}, suppliedMethod(crossing, Raw2), suppliedMethod(ints, Raw2)));
    try std.testing.expect(comptime !ground_policy.moreSpecific(.{}, suppliedMethod(ints, Raw2), suppliedMethod(crossing, Raw2)));
}

test "rest binding preserves sections, uniform witnesses, and static fields" {
    const sig = [_]Slot{
        .{ .name = "xs", .rest = true, .qual = .{ .tvar = "T" } },
        .{ .name = "T", .section = .named, .qual = .{ .exact = type } },
        .{ .name = "opts", .section = .named, .rest = true, .qual = .bare },
    };
    // Explicit type values must be static; declare the witness accordingly.
    const StaticRaw = struct { @"0": i64, comptime T: type = i64, comptime flag: bool = true, z: i64 };
    const B = comptime construct(&sig, StaticRaw).?;
    const bound = bindValues(&sig, B, StaticRaw{ .@"0" = 7, .z = 9 });
    try std.testing.expectEqual(@as(i64, 7), bound.xs.@"0");
    try std.testing.expectEqual(@as(i64, 9), bound.opts.z);
    try std.testing.expect(comptime @typeInfo(@TypeOf(bound.opts)).@"struct".fields[0].is_comptime);
    try std.testing.expect(comptime boundType(B, "T") == i64);
    const Empty = struct { comptime T: type = i64 };
    try std.testing.expect(comptime construct(&sig, Empty) != null);
    const unbound = [_]Slot{.{ .name = "xs", .rest = true, .qual = .{ .tvar = "T" } }};
    try std.testing.expect(comptime construct(&unbound, @TypeOf(.{})) == null);
    try std.testing.expect(comptime construct(&unbound, struct { i64, f64 }) == null);
}

test "signature ledger preserves empty rest intersections without certifying preference" {
    const ints = [_]Slot{.{ .name = "xs", .rest = true, .qual = .{ .exact = i64 } }};
    const floats = [_]Slot{.{ .name = "xs", .rest = true, .qual = .{ .exact = f64 } }};
    const any = [_]Slot{.{ .name = "xs", .rest = true, .qual = .bare }};
    const fixed = [_]Slot{.{ .name = "x", .qual = .{ .exact = i64 } }};
    try std.testing.expect(comptime sigLeq(.{}, &fixed, &ints) == .yes);
    try std.testing.expect(comptime sigLeq(.{}, &ints, &fixed) == .no);
    try std.testing.expect(comptime sigMeet(&ints, &floats).?.len == 0);
    try std.testing.expect(comptime sigMeet(&fixed, &floats) == null);
    try std.testing.expect(comptime ambiguousPair(.{}, &ints, &any) == .unknown);
    const named = [_]Slot{.{ .name = "x", .section = .named, .qual = .{ .exact = i64 } }};
    const named_rest = [_]Slot{.{ .name = "opts", .section = .named, .rest = true, .qual = .bare }};
    try std.testing.expect(comptime sigLeq(.{}, &named, &named_rest) == .yes);
    try std.testing.expect(comptime sigMeet(&named, &named_rest).?.len == 1);
}

fn predicateGuard(comptime input: []const u8, comptime predicate: []const u8) ValueGuard {
    return .{
        .input = input,
        .predicate = predicate,
        .body = .{
            .ops = &.{.{ .callee = predicate, .args = &.{.{ .param = 0 }} }},
            .result = .{ .local = 0 },
        },
    };
}

test "log labels select an exact case, an attention predicate, then the default" {
    const Level = enum { err, warn, info, debug };
    const viewer = struct {
        pub const needsAttention = MultiMethod("needsAttention", &.{
            .{ .name = "needsAttention", .signature = &.{.{ .name = "level", .qual = .{ .enum_value = EnumValue(Level.err) } }}, .body = .{ .ops = .{ .ops = &.{}, .result = .{ .lit_b = true } } } },
            .{ .name = "needsAttention", .signature = &.{.{ .name = "level", .qual = .{ .enum_value = EnumValue(Level.warn) } }}, .body = .{ .ops = .{ .ops = &.{}, .result = .{ .lit_b = true } } } },
            .{ .name = "needsAttention", .signature = &.{.{ .name = "level", .qual = .{ .exact = Level } }}, .body = .{ .ops = .{ .ops = &.{}, .result = .{ .lit_b = false } } } },
        });
        pub const label = MultiMethod("label", &.{
            .{ .name = "label", .signature = &.{.{ .name = "level", .qual = .{ .exact = Level } }}, .value_guards = &.{predicateGuard("level", "needsAttention")}, .body = .{ .ground = GroundStr("ATTENTION") } },
            .{ .name = "label", .signature = &.{.{ .name = "level", .qual = .{ .exact = Level } }}, .body = .{ .ground = GroundStr("NORMAL") } },
            .{ .name = "label", .signature = &.{.{ .name = "level", .qual = .{ .enum_value = EnumValue(Level.err) } }}, .body = .{ .ground = GroundStr("ERROR") } },
        });
    };
    const expected = [_][]const u8{ "ERROR", "ATTENTION", "NORMAL", "NORMAL" };
    for ([_]Level{ .err, .warn, .info, .debug }, expected) |level, label| {
        try std.testing.expectEqualStrings(label, call(.{viewer}, "label", .{level}));
    }
}

test "packet predicates inspect selected variant types without reading runtime payloads" {
    const Packet = union(enum) { text: []const u8, count: i64 };
    const inspect = struct {
        pub const isTextType = MultiMethod("isTextType", &.{
            .{ .name = "isTextType", .signature = &.{.{ .name = "T", .qual = .{ .type_value = Variant(Packet, .text) } }}, .body = .{ .ops = .{ .ops = &.{}, .result = .{ .lit_b = true } } } },
            .{ .name = "isTextType", .signature = &.{.{ .name = "T", .qual = .{ .exact = type } }}, .body = .{ .ops = .{ .ops = &.{}, .result = .{ .lit_b = false } } } },
        });
        pub const isText = MultiMethod("isText", &.{.{ .name = "isText", .signature = &.{.{ .name = "packet", .qual = .bare }}, .body = .{ .ops = .{
            .ops = &.{.{ .callee = "isTextType", .args = &.{.{ .param_type = 0 }} }},
            .result = .{ .local = 0 },
        } } }});
        pub const label = MultiMethod("label", &.{
            .{ .name = "label", .signature = &.{.{ .name = "packet", .qual = .bare }}, .value_guards = &.{predicateGuard("packet", "isText")}, .body = .{ .ground = GroundStr("TEXT") } },
            .{ .name = "label", .signature = &.{.{ .name = "packet", .qual = .bare }}, .body = .{ .ground = GroundStr("COUNT") } },
        });
    };
    var packet: Packet = .{ .text = "unread payload" };
    try std.testing.expectEqualStrings("TEXT", call(.{inspect}, "label", .{packet}));
    packet = .{ .count = 42 };
    try std.testing.expectEqualStrings("COUNT", call(.{inspect}, "label", .{packet}));
}

test "value predicate specificity compares aligned coordinates and authored direct edges" {
    const Level = enum { err, warn, info, debug };
    const sig = [_]Slot{
        .{ .name = "level", .section = .named, .qual = .{ .exact = Level } },
        .{ .name = "destination", .section = .named, .qual = .{ .exact = Level } },
    };
    const reversed = [_]Slot{ sig[1], sig[0] };
    const body: Body = .{ .ground = GroundStr("label") };
    const attention: Method = .{ .name = "label", .signature = &sig, .value_guards = &.{predicateGuard("level", "needsAttention")}, .body = body };
    const errors: Method = .{ .name = "label", .signature = &reversed, .value_guards = &.{predicateGuard("level", "isError")}, .body = body };
    const remote: Method = .{ .name = "label", .signature = &sig, .value_guards = &.{predicateGuard("destination", "isRemote")}, .body = body };
    const combined: Method = .{ .name = "label", .signature = &sig, .value_guards = &.{ predicateGuard("level", "isError"), predicateGuard("destination", "isRemote") }, .body = body };
    const fallback: Method = .{ .name = "label", .signature = &sig, .body = body };
    const policy = struct {
        pub const @"<:" = MultiMethod("<:", &.{.{ .name = "<:", .signature = &.{
            .{ .name = "a", .qual = .{ .type_value = Word("isError") } },
            .{ .name = "b", .qual = .{ .type_value = Word("needsAttention") } },
        }, .body = .{ .ops = .{ .ops = &.{}, .result = .{ .lit_b = true } } } }});
    };
    try std.testing.expect(comptime ground_policy.moreSpecific(.{}, attention, fallback));
    try std.testing.expect(comptime !ground_policy.moreSpecific(.{}, errors, attention));
    try std.testing.expect(comptime ground_policy.moreSpecific(.{policy}, errors, attention));
    try std.testing.expect(comptime !ground_policy.moreSpecific(.{policy}, attention, errors));
    try std.testing.expect(comptime !ground_policy.moreSpecific(.{policy}, attention, remote));
    try std.testing.expect(comptime !ground_policy.moreSpecific(.{policy}, remote, attention));
    try std.testing.expect(comptime ground_policy.moreSpecific(.{policy}, combined, attention));
    try std.testing.expect(comptime ground_policy.moreSpecific(.{policy}, combined, remote));
}

test "native error identities and error-set signature inclusion agree" {
    const ReadError = error{ EndOfStream, ReadFailed };
    const WriteError = error{ EndOfStream, WriteFailed };
    const End = error{EndOfStream};
    const read_end: Qual = .{ .error_value = ErrorValue(ReadError.EndOfStream) };
    const write_end: Qual = .{ .error_value = ErrorValue(WriteError.EndOfStream) };
    try std.testing.expectEqual(read_end.error_value, write_end.error_value);
    try std.testing.expectEqual(Tri.yes, qualLeq(.{}, read_end, .{ .exact = ReadError }));
    try std.testing.expectEqual(Tri.yes, qualLeq(.{}, read_end, .{ .exact = WriteError }));
    try std.testing.expectEqual(Tri.yes, qualLeq(.{}, .{ .exact = End }, .{ .exact = ReadError }));
    try std.testing.expectEqual(Tri.no, qualLeq(.{}, .{ .exact = ReadError }, .{ .exact = End }));
    const intersection = qualMeet(.{ .exact = ReadError }, .{ .exact = WriteError }).?;
    try std.testing.expectEqual(End, intersection.exact);
    try std.testing.expect(qualMeet(read_end, .{ .error_value = ErrorValue(ReadError.ReadFailed) }) == null);
    try std.testing.expectEqual(ReadError!u8, joinedVariantResult(error{ReadFailed}!u8, error{EndOfStream}).?);
    try std.testing.expectEqual(ReadError!u8, joinedVariantResult(u8, ReadError).?);
}

test "classifier guard equality compares string bytes and named pack structure" {
    const a: Flat = .{
        .ops = &.{
            .{ .callee = "classify", .args = &.{.{ .param = 0 }} },
            .{ .callee = "==", .args = &.{ .{ .local = 0 }, .{ .lit_s = "operator\nconsole" } } },
        },
        .result = .{ .local = 1 },
    };
    const b: Flat = .{
        .ops = &.{
            .{ .callee = "classify", .args = &.{.{ .param = 0 }} },
            .{ .callee = "==", .args = &.{ .{ .local = 0 }, .{ .lit_s = "operator" ++ "\x0a" ++ "console" } } },
        },
        .result = .{ .local = 1 },
    };
    const other: Flat = .{
        .ops = &.{
            .{ .callee = "classify", .args = &.{.{ .param = 0 }} },
            .{ .callee = "==", .args = &.{ .{ .local = 0 }, .{ .lit_s = "archive" } } },
        },
        .result = .{ .local = 1 },
    };
    try std.testing.expect(comptime flatEqual(a, b));
    try std.testing.expect(comptime !flatEqual(a, other));
    const named: Flat = .{
        .ops = &.{.{ .kind = .pack, .args = &.{.{ .param = 0 }}, .labels = &.{"level"} }},
        .result = .{ .local = 0 },
    };
    const renamed: Flat = .{
        .ops = &.{.{ .kind = .pack, .args = &.{.{ .param = 0 }}, .labels = &.{"target"} }},
        .result = .{ .local = 0 },
    };
    try std.testing.expect(comptime !flatEqual(named, renamed));
}

test "variant and error joins do not depend on arm order" {
    const Packet = union(enum) { header: u8, data: u8 };
    const Header = Variant(Packet, .header);
    const Data = Variant(Packet, .data);
    const Failure = error{Truncated};
    const R = Failure!Packet;
    try std.testing.expectEqual(R, joinedVariantResult(joinedVariantResult(Header, Failure).?, Data).?);
    try std.testing.expectEqual(R, joinedVariantResult(Header, joinedVariantResult(Failure, Data).?).?);
    try std.testing.expectEqual(R, joinedVariantResult(Failure!Header, Failure!Data).?);
    const direct = try bridgeResult(R, Data{ .payload = 9 });
    try std.testing.expectEqual(@as(u8, 9), direct.data);
    const wrapped: Failure!Header = Header{ .payload = 7 };
    const converted = try bridgeResult(R, wrapped);
    try std.testing.expectEqual(@as(u8, 7), converted.header);
    try std.testing.expectError(error.Truncated, bridgeResult(R, @as(Failure!Header, error.Truncated)));
}

test "exact branch injection reconstructs sums without scalar conversion" {
    const Packet = union(enum) { header: u8, data: u8 };
    const Header = Variant(Packet, .header);
    const Other = union(enum) { header: u8, data: u8 };
    const Failure = error{Truncated};
    const Result = Failure!Packet;
    try std.testing.expect(canInjectBranch(Packet, Header));
    try std.testing.expect(!canInjectBranch(Packet, Variant(Other, .header)));
    try std.testing.expect(!canInjectBranch(i64, u8));
    try std.testing.expect(!canInjectBranch(f64, i64));
    try std.testing.expect(!canInjectBranch(Result, error{Unrelated}));
    try std.testing.expect(!canInjectBranch(Result, anyerror));
    try std.testing.expectEqual(@as(u8, 7), injectBranch(Packet, Header{ .payload = 7 }).header);
    const branch: Failure!Header = Header{ .payload = 9 };
    try std.testing.expectEqual(@as(u8, 9), (try injectBranch(Result, branch)).header);
    try std.testing.expectError(error.Truncated, injectBranch(Result, @as(Failure!Header, error.Truncated)));
    try std.testing.expectError(error.Truncated, injectBranch(Result, error.Truncated));
    const Inner = error{BadHeader}!u8;
    const Outer = error{Disconnected}!Inner;
    try std.testing.expectError(error.BadHeader, try injectBranch(Outer, @as(Inner, error.BadHeader)));
    try std.testing.expectError(error.BadHeader, try injectBranch(Outer, error.BadHeader));
    try std.testing.expectError(error.Disconnected, injectBranch(Outer, error.Disconnected));
}

test "refined errors cannot choose between overlapping nested error layers" {
    const Same = error{Same};
    const Inner = Same!u8;
    const Outer = Same!Inner;
    try std.testing.expect(!canInjectBranch(Outer, Same));
    try std.testing.expect(canInjectBranch(Outer, Outer));
    const inner_error: Outer = @as(Inner, error.Same);
    try std.testing.expectError(error.Same, try injectBranch(Outer, inner_error));
    try std.testing.expectError(error.Same, injectBranch(Outer, @as(Outer, error.Same)));
    // An intact inner union still supplies its own success/error discriminator.
    try std.testing.expect(canInjectBranch(Outer, Inner));
    try std.testing.expectError(error.Same, try injectBranch(Outer, @as(Inner, error.Same)));
}

test "runtime counters can use a type-only qualifier without inventing their values" {
    const counters = struct {
        pub const integerType = MultiMethod("integerType", &.{
            .{ .name = "integerType", .signature = &.{.{ .name = "T", .qual = .{ .type_value = i64 } }}, .body = .{ .ops = .{ .ops = &.{}, .result = .{ .lit_b = true } } } },
            .{ .name = "integerType", .signature = &.{.{ .name = "T", .qual = .{ .exact = type } }}, .body = .{ .ops = .{ .ops = &.{}, .result = .{ .lit_b = false } } } },
        });
        pub const isCounter = MultiMethod("isCounter", &.{.{ .name = "isCounter", .signature = &.{.{ .name = "value", .qual = .bare }}, .body = .{ .ops = .{
            .ops = &.{.{ .callee = "integerType", .args = &.{.{ .param_type = 0 }} }},
            .result = .{ .local = 0 },
        } } }});
        pub const label = MultiMethod("label", &.{
            .{ .name = "label", .signature = &.{.{ .name = "value", .qual = .bare }}, .value_guards = &.{predicateGuard("value", "isCounter")}, .body = .{ .ground = GroundStr("integer counter") } },
            .{ .name = "label", .signature = &.{.{ .name = "value", .qual = .bare }}, .body = .{ .ground = GroundStr("other value") } },
        });
    };
    var count: i64 = 17;
    var temperature: f64 = 17.5;
    count += 1;
    temperature += 1;
    try std.testing.expectEqualStrings("integer counter", call(.{counters}, "label", .{count}));
    try std.testing.expectEqualStrings("other value", call(.{counters}, "label", .{temperature}));
}

test "native result conversion preserves nested error-union layers" {
    const Inner = error{BadHeader}!u8;
    const Outer = error{Disconnected}!Inner;
    const inner_failure: Outer = @as(Inner, error.BadHeader);
    const unchanged = try bridgeResult(Outer, inner_failure);
    try std.testing.expectError(error.BadHeader, unchanged);
    const wrapped = try bridgeResult(Outer, @as(Inner, error.BadHeader));
    try std.testing.expectError(error.BadHeader, wrapped);
    const Wider = error{ Disconnected, TimedOut }!Inner;
    const converted = try bridgeResult(Wider, inner_failure);
    try std.testing.expectError(error.BadHeader, converted);
    try std.testing.expectError(error.Disconnected, bridgeResult(Wider, @as(Outer, error.Disconnected)));
}

test "uninhabited error-union arms need no methods" {
    const M = struct {
        pub const describe = MultiMethod("describe", &.{
            .{ .name = "describe", .signature = &.{.{ .name = "v", .qual = .{ .exact = u8 } }}, .body = .{ .ground = GroundConst(1) } },
            .{ .name = "describe", .signature = &.{.{ .name = "v", .qual = .{ .error_value = ErrorValue(error.ReadFailed) } }}, .body = .{ .ground = GroundConst(2) } },
            .{ .name = "describe", .signature = &.{.{ .name = "v", .qual = .{ .exact = void } }}, .body = .{ .ground = GroundConst(3) } },
        });
    };
    var success_only: error{}!u8 = 7;
    _ = &success_only;
    try std.testing.expectEqual(@as(i64, 1), call(.{M}, "describe", .{success_only}));
    var failure_only: error{ReadFailed}!noreturn = error.ReadFailed;
    _ = &failure_only;
    try std.testing.expectEqual(@as(i64, 2), call(.{M}, "describe", .{failure_only}));
    var no_payload: error{ReadFailed}!void = {};
    _ = &no_payload;
    try std.testing.expectEqual(@as(i64, 3), call(.{M}, "describe", .{no_payload}));
}

test "error-set signature predicates describe the refined error types" {
    const ReadError = error{ EndOfStream, ReadFailed };
    const Predicates = struct {
        fn onlyEnd(comptime T: type) bool {
            return T == error{EndOfStream};
        }
        fn onlyWholeSet(comptime T: type) bool {
            return T == ReadError;
        }
    };
    const errors: Qual = .{ .exact = ReadError };
    const end: Qual = .{ .pred = Predicates.onlyEnd };
    const whole: Qual = .{ .pred = Predicates.onlyWholeSet };
    try std.testing.expectEqual(Tri.no, qualLeq(.{}, errors, end));
    try std.testing.expectEqual(Tri.no, qualLeq(.{}, errors, whole));
    try std.testing.expectEqual(error{EndOfStream}, qualMeet(errors, end).?.exact);
    try std.testing.expectEqual(error{EndOfStream}, qualMeet(end, errors).?.exact);
    try std.testing.expect(qualMeet(errors, whole) == null);
}

test "delegated bodies discover type demand in the caller execution context" {
    const Format = enum { narrow, wide };
    const Width = struct {
        pub fn Ret(comptime B: type) type {
            _ = B;
            return i64;
        }
        pub fn run(bound: anytype) i64 {
            return @sizeOf(bound.T);
        }
    };
    const Reader = struct {
        pub const decodeWidth = MultiMethod("decodeWidth", &.{.{
            .name = "decodeWidth",
            .signature = &.{.{ .name = "format", .qual = .{ .exact = Format } }},
            .body = .{ .ops = .{
                .ops = &.{
                    .{ .callee = "wireType", .args = &.{.{ .param = 0 }} },
                    .{ .callee = "byteWidth", .args = &.{.{ .local = 0 }} },
                },
                .result = .{ .local = 1 },
            } },
        }});
        // The selection context alone requires no knowledge of format's case.
        pub const wireType = MultiMethod("wireType", &.{.{
            .name = "wireType",
            .signature = &.{.{ .name = "format", .qual = .{ .exact = Format } }},
            .body = .{ .ops = .{ .ops = &.{}, .result = .{ .type_value = u8 } } },
        }});
        pub const byteWidth = MultiMethod("byteWidth", &.{.{
            .name = "byteWidth",
            .signature = &.{.{ .name = "T", .qual = .{ .exact = type } }},
            .body = .{ .ground = Width },
        }});
    };
    const Caller = struct {
        pub const wireType = MultiMethod("wireType", &.{
            .{
                .name = "wireType",
                .signature = &.{.{ .name = "format", .qual = .{ .enum_value = EnumValue(Format.narrow) } }},
                .body = .{ .ops = .{ .ops = &.{}, .result = .{ .type_value = u16 } } },
            },
            .{
                .name = "wireType",
                .signature = &.{.{ .name = "format", .qual = .{ .enum_value = EnumValue(Format.wide) } }},
                .body = .{ .ops = .{ .ops = &.{}, .result = .{ .type_value = u32 } } },
            },
        });
    };
    var format = Format.narrow;
    try std.testing.expectEqual(@as(i64, 1), call(.{Reader}, "decodeWidth", .{format}));
    try std.testing.expectEqual(@as(i64, 2), delegate(.{Reader}, .{ Caller, Reader }, "decodeWidth", .{format}));
    format = .wide;
    try std.testing.expectEqual(@as(i64, 4), delegate(.{Reader}, .{ Caller, Reader }, "decodeWidth", .{format}));
}

test "callable captures remain data and one body specializes without dispatch" {
    const Sum = struct {
        pub fn Ret(comptime B: type) type {
            return @FieldType(B, "a");
        }
        pub fn run(b: anytype) Ret(@TypeOf(b)) {
            return b.a + b.b;
        }
    };
    const Arithmetic = struct {
        pub const add = MultiMethod("add", &.{.{ .name = "add", .signature = &.{
            .{ .name = "a", .qual = .bare }, .{ .name = "b", .qual = .bare },
        }, .body = .{ .ground = Sum } }});
    };
    const definition = ClosureDef{
        .id = "capture-data",
        .signature = &.{.{ .name = "x", .qual = .bare }},
        .captures = &.{"seed"},
        .body = .{ .ops = &.{.{ .callee = "add", .args = &.{ .{ .param = 0 }, .{ .param = 1 } } }}, .result = .{ .local = 0 } },
    };
    const F = Closure(.{Arithmetic}, &definition, struct { seed: i64 });
    const a = F{ .captures = .{ .seed = 5 } };
    const b = F{ .captures = .{ .seed = 20 } };
    try std.testing.expect(isFunction(F));
    try std.testing.expect(@TypeOf(a) == @TypeOf(b));
    try std.testing.expectEqual(@as(i64, 12), apply(a, .{@as(i64, 7)}));
    try std.testing.expectEqual(@as(i64, 27), apply(b, .{@as(i64, 7)}));

    const identity = ClosureDef{ .id = "identity", .signature = &.{.{ .name = "x", .qual = .bare }}, .body = .{ .ops = &.{}, .result = .{ .param = 0 } } };
    const I = Closure(.{}, &identity, @TypeOf(.{}));
    const identity_value = I{ .captures = .{} };
    try std.testing.expect(apply(identity_value, .{i64}) == i64);
    try std.testing.expectEqual(true, apply(identity_value, .{true}));
    const Open = enum(u8) { known, _ };
    var open: Open = @enumFromInt(7);
    _ = &open;
    try std.testing.expectEqual(open, apply(identity_value, .{open}));
}

test "callable constructors retain the complete creation context across collapse" {
    const One = struct {
        pub fn Ret(comptime _: type) type {
            return i64;
        }
        pub fn run(_: anytype) i64 {
            return 1;
        }
    };
    const Nine = struct {
        pub fn Ret(comptime _: type) type {
            return i64;
        }
        pub fn run(_: anytype) i64 {
            return 9;
        }
    };
    const Factory = struct {
        const definition = ClosureDef{ .id = "factory.callback", .home = @This(), .signature = &.{}, .body = .{ .ops = &.{.{ .callee = "policy", .args = &.{} }}, .result = .{ .local = 0 } } };
        pub const make = MultiMethod("make", &.{.{ .name = "make", .signature = &.{}, .body = .{ .ops = .{ .ops = &.{.{ .kind = .closure, .closure = &definition, .args = &.{} }}, .result = .{ .local = 0 } } } }});
        pub const makeWord = MultiMethod("makeWord", &.{.{ .name = "makeWord", .signature = &.{}, .body = .{ .ops = .{ .ops = &.{.{ .kind = .bind_word, .callee = "policy", .source = .{ .file = "factory.jpp", .line = 7 }, .args = &.{} }}, .result = .{ .local = 0 } } } }});
        pub const policy = MultiMethod("policy", &.{.{ .name = "policy", .signature = &.{}, .body = .{ .ground = One } }});
    };
    const Caller = struct {
        pub const policy = MultiMethod("policy", &.{.{ .name = "policy", .signature = &.{}, .body = .{ .ground = Nine } }});
    };
    const Inert = struct {};
    const Invoker = struct {
        pub const invoke = MultiMethod("invoke", &.{.{ .name = "invoke", .signature = &.{.{ .name = "f", .qual = .bare }}, .body = .{ .ops = .{ .ops = &.{.{ .kind = .apply, .target = .{ .param = 0 }, .args = &.{} }}, .result = .{ .local = 0 } } } }});
    };
    const callback = call(.{ Caller, Inert, Factory }, "make", .{});
    const bound_word = call(.{ Caller, Inert, Factory }, "makeWord", .{});
    try std.testing.expectEqual(@as(usize, 3), @TypeOf(callback).captured_context.len);
    try std.testing.expectEqual(@as(usize, 3), @TypeOf(bound_word).captured_context.len);
    try std.testing.expectEqual(@as(i64, 9), call(.{ Factory, Invoker }, "invoke", .{callback}));
    try std.testing.expectEqual(@as(i64, 9), call(.{ Factory, Invoker }, "invoke", .{bound_word}));
    try std.testing.expect(isBoundWord(@TypeOf(bound_word)));
}

test "callable nested environments retain runtime and static captures" {
    const Inner = ClosureDef{ .id = "nested.inner", .signature = &.{}, .captures = &.{ "value", "T" }, .body = .{ .ops = &.{}, .result = .{ .param = 0 } } };
    const Outer = ClosureDef{ .id = "nested.outer", .signature = &.{.{ .name = "value", .qual = .bare }}, .captures = &.{"T"}, .body = .{ .ops = &.{.{ .kind = .closure, .closure = &Inner, .args = &.{ .{ .param = 0 }, .{ .param = 1 } } }}, .result = .{ .local = 0 } } };
    const Capture = infoPack(&.{staticInfo(i64)});
    const F = Closure(.{}, &Outer, Capture);
    const inner = apply(F{ .captures = .{} }, .{@as(i64, 42)});
    try std.testing.expectEqual(@as(i64, 42), apply(inner, .{}));
    try std.testing.expect(@typeInfo(@TypeOf(inner).Capture).@"struct".fields[1].is_comptime);
    try std.testing.expect(@field(inner.captures, "1") == i64);
}

test "callable type demand follows arguments and captured enums without entry dispatch" {
    const Format = enum { narrow, wide };
    const Width = struct {
        pub fn Ret(comptime _: type) type {
            return i64;
        }
        pub fn run(b: anytype) i64 {
            return @sizeOf(b.T);
        }
    };
    const Types = struct {
        pub const choose = MultiMethod("choose", &.{
            .{ .name = "choose", .signature = &.{.{ .name = "e", .qual = .{ .enum_value = EnumValue(Format.narrow) } }}, .body = .{ .ops = .{ .ops = &.{}, .result = .{ .type_value = u8 } } } },
            .{ .name = "choose", .signature = &.{.{ .name = "e", .qual = .{ .enum_value = EnumValue(Format.wide) } }}, .body = .{ .ops = .{ .ops = &.{}, .result = .{ .type_value = u32 } } } },
        });
        pub const width = MultiMethod("width", &.{.{ .name = "width", .signature = &.{.{ .name = "T", .qual = .{ .exact = type } }}, .body = .{ .ground = Width } }});
        pub const through = MultiMethod("through", &.{.{ .name = "through", .signature = &.{ .{ .name = "f", .qual = .bare }, .{ .name = "e", .qual = .bare } }, .body = .{ .ops = .{ .ops = &.{
            .{ .kind = .apply, .target = .{ .param = 0 }, .args = &.{.{ .param = 1 }} },
            .{ .callee = "width", .args = &.{.{ .local = 0 }} },
        }, .result = .{ .local = 1 } } } }});
    };
    const choice = ClosureDef{ .id = "choose-type", .signature = &.{.{ .name = "e", .qual = .bare }}, .body = .{ .ops = &.{.{ .callee = "choose", .args = &.{.{ .param = 0 }} }}, .result = .{ .local = 0 } } };
    const F = Closure(.{Types}, &choice, @TypeOf(.{}));
    var e: Format = .wide;
    _ = &e;
    try std.testing.expectEqual(@as(i64, 4), call(.{Types}, "through", .{ F{ .captures = .{} }, e }));
    const captured = ClosureDef{ .id = "captured-type", .signature = &.{}, .captures = &.{"e"}, .body = .{ .ops = &.{
        .{ .callee = "choose", .args = &.{.{ .param = 0 }} },
        .{ .callee = "width", .args = &.{.{ .local = 0 }} },
    }, .result = .{ .local = 1 } } };
    const C = Closure(.{Types}, &captured, struct { e: Format });
    try std.testing.expectEqual(@as(i64, 4), apply(C{ .captures = .{ .e = e } }, .{}));
}

test "callable membership rejects malformed metadata without inspecting its body" {
    // Membership checks the callable representation. Typing this body would
    // fail because its execution context deliberately has no such word.
    const definition = ClosureDef{ .id = "metadata-lookalike", .signature = &.{}, .body = .{ .ops = &.{.{ .callee = "undeclaredBodyDependency", .args = &.{} }}, .result = .{ .local = 0 } } };
    const ScalarCapture = struct {
        pub const closure_definition: *const ClosureDef = &definition;
        pub const captured_context = .{};
        pub const Capture = i64;
    };
    const WrongShape = struct {
        pub const closure_definition: *const ClosureDef = &definition;
        pub const captured_context = .{};
        pub const Capture = struct { unexpected: i64 };
    };
    const Forged = struct {
        pub const closure_definition: *const ClosureDef = &definition;
        pub const captured_context = .{};
        pub const Capture = @TypeOf(.{});
        captures: Capture,
    };
    try std.testing.expect(!isFunction(ScalarCapture));
    try std.testing.expect(!isFunction(WrongShape));
    try std.testing.expect(!isFunction(Forged));
    const Valid = Closure(.{}, &definition, @TypeOf(.{}));
    try std.testing.expect(isFunction(Valid));
    try std.testing.expect(closureBinding(Valid, i64) == null);
}

test "callable signatures preserve repeated exact value coordinates" {
    const definition = ClosureDef{
        .id = "repeated-exact",
        .signature = &.{
            .{ .name = "i64", .qual = .{ .type_value = i64 } },
            .{ .name = "i64", .qual = .{ .type_value = i64 } },
        },
        .body = .{ .ops = &.{}, .result = .{ .param = 0 } },
    };
    const F = Closure(.{}, &definition, @TypeOf(.{}));
    try std.testing.expect(apply(F{ .captures = .{} }, .{ i64, i64 }) == i64);
    try std.testing.expect(closureBinding(F, @TypeOf(.{ i64, u64 })) == null);
}

test "word references retain callable state except in explicit type views" {
    const Origin = struct {};
    const F = BoundWord(.{Origin}, "operation", .{ .file = "caller.jpp", .line = 4 });
    const Raw = struct { @"0": F };
    const supplied = Raw{ .@"0" = .{} };
    const exact = [_]Slot{.{ .name = "operation", .qual = .{ .type_value = Word("operation") } }};
    const ExactBound = construct(&exact, Raw).?;
    try std.testing.expect(@FieldType(ExactBound, "operation") == F);
    try std.testing.expect(@TypeOf(bindValues(&exact, ExactBound, supplied).operation) == F);

    const explicit_type = [_]Slot{.{ .name = "identity", .qual = .{ .exact = type } }};
    const TypeBound = construct(&explicit_type, Raw).?;
    try std.testing.expect(bindValues(&explicit_type, TypeBound, supplied).identity == Word("operation"));
    const rest_types = [_]Slot{.{ .name = "identities", .rest = true, .qual = .{ .exact = type } }};
    const RestBound = construct(&rest_types, Raw).?;
    try std.testing.expect(bindValues(&rest_types, RestBound, supplied).identities.@"0" == Word("operation"));
    try std.testing.expect(orderIdentity(struct { @"0": F, @"1": BoundWord(.{}, "operation", .{}) }));
}

test "lexical word aliases reify at use while ordinary constants stay values" {
    const Origin = struct {};
    const alias = Op{ .kind = .word_value, .callee = "Alias", .target = .{ .constant = Constant(Word("original")) }, .source = .{ .line = 5 }, .args = &.{} };
    const identity = Op{ .kind = .word_value, .callee = "int64", .target = .{ .constant = Constant(i64) }, .args = &.{} };
    const value = comptime lexicalValueInfo(.{Origin}, alias, @TypeOf(.{}), &.{});
    try std.testing.expect(isBoundWord(value.T));
    try std.testing.expectEqualStrings("original", value.T.word_name);
    try std.testing.expect(value.T.captured_context[0] == Origin);
    try std.testing.expectEqual(@as(usize, 5), value.T.source.line);
    try std.testing.expect(staticValue(comptime lexicalValueInfo(.{Origin}, identity, @TypeOf(.{}), &.{})) == i64);
    try std.testing.expect(comptime flatCreatesCallable(.{ .ops = &.{alias}, .result = .{ .local = 0 } }));
    try std.testing.expect(comptime !flatCreatesCallable(.{ .ops = &.{identity}, .result = .{ .local = 0 } }));
}

test "boolean cases use ordinary specificity and preserve runtime forwarding" {
    const M = struct {
        pub const choose = MultiMethod("choose", &.{
            .{ .name = "choose", .signature = &.{.{ .name = "flag", .qual = .{ .exact = bool } }}, .body = .{ .ground = GroundConst(1) } },
            .{ .name = "choose", .signature = &.{.{ .name = "flag", .qual = .{ .bool_value = true } }}, .body = .{ .ground = GroundConst(2) } },
        });
        pub const forward = MultiMethod("forward", &.{.{ .name = "forward", .signature = &.{.{ .name = "flag", .qual = .bare }}, .body = .{ .ops = .{
            .ops = &.{.{ .callee = "choose", .args = &.{.{ .param = 0 }} }},
            .result = .{ .local = 0 },
        } } }});
        pub const identity = MultiMethod("identity", &.{.{ .name = "identity", .signature = &.{.{ .name = "flag", .qual = .bare }}, .body = .{ .ops = .{ .ops = &.{}, .result = .{ .param = 0 } } } }});
        pub const independent = MultiMethod("independent", &.{.{ .name = "independent", .signature = &.{ .{ .name = "a", .qual = .bare }, .{ .name = "b", .qual = .bare } }, .body = .{ .ops = .{
            .ops = &.{
                .{ .callee = "choose", .args = &.{.{ .param = 0 }} },
                .{ .callee = "choose", .args = &.{.{ .param = 1 }} },
                .{ .kind = .pack, .args = &.{ .{ .local = 0 }, .{ .local = 1 } } },
            },
            .result = .{ .local = 2 },
        } } }});
    };
    const Override = struct {
        pub const choose = MultiMethod("choose", &.{.{ .name = "choose", .signature = &.{.{ .name = "flag", .qual = .{ .bool_value = true } }}, .body = .{ .ground = GroundConst(9) } }});
    };
    var flag = false;
    try std.testing.expectEqual(@as(i64, 1), call(.{M}, "choose", .{flag}));
    flag = true;
    try std.testing.expectEqual(@as(i64, 2), call(.{M}, "choose", .{flag}));
    try std.testing.expectEqual(@as(i64, 9), call(.{ Override, M }, "forward", .{flag}));
    try std.testing.expect(comptime bridgeField(.{M}, "identity", struct { bool }) == null);
    try std.testing.expect(comptime bridgeField(.{M}, "forward", struct { bool }) == null);
    try std.testing.expect(comptime bridgeField(.{M}, "independent", struct { bool, bool }) == null);
    const result = call(.{M}, "independent", .{ flag, !flag });
    try std.testing.expectEqual(@as(i64, 2), result.@"0");
    try std.testing.expectEqual(@as(i64, 1), result.@"1");
    try std.testing.expect(call(.{M}, "identity", .{flag}));
    const F = BoundWord(.{M}, "choose", .{});
    try std.testing.expectEqualStrings("incomplete", (CallableAnalysis(F, struct { bool }){}).status);
    try std.testing.expectEqualStrings("selected", (CallableAnalysis(F, struct { comptime @"0": bool = true }){}).status);
}

test "boolean guards exact rests and signature relations share finite facts" {
    const M = struct {
        pub const guarded = MultiMethod("guarded", &.{
            .{ .name = "guarded", .signature = &.{.{ .name = "flag", .qual = .{ .exact = bool } }}, .body = .{ .ground = GroundConst(0) } },
            .{ .name = "guarded", .signature = &.{.{ .name = "flag", .qual = .{ .exact = bool } }}, .value_guards = &.{.{ .input = "flag", .body = .{ .ops = &.{}, .result = .{ .param = 0 } } }}, .body = .{ .ground = GroundConst(1) } },
        });
        pub const allTrue = MultiMethod("allTrue", &.{
            .{ .name = "allTrue", .signature = &.{.{ .name = "flags", .rest = true, .qual = .{ .exact = bool } }}, .body = .{ .ground = GroundConst(0) } },
            .{ .name = "allTrue", .signature = &.{.{ .name = "flags", .rest = true, .qual = .{ .bool_value = true } }}, .body = .{ .ground = GroundConst(1) } },
        });
        pub const repeated = MultiMethod("repeated", &.{.{ .name = "repeated", .signature = &.{
            .{ .name = "yes", .qual = .{ .bool_value = true } }, .{ .name = "yes", .qual = .{ .bool_value = true } },
        }, .body = .{ .ground = GroundConst(2) } }});
    };
    var flag = false;
    try std.testing.expectEqual(@as(i64, 0), call(.{M}, "guarded", .{flag}));
    flag = true;
    try std.testing.expectEqual(@as(i64, 1), call(.{M}, "guarded", .{flag}));
    try std.testing.expectEqual(@as(i64, 1), call(.{M}, "allTrue", .{ flag, flag }));
    try std.testing.expectEqual(@as(i64, 0), call(.{M}, "allTrue", .{ flag, !flag }));
    const known = struct { comptime @"0": bool = true, comptime @"1": bool = true }{};
    try std.testing.expectEqual(@as(i64, 2), call(.{M}, "repeated", known));
    const yes = valueQual(true);
    const no = valueQual(false);
    try std.testing.expectEqual(Tri.yes, qualLeq(.{}, yes, .{ .exact = bool }));
    try std.testing.expectEqual(Tri.no, qualLeq(.{}, yes, no));
    try std.testing.expect(qualMeet(yes, no) == null);
    try std.testing.expectEqual(true, qualMeet(.{ .exact = bool }, yes).?.bool_value);
}

test "boolean branch results join success and error without running both arms" {
    const Result = struct { value: i64 };
    const Good = struct {
        pub fn Ret(comptime _: type) type {
            return Result;
        }
        pub fn run(b: anytype) Result {
            b.count.* += 1;
            return .{ .value = b.value };
        }
    };
    const Bad = struct {
        pub fn Ret(comptime _: type) type {
            return error{ShapeMismatch};
        }
        pub fn run(b: anytype) error{ShapeMismatch} {
            b.count.* += 10;
            return error.ShapeMismatch;
        }
    };
    const M = struct {
        pub const checked = MultiMethod("checked", &.{
            .{ .name = "checked", .signature = &.{ .{ .name = "flag", .qual = .{ .bool_value = true } }, .{ .name = "value", .qual = .bare }, .{ .name = "count", .qual = .bare } }, .body = .{ .ground = Good } },
            .{ .name = "checked", .signature = &.{ .{ .name = "flag", .qual = .{ .bool_value = false } }, .{ .name = "value", .qual = .bare }, .{ .name = "count", .qual = .bare } }, .body = .{ .ground = Bad } },
        });
    };
    var count: usize = 0;
    var flag = true;
    const good = call(.{M}, "checked", .{ flag, @as(i64, 17), &count });
    try std.testing.expect(@TypeOf(good) == error{ShapeMismatch}!Result);
    try std.testing.expectEqual(@as(i64, 17), (try good).value);
    try std.testing.expectEqual(@as(usize, 1), count);
    flag = false;
    try std.testing.expectError(error.ShapeMismatch, call(.{M}, "checked", .{ flag, @as(i64, 17), &count }));
    try std.testing.expectEqual(@as(usize, 11), count);
}

test "boolean type demand composes through named and anonymous callables" {
    const Width = struct {
        pub fn Ret(comptime _: type) type {
            return i64;
        }
        pub fn run(b: anytype) i64 {
            return @sizeOf(b.T);
        }
    };
    const Types = struct {
        pub const choose = MultiMethod("choose", &.{
            .{ .name = "choose", .signature = &.{.{ .name = "flag", .qual = .{ .bool_value = false } }}, .body = .{ .ops = .{ .ops = &.{}, .result = .{ .type_value = u8 } } } },
            .{ .name = "choose", .signature = &.{.{ .name = "flag", .qual = .{ .bool_value = true } }}, .body = .{ .ops = .{ .ops = &.{}, .result = .{ .type_value = u32 } } } },
        });
        pub const width = MultiMethod("width", &.{.{ .name = "width", .signature = &.{.{ .name = "T", .qual = .{ .exact = type } }}, .body = .{ .ground = Width } }});
        pub const through = MultiMethod("through", &.{.{ .name = "through", .signature = &.{ .{ .name = "f", .qual = .bare }, .{ .name = "flag", .qual = .bare } }, .body = .{ .ops = .{ .ops = &.{
            .{ .kind = .apply, .target = .{ .param = 0 }, .args = &.{.{ .param = 1 }} },
            .{ .callee = "width", .args = &.{.{ .local = 0 }} },
        }, .result = .{ .local = 1 } } } }});
    };
    const choice = ClosureDef{ .id = "boolean-type", .signature = &.{.{ .name = "flag", .qual = .bare }}, .body = .{ .ops = &.{.{ .callee = "choose", .args = &.{.{ .param = 0 }} }}, .result = .{ .local = 0 } } };
    const F = Closure(.{Types}, &choice, @TypeOf(.{}));
    var flag = true;
    try std.testing.expectEqual(@as(i64, 4), call(.{Types}, "through", .{ F{ .captures = .{} }, flag }));
    flag = false;
    try std.testing.expectEqual(@as(i64, 1), call(.{Types}, "through", .{ BoundWord(.{Types}, "choose", .{}){}, flag }));
    const captured = ClosureDef{ .id = "captured-boolean-type", .signature = &.{}, .captures = &.{"flag"}, .body = .{ .ops = &.{
        .{ .callee = "choose", .args = &.{.{ .param = 0 }} },
        .{ .callee = "width", .args = &.{.{ .local = 0 }} },
    }, .result = .{ .local = 1 } } };
    const C = Closure(.{Types}, &captured, struct { flag: bool });
    try std.testing.expectEqual(@as(i64, 1), apply(C{ .captures = .{ .flag = flag } }, .{}));
}

test "scoped resources release once after success or body error but not acquisition error" {
    const State = struct { trace: u32 = 0, fail_acquire: bool = false, fail_body: bool = false, value: i64 = 23 };
    const Acquire = struct {
        pub fn Ret(comptime _: type) type {
            return error{Unavailable}!*State;
        }
        pub fn run(b: anytype) Ret(@TypeOf(b)) {
            b.state.trace = b.state.trace * 10 + 1;
            if (b.state.fail_acquire) return error.Unavailable;
            return b.state;
        }
    };
    const ScopeBody = struct {
        pub fn Ret(comptime _: type) type {
            return error{BodyFailed}!i64;
        }
        pub fn run(b: anytype) Ret(@TypeOf(b)) {
            const state = b.borrow.value;
            state.trace = state.trace * 10 + 2;
            if (state.fail_body) return error.BodyFailed;
            return state.value;
        }
    };
    const FailingBody = struct {
        pub fn Ret(comptime _: type) type {
            return error{BodyFailed};
        }
        pub fn run(b: anytype) error{BodyFailed} {
            b.borrow.value.trace = b.borrow.value.trace * 10 + 2;
            return error.BodyFailed;
        }
    };
    const Release = struct {
        pub fn Ret(comptime _: type) type {
            return void;
        }
        pub fn run(b: anytype) void {
            b.borrow.value.trace = b.borrow.value.trace * 10 + 3;
        }
    };
    const M = struct {
        pub const acquire = MultiMethod("acquire", &.{.{ .name = "acquire", .signature = &.{.{ .name = "state", .qual = .bare }}, .body = .{ .ground = Acquire } }});
        pub const body = MultiMethod("body", &.{.{ .name = "body", .signature = &.{.{ .name = "borrow", .qual = .bare }}, .body = .{ .ground = ScopeBody } }});
        pub const fail = MultiMethod("fail", &.{.{ .name = "fail", .signature = &.{.{ .name = "borrow", .qual = .bare }}, .body = .{ .ground = FailingBody } }});
        pub const release = MultiMethod("release", &.{.{ .name = "release", .signature = &.{.{ .name = "borrow", .qual = .bare }}, .body = .{ .ground = Release } }});
    };
    const acquire_def = ClosureDef{ .id = "scoped.acquire", .signature = &.{}, .captures = &.{"state"}, .body = .{ .ops = &.{.{ .callee = "acquire", .args = &.{.{ .param = 0 }} }}, .result = .{ .local = 0 } } };
    const A = Closure(.{M}, &acquire_def, struct { state: *State });
    const F = BoundWord(.{M}, "body", .{});
    const R = BoundWord(.{M}, "release", .{});
    try std.testing.expect(ScopedResourceRet(F, A, R) == error{ Unavailable, BodyFailed }!i64);
    var state = State{};
    const acquire = A{ .captures = .{ .state = &state } };
    try std.testing.expectEqual(@as(i64, 23), try withScopedResource(F{}, acquire, R{}));
    try std.testing.expectEqual(@as(u32, 123), state.trace);
    state.trace = 0;
    state.fail_body = true;
    try std.testing.expectError(error.BodyFailed, withScopedResource(F{}, acquire, R{}));
    try std.testing.expectEqual(@as(u32, 123), state.trace);
    state.trace = 0;
    state.fail_acquire = true;
    try std.testing.expectError(error.Unavailable, withScopedResource(F{}, acquire, R{}));
    try std.testing.expectEqual(@as(u32, 1), state.trace);
    const Failing = BoundWord(.{M}, "fail", .{});
    try std.testing.expect(ScopedResourceRet(Failing, A, R) == error{ Unavailable, BodyFailed });
    state.trace = 0;
    state.fail_acquire = false;
    try std.testing.expectEqual(error.BodyFailed, withScopedResource(Failing{}, acquire, R{}));
    try std.testing.expectEqual(@as(u32, 123), state.trace);
}

test "scoped borrow authentication and recursive retention preserve independent pointers and outer regions" {
    const Inner = struct {};
    const Outer = struct {};
    const B = Borrowed(Inner, []const i64);
    const O = Borrowed(Outer, *i64);
    const Lookalike = struct {
        pub const Region = Inner;
        pub const Payload = []const i64;
        value: []const i64,
    };
    const Malformed = struct {
        pub const Region = 7;
        pub const Payload = i64;
    };
    const InvalidPayload = struct {
        pub const Region = Inner;
        pub const Payload = type;
        comptime value: type = i64,
    };
    try std.testing.expect(isBorrowed(B));
    try std.testing.expect(!isBorrowed(Lookalike));
    try std.testing.expect(!isBorrowed(Malformed));
    try std.testing.expect(!isBorrowed(InvalidPayload));
    try std.testing.expect(!isBorrowed(i64));
    var value: i64 = 5;
    const derived = reborrow(B{ .value = &.{ 2, 3 } }, &value);
    try std.testing.expect(@TypeOf(derived) == Borrowed(Inner, *i64));
    try std.testing.expectEqual(@as(i64, 5), derived.value.*);
    const Recursive = struct { next: ?*@This(), retained: ?*B };
    const Independent = struct { next: ?*@This(), data: []i64 };
    const Sum = union(enum) { scalar: i64, escaped: B };
    const def = ClosureDef{ .id = "retained.borrow", .signature = &.{}, .captures = &.{"view"}, .body = .{ .ops = &.{}, .result = .{ .param = 0 } } };
    const C = Closure(.{}, &def, struct { view: B });
    try std.testing.expect(comptime retainsRegion(B, Inner, &.{}));
    try std.testing.expect(comptime retainsRegion(error{Failed}!?[2]B, Inner, &.{}));
    try std.testing.expect(comptime retainsRegion(Recursive, Inner, &.{}));
    try std.testing.expect(comptime retainsRegion(Sum, Inner, &.{}));
    try std.testing.expect(comptime retainsRegion(C, Inner, &.{}));
    try std.testing.expect(comptime retainsRegion(Borrowed(Outer, B), Inner, &.{}));
    try std.testing.expect(!comptime retainsRegion(O, Inner, &.{}));
    try std.testing.expect(!comptime retainsRegion(Independent, Inner, &.{}));
    try std.testing.expect(!comptime retainsRegion([]i64, Inner, &.{}));
}

test "scoped resource can return an outer borrow and preserves an infallible result" {
    const Release = struct {
        pub fn Ret(comptime _: type) type {
            return void;
        }
        pub fn run(b: anytype) void {
            b.borrow.value.* += 1;
        }
    };
    const M = struct {
        pub const release = MultiMethod("release", &.{.{ .name = "release", .signature = &.{.{ .name = "borrow", .qual = .bare }}, .body = .{ .ground = Release } }});
    };
    const acquire_def = ClosureDef{ .id = "outer.acquire", .signature = &.{}, .captures = &.{"counter"}, .body = .{ .ops = &.{}, .result = .{ .param = 0 } } };
    const body_def = ClosureDef{ .id = "outer.body", .signature = &.{.{ .name = "borrow", .qual = .{ .pred = isAny } }}, .captures = &.{"outer"}, .body = .{ .ops = &.{}, .result = .{ .param = 1 } } };
    const Outer = Borrowed(struct {}, *i64);
    const A = Closure(.{}, &acquire_def, struct { counter: *usize });
    const F = Closure(.{}, &body_def, struct { outer: Outer });
    const R = BoundWord(.{M}, "release", .{});
    var value: i64 = 9;
    var releases: usize = 0;
    const result = withScopedResource(F{ .captures = .{ .outer = .{ .value = &value } } }, A{ .captures = .{ .counter = &releases } }, R{});
    try std.testing.expect(@TypeOf(result) == Outer);
    try std.testing.expectEqual(@as(i64, 9), result.value.*);
    try std.testing.expectEqual(@as(usize, 1), releases);
}

test "managed ownership follows stored aggregates but not borrowed addresses" {
    const NativePayload = struct { finalized: *usize };
    const Finish = struct {
        fn run(payload: NativePayload) void {
            payload.finalized.* += 1;
        }
        fn parent(_: Managed(NativePayload)) void {}
    };
    const M = Managed(NativePayload);
    const Fake = struct {
        pub const Payload = i64;
        control: *anyopaque,
    };
    try std.testing.expect(isManaged(M));
    try std.testing.expect(!isManaged(Fake));
    var finalized: usize = 0;
    var handle = try createManaged(std.testing.allocator, NativePayload{ .finalized = &finalized }, Finish.run);
    const Sum = union(enum) { owner: M, number: i64 };
    const aggregate = retain(.{ .optional = @as(?M, handle), .result = @as(error{Failed}!M, handle), .sum = Sum{ .owner = handle }, .array = [_]M{handle} });
    try std.testing.expectEqual(@as(usize, 5), handle.control.references);
    const address = retain(&handle);
    const borrowed = retain(Borrowed(struct {}, M){ .value = handle });
    release(address);
    release(borrowed);
    try std.testing.expectEqual(@as(usize, 5), handle.control.references);
    var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = 0 });
    try std.testing.expectError(error.OutOfMemory, createManaged(failing.allocator(), handle, Finish.parent));
    try std.testing.expectEqual(@as(usize, 5), handle.control.references);
    try std.testing.expectEqual(@as(usize, 0), finalized);
    release(handle);
    release(aggregate);
    try std.testing.expectEqual(@as(usize, 1), finalized);
}

test "bounded fold treats exact error-valued states as data" {
    const State = error{Data}!i64;
    const Step = struct {
        pub fn Ret(comptime _: type) type {
            return State;
        }
        pub fn run(b: anytype) State {
            return if (b.index == 1) error.Data else b.index;
        }
    };
    const M = struct {
        pub const step = MultiMethod("step", &.{.{ .name = "step", .signature = &.{
            .{ .name = "state", .qual = .{ .pred = isAny } },
            .{ .name = "index", .qual = .{ .exact = i64 } },
        }, .body = .{ .ground = Step } }});
    };
    const F = BoundWord(.{M}, "step", .{});
    const middle = tryFoldRange(F{}, 2, @as(State, 0));
    try middle.status;
    try std.testing.expectError(error.Data, middle.state);
    const final = tryFoldRange(F{}, 3, @as(State, 0));
    try final.status;
    try std.testing.expectEqual(@as(i64, 2), try final.state);
    const empty = tryFoldRange(F{}, 0, @as(State, error.Data));
    try empty.status;
    try std.testing.expectError(error.Data, empty.state);
}

test "erased finalizer capture validation follows nested owners and pointers" {
    const Borrow = Borrowed(struct {}, i64);
    const Recursive = struct { next: ?*@This(), capture: ?*Managed(Borrow) };
    try std.testing.expect(comptime containsScopedBorrow(Recursive, &.{}));
    try std.testing.expect(!comptime containsScopedBorrow(Managed([]i64), &.{}));
}

test "managed ANF results own captures and aliases and discard locals in reverse order" {
    const Payload = struct { trace: *usize, id: usize };
    const M = Managed(Payload);
    const Finish = struct {
        fn run(payload: Payload) void {
            payload.trace.* = payload.trace.* * 10 + payload.id;
        }
    };
    const New = struct {
        pub fn Ret(comptime _: type) type {
            return Owned(M);
        }
        pub fn run(b: anytype) Owned(M) {
            return owned(createManaged(std.testing.allocator, Payload{ .trace = b.trace, .id = @intCast(b.id) }, Finish.run) catch unreachable);
        }
    };
    const Alias = struct {
        pub fn Ret(comptime _: type) type {
            return M;
        }
        pub fn run(b: anytype) M {
            return b.value;
        }
    };
    const callback = ClosureDef{ .id = "managed.capture", .signature = &.{}, .captures = &.{"value"}, .body = .{ .ops = &.{}, .result = .{ .param = 0 } } };
    const Module = struct {
        pub const make = MultiMethod("make", &.{.{ .name = "make", .signature = &.{ .{ .name = "trace", .qual = .bare }, .{ .name = "id", .qual = .bare } }, .body = .{ .ground = New } }});
        pub const alias = MultiMethod("alias", &.{.{ .name = "alias", .signature = &.{.{ .name = "value", .qual = .bare }}, .body = .{ .ground = Alias } }});
        pub const capture = MultiMethod("capture", &.{.{ .name = "capture", .signature = &.{.{ .name = "trace", .qual = .bare }}, .body = .{ .ops = .{ .ops = &.{
            .{ .callee = "make", .args = &.{ .{ .param = 0 }, .{ .lit_i = 7 } } },
            .{ .kind = .pack, .args = &.{ .{ .local = 0 }, .{ .local = 0 } } },
            .{ .kind = .project, .field = "0", .args = &.{.{ .local = 1 }} },
            .{ .callee = "alias", .args = &.{.{ .local = 2 }} },
            .{ .kind = .closure, .closure = &callback, .args = &.{.{ .local = 3 }} },
        }, .result = .{ .local = 4 } } } }});
        pub const discard = MultiMethod("discard", &.{.{ .name = "discard", .signature = &.{.{ .name = "trace", .qual = .bare }}, .body = .{ .ops = .{ .ops = &.{
            .{ .callee = "make", .args = &.{ .{ .param = 0 }, .{ .lit_i = 1 } } },
            .{ .callee = "make", .args = &.{ .{ .param = 0 }, .{ .lit_i = 2 } } },
        }, .result = .{ .lit_i = 0 } } } }});
    };
    var trace: usize = 0;
    const f = call(.{Module}, "capture", .{&trace});
    try std.testing.expectEqual(@as(usize, 0), trace);
    const value = apply(f, .{});
    try std.testing.expectEqual(@as(usize, 2), value.control.references);
    release(f);
    try std.testing.expectEqual(@as(usize, 7), managedValue(value).id);
    try std.testing.expectEqual(@as(usize, 1), value.control.references);
    release(value);
    try std.testing.expectEqual(@as(usize, 7), trace);
    trace = 0;
    try std.testing.expectEqual(@as(i64, 0), call(.{Module}, "discard", .{&trace}));
    try std.testing.expectEqual(@as(usize, 21), trace);
}
