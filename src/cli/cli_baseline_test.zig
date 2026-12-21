// SPDX-License-Identifier: Apache-2.0

//! Runs the command line with `--baseline` and `--write-baseline`. The stored reports of the
//! two options are in `cli_golden_test.zig`. The tests here write a baseline or change a
//! design, so most of them work on a copy of testdata/baseline/rtl in a folder of their own.
const std = @import("std");
const cli = @import("cli.zig");
const golden = @import("cli_golden_test.zig");

const Allocator = std.mem.Allocator;
const Dir = std.Io.Dir;
const testing = std.testing;

/// The most bytes of a file that a test reads.
const file_len_max = 1_048_576;

/// The options that put six units and one container of the two designs over a limit.
const limits = [_][:0]const u8{ "--threshold", "2", "--module-threshold", "10" };

const stored_rtl = "testdata/baseline/rtl";
const stored_same = "testdata/baseline/same.txt";
const stored_older = "testdata/baseline/older.txt";
const design_files = [_][]const u8{ "link.sv", "timer.sv" };

/// The block of link.sv that scores 3, and the same block with one more condition: 4.
const block = "      if (last)\n        done <= 1'b1;\n";
const block_worse = "      if (last && !error)\n        done <= 1'b1;\n";

/// That block with its two conditions in one `if`: 2, which is not over the limit.
const block_whole = "    if (ready) begin\n" ++ block ++ "    end\n";
const block_cleaned = "    if (ready && last)\n      done <= 1'b1;\n";

/// `limits` and then `extra`.
fn with_limits(arena: Allocator, extra: []const [:0]const u8) ![]const [:0]const u8 {
    return std.mem.concat(arena, [:0]const u8, &.{ &limits, extra });
}

/// Copies the two designs to `rtl` under `folder`, and the stored baseline to `base.txt`.
fn copy_design(arena: Allocator, folder: Dir) !void {
    try folder.createDirPath(testing.io, "rtl");
    for (design_files) |name| {
        const from = try std.fmt.allocPrint(arena, stored_rtl ++ "/{s}", .{name});
        const text = try Dir.cwd().readFileAlloc(testing.io, from, arena, .limited(file_len_max));
        try folder.writeFile(testing.io, .{ .sub_path = try std.fmt.allocPrint(arena, "rtl/{s}", .{name}), .data = text });
    }
    const base = try Dir.cwd().readFileAlloc(testing.io, stored_same, arena, .limited(file_len_max));
    try folder.writeFile(testing.io, .{ .sub_path = "base.txt", .data = base });
}

/// Puts `new` in the place of `old`, which is in the file once.
fn change(arena: Allocator, folder: Dir, path: []const u8, old: []const u8, new: []const u8) !void {
    const text = try folder.readFileAlloc(testing.io, path, arena, .limited(file_len_max));
    try testing.expectEqual(@as(usize, 1), std.mem.count(u8, text, old));
    const changed = try std.mem.replaceOwned(u8, arena, text, old, new);
    try folder.writeFile(testing.io, .{ .sub_path = path, .data = changed });
}

test "--write-baseline writes the stored baseline, and reports what --baseline reports" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var folder = testing.tmpDir(.{});
    defer folder.cleanup();
    try copy_design(arena, folder.dir);

    const written = try golden.run_in(arena, folder.dir, try with_limits(arena, &.{ "--write-baseline", "new.txt", "rtl" }));
    try testing.expectEqual(cli.constants.exit_ok, written.status);
    try testing.expectEqualStrings("", written.err);
    try testing.expect(std.mem.indexOf(u8, written.out, "6 units over the limit of 2, 6 of them in the baseline\n") != null);
    try testing.expect(std.mem.indexOf(u8, written.out, "1 containers over the limit of 10, 1 of them in the baseline\n") != null);
    try testing.expect(std.mem.indexOf(u8, written.out, "error:") == null);
    const text = try folder.dir.readFileAlloc(testing.io, "new.txt", arena, .limited(file_len_max));
    try golden.expect_stored(arena, stored_same, text);

    const read = try golden.run_in(arena, folder.dir, try with_limits(arena, &.{ "--baseline=new.txt", "rtl" }));
    try testing.expectEqual(cli.constants.exit_ok, read.status);
    try testing.expectEqualStrings(written.out, read.out);
}

test "code that moves keeps its baseline, and a block that grows fails" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var folder = testing.tmpDir(.{});
    defer folder.cleanup();
    try copy_design(arena, folder.dir);
    const run_arguments = try with_limits(arena, &.{ "--baseline", "base.txt", "rtl" });

    // Each unit of the file moves down by three lines.
    try change(arena, folder.dir, "rtl/link.sv", "module link #(", "// one\n// two\n// three\nmodule link #(");
    const moved = try golden.run_in(arena, folder.dir, run_arguments);
    try testing.expectEqual(cli.constants.exit_ok, moved.status);
    try testing.expect(std.mem.indexOf(u8, moved.out, "module link   rtl/link.sv:22\n") != null);

    try change(arena, folder.dir, "rtl/link.sv", block, block_worse);
    const worse = try golden.run_in(arena, folder.dir, run_arguments);
    try testing.expectEqual(cli.constants.exit_over_limit, worse.status);
    try testing.expectEqualStrings("", worse.err);
    try testing.expect(std.mem.indexOf(
        u8,
        worse.out,
        "rtl/link.sv:32: error: [unit-score] always_ff in module link scored 4 (max 2, the baseline records 3)\n",
    ) != null);
    // The total of the module grew with it.
    try testing.expect(std.mem.indexOf(u8, worse.out, "[module-score] module link scored 21 (max 10, the baseline records 20)\n") != null);
    try testing.expect(std.mem.indexOf(u8, worse.out, "[baseline]") == null);
}

test "a block that is cleaned up fails until the baseline is written again" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var folder = testing.tmpDir(.{});
    defer folder.cleanup();
    try copy_design(arena, folder.dir);
    const run_arguments = try with_limits(arena, &.{ "--baseline", "base.txt", "rtl" });

    try change(arena, folder.dir, "rtl/link.sv", block_whole, block_cleaned);
    const cleaned = try golden.run_in(arena, folder.dir, run_arguments);
    try testing.expectEqual(cli.constants.exit_over_limit, cleaned.status);
    try testing.expect(std.mem.indexOf(
        u8,
        cleaned.out,
        "base.txt:7: error: [baseline] always_ff in module link of rtl/link.sv is recorded at 3 and is no longer over the limit\n",
    ) != null);
    // The module is still over its limit, with a lower total than its line.
    try testing.expect(std.mem.indexOf(
        u8,
        cleaned.out,
        "rtl/link.sv:4: error: [baseline] module link scored 19, and the baseline records 20\n",
    ) != null);
    try testing.expect(std.mem.indexOf(u8, cleaned.out, "2 lines of the baseline are out of date; --write-baseline writes it again\n") != null);
    try testing.expect(std.mem.indexOf(u8, cleaned.out, "-score]") == null);

    const written = try golden.run_in(arena, folder.dir, try with_limits(arena, &.{ "--write-baseline", "base.txt", "rtl" }));
    try testing.expectEqual(cli.constants.exit_ok, written.status);
    const again = try golden.run_in(arena, folder.dir, run_arguments);
    try testing.expectEqual(cli.constants.exit_ok, again.status);
    try testing.expect(std.mem.indexOf(u8, again.out, "5 units over the limit of 2, 5 of them in the baseline\n") != null);
}

test "a run over a part of a design reads the baseline of the whole" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const timer = stored_rtl ++ "/timer.sv";
    const same = try golden.run(arena, try with_limits(arena, &.{ "--baseline", stored_same, timer }));
    try testing.expectEqual(cli.constants.exit_ok, same.status);
    try testing.expect(std.mem.indexOf(u8, same.out, "1 units over the limit of 2, 1 of them in the baseline\n") != null);

    // The lines of link.sv are left out: the file is there and the run did not score it.
    // The line of fifo.sv stays: that file is gone.
    const older = try golden.run(arena, try with_limits(arena, &.{ "--baseline", stored_older, timer }));
    try testing.expectEqual(cli.constants.exit_over_limit, older.status);
    try testing.expect(std.mem.indexOf(u8, older.out, "module fifo of rtl/fifo.sv is recorded at 7") != null);
    try testing.expect(std.mem.indexOf(u8, older.out, "link") == null);
    try testing.expect(std.mem.indexOf(u8, older.out, "1 lines of the baseline are out of date") != null);
}

test "a line for a limit that the run does not set is left out" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const cases = [_]struct { arguments: []const [:0]const u8, status: u8 }{
        // No limit at all: no line of the baseline says a thing about the run.
        .{ .arguments = &.{ "--no-threshold", "--baseline", stored_older, stored_rtl }, .status = cli.constants.exit_ok },
        // The limit of a container alone: the totals are compared, and the one of link grew.
        .{ .arguments = &.{ "--no-threshold", "--module-threshold", "10", "--baseline", stored_same, stored_rtl }, .status = cli.constants.exit_ok },
        .{ .arguments = &.{ "--no-threshold", "--module-threshold", "10", "--baseline", stored_older, stored_rtl }, .status = cli.constants.exit_over_limit },
        // The limit of a unit alone: the line of the total is left out.
        .{ .arguments = &.{ "--threshold", "2", "--baseline", stored_same, stored_rtl }, .status = cli.constants.exit_ok },
        // Another limit: the units that score 3 are not over it, and their lines are stale.
        .{ .arguments = &.{ "--threshold", "3", "--baseline", stored_same, stored_rtl }, .status = cli.constants.exit_over_limit },
    };
    for (cases, 0..) |case, index| {
        const result = try golden.run(arena, case.arguments);
        errdefer std.debug.print("case {d}\n{s}\n", .{ index, result.out });
        try testing.expectEqual(case.status, result.status);
        try testing.expectEqualStrings("", result.err);
    }
}

test "a baseline that cannot be read gives status 2, and the report has no baseline" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var folder = testing.tmpDir(.{});
    defer folder.cleanup();
    try copy_design(arena, folder.dir);

    const missing = try golden.run_in(arena, folder.dir, try with_limits(arena, &.{ "--baseline", "none.txt", "rtl" }));
    try testing.expectEqual(cli.constants.exit_failure, missing.status);
    try testing.expectEqualStrings("ERROR hairball: cannot read the baseline path=none.txt cause=FileNotFound\n", missing.err);
    try testing.expect(std.mem.indexOf(u8, missing.out, "scored 6 (max 2)\n") != null);
    try testing.expect(std.mem.indexOf(u8, missing.out, "6 units over the limit of 2\n") != null);

    try folder.dir.writeFile(testing.io, .{
        .sub_path = "wrong.txt",
        .data = "# hairball baseline 1\n6 always_ff - module link rtl/link.sv\n",
    });
    const wrong = try golden.run_in(arena, folder.dir, try with_limits(arena, &.{ "--baseline", "wrong.txt", "rtl" }));
    try testing.expectEqual(cli.constants.exit_failure, wrong.status);
    try testing.expectEqualStrings("ERROR hairball: cannot read the baseline path=wrong.txt line=2 cause=FieldCount\n", wrong.err);
}

test "a baseline is not written when a path of the run was not read" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var folder = testing.tmpDir(.{});
    defer folder.cleanup();
    try copy_design(arena, folder.dir);

    const result = try golden.run_in(arena, folder.dir, try with_limits(arena, &.{ "--write-baseline", "new.txt", "rtl", "none" }));
    try testing.expectEqual(cli.constants.exit_failure, result.status);
    try testing.expectEqualStrings(
        "ERROR hairball: cannot read the path path=none cause=FileNotFound\n" ++
            "ERROR hairball: the baseline is not written: a path was not read or scored path=new.txt\n",
        result.err,
    );
    try testing.expectError(error.FileNotFound, folder.dir.access(testing.io, "new.txt", .{}));

    // A folder that is not there cannot hold the file.
    const no_folder = try golden.run_in(arena, folder.dir, try with_limits(arena, &.{ "--write-baseline", "ci/new.txt", "rtl" }));
    try testing.expectEqual(cli.constants.exit_failure, no_folder.status);
    try testing.expectEqualStrings("ERROR hairball: cannot write the baseline path=ci/new.txt cause=FileNotFound\n", no_folder.err);
}

test "a baseline in another folder records the path from that folder" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var folder = testing.tmpDir(.{});
    defer folder.cleanup();
    try copy_design(arena, folder.dir);
    try folder.dir.createDirPath(testing.io, "ci");

    const written = try golden.run_in(arena, folder.dir, try with_limits(arena, &.{ "--write-baseline", "ci/base.txt", "./rtl" }));
    try testing.expectEqual(cli.constants.exit_ok, written.status);
    const text = try folder.dir.readFileAlloc(testing.io, "ci/base.txt", arena, .limited(file_len_max));
    try testing.expect(std.mem.indexOf(u8, text, "\tmodule timer\t../rtl/timer.sv\n") != null);

    // The same files by another spelling of their path.
    const read = try golden.run_in(arena, folder.dir, try with_limits(arena, &.{ "--baseline", "ci/base.txt", "rtl/link.sv", "rtl/timer.sv" }));
    try testing.expectEqual(cli.constants.exit_ok, read.status);
}

test "a waiver takes the place of a line of the baseline" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var folder = testing.tmpDir(.{});
    defer folder.cleanup();
    try copy_design(arena, folder.dir);
    const run_arguments = try with_limits(arena, &.{ "--baseline", "base.txt", "rtl" });

    // The block of link.sv that the baseline records at 3 gets a waiver.
    const block_start = "  always_ff @(posedge clk) begin\n" ++ block_whole;
    try change(arena, folder.dir, "rtl/link.sv", block_start, "  // hairball: allow 3, the handshake of the spec\n" ++ block_start);
    const moved = try golden.run_in(arena, folder.dir, run_arguments);
    try testing.expectEqual(cli.constants.exit_over_limit, moved.status);
    try testing.expect(std.mem.indexOf(
        u8,
        moved.out,
        "base.txt:7: error: [baseline] always_ff in module link of rtl/link.sv is recorded at 3 and now has a waiver\n",
    ) != null);

    // The baseline that is written again has one line less, and the run passes.
    const written = try golden.run_in(arena, folder.dir, try with_limits(arena, &.{ "--write-baseline", "base.txt", "rtl" }));
    try testing.expectEqual(cli.constants.exit_ok, written.status);
    try testing.expect(std.mem.indexOf(u8, written.out, "6 units over the limit of 2, 1 of them waived, 5 of them in the baseline\n") != null);
    const passed = try golden.run_in(arena, folder.dir, run_arguments);
    try testing.expectEqual(cli.constants.exit_ok, passed.status);

    // A block that grows past its waiver fails, and a new baseline does not cover it.
    try change(arena, folder.dir, "rtl/link.sv", block, block_worse);
    const worse = try golden.run_in(arena, folder.dir, try with_limits(arena, &.{ "--write-baseline", "base.txt", "rtl" }));
    try testing.expectEqual(cli.constants.exit_over_limit, worse.status);
    try testing.expect(std.mem.indexOf(u8, worse.out, "scored 4 (max 2, the waiver on line ") != null);
}
