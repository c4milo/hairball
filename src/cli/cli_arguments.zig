// SPDX-License-Identifier: Apache-2.0

//! Reads the arguments of the command line.
const std = @import("std");
const report = @import("report");
const constants = @import("constants.zig");

const Allocator = std.mem.Allocator;

pub const Format = enum { table, explain, json, sarif };

pub const Options = struct {
    /// The files and the folders to score, as given.
    paths: []const []const u8 = &.{},
    /// The files and the folders to leave out, as given.
    excludes: []const []const u8 = &.{},
    /// The limits, `--top` and `--all`, as the report takes them.
    report: report.Options = .{
        .all = false,
        .top = null,
        .unit_limit = constants.unit_limit_default,
        .container_limit = null,
    },
    format: Format = .table,
    /// The baseline file to compare the scores with. Null when `--baseline` is not given.
    baseline: ?[]const u8 = null,
    /// The baseline file to write from the scores. Null when `--write-baseline` is not given.
    /// One run has one of the two at most.
    write_baseline: ?[]const u8 = null,
    strict: bool = false,
    verbose: bool = false,
};

pub const Parsed = union(enum) {
    run: Options,
    help,
    version,
    /// What is wrong with the arguments, for the person who typed them.
    usage_error: []const u8,
};

pub const help = std.fmt.comptimePrint(
    \\hairball scores how hard Verilog and SystemVerilog code is to follow.
    \\
    \\Usage: hairball [options] <file or folder>...
    \\
    \\A folder is searched for files that end in .v, .sv, .vh or .svh.
    \\
    \\Options:
    \\  --threshold N         exit with status 1 when a unit scores more than N (default {d})
    \\  --no-threshold        set no limit for a unit
    \\  --module-threshold N  exit with status 1 when a module scores more than N
    \\  --exclude PATH        leave out the files and folders named PATH, at any depth
    \\  --baseline FILE       pass the scores over a limit that FILE records, and no other
    \\  --write-baseline FILE record in FILE each score that is over a limit
    \\  --top N               list the N units with the highest scores
    \\  --all                 list the units and modules that score 0 too
    \\  --explain             list each increment of each score
    \\  --json                write the report as JSON
    \\  --sarif               write the findings as SARIF, which GitHub code scanning reads
    \\  --strict              exit with status 2 when part of a file was not parsed
    \\  --verbose             log each file as it is scored
    \\  --version             print the version
    \\  -h, --help            print this text
    \\
    \\A comment on the line above a unit accepts its score, up to N and for a reason:
    \\  // hairball: allow N, the reason
    \\
    \\Exit status: 0 when all is well, 1 when a score is over a limit or when the baseline or
    \\a waiver is out of date, 2 for a wrong argument or a file that could not be read or
    \\scored.
    \\
, .{constants.unit_limit_default});

const Flag = enum {
    threshold,
    no_threshold,
    module_threshold,
    exclude,
    baseline,
    write_baseline,
    top,
    all,
    explain,
    json,
    sarif,
    strict,
    verbose,
    version,
    help,
};

/// The characters of a path that are no part of a name. An exclude needs one name.
const not_in_a_name = "./\\";

const flag_by_name: std.StaticStringMap(Flag) = .initComptime(.{
    .{ "--threshold", .threshold },
    .{ "--no-threshold", .no_threshold },
    .{ "--module-threshold", .module_threshold },
    .{ "--exclude", .exclude },
    .{ "--baseline", .baseline },
    .{ "--write-baseline", .write_baseline },
    .{ "--top", .top },
    .{ "--all", .all },
    .{ "--explain", .explain },
    .{ "--json", .json },
    .{ "--sarif", .sarif },
    .{ "--strict", .strict },
    .{ "--verbose", .verbose },
    .{ "--version", .version },
    .{ "--help", .help },
    .{ "-h", .help },
});

/// One option as typed: `--top` or `--top=5`.
const Argument = struct {
    name: []const u8,
    value: ?[]const u8,
};

/// The arguments that are not read yet.
const Rest = struct {
    given: []const [:0]const u8,
    index: usize,

    fn next(rest: *Rest) ?[]const u8 {
        if (rest.index >= rest.given.len) return null;
        defer rest.index += 1;
        return rest.given[rest.index];
    }
};

/// Reads `given`, whose first item is the name of the program. The result is in `arena`.
pub fn parse(arena: Allocator, given: []const [:0]const u8) Allocator.Error!Parsed {
    var options: Options = .{};
    var paths: std.ArrayList([]const u8) = .empty;
    var rest: Rest = .{ .given = given, .index = @min(1, given.len) };
    var only_paths = false;
    while (rest.next()) |argument| {
        if (only_paths or !is_option(argument)) {
            try paths.append(arena, argument);
        } else if (std.mem.eql(u8, argument, "--")) {
            only_paths = true;
        } else if (try option(arena, &options, &rest, argument)) |stop| {
            return stop;
        }
    }
    if (paths.items.len == 0) return .{ .usage_error = "no file or folder given" };
    if (options.baseline != null and options.write_baseline != null) {
        return .{ .usage_error = "give --baseline or --write-baseline, and not the two" };
    }
    options.paths = paths.items;
    return .{ .run = options };
}

/// Whether `argument` is an option. A lone `-` is a path.
fn is_option(argument: []const u8) bool {
    return argument.len > 1 and argument[0] == '-';
}

/// Applies one option to `options`. The result is null when the caller is to read on.
fn option(arena: Allocator, options: *Options, rest: *Rest, argument: []const u8) Allocator.Error!?Parsed {
    const parts = split(argument);
    const flag = flag_by_name.get(parts.name) orelse {
        return try usage_error(arena, "unknown option {s}", .{parts.name});
    };
    switch (flag) {
        .threshold => return number(arena, &options.report.unit_limit, rest, parts),
        .module_threshold => return number(arena, &options.report.container_limit, rest, parts),
        .top => return number(arena, &options.report.top, rest, parts),
        .exclude => return exclude(arena, options, rest, parts),
        .baseline => return file_name(arena, &options.baseline, rest, parts),
        .write_baseline => return file_name(arena, &options.write_baseline, rest, parts),
        else => {},
    }
    if (parts.value != null) return try usage_error(arena, "option {s} takes no value", .{parts.name});
    switch (flag) {
        .no_threshold => options.report.unit_limit = null,
        .all => options.report.all = true,
        .explain => options.format = .explain,
        .json => options.format = .json,
        .sarif => options.format = .sarif,
        .strict => options.strict = true,
        .verbose => options.verbose = true,
        .version => return .version,
        .help => return .help,
        .threshold, .module_threshold, .top, .exclude, .baseline, .write_baseline => unreachable,
    }
    return null;
}

fn split(argument: []const u8) Argument {
    const cut = std.mem.indexOfScalar(u8, argument, '=') orelse return .{ .name = argument, .value = null };
    return .{ .name = argument[0..cut], .value = argument[cut + 1 ..] };
}

/// Reads the number of an option into `target`, from `--name=5` or from the next argument.
fn number(arena: Allocator, target: *?u32, rest: *Rest, parts: Argument) Allocator.Error!?Parsed {
    const text = parts.value orelse rest.next() orelse {
        return try usage_error(arena, "option {s} needs a number", .{parts.name});
    };
    target.* = std.fmt.parseInt(u32, text, constants.decimal) catch {
        return try usage_error(arena, "option {s} needs a whole number, and got '{s}'", .{ parts.name, text });
    };
    return null;
}

/// Adds the path of an `--exclude`, from `--exclude=ip` or from the next argument. The option
/// may be given more than once.
fn exclude(arena: Allocator, options: *Options, rest: *Rest, parts: Argument) Allocator.Error!?Parsed {
    const text = parts.value orelse rest.next() orelse "";
    if (std.mem.trim(u8, text, not_in_a_name).len == 0) {
        return try usage_error(arena, "option {s} needs the name of a file or a folder", .{parts.name});
    }
    options.excludes = try std.mem.concat(arena, []const u8, &.{ options.excludes, &.{text} });
    return null;
}

/// Reads the file name of an option into `target`, from `--name=file` or from the next
/// argument.
fn file_name(arena: Allocator, target: *?[]const u8, rest: *Rest, parts: Argument) Allocator.Error!?Parsed {
    const text = parts.value orelse rest.next() orelse "";
    if (text.len == 0) return try usage_error(arena, "option {s} needs the name of a file", .{parts.name});
    target.* = text;
    return null;
}

fn usage_error(arena: Allocator, comptime format: []const u8, values: anytype) Allocator.Error!Parsed {
    return .{ .usage_error = try std.fmt.allocPrint(arena, format, values) };
}

const testing = std.testing;

test "paths and options in any order" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const parsed = try parse(arena_state.allocator(), &.{ "hairball", "rtl", "--threshold", "15", "--json", "a.sv", "--top=3" });
    const options = parsed.run;
    try testing.expectEqual(@as(usize, 2), options.paths.len);
    try testing.expectEqualStrings("rtl", options.paths[0]);
    try testing.expectEqualStrings("a.sv", options.paths[1]);
    try testing.expectEqual(@as(?u32, 15), options.report.unit_limit);
    try testing.expectEqual(@as(?u32, 3), options.report.top);
    try testing.expectEqual(Format.json, options.format);
}

test "the last option that names a form of the report holds" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try testing.expectEqual(Format.table, (try parse(arena, &.{ "hairball", "a.sv" })).run.format);
    try testing.expectEqual(Format.explain, (try parse(arena, &.{ "hairball", "--explain", "a.sv" })).run.format);
    try testing.expectEqual(Format.sarif, (try parse(arena, &.{ "hairball", "--sarif", "a.sv" })).run.format);
    try testing.expectEqual(Format.sarif, (try parse(arena, &.{ "hairball", "--json", "a.sv", "--sarif" })).run.format);
    try testing.expectEqual(Format.json, (try parse(arena, &.{ "hairball", "--sarif", "--json", "a.sv" })).run.format);
}

test "the limit of a unit has a default, and --no-threshold sets none" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const plain = try parse(arena, &.{ "hairball", "a.sv" });
    try testing.expectEqual(@as(?u32, constants.unit_limit_default), plain.run.report.unit_limit);
    try testing.expectEqual(@as(?u32, null), plain.run.report.container_limit);
    const none = try parse(arena, &.{ "hairball", "--no-threshold", "a.sv" });
    try testing.expectEqual(@as(?u32, null), none.run.report.unit_limit);
    // The last of the two options is the one that holds.
    const last = try parse(arena, &.{ "hairball", "--no-threshold", "--threshold", "20", "a.sv" });
    try testing.expectEqual(@as(?u32, 20), last.run.report.unit_limit);
}

test "each --exclude adds a path to leave out" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const none = try parse(arena, &.{ "hairball", "rtl" });
    try testing.expectEqual(@as(usize, 0), none.run.excludes.len);
    const parsed = try parse(arena, &.{ "hairball", "--exclude", "ip", "rtl", "--exclude=sim/models" });
    const options = parsed.run;
    try testing.expectEqual(@as(usize, 2), options.excludes.len);
    try testing.expectEqualStrings("ip", options.excludes[0]);
    try testing.expectEqualStrings("sim/models", options.excludes[1]);
    try testing.expectEqual(@as(usize, 1), options.paths.len);
    try testing.expectEqualStrings("rtl", options.paths[0]);
}

test "--baseline and --write-baseline take the name of a file" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const none = try parse(arena, &.{ "hairball", "rtl" });
    try testing.expect(none.run.baseline == null);
    try testing.expect(none.run.write_baseline == null);
    const read = try parse(arena, &.{ "hairball", "--baseline", "base.txt", "rtl" });
    try testing.expectEqualStrings("base.txt", read.run.baseline.?);
    try testing.expect(read.run.write_baseline == null);
    try testing.expectEqual(@as(usize, 1), read.run.paths.len);
    const write = try parse(arena, &.{ "hairball", "rtl", "--write-baseline=ci/base.txt" });
    try testing.expectEqualStrings("ci/base.txt", write.run.write_baseline.?);
    try testing.expect(write.run.baseline == null);
}

test "after two dashes each argument is a path" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const parsed = try parse(arena_state.allocator(), &.{ "hairball", "--", "--json" });
    try testing.expectEqualStrings("--json", parsed.run.paths[0]);
    try testing.expectEqual(Format.table, parsed.run.format);
}

test "a lone dash is a path" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const parsed = try parse(arena_state.allocator(), &.{ "hairball", "-", "a.sv" });
    try testing.expect(parsed == .run);
    try testing.expectEqual(@as(usize, 2), parsed.run.paths.len);
    try testing.expectEqualStrings("-", parsed.run.paths[0]);
}

test "help and version stop the reading" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try testing.expect(try parse(arena, &.{ "hairball", "-h" }) == .help);
    try testing.expect(try parse(arena, &.{ "hairball", "--version", "a.sv" }) == .version);
}

test "wrong arguments name what is wrong" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const cases = [_]struct { given: []const [:0]const u8, message: []const u8 }{
        .{ .given = &.{"hairball"}, .message = "no file or folder given" },
        .{ .given = &.{ "hairball", "--color" }, .message = "unknown option --color" },
        .{ .given = &.{ "hairball", "--threshold" }, .message = "option --threshold needs a number" },
        .{ .given = &.{ "hairball", "--top", "many" }, .message = "option --top needs a whole number, and got 'many'" },
        .{ .given = &.{ "hairball", "--json=yes", "a.sv" }, .message = "option --json takes no value" },
        .{ .given = &.{ "hairball", "--sarif=yes", "a.sv" }, .message = "option --sarif takes no value" },
        .{ .given = &.{ "hairball", "a.sv", "--exclude" }, .message = "option --exclude needs the name of a file or a folder" },
        .{ .given = &.{ "hairball", "--exclude=./", "a.sv" }, .message = "option --exclude needs the name of a file or a folder" },
        .{ .given = &.{ "hairball", "a.sv", "--baseline" }, .message = "option --baseline needs the name of a file" },
        .{ .given = &.{ "hairball", "--write-baseline=", "a.sv" }, .message = "option --write-baseline needs the name of a file" },
        .{
            .given = &.{ "hairball", "--baseline", "a.txt", "--write-baseline", "b.txt", "a.sv" },
            .message = "give --baseline or --write-baseline, and not the two",
        },
    };
    for (cases) |case| {
        const parsed = try parse(arena, case.given);
        try testing.expectEqualStrings(case.message, parsed.usage_error);
    }
}
