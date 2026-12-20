// SPDX-License-Identifier: Apache-2.0

//! Tests of the reports over scores written by hand, so that they do not need the parser.
const std = @import("std");
const score = @import("score");
const baseline = @import("baseline");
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

test "the JSON report holds the limits, and each container with its units" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var output: std.Io.Writer.Allocating = .init(testing.allocator);
    defer output.deinit();
    try report.write_json(&output.writer, arena, &files, .{ .unit_limit = 2 }, "0.0.0");
    const text = output.written();

    // A line for each member, two blanks a level, and `null` for a limit that is not set.
    try testing.expect(std.mem.startsWith(u8, text,
        \\{
        \\  "tool": "hairball",
        \\  "version": "0.0.0",
        \\  "limits": {
        \\    "unit": 2,
        \\    "module": null
        \\  },
        \\  "summary": {
        \\
    ));
    try testing.expect(std.mem.indexOf(u8, text,
        \\      "containers": [
        \\        {
        \\          "kind": "module",
        \\          "name": "decoder",
        \\
    ) != null);
    // The first unit is over the limit of 2.
    try testing.expect(std.mem.indexOf(u8, text,
        \\              "kind": "always_comb",
        \\              "name": "p_decode",
        \\              "line": 3,
        \\              "score": 3,
        \\              "over_limit": true,
        \\
    ) != null);
    try testing.expect(std.mem.endsWith(u8, text, "\n  ]\n}\n"));
}

test "a name that is not UTF-8 is a string in the JSON report" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const units = [_]score.Unit{.{ .kind = .task, .name = "se\xffnd", .line = 2, .score = 0, .increments = &.{} }};
    const containers = [_]score.Container{
        .{ .kind = .module, .name = "t\xffop", .line = 1, .score = 0, .max_unit = 0, .units = &units },
    };
    const odd = [_]score.FileScore{.{ .path = "rtl/\xff.sv", .score = 0, .containers = &containers, .unparsed = &.{} }};
    var output: std.Io.Writer.Allocating = .init(testing.allocator);
    defer output.deinit();
    try report.write_json(&output.writer, arena_state.allocator(), &odd, .{}, "0.0.0");
    for ([_][]const u8{ "\"path\": \"rtl/\u{fffd}.sv\",", "\"name\": \"t\u{fffd}op\",", "\"name\": \"se\u{fffd}nd\"," }) |part| {
        try testing.expect(std.mem.indexOf(u8, output.written(), part) != null);
    }
}

/// A line of a baseline for a unit of the decoder.
fn decoder_entry(kind: score.UnitKind, name: []const u8, value: u32, line: u32) baseline.Entry {
    return .{
        .path = "decoder.sv",
        .container_kind = .module,
        .container_name = "decoder",
        .unit_kind = kind,
        .unit_name = name,
        .score = value,
        .line = line,
    };
}

test "a baseline covers a score over the limit, and each stale line is a finding" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    // With a limit of 0, p_decode (3) and the scope (1) are over it. The baseline has
    // p_decode as it is, the scope at 2, and a task that is gone.
    const items = try baseline.current(arena, &files, &.{"decoder.sv"}, .{ .unit = 0 });
    var comparison = try baseline.compare(arena, &.{
        decoder_entry(.always_comb, "p_decode", 3, 5),
        decoder_entry(.scope, "", 2, 6),
        decoder_entry(.task, "send", 4, 7),
    }, items);
    comparison.file = "base.txt";
    const options: report.Options = .{ .unit_limit = 0, .baseline = &comparison };

    const summary = report.summarize(&files, options);
    try testing.expectEqual(@as(u32, 2), summary.units_over_limit);
    try testing.expectEqual(@as(u32, 2), summary.units_in_baseline);
    try testing.expectEqual(@as(u32, 2), summary.baseline_stale);
    try testing.expectEqual(@as(u32, 2), summary.findings());
    // Without the baseline, the two units are the findings.
    try testing.expectEqual(@as(u32, 2), report.summarize(&files, .{ .unit_limit = 0 }).findings());

    var output: std.Io.Writer.Allocating = .init(arena);
    try report.write_table(&output.writer, arena, &files, options);
    const table = output.written();
    try testing.expect(std.mem.indexOf(u8, table, "[unit-score]") == null);
    try testing.expect(std.mem.endsWith(u8, table,
        \\rtl/decoder.sv:1: error: [baseline] module scope in module decoder scored 1, and the baseline records 2
        \\base.txt:7: error: [baseline] task send in module decoder of decoder.sv is recorded at 4 and is no longer over the limit
        \\
        \\1 files, 1 containers, 3 units, score 4, highest unit 3
        \\2 units over the limit of 0, 2 of them in the baseline
        \\2 lines of the baseline are out of date; --write-baseline writes it again
        \\
    ));
}

test "a score that the baseline has lower, or has no line for, is a finding" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const items = try baseline.current(arena, &files, &.{"decoder.sv"}, .{ .unit = 0 });
    const comparison = try baseline.compare(arena, &.{decoder_entry(.always_comb, "p_decode", 2, 5)}, items);
    const options: report.Options = .{ .unit_limit = 0, .baseline = &comparison };
    try testing.expectEqual(@as(u32, 2), report.summarize(&files, options).findings());
    try testing.expectEqual(@as(u32, 0), report.summarize(&files, options).units_in_baseline);

    var output: std.Io.Writer.Allocating = .init(arena);
    try report.write_table(&output.writer, arena, &files, options);
    const table = output.written();
    try testing.expect(std.mem.indexOf(u8, table, "always_comb p_decode in module decoder scored 3 (max 0, the baseline records 2)\n") != null);
    try testing.expect(std.mem.indexOf(u8, table, "module scope in module decoder scored 1 (max 0, not in the baseline)\n") != null);
    try testing.expect(std.mem.indexOf(u8, table, "2 units over the limit of 0, 0 of them in the baseline\n") != null);
}

test "the label of a baseline line names the unit and its container" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try testing.expectEqualStrings("always_comb p_decode in module decoder", try report.entry_label(arena, &decoder_entry(.always_comb, "p_decode", 3, 0)));
    try testing.expectEqualStrings("always_ff in module decoder", try report.entry_label(arena, &decoder_entry(.always_ff, "", 3, 0)));
    try testing.expectEqualStrings("module scope in module decoder", try report.entry_label(arena, &decoder_entry(.scope, "", 3, 0)));
    var total = decoder_entry(.scope, "", 9, 0);
    total.unit_kind = null;
    try testing.expectEqualStrings("module decoder", try report.entry_label(arena, &total));
    total.container_kind = .file;
    total.container_name = "";
    try testing.expectEqualStrings("file", try report.entry_label(arena, &total));
}
