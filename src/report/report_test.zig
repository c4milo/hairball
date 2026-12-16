// SPDX-License-Identifier: Apache-2.0

//! Tests of the reports over scores written by hand, so that they do not need the parser.
const std = @import("std");
const score = @import("score");
const report = @import("report.zig");

const testing = std.testing;

const decoder_increments = [_]score.Increment{
    .{ .line = 4, .cost = 1, .nesting = 0, .what = "if" },
    .{ .line = 5, .cost = 2, .nesting = 1, .what = "case" },
};

const decoder_units = [_]score.Unit{
    .{ .kind = .always_comb, .name = "p_decode", .line = 3, .score = 3, .increments = &decoder_increments },
    .{ .kind = .assign, .name = "ready", .line = 9, .score = 0, .increments = &.{} },
    .{ .kind = .scope, .name = "", .line = 1, .score = 1, .increments = &.{
        .{ .line = 11, .cost = 1, .nesting = 0, .what = "generate if" },
    } },
};

const decoder_containers = [_]score.Container{
    .{ .kind = .module, .name = "decoder", .line = 1, .score = 4, .max_unit = 3, .units = &decoder_units },
};

const files = [_]score.FileScore{
    .{ .path = "rtl/decoder.sv", .score = 4, .containers = &decoder_containers, .unparsed = &.{} },
};

test "summarize counts the units and the scores over a limit" {
    const summary = report.summarize(&files, .{ .unit_limit = 2, .container_limit = 4 });
    try testing.expectEqual(@as(u32, 1), summary.files);
    try testing.expectEqual(@as(u32, 1), summary.containers);
    try testing.expectEqual(@as(u32, 3), summary.units);
    try testing.expectEqual(@as(u32, 4), summary.score);
    try testing.expectEqual(@as(u32, 3), summary.max_unit);
    try testing.expectEqual(@as(u32, 1), summary.units_over_limit);
    try testing.expectEqual(@as(u32, 0), summary.containers_over_limit);
}

test "the total of a run stops at the largest number of its type" {
    const score_max = std.math.maxInt(u32);
    const huge = [_]score.FileScore{
        .{ .path = "a.sv", .score = score_max, .containers = &.{}, .unparsed = &.{} },
        .{ .path = "b.sv", .score = 1, .containers = &.{}, .unparsed = &.{} },
    };
    const summary = report.summarize(&huge, .{});
    try testing.expectEqual(@as(u32, 2), summary.files);
    try testing.expectEqual(@as(u32, score_max), summary.score);
}

test "a score equal to the limit passes" {
    try testing.expect(!report.is_over(15, 15));
    try testing.expect(report.is_over(16, 15));
    try testing.expect(!report.is_over(1000, null));
}

test "labels name the kind and then the name" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const container = &decoder_containers[0];
    try testing.expectEqualStrings("always_comb p_decode", try report.unit_label(arena, &decoder_units[0], container));
    try testing.expectEqualStrings("assign ready", try report.unit_label(arena, &decoder_units[1], container));
    try testing.expectEqualStrings("module scope", try report.unit_label(arena, &decoder_units[2], container));
    try testing.expectEqualStrings("module decoder", try report.container_label(arena, container));
}

test "the table ranks the units and reports each score over a limit" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var output: std.Io.Writer.Allocating = .init(testing.allocator);
    defer output.deinit();
    try report.write_table(&output.writer, arena_state.allocator(), &files, .{ .unit_limit = 2 });
    try testing.expectEqualStrings(
        \\SCORE  UNIT                  CONTAINER       LOCATION
        \\    3  always_comb p_decode  module decoder  rtl/decoder.sv:3
        \\    1  module scope          module decoder  rtl/decoder.sv:1
        \\
        \\TOTAL  UNITS    MAX  CONTAINER       LOCATION
        \\    4      3      3  module decoder  rtl/decoder.sv:1
        \\
        \\rtl/decoder.sv:3: error: [unit-score] always_comb p_decode in module decoder scored 3 (max 2)
        \\
        \\1 files, 1 containers, 3 units, score 4, highest unit 3
        \\1 units over the limit of 2
        \\
    , output.written());
}

test "the explain report lists each increment" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var output: std.Io.Writer.Allocating = .init(testing.allocator);
    defer output.deinit();
    try report.write_explain(&output.writer, arena_state.allocator(), &files, .{});
    try testing.expectEqualStrings(
        \\rtl/decoder.sv  score 4
        \\  module decoder  line 1  score 4
        \\    always_comb p_decode  line 3  score 3
        \\      line 4  +1  if
        \\      line 5  +2  case  (nesting 1)
        \\    module scope  line 1  score 1
        \\      line 11  +1  generate if
        \\
        \\
    , output.written());
}

test "the explain report marks each score over its limit" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var output: std.Io.Writer.Allocating = .init(testing.allocator);
    defer output.deinit();
    const options: report.Options = .{ .unit_limit = 2, .container_limit = 3 };
    try report.write_explain(&output.writer, arena_state.allocator(), &files, options);
    try testing.expectEqualStrings(
        \\rtl/decoder.sv  score 4
        \\  module decoder  line 1  score 4  (over the limit of 3)
        \\    always_comb p_decode  line 3  score 3  (over the limit of 2)
        \\      line 4  +1  if
        \\      line 5  +2  case  (nesting 1)
        \\    module scope  line 1  score 1
        \\      line 11  +1  generate if
        \\
        \\
    , output.written());
}

test "a container that scores 0 is listed only with all" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const wires_units = [_]score.Unit{
        .{ .kind = .assign, .name = "valid", .line = 22, .score = 0, .increments = &.{} },
    };
    const wires: score.Container = .{
        .kind = .module,
        .name = "wires",
        .line = 20,
        .score = 0,
        .max_unit = 0,
        .units = &wires_units,
    };
    const with_wires = [_]score.FileScore{.{
        .path = "rtl/decoder.sv",
        .score = 4,
        .containers = &(decoder_containers ++ [_]score.Container{wires}),
        .unparsed = &.{},
    }};

    inline for (.{ report.write_explain, report.write_table }) |write| {
        var plain: std.Io.Writer.Allocating = .init(testing.allocator);
        defer plain.deinit();
        try write(&plain.writer, arena, &with_wires, .{});
        try testing.expect(std.mem.indexOf(u8, plain.written(), "module decoder") != null);
        try testing.expect(std.mem.indexOf(u8, plain.written(), "module wires") == null);

        var all: std.Io.Writer.Allocating = .init(testing.allocator);
        defer all.deinit();
        try write(&all.writer, arena, &with_wires, .{ .all = true });
        try testing.expect(std.mem.indexOf(u8, all.written(), "module wires") != null);
    }
}

test "the JSON report parses and holds the limits" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var output: std.Io.Writer.Allocating = .init(testing.allocator);
    defer output.deinit();
    try report.write_json(&output.writer, arena, &files, .{ .unit_limit = 2 }, "0.0.0");

    const parsed = try std.json.parseFromSliceLeaky(std.json.Value, arena, output.written(), .{});
    const root = parsed.object;
    try testing.expectEqualStrings("hairball", root.get("tool").?.string);
    try testing.expectEqual(@as(i64, 2), root.get("limits").?.object.get("unit").?.integer);
    try testing.expect(root.get("limits").?.object.get("module").? == .null);
    const container = root.get("files").?.array.items[0].object.get("containers").?.array.items[0].object;
    try testing.expectEqualStrings("module", container.get("kind").?.string);
    const unit = container.get("units").?.array.items[0].object;
    try testing.expect(unit.get("over_limit").?.bool);
    try testing.expectEqual(@as(i64, 3), unit.get("score").?.integer);
}
