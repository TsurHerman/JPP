// Shared data boundary for the source-authored syntax expansion host.
// Expr values are immutable row handles. All allocation belongs to the host's
// arena; the wire representation contains indices and text, never pointers.
const std = @import("std");

pub const Expr = struct { id: usize };
pub const Source = struct {
    file: []const u8 = "",
    line: usize = 0,
    column: usize = 0,
    offset: usize = 0,
};
pub const Kind = enum { name, int, float, string, boolean, call, apply, block, bind, pack, project, closure, bind_word, macrocall };
pub const Splat = enum { none, positional, named };
pub const Row = struct {
    kind: Kind,
    text: []const u8 = "",
    children: []const usize = &.{},
    labels: []const []const u8 = &.{},
    splats: []const Splat = &.{},
    source: Source = .{},
    original: ?usize = null,
};

const Store = struct {
    arena: std.heap.ArenaAllocator,
    list: std.ArrayList(Row) = .empty,
    site: Source = .{},
    fresh: usize = 0,
    generation: usize = 0,
};
var current: ?Store = null;

pub fn deinit() void {
    if (current) |*store| store.arena.deinit();
    current = null;
}

/// Clone input rows before replacing the previous store, so even a snapshot of
/// allRows() can be supplied as input. Failed initialization retains old state.
pub fn init(backing: std.mem.Allocator, input: []const Row) !void {
    var next = Store{ .arena = std.heap.ArenaAllocator.init(backing) };
    errdefer next.arena.deinit();
    const a = next.arena.allocator();
    for (input) |row| try next.list.append(a, try cloneRow(a, row));
    for (next.list.items) |row| try validateRow(row, next.list.items);
    const marks = try a.alloc(u2, input.len);
    @memset(marks, 0);
    for (0..input.len) |id| try visit(next.list.items, marks, id);
    deinit();
    current = next;
}

pub fn setSite(source: Source) void {
    const store = getStore() catch @panic("SyntaxNotInitialized");
    store.site = source;
}

/// Expansion rounds run in separate host processes. Their namespaces must
/// differ even when a later request cannot see an earlier surrounding binder.
pub fn setGeneration(generation: usize) void {
    const store = getStore() catch @panic("SyntaxNotInitialized");
    store.generation = generation;
}

pub fn allRows() []const Row {
    const store = getStore() catch @panic("SyntaxNotInitialized");
    return store.list.items;
}

fn getStore() error{SyntaxNotInitialized}!*Store {
    return if (current) |*store| store else error.SyntaxNotInitialized;
}

fn cloneRow(a: std.mem.Allocator, row: Row) !Row {
    var copy = row;
    copy.text = try a.dupe(u8, row.text);
    copy.children = try a.dupe(usize, row.children);
    const labels = try a.alloc([]const u8, row.labels.len);
    for (row.labels, 0..) |label, i| labels[i] = try a.dupe(u8, label);
    copy.labels = labels;
    copy.splats = try a.dupe(Splat, row.splats);
    copy.source.file = try a.dupe(u8, row.source.file);
    return copy;
}

fn visit(input: []const Row, marks: []u2, id: usize) error{InvalidSyntaxCycle}!void {
    if (marks[id] == 2) return;
    if (marks[id] == 1) return error.InvalidSyntaxCycle;
    marks[id] = 1;
    for (input[id].children) |child_id| try visit(input, marks, child_id);
    marks[id] = 2;
}

fn validateRow(row: Row, input: []const Row) !void {
    for (row.children) |id| if (id >= input.len) return error.InvalidSyntaxHandle;
    const argument_count: ?usize = switch (row.kind) {
        .call, .macrocall, .pack => row.children.len,
        .apply => if (row.children.len == 0) return error.InvalidSyntaxArity else row.children.len - 1,
        else => null,
    };
    if (argument_count) |count_args| {
        if ((row.labels.len != 0 and row.labels.len != count_args) or
            (row.splats.len != 0 and row.splats.len != count_args)) return error.InvalidSyntaxArity;
    } else if (row.labels.len != 0 or row.splats.len != 0) return error.InvalidSyntaxArity;
    switch (row.kind) {
        .name, .bind_word => {
            if (row.children.len != 0 or row.text.len == 0) return error.InvalidSyntaxArity;
        },
        .int => {
            if (row.children.len != 0) return error.InvalidSyntaxArity;
            _ = std.fmt.parseInt(i64, row.text, 10) catch return error.InvalidSyntaxLiteral;
        },
        .float => {
            if (row.children.len != 0) return error.InvalidSyntaxArity;
            _ = std.fmt.parseFloat(f64, row.text) catch return error.InvalidSyntaxLiteral;
        },
        .boolean => {
            if (row.children.len != 0) return error.InvalidSyntaxArity;
            if (!std.mem.eql(u8, row.text, "true") and !std.mem.eql(u8, row.text, "false")) return error.InvalidSyntaxLiteral;
        },
        .string => if (row.children.len != 0) return error.InvalidSyntaxArity,
        .call, .macrocall => if (row.text.len == 0) return error.InvalidSyntaxArity,
        .project => {
            if (row.children.len != 2) return error.InvalidSyntaxArity;
            try validateSelector(input[row.children[1]]);
        },
        .bind => {
            if (row.children.len != 2) return error.InvalidSyntaxArity;
            if (input[row.children[0]].kind != .name) return error.InvalidSyntaxIdentifier;
        },
        .apply, .block, .pack, .closure => {},
    }
}

fn validateSelector(selector: Row) !void {
    switch (selector.kind) {
        .name => if (selector.text.len == 0) return error.InvalidProjection,
        .int => {
            const index = std.fmt.parseInt(i64, selector.text, 10) catch return error.InvalidProjection;
            if (index < 0) return error.InvalidProjection;
        },
        else => return error.InvalidProjection,
    }
}

fn rowOf(expr: Expr) !Row {
    const store = try getStore();
    if (expr.id >= store.list.items.len) return error.InvalidSyntaxHandle;
    return store.list.items[expr.id];
}

pub fn kind(expr: Expr) !Kind {
    return (try rowOf(expr)).kind;
}
pub fn text(expr: Expr) ![]const u8 {
    return (try rowOf(expr)).text;
}
pub fn child(expr: Expr, index: usize) !Expr {
    const row = try rowOf(expr);
    if (index >= row.children.len) return error.InvalidSyntaxIndex;
    return .{ .id = row.children[index] };
}
pub fn count(expr: Expr) !usize {
    return (try rowOf(expr)).children.len;
}

fn append(row: Row) !Expr {
    const store = try getStore();
    try validateRow(row, store.list.items);
    const a = store.arena.allocator();
    const copy = try cloneRow(a, row);
    const id = store.list.items.len;
    try store.list.append(a, copy);
    return .{ .id = id };
}

fn site() !Source {
    return (try getStore()).site;
}

pub fn project(receiver: Expr, selector: Expr) !Expr {
    _ = try rowOf(receiver);
    try validateSelector(try rowOf(selector));
    return append(.{ .kind = .project, .children = &.{ receiver.id, selector.id }, .source = try site() });
}

fn tupleIds(args: anytype) ![]const usize {
    const T = @TypeOf(args);
    if (@typeInfo(T) != .@"struct")
        @compileError("syntax constructors require a positional pack of Expr values");
    const a = (try getStore()).arena.allocator();
    const ids = try a.alloc(usize, @typeInfo(T).@"struct".fields.len);
    inline for (@typeInfo(T).@"struct".fields, 0..) |field, i| {
        if (comptime !std.mem.eql(u8, field.name, std.fmt.comptimePrint("{d}", .{i})))
            @compileError("syntax constructors require a positional pack of Expr values");
        if (field.type != Expr) @compileError("syntax constructors require Expr arguments");
        const expr = @field(args, field.name);
        _ = try rowOf(expr);
        ids[i] = expr.id;
    }
    return ids;
}

pub fn apply(target: Expr, args: anytype) !Expr {
    _ = try rowOf(target);
    const ids = try tupleIds(args);
    const a = (try getStore()).arena.allocator();
    const children = try a.alloc(usize, ids.len + 1);
    children[0] = target.id;
    @memcpy(children[1..], ids);
    return append(.{ .kind = .apply, .children = children, .source = try site() });
}
pub fn pack(args: anytype) !Expr {
    return append(.{ .kind = .pack, .children = try tupleIds(args), .source = try site() });
}
pub fn block(args: anytype) !Expr {
    return append(.{ .kind = .block, .children = try tupleIds(args), .source = try site() });
}
pub fn integer(value: i64) !Expr {
    const a = (try getStore()).arena.allocator();
    return append(.{ .kind = .int, .text = try std.fmt.allocPrint(a, "{d}", .{value}), .source = try site() });
}
pub fn string(value: []const u8) !Expr {
    return append(.{ .kind = .string, .text = value, .source = try site() });
}
pub fn boolean(value: bool) !Expr {
    return append(.{ .kind = .boolean, .text = if (value) "true" else "false", .source = try site() });
}

fn isWord(name: []const u8) bool {
    if (name.len == 0 or std.mem.eql(u8, name, "=")) return false;
    if (!std.ascii.isAlphabetic(name[0]) and name[0] != '_') {
        for (name) |c| if (std.mem.indexOfScalar(u8, "!$%&*+-/<=>?^|~", c) == null) return false;
        return true;
    }
    for (name[1..]) |c| if (!std.ascii.isAlphanumeric(c) and c != '_') return false;
    for ([_][]const u8{ "using", "export", "where", "do", "bindword", "zig", "true", "false", "_" }) |reserved|
        if (std.mem.eql(u8, name, reserved)) return false;
    return true;
}

/// Capture is deliberate use-site lookup. General definition-site references
/// and quotation hygiene are not supplied implicitly by this API.
pub fn capture(anchor: Expr, name: []const u8) !Expr {
    if (!isWord(name)) return error.InvalidSyntaxIdentifier;
    const source = (try rowOf(anchor)).source;
    return append(.{ .kind = .name, .text = name, .source = source });
}

pub fn freshName(hint: []const u8) !Expr {
    const store = try getStore();
    const a = store.arena.allocator();
    const clean = try a.dupe(u8, if (hint.len == 0) "temp" else hint);
    for (clean) |*c| if (!std.ascii.isAlphanumeric(c.*) and c.* != '_') {
        c.* = '_';
    };
    while (true) {
        const number = store.fresh;
        store.fresh = std.math.add(usize, number, 1) catch return error.SyntaxNameLimit;
        const name = try std.fmt.allocPrint(a, "__syntax@{d}_{d}_{s}", .{ store.generation, number, clean });
        var exists = false;
        for (store.list.items) |row| {
            if ((row.kind == .name or row.kind == .bind) and std.mem.eql(u8, row.text, name)) {
                exists = true;
                break;
            }
        }
        if (!exists) return append(.{ .kind = .name, .text = name, .source = store.site });
    }
}

pub fn bind(name: Expr, value: Expr) !Expr {
    if ((try rowOf(name)).kind != .name) return error.InvalidSyntaxIdentifier;
    _ = try rowOf(value);
    return append(.{ .kind = .bind, .children = &.{ name.id, value.id }, .source = try site() });
}

test "syntax rows retain provenance and construct immutable trees" {
    const input = [_]Row{
        .{ .kind = .name, .text = "receiver", .source = .{ .file = "caller.jpp", .line = 3 }, .original = 7 },
        .{ .kind = .name, .text = "field", .source = .{ .file = "caller.jpp", .line = 3 }, .original = 8 },
    };
    try init(std.testing.allocator, &input);
    defer deinit();
    setSite(.{ .file = "caller.jpp", .line = 10 });
    const projection = try project(.{ .id = 0 }, .{ .id = 1 });
    try std.testing.expectEqual(Kind.project, try kind(projection));
    try std.testing.expectEqual(@as(usize, 2), try count(projection));
    try std.testing.expectEqual(@as(usize, 1), (try child(projection, 1)).id);
    try std.testing.expectEqual(@as(?usize, 7), allRows()[0].original);
    try std.testing.expectEqual(@as(?usize, null), allRows()[projection.id].original);
    try std.testing.expectEqual(@as(usize, 10), allRows()[projection.id].source.line);
    const captured = try capture(.{ .id = 0 }, "other");
    try std.testing.expectEqual(@as(usize, 3), allRows()[captured.id].source.line);
    const temp = try freshName("saved value");
    try std.testing.expectEqualStrings("__syntax@0_0_saved_value", try text(temp));
    const binding = try bind(temp, projection);
    const result = try block(.{ binding, temp });
    try std.testing.expectEqual(@as(usize, 2), try count(result));
    try init(std.testing.allocator, allRows());
    const next_temp = try freshName("saved value");
    try std.testing.expectEqualStrings("__syntax@0_1_saved_value", try text(next_temp));
    try init(std.testing.allocator, &input);
    setGeneration(1);
    const next_round = try freshName("saved value");
    try std.testing.expectEqualStrings("__syntax@1_0_saved_value", try text(next_round));
}

test "syntax rejects malformed handles selectors metadata and cycles" {
    try init(std.testing.allocator, &.{});
    defer deinit();
    const one = try integer(1);
    const negative = try integer(-1);
    try std.testing.expectError(error.InvalidSyntaxHandle, kind(.{ .id = 900 }));
    try std.testing.expectError(error.InvalidSyntaxIndex, child(one, 0));
    try std.testing.expectError(error.InvalidProjection, project(one, negative));
    try std.testing.expectError(error.InvalidProjection, project(one, try string("field")));
    try std.testing.expectError(error.InvalidSyntaxIdentifier, bind(one, one));
    try std.testing.expectError(error.InvalidSyntaxIdentifier, capture(one, "a.b"));
    try std.testing.expectError(error.InvalidSyntaxIdentifier, capture(one, "="));
    try std.testing.expectError(error.InvalidSyntaxIdentifier, capture(one, "."));
    try std.testing.expectError(error.InvalidSyntaxArity, init(std.testing.allocator, &.{.{ .kind = .apply }}));
    try std.testing.expectError(error.InvalidSyntaxHandle, init(std.testing.allocator, &.{.{ .kind = .block, .children = &.{1} }}));
    try std.testing.expectError(error.InvalidSyntaxCycle, init(std.testing.allocator, &.{.{ .kind = .block, .children = &.{0} }}));
    try std.testing.expectEqual(Kind.int, try kind(one));
    const call = try apply(try capture(one, "f"), .{ one, try boolean(true) });
    try std.testing.expectEqual(@as(usize, 3), try count(call));
    const addition = try apply(try capture(one, "+"), .{ one, one });
    try std.testing.expectEqualStrings("+", try text(try child(addition, 0)));
    try std.testing.expectEqual(Kind.pack, try kind(try pack(.{})));
    const Pack = @Struct(.auto, null, &.{"0"}, &.{Expr}, &.{.{}});
    try std.testing.expectEqual(@as(usize, 1), try count(try pack(Pack{ .@"0" = one })));
}
