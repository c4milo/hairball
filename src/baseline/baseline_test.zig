// SPDX-License-Identifier: Apache-2.0

//! Tests of the baseline over scores and files written by hand, so that they need no parser
//! and no disk.
const std = @import("std");
const score = @import("score");
const baseline = @import("baseline.zig");

const testing = std.testing;
const Entry = baseline.Entry;

/// A UART receiver with two `always_ff` blocks with no label, a function and a block with a
/// label. With a unit limit of 15, three of its units are over the limit.
const uart_units = [_]score.Unit{
    .{ .kind = .scope, .name = "", .line = 1, .score = 2, .increments = &.{} },
    .{ .kind = .always_ff, .name = "", .line = 10, .score = 45, .increments = &.{} },
    .{ .kind = .always_ff, .name = "", .line = 60, .score = 20, .increments = &.{} },
    .{ .kind = .always_ff, .name = "", .line = 90, .score = 3, .increments = &.{} },
    .{ .kind = .function, .name = "parity", .line = 100, .score = 16, .increments = &.{} },
    .{ .kind = .always_comb, .name = "p_next", .line = 120, .score = 15, .increments = &.{} },
};

const uart_containers = [_]score.Container{
    .{ .kind = .module, .name = "uart_rx", .line = 1, .score = 101, .max_unit = 45, .units = &uart_units },
};

const uart_files = [_]score.FileScore{
    .{ .path = "./rtl/uart_rx.sv", .score = 101, .containers = &uart_containers, .unparsed = &.{} },
};

const uart_paths = [_][]const u8{"rtl/uart_rx.sv"};

const limits: baseline.Limits = .{ .unit = 15, .container = null };

fn uart_entry(kind: ?score.UnitKind, name: []const u8, value: u32) Entry {
    return .{
        .path = "rtl/uart_rx.sv",
        .container_kind = .module,
        .container_name = "uart_rx",
        .unit_kind = kind,
        .unit_name = name,
        .score = value,
    };
}

/// The lines of a baseline, in the order that `compare` takes them in.
fn sorted(arena: std.mem.Allocator, entries: []const Entry) ![]const Entry {
    const copy = try arena.dupe(Entry, entries);
    std.mem.sort(Entry, copy, {}, baseline.entry_before);
    return copy;
}

test "the units over the limit of a run, in the order of the file" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const items = try baseline.current(arena_state.allocator(), &uart_files, &uart_paths, limits);
    try testing.expectEqual(@as(usize, 3), items.len);
    // By kind, and the highest score of a kind first. A score equal to the limit is left out.
    try testing.expectEqual(score.UnitKind.always_ff, items[0].entry.unit_kind.?);
    try testing.expectEqual(@as(u32, 45), items[0].entry.score);
    try testing.expectEqual(@as(u32, 20), items[1].entry.score);
    try testing.expectEqualStrings("parity", items[2].entry.unit_name);
    // The entry has the path from the baseline, and the item keeps the path of the run.
    try testing.expectEqualStrings("rtl/uart_rx.sv", items[0].entry.path);
    try testing.expectEqualStrings("./rtl/uart_rx.sv", items[0].source_path);
    try testing.expectEqual(@as(u32, 10), items[0].line);
    try testing.expectEqual(@intFromPtr(&uart_units[1]), items[0].address);
}

test "a container over its limit is an item with no unit kind" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const items = try baseline.current(arena_state.allocator(), &uart_files, &uart_paths, .{ .unit = null, .container = 100 });
    try testing.expectEqual(@as(usize, 1), items.len);
    try testing.expectEqual(@as(?score.UnitKind, null), items[0].entry.unit_kind);
    try testing.expectEqualStrings("total", items[0].entry.kind_label());
    try testing.expectEqual(@as(u32, 101), items[0].entry.score);
    try testing.expectEqual(@intFromPtr(&uart_containers[0]), items[0].address);
    const none = try baseline.current(arena_state.allocator(), &uart_files, &uart_paths, .{ .unit = null, .container = 101 });
    try testing.expectEqual(@as(usize, 0), none.len);
}

test "a baseline of the same run holds, wherever the lines of the units are" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const items = try baseline.current(arena, &uart_files, &uart_paths, limits);
    const recorded = try sorted(arena, &.{
        uart_entry(.always_ff, "", 20),
        uart_entry(.function, "parity", 16),
        uart_entry(.always_ff, "", 45),
    });
    const comparison = try baseline.compare(arena, recorded, items);
    try testing.expectEqual(@as(usize, 0), comparison.stale.len);
    try testing.expectEqual(@as(?u32, 45), comparison.unit_allowance(&uart_units[1]));
    try testing.expectEqual(@as(?u32, 20), comparison.unit_allowance(&uart_units[2]));
    try testing.expectEqual(@as(?u32, 16), comparison.unit_allowance(&uart_units[4]));
    // A unit under the limit has no line and needs none.
    try testing.expectEqual(@as(?u32, null), comparison.unit_allowance(&uart_units[3]));
}

test "a unit that got worse has a lower line, and a new unit has none" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const items = try baseline.current(arena, &uart_files, &uart_paths, limits);
    // The baseline had the first block at 40, and no function.
    const recorded = try sorted(arena, &.{ uart_entry(.always_ff, "", 40), uart_entry(.always_ff, "", 20) });
    const comparison = try baseline.compare(arena, recorded, items);
    try testing.expectEqual(@as(usize, 0), comparison.stale.len);
    try testing.expectEqual(@as(?u32, 40), comparison.unit_allowance(&uart_units[1]));
    try testing.expectEqual(@as(?u32, 20), comparison.unit_allowance(&uart_units[2]));
    try testing.expectEqual(@as(?u32, null), comparison.unit_allowance(&uart_units[4]));
}

test "a unit that got better leaves its line stale" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const items = try baseline.current(arena, &uart_files, &uart_paths, limits);
    // The baseline had the first block at 50, the function at 30, and a task that is gone.
    const recorded = try sorted(arena, &.{
        uart_entry(.always_ff, "", 50),
        uart_entry(.always_ff, "", 20),
        uart_entry(.function, "parity", 30),
        uart_entry(.task, "send", 18),
    });
    const comparison = try baseline.compare(arena, recorded, items);
    try testing.expectEqual(@as(usize, 3), comparison.stale.len);
    // In the order of the file: always_ff, function, task.
    try testing.expectEqual(@as(u32, 50), comparison.stale[0].entry.score);
    try testing.expectEqual(@as(u32, 45), comparison.stale[0].now.?.entry.score);
    try testing.expectEqual(@as(u32, 10), comparison.stale[0].now.?.line);
    try testing.expectEqualStrings("parity", comparison.stale[1].entry.unit_name);
    try testing.expectEqual(@as(u32, 16), comparison.stale[1].now.?.entry.score);
    try testing.expectEqualStrings("send", comparison.stale[2].entry.unit_name);
    try testing.expect(comparison.stale[2].now == null);
    // The unit passes: its line is higher than its score.
    try testing.expectEqual(@as(?u32, 50), comparison.unit_allowance(&uart_units[1]));
}

test "a unit that did not change keeps its line when another of its group changed" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const items = try baseline.current(arena, &uart_files, &uart_paths, limits);
    // The block that scores 20 was at 60 and is now the lower of the two. By rank alone the
    // block at 45 would take the line of 60 and look better than it was.
    const recorded = try sorted(arena, &.{ uart_entry(.always_ff, "", 60), uart_entry(.always_ff, "", 45), uart_entry(.function, "parity", 16) });
    const comparison = try baseline.compare(arena, recorded, items);
    try testing.expectEqual(@as(?u32, 45), comparison.unit_allowance(&uart_units[1]));
    try testing.expectEqual(@as(?u32, 60), comparison.unit_allowance(&uart_units[2]));
    try testing.expectEqual(@as(usize, 1), comparison.stale.len);
    try testing.expectEqual(@as(u32, 60), comparison.stale[0].entry.score);
    try testing.expectEqual(@as(u32, 60), comparison.stale[0].now.?.line);
}

test "two blocks of one group that trade their scores pass" {
    // What the design gives up for having no name for a block: the module is no worse than
    // the baseline says, and the baseline cannot tell which block has which score.
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const traded_units = [_]score.Unit{
        .{ .kind = .always_ff, .name = "", .line = 10, .score = 20, .increments = &.{} },
        .{ .kind = .always_ff, .name = "", .line = 60, .score = 45, .increments = &.{} },
    };
    const traded_containers = [_]score.Container{
        .{ .kind = .module, .name = "uart_rx", .line = 1, .score = 65, .max_unit = 45, .units = &traded_units },
    };
    const traded_files = [_]score.FileScore{
        .{ .path = "rtl/uart_rx.sv", .score = 65, .containers = &traded_containers, .unparsed = &.{} },
    };
    const items = try baseline.current(arena, &traded_files, &uart_paths, limits);
    const recorded = try sorted(arena, &.{ uart_entry(.always_ff, "", 45), uart_entry(.always_ff, "", 20) });
    const comparison = try baseline.compare(arena, recorded, items);
    try testing.expectEqual(@as(usize, 0), comparison.stale.len);
    try testing.expectEqual(@as(?u32, 20), comparison.unit_allowance(&traded_units[0]));
    try testing.expectEqual(@as(?u32, 45), comparison.unit_allowance(&traded_units[1]));
}

test "a line of another file, container, kind or name is for another unit" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const items = try baseline.current(arena, &uart_files, &uart_paths, limits);
    var other_file = uart_entry(.always_ff, "", 45);
    other_file.path = "rtl/uart_tx.sv";
    var other_container = uart_entry(.always_ff, "", 20);
    other_container.container_name = "uart_tx";
    const recorded = try sorted(arena, &.{ other_file, other_container, uart_entry(.always_comb, "", 45), uart_entry(.function, "crc", 16) });
    const comparison = try baseline.compare(arena, recorded, items);
    try testing.expectEqual(@as(usize, 4), comparison.stale.len);
    for (comparison.stale) |stale| try testing.expect(stale.now == null);
    try testing.expectEqual(@as(?u32, null), comparison.unit_allowance(&uart_units[1]));
    try testing.expectEqual(@as(?u32, null), comparison.unit_allowance(&uart_units[2]));
    try testing.expectEqual(@as(?u32, null), comparison.unit_allowance(&uart_units[4]));
}

test "an empty baseline and an empty run compare" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const nothing = try baseline.compare(arena, &.{}, &.{});
    try testing.expectEqual(@as(usize, 0), nothing.stale.len);
    const items = try baseline.current(arena, &uart_files, &uart_paths, limits);
    const no_baseline = try baseline.compare(arena, &.{}, items);
    try testing.expectEqual(@as(usize, 0), no_baseline.stale.len);
    try testing.expectEqual(@as(?u32, null), no_baseline.unit_allowance(&uart_units[1]));
    const no_run = try baseline.compare(arena, &.{uart_entry(.always_ff, "", 45)}, &.{});
    try testing.expectEqual(@as(usize, 1), no_run.stale.len);
}

/// The file of six entries. The kinds of a container are in the order of their names.
const written = baseline.constants.header ++ "\n" ++ baseline.constants.header_note ++
    "9\tscope\t-\tfile\trtl/defines.svh\n" ++
    "45\talways_ff\t-\tmodule uart_rx\trtl/uart_rx.sv\n" ++
    "20\talways_ff\t-\tmodule uart_rx\trtl/uart_rx.sv\n" ++
    "17\tassign\t{carry, sum}\tmodule uart_rx\trtl/uart_rx.sv\n" ++
    "16\tfunction\tparity\tmodule uart_rx\trtl/uart_rx.sv\n" ++
    "101\ttotal\t-\tmodule uart_rx\trtl/uart_rx.sv\n";

test "the file has one line for each entry, and reads back as it was written" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var file_scope = uart_entry(.scope, "", 9);
    file_scope.path = "rtl/defines.svh";
    file_scope.container_kind = .file;
    file_scope.container_name = "";
    const entries = try sorted(arena, &.{
        uart_entry(.function, "parity", 16),
        uart_entry(.always_ff, "", 20),
        uart_entry(null, "", 101),
        uart_entry(.assign, "{carry, sum}", 17),
        uart_entry(.always_ff, "", 45),
        file_scope,
    });
    var output: std.Io.Writer.Allocating = .init(arena);
    try baseline.write(&output.writer, entries);
    try testing.expectEqualStrings(written, output.written());

    const parsed = try baseline.parse(arena, output.written());
    try testing.expectEqual(entries.len, parsed.entries.len);
    for (entries, parsed.entries) |*expected, *actual| {
        try testing.expectEqual(std.math.Order.eq, baseline.key_order(expected, actual));
        try testing.expectEqual(expected.score, actual.score);
    }
    // The first four lines are the header, and the entries follow in the order of the file.
    try testing.expectEqual(@as(u32, 5), parsed.entries[0].line);
    try testing.expectEqual(@as(u32, 10), parsed.entries[5].line);
}

test "a file from another system, with comments and lines out of order, reads the same" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const text = "# hairball baseline 1\r\n" ++
        "\r\n" ++
        "# a note\r\n" ++
        "16\tfunction\tparity\tmodule uart_rx\trtl/uart_rx.sv\r\n" ++
        "45\talways_ff\t-\tmodule uart_rx\trtl/uart_rx.sv";
    const parsed = try baseline.parse(arena, text);
    try testing.expectEqual(@as(usize, 2), parsed.entries.len);
    try testing.expectEqual(score.UnitKind.always_ff, parsed.entries[0].unit_kind.?);
    try testing.expectEqualStrings("", parsed.entries[0].unit_name);
    try testing.expectEqual(@as(u32, 5), parsed.entries[0].line);
    try testing.expectEqualStrings("parity", parsed.entries[1].unit_name);
    try testing.expectEqualStrings("rtl/uart_rx.sv", parsed.entries[1].path);
    try testing.expectEqual(@as(u32, 4), parsed.entries[1].line);
}

test "a file that is no baseline names its first wrong line" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const header = "# hairball baseline 1\n";
    const cases = [_]struct { text: []const u8, line: u32, cause: baseline.LineError }{
        .{ .text = "", .line = 1, .cause = error.MissingHeader },
        .{ .text = "# hairball baseline 2\n", .line = 1, .cause = error.MissingHeader },
        .{ .text = "45\talways_ff\t-\tmodule m\ta.sv\n", .line = 1, .cause = error.MissingHeader },
        .{ .text = header ++ "45 always_ff - module m a.sv\n", .line = 2, .cause = error.FieldCount },
        .{ .text = header ++ "\n45\talways_ff\t-\tmodule m\ta.sv\textra\n", .line = 3, .cause = error.FieldCount },
        .{ .text = header ++ "high\talways_ff\t-\tmodule m\ta.sv\n", .line = 2, .cause = error.BadScore },
        .{ .text = header ++ "-1\talways_ff\t-\tmodule m\ta.sv\n", .line = 2, .cause = error.BadScore },
        .{ .text = header ++ "45\tprocess\t-\tmodule m\ta.sv\n", .line = 2, .cause = error.UnknownKind },
        .{ .text = header ++ "45\talways_ff\t-\tentity m\ta.sv\n", .line = 2, .cause = error.UnknownContainer },
        .{ .text = header ++ "45\talways_ff\t-\tmodule m\t\n", .line = 2, .cause = error.EmptyPath },
    };
    for (cases) |case| {
        const parsed = try baseline.parse(arena, case.text);
        errdefer std.debug.print("text: {s}\n", .{case.text});
        try testing.expectEqual(case.line, parsed.failure.line);
        try testing.expectEqual(case.cause, parsed.failure.cause);
    }
}

test "a score equal to the limit passes" {
    try testing.expect(!baseline.is_over(15, 15));
    try testing.expect(baseline.is_over(16, 15));
    try testing.expect(!baseline.is_over(1000, null));
}
