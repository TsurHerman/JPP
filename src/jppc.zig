// jppc.zig — the jpp transpiler: .jpp text -> zig data-literal modules.
//
// deliberately DUMB: file-local, context-blind, no type checking. five
// stages, each a pure function: lex -> parse -> read -> normalize ->
// print. all semantics (dispatch, contexts, specificity, collapse) live
// in src/jpp.zig and run at zig comptime inside the GENERATED files.
//
// v1 surface (scope cuts documented in README):
//   using NAME (explicit imports, optional same-name folder facades)
//   export a, b, +
//   name(params) [:: retty] = expr
//   expr: literals, idents, calls, { blocks with immutable name = expr binds }, zig{ raw ground },
//         @defineBinaryKeyword(name, precedence[, left|right|none]) declares
//         infix spelling for ordinary words; exported syntax follows using.
//         src/syntax.jpp supplies the standard syntax, not implementations.
//   params: x (bare) | x::typename (exact) | x::T where T (type var)
//         | x<:Pred (predicate qual; sugar for x::T + gate, T fresh —
//           `::` takes a TYPE, `<:` takes a PREDICATE, never swapped)
//   where T | where T == S | where T <: Pred | where Pred(T)
//     (identity, <: equivalence, predicate gate; see README §4)
//   where predicate(input) | where classifier(input) == value
//     (boolean expressions over one fixed input; comma joins qualifiers)
//   defined values constrain any signature; fresh names bind inputs.
//   ignored inputs require an annotation: x::type, ::type, <:Predicate.
//     An unused bare input, including _, is an error.
//   literals default int64 / float64 (julia-ish)

const std = @import("std");

// ---------------------------------------------------------------- tokens

const TokKind = enum { ident, int, float, str, lparen, rparen, lbrace, rbrace, comma, dcolon, subtype, eq, eqeq, semi, nl, ground, kw_using, kw_export, kw_where, kw_do, kw_bindword, directive, op, dot, ellipsis, eof };

const Tok = struct { kind: TokKind, text: []const u8, pos: usize };

const LexError = error{ UnterminatedGround, BadChar };

fn operatorChar(c: u8) bool {
    return std.mem.indexOfScalar(u8, "!$%&*+-/<=>?^|~", c) != null;
}

fn lex(src: []const u8, toks: []Tok) LexError![]Tok {
    var n: usize = 0;
    var i: usize = 0;
    while (i < src.len) {
        const c = src[i];
        if (c == ' ' or c == '\t' or c == '\r') {
            i += 1;
            continue;
        }
        if (c == '#') {
            while (i < src.len and src[i] != '\n') i += 1;
            continue;
        }
        if (c == '\n') {
            toks[n] = .{ .kind = .nl, .text = "\n", .pos = i };
            n += 1;
            i += 1;
            continue;
        }
        if (std.ascii.isAlphabetic(c) or c == '_') {
            const start = i;
            while (i < src.len and (std.ascii.isAlphanumeric(src[i]) or src[i] == '_')) i += 1;
            const word = src[start..i];
            if (std.mem.eql(u8, word, "using")) {
                toks[n] = .{ .kind = .kw_using, .text = word, .pos = start };
            } else if (std.mem.eql(u8, word, "export")) {
                toks[n] = .{ .kind = .kw_export, .text = word, .pos = start };
            } else if (std.mem.eql(u8, word, "where")) {
                toks[n] = .{ .kind = .kw_where, .text = word, .pos = start };
            } else if (std.mem.eql(u8, word, "do")) {
                toks[n] = .{ .kind = .kw_do, .text = word, .pos = start };
            } else if (std.mem.eql(u8, word, "bindword")) {
                toks[n] = .{ .kind = .kw_bindword, .text = word, .pos = start };
            } else if (std.mem.eql(u8, word, "zig") and i < src.len and src[i] == '{') {
                // ground capture: raw until balanced '}', strings skipped
                i += 1; // consume '{'
                const gstart = i;
                var depth: usize = 1;
                while (i < src.len and depth > 0) {
                    const g = src[i];
                    if (g == '"') {
                        i += 1;
                        while (i < src.len and src[i] != '"') {
                            if (src[i] == '\\') i += 1;
                            i += 1;
                        }
                    } else if (g == '{') {
                        depth += 1;
                    } else if (g == '}') {
                        depth -= 1;
                        if (depth == 0) break;
                    }
                    i += 1;
                }
                if (depth != 0) return error.UnterminatedGround;
                toks[n] = .{ .kind = .ground, .text = std.mem.trim(u8, src[gstart..i], " \t\n"), .pos = gstart };
                i += 1; // consume final '}'
            } else {
                toks[n] = .{ .kind = .ident, .text = word, .pos = start };
            }
            n += 1;
            continue;
        }
        if (std.ascii.isDigit(c)) {
            const start = i;
            while (i < src.len and std.ascii.isDigit(src[i])) i += 1;
            var isf = false;
            if (i + 1 < src.len and src[i] == '.' and std.ascii.isDigit(src[i + 1]) and (n == 0 or toks[n - 1].kind != .dot)) {
                isf = true;
                i += 1;
                while (i < src.len and std.ascii.isDigit(src[i])) i += 1;
            }
            toks[n] = .{ .kind = if (isf) .float else .int, .text = src[start..i], .pos = start };
            n += 1;
            continue;
        }
        if (c == '"') {
            const start = i;
            i += 1;
            while (i < src.len and src[i] != '"') {
                if (src[i] == '\\') i += 1;
                i += 1;
            }
            if (i >= src.len) return error.BadChar;
            toks[n] = .{ .kind = .str, .text = src[start + 1 .. i], .pos = start };
            n += 1;
            i += 1; // closing quote
            continue;
        }
        const start = i;
        // Punctuation words use maximal runs; delimiters, member access and
        // annotations remain structural. Lexing never needs imported syntax.
        if (operatorChar(c) and !(c == '<' and i + 1 < src.len and src[i + 1] == ':')) {
            i += 1;
            while (i < src.len and operatorChar(src[i])) {
                if (src[i] == '<' and i + 1 < src.len and src[i + 1] == ':') break;
                i += 1;
            }
            const word = src[start..i];
            toks[n] = .{ .kind = if (std.mem.eql(u8, word, "=")) .eq else if (std.mem.eql(u8, word, "==")) .eqeq else .op, .text = word, .pos = start };
            n += 1;
            continue;
        }
        switch (c) {
            '(' => toks[n] = .{ .kind = .lparen, .text = "(", .pos = start },
            ')' => toks[n] = .{ .kind = .rparen, .text = ")", .pos = start },
            '{' => toks[n] = .{ .kind = .lbrace, .text = "{", .pos = start },
            '}' => toks[n] = .{ .kind = .rbrace, .text = "}", .pos = start },
            ',' => toks[n] = .{ .kind = .comma, .text = ",", .pos = start },
            ';' => toks[n] = .{ .kind = .semi, .text = ";", .pos = start },
            '@' => {
                i += 1;
                while (i < src.len and (std.ascii.isAlphanumeric(src[i]) or src[i] == '_')) i += 1;
                toks[n] = .{ .kind = .directive, .text = src[start..i], .pos = start };
                n += 1;
                continue;
            },
            '.' => {
                if (i + 2 < src.len and src[i + 1] == '.' and src[i + 2] == '.') {
                    toks[n] = .{ .kind = .ellipsis, .text = "...", .pos = start };
                    i += 2;
                } else toks[n] = .{ .kind = .dot, .text = ".", .pos = start };
            },
            ':' => {
                if (i + 1 < src.len and src[i + 1] == ':') {
                    toks[n] = .{ .kind = .dcolon, .text = "::", .pos = start };
                    i += 1;
                } else return error.BadChar;
            },
            '<' => {
                if (i + 1 < src.len and src[i + 1] == ':') {
                    toks[n] = .{ .kind = .subtype, .text = "<:", .pos = start };
                    i += 1;
                } else toks[n] = .{ .kind = .op, .text = "<", .pos = start };
            },
            else => return error.BadChar,
        }
        n += 1;
        i += 1;
    }
    toks[n] = .{ .kind = .eof, .text = "", .pos = src.len };
    n += 1;
    return toks[0..n];
}

// ---------------------------------------------------------------- surface AST

const Node = union(enum) {
    lit_i: i64,
    lit_f: f64,
    lit_s: []const u8, // raw (escapes preserved verbatim, re-emitted verbatim)
    lit_b: bool,
    ident: struct { name: []const u8, source: SourceIR = .{} },
    call: struct { callee: []const u8, args: []Arg },
    apply: struct { target: *Node, args: []Arg },
    closure: *Def,
    bind_word: struct { name: []const u8, source: SourceIR },
    pack: []Arg,
    project: struct { value: *Node, field: []const u8 },
    bind: struct { name: []const u8, value: *Node },
    block: []*Node,
};

const Splat = enum { none, positional, named };
const Arg = struct { label: []const u8 = "", splat: Splat = .none, value: *Node };

// `pred` is the slot-position form `x<:Integer`. README §4: it is sugar
// for `x::T where Integer(T)` with T fresh, so it lowers to a binder
// plus a gate and needs nothing new from the machinery.
const Param = struct { name: []const u8, named: bool = false, rest: bool = false, anonymous: bool = false, ty: ?[]const u8, pred: ?[]const u8 = null, value: ?*Node = null };

const Where = struct {
    vars: []const []const u8,
    eqs: []const [2][]const u8,
    gates: []const [2][]const u8, // .{ tvar, predicate word }
    guards: []const *Node, // boolean expressions over a refined input value
};

const Def = struct {
    name: []const u8,
    params: []Param,
    ret: ?[]const u8,
    where_clause: ?Where = null,
    body: ?*Node, // null when ground
    ground: ?[:0]const u8,
    source: SourceIR = .{},
};

const SourceIR = struct { file: []const u8 = "", line: usize = 0, column: usize = 0, offset: usize = 0 };

const Associativity = enum { left, right, none };
const BinaryKeyword = struct {
    name: []const u8,
    precedence: u8,
    associativity: Associativity,
    source: SourceIR,
};

fn findBinary(keywords: []const BinaryKeyword, name: []const u8) ?BinaryKeyword {
    for (keywords) |keyword| if (std.mem.eql(u8, keyword.name, name)) return keyword;
    return null;
}

fn appendBinary(a: std.mem.Allocator, keywords: *std.ArrayList(BinaryKeyword), keyword: BinaryKeyword) !bool {
    if (findBinary(keywords.items, keyword.name)) |prior| {
        if (prior.precedence != keyword.precedence or prior.associativity != keyword.associativity) {
            std.debug.print("jppc: conflicting binary keyword '{s}': {s}:{d}:{d} declares {d}, {s}; {s}:{d}:{d} declares {d}, {s}\n", .{
                keyword.name,        prior.source.file,   prior.source.line,     prior.source.column, prior.precedence,                @tagName(prior.associativity),
                keyword.source.file, keyword.source.line, keyword.source.column, keyword.precedence,  @tagName(keyword.associativity),
            });
            return error.BinaryKeywordConflict;
        }
        return false;
    }
    try keywords.append(a, keyword);
    return true;
}

// Virtual folders can contain incompatible syntax without anybody importing
// that aggregate. Retain each distinct rule until an actual file consumes it.
fn appendBinaryInterface(a: std.mem.Allocator, keywords: *std.ArrayList(BinaryKeyword), keyword: BinaryKeyword) !bool {
    for (keywords.items) |prior| {
        if (std.mem.eql(u8, prior.name, keyword.name) and prior.precedence == keyword.precedence and prior.associativity == keyword.associativity)
            return false;
    }
    try keywords.append(a, keyword);
    return true;
}

fn validBinaryName(name: []const u8) bool {
    if (name.len == 0 or std.mem.eql(u8, name, "=")) return false;
    for ([_][]const u8{ "using", "export", "where", "do", "bindword", "zig", "true", "false", "_" }) |reserved| {
        if (std.mem.eql(u8, name, reserved)) return false;
    }
    if (std.ascii.isAlphabetic(name[0]) or name[0] == '_') {
        for (name[1..]) |c| if (!std.ascii.isAlphanumeric(c) and c != '_') return false;
    } else {
        for (name) |c| if (!operatorChar(c)) return false;
    }
    return true;
}

const Mod = struct {
    name: []const u8,
    usings: [][]const u8,
    exports: [][]const u8,
    defs: []Def,
    bindings: []Binding,
    binary_keywords: []const BinaryKeyword = &.{},
};

const Binding = struct { name: []const u8, value: ?*Node, ground: ?[:0]const u8 };

// ---------------------------------------------------------------- parser

const Parser = struct {
    toks: []Tok,
    i: usize = 0,
    a: std.mem.Allocator,
    source: []const u8 = "",
    path: []const u8 = "",
    binary_keywords: []const BinaryKeyword = &.{},

    fn location(p: *Parser, offset: usize) SourceIR {
        var line: usize = 1;
        var column: usize = 1;
        for (p.source[0..offset]) |c| {
            if (c == '\n') {
                line += 1;
                column = 1;
            } else column += 1;
        }
        return .{ .file = p.path, .line = line, .column = column, .offset = offset };
    }

    fn peek(p: *Parser) Tok {
        return p.toks[p.i];
    }
    fn next(p: *Parser) Tok {
        const t = p.toks[p.i];
        if (t.kind != .eof) p.i += 1;
        return t;
    }
    fn skipNl(p: *Parser) void {
        while (p.peek().kind == .nl or p.peek().kind == .semi) _ = p.next();
    }
    fn expect(p: *Parser, k: TokKind) !Tok {
        const t = p.next();
        if (t.kind != k) {
            std.debug.print("jppc: expected {s}, found {s} '{s}' at byte {d}\n", .{ @tagName(k), @tagName(t.kind), t.text, t.pos });
            return error.Parse;
        }
        return t;
    }

    fn node(p: *Parser, v: Node) !*Node {
        const out = try p.a.create(Node);
        out.* = v;
        return out;
    }

    fn parseUsing(p: *Parser) ![]const u8 {
        _ = try p.expect(.kw_using);
        var path = (try p.expect(.ident)).text;
        while (p.peek().kind == .dot) {
            _ = p.next();
            const seg = p.next();
            const wildcard = seg.kind == .op and std.mem.eql(u8, seg.text, "*");
            if (seg.kind != .ident and !wildcard) return error.Parse;
            path = try std.fmt.allocPrint(p.a, "{s}.{s}", .{ path, seg.text });
            if (wildcard) break;
        }
        return path;
    }

    fn parseExports(p: *Parser, exports: *std.ArrayList([]const u8)) !void {
        _ = try p.expect(.kw_export);
        while (true) {
            const t = p.next();
            if (t.kind != .ident and t.kind != .op and t.kind != .subtype and t.kind != .eqeq) return error.Parse;
            try exports.append(p.a, t.text);
            if (p.peek().kind != .comma) break;
            _ = p.next();
        }
    }

    fn parseBinaryDeclaration(p: *Parser) !BinaryKeyword {
        const directive = try p.expect(.directive);
        if (!std.mem.eql(u8, directive.text, "@defineBinaryKeyword"))
            return bindingError(error.UnknownSyntaxDirective, directive.text);
        _ = try p.expect(.lparen);
        p.skipNlOnlyNewlinesBeforeBody();
        const name = p.next();
        if ((name.kind != .ident and name.kind != .op and name.kind != .eqeq and name.kind != .str) or !validBinaryName(name.text))
            return bindingError(error.InvalidBinaryKeyword, name.text);
        _ = try p.expect(.comma);
        p.skipNlOnlyNewlinesBeforeBody();
        const prec = p.next();
        if (prec.kind != .int) return bindingError(error.BinaryKeywordPrecedence, "expected an integer from 0 through 255");
        const precedence = std.fmt.parseInt(u8, prec.text, 10) catch
            return bindingError(error.BinaryKeywordPrecedence, "expected an integer from 0 through 255");
        p.skipNlOnlyNewlinesBeforeBody();
        var associativity: Associativity = .left;
        if (p.peek().kind == .comma) {
            _ = p.next();
            p.skipNlOnlyNewlinesBeforeBody();
            const assoc = p.next();
            associativity = (if (assoc.kind == .ident) std.meta.stringToEnum(Associativity, assoc.text) else null) orelse
                return bindingError(error.BinaryKeywordAssociativity, "expected left, right, or none");
        }
        p.skipNlOnlyNewlinesBeforeBody();
        _ = try p.expect(.rparen);
        if (p.peek().kind != .nl and p.peek().kind != .semi and p.peek().kind != .eof)
            return bindingError(error.Parse, "binary declaration must end at a newline or semicolon");
        return .{ .name = name.text, .precedence = precedence, .associativity = associativity, .source = p.location(directive.pos) };
    }

    // Scan interfaces before parsing expressions. Grounds and strings are opaque
    // tokens; nesting keeps bodies out of the module interface. No calls run.
    fn parseInterface(p: *Parser, name: []const u8) !Mod {
        var usings: std.ArrayList([]const u8) = .empty;
        var exports: std.ArrayList([]const u8) = .empty;
        var keywords: std.ArrayList(BinaryKeyword) = .empty;
        var depth: usize = 0;
        var header = true;
        while (p.peek().kind != .eof) {
            switch (p.peek().kind) {
                .directive => {
                    if (depth != 0 or !header)
                        return bindingError(error.BinaryKeywordDeclarationScope, "declare binary keywords in the module header, before methods or constants");
                    _ = try appendBinary(p.a, &keywords, try p.parseBinaryDeclaration());
                },
                .kw_using => if (depth == 0) {
                    try usings.append(p.a, try p.parseUsing());
                } else {
                    _ = p.next();
                },
                .kw_export => if (depth == 0) {
                    try p.parseExports(&exports);
                } else {
                    _ = p.next();
                },
                .nl, .semi => {
                    _ = p.next();
                },
                else => {
                    header = false;
                    switch (p.next().kind) {
                        .lparen, .lbrace => depth += 1,
                        .rparen, .rbrace => if (depth > 0) {
                            depth -= 1;
                        },
                        else => {},
                    }
                },
            }
        }
        return .{ .name = name, .usings = usings.items, .exports = exports.items, .defs = &.{}, .bindings = &.{}, .binary_keywords = keywords.items };
    }

    fn parseModule(p: *Parser, name: []const u8) !Mod {
        var usings = try std.ArrayList([]const u8).initCapacity(p.a, 8);
        var exports = try std.ArrayList([]const u8).initCapacity(p.a, 16);
        var defs = try std.ArrayList(Def).initCapacity(p.a, 32);
        var bindings = try std.ArrayList(Binding).initCapacity(p.a, 8);
        p.skipNl();
        while (p.peek().kind != .eof) {
            switch (p.peek().kind) {
                .kw_using => try usings.append(p.a, try p.parseUsing()),
                .kw_export => try p.parseExports(&exports),
                .directive => {
                    _ = try p.parseBinaryDeclaration();
                },
                .ident, .op, .subtype, .eqeq => {
                    if (p.peek().kind == .ident and p.toks[p.i + 1].kind == .eq) {
                        const binding_name = p.next().text;
                        if (std.mem.eql(u8, binding_name, "_") or std.mem.eql(u8, binding_name, "true") or std.mem.eql(u8, binding_name, "false"))
                            return bindingError(error.InvalidBinding, binding_name);
                        _ = p.next();
                        p.skipNlOnlyNewlinesBeforeBody();
                        if (p.peek().kind == .ground) {
                            try bindings.append(p.a, .{ .name = binding_name, .ground = try p.a.dupeZ(u8, p.next().text), .value = null });
                        } else {
                            try bindings.append(p.a, .{ .name = binding_name, .value = try p.parseExpr(0), .ground = null });
                        }
                    } else try defs.append(p.a, try p.parseDef());
                },
                else => {
                    std.debug.print("jppc: unexpected token '{s}' at byte {d}\n", .{ p.peek().text, p.peek().pos });
                    return error.Parse;
                },
            }
            p.skipNl();
        }
        for (bindings.items, 0..) |b, i| {
            for (bindings.items[0..i]) |previous| if (std.mem.eql(u8, b.name, previous.name))
                return bindingError(error.DuplicateBinding, b.name);
            for (defs.items) |d| if (std.mem.eql(u8, b.name, d.name))
                return bindingError(error.BindingMethodCollision, b.name);
        }
        return .{ .name = name, .usings = usings.items, .exports = exports.items, .defs = defs.items, .bindings = bindings.items };
    }

    fn parseDef(p: *Parser) !Def {
        const source = p.location(p.peek().pos);
        const name = p.next().text;
        _ = try p.expect(.lparen);
        var params = try std.ArrayList(Param).initCapacity(p.a, 8);
        var named = false;
        p.skipNlOnlyNewlinesBeforeBody();
        while (p.peek().kind != .rparen) {
            if (p.peek().kind == .semi) {
                if (named) return bindingError(error.DuplicateNamedSection, ";");
                named = true;
                _ = p.next();
                p.skipNlOnlyNewlinesBeforeBody();
                if (p.peek().kind == .rparen) break;
            }
            if (p.peek().kind != .ident and p.peek().kind != .dcolon and p.peek().kind != .subtype) return error.Parse;
            const spelling = if (p.peek().kind == .ident) p.next().text else "_";
            const value = if (std.mem.eql(u8, spelling, "true") or std.mem.eql(u8, spelling, "false"))
                try p.node(.{ .lit_b = std.mem.eql(u8, spelling, "true") })
            else if (p.peek().kind == .dot)
                try p.parseMembers(try p.node(.{ .ident = .{ .name = spelling } }))
            else
                null;
            if (value != null and named) return bindingError(error.NamedValuePattern, spelling);
            const anonymous = value != null or std.mem.eql(u8, spelling, "_");
            if (named and anonymous) return bindingError(error.NamedInputNeedsName, spelling);
            const pn = if (anonymous) try std.fmt.allocPrint(p.a, "__slot{d}", .{params.items.len}) else spelling;
            var ty: ?[]const u8 = null;
            var pred: ?[]const u8 = null;
            if (p.peek().kind == .dcolon) {
                if (value != null) return bindingError(error.AnnotatedValuePattern, spelling);
                _ = p.next();
                ty = (try p.expect(.ident)).text;
            } else if (p.peek().kind == .subtype) {
                if (value != null) return bindingError(error.AnnotatedValuePattern, spelling);
                _ = p.next();
                pred = (try p.expect(.ident)).text;
            }
            const rest = p.peek().kind == .ellipsis;
            if (rest) _ = p.next();
            for (params.items) |previous| if (previous.named == named and previous.rest)
                return bindingError(error.RestMustBeLast, pn);
            try params.append(p.a, .{ .name = pn, .named = named, .rest = rest, .anonymous = anonymous, .ty = ty, .pred = pred, .value = value });
            p.skipNlOnlyNewlinesBeforeBody();
            if (p.peek().kind == .comma) {
                _ = p.next();
                p.skipNlOnlyNewlinesBeforeBody();
            } else if (p.peek().kind != .semi) break;
        }
        _ = try p.expect(.rparen);
        var ret: ?[]const u8 = null;
        if (p.peek().kind == .dcolon) {
            _ = p.next();
            ret = (try p.expect(.ident)).text;
        }
        var where_clause: ?Where = null;
        if (p.peek().kind == .kw_where) {
            _ = p.next();
            where_clause = try p.parseWhere(params.items);
        }
        _ = try p.expect(.eq);
        p.skipNlOnlyNewlinesBeforeBody();
        if (p.peek().kind == .ground) {
            const g = try p.a.dupeZ(u8, p.next().text);
            return .{ .name = name, .params = params.items, .ret = ret, .where_clause = where_clause, .body = null, .ground = g, .source = source };
        }
        const body = try p.parseExpr(0);
        return .{ .name = name, .params = params.items, .ret = ret, .where_clause = where_clause, .body = body, .ground = null, .source = source };
    }

    fn parseWhere(p: *Parser, params: []const Param) !Where {
        // Type binders retain their existing meaning. Expressions over named
        // value inputs are guards, normalized just like ordinary method bodies.
        var vars = try std.ArrayList([]const u8).initCapacity(p.a, 4);
        var eqs = try std.ArrayList([2][]const u8).initCapacity(p.a, 4);
        var gates = try std.ArrayList([2][]const u8).initCapacity(p.a, 4);
        var guards = try std.ArrayList(*Node).initCapacity(p.a, 4);
        while (true) {
            p.skipNlOnlyNewlinesBeforeBody();
            if (p.peek().kind == .ident and p.toks[p.i + 1].kind == .subtype) {
                const name = p.next().text;
                _ = p.next();
                const pred = (try p.expect(.ident)).text;
                try addWhereVar(&vars, p.a, name);
                try gates.append(p.a, .{ name, pred });
            } else {
                const expr = try p.parseExpr(0);
                if (expr.* == .ident and !isValueInput(params, expr.ident.name)) {
                    try addWhereVar(&vars, p.a, expr.ident.name);
                } else if (expr.* == .call and expr.call.args.len == 1 and
                    expr.call.args[0].label.len == 0 and expr.call.args[0].splat == .none and
                    expr.call.args[0].value.* == .ident and
                    !isValueInput(params, expr.call.args[0].value.ident.name))
                {
                    const name = expr.call.args[0].value.ident.name;
                    try addWhereVar(&vars, p.a, name);
                    try gates.append(p.a, .{ name, expr.call.callee });
                } else if (expr.* == .call and std.mem.eql(u8, expr.call.callee, "==") and
                    expr.call.args.len == 2 and expr.call.args[0].value.* == .ident and
                    expr.call.args[1].value.* == .ident and
                    expr.call.args[0].label.len == 0 and expr.call.args[0].splat == .none and
                    expr.call.args[1].label.len == 0 and expr.call.args[1].splat == .none and
                    !isValueInput(params, expr.call.args[0].value.ident.name) and
                    !isValueInput(params, expr.call.args[1].value.ident.name))
                {
                    const lhs = expr.call.args[0].value.ident.name;
                    const rhs = expr.call.args[1].value.ident.name;
                    try addWhereVar(&vars, p.a, lhs);
                    try addWhereVar(&vars, p.a, rhs);
                    try eqs.append(p.a, .{ lhs, rhs });
                } else {
                    try guards.append(p.a, expr);
                }
            }
            if (p.peek().kind == .comma) {
                _ = p.next();
                continue;
            }
            break;
        }
        p.skipNlOnlyNewlinesBeforeBody();
        return .{ .vars = vars.items, .eqs = eqs.items, .gates = gates.items, .guards = guards.items };
    }

    fn skipNlOnlyNewlinesBeforeBody(p: *Parser) void {
        while (p.peek().kind == .nl) _ = p.next();
    }

    fn checkAssociativity(previous: ?BinaryKeyword, keyword: BinaryKeyword) !void {
        if (previous) |prior| {
            if (prior.precedence == keyword.precedence and
                (prior.associativity == .none or keyword.associativity == .none or prior.associativity != keyword.associativity))
            {
                std.debug.print("jppc: parenthesize binary words '{s}' and '{s}' at precedence {d}\n", .{ prior.name, keyword.name, keyword.precedence });
                return error.BinaryKeywordNeedsParentheses;
            }
        }
    }

    fn parseExpr(p: *Parser, min_prec: u16) anyerror!*Node {
        return p.parseBinaryExpr(min_prec, null);
    }

    fn parseBinaryExpr(p: *Parser, min_prec: u16, parent: ?BinaryKeyword) anyerror!*Node {
        var lhs = try p.parsePostfix();
        var previous: ?BinaryKeyword = null;
        while (p.peek().kind == .op or p.peek().kind == .eqeq or p.peek().kind == .ident) {
            const keyword = findBinary(p.binary_keywords, p.peek().text) orelse
                return bindingError(error.UndeclaredBinaryKeyword, p.peek().text);
            if (keyword.precedence < min_prec) break;
            try checkAssociativity(parent, keyword);
            try checkAssociativity(previous, keyword);
            _ = p.next();
            const next_min: u16 = @as(u16, keyword.precedence) + @intFromBool(keyword.associativity != .right);
            const rhs = try p.parseBinaryExpr(next_min, keyword);
            const args = try p.a.alloc(Arg, 2);
            args[0] = .{ .value = lhs };
            args[1] = .{ .value = rhs };
            lhs = try p.node(.{ .call = .{ .callee = keyword.name, .args = args } });
            previous = keyword;
        }
        return lhs;
    }

    fn parsePostfix(p: *Parser) anyerror!*Node {
        var value = try p.parsePrimary();
        while (true) {
            if (p.peek().kind == .dot) {
                value = try p.parseMembers(value);
            } else if (p.peek().kind == .lparen) {
                _ = p.next();
                const entries = try p.parseEntries();
                value = try p.node(.{ .apply = .{ .target = value, .args = entries.args } });
            } else if (p.peek().kind == .kw_do) {
                const closure = try p.parseDo();
                const old = switch (value.*) {
                    .call => |c| c.args,
                    .apply => |c| c.args,
                    else => return bindingError(error.DoNeedsCall, "do must follow a call"),
                };
                const args = try p.a.alloc(Arg, old.len + 1);
                args[0] = .{ .value = closure };
                @memcpy(args[1..], old);
                switch (value.*) {
                    .call => |*c| c.args = args,
                    .apply => |*c| c.args = args,
                    else => unreachable,
                }
            } else break;
        }
        return value;
    }

    fn parseDo(p: *Parser) anyerror!*Node {
        const source = p.location((try p.expect(.kw_do)).pos);
        var params = try std.ArrayList(Param).initCapacity(p.a, 4);
        var named = false;
        p.skipNlOnlyNewlinesBeforeBody();
        while (p.peek().kind != .lbrace and p.peek().kind != .kw_where) {
            if (p.peek().kind == .lparen)
                return bindingError(error.DoParametersNeedNames, "write do x, y { ... }");
            if (p.peek().kind == .semi) {
                if (named) return bindingError(error.DuplicateNamedSection, ";");
                named = true;
                _ = p.next();
                p.skipNlOnlyNewlinesBeforeBody();
                if (p.peek().kind == .lbrace) break;
            }
            if (p.peek().kind != .ident and p.peek().kind != .dcolon and p.peek().kind != .subtype)
                return bindingError(error.DoParametersNeedNames, p.peek().text);
            const spelling = if (p.peek().kind == .ident) p.next().text else "_";
            const value = if (std.mem.eql(u8, spelling, "true") or std.mem.eql(u8, spelling, "false"))
                try p.node(.{ .lit_b = std.mem.eql(u8, spelling, "true") })
            else
                null;
            if (value != null and named) return bindingError(error.NamedValuePattern, spelling);
            const anonymous = value != null or std.mem.eql(u8, spelling, "_");
            if (named and anonymous) return bindingError(error.NamedInputNeedsName, spelling);
            const name = if (anonymous) try std.fmt.allocPrint(p.a, "__slot{d}", .{params.items.len}) else spelling;
            for (params.items) |previous| {
                if (previous.named == named and previous.rest) return bindingError(error.RestMustBeLast, name);
            }
            var ty: ?[]const u8 = null;
            var pred: ?[]const u8 = null;
            if (p.peek().kind == .dcolon) {
                if (value != null) return bindingError(error.AnnotatedValuePattern, spelling);
                _ = p.next();
                ty = (try p.expect(.ident)).text;
            } else if (p.peek().kind == .subtype) {
                if (value != null) return bindingError(error.AnnotatedValuePattern, spelling);
                _ = p.next();
                pred = (try p.expect(.ident)).text;
            }
            const rest = p.peek().kind == .ellipsis;
            if (rest) _ = p.next();
            try params.append(p.a, .{ .name = name, .named = named, .rest = rest, .anonymous = anonymous, .ty = ty, .pred = pred, .value = value });
            p.skipNlOnlyNewlinesBeforeBody();
            if (p.peek().kind == .comma) {
                _ = p.next();
                p.skipNlOnlyNewlinesBeforeBody();
            } else if (p.peek().kind != .semi) break;
        }
        var where_clause: ?Where = null;
        if (p.peek().kind == .kw_where) {
            _ = p.next();
            where_clause = try p.parseWhere(params.items);
            if (where_clause.?.guards.len != 0)
                return bindingError(error.DoValueGuardsNotSupported, "callback where clauses currently bind types and predicates");
        }
        if (p.peek().kind != .lbrace) _ = try p.expect(.lbrace);
        const body = try p.parsePrimary();
        const def = try p.a.create(Def);
        def.* = .{ .name = try std.fmt.allocPrint(p.a, "do@{d}", .{source.offset}), .params = params.items, .ret = null, .where_clause = where_clause, .body = body, .ground = null, .source = source };
        return p.node(.{ .closure = def });
    }

    fn parseMembers(p: *Parser, root: *Node) anyerror!*Node {
        var value = root;
        while (p.peek().kind == .dot) {
            _ = p.next();
            const field = p.next();
            if (field.kind != .ident and field.kind != .int) return bindingError(error.InvalidProjection, field.text);
            const name = if (field.kind == .int)
                try std.fmt.allocPrint(p.a, "{d}", .{std.fmt.parseInt(usize, field.text, 10) catch return error.Parse})
            else
                field.text;
            value = try p.node(.{ .project = .{ .value = value, .field = name } });
        }
        return value;
    }

    // The same two-section grammar builds call packs and tuple/record values.
    // The opening parenthesis was consumed by the caller.
    fn parseEntries(p: *Parser) anyerror!struct { args: []Arg, is_pack: bool } {
        var args = try std.ArrayList(Arg).initCapacity(p.a, 8);
        var named = false;
        var separated = false;
        p.skipNlOnlyNewlinesBeforeBody();
        while (p.peek().kind != .rparen) {
            if (p.peek().kind == .semi) {
                if (named) return bindingError(error.DuplicateNamedSection, ";");
                named = true;
                separated = true;
                _ = p.next();
                p.skipNlOnlyNewlinesBeforeBody();
                if (p.peek().kind == .rparen) break;
            }
            var label: []const u8 = "";
            const labelled = named and p.peek().kind == .ident and p.toks[p.i + 1].kind == .eq;
            if (labelled) {
                label = p.next().text;
                _ = p.next();
                for (args.items) |arg| if (std.mem.eql(u8, label, arg.label)) return bindingError(error.DuplicateNamedArgument, label);
                p.skipNlOnlyNewlinesBeforeBody();
            }
            const value = try p.parseExpr(0);
            var splat: Splat = .none;
            if (p.peek().kind == .ellipsis) {
                if (labelled) return bindingError(error.LabelledSplat, label);
                _ = p.next();
                splat = if (named) .named else .positional;
                separated = true;
            } else if (named and !labelled) {
                _ = try p.expect(.eq);
            }
            try args.append(p.a, .{ .label = label, .splat = splat, .value = value });
            p.skipNlOnlyNewlinesBeforeBody();
            if (p.peek().kind == .comma) {
                separated = true;
                _ = p.next();
                p.skipNlOnlyNewlinesBeforeBody();
            } else if (p.peek().kind != .semi) break;
        }
        _ = try p.expect(.rparen);
        return .{ .args = args.items, .is_pack = separated or args.items.len != 1 };
    }

    fn parsePrimary(p: *Parser) anyerror!*Node {
        const t = p.peek();
        switch (t.kind) {
            .kw_bindword => {
                _ = p.next();
                _ = try p.expect(.lparen);
                const name = p.next();
                if (name.kind != .ident and name.kind != .op and name.kind != .eqeq and name.kind != .subtype)
                    return bindingError(error.BindwordNeedsWord, name.text);
                _ = try p.expect(.rparen);
                return p.node(.{ .bind_word = .{ .name = name.text, .source = p.location(t.pos) } });
            },
            .int => {
                _ = p.next();
                return p.node(.{ .lit_i = std.fmt.parseInt(i64, t.text, 10) catch return error.Parse });
            },
            .float => {
                _ = p.next();
                return p.node(.{ .lit_f = std.fmt.parseFloat(f64, t.text) catch return error.Parse });
            },
            .str => {
                _ = p.next();
                return p.node(.{ .lit_s = t.text });
            },
            .ident, .op, .subtype, .eqeq => {
                if (std.mem.eql(u8, t.text, "true") or std.mem.eql(u8, t.text, "false")) {
                    _ = p.next();
                    return p.node(.{ .lit_b = std.mem.eql(u8, t.text, "true") });
                }
                _ = p.next();
                if (p.peek().kind == .lparen) {
                    _ = p.next();
                    const entries = try p.parseEntries();
                    return p.node(.{ .call = .{ .callee = t.text, .args = entries.args } });
                }
                return p.node(.{ .ident = .{ .name = t.text, .source = p.location(t.pos) } });
            },
            .lparen => {
                _ = p.next();
                const entries = try p.parseEntries();
                if (!entries.is_pack) return entries.args[0].value;
                return p.node(.{ .pack = entries.args });
            },
            .lbrace => {
                _ = p.next();
                var items = try std.ArrayList(*Node).initCapacity(p.a, 16);
                p.skipNl();
                while (p.peek().kind != .rbrace) {
                    if (p.peek().kind == .ident and p.toks[p.i + 1].kind == .eq) {
                        const name = p.next().text;
                        _ = p.next();
                        p.skipNlOnlyNewlinesBeforeBody();
                        try items.append(p.a, try p.node(.{ .bind = .{ .name = name, .value = try p.parseExpr(0) } }));
                    } else {
                        try items.append(p.a, try p.parseExpr(0));
                    }
                    if (p.peek().kind != .rbrace and p.peek().kind != .nl and p.peek().kind != .semi)
                        _ = try p.expect(.nl);
                    p.skipNl();
                }
                _ = try p.expect(.rbrace);
                return p.node(.{ .block = items.items });
            },
            else => {
                std.debug.print("jppc: unexpected '{s}' at byte {d}\n", .{ t.text, t.pos });
                return error.Parse;
            },
        }
    }
};

fn addWhereVar(vars: *std.ArrayList([]const u8), a: std.mem.Allocator, name: []const u8) !void {
    for (vars.items) |v| {
        if (std.mem.eql(u8, v, name)) return;
    }
    try vars.append(a, name);
}

fn isValueInput(params: []const Param, name: []const u8) bool {
    for (params) |param| {
        if (!std.mem.eql(u8, param.name, name)) continue;
        return param.ty == null or !std.mem.eql(u8, param.ty.?, "type");
    }
    return false;
}

fn isTVar(d: Def, name: []const u8) bool {
    const w = d.where_clause orelse return false;
    for (w.vars) |v| {
        if (std.mem.eql(u8, v, name)) return true;
    }
    return false;
}

// ---------------------------------------------------------------- normalizer (ANF)

const VR = union(enum) { bound_type: []const u8, param_type: usize, name: []const u8, param: usize, local: usize, lit_i: i64, lit_f: f64, lit_s: []const u8, lit_b: bool };
const OpIR = struct { kind: enum { call, pack, project, closure, apply, bind_word, word_value } = .call, callee: []const u8 = "", args: []VR, labels: []const []const u8 = &.{}, splats: []const Splat = &.{}, field: []const u8 = "", target: ?VR = null, closure: ?*ClosureIR = null, source: SourceIR = .{} };
const FlatIR = struct { ops: []OpIR, result: VR };
const ClosureIR = struct { def: Def, captures: []const []const u8, flat: FlatIR };
const GuardIR = struct { input: []const u8, predicate: ?[]const u8, flat: FlatIR };
const Local = struct { name: []const u8, value: VR };

fn bindingError(kind: anyerror, name: []const u8) anyerror {
    std.debug.print("jppc: {s} '{s}'\n", .{ @errorName(kind), name });
    return kind;
}

fn hasBinding(n: *Node, name: []const u8) bool {
    return switch (n.*) {
        .bind => |b| std.mem.eql(u8, b.name, name) or hasBinding(b.value, name),
        .block => |items| blk: {
            for (items) |item| if (hasBinding(item, name)) break :blk true;
            break :blk false;
        },
        .call => |c| hasBindingEntries(c.args, name),
        .apply => |c| hasBinding(c.target, name) or hasBindingEntries(c.args, name),
        .closure => false, // a callable starts a new lexical binding scope
        .pack => |args| hasBindingEntries(args, name),
        .project => |proj| hasBinding(proj.value, name),
        else => false,
    };
}

fn hasBindingEntries(args: []Arg, name: []const u8) bool {
    for (args) |arg| if (hasBinding(arg.value, name)) return true;
    return false;
}

fn flattenEntries(a: std.mem.Allocator, entries: []Arg, def: Def, ops: *std.ArrayList(OpIR), locals: *std.ArrayList(Local), op: OpIR) !VR {
    var result = op;
    result.args = try a.alloc(VR, entries.len);
    const labels = try a.alloc([]const u8, entries.len);
    const splats = try a.alloc(Splat, entries.len);
    // A trailing do block is constructed after the written call arguments,
    // while its value occupies argument one in the resulting pack.
    const trailing_do = entries.len != 0 and entries[0].value.* == .closure;
    for (entries, 0..) |arg, i| {
        if (!trailing_do or i != 0) result.args[i] = try flattenNode(a, arg.value, def, ops, locals);
        labels[i] = arg.label;
        splats[i] = arg.splat;
    }
    if (trailing_do) result.args[0] = try flattenNode(a, entries[0].value, def, ops, locals);
    result.labels = labels;
    result.splats = splats;
    try ops.append(a, result);
    return .{ .local = ops.items.len - 1 };
}

fn closureUses(d: Def, name: []const u8) bool {
    for (d.params) |param| if (std.mem.eql(u8, param.name, name)) return false;
    if (isTVar(d, name) or hasBinding(d.body.?, name)) return false;
    return nodeUses(d.body.?, name);
}

fn appendCapture(a: std.mem.Allocator, names: *std.ArrayList([]const u8), values: *std.ArrayList(VR), params: *std.ArrayList(Param), name: []const u8, value: VR) !void {
    for (names.items) |old| if (std.mem.eql(u8, old, name)) return;
    try names.append(a, name);
    try values.append(a, value);
    try params.append(a, .{ .name = name, .ty = null });
}

fn checkClosureForwards(n: *Node, inner: Def, outer: Def, locals: []const Local) anyerror!void {
    switch (n.*) {
        .bind => |b| {
            if (!std.mem.eql(u8, b.name, "_") and closureUses(inner, b.name)) {
                const available = blk: {
                    for (locals) |local| if (std.mem.eql(u8, local.name, b.name)) break :blk true;
                    for (outer.params) |param| if (std.mem.eql(u8, param.name, b.name)) break :blk true;
                    break :blk false;
                };
                if (!available) return bindingError(error.ForwardBinding, b.name);
            }
            try checkClosureForwards(b.value, inner, outer, locals);
        },
        .block => |items| for (items) |item| try checkClosureForwards(item, inner, outer, locals),
        .call => |c| for (c.args) |arg| try checkClosureForwards(arg.value, inner, outer, locals),
        .apply => |c| {
            try checkClosureForwards(c.target, inner, outer, locals);
            for (c.args) |arg| try checkClosureForwards(arg.value, inner, outer, locals);
        },
        .pack => |args| for (args) |arg| try checkClosureForwards(arg.value, inner, outer, locals),
        .project => |p| try checkClosureForwards(p.value, inner, outer, locals),
        else => {},
    }
}

fn flattenClosure(a: std.mem.Allocator, inner: Def, outer: Def, ops: *std.ArrayList(OpIR), locals: *std.ArrayList(Local)) !VR {
    var names = try std.ArrayList([]const u8).initCapacity(a, 8);
    var values = try std.ArrayList(VR).initCapacity(a, 8);
    var params = try std.ArrayList(Param).initCapacity(a, inner.params.len + 8);
    try params.appendSlice(a, inner.params);
    try checkClosureForwards(outer.body.?, inner, outer, locals.items);
    for (locals.items) |local| if (closureUses(inner, local.name))
        try appendCapture(a, &names, &values, &params, local.name, local.value);
    for (outer.params, 0..) |param, i| if (closureUses(inner, param.name))
        try appendCapture(a, &names, &values, &params, param.name, .{ .param = i });
    if (outer.where_clause) |w| for (w.vars) |name| if (closureUses(inner, name))
        try appendCapture(a, &names, &values, &params, name, .{ .bound_type = name });
    var body_def = inner;
    body_def.params = params.items;
    const closure = try a.create(ClosureIR);
    closure.* = .{ .def = inner, .captures = names.items, .flat = try flatten(a, body_def) };
    try ops.append(a, .{ .kind = .closure, .args = values.items, .closure = closure });
    return .{ .local = ops.items.len - 1 };
}

fn flatten(a: std.mem.Allocator, def: Def) !FlatIR {
    var ops = try std.ArrayList(OpIR).initCapacity(a, 32);
    var locals = try std.ArrayList(Local).initCapacity(a, 16);
    const result = try flattenNode(a, def.body.?, def, &ops, &locals);
    return .{ .ops = ops.items, .result = result };
}

fn guardRef(r: VR, def: Def, input: usize) !VR {
    return switch (r) {
        .param => |i| if (i == input) .{ .param = 0 } else bindingError(error.ValueGuardNeedsOneInput, def.name),
        .bound_type => |name| if (def.params[input].ty != null and std.mem.eql(u8, def.params[input].ty.?, name))
            .{ .param_type = 0 }
        else
            bindingError(error.ValueGuardNeedsOneInput, name),
        else => r,
    };
}

fn flattenGuards(a: std.mem.Allocator, def: Def) ![]GuardIR {
    const where = def.where_clause orelse return &.{};
    const guards = try a.alloc(GuardIR, where.guards.len);
    for (where.guards, 0..) |expr, gi| {
        var input: ?usize = null;
        for (def.params, 0..) |param, i| {
            if (!nodeUses(expr, param.name)) continue;
            if (input != null) return bindingError(error.ValueGuardNeedsOneInput, def.name);
            if (param.rest) return bindingError(error.ValueGuardNeedsFixedInput, param.name);
            input = i;
        }
        const index = input orelse return bindingError(error.ValueGuardNeedsOneInput, def.name);
        var guard_def = def;
        guard_def.body = expr;
        guard_def.ground = null;
        var flat = try flatten(a, guard_def);
        for (flat.ops) |*op| {
            for (op.args) |*arg| arg.* = try guardRef(arg.*, def, index);
            if (op.target) |target| op.target = try guardRef(target, def, index);
        }
        flat.result = try guardRef(flat.result, def, index);
        const predicate: ?[]const u8 = if (expr.* == .call and expr.call.args.len == 1 and
            expr.call.args[0].label.len == 0 and expr.call.args[0].splat == .none and
            expr.call.args[0].value.* == .ident and
            std.mem.eql(u8, expr.call.args[0].value.ident.name, def.params[index].name)) expr.call.callee else null;
        guards[gi] = .{ .input = def.params[index].name, .predicate = predicate, .flat = flat };
    }
    return guards;
}

fn flattenNode(a: std.mem.Allocator, n: *Node, def: Def, ops: *std.ArrayList(OpIR), locals: *std.ArrayList(Local)) anyerror!VR {
    switch (n.*) {
        .lit_i => |v| return .{ .lit_i = v },
        .lit_f => |v| return .{ .lit_f = v },
        .lit_s => |v| return .{ .lit_s = v },
        .lit_b => |v| return .{ .lit_b = v },
        .ident => |ident| {
            const name = ident.name;
            for (locals.items) |local| if (std.mem.eql(u8, local.name, name)) return local.value;
            for (def.params, 0..) |p, i| {
                if (std.mem.eql(u8, p.name, name)) return .{ .param = i };
            }
            if (isTVar(def, name)) {
                return .{ .bound_type = name };
            }
            if (hasBinding(def.body.?, name)) return bindingError(error.ForwardBinding, name);
            try ops.append(a, .{ .kind = .word_value, .callee = name, .target = .{ .name = name }, .args = &.{}, .source = ident.source });
            return .{ .local = ops.items.len - 1 };
        },
        .call => |c| {
            var target: ?VR = null;
            for (locals.items) |local| if (std.mem.eql(u8, local.name, c.callee)) {
                target = local.value;
                break;
            };
            if (target == null) for (def.params, 0..) |prm, i| if (std.mem.eql(u8, prm.name, c.callee)) {
                target = .{ .param = i };
                break;
            };
            if (target == null and isTVar(def, c.callee)) target = .{ .bound_type = c.callee };
            if (target) |ref| return flattenEntries(a, c.args, def, ops, locals, .{ .kind = .apply, .target = ref, .args = &.{} });
            if (hasBinding(def.body.?, c.callee)) return bindingError(error.ForwardBinding, c.callee);
            return flattenEntries(a, c.args, def, ops, locals, .{ .callee = c.callee, .args = &.{} });
        },
        .apply => |c| {
            const target = try flattenNode(a, c.target, def, ops, locals);
            return flattenEntries(a, c.args, def, ops, locals, .{ .kind = .apply, .target = target, .args = &.{} });
        },
        .closure => |d| return flattenClosure(a, d.*, def, ops, locals),
        .bind_word => |word| {
            for (locals.items) |local| if (std.mem.eql(u8, local.name, word.name))
                return bindingError(error.BindwordNeedsWord, word.name);
            for (def.params) |param| if (std.mem.eql(u8, param.name, word.name))
                return bindingError(error.BindwordNeedsWord, word.name);
            if (isTVar(def, word.name)) return bindingError(error.BindwordNeedsWord, word.name);
            if (hasBinding(def.body.?, word.name)) return bindingError(error.BindwordNeedsWord, word.name);
            try ops.append(a, .{ .kind = .bind_word, .callee = word.name, .args = &.{}, .source = word.source });
            return .{ .local = ops.items.len - 1 };
        },
        .pack => |entries| return flattenEntries(a, entries, def, ops, locals, .{ .kind = .pack, .args = &.{} }),
        .project => |proj| {
            const args = try a.alloc(VR, 1);
            args[0] = try flattenNode(a, proj.value, def, ops, locals);
            try ops.append(a, .{ .kind = .project, .args = args, .field = proj.field });
            return .{ .local = ops.items.len - 1 };
        },
        .block => |items| {
            var last: ?VR = null;
            for (items) |item| last = try flattenNode(a, item, def, ops, locals);
            return last orelse error.Normalize;
        },
        .bind => |b| {
            if (std.mem.eql(u8, b.name, "true") or std.mem.eql(u8, b.name, "false"))
                return bindingError(error.InvalidBinding, b.name);
            for (def.params) |p| if (std.mem.eql(u8, p.name, b.name))
                return bindingError(error.DuplicateBinding, b.name);
            if (isTVar(def, b.name)) return bindingError(error.DuplicateBinding, b.name);
            for (locals.items) |local| if (std.mem.eql(u8, local.name, b.name))
                return bindingError(error.DuplicateBinding, b.name);
            const value = try flattenNode(a, b.value, def, ops, locals);
            // Nested blocks share the method's sequential binding environment.
            for (locals.items) |local| if (std.mem.eql(u8, local.name, b.name))
                return bindingError(error.DuplicateBinding, b.name);
            if (!std.mem.eql(u8, b.name, "_")) try locals.append(a, .{ .name = b.name, .value = value });
            return value;
        },
    }
}

// ---------------------------------------------------------------- emitter

const Out = struct {
    buf: []u8,
    len: usize = 0,
    fn add(o: *Out, comptime fmt: []const u8, args: anytype) void {
        const w = std.fmt.bufPrint(o.buf[o.len..], fmt, args) catch @panic("emit buffer full");
        o.len += w.len;
    }
    fn text(o: *Out) []const u8 {
        return o.buf[0..o.len];
    }
};

fn emitFloat(o: *Out, v: f64) void {
    const start = o.len;
    o.add("{d}", .{v});
    // ensure a valid zig float literal (2.0 not 2)
    const s = o.buf[start..o.len];
    if (std.mem.indexOfScalar(u8, s, '.') == null and std.mem.indexOfScalar(u8, s, 'e') == null)
        o.add(".0", .{});
}

fn emitVR(o: *Out, r: VR) void {
    switch (r) {
        .bound_type => |name| o.add(".{{ .bound_type = \"{s}\" }}", .{name}),
        .param_type => |p| o.add(".{{ .param_type = {d} }}", .{p}),
        .name => |n| o.add(".{{ .constant = jpp.requireConstant(STATIC, \"{s}\") }}", .{n}),
        .param => |p| o.add(".{{ .param = {d} }}", .{p}),
        .local => |l| o.add(".{{ .local = {d} }}", .{l}),
        .lit_i => |v| o.add(".{{ .lit_i = {d} }}", .{v}),
        .lit_f => |v| {
            o.add(".{{ .lit_f = ", .{});
            emitFloat(o, v);
            o.add(" }}", .{});
        },
        .lit_s => |v| o.add(".{{ .lit_s = \"{s}\" }}", .{v}),
        .lit_b => |v| o.add(".{{ .lit_b = {} }}", .{v}),
    }
}

// Private references are bound file-locally to an unspellable internal key.
// They neither fuse with caller words nor leak through accumulated context.
fn localWord(a: std.mem.Allocator, m: Mod, name: []const u8) ![]const u8 {
    if (std.mem.eql(u8, name, "main")) return name;
    for (m.exports) |x| if (std.mem.eql(u8, x, name)) return name;
    for (m.defs) |d| if (std.mem.eql(u8, d.name, name))
        return std.fmt.allocPrint(a, "{s}#{s}", .{ m.name, name });
    for (m.bindings) |b| if (std.mem.eql(u8, b.name, name))
        return std.fmt.allocPrint(a, "{s}#{s}", .{ m.name, name });
    return name;
}

// Static declarations initially admit values and member paths, plus explicit
// native grounds. Ordinary calls need a separate staging/context contract.
fn emitStaticExpr(o: *Out, n: *Node) anyerror!void {
    switch (n.*) {
        .ident => |ident| o.add("jpp.requireValue(STATIC, \"{s}\")", .{ident.name}),
        .project => |proj| {
            o.add("jpp.memberValue(", .{});
            try emitStaticExpr(o, proj.value);
            o.add(", \"{s}\")", .{proj.field});
        },
        .lit_i => |v| o.add("@as(i64, {d})", .{v}),
        .lit_f => |v| {
            o.add("@as(f64, ", .{});
            emitFloat(o, v);
            o.add(")", .{});
        },
        .lit_s => |v| o.add("@as([]const u8, \"{s}\")", .{v}),
        .lit_b => |v| o.add("{}", .{v}),
        else => return bindingError(error.StaticExpressionNotSupported, "use a value, member path, or explicit module ground"),
    }
}

fn emitSource(o: *Out, source: SourceIR) void {
    o.add(".{{ .file = \"{f}\", .line = {d}, .column = {d}, .offset = {d} }}", .{ std.zig.fmtString(source.file), source.line, source.column, source.offset });
}

fn emitClosure(o: *Out, a: std.mem.Allocator, m: Mod, closure: ClosureIR) anyerror!void {
    const d = closure.def;
    o.add("&jpp.ClosureDef{{ .id = \"{s}:{s}\", .home = this_module, .source = ", .{ m.name, d.name });
    emitSource(o, d.source);
    o.add(", .signature = &.{{", .{});
    for (d.params) |param| {
        o.add(".{{ .name = \"{s}\", .section = .{s}, .rest = {}, .elementwise = {}, .qual = ", .{ param.name, if (param.named) "named" else "positional", param.rest, param.rest and param.pred != null });
        if (param.value) |value| {
            o.add("jpp.valueQual(", .{});
            try emitStaticExpr(o, value);
            o.add(") }},", .{});
            continue;
        }
        o.add("jpp.declarationQual(STATIC, ", .{});
        if (param.anonymous) o.add("null, ", .{}) else o.add("\"{s}\", ", .{param.name});
        if (param.pred != null) {
            o.add(".{{ .tvar = \"{s}\" }}", .{param.name});
        } else if (param.ty) |ty| {
            if (isTVar(d, ty)) o.add(".{{ .tvar = \"{s}\" }}", .{ty}) else o.add(".{{ .exact = jpp.requireType(STATIC, \"{s}\") }}", .{ty});
        } else o.add(".bare", .{});
        o.add(", {}) }},", .{!param.anonymous and paramUsed(d, param.name)});
    }
    o.add(" }}, .gates = &.{{", .{});
    for (d.params) |param| if (param.pred) |pred|
        o.add(".{{ .tvar = \"{s}\", .word = \"{s}\" }},", .{ param.name, try localWord(a, m, pred) });
    if (d.where_clause) |w| for (w.gates) |gate|
        o.add(".{{ .tvar = \"{s}\", .word = \"{s}\" }},", .{ gate[0], try localWord(a, m, gate[1]) });
    o.add(" }}, .variables = &.{{", .{});
    if (d.where_clause) |w| for (w.vars) |name| o.add("\"{s}\",", .{name});
    o.add(" }}, .eqs = &.{{", .{});
    if (d.where_clause) |w| for (w.eqs) |eq|
        o.add(".{{ .a = \"{s}\", .b = \"{s}\" }},", .{ eq[0], eq[1] });
    o.add(" }}, .captures = &.{{", .{});
    for (closure.captures) |name| o.add("\"{s}\",", .{name});
    o.add(" }}, .body = ", .{});
    try emitFlat(o, a, m, closure.flat);
    o.add(" }}", .{});
}

fn emitRequirements(o: *Out, flat: FlatIR) void {
    for (flat.ops) |op| {
        if (op.kind == .call or op.kind == .bind_word) o.add("\"{s}\",", .{op.callee});
        if (op.closure) |closure| {
            for (closure.def.params) |param| if (param.pred) |pred| o.add("\"{s}\",", .{pred});
            if (closure.def.where_clause) |w| for (w.gates) |gate| o.add("\"{s}\",", .{gate[1]});
            emitRequirements(o, closure.flat);
        }
    }
}

fn emitFlat(o: *Out, a: std.mem.Allocator, m: Mod, flat: FlatIR) anyerror!void {
    o.add(".{{ .ops = &.{{\n", .{});
    for (flat.ops) |op| {
        o.add("        .{{ .kind = .{s}, .callee = \"{s}\", .field = \"{s}\", .labels = &.{{", .{
            @tagName(op.kind), if (op.kind == .call or op.kind == .bind_word or op.kind == .word_value) try localWord(a, m, op.callee) else "", op.field,
        });
        for (op.labels) |label| o.add("\"{s}\",", .{label});
        o.add(" }}, .splats = &.{{", .{});
        for (op.splats) |splat| o.add(".{s},", .{@tagName(splat)});
        o.add(" }}, .args = &.{{ ", .{});
        for (op.args, 0..) |r, i| {
            if (i > 0) o.add(", ", .{});
            emitVR(o, r);
        }
        o.add(" }}", .{});
        if (op.target) |target| {
            o.add(", .target = ", .{});
            emitVR(o, target);
        }
        if (op.closure) |closure| {
            o.add(", .closure = ", .{});
            try emitClosure(o, a, m, closure.*);
        }
        if (op.kind == .bind_word or op.kind == .word_value) {
            o.add(", .source = ", .{});
            emitSource(o, op.source);
        }
        o.add(" }},\n", .{});
    }
    o.add("      }}, .result = ", .{});
    emitVR(o, flat.result);
    o.add(" }}", .{});
}

fn emitModule(o: *Out, a: std.mem.Allocator, m: Mod, flats: []?FlatIR, unit_name: ?[]const u8, is_facade: bool) !void {
    const guards = try a.alloc([]GuardIR, m.defs.len);
    for (m.defs, 0..) |d, i| guards[i] = try flattenGuards(a, d);
    o.add("// GENERATED by jppc from {s} — do not edit.\n", .{m.name});
    o.add("const std = @import(\"std\");\n", .{});
    o.add("const jpp = @import(\"jpp.zig\");\n", .{});
    // One injective encoding for both filenames and Zig identifiers.
    for (m.usings) |u| {
        const alias = try aliasOf(a, u);
        o.add("const m_{s} = @import(\"m_{s}.zig\");\n", .{ alias, alias });
    }
    o.add("\nconst this_module = @This();\n", .{});
    if (unit_name) |unit| o.add("pub const {s} = @import(\"u_{s}.zig\");\n", .{ if (is_facade) "DISPATCH_HOME" else "UNIT", try aliasOf(a, unit) });
    o.add("pub const STATIC = .{{ this_module", .{});
    for (m.usings) |u| o.add(", m_{s}", .{try aliasOf(a, u)});
    o.add(" }};\n", .{});
    o.add("pub const MODULE_NAME = \"{s}\";\n", .{m.name});
    o.add("pub const DECLARED = .{{", .{});
    for (m.defs) |d| o.add("\"{s}\",", .{d.name});
    for (m.bindings) |b| o.add("\"{s}\",", .{b.name});
    for (m.exports) |x| o.add("\"{s}\",", .{x});
    o.add(" }};\npub const EXPORTED = .{{", .{});
    for (m.exports) |x| o.add("\"{s}\",", .{x});
    o.add(" }};\n", .{});
    o.add("pub const VALUES = struct {{\n", .{});
    for (m.bindings) |b| {
        const key = try localWord(a, m, b.name);
        o.add("    pub const @\"{s}\" = jpp.moduleConstant(\"{s}\", ", .{ key, b.name });
        if (b.ground) |g| o.add("{s}", .{g}) else try emitStaticExpr(o, b.value.?);
        o.add(");\n", .{});
    }
    o.add("}};\n", .{});
    for (m.bindings) |b| {
        const key = try localWord(a, m, b.name);
        o.add("pub const @\"{s}\" = VALUES.@\"{s}\";\ncomptime {{ _ = @field(VALUES, \"{s}\"); }}\n", .{ key, key, key });
    }
    // Lexical dependency metadata is emitted without inspecting any imports.
    // The machinery checks even unused bodies against their declaration home.
    o.add("pub const REQUIREMENTS = .{{\n", .{});
    for (m.defs, 0..) |d, i| {
        o.add("    .{{ .owner = \"{s}\", .words = &[_][]const u8{{", .{d.name});
        if (flats[i]) |flat| emitRequirements(o, flat);
        for (d.params) |prm| if (prm.pred) |pred| o.add("\"{s}\",", .{pred});
        if (d.where_clause) |w| for (w.gates) |g| o.add("\"{s}\",", .{g[1]});
        for (guards[i]) |guard| emitRequirements(o, guard.flat);
        o.add(" }} }},\n", .{});
    }
    o.add("}};\ncomptime {{ for (REQUIREMENTS) |r| jpp.validateCalls(STATIC, r.owner, r.words); }}\n", .{});
    for (m.exports) |x| {
        const implemented = blk: {
            for (m.defs) |d| if (std.mem.eql(u8, d.name, x)) break :blk true;
            for (m.bindings) |b| if (std.mem.eql(u8, b.name, x)) break :blk true;
            break :blk false;
        };
        if (!implemented) o.add("pub const @\"{s}\" = jpp.ReexportWord(\"{s}\", .{{this_module}});\n", .{ x, x });
    }

    // Infer against run's runtime parameters. An undefined comptime sample
    // would accidentally freeze ordinary fields in returned record literals.
    for (m.defs, 0..) |d, k| {
        const g = d.ground orelse continue;
        o.add("\nconst G{d} = struct {{\n", .{k});
        o.add("    pub fn Ret(comptime B: type) type {{\n", .{});
        if (d.ret) |r| {
            if (!boundTypeName(d, r)) o.add("        _ = B;\n", .{});
            o.add("        return ", .{});
            emitBoundType(o, d, r);
            o.add(";\n", .{});
        } else {
            o.add("        return @TypeOf(run(@as(B, undefined)));\n", .{});
        }
        o.add("    }}\n", .{});
        if (d.ret != null) {
            o.add("    pub fn run(bound: anytype) Ret(@TypeOf(bound)) {{\n", .{});
        } else {
            o.add("    pub fn run(bound: anytype) @TypeOf(ground_result: {{\n", .{});
            emitGroundPrelude(o, d, g);
            o.add("        break :ground_result {s};\n    }}) {{\n", .{g});
            if (!groundUsesAny(d, g)) o.add("        _ = bound;\n", .{});
        }
        emitGroundPrelude(o, d, g);
        // declared-nothing grounds are STATEMENTS (blocks, ifs); the rest
        // are expressions returned
        const is_void = if (d.ret) |r| std.mem.eql(u8, r, "nothing") else false;
        if (is_void) {
            if (std.mem.endsWith(u8, g, "}") or std.mem.endsWith(u8, g, ";")) o.add("        {s}\n", .{g}) else o.add("        {s};\n", .{g});
        } else {
            o.add("        return {s};\n", .{g});
        }
        o.add("    }}\n}};\n", .{});
    }

    // multimethods: group same-named defs, definition order preserved.
    // Exported keys fuse across modules. Private keys are lexical and cannot
    // be spelled by callers. Main is implicitly exported for the harness.
    o.add("\npub const LOCAL = struct {{\n", .{});
    var done = try a.alloc(bool, m.defs.len);
    @memset(done, false);
    for (m.defs, 0..) |d, di| {
        if (done[di]) continue;
        const emitted_name = try localWord(a, m, d.name);
        o.add("\npub const @\"{s}\" = jpp.MultiMethod(\"{s}\", &.{{\n", .{ emitted_name, emitted_name });
        for (m.defs, 0..) |e, ei| {
            if (!std.mem.eql(u8, e.name, d.name)) continue;
            done[ei] = true;
            o.add("    .{{ .declaration_home = this_module, .name = \"{s}\", .source = ", .{emitted_name});
            emitSource(o, e.source);
            o.add(", .signature = &.{{", .{});
            for (e.params, 0..) |prm, pi| {
                if (pi > 0) o.add(",", .{});
                o.add(" .{{ .name = \"{s}\", .section = .{s}, .rest = {}, .elementwise = {}, .qual = ", .{ prm.name, if (prm.named) "named" else "positional", prm.rest, prm.rest and prm.pred != null });
                if (prm.value) |value| {
                    o.add("jpp.valueQual(", .{});
                    try emitStaticExpr(o, value);
                    o.add(") }}", .{});
                    continue;
                }
                if (prm.anonymous)
                    o.add("jpp.declarationQual(STATIC, null, ", .{})
                else
                    o.add("jpp.declarationQual(STATIC, \"{s}\", ", .{prm.name});
                if (prm.pred != null) {
                    o.add(".{{ .tvar = \"{s}\" }}", .{prm.name});
                } else if (prm.ty) |t| {
                    if (isTVar(e, t)) {
                        o.add(".{{ .tvar = \"{s}\" }}", .{t});
                    } else {
                        o.add(".{{ .exact = jpp.requireType(STATIC, \"{s}\") }}", .{t});
                    }
                } else {
                    o.add(".bare", .{});
                }
                o.add(", {})", .{!prm.anonymous and paramUsed(e, prm.name)});
                o.add(" }}", .{});
            }
            o.add(" }},", .{});
            if (e.where_clause) |w| {
                o.add(" .variables = &.{{", .{});
                for (w.vars) |v| o.add("\"{s}\",", .{v});
                o.add(" }},", .{});
                if (w.eqs.len > 0) {
                    o.add(" .eqs = &.{{", .{});
                    for (w.eqs) |pair| o.add(" .{{ .a = \"{s}\", .b = \"{s}\" }},", .{ pair[0], pair[1] });
                    o.add(" }},", .{});
                }
            }
            // gates arrive from two spellings that mean the same thing:
            // the `where T <: P` clause and the slot form `x<:P`
            const wgates: []const [2][]const u8 = if (e.where_clause) |w| w.gates else &.{};
            var nslot: usize = 0;
            for (e.params) |prm| {
                if (prm.pred != null) nslot += 1;
            }
            if (wgates.len + nslot > 0) {
                o.add(" .gates = &.{{", .{});
                for (wgates) |g| o.add(" .{{ .tvar = \"{s}\", .word = \"{s}\" }},", .{ g[0], try localWord(a, m, g[1]) });
                for (e.params) |prm| {
                    if (prm.pred) |pw| o.add(" .{{ .tvar = \"{s}\", .word = \"{s}\" }},", .{ prm.name, try localWord(a, m, pw) });
                }
                o.add(" }},", .{});
            }
            if (guards[ei].len > 0) {
                o.add(" .value_guards = &.{{", .{});
                for (guards[ei]) |guard| {
                    o.add(" .{{ .input = \"{s}\",", .{guard.input});
                    if (guard.predicate) |predicate| o.add(" .predicate = \"{s}\",", .{try localWord(a, m, predicate)});
                    o.add(" .body = ", .{});
                    try emitFlat(o, a, m, guard.flat);
                    o.add(" }},", .{});
                }
                o.add(" }},", .{});
            }
            if (e.ret) |r| {
                if (e.ground == null) {
                    if (boundTypeName(e, r)) o.add(" .ret_variable = \"{s}\",", .{r}) else o.add(" .ret = jpp.requireType(STATIC, \"{s}\"),", .{r});
                }
            }
            if (e.ground != null) {
                o.add(" .body = .{{ .ground = G{d} }} }},\n", .{ei});
            } else {
                const flat = flats[ei].?;
                o.add("\n      .body = .{{ .ops = ", .{});
                try emitFlat(o, a, m, flat);
                o.add(" }} }},\n", .{});
            }
        }
        o.add("}});\ncomptime {{ _ = @field(@This(), \"{s}\"); }}\n", .{emitted_name});
    }
    o.add("}};\n", .{});
    @memset(done, false);
    for (m.defs, 0..) |d, i| {
        if (done[i]) continue;
        for (m.defs, 0..) |other, j| if (std.mem.eql(u8, d.name, other.name)) {
            done[j] = true;
        };
        const key = try localWord(a, m, d.name);
        o.add("pub const @\"{s}\" = LOCAL.@\"{s}\";\n", .{ key, key });
    }
}

/// Tokenize Zig grounds for input use; comments, strings and partial identifier
/// matches cannot hide an accidentally unused binder.
fn groundUses(g: [:0]const u8, name: []const u8) bool {
    var lexer = std.zig.Tokenizer.init(g);
    while (true) {
        const tok = lexer.next();
        if (tok.tag == .eof) return false;
        if (tok.tag == .identifier and std.mem.eql(u8, g[tok.loc.start..tok.loc.end], name)) return true;
    }
}

fn nodeUses(n: *Node, name: []const u8) bool {
    return switch (n.*) {
        .ident => |ident| std.mem.eql(u8, ident.name, name),
        .bind => |b| nodeUses(b.value, name),
        .call => |c| std.mem.eql(u8, c.callee, name) or entriesUse(c.args, name),
        .apply => |c| nodeUses(c.target, name) or entriesUse(c.args, name),
        .closure => |d| closureUses(d.*, name),
        .bind_word => |word| std.mem.eql(u8, word.name, name),
        .pack => |args| entriesUse(args, name),
        .project => |proj| nodeUses(proj.value, name),
        .block => |items| blk: {
            for (items) |item| if (nodeUses(item, name)) break :blk true;
            break :blk false;
        },
        else => false,
    };
}

fn entriesUse(args: []Arg, name: []const u8) bool {
    for (args) |arg| if (nodeUses(arg.value, name)) return true;
    return false;
}

fn paramUsed(d: Def, name: []const u8) bool {
    if (d.ret) |r| if (std.mem.eql(u8, r, name)) return true;
    if (d.where_clause) |w| {
        for (w.eqs) |e| if (std.mem.eql(u8, e[0], name) or std.mem.eql(u8, e[1], name)) return true;
        for (w.gates) |g| if (std.mem.eql(u8, g[0], name)) return true;
        for (w.guards) |guard| if (nodeUses(guard, name)) return true;
    }
    return if (d.ground) |g| groundUses(g, name) else nodeUses(d.body.?, name);
}

fn boundTypeName(d: Def, name: []const u8) bool {
    if (isTVar(d, name)) return true;
    for (d.params) |p| {
        if (std.mem.eql(u8, p.name, name) and p.ty != null and std.mem.eql(u8, p.ty.?, "type")) return true;
    }
    return false;
}

fn emitBoundType(o: *Out, d: Def, name: []const u8) void {
    if (boundTypeName(d, name)) {
        o.add("jpp.boundType(B, \"{s}\")", .{name});
    } else o.add("jpp.requireType(STATIC, \"{s}\")", .{name});
}

fn groundUsesAny(d: Def, g: [:0]const u8) bool {
    for (d.params) |p| if (!p.anonymous and groundUses(g, p.name)) return true;
    if (d.where_clause) |w| for (w.vars) |v| if (groundUses(g, v)) return true;
    return false;
}

fn emitGroundPrelude(o: *Out, d: Def, g: [:0]const u8) void {
    for (d.params, 0..) |p, i| {
        const repeated = for (d.params[0..i]) |prev| {
            if (std.mem.eql(u8, p.name, prev.name)) break true;
        } else false;
        if (repeated) continue;
        if (!p.anonymous and groundUses(g, p.name)) {
            o.add("        const {s} = @field(bound, \"{s}\");\n", .{ p.name, p.name });
        }
    }
    if (d.where_clause) |w| {
        for (w.vars) |v| {
            if (!groundUses(g, v)) continue;
            const is_parameter = for (d.params) |p| {
                if (std.mem.eql(u8, p.name, v)) break true;
            } else false;
            if (!is_parameter) o.add("        const {s} = jpp.boundType(@TypeOf(bound), \"{s}\");\n", .{ v, v });
        }
    }
}

// ---------------------------------------------------------------- driver
//
// usage: jppc [src_root] [out_dir]     (defaults: tests/dispatch gen)
//
// discovers *.jpp RECURSIVELY under src_root. a PROGRAM is a tree-root
// module that defines `main` (filename is free). the generated harness
// starts a FRESH context at each program — that is how two worlds
// share libraries without leaking `using` lists. `main` first, then
// alphabetical.

const Found = struct { name: []const u8, path: []const u8 };

// Import SCCs share public words, but retain entry-dependent module order.
const ModuleGraph = struct {
    names: []const []const u8,
    edges: [512][512]bool = @splat(@splat(false)),
    index: [512]?usize = @splat(null),
    low: [512]usize = undefined,
    active: [512]bool = @splat(false),
    stack: [512]usize = undefined,
    nstack: usize = 0,
    next: usize = 0,
    leader: [512]usize = undefined,
    size: [512]usize = @splat(0),

    fn lookup(g: *const ModuleGraph, name: []const u8) ?usize {
        for (g.names, 0..) |n, i| if (std.mem.eql(u8, n, name)) return i;
        return null;
    }

    fn visit(g: *ModuleGraph, v: usize) void {
        g.index[v] = g.next;
        g.low[v] = g.next;
        g.next += 1;
        g.stack[g.nstack] = v;
        g.nstack += 1;
        g.active[v] = true;
        for (0..g.names.len) |w| {
            if (!g.edges[v][w]) continue;
            if (g.index[w] == null) {
                g.visit(w);
                g.low[v] = @min(g.low[v], g.low[w]);
            } else if (g.active[w]) g.low[v] = @min(g.low[v], g.index[w].?);
        }
        if (g.low[v] != g.index[v].?) return;
        var first = g.nstack;
        var leader = v;
        while (first > 0) {
            first -= 1;
            const w = g.stack[first];
            if (std.mem.lessThan(u8, g.names[w], g.names[leader])) leader = w;
            if (w == v) break;
        }
        g.size[leader] = g.nstack - first;
        for (g.stack[first..g.nstack]) |w| {
            g.leader[w] = leader;
            g.active[w] = false;
        }
        g.nstack = first;
    }

    fn unitName(g: *const ModuleGraph, i: usize) ?[]const u8 {
        const leader = g.leader[i];
        return if (g.size[leader] > 1 or g.edges[i][i]) g.names[i] else null;
    }
};

fn directChild(parent: []const u8, child: []const u8) bool {
    if (!std.mem.startsWith(u8, child, parent)) return false;
    if (child.len <= parent.len or child[parent.len] != '.') return false;
    return std.mem.indexOfScalar(u8, child[parent.len + 1 ..], '.') == null;
}

fn appendWord(a: std.mem.Allocator, words: *std.ArrayList([]const u8), word: []const u8) !bool {
    for (words.items) |prior| if (std.mem.eql(u8, prior, word)) return false;
    try words.append(a, word);
    return true;
}

fn hasWord(words: []const []const u8, word: []const u8) bool {
    for (words) |name| if (std.mem.eql(u8, name, word)) return true;
    return false;
}

// Syntax is part of an exported word's interface, not its implementation or
// accumulated call context. Resolve the finite interface before parsing bodies.
fn moduleBinarySyntax(a: std.mem.Allocator, graph: *const ModuleGraph, modules: []const Mod, facade_view: []const ?usize) ![][]const BinaryKeyword {
    const source = @embedFile("syntax.jpp");
    var bootstrap = Parser{
        .toks = try lex(source, try a.alloc(Tok, source.len + 1)),
        .a = a,
        .source = source,
        .path = "src/syntax.jpp",
    };
    const defaults = (try bootstrap.parseInterface("syntax")).binary_keywords;
    const public = try a.alloc(std.ArrayList(BinaryKeyword), graph.names.len);
    for (public, 0..) |*keywords, i| {
        keywords.* = .empty;
        if (i < modules.len) {
            for (modules[i].binary_keywords) |keyword| {
                if (hasWord(modules[i].exports, keyword.name)) _ = try appendBinary(a, keywords, keyword);
            }
        }
    }
    var changed = true;
    while (changed) {
        changed = false;
        for (public, 0..) |*keywords, i| {
            for (0..graph.names.len) |j| {
                if (i == j) continue;
                const same_unit = graph.leader[i] == graph.leader[j];
                if (!same_unit and !graph.edges[i][j]) continue;
                for (public[j].items) |keyword| {
                    if (!same_unit) {
                        if (facade_view[j]) |fi| if (!hasWord(modules[fi].exports, keyword.name)) continue;
                        if (i < modules.len and !hasWord(modules[i].exports, keyword.name)) continue;
                    }
                    changed = (try appendBinaryInterface(a, keywords, keyword)) or changed;
                }
            }
        }
    }
    const result = try a.alloc([]const BinaryKeyword, modules.len);
    for (modules, 0..) |module, i| {
        var keywords: std.ArrayList(BinaryKeyword) = .empty;
        try keywords.appendSlice(a, defaults);
        for (module.binary_keywords) |keyword| _ = try appendBinary(a, &keywords, keyword);
        // A cycle's shared public interface is visible to each member, just as
        // its exported words are, while private syntax was never seeded above.
        for (public[i].items) |keyword| _ = try appendBinary(a, &keywords, keyword);
        for (0..graph.names.len) |j| {
            if (!graph.edges[i][j]) continue;
            for (public[j].items) |keyword| {
                if (facade_view[j]) |fi| if (!hasWord(modules[fi].exports, keyword.name)) continue;
                _ = try appendBinary(a, &keywords, keyword);
            }
        }
        result[i] = keywords.items;
    }
    return result;
}

fn sortModuleIndices(names: []const []const u8, indices: []usize) void {
    std.mem.sort(usize, indices, names, struct {
        fn lessThan(ns: []const []const u8, left: usize, right: usize) bool {
            return std.mem.lessThan(u8, ns[left], ns[right]);
        }
    }.lessThan);
}

fn lessThanName(_: void, x: Found, y: Found) bool {
    return std.mem.lessThan(u8, x.name, y.name);
}

fn moreDots(_: void, x: []const u8, y: []const u8) bool {
    return std.mem.count(u8, x, ".") > std.mem.count(u8, y, ".");
}

fn isProgram(f: Found, m: Mod) bool {
    // a program is a tree-root module that defines main(). Base/ joins
    // every tree but is never a program. nested modules (dots) are
    // libraries — putting main() there would also leak into a folder
    // aggregate's exported words.
    if (std.mem.startsWith(u8, f.path, "Base/")) return false;
    if (std.mem.indexOfScalar(u8, f.name, '.') != null) return false;
    for (m.defs) |d| {
        if (std.mem.eql(u8, d.name, "main")) return true;
    }
    return false;
}

/// Escape every byte outside lowercase ASCII/digits, including underscores.
/// Base/base must differ even on case-insensitive filesystems; a.b/a_b must
/// also stay distinct. The m_ prefix keeps modules away from driver/runtime files.
fn aliasOf(a: std.mem.Allocator, dotted: []const u8) ![]const u8 {
    var out = try std.ArrayList(u8).initCapacity(a, dotted.len);
    const hex = "0123456789abcdef";
    for (dotted) |c| {
        if (std.ascii.isLower(c) or std.ascii.isDigit(c)) {
            try out.append(a, c);
        } else {
            try out.appendSlice(a, &.{ '_', hex[c >> 4], hex[c & 15] });
        }
    }
    return out.items;
}

pub fn main(pinit: std.process.Init) !void {
    const a = pinit.arena.allocator();
    const io = pinit.io;
    const cwd = std.Io.Dir.cwd();

    var argit = std.process.Args.Iterator.init(pinit.minimal.args);
    _ = argit.next(); // argv0
    const src_root: []const u8 = argit.next() orelse "tests/dispatch";
    const out_dir: []const u8 = argit.next() orelse "gen";

    try cwd.createDirPath(io, out_dir);

    // the machinery rides along verbatim (incl. its inline-test fixture —
    // @import paths must resolve even though tests are never analyzed here)
    for ([_][]const u8{ "jpp.zig", "mixed_vis_fixture.zig" }) |mfile| {
        const data = try cwd.readFileAlloc(io, try std.fmt.allocPrint(a, "src/{s}", .{mfile}), a, .unlimited);
        try cwd.writeFile(io, .{
            .sub_path = try std.fmt.allocPrint(a, "{s}/{s}", .{ out_dir, mfile }),
            .data = data,
        });
    }

    // --- discover .jpp files recursively -------------------------------------
    var found: [256]Found = undefined;
    var nfound: usize = 0;
    {
        var root = try cwd.openDir(io, src_root, .{ .iterate = true });
        defer root.close(io);
        var walker = try root.walk(a);
        defer walker.deinit();
        while (try walker.next(io)) |e| {
            if (e.kind != .file) continue;
            if (!std.mem.endsWith(u8, e.basename, ".jpp")) continue;
            // module identity = DOTTED PATH from the tree root:
            // ground/ints.jpp -> "ground.ints" (`using ground.ints`).
            // A same-named child stays distinct: ground/ground.jpp is
            // ground.ground, the optional public facade for ground.
            const rel = e.path[0 .. e.path.len - 4];
            const dotted = try a.dupe(u8, rel);
            std.mem.replaceScalar(u8, dotted, '/', '.');
            for (found[0..nfound]) |f| {
                if (std.mem.eql(u8, f.name, dotted)) {
                    std.debug.print("jppc: module name collision '{s}' under {s}\n", .{ dotted, src_root });
                    return error.DuplicateModule;
                }
            }
            if (nfound == found.len) return bindingError(error.ModuleLimit, "too many source modules");
            found[nfound] = .{
                .name = dotted,
                .path = try std.fmt.allocPrint(a, "{s}/{s}", .{ src_root, e.path }),
            };
            nfound += 1;
        }
    }
    // A file and a folder in the same source tree cannot own one import.
    // Cross-root library replacement is handled separately below.
    for (found[0..nfound]) |f| {
        var name = f.name;
        while (std.mem.lastIndexOfScalar(u8, name, '.')) |di| {
            const dir = name[0..di];
            for (found[0..nfound]) |g| {
                if (std.mem.eql(u8, g.name, dir)) {
                    std.debug.print("jppc: file/folder module collision '{s}' under {s}\n", .{ dir, src_root });
                    return error.DuplicateModule;
                }
            }
            name = dir;
        }
    }
    // Base/ joins as a named library root: Base/Any.jpp is Base.Any.
    // Its aggregate is Base; exact source-tree modules shadow library names.
    if (cwd.openDir(io, "Base", .{ .iterate = true })) |sdc| {
        var sd = sdc;
        defer sd.close(io);
        var walker2 = try sd.walk(a);
        defer walker2.deinit();
        while (try walker2.next(io)) |e| {
            if (e.kind != .file) continue;
            if (!std.mem.endsWith(u8, e.basename, ".jpp")) continue;
            const rel = e.path[0 .. e.path.len - 4];
            const dotted = try std.fmt.allocPrint(a, "Base.{s}", .{rel});
            std.mem.replaceScalar(u8, dotted, '/', '.');
            var shadowed = false;
            for (found[0..nfound]) |f| {
                if (std.mem.eql(u8, f.name, dotted)) shadowed = true;
            }
            if (shadowed) continue; // tree wins
            if (nfound == found.len) return bindingError(error.ModuleLimit, "too many source modules");
            found[nfound] = .{
                .name = dotted,
                .path = try std.fmt.allocPrint(a, "Base/{s}", .{e.path}),
            };
            nfound += 1;
        }
    } else |_| {} // no Base/ — fine

    const mods = found[0..nfound];
    std.mem.sort(Found, mods, {}, lessThanName); // deterministic output

    const bigbuf = try a.alloc(u8, 1 << 20);
    // Lex first and scan interfaces without interpreting expressions. Imported
    // syntax must be known before bodies can be parsed, including import cycles.
    var sources: [256][]const u8 = undefined;
    var tokenized: [256][]Tok = undefined;
    var parsed: [256]Mod = undefined;
    for (mods, 0..) |f, mi| {
        const src = try cwd.readFileAlloc(io, f.path, a, .unlimited);
        sources[mi] = src;
        const toks = lex(src, try a.alloc(Tok, src.len + 1)) catch |e| {
            std.debug.print("jppc: lex error {any} in {s}\n", .{ e, f.path });
            return e;
        };
        tokenized[mi] = toks;
        var p = Parser{ .toks = toks, .a = a, .source = src, .path = f.path };
        parsed[mi] = p.parseInterface(f.name) catch |e| {
            std.debug.print("jppc: interface error in {s}\n", .{f.path});
            return e;
        };
    }

    // Inventory folders before emission so import SCCs include folder edges.
    var names = try std.ArrayList([]const u8).initCapacity(a, 512);
    var folders = try std.ArrayList([]const u8).initCapacity(a, 64);
    for (mods) |f| try names.append(a, f.name);
    for (mods) |f| {
        var name = f.name;
        while (std.mem.lastIndexOfScalar(u8, name, '.')) |di| {
            name = name[0..di];
            _ = try appendWord(a, &names, name);
            _ = try appendWord(a, &folders, name);
        }
    }
    for (folders.items) |folder| {
        _ = try appendWord(a, &names, try std.fmt.allocPrint(a, "{s}.*", .{folder}));
    }
    if (names.items.len > 512) return bindingError(error.ModuleLimit, "too many module/folder identities");
    const graph = try a.create(ModuleGraph);
    graph.* = .{ .names = names.items };
    for (parsed[0..mods.len], 0..) |m, i| {
        for (m.usings) |u| {
            const target = graph.lookup(u) orelse {
                std.debug.print("jppc: unknown imported module '{s}' in {s}\n", .{ u, m.name });
                return error.UnknownModule;
            };
            graph.edges[i][target] = true;
        }
    }
    var alias_target: [512]?usize = @splat(null);
    var facade_source: [512]bool = @splat(false);
    var facade_view: [512]?usize = @splat(null);
    for (mods.len..names.items.len) |i| {
        const name = names.items[i];
        if (std.mem.endsWith(u8, name, ".*")) {
            const folder = name[0 .. name.len - 2];
            const stem = if (std.mem.lastIndexOfScalar(u8, folder, '.')) |di| folder[di + 1 ..] else folder;
            const facade = try std.fmt.allocPrint(a, "{s}.{s}", .{ folder, stem });
            for (names.items, 0..) |child, j| {
                graph.edges[i][j] = directChild(folder, child) and
                    !std.mem.endsWith(u8, child, ".*") and !std.mem.eql(u8, child, facade);
            }
        } else {
            const stem = if (std.mem.lastIndexOfScalar(u8, name, '.')) |di| name[di + 1 ..] else name;
            const facade = try std.fmt.allocPrint(a, "{s}.{s}", .{ name, stem });
            const candidate = graph.lookup(facade);
            const facade_file = if (candidate) |ci| (if (ci < mods.len) ci else null) else null;
            const target = facade_file orelse graph.lookup(try std.fmt.allocPrint(a, "{s}.*", .{name})).?;
            if (facade_file) |ci| {
                facade_source[ci] = true;
                facade_view[ci] = ci;
                facade_view[i] = ci;
            }
            alias_target[i] = target;
            graph.edges[i][target] = true;
        }
    }
    for (0..names.items.len) |i| if (graph.index[i] == null) graph.visit(i);

    // Public declarations flow through both folder edges and unit membership.
    // Fixed-point union is finite and does not inspect bodies or resolve calls.
    const exports = try a.alloc(std.ArrayList([]const u8), names.items.len);
    for (exports, 0..) |*words, i| {
        words.* = try std.ArrayList([]const u8).initCapacity(a, 16);
        if (i < mods.len) for (parsed[i].exports) |w| {
            _ = try appendWord(a, words, w);
        };
    }
    var changed = true;
    while (changed) {
        changed = false;
        for (exports, 0..) |*words, i| {
            for (exports, 0..) |source, j| {
                if (i == j) continue;
                if (i >= mods.len and graph.edges[i][j]) {
                    // A folder sees the authored facade API, even when the
                    // facade's dispatch unit also contains hidden siblings.
                    const visible = if (facade_view[j]) |fi| parsed[fi].exports else source.items;
                    for (visible) |w| changed = (try appendWord(a, words, w)) or changed;
                }
                if (graph.leader[i] == graph.leader[j]) {
                    for (source.items) |w| changed = (try appendWord(a, words, w)) or changed;
                }
            }
        }
    }

    const binary_syntax = try moduleBinarySyntax(a, graph, parsed[0..mods.len], &facade_view);
    for (mods, 0..) |f, mi| {
        var p = Parser{ .toks = tokenized[mi], .a = a, .source = sources[mi], .path = f.path, .binary_keywords = binary_syntax[mi] };
        parsed[mi] = p.parseModule(f.name) catch |e| {
            std.debug.print("jppc: parse error in {s}\n", .{f.path});
            return e;
        };
    }

    for (mods, 0..) |f, mi| {
        const mod = parsed[mi];
        const flats = try a.alloc(?FlatIR, mod.defs.len);
        for (mod.defs, 0..) |d, i| {
            flats[i] = if (d.ground == null) flatten(a, d) catch |err| {
                std.debug.print("jppc: normalization failed in {s}, method '{s}'\n", .{ f.path, d.name });
                return err;
            } else null;
        }
        var out = Out{ .buf = bigbuf };
        try emitModule(&out, a, mod, flats, graph.unitName(mi), facade_source[mi]);
        const out_path = try std.fmt.allocPrint(a, "{s}/m_{s}.zig", .{ out_dir, try aliasOf(a, f.name) });
        try cwd.writeFile(io, .{ .sub_path = out_path, .data = out.text() });
        std.debug.print("jppc: {s} -> {s} ({d} defs, {d} bytes)\n", .{ f.path, out_path, mod.defs.len, out.len });
    }

    for (mods.len..names.items.len) |fi| {
        const dir = names.items[fi];
        var out = Out{ .buf = bigbuf };
        if (alias_target[fi]) |target| {
            out.add("// GENERATED folder facade/aggregate alias '{s}'.\nconst target = @import(\"m_{s}.zig\");\n", .{ dir, try aliasOf(a, names.items[target]) });
            if (graph.unitName(fi)) |unit| {
                if (facade_view[fi] != null) {
                    out.add("pub const UNIT = target;\n", .{});
                } else {
                    out.add("pub const UNIT = @import(\"u_{s}.zig\");\n", .{try aliasOf(a, unit)});
                }
                out.add("pub const STATIC = .{{@This(), target}};\n", .{});
            } else {
                out.add("pub const UNIT = target;\npub const STATIC = target.STATIC;\n", .{});
            }
            const visible = if (facade_view[fi]) |source| parsed[source].exports else exports[fi].items;
            out.add("pub const SOURCES = .{{target}};\n", .{});
            out.add("pub const MODULE_NAME = \"{s}\";\npub const EXPORTED = .{{", .{dir});
            for (visible) |w| out.add("\"{s}\",", .{w});
            out.add(" }};\npub const DECLARED = EXPORTED;\n", .{});
            for (visible) |w| out.add("pub const @\"{s}\" = @field(UNIT, \"{s}\");\n", .{ w, w });
            const path = try std.fmt.allocPrint(a, "{s}/m_{s}.zig", .{ out_dir, try aliasOf(a, dir) });
            try cwd.writeFile(io, .{ .sub_path = path, .data = out.text() });
            continue;
        }
        out.add("// GENERATED folder aggregate '{s}'.\nconst jpp = @import(\"jpp.zig\");\n", .{dir});
        var children: [512]usize = undefined;
        var nchild: usize = 0;
        for (0..names.items.len) |i| if (graph.edges[fi][i]) {
            children[nchild] = i;
            nchild += 1;
        };
        sortModuleIndices(names.items, children[0..nchild]);
        for (children[0..nchild]) |i| {
            const alias = try aliasOf(a, names.items[i]);
            out.add("const m_{s} = @import(\"m_{s}.zig\");\n", .{ alias, alias });
        }
        out.add("pub const SOURCES = .{{", .{});
        for (children[0..nchild]) |i| out.add("m_{s},", .{try aliasOf(a, names.items[i])});
        out.add(" }};\nconst this_module = @This();\n", .{});
        if (graph.unitName(fi)) |unit| {
            out.add("pub const UNIT = @import(\"u_{s}.zig\");\n", .{try aliasOf(a, unit)});
            // Reading child.STATIC here would reintroduce the folder cycle.
            out.add("pub const STATIC = .{{this_module", .{});
            for (children[0..nchild]) |i| out.add(", m_{s}", .{try aliasOf(a, names.items[i])});
            out.add(" }};\n", .{});
        } else {
            out.add("pub const STATIC = ", .{});
            for (children[0..nchild]) |_| out.add("jpp.extendAll(", .{});
            out.add(".{{this_module}}", .{});
            for (children[0..nchild]) |i| out.add(", m_{s}.STATIC)", .{try aliasOf(a, names.items[i])});
            out.add(";\n", .{});
        }
        out.add("pub const MODULE_NAME = \"{s}\";\npub const EXPORTED = .{{", .{dir});
        for (exports[fi].items) |w| out.add("\"{s}\",", .{w});
        out.add(" }};\npub const DECLARED = EXPORTED;\n", .{});
        for (exports[fi].items) |w| {
            if (graph.unitName(fi) != null) {
                out.add("pub const @\"{s}\" = @field(UNIT, \"{s}\");\n", .{ w, w });
            } else {
                out.add("pub const @\"{s}\" = jpp.MergedWord(\"{s}\", .{{", .{ w, w });
                for (children[0..nchild]) |i| out.add("m_{s},", .{try aliasOf(a, names.items[i])});
                out.add(" }});\n", .{});
            }
        }
        const path = try std.fmt.allocPrint(a, "{s}/m_{s}.zig", .{ out_dir, try aliasOf(a, dir) });
        try cwd.writeFile(io, .{ .sub_path = path, .data = out.text() });
        std.debug.print("jppc: aggregate {s} ({d} children, {d} words)\n", .{ path, nchild, exports[fi].items.len });
    }

    for (names.items, 0..) |unit, entry| {
        if (graph.unitName(entry) == null) continue;
        const leader = graph.leader[entry];
        // Folder members contribute their descendant source files, not their
        // generated UNIT aliases. This prevents circular word initializers.
        var contributes: [512]bool = @splat(false);
        var external: [512]bool = @splat(false);
        for (0..names.items.len) |i| {
            if (graph.leader[i] == leader) contributes[i] = true;
        }
        changed = true;
        while (changed) {
            changed = false;
            for (mods.len..names.items.len) |i| if (contributes[i]) {
                for (0..names.items.len) |j| if (graph.edges[i][j] and !contributes[j]) {
                    contributes[j] = true;
                    changed = true;
                };
            };
        }
        // Local declarations precede authored imports, including within a
        // cycle. Traverse breadth-first so direct imports precede deeper ones;
        // folders retain their deterministic child order. Each entry gets a
        // view of the same component, without choosing a global winning file.
        var order: [512]usize = undefined;
        var norder: usize = 1;
        order[0] = entry;
        var seen: [512]bool = @splat(false);
        seen[entry] = true;
        var oi: usize = 0;
        while (oi < norder) : (oi += 1) {
            const i = order[oi];
            var next: [512]usize = undefined;
            var nnext: usize = 0;
            if (i < mods.len) {
                for (parsed[i].usings) |u| {
                    next[nnext] = graph.lookup(u).?;
                    nnext += 1;
                }
            } else {
                for (0..names.items.len) |j| if (graph.edges[i][j]) {
                    next[nnext] = j;
                    nnext += 1;
                };
                sortModuleIndices(names.items, next[0..nnext]);
            }
            for (next[0..nnext]) |j| if (contributes[j] and !seen[j]) {
                seen[j] = true;
                order[norder] = j;
                norder += 1;
            };
        }
        var words = try std.ArrayList([]const u8).initCapacity(a, 32);
        for (exports[leader].items) |w| _ = try appendWord(a, &words, w);
        for (0..mods.len) |i| if (graph.leader[i] == leader) {
            for (parsed[i].defs) |d| _ = try appendWord(a, &words, try localWord(a, parsed[i], d.name));
        };
        for (0..names.items.len) |i| {
            if (graph.leader[i] == leader) {
                for (0..names.items.len) |j| {
                    if (graph.edges[i][j] and graph.leader[j] != leader) external[j] = true;
                }
            } else if (contributes[i] and i < mods.len) external[i] = true;
        }
        var out = Out{ .buf = bigbuf };
        out.add("// GENERATED cyclic interface entered through '{s}'; local methods lead.\nconst jpp = @import(\"jpp.zig\");\n", .{unit});
        for (names.items, 0..) |name, i| if ((i < mods.len and contributes[i]) or external[i]) {
            const alias = try aliasOf(a, name);
            out.add("const m_{s} = @import(\"m_{s}.zig\");\n", .{ alias, alias });
        };
        out.add("pub const SOURCES = .{{", .{});
        for (order[0..norder]) |i| if (i < mods.len) out.add("m_{s},", .{try aliasOf(a, names.items[i])});
        out.add(" }};\n", .{});
        out.add("pub const IS_DISPATCH_UNIT = true;\n", .{});
        out.add("pub const COMPONENT = @import(\"u_{s}.zig\");\n", .{try aliasOf(a, names.items[leader])});
        out.add("pub const MODULE_NAME = \"unit:{s}\";\npub const STATIC = .{{@This()", .{unit});
        for (names.items, 0..) |name, i| if (external[i]) out.add(",m_{s}", .{try aliasOf(a, name)});
        out.add(" }};\npub const EXPORTED = .{{", .{});
        for (exports[leader].items) |w| out.add("\"{s}\",", .{w});
        out.add(" }};\npub const DECLARED = EXPORTED;\n", .{});
        for (words.items) |w| {
            out.add("pub const @\"{s}\" = jpp.UnitWord(\"{s}\", .{{", .{ w, w });
            for (order[0..norder]) |i| if (i < mods.len) out.add("m_{s},", .{try aliasOf(a, names.items[i])});
            out.add(" }});\n", .{});
        }
        const path = try std.fmt.allocPrint(a, "{s}/u_{s}.zig", .{ out_dir, try aliasOf(a, unit) });
        try cwd.writeFile(io, .{ .sub_path = path, .data = out.text() });
        std.debug.print("jppc: unit {s} ({d} members)\n", .{ path, graph.size[leader] });
    }

    // --- run.zig: THE artifact, self-judging ----------------------------------
    // each PROGRAM starts a fresh context at its own STATIC. checks
    // (Base/Test.jpp) record failures; the harness snapshots the counter
    // around each program so a contrast case names WHICH world failed.
    // `[case] PASS|FAIL` (plus per-program lines when there are several),
    // exit 0/1 (unix). no separate judge, no output oracle.
    var programs: [64][]const u8 = undefined;
    var nprog: usize = 0;
    for (mods, 0..) |f, mi| { // `main` first if present
        if (isProgram(f, parsed[mi]) and std.mem.eql(u8, f.name, "main")) {
            programs[nprog] = f.name;
            nprog += 1;
        }
    }
    for (mods, 0..) |f, mi| { // the rest, alphabetical (mods are sorted)
        if (isProgram(f, parsed[mi]) and !std.mem.eql(u8, f.name, "main")) {
            programs[nprog] = f.name;
            nprog += 1;
        }
    }
    if (nprog == 0) {
        std.debug.print("jppc: no program in {s} — a root module must define main()\n", .{src_root});
        return error.NoProgram;
    }
    std.debug.print("jppc: {d} program(s)", .{nprog});
    for (programs[0..nprog]) |p| std.debug.print(" {s}", .{p});
    std.debug.print("\n", .{});

    var out = Out{ .buf = bigbuf };
    out.add("// GENERATED — self-judging: each program is a fresh root context.\n", .{});
    out.add("const std = @import(\"std\");\n", .{});
    out.add("const jpp = @import(\"jpp.zig\");\n", .{});
    for (programs[0..nprog]) |p| {
        const alias = try aliasOf(a, p);
        out.add("const m_{s} = @import(\"m_{s}.zig\");\n", .{ alias, alias });
    }
    const label = caseName(src_root);
    out.add("pub fn main() u8 {{\n", .{});
    if (nprog > 1) out.add("    var programs_failed: usize = 0;\n", .{});
    for (programs[0..nprog]) |p| {
        if (nprog == 1) {
            out.add("    jpp.release(jpp.call(m_{s}.STATIC, \"main\", .{{}}));\n", .{try aliasOf(a, p)});
            continue;
        }
        out.add("    {{\n", .{});
        out.add("        const before = jpp.test_failures;\n", .{});
        out.add("        jpp.release(jpp.call(m_{s}.STATIC, \"main\", .{{}}));\n", .{try aliasOf(a, p)});
        out.add("        const n = jpp.test_failures - before;\n", .{});
        out.add("        if (n == 0) {{\n", .{});
        out.add("            std.debug.print(\"[{s}/{s}] PASS\\n\", .{{}});\n", .{ label, p });
        out.add("        }} else {{\n", .{});
        out.add("            std.debug.print(\"[{s}/{s}] FAIL — {{d}} check(s) failed\\n\", .{{n}});\n", .{ label, p });
        out.add("            programs_failed += 1;\n", .{});
        out.add("        }}\n", .{});
        out.add("    }}\n", .{});
    }
    out.add("    if (jpp.test_failures == 0) {{\n", .{});
    if (nprog == 1) {
        out.add("        std.debug.print(\"[{s}] PASS\\n\", .{{}});\n", .{label});
    } else {
        out.add("        std.debug.print(\"[{s}] PASS — {d} programs\\n\", .{{}});\n", .{ label, nprog });
    }
    out.add("        return 0;\n    }}\n", .{});
    if (nprog == 1) {
        out.add("    std.debug.print(\"[{s}] FAIL — {{d}} check(s) failed\\n\", .{{jpp.test_failures}});\n", .{label});
    } else {
        out.add("    std.debug.print(\"[{s}] FAIL — {{d}} check(s) failed in {{d}} program(s)\\n\", .{{jpp.test_failures, programs_failed}});\n", .{label});
    }
    out.add("    return 1;\n}}\n", .{});
    const run_path = try std.fmt.allocPrint(a, "{s}/run.zig", .{out_dir});
    try cwd.writeFile(io, .{ .sub_path = run_path, .data = out.text() });
    std.debug.print("jppc: wrote {s}\n", .{run_path});
}

fn caseName(src_root: []const u8) []const u8 {
    const trimmed = std.mem.trimEnd(u8, src_root, "/");
    if (std.mem.lastIndexOfScalar(u8, trimmed, '/')) |i| return trimmed[i + 1 ..];
    return trimmed;
}
