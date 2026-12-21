// SPDX-License-Identifier: Apache-2.0

//! Runs the command line over files that try to change how its output looks: a name, a reason,
//! a path and a line of a baseline that hold control characters. No report and no log line may
//! hold one as it is, and no text of a file may start a line of its own.
const std = @import("std");
const cli = @import("cli.zig");
const golden = @import("cli_golden_test.zig");

const Dir = std.Io.Dir;
const testing = std.testing;

/// What a line of the output would start with if a line break of a file reached it.
const forged = "forged.sv:1: error: ";

/// A file name with a line break and then a line that looks like a finding.
const hostile_path = "rtl/a\n" ++ forged ++ "[unit-score] made up\x1b[2J.sv";

/// A module name with a color, and a waiver whose reason clears the screen and turns the
/// direction of the text.
const hostile_source = "module \\m\x1b[31mred (input a, output reg y);\n" ++
    "  // hairball: allow 9, reason \x1b[2J \u{202e}desrever \x07\n" ++
    "  always_comb begin\n    if (a) y = 1; else y = 0;\n  end\nendmodule\n";

/// A baseline with a line for a file that is gone, whose fields hold an escape character.
const hostile_baseline = "# hairball baseline 1\n" ++
    "9\ttask\tt\x1b[31m\tmodule m\x1b[2J\tgone\x1b]0;title\x07.sv\n";

fn write_design(folder: Dir) !void {
    try folder.createDirPath(testing.io, "rtl");
    try folder.writeFile(testing.io, .{ .sub_path = "rtl/named.sv", .data = hostile_source });
    try folder.writeFile(testing.io, .{ .sub_path = hostile_path, .data = hostile_source });
    try folder.writeFile(testing.io, .{ .sub_path = "base.txt", .data = hostile_baseline });
}

/// `text` holds no control character but the line feeds of the output itself.
fn expect_plain(text: []const u8) !void {
    errdefer std.debug.print("{f}\n", .{std.ascii.hexEscape(text, .lower)});
    for (text) |byte| try testing.expect(byte == '\n' or !std.ascii.isControl(byte));
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| try testing.expect(!std.mem.startsWith(u8, line, forged));
}

test "no output holds a control character of a file, a path or a baseline" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var folder = testing.tmpDir(.{});
    defer folder.cleanup();
    try write_design(folder.dir);

    const runs = [_][]const [:0]const u8{
        &.{"rtl"},
        &.{ "--threshold", "1", "rtl" },
        &.{ "--threshold", "1", "--module-threshold", "1", "--explain", "rtl" },
        &.{ "--baseline", "base.txt", "rtl" },
        &.{ "--baseline", "base.txt", "--explain", "rtl" },
        &.{ "--baseline", "base.txt", "--sarif", "rtl" },
        &.{ "--threshold", "1", "--json", "rtl" },
        &.{ "--threshold", "1", "--module-threshold", "1", "--write-baseline", "new.txt", "rtl" },
        &.{ "--verbose", "rtl" },
        &.{ "gone\x1b[2J\n" ++ forged, "rtl" },
    };
    for (runs) |arguments| {
        const result = try golden.run_in(arena, folder.dir, arguments);
        try testing.expect(result.out.len != 0 or result.err.len != 0);
        try expect_plain(result.out);
        try expect_plain(result.err);
    }
}

test "a control character is printed as its code, in the table and in --explain" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var folder = testing.tmpDir(.{});
    defer folder.cleanup();
    try write_design(folder.dir);

    const table = try golden.run_in(arena, folder.dir, &.{ "--baseline", "base.txt", "rtl/named.sv" });
    const explained = try golden.run_in(arena, folder.dir, &.{ "--threshold", "1", "--explain", "rtl/named.sv" });
    try testing.expectEqual(cli.constants.exit_over_limit, table.status);
    try testing.expectEqual(cli.constants.exit_ok, explained.status);
    const parts = [_]struct { text: []const u8, part: []const u8 }{
        .{ .text = table.out, .part = "always_comb  module \\m\\x1b[31mred  rtl/named.sv:3\n" },
        .{ .text = table.out, .part = "task t\\x1b[31m in module m\\x1b[2J of gone\\x1b]0;title\\x07.sv is recorded at 9" },
        .{ .text = explained.out, .part = "allows 9: reason \\x1b[2J \\u{202e}desrever \\x07)\n" },
    };
    for (parts) |case| {
        errdefer std.debug.print("not in the output: {s}\n{s}\n", .{ case.part, case.text });
        try testing.expect(std.mem.indexOf(u8, case.text, case.part) != null);
    }
}
