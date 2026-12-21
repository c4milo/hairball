// SPDX-License-Identifier: Apache-2.0

//! Runs the command line over testdata/ and compares what it prints with the stored expected
//! results of testdata/expected/. `zig build test -Dupdate-golden` writes those files again.
//! Read the diff before a commit: it is the change of behaviour.
const std = @import("std");
const stdx = @import("stdx");
const build_options = @import("build_options");
const score = @import("score");
const cli = @import("cli.zig");

const Allocator = std.mem.Allocator;
const Dir = std.Io.Dir;
const testing = std.testing;
const json = stdx.encoding.json;

/// The most bytes of a stored expected result.
const golden_len_max = 1_048_576;

/// The most bytes of one string of a report, with its escapes read.
const json_string_len_max = 4096;

/// The buffer of the writer that the logger writes to.
const err_capacity = cli.err_buffer_len_min;

const snippets = "testdata/snippets";
const broken_file = "testdata/broken/unparsed_region.sv";

/// A file with one unit that scores the default limit and one that scores 1 more.
const limit_file = "testdata/limits/default_limit.sv";

/// The example of the README: a UART receiver as one clocked block, and after a cleanup.
const example_before = "examples/before";

/// Two small designs, and the options that put some of their units over a limit. `older.txt`
/// is a baseline of an older state of them, and `same.txt` the one that hairball writes.
const baseline_rtl = "testdata/baseline/rtl";
const baseline_older = "testdata/baseline/older.txt";
const baseline_same = "testdata/baseline/same.txt";
const example_after = "examples/after";

/// Two blocks over a limit of 2 with waivers that hold, and a file with each fault of one.
const waivers_held = "testdata/waivers/held.sv";
const waivers_faults = "testdata/waivers/faults.sv";

pub const Run = struct {
    status: u8,
    out: []const u8,
    err: []const u8,
};

/// Runs hairball with `arguments`, in memory.
pub fn run(arena: Allocator, arguments: []const [:0]const u8) !Run {
    return run_in(arena, Dir.cwd(), arguments);
}

/// Runs hairball with `arguments`, in memory. The paths start from `cwd`.
pub fn run_in(arena: Allocator, cwd: Dir, arguments: []const [:0]const u8) !Run {
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = try .initCapacity(arena, err_capacity);
    const given = try arena.alloc([:0]const u8, arguments.len + 1);
    given[0] = "hairball";
    @memcpy(given[1..], arguments);
    const context: cli.Context = .{
        .gpa = testing.allocator,
        .arena = arena,
        .io = testing.io,
        .cwd = cwd,
        .out = &out.writer,
        .err = &err.writer,
    };
    const status = try cli.run(&context, given);
    return .{ .status = status, .out = out.written(), .err = err.written() };
}

const Golden = struct {
    /// The file of testdata/expected that holds the standard output.
    file: []const u8,
    arguments: []const [:0]const u8,
    status: u8 = cli.constants.exit_ok,
};

const goldens = [_]Golden{
    .{ .file = "snippets_table.txt", .arguments = &.{snippets} },
    .{ .file = "snippets_all.txt", .arguments = &.{ "--all", snippets } },
    .{ .file = "snippets_explain.txt", .arguments = &.{ "--explain", snippets } },
    .{
        .file = "snippets_limits.txt",
        .arguments = &.{ "--top", "3", "--threshold", "8", "--module-threshold", "9", snippets },
        .status = cli.constants.exit_over_limit,
    },
    .{
        .file = "snippets.json",
        .arguments = &.{ "--json", "--threshold", "8", snippets },
        .status = cli.constants.exit_over_limit,
    },
    .{ .file = "fsm_explain.txt", .arguments = &.{ "--explain", "--all", snippets ++ "/07_fsm_next_state.sv" } },
    .{ .file = "broken_explain.txt", .arguments = &.{ "--explain", broken_file } },
    .{ .file = "limit_default.txt", .arguments = &.{limit_file}, .status = cli.constants.exit_over_limit },
    .{
        .file = "limit_explain.txt",
        .arguments = &.{ "--explain", limit_file },
        .status = cli.constants.exit_over_limit,
    },
    // The README and docs/demo show these three. When one changes, change them too.
    .{ .file = "example_before.txt", .arguments = &.{example_before}, .status = cli.constants.exit_over_limit },
    .{ .file = "example_after.txt", .arguments = &.{example_after} },
    .{
        .file = "example_before_explain.txt",
        .arguments = &.{ "--explain", example_before ++ "/uart_rx.sv" },
        .status = cli.constants.exit_over_limit,
    },
    // A baseline that is older than the design, in each form of the report. Then one that
    // is up to date.
    .{
        .file = "baseline_table.txt",
        .arguments = &.{ "--threshold", "2", "--module-threshold", "10", "--baseline", baseline_older, baseline_rtl },
        .status = cli.constants.exit_over_limit,
    },
    .{
        .file = "baseline_explain.txt",
        .arguments = &.{ "--explain", "--threshold", "2", "--module-threshold", "10", "--baseline", baseline_older, baseline_rtl },
        .status = cli.constants.exit_over_limit,
    },
    .{
        .file = "baseline.json",
        .arguments = &.{ "--json", "--threshold", "2", "--module-threshold", "10", "--baseline", baseline_older, baseline_rtl },
        .status = cli.constants.exit_over_limit,
    },
    .{
        .file = "baseline_same.txt",
        .arguments = &.{ "--threshold", "2", "--module-threshold", "10", "--baseline", baseline_same, baseline_rtl },
    },
    // The SARIF report: a unit over the limit with its increments, then the three rules of
    // a run with an older baseline, then a region that was not parsed.
    .{
        .file = "example_before.sarif",
        .arguments = &.{ "--sarif", example_before },
        .status = cli.constants.exit_over_limit,
    },
    .{
        .file = "baseline.sarif",
        .arguments = &.{ "--sarif", "--threshold", "2", "--module-threshold", "10", "--baseline", baseline_older, baseline_rtl },
        .status = cli.constants.exit_over_limit,
    },
    .{ .file = "broken.sarif", .arguments = &.{ "--sarif", broken_file } },
    // Waivers: a run that they let pass, then each way in which one does not hold.
    .{ .file = "waivers_held.txt", .arguments = &.{ "--threshold", "2", waivers_held } },
    .{ .file = "waivers_held_explain.txt", .arguments = &.{ "--explain", "--threshold", "2", waivers_held } },
    .{
        .file = "waivers_faults.txt",
        .arguments = &.{ "--threshold", "2", waivers_faults },
        .status = cli.constants.exit_over_limit,
    },
    .{
        .file = "waivers_faults.json",
        .arguments = &.{ "--json", "--threshold", "2", waivers_faults },
        .status = cli.constants.exit_over_limit,
    },
    .{
        .file = "waivers_faults.sarif",
        .arguments = &.{ "--sarif", "--threshold", "2", waivers_faults },
        .status = cli.constants.exit_over_limit,
    },
};

fn expect_golden(arena: Allocator, file: []const u8, actual: []const u8) !void {
    return expect_stored(arena, try std.fmt.allocPrint(arena, "testdata/expected/{s}", .{file}), actual);
}

/// Compares `actual` with the stored file at `path`. `-Dupdate-golden` writes the file.
pub fn expect_stored(arena: Allocator, path: []const u8, actual: []const u8) !void {
    if (build_options.update_golden) {
        return Dir.cwd().writeFile(testing.io, .{ .sub_path = path, .data = actual });
    }
    const expected = Dir.cwd().readFileAlloc(testing.io, path, arena, .limited(golden_len_max)) catch |cause| {
        std.debug.print("cannot read {s}; `zig build test -Dupdate-golden` writes it\n", .{path});
        return cause;
    };
    try testing.expectEqualStrings(expected, actual);
}

test "the reports match the stored expected results" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for (goldens) |golden| {
        const result = try run(arena, golden.arguments);
        errdefer std.debug.print("golden: {s}\nstderr: {s}\n", .{ golden.file, result.err });
        try testing.expectEqual(golden.status, result.status);
        try expect_golden(arena, golden.file, result.out);
    }
}

/// The values of the members named `name` in the JSON text `text`, in its order: the text of
/// a string or of a number, or `true`, `false` or `null`. A member that holds an object or
/// an array has no value here. The call fails for a text that is not JSON.
pub fn json_members(arena: Allocator, text: []const u8, name: []const u8) ![]const []const u8 {
    const storage = try arena.alloc(u8, json_string_len_max);
    var reader = json.TextReader.init(text, storage, .text, stdx.platform.CpuFeatures.none());
    try testing.expect(reader.next_text());
    var values: std.ArrayList([]const u8) = .empty;
    var named = false;
    while (try reader.next()) |item| {
        const value: ?[]const u8 = switch (item) {
            .string, .number => |bytes| try arena.dupe(u8, bytes),
            .true => "true",
            .false => "false",
            .null => "null",
            .name, .begin_object, .end_object, .begin_array, .end_array => null,
        };
        if (named) {
            if (value) |bytes| try values.append(arena, bytes);
        }
        named = switch (item) {
            .name => |bytes| std.mem.eql(u8, bytes, name),
            else => false,
        };
    }
    try testing.expect(!reader.next_text());
    return values.items;
}

test "the JSON report is valid JSON with the score of each snippet" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const result = try run(arena, &.{ "--json", snippets });
    const paths = try json_members(arena, result.out, "path");
    try testing.expectEqual(@as(usize, 16), paths.len);
    try testing.expectEqualStrings("testdata/snippets/01_mux_assign.sv", paths[0]);
    // The summary comes before the files, so its members are the first of their names.
    try testing.expectEqualStrings("69", (try json_members(arena, result.out, "score"))[0]);
    try testing.expectEqualStrings("10", (try json_members(arena, result.out, "max_unit"))[0]);
    // No option sets a limit here: the unit has the default one, and the module has none.
    const unit_limits = try json_members(arena, result.out, "unit");
    try testing.expectEqual(@as(usize, 1), unit_limits.len);
    try testing.expectEqualStrings(try std.fmt.allocPrint(arena, "{d}", .{cli.constants.unit_limit_default}), unit_limits[0]);
    const module_limits = try json_members(arena, result.out, "module");
    try testing.expectEqual(@as(usize, 1), module_limits.len);
    try testing.expectEqualStrings("null", module_limits[0]);
}

test "a score over the limit gives status 1, and a score equal to it passes" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const cases = [_]struct { arguments: []const [:0]const u8, status: u8 }{
        .{ .arguments = &.{snippets}, .status = cli.constants.exit_ok },
        .{ .arguments = &.{ "--threshold", "10", snippets }, .status = cli.constants.exit_ok },
        .{ .arguments = &.{ "--threshold=9", snippets }, .status = cli.constants.exit_over_limit },
        .{ .arguments = &.{ "--module-threshold", "10", snippets }, .status = cli.constants.exit_ok },
        .{ .arguments = &.{ "--module-threshold", "9", snippets }, .status = cli.constants.exit_over_limit },
        .{ .arguments = &.{ "--json", "--threshold", "0", snippets }, .status = cli.constants.exit_over_limit },
        // The default limit: 15 passes and 16 does not.
        .{ .arguments = &.{limit_file}, .status = cli.constants.exit_over_limit },
        .{ .arguments = &.{ "--threshold", "15", limit_file }, .status = cli.constants.exit_over_limit },
        .{ .arguments = &.{ "--threshold", "16", limit_file }, .status = cli.constants.exit_ok },
        .{ .arguments = &.{ "--no-threshold", limit_file }, .status = cli.constants.exit_ok },
        // Without the folder of the unit that scores 45, no unit of examples/ is over the limit.
        .{ .arguments = &.{"examples"}, .status = cli.constants.exit_over_limit },
        .{ .arguments = &.{ "--exclude", "before", "examples" }, .status = cli.constants.exit_ok },
        .{ .arguments = &.{ "--exclude=examples/before/uart_rx.sv", "examples" }, .status = cli.constants.exit_ok },
    };
    for (cases) |case| {
        const result = try run(arena, case.arguments);
        try testing.expectEqual(case.status, result.status);
        try testing.expectEqualStrings("", result.err);
    }
}

test "a path that cannot be read gives status 2, and the rest is still scored" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const result = try run(arena_state.allocator(), &.{ "testdata/no_such_file.sv", snippets ++ "/01_mux_assign.sv" });
    try testing.expectEqual(cli.constants.exit_failure, result.status);
    try testing.expectEqualStrings(
        "ERROR hairball: cannot read the path path=testdata/no_such_file.sv cause=FileNotFound\n",
        result.err,
    );
    try testing.expect(std.mem.indexOf(u8, result.out, "assign y") != null);
}

test "a file that is too deep gives status 2, and the rest is still scored" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var folder = testing.tmpDir(.{});
    defer folder.cleanup();

    // A run of `||` with one operand for each level that the scorer goes down.
    var deep: std.ArrayList(u8) = .empty;
    try deep.appendSlice(arena, "module deep(input logic a, output logic y);\n  assign y = a");
    for (0..score.constants.tree_depth_max) |_| try deep.appendSlice(arena, " || a");
    try deep.appendSlice(arena, ";\nendmodule\n");
    try folder.dir.writeFile(testing.io, .{ .sub_path = "deep.sv", .data = deep.items });
    try folder.dir.writeFile(testing.io, .{
        .sub_path = "flat.sv",
        .data = "module flat(input logic a, b, output logic y);\n  assign y = a || b;\nendmodule\n",
    });

    const result = try run_in(arena, folder.dir, &.{ "deep.sv", "flat.sv" });
    try testing.expectEqual(cli.constants.exit_failure, result.status);
    try testing.expectEqualStrings(
        "ERROR hairball: cannot score the file path=deep.sv cause=TreeTooDeep\n",
        result.err,
    );
    try testing.expect(std.mem.indexOf(u8, result.out, "module flat") != null);
    try testing.expect(std.mem.indexOf(u8, result.out, "deep") == null);
}

test "a region that was not parsed is a warning, and an error under --strict" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const lenient = try run(arena, &.{broken_file});
    try testing.expectEqual(cli.constants.exit_ok, lenient.status);
    try testing.expect(std.mem.indexOf(u8, lenient.err, "part of the file was not parsed") != null);
    try testing.expect(std.mem.indexOf(u8, lenient.out, "1 files hold regions that were not parsed") != null);
    const strict = try run(arena, &.{ "--strict", broken_file });
    try testing.expectEqual(cli.constants.exit_failure, strict.status);
}

test "a wrong argument gives status 2 and the help" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const result = try run(arena_state.allocator(), &.{ "--colour", snippets });
    try testing.expectEqual(cli.constants.exit_failure, result.status);
    try testing.expectEqualStrings("", result.out);
    try testing.expect(std.mem.startsWith(u8, result.err, "hairball: unknown option --colour\n\n"));
    try testing.expect(std.mem.indexOf(u8, result.err, "Usage: hairball") != null);
}

test "--version and --help print and give status 0" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const version = try run(arena, &.{"--version"});
    try testing.expectEqual(cli.constants.exit_ok, version.status);
    try testing.expectEqualStrings("hairball " ++ build_options.version ++ "\n", version.out);
    const help = try run(arena, &.{"--help"});
    try testing.expectEqual(cli.constants.exit_ok, help.status);
    try testing.expect(std.mem.startsWith(u8, help.out, "hairball scores"));
}

test "--verbose logs each file" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const result = try run(arena_state.allocator(), &.{ "--verbose", snippets ++ "/01_mux_assign.sv" });
    try testing.expectEqualStrings(
        "INFO  hairball: scored path=testdata/snippets/01_mux_assign.sv score=1\n",
        result.err,
    );
}
