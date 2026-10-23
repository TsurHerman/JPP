// Runtime fixture for the isolated Lean cleanup-placement probe. The emitter
// supplies the checked operation sequence; cleanup uses the active jpp resolver.
const std = @import("std");
const jpp = @import("jpp");

pub const State = struct {
    trace: [64]u8 = undefined,
    count: usize = 0,
    acquisitions: usize = 0,
    releases: usize = 0,
    live: bool = false,
    pooled: ?[]u8 = null,

    pub fn event(self: *@This(), value: u8) void {
        std.debug.assert(self.count < self.trace.len);
        self.trace[self.count] = value;
        self.count += 1;
    }

    pub fn events(self: *const @This()) []const u8 {
        return self.trace[0..self.count];
    }
};

pub const Lease = struct {
    state: *State,
    bytes: []u8,
};

pub fn acquire(state: *State, fail: bool) error{ Denied, OutOfMemory }!Lease {
    state.acquisitions += 1;
    state.event(1);
    if (fail) return error.Denied;
    std.debug.assert(!state.live and state.pooled == null);
    const bytes = try std.testing.allocator.alloc(u8, 8);
    @memset(bytes, 0);
    state.live = true;
    return .{ .state = state, .bytes = bytes };
}

pub fn write(lease: Lease, index: usize, value: u8, event: u8) void {
    std.debug.assert(lease.state.live and index < lease.bytes.len);
    lease.bytes[index] = value;
    lease.state.event(event);
}

pub fn read(lease: Lease, index: usize, event: u8) usize {
    std.debug.assert(lease.state.live and index < lease.bytes.len);
    lease.state.event(event);
    return lease.bytes[index];
}

pub fn independent(state: *State) usize {
    // This asserts that insertion ends the lease at its final access, before
    // the remaining independent work, rather than at the function's return.
    std.debug.assert(!state.live);
    state.event(99);
    return 7;
}

const Destroy = struct {
    pub fn Ret(comptime _: type) type {
        return void;
    }

    pub fn run(bound: anytype) void {
        const lease = bound.lease;
        std.debug.assert(lease.state.live and lease.state.releases == 0);
        std.debug.assert(lease.state.pooled == null);
        lease.state.live = false;
        lease.state.releases += 1;
        lease.state.event(10);
        std.testing.allocator.free(lease.bytes);
    }
};

const Recycle = struct {
    pub fn Ret(comptime _: type) type {
        return void;
    }

    pub fn run(bound: anytype) void {
        const lease = bound.lease;
        std.debug.assert(lease.state.live and lease.state.releases == 0);
        std.debug.assert(lease.state.pooled == null);
        lease.state.live = false;
        lease.state.releases += 1;
        lease.state.event(20);
        lease.state.pooled = lease.bytes;
    }
};

fn releaseMethod(comptime Ground: type) jpp.Method {
    return .{
        .name = "release",
        .signature = &.{.{ .name = "lease", .qual = .{ .exact = Lease } }},
        .body = .{ .ground = Ground },
    };
}

pub const Default = struct {
    pub const STATIC = .{@This()};
    pub const release = jpp.MultiMethod("release", &.{releaseMethod(Destroy)});
};

pub const Pool = struct {
    pub const STATIC = .{@This()};
    pub const release = jpp.MultiMethod("release", &.{releaseMethod(Recycle)});
};

fn checkCase(
    comptime run: anytype,
    comptime ctx: anytype,
    comptime pooled: bool,
    comptime fail_acquire: bool,
    comptime fail_body: bool,
) !void {
    var state: State = .{};
    // A pooled allocation belongs to the test's pool owner after release.
    // End the allocation only after inspecting its retained contents.
    defer if (state.pooled) |bytes| std.testing.allocator.free(bytes);

    if (fail_acquire) {
        try std.testing.expectError(error.Denied, run(ctx, &state, true, fail_body));
    } else if (fail_body) {
        try std.testing.expectError(error.BodyFailed, run(ctx, &state, false, true));
    } else {
        try std.testing.expectEqual(@as(usize, 40), try run(ctx, &state, false, false));
    }

    try std.testing.expectEqual(@as(usize, 1), state.acquisitions);
    try std.testing.expect(!state.live);
    if (fail_acquire) {
        try std.testing.expectEqual(@as(usize, 0), state.releases);
        try std.testing.expect(state.pooled == null);
        try std.testing.expectEqualSlices(u8, &.{1}, state.events());
    } else {
        try std.testing.expectEqual(@as(usize, 1), state.releases);
        const release_event = if (pooled) 20 else 10;
        if (fail_body) {
            try std.testing.expectEqualSlices(u8, &.{ 1, 2, 3, release_event }, state.events());
        } else {
            try std.testing.expectEqualSlices(u8, &.{ 1, 2, 3, 4, 5, 6, release_event, 99 }, state.events());
        }
        if (pooled) {
            try std.testing.expect(state.pooled != null);
            const bytes = state.pooled.?;
            try std.testing.expectEqual(@as(usize, 8), bytes.len);
            try std.testing.expectEqual(@as(u8, 11), bytes[1]);
            try std.testing.expectEqual(@as(u8, if (fail_body) 0 else 22), bytes[5]);
            inline for (.{ 0, 2, 3, 4, 6, 7 }) |index| {
                try std.testing.expectEqual(@as(u8, 0), bytes[index]);
            }
        } else {
            try std.testing.expect(state.pooled == null);
        }
    }
}

/// Check emitted code through real allocations and the active jpp dispatcher.
/// `run` has the generated(comptime ctx, state, failAcquire, failBody) signature.
pub fn checkRun(comptime run: anytype) !void {
    inline for (.{ false, true }) |fail_body| {
        try checkCase(run, .{Default}, false, false, fail_body);
        try checkCase(run, .{ Pool, Default }, true, false, fail_body);
        try checkCase(run, .{ Default, Pool }, false, false, fail_body);
    }
    try checkCase(run, .{Default}, false, true, false);
    try checkCase(run, .{ Pool, Default }, true, true, false);
    try checkCase(run, .{ Default, Pool }, false, true, false);
}
