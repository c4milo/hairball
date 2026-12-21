// SPDX-License-Identifier: Apache-2.0

//! Tests of what a waiver means for a limit, a baseline and each report, over scores written
//! by hand, so that they do not need the parser.
const std = @import("std");
const score = @import("score");
const baseline = @import("baseline");
const report = @import("report.zig");

const Allocator = std.mem.Allocator;
const testing = std.testing;

/// With a limit of 15: a waiver that holds, one that allows less than the score, one that the
/// unit does not need, and a unit with none.
const units = [_]score.Unit{
    .{
        .kind = .always_ff,
        .name = "",
        .line = 11,
        .score = 45,
        .increments = &.{},
        .waiver = .{ .line = 10, .max = 45, .reason = "a table of the \xffspec" },
    },
    .{
        .kind = .always_comb,
        .name = "p_next",
        .line = 21,
        .score = 31,
        .increments = &.{},
        .waiver = .{ .line = 20, .max = 30, .reason = "one deep path" },
    },
    .{
        .kind = .function,
        .name = "parity",
        .line = 31,
        .score = 15,
        .increments = &.{},
        .waiver = .{ .line = 30, .max = 99, .reason = "was long" },
    },
    .{ .kind = .always_ff, .name = "", .line = 41, .score = 20, .increments = &.{} },
};

const containers = [_]score.Container{
    .{ .kind = .module, .name = "uart", .line = 1, .score = 111, .max_unit = 45, .units = &units },
};

const files = [_]score.FileScore{.{
    .path = "rtl/uart.sv",
    .score = 111,
    .containers = &containers,
    .unparsed = &.{},
    .waiver_faults = &.{ .{ .line = 5, .cause = .no_reason }, .{ .line = 35, .cause = .no_unit } },
}};

const limited: report.Options = .{ .unit_limit = 15 };

fn holds(text: []const u8, part: []const u8) !void {
    errdefer std.debug.print("not in the report: {s}\n{s}\n", .{ part, text });
    try testing.expect(std.mem.indexOf(u8, text, part) != null);
}

test "a waiver covers a score up to its number, and one that is not needed is a finding" {
    const summary = report.summarize(&files, limited);
    try testing.expectEqual(@as(u32, 3), summary.units_over_limit);
    try testing.expectEqual(@as(u32, 1), summary.units_waived);
    // The unit at the limit needs none, and two comments are the waiver of no unit.
    try testing.expectEqual(@as(u32, 3), summary.waivers_stale);
    try testing.expectEqual(@as(u32, 5), summary.findings());
}

test "a run with no limit for a unit says nothing about the waivers" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const options: report.Options = .{ .container_limit = 200 };
    try testing.expectEqual(@as(u32, 0), report.summarize(&files, options).findings());
    try testing.expectEqual(@as(usize, 0), (try report.findings.over_limit(arena_state.allocator(), &files, options)).len);
}

test "a waiver is for its unit and not for the total of the container" {
    try testing.expectEqual(@as(u32, 1), report.summarize(&files, .{ .container_limit = 110 }).findings());
}

test "the table has each unit, and the findings are in the order of the lines" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var output: std.Io.Writer.Allocating = .init(arena);
    try report.write_table(&output.writer, arena, &files, limited);
    try holds(output.written(), "   45  always_ff           module uart  rtl/uart.sv:11\n");
    try testing.expect(std.mem.endsWith(u8, output.written(),
        \\
        \\rtl/uart.sv:21: error: [unit-score] always_comb p_next in module uart scored 31 (max 15, the waiver on line 20 allows 30)
        \\rtl/uart.sv:41: error: [unit-score] always_ff in module uart scored 20 (max 15)
        \\rtl/uart.sv:5: error: [waiver] the waiver has no reason; write `hairball: allow N, the reason`
        \\rtl/uart.sv:30: error: [waiver] function parity in module uart scored 15 and needs no waiver (max 15)
        \\rtl/uart.sv:35: error: [waiver] the waiver covers nothing: the next line of code does not start a unit
        \\
        \\1 files, 1 containers, 4 units, score 111, highest unit 45
        \\3 units over the limit of 15, 1 of them waived
        \\
    ));
}

test "the explain report gives the reason of a waiver, and lists the ones that do not hold" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var output: std.Io.Writer.Allocating = .init(arena);
    try report.write_explain(&output.writer, arena, &files, limited);
    const text = output.written();
    try holds(text, "always_comb p_next  line 21  score 31  (over the limit of 15, the waiver on line 20 allows 30: one deep path)\n");
    try holds(text, "function parity  line 31  score 15\n");
    try holds(text, "always_ff  line 41  score 20  (over the limit of 15)\n");
    try testing.expectEqual(@as(usize, 3), std.mem.count(u8, text, ": error: [waiver] "));
}

test "the JSON report has the waiver of each unit" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var output: std.Io.Writer.Allocating = .init(arena);
    try report.write_json(&output.writer, arena, &files, limited, "0.0.0");
    const text = output.written();
    try holds(text,
        \\              "waived": true,
        \\              "waiver": {
        \\                "line": 10,
        \\                "max": 45,
    );
    // A byte that is no UTF-8 is replaced, as in a name.
    try holds(text, "\"reason\": \"a table of the \u{fffd}spec\"\n");
    try testing.expectEqual(@as(usize, 1), std.mem.count(u8, text, "\"waived\": true,"));
    try testing.expectEqual(@as(usize, 1), std.mem.count(u8, text, "\"waiver\": null,"));
    try holds(text, "\"units_waived\": 1,\n    \"waivers_stale\": 3\n");
    try holds(text,
        \\        {
        \\          "line": 5,
        \\          "cause": "no_reason"
        \\        },
    );
}

test "a unit with a waiver takes no line of a baseline" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const entry: baseline.Entry = .{
        .path = "uart.sv",
        .container_kind = .module,
        .container_name = "uart",
        .unit_kind = .always_ff,
        .unit_name = "",
        .score = 45,
        .line = 5,
    };
    var other = entry;
    other.score = 20;
    other.line = 6;
    const items = try baseline.current(arena, &files, &.{"uart.sv"}, .{ .unit = 15 });
    var comparison = try baseline.compare(arena, &.{ entry, other }, items);
    comparison.file = "base.txt";
    const options: report.Options = .{ .unit_limit = 15, .baseline = &comparison };

    // The block with no waiver keeps its line, and the line of the other block is left over.
    const summary = report.summarize(&files, options);
    try testing.expectEqual(@as(u32, 1), summary.units_in_baseline);
    try testing.expectEqual(@as(u32, 1), summary.units_waived);
    try testing.expectEqual(@as(u32, 1), summary.baseline_stale);
    var output: std.Io.Writer.Allocating = .init(arena);
    try report.write_table(&output.writer, arena, &files, options);
    try holds(output.written(), "base.txt:5: error: [baseline] always_ff in module uart of uart.sv is recorded at 45 and now has a waiver\n");
    // The unit that scores more than its waiver allows is about the waiver, not the baseline.
    try holds(output.written(), "scored 31 (max 15, the waiver on line 20 allows 30)\n");
    try holds(output.written(), "3 units over the limit of 15, 1 of them waived, 1 of them in the baseline\n");
}

test "the SARIF report has a result for each finding about a waiver, and none for a waived unit" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var output: std.Io.Writer.Allocating = .init(arena);
    try report.write_sarif(&output.writer, arena, &files, limited, "0.0.0");
    const text = output.written();
    try testing.expectEqual(@as(usize, 3), std.mem.count(u8, text, "\"ruleId\": \"waiver\",\n          \"ruleIndex\": 4,\n          \"level\": \"error\","));
    try testing.expectEqual(@as(usize, 2), std.mem.count(u8, text, "\"ruleId\": \"unit-score\","));
    try testing.expect(std.mem.indexOf(u8, text, "scored 45") == null);
}
