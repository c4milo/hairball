// SPDX-License-Identifier: Apache-2.0

//! Tests of the limits of the scorer: a tree just under the depth limit, a tree over it, and a
//! score at the largest number of its type.
const std = @import("std");
const score = @import("score.zig");
const constants = @import("constants.zig");
const result = @import("score_result.zig");
const Waivers = @import("score_waivers.zig").Waivers;
const walk = @import("score_walker.zig");

const testing = std.testing;
const Allocator = std.mem.Allocator;

/// The most levels of the tree that are around the deep part of a `Deep` text: the module, the
/// block and the statement that hold it.
const levels_around_max = 32;

/// How many parentheses are around the event in the test of a deep event list. Without a limit,
/// the search for an edge in a list this deep takes more than `constants.stack_len` bytes.
const event_depth_far = 262_144;

const score_max = std.math.maxInt(u32);

const module_head = "module t(input logic clk, a, b, c, output logic y);\n";
const assign_head = module_head ++ "  assign y = ";
const assign_tail = ";\nendmodule\n";

/// How the score of a `Deep` text follows from the count of its parts.
const Cost = union(enum) {
    /// The same score for each count.
    fixed: u32,
    /// Each part costs 1.
    flat,
    /// Each part costs 1, and 1 more for each part around it.
    nested,
};

/// A source text whose tree is deeper with each part: `head`, then `open` once for each part,
/// `middle`, `close` once for each part, and `tail`.
const Deep = struct {
    name: []const u8,
    head: []const u8,
    open: []const u8,
    middle: []const u8,
    close: []const u8 = "",
    tail: []const u8,
    /// The levels of the tree that one part adds.
    levels: u32,
    cost: Cost,

    fn text(deep: *const Deep, arena: Allocator, count: u32) Allocator.Error![]const u8 {
        var source: std.ArrayList(u8) = .empty;
        try source.appendSlice(arena, deep.head);
        for (0..count) |_| try source.appendSlice(arena, deep.open);
        try source.appendSlice(arena, deep.middle);
        for (0..count) |_| try source.appendSlice(arena, deep.close);
        try source.appendSlice(arena, deep.tail);
        return source.items;
    }

    fn score_of(deep: *const Deep, count: u32) u32 {
        return switch (deep.cost) {
            .fixed => |fixed| fixed,
            .flat => count,
            .nested => count * (count + 1) / 2,
        };
    }
};

const deeps = [_]Deep{
    .{
        .name = "run of ||",
        .head = assign_head,
        .open = "a || ",
        .middle = "a",
        .tail = assign_tail,
        .levels = 1,
        .cost = .{ .fixed = 1 },
    },
    .{
        .name = "run of | in a condition",
        .head = module_head ++ "  always_comb begin\n    y = 1'b0;\n    if (",
        .open = "a | ",
        .middle = "a",
        .tail = ") y = 1'b1;\n  end\nendmodule\n",
        .levels = 1,
        .cost = .{ .fixed = 2 },
    },
    .{
        .name = "chain of ? :",
        .head = assign_head,
        .open = "a ? b : ",
        .middle = "c",
        .tail = assign_tail,
        .levels = 2,
        .cost = .flat,
    },
    .{
        .name = "nested if",
        .head = module_head ++ "  always_comb begin\n    y = 1'b0;\n",
        .open = "    if (a) begin\n",
        .middle = "    y = 1'b1;\n",
        .close = "    end\n",
        .tail = "  end\nendmodule\n",
        .levels = 8,
        .cost = .nested,
    },
    .{
        .name = "parentheses",
        .head = assign_head,
        .open = "(",
        .middle = "a || b",
        .close = ")",
        .tail = assign_tail,
        .levels = 3,
        .cost = .{ .fixed = 1 },
    },
    .{
        // The test of a reset frame may be negated any number of times (section 4.5).
        .name = "negations of a reset",
        .head = module_head ++ "  always_ff @(posedge clk) begin\n    if (",
        .open = "!(",
        .middle = "a",
        .close = ")",
        .tail = ") y <= 1'b0;\n    else y <= b;\n  end\nendmodule\n",
        .levels = 3,
        .cost = .{ .fixed = 0 },
    },
    .{
        .name = "event list",
        .head = module_head ++ "  always @(",
        .open = "a or ",
        .middle = "a",
        .tail = ") begin\n    y = a;\n  end\nendmodule\n",
        .levels = 1,
        .cost = .{ .fixed = 0 },
    },
    .{
        .name = "nested generate if",
        .head = module_head ++ "  generate\n",
        .open = "  if (1) begin\n",
        .middle = "  assign y = a;\n",
        .close = "  end\n",
        .tail = "  endgenerate\nendmodule\n",
        .levels = 3,
        .cost = .nested,
    },
};

const Fixture = struct {
    arena_state: std.heap.ArenaAllocator,
    engine: score.Engine,

    fn init() !Fixture {
        return .{
            .arena_state = .init(testing.allocator),
            .engine = try score.Engine.init(testing.allocator),
        };
    }

    fn deinit(fixture: *Fixture) void {
        fixture.engine.deinit();
        fixture.arena_state.deinit();
    }

    fn score_deep(fixture: *Fixture, deep: *const Deep, count: u32) !score.FileScore {
        const arena = fixture.arena_state.allocator();
        return fixture.engine.score(arena, deep.name, try deep.text(arena, count));
    }
};

test "a tree just under the depth limit has a score" {
    var fixture: Fixture = try .init();
    defer fixture.deinit();
    for (&deeps) |*deep| {
        errdefer std.debug.print("deep: {s}\n", .{deep.name});
        const count = (constants.tree_depth_max - levels_around_max) / deep.levels;
        const file = try fixture.score_deep(deep, count);
        try testing.expectEqual(@as(usize, 0), file.unparsed.len);
        try testing.expectEqual(deep.score_of(count), file.score);
    }
}

test "a tree over the depth limit has no score, and the next file has one" {
    var fixture: Fixture = try .init();
    defer fixture.deinit();
    for (&deeps) |*deep| {
        errdefer std.debug.print("deep: {s}\n", .{deep.name});
        // The deep part alone has as many levels as the limit.
        const count = constants.tree_depth_max / deep.levels;
        try testing.expectError(error.TreeTooDeep, fixture.score_deep(deep, count));
        const next = try fixture.score_deep(deep, 1);
        try testing.expectEqual(deep.score_of(1), next.score);
    }
}

test "an event list far over the depth limit has no score" {
    var fixture: Fixture = try .init();
    defer fixture.deinit();
    const deep: Deep = .{
        .name = "parentheses around an event",
        .head = module_head ++ "  always @(",
        .open = "(",
        .middle = "posedge clk",
        .close = ")",
        .tail = ") y <= a;\nendmodule\n",
        .levels = 1,
        .cost = .{ .fixed = 0 },
    };
    try testing.expectEqual(@as(u32, 0), (try fixture.score_deep(&deep, 1)).score);
    try testing.expectError(error.TreeTooDeep, fixture.score_deep(&deep, event_depth_far));
}

test "code with no score may be deeper than the depth limit" {
    var fixture: Fixture = try .init();
    defer fixture.deinit();
    // The walk does not go down into an assertion (section 4.7).
    const deep: Deep = .{
        .name = "run of || in an assertion",
        .head = module_head ++ "  assert property (@(posedge clk) ",
        .open = "a || ",
        .middle = "a",
        .tail = ");\nendmodule\n",
        .levels = 1,
        .cost = .{ .fixed = 0 },
    };
    const file = try fixture.score_deep(&deep, constants.tree_depth_max * 2);
    try testing.expectEqual(@as(usize, 0), file.unparsed.len);
    try testing.expectEqual(@as(u32, 0), file.score);
}

test "a score stops at the largest number of its type" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    // A file with a score this high holds megabytes of nested `ifdef`, so the test charges by
    // hand. Nothing here reads the cursor.
    var walker: walk.Walker = .{ .arena = arena, .source = "", .tags = &.{}, .cursor = undefined };
    for ([_]u32{ 1, 2 }) |line| {
        try walker.containers.append(arena, .{ .kind = .module, .name = "", .line = line });
        try walker.open_containers.append(arena, line - 1);
        for (0..2) |_| {
            const before = try walker.open_unit(.always_comb, "", line);
            defer walker.close_unit(before);
            // One charge of the highest cost, and one more.
            try walker.structural(line, score_max - 1, "if");
            try walker.structural(line, 0, "if");
        }
        _ = walker.open_containers.pop();
    }
    var waivers: Waivers = .{ .arena = walker.arena };
    const file = try result.finish(&walker, "test.sv", &waivers);
    try testing.expectEqual(@as(u32, score_max), file.score);
    try testing.expectEqual(@as(usize, 2), file.containers.len);
    for (file.containers) |container| {
        try testing.expectEqual(@as(u32, score_max), container.score);
        try testing.expectEqual(@as(u32, score_max), container.max_unit);
        try testing.expectEqual(@as(usize, 2), container.units.len);
        for (container.units) |unit| try testing.expectEqual(@as(u32, score_max), unit.score);
    }
}
