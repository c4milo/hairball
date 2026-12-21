// SPDX-License-Identifier: Apache-2.0

//! Tests of the SARIF report over scores written by hand, so that they do not need the
//! parser. The report has a line for each member and each element, two blanks a level, and
//! each test states the parts of it that it checks.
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
    .{ .path = "./rtl/the decoder.sv", .score = 4, .containers = &decoder_containers, .unparsed = &.{} },
};

/// The start of each report: the schema, the version and the tool.
const head =
    \\{
    \\  "$schema": "https://json.schemastore.org/sarif-2.1.0.json",
    \\  "version": "2.1.0",
    \\  "runs": [
    \\    {
    \\      "tool": {
    \\        "driver": {
    \\          "name": "hairball",
    \\          "version": "1.2.3",
    \\          "informationUri": "https://github.com/c4milo/hairball",
    \\          "rules": [
    \\            {
    \\              "id": "unit-score",
    \\              "name": "UnitScore",
    \\
;

/// The end of a report with no result.
const no_result =
    \\      "results": []
    \\    }
    \\  ]
    \\}
    \\
;

fn sarif(arena: std.mem.Allocator, scored: []const score.FileScore, options: report.Options) ![]const u8 {
    var output: std.Io.Writer.Allocating = .init(arena);
    try report.write_sarif(&output.writer, arena, scored, options, "1.2.3");
    return output.written();
}

fn count(text: []const u8, part: []const u8) usize {
    return std.mem.count(u8, text, part);
}

test "a run with no finding has the rules and no result" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const text = try sarif(arena_state.allocator(), &files, .{ .unit_limit = 3, .container_limit = 4 });
    try testing.expect(std.mem.startsWith(u8, text, head));
    try testing.expect(std.mem.endsWith(u8, text, no_result));
    // Each rule has what GitHub needs of it.
    for ([_][]const u8{ "unit-score", "module-score", "baseline", "not-parsed", "waiver" }) |id| {
        try testing.expectEqual(@as(usize, 1), count(text, try std.fmt.allocPrint(arena_state.allocator(), "\"id\": \"{s}\",", .{id})));
    }
    for ([_][]const u8{
        "\"shortDescription\": {\n", "\"fullDescription\": {\n", "\"help\": {\n",
        "\"markdown\": \"",          "\\n\\nRead more: [",       "\"helpUri\": \"https://github.com/c4milo/hairball#",
    }) |key| {
        try testing.expectEqual(@as(usize, 5), count(text, key));
    }
    try testing.expectEqual(@as(usize, 0), count(text, "null"));
}

test "a unit over the limit is a result with its line, its increments and links to them" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const text = try sarif(arena_state.allocator(), &files, .{ .unit_limit = 2 });
    try testing.expect(std.mem.endsWith(u8, text,
        \\      "results": [
        \\        {
        \\          "ruleId": "unit-score",
        \\          "ruleIndex": 0,
        \\          "level": "error",
        \\          "message": {
        \\            "text": "always_comb p_decode in module decoder scored 3 (max 2). The largest points: [+2 case (nesting 1) on line 5](2), [+1 if on line 4](1)."
        \\          },
        \\          "locations": [
        \\            {
        \\              "physicalLocation": {
        \\                "artifactLocation": {
        \\                  "uri": "rtl/the%20decoder.sv"
        \\                },
        \\                "region": {
        \\                  "startLine": 3,
        \\                  "endLine": 3
        \\                }
        \\              }
        \\            }
        \\          ],
        \\          "relatedLocations": [
        \\            {
        \\              "id": 1,
        \\              "physicalLocation": {
        \\                "artifactLocation": {
        \\                  "uri": "rtl/the%20decoder.sv"
        \\                },
        \\                "region": {
        \\                  "startLine": 4,
        \\                  "endLine": 4
        \\                }
        \\              },
        \\              "message": {
        \\                "text": "+1 if"
        \\              }
        \\            },
        \\            {
        \\              "id": 2,
        \\              "physicalLocation": {
        \\                "artifactLocation": {
        \\                  "uri": "rtl/the%20decoder.sv"
        \\                },
        \\                "region": {
        \\                  "startLine": 5,
        \\                  "endLine": 5
        \\                }
        \\              },
        \\              "message": {
        \\                "text": "+2 case (nesting 1)"
        \\              }
        \\            }
        \\          ]
        \\        }
        \\      ]
        \\    }
        \\  ]
        \\}
        \\
    ));
}

test "a container over the limit is a result of the rule module-score" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const text = try sarif(arena_state.allocator(), &files, .{ .container_limit = 3 });
    try testing.expect(std.mem.endsWith(u8, text,
        \\      "results": [
        \\        {
        \\          "ruleId": "module-score",
        \\          "ruleIndex": 1,
        \\          "level": "error",
        \\          "message": {
        \\            "text": "module decoder scored 4 (max 3)."
        \\          },
        \\          "locations": [
        \\            {
        \\              "physicalLocation": {
        \\                "artifactLocation": {
        \\                  "uri": "rtl/the%20decoder.sv"
        \\                },
        \\                "region": {
        \\                  "startLine": 1,
        \\                  "endLine": 1
        \\                }
        \\              }
        \\            }
        \\          ],
        \\          "relatedLocations": []
        \\        }
        \\      ]
        \\    }
        \\  ]
        \\}
        \\
    ));
}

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

test "a score that the baseline covers is no result, and each stale line is one" {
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
    comparison.file = "ci/base.txt";
    const text = try sarif(arena, &files, .{ .unit_limit = 0, .baseline = &comparison });
    try testing.expectEqual(@as(usize, 0), count(text, "\"ruleId\":\"unit-score\""));
    try testing.expect(std.mem.endsWith(u8, text,
        \\      "results": [
        \\        {
        \\          "ruleId": "baseline",
        \\          "ruleIndex": 2,
        \\          "level": "error",
        \\          "message": {
        \\            "text": "module scope in module decoder scored 1, and the baseline records 2."
        \\          },
        \\          "locations": [
        \\            {
        \\              "physicalLocation": {
        \\                "artifactLocation": {
        \\                  "uri": "rtl/the%20decoder.sv"
        \\                },
        \\                "region": {
        \\                  "startLine": 1,
        \\                  "endLine": 1
        \\                }
        \\              }
        \\            }
        \\          ],
        \\          "relatedLocations": []
        \\        },
        \\        {
        \\          "ruleId": "baseline",
        \\          "ruleIndex": 2,
        \\          "level": "error",
        \\          "message": {
        \\            "text": "task send in module decoder of decoder.sv is recorded at 4 and is no longer over the limit."
        \\          },
        \\          "locations": [
        \\            {
        \\              "physicalLocation": {
        \\                "artifactLocation": {
        \\                  "uri": "ci/base.txt"
        \\                },
        \\                "region": {
        \\                  "startLine": 7,
        \\                  "endLine": 7
        \\                }
        \\              }
        \\            }
        \\          ],
        \\          "relatedLocations": []
        \\        }
        \\      ]
        \\    }
        \\  ]
        \\}
        \\
    ));
}

test "a region that was not parsed is a warning over its lines" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const broken = [_]score.FileScore{.{
        .path = "/work/rtl/top.v",
        .score = 0,
        .containers = &.{},
        .unparsed = &.{ .{ .first = 7, .last = 7 }, .{ .first = 40, .last = 42 } },
    }};
    const text = try sarif(arena_state.allocator(), &broken, .{ .unit_limit = 15 });
    try testing.expect(std.mem.endsWith(u8, text,
        \\      "results": [
        \\        {
        \\          "ruleId": "not-parsed",
        \\          "ruleIndex": 3,
        \\          "level": "warning",
        \\          "message": {
        \\            "text": "line 7 was not parsed and has no score."
        \\          },
        \\          "locations": [
        \\            {
        \\              "physicalLocation": {
        \\                "artifactLocation": {
        \\                  "uri": "file:///work/rtl/top.v"
        \\                },
        \\                "region": {
        \\                  "startLine": 7,
        \\                  "endLine": 7
        \\                }
        \\              }
        \\            }
        \\          ],
        \\          "relatedLocations": []
        \\        },
        \\        {
        \\          "ruleId": "not-parsed",
        \\          "ruleIndex": 3,
        \\          "level": "warning",
        \\          "message": {
        \\            "text": "lines 40 to 42 were not parsed and have no score."
        \\          },
        \\          "locations": [
        \\            {
        \\              "physicalLocation": {
        \\                "artifactLocation": {
        \\                  "uri": "file:///work/rtl/top.v"
        \\                },
        \\                "region": {
        \\                  "startLine": 40,
        \\                  "endLine": 42
        \\                }
        \\              }
        \\            }
        \\          ],
        \\          "relatedLocations": []
        \\        }
        \\      ]
        \\    }
        \\  ]
        \\}
        \\
    ));
}

/// The report of one task `send` of a module `top`, with `increments` and a limit of 0.
fn sarif_of_task(arena: std.mem.Allocator, name: []const u8, increments: []const score.Increment) ![]const u8 {
    var total: u32 = 0;
    for (increments) |increment| total += increment.cost;
    const units = [_]score.Unit{.{ .kind = .task, .name = name, .line = 2, .score = total, .increments = increments }};
    const containers = [_]score.Container{
        .{ .kind = .module, .name = "top", .line = 1, .score = total, .max_unit = total, .units = &units },
    };
    const scored = [_]score.FileScore{.{ .path = "top.sv", .score = total, .containers = &containers, .unparsed = &.{} }};
    return sarif(arena, &scored, .{ .unit_limit = 0 });
}

test "a name that is not UTF-8 still gives a JSON text" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const text = try sarif_of_task(arena_state.allocator(), "se\xffnd", &.{
        .{ .line = 3, .cost = 1, .nesting = 0, .what = "if" },
    });
    try testing.expect(std.mem.indexOf(u8, text, "\"text\": \"task se\u{fffd}nd in module top scored 1 (max 0). The largest points: ") != null);
}

test "the message links the five largest increments, the largest first" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    // Two add 3 and two add 2: the order of the file settles which comes first. The two
    // that add 1 are the smallest of seven, so they have no link.
    const text = try sarif_of_task(arena_state.allocator(), "send", &.{
        .{ .line = 2, .cost = 0, .nesting = 0, .what = "reset frame" },
        .{ .line = 3, .cost = 1, .nesting = 0, .what = "if" },
        .{ .line = 4, .cost = 3, .nesting = 2, .what = "if" },
        .{ .line = 5, .cost = 2, .nesting = 1, .what = "for" },
        .{ .line = 6, .cost = 3, .nesting = 2, .what = "case" },
        .{ .line = 7, .cost = 1, .nesting = 0, .what = "else" },
        .{ .line = 8, .cost = 4, .nesting = 3, .what = "if" },
        .{ .line = 9, .cost = 2, .nesting = 1, .what = "while" },
    });
    try testing.expect(std.mem.indexOf(u8, text,
        \\"text": "task send in module top scored 16 (max 0). The largest points: [+4 if (nesting 3) on line 8](7), [+3 if (nesting 2) on line 4](3), [+3 case (nesting 2) on line 6](5), [+2 for (nesting 1) on line 5](4), [+2 while (nesting 1) on line 9](8)."
    ) != null);
    // Each increment is still a related location, with or without a link: the file is named
    // once for the result and once for each of the 8.
    try testing.expectEqual(@as(usize, 9), count(text, "\"uri\": \"top.sv\"\n"));
    try testing.expect(std.mem.indexOf(u8, text, "\"id\": 8,\n") != null);
}

test "an increment that adds nothing has no link, and the text of a link is escaped" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    // No construct has such a name today. SARIF takes `[`, `]` and `\` in the text of a
    // link with a `\` before each, and JSON then writes each `\` twice.
    const text = try sarif_of_task(arena_state.allocator(), "send", &.{
        .{ .line = 2, .cost = 0, .nesting = 0, .what = "reset frame" },
        .{ .line = 3, .cost = 1, .nesting = 0, .what = "a[1]\\b" },
    });
    try testing.expect(std.mem.indexOf(u8, text,
        \\"text": "task send in module top scored 1 (max 0). The largest points: [+1 a\\[1\\]\\\\b on line 3](2)."
    ) != null);
}
