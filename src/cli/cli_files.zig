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

const Collector = struct {
    arena: Allocator,
    io: std.Io,
    cwd: Dir,
    paths: std.ArrayList([]const u8) = .empty,
    failures: std.ArrayList(Failure) = .empty,
    /// The paths that are in `paths`, so that a file given twice is scored once.
    seen: std.StringHashMapUnmanaged(void) = .empty,

    fn add(collector: *Collector, path: []const u8) Allocator.Error!void {
        const entry = try collector.seen.getOrPut(collector.arena, path);
        if (entry.found_existing) return;
        try collector.paths.append(collector.arena, path);
    }

    fn fail(collector: *Collector, path: []const u8, cause: anyerror) Allocator.Error!void {
        try collector.failures.append(collector.arena, .{ .path = path, .cause = cause });
    }
};

/// Lists the files of `given`. A file is taken as given, whatever its ending. A folder gives
/// each source file under it, except under the folders whose names start with a dot.
pub fn collect(arena: Allocator, io: std.Io, cwd: Dir, given: []const []const u8) Allocator.Error!Collected {
    var collector: Collector = .{ .arena = arena, .io = io, .cwd = cwd };
    for (given) |path| {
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
    return .{ .paths = collector.paths.items, .failures = collector.failures.items };
}

fn add_folder(collector: *Collector, folder: []const u8) !void {
    var dir = try collector.cwd.openDir(collector.io, folder, .{ .iterate = true });
    defer dir.close(collector.io);
    var walker = try dir.walkSelectively(collector.arena);
    defer walker.deinit();

    var found: std.ArrayList([]const u8) = .empty;
    while (try walker.next(collector.io)) |entry| {
        switch (entry.kind) {
            .directory => if (!is_hidden(entry.basename)) try walker.enter(collector.io, entry),
            .file => if (is_source(entry.basename)) {
                try found.append(collector.arena, try std.fs.path.join(collector.arena, &.{ folder, entry.path }));
            },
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
    });
    try testing.expectEqualStrings("testdata/snippets/02_ternary_chain.sv", collected.paths[0]);
    try testing.expectEqualStrings("testdata/snippets/01_mux_assign.sv", collected.paths[1]);
    try testing.expectEqualStrings("testdata/snippets/03_ternary_nested.sv", collected.paths[2]);
    try testing.expectEqual(@as(usize, 1), collected.failures.len);
    try testing.expectEqualStrings("testdata/no_such_path", collected.failures[0].path);
    try testing.expectEqual(error.FileNotFound, collected.failures[0].cause);
}
