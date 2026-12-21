// SPDX-License-Identifier: Apache-2.0

//! Turns the paths of the command line into the list of files to score.
const std = @import("std");

const Allocator = std.mem.Allocator;
const Dir = std.Io.Dir;

/// A path that hairball could not read, and why.
pub const Failure = struct {
    path: []const u8,
    cause: anyerror,
};

pub const Collected = struct {
    /// The files to score. A file given by name keeps its place. The files of a folder are
    /// in the order of their paths.
    paths: []const []const u8,
    failures: []const Failure,
};

/// The endings of the files that hairball takes from a folder.
const source_extensions: std.StaticStringMap(void) = .initComptime(.{
    .{".v"}, .{".sv"}, .{".vh"}, .{".svh"},
});

/// The characters that part the names of a path.
const separators = if (std.fs.path.sep == '/') "/" else "/\\";

/// The names of a path, one after the other.
const Names = std.mem.TokenIterator(u8, .any);

const Collector = struct {
    arena: Allocator,
    io: std.Io,
    cwd: Dir,
    /// The paths to leave out, as `--exclude` gave them.
    excludes: []const []const u8,
    /// The paths to score, in the order that they were found. It is a set, so that a file
    /// given twice is scored once, at its first place.
    paths: std.array_hash_map.String(void) = .empty,
    failures: std.ArrayList(Failure) = .empty,

    fn add(collector: *Collector, path: []const u8) Allocator.Error!void {
        try collector.paths.put(collector.arena, path, {});
    }

    fn fail(collector: *Collector, path: []const u8, cause: anyerror) Allocator.Error!void {
        try collector.failures.append(collector.arena, .{ .path = path, .cause = cause });
    }

    /// Whether the search goes into the folder at `path` under `folder`. A folder that is
    /// left out is never opened.
    fn enters(collector: *Collector, folder: []const u8, path: []const u8) Allocator.Error!bool {
        if (is_hidden(std.fs.path.basename(path))) return false;
        if (collector.excludes.len == 0) return true;
        return !is_excluded(try std.fs.path.join(collector.arena, &.{ folder, path }), collector.excludes);
    }

    /// The path to score for the file at `path` under `folder`. Null when the file is no
    /// source file or is left out.
    fn source_path(collector: *Collector, folder: []const u8, path: []const u8) Allocator.Error!?[]const u8 {
        if (!is_source(std.fs.path.basename(path))) return null;
        const joined = try std.fs.path.join(collector.arena, &.{ folder, path });
        return if (is_excluded(joined, collector.excludes)) null else joined;
    }
};

/// Lists the files of `given`. A file is taken as given, whatever its ending. A folder gives
/// each source file under it, except under the folders whose names start with a dot. A path
/// that `excludes` leaves out is skipped, also when it is given by name.
pub fn collect(
    arena: Allocator,
    io: std.Io,
    cwd: Dir,
    given: []const []const u8,
    excludes: []const []const u8,
) Allocator.Error!Collected {
    var collector: Collector = .{ .arena = arena, .io = io, .cwd = cwd, .excludes = excludes };
    for (given) |path| {
        if (is_excluded(path, excludes)) continue;
        const stat = cwd.statFile(io, path, .{}) catch |cause| {
            try collector.fail(path, cause);
            continue;
        };
        if (stat.kind != .directory) {
            try collector.add(path);
            continue;
        }
        add_folder(&collector, path) catch |cause| switch (cause) {
            error.OutOfMemory => return error.OutOfMemory,
            else => try collector.fail(path, cause),
        };
    }
    return .{ .paths = collector.paths.keys(), .failures = collector.failures.items };
}

fn add_folder(collector: *Collector, folder: []const u8) !void {
    var dir = try collector.cwd.openDir(collector.io, folder, .{ .iterate = true });
    defer dir.close(collector.io);
    var walker = try dir.walkSelectively(collector.arena);
    defer walker.deinit();

    var found: std.ArrayList([]const u8) = .empty;
    while (try walker.next(collector.io)) |entry| {
        switch (entry.kind) {
            .directory => if (try collector.enters(folder, entry.path)) try walker.enter(collector.io, entry),
            .file => if (try collector.source_path(folder, entry.path)) |path| try found.append(collector.arena, path),
            else => {},
        }
    }
    std.mem.sort([]const u8, found.items, {}, path_before);
    for (found.items) |path| try collector.add(path);
}

fn is_hidden(name: []const u8) bool {
    return name.len != 0 and name[0] == '.';
}

fn is_source(name: []const u8) bool {
    return source_extensions.has(std.fs.path.extension(name));
}

fn path_before(_: void, left: []const u8, right: []const u8) bool {
    return std.mem.order(u8, left, right) == .lt;
}

/// Whether one of `excludes` leaves out `path`. An exclude matches where its names are a
/// run of whole names of the path, at any depth: `ip/pll` leaves out `rtl/ip/pll/a.v` and
/// keeps `rtl/ip/pll_b/a.v`.
pub fn is_excluded(path: []const u8, excludes: []const []const u8) bool {
    for (excludes) |exclude| {
        if (holds_names(path, exclude)) return true;
    }
    return false;
}

/// Whether the names of `wanted` are in `path`, one after the other.
fn holds_names(path: []const u8, wanted: []const u8) bool {
    var from = std.mem.tokenizeAny(u8, path, separators);
    while (from.peek() != null) : (_ = from.next()) {
        var names = from;
        if (starts_with(&names, wanted)) return true;
    }
    return false;
}

/// Whether `names` begins with each name of `wanted`. A `wanted` with no name matches
/// nothing.
fn starts_with(names: *Names, wanted: []const u8) bool {
    var wanted_names = std.mem.tokenizeAny(u8, wanted, separators);
    var matched = false;
    while (next_name(&wanted_names)) |name| {
        const have = next_name(names) orelse return false;
        if (!std.mem.eql(u8, have, name)) return false;
        matched = true;
    }
    return matched;
}

/// The next name of a path. A `.` stands for the folder it is in and is no name of its own.
fn next_name(names: *Names) ?[]const u8 {
    while (names.next()) |name| {
        if (!std.mem.eql(u8, name, ".")) return name;
    }
    return null;
}

const testing = std.testing;

test "source files are known by their endings" {
    try testing.expect(is_source("alu.sv"));
    try testing.expect(is_source("alu.v"));
    try testing.expect(is_source("defines.svh"));
    try testing.expect(is_source("defines.vh"));
    try testing.expect(!is_source("alu.sv.bak"));
    try testing.expect(!is_source("README.md"));
    try testing.expect(!is_source("sv"));
}

test "a folder gives its source files in order, and a file given twice counts once" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const collected = try collect(arena_state.allocator(), testing.io, Dir.cwd(), &.{
        "testdata/snippets/02_ternary_chain.sv",
        "testdata/snippets",
        "testdata/no_such_path",
    }, &.{});
    try testing.expectEqualStrings("testdata/snippets/02_ternary_chain.sv", collected.paths[0]);
    try testing.expectEqualStrings("testdata/snippets/01_mux_assign.sv", collected.paths[1]);
    try testing.expectEqualStrings("testdata/snippets/03_ternary_nested.sv", collected.paths[2]);
    try testing.expectEqual(@as(usize, 1), collected.failures.len);
    try testing.expectEqualStrings("testdata/no_such_path", collected.failures[0].path);
    try testing.expectEqual(error.FileNotFound, collected.failures[0].cause);
}

test "a hidden folder is searched only when it is given by name" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var folder = testing.tmpDir(.{});
    defer folder.cleanup();
    try folder.dir.createDirPath(testing.io, "rtl/.cache");
    try folder.dir.writeFile(testing.io, .{ .sub_path = "rtl/top.sv", .data = "" });
    try folder.dir.writeFile(testing.io, .{ .sub_path = "rtl/.cache/old.sv", .data = "" });

    const searched = try collect(arena, testing.io, folder.dir, &.{"rtl"}, &.{});
    try testing.expectEqual(@as(usize, 1), searched.paths.len);
    try testing.expectEqualStrings("rtl/top.sv", searched.paths[0]);

    const given = try collect(arena, testing.io, folder.dir, &.{"rtl/.cache"}, &.{});
    try testing.expectEqual(@as(usize, 1), given.paths.len);
    try testing.expectEqualStrings("rtl/.cache/old.sv", given.paths[0]);
}

test "a path that is given and is no folder is taken as a file" {
    // A shell gives a pipe for `<(...)`. /dev/null is a device, which is no regular file too.
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const collected = try collect(arena_state.allocator(), testing.io, Dir.cwd(), &.{"/dev/null"}, &.{});
    try testing.expectEqual(@as(usize, 0), collected.failures.len);
    try testing.expectEqual(@as(usize, 1), collected.paths.len);
    try testing.expectEqualStrings("/dev/null", collected.paths[0]);
}

test "an exclude matches a run of whole names at any depth" {
    const cases = [_]struct { path: []const u8, exclude: []const u8, excluded: bool }{
        .{ .path = "rtl/ip/pll/a.v", .exclude = "ip", .excluded = true },
        .{ .path = "rtl/ip/pll/a.v", .exclude = "ip/pll", .excluded = true },
        .{ .path = "rtl/ip/pll/a.v", .exclude = "a.v", .excluded = true },
        .{ .path = "/work/rtl/ip/pll/a.v", .exclude = "rtl/ip", .excluded = true },
        // The run may start at a name that is in the path twice.
        .{ .path = "ip/ip/pll/a.v", .exclude = "ip/pll", .excluded = true },
        // A `./` in front and a `/` at the end change nothing.
        .{ .path = "./rtl/ip/a.v", .exclude = "rtl/ip/", .excluded = true },
        .{ .path = "rtl/ip/a.v", .exclude = "./rtl", .excluded = true },
        // Whole names only, and in the order of the exclude.
        .{ .path = "rtl/ip/pll_b/a.v", .exclude = "ip/pll", .excluded = false },
        .{ .path = "rtl/ip/a.v", .exclude = "a", .excluded = false },
        .{ .path = "rtl/ip/pll/a.v", .exclude = "pll/ip", .excluded = false },
        .{ .path = "rtl/ip/a.v", .exclude = "ip/a.v/more", .excluded = false },
        // An exclude with no name leaves nothing out.
        .{ .path = "rtl/ip/a.v", .exclude = "", .excluded = false },
        .{ .path = "rtl/ip/a.v", .exclude = "./", .excluded = false },
    };
    for (cases) |case| {
        try testing.expectEqual(case.excluded, is_excluded(case.path, &.{case.exclude}));
    }
    try testing.expect(!is_excluded("rtl/ip/a.v", &.{}));
    try testing.expect(is_excluded("rtl/ip/a.v", &.{ "sim", "ip" }));
}

test "an excluded folder is not searched, and an excluded file is not taken" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const without_folders = try collect(arena, testing.io, Dir.cwd(), &.{"testdata"}, &.{ "snippets", "testdata/broken", "baseline", "waivers" });
    try testing.expectEqual(@as(usize, 1), without_folders.paths.len);
    try testing.expectEqualStrings("testdata/limits/default_limit.sv", without_folders.paths[0]);

    const without_file = try collect(arena, testing.io, Dir.cwd(), &.{"testdata/snippets"}, &.{"01_mux_assign.sv"});
    try testing.expectEqualStrings("testdata/snippets/02_ternary_chain.sv", without_file.paths[0]);

    // An exclude also holds for a path that is given by name, a path that is not there included.
    const given = try collect(arena, testing.io, Dir.cwd(), &.{
        "testdata/snippets/01_mux_assign.sv",
        "testdata/snippets",
        "testdata/no_such_path/snippets",
    }, &.{"snippets"});
    try testing.expectEqual(@as(usize, 0), given.paths.len);
    try testing.expectEqual(@as(usize, 0), given.failures.len);
}
