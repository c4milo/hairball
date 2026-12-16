// SPDX-License-Identifier: Apache-2.0

//! Tests of files that are not plain modules: empty files, other line ends, code outside a
//! module, directives with no partner, and bytes that are no source text.
const std = @import("std");
const score = @import("score.zig");
const expect_cases = @import("score_test.zig").expect_cases;

const testing = std.testing;

test "a file with no code scores 0" {
    try expect_cases(&.{
        .{ .name = "empty", .score = 0, .source = "" },
        .{ .name = "white space", .score = 0, .source = "  \n\n\t\n" },
        .{ .name = "comments", .score = 0, .source = "// A line.\n/* Two\n   lines. */\n" },
    });
}

test "the line ends and the first bytes of a file do not change its score" {
    try expect_cases(&.{
        .{
            .name = "carriage return and line feed",
            .score = 1,
            .source = "module m(input logic a, output logic y);\r\n" ++
                "  always_comb begin\r\n    y = 1'b0;\r\n    if (a) y = 1'b1;\r\n  end\r\n" ++
                "endmodule\r\n",
        },
        .{
            .name = "byte order mark",
            .score = 1,
            .source = "\xEF\xBB\xBFmodule m(input logic a, output logic y);\n" ++
                "  assign y = a ? 1'b1 : 1'b0;\nendmodule\n",
        },
        .{
            .name = "no line end after the last line",
            .score = 1,
            .source = "module m(input logic a, output logic y);\n" ++
                "  assign y = a ? 1'b1 : 1'b0;\nendmodule",
        },
    });
}

test "a line number counts the line ends of the file as written" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var engine = try score.Engine.init(testing.allocator);
    defer engine.deinit();
    const result = try engine.score(arena_state.allocator(), "test.sv", "\xEF\xBB\xBF" ++
        "module m(input logic a, output logic y);\r\n" ++
        "  always_comb begin\r\n    y = 1'b0;\r\n    if (a) y = 1'b1;\r\n  end\r\n" ++
        "endmodule\r\n");
    const unit = result.containers[0].units[0];
    try testing.expectEqual(@as(u32, 2), unit.line);
    try testing.expectEqual(@as(u32, 4), unit.increments[0].line);
}

test "code outside a module is scored" {
    try expect_cases(&.{
        .{ .name = "statements with no module", .score = 2, .source =
        \\if (a) x = 1;
        \\assign y = a ? b : c;
        \\
        },
        .{ .name = "a module in a module", .score = 2, .source =
        \\module outer(input logic a, output logic x);
        \\  module inner(input logic b, output logic y);
        \\    assign y = b ? 1'b1 : 1'b0;
        \\  endmodule
        \\  always_comb begin
        \\    x = 1'b0;
        \\    if (a) x = 1'b1;
        \\  end
        \\endmodule
        \\
        },
    });
}

test "a module in a module is a container of its own" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var engine = try score.Engine.init(testing.allocator);
    defer engine.deinit();
    const result = try engine.score(arena_state.allocator(), "test.sv",
        \\module outer(input logic a, output logic x);
        \\  module inner(input logic b, output logic y);
        \\    assign y = b ? 1'b1 : 1'b0;
        \\  endmodule
        \\  assign x = a && b || c;
        \\endmodule
        \\
    );
    try testing.expectEqual(@as(usize, 2), result.containers.len);
    try testing.expectEqualStrings("outer", result.containers[0].name);
    try testing.expectEqual(@as(u32, 2), result.containers[0].score);
    try testing.expectEqualStrings("inner", result.containers[1].name);
    try testing.expectEqual(@as(u32, 1), result.containers[1].score);
}

test "a directive with no partner does not break the depth" {
    try expect_cases(&.{
        // An `endif` with no `ifdef` closes nothing.
        .{ .name = "endif with no ifdef", .score = 1, .source =
        \\module m(input logic a, output logic y);
        \\`endif
        \\  always_comb begin
        \\    y = 1'b0;
        \\    if (a) y = 1'b1;
        \\  end
        \\endmodule
        \\
        },
        .{ .name = "two endif with no ifdef, then an ifdef", .score = 3, .source =
        \\module m(input logic a, output logic y);
        \\`endif
        \\`endif
        \\`ifdef FAST
        \\  always_comb begin
        \\    y = 1'b0;
        \\    if (a) y = 1'b1;
        \\  end
        \\`endif
        \\endmodule
        \\
        },
        .{ .name = "ifdef with no endif", .score = 3, .source =
        \\module m(input logic a, output logic y);
        \\`ifdef FAST
        \\  always_comb begin
        \\    y = 1'b0;
        \\    if (a) y = 1'b1;
        \\  end
        \\endmodule
        \\
        },
    });
}

test "bytes that are no source text give a region with no score" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var engine = try score.Engine.init(testing.allocator);
    defer engine.deinit();
    const result = try engine.score(
        arena_state.allocator(),
        "test.sv",
        "\x00\x01\x02\xff\xfe module \x00\x00 if (a) \x7f\x80\n\x00",
    );
    try testing.expectEqual(@as(usize, 1), result.unparsed.len);
    try testing.expectEqual(score.LineRange{ .first = 1, .last = 2 }, result.unparsed[0]);
    try testing.expectEqual(@as(u32, 0), result.score);
}
