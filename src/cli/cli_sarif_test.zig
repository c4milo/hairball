// SPDX-License-Identifier: Apache-2.0

//! Tests of `--sarif` through the command line: the report is one JSON text, it holds a
//! result for each finding that the table prints, and the help of each rule links a heading
//! of the README by its text.
const std = @import("std");
const stdx = @import("stdx");
const cli = @import("cli.zig");
const golden = @import("cli_golden_test.zig");

const Allocator = std.mem.Allocator;
const testing = std.testing;
const json = stdx.encoding.json;

/// The most bytes of the README.
const readme_len_max = 1_048_576;

/// The most bytes of one string of a report, with its escapes read.
const string_len_max = 4096;

/// What starts each help link of a rule: the page of the tool, and the mark before a heading.
const help_prefix = "https://github.com/c4milo/hairball#";

const baseline_run = [_][:0]const u8{
    "--threshold", "2", "--module-threshold", "10", "--baseline", "testdata/baseline/older.txt", "testdata/baseline/rtl",
};

/// The string values of the members named `name` in the JSON text `text`, in its order. The
/// call fails for a text that is not JSON.
fn member_strings(arena: Allocator, text: []const u8, name: []const u8) ![]const []const u8 {
    const storage = try arena.alloc(u8, string_len_max);
    var reader = json.TextReader.init(text, storage, .text, stdx.platform.CpuFeatures.none());
    try testing.expect(reader.next_text());
    var values: std.ArrayList([]const u8) = .empty;
    var named = false;
    while (try reader.next()) |item| {
        switch (item) {
            .name => |bytes| named = std.mem.eql(u8, bytes, name),
            .string => |bytes| {
                if (named) try values.append(arena, try arena.dupe(u8, bytes));
                named = false;
            },
            else => named = false,
        }
    }
    try testing.expect(!reader.next_text());
    return values.items;
}

test "the SARIF report is one JSON text with a result for each finding of the table" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const table = try golden.run(arena, &baseline_run);
    const sarif = try golden.run(arena, &([_][:0]const u8{"--sarif"} ++ baseline_run));
    try testing.expectEqual(cli.constants.exit_over_limit, table.status);
    try testing.expectEqual(table.status, sarif.status);
    try testing.expectEqualStrings(table.err, sarif.err);

    const findings = std.mem.count(u8, table.out, ": error: [");
    try testing.expect(findings != 0);
    const rules = try member_strings(arena, sarif.out, "ruleId");
    try testing.expectEqual(findings, rules.len);
    for ([_][]const u8{ "unit-score", "module-score", "baseline" }) |rule| {
        const lines = std.mem.count(u8, table.out, try std.fmt.allocPrint(arena, ": error: [{s}] ", .{rule}));
        var results: usize = 0;
        for (rules) |id| results += @intFromBool(std.mem.eql(u8, id, rule));
        try testing.expect(lines != 0);
        try testing.expectEqual(lines, results);
    }
}

test "a run with no finding gives status 0 and a report with no result" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const sarif = try golden.run(arena, &.{ "--sarif", "examples/after" });
    try testing.expectEqual(cli.constants.exit_ok, sarif.status);
    try testing.expectEqualStrings("", sarif.err);
    try testing.expectEqual(@as(usize, 0), (try member_strings(arena, sarif.out, "ruleId")).len);
    try testing.expectEqual(@as(usize, 4), (try member_strings(arena, sarif.out, "id")).len);
    try testing.expect(std.mem.endsWith(u8, sarif.out, "\"results\":[]}]}\n"));
}

/// The text of the heading that the line `line` of a markdown file is.
fn heading_text(line: []const u8) []const u8 {
    return std.mem.trim(u8, std.mem.trimStart(u8, line, "#"), " ");
}

/// The name that GitHub gives the heading `heading` in a link: small letters, digits, `-`
/// and `_` as they are, a `-` for each blank, and nothing for each other character.
fn heading_anchor(arena: Allocator, heading: []const u8) ![]const u8 {
    var anchor: std.ArrayList(u8) = .empty;
    for (heading) |byte| {
        if (byte == ' ') {
            try anchor.append(arena, '-');
        } else if (std.ascii.isAlphanumeric(byte) or byte == '-' or byte == '_') {
            try anchor.append(arena, std.ascii.toLower(byte));
        }
    }
    return anchor.items;
}

test "the help of each rule links a heading of the README by its text" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const readme = try std.Io.Dir.cwd().readFileAlloc(testing.io, "README.md", arena, .limited(readme_len_max));
    var headings: std.StringHashMapUnmanaged([]const u8) = .empty;
    var lines = std.mem.splitScalar(u8, readme, '\n');
    while (lines.next()) |line| {
        if (!std.mem.startsWith(u8, line, "#")) continue;
        const heading = heading_text(line);
        try headings.put(arena, try heading_anchor(arena, heading), heading);
    }

    const sarif = try golden.run(arena, &.{ "--sarif", "examples/after" });
    const links = try member_strings(arena, sarif.out, "helpUri");
    const helps = try member_strings(arena, sarif.out, "markdown");
    try testing.expectEqual(@as(usize, 4), links.len);
    try testing.expectEqual(links.len, helps.len);
    for (links, helps) |link, help| {
        errdefer std.debug.print("help link: {s}\nhelp: {s}\n", .{ link, help });
        try testing.expect(std.mem.startsWith(u8, link, help_prefix));
        const heading = headings.get(link[help_prefix.len..]) orelse return error.TestUnexpectedResult;
        // The markdown help ends with the link, under the text of the heading.
        try testing.expect(std.mem.endsWith(u8, help, try std.fmt.allocPrint(arena, "\n\nRead more: [{s}]({s})", .{ heading, link })));
    }
}
