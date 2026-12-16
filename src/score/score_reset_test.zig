// SPDX-License-Identifier: Apache-2.0

//! Cases for the reset frame of a clocked block: docs/metric.md, section 4.5.
const std = @import("std");
const score_test = @import("score_test.zig");

const Case = score_test.Case;

/// The body of one block, the line that opens the block, and the score of the file.
const Block = struct {
    name: []const u8,
    open: []const u8 = "always_ff @(posedge clk or negedge rst_n) begin",
    body: []const u8,
    score: u32,
};

fn expect_blocks(blocks: []const Block) !void {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const cases = try arena_state.allocator().alloc(Case, blocks.len);
    for (blocks, cases) |block, *case| {
        case.* = .{
            .name = block.name,
            .score = block.score,
            .source = try std.fmt.allocPrint(
                arena_state.allocator(),
                "module t;\n  {s}\n{s}\n  end\nendmodule\n",
                .{ block.open, block.body },
            ),
        };
    }
    try score_test.expect_cases(cases);
}

test "the frame is free and its bodies are not deeper" {
    try expect_blocks(&.{
        .{ .name = "negated signal", .score = 0, .body = "if (!rst_n) q <= 0; else q <= d;" },
        .{ .name = "plain signal", .score = 0, .body = "if (rst) q <= 0; else q <= d;" },
        .{ .name = "bitwise negation", .score = 0, .body = "if (~rst_n) q <= 0; else q <= d;" },
        .{ .name = "compared with a constant", .score = 0, .body = "if (rst_n == 1'b0) q <= 0; else q <= d;" },
        .{ .name = "in parentheses", .score = 0, .body = "if ((!rst_n)) q <= 0; else q <= d;" },
        .{
            .name = "not equal to a constant",
            .score = 0,
            .body = "if (rst_n != 1'b1) q <= 0; else q <= d;",
        },
        .{
            .name = "case equality",
            .score = 0,
            .body = "if (rst_n === 1'b0) q <= 0; else q <= d;",
        },
        .{
            .name = "case inequality",
            .score = 0,
            .body = "if (rst_n !== 1'b1) q <= 0; else q <= d;",
        },
        .{
            .name = "constant on the left",
            .score = 0,
            .body = "if (1'b0 == rst_n) q <= 0; else q <= d;",
        },
        .{
            .name = "a select of a signal",
            .score = 0,
            .body = "if (!ctrl.rst_n[0]) q <= 0; else q <= d;",
        },
        .{ .name = "the real logic is at level 0", .score = 1, .body = "if (!rst_n) q <= 0; else begin if (en) q <= d; end" },
        .{ .name = "else if after the frame is a new if", .score = 1, .body = "if (!rst_n) q <= 0; else if (en) q <= d;" },
        .{ .name = "else if and else after the frame", .score = 2, .body = "if (!rst_n) q <= 0; else if (en) q <= d; else q <= 0;" },
        .{ .name = "always with an edge", .score = 0, .open = "always @(posedge clk) begin", .body = "if (rst) q <= 0; else q <= d;" },
        .{ .name = "always_ff with one edge", .score = 0, .open = "always_ff @(posedge clk) begin", .body = "if (rst) q <= 0; else q <= d;" },
    });
}

test "what is not a frame is charged" {
    try expect_blocks(&.{
        .{ .name = "no else", .score = 1, .body = "if (!rst_n) q <= 0;" },
        .{ .name = "two signals", .score = 3, .body = "if (!rst_n || clear) q <= 0; else q <= d;" },
        .{ .name = "compared with a signal", .score = 2, .body = "if (state == other) q <= 0; else q <= d;" },
        .{
            .name = "a comparison that is no equality",
            .score = 2,
            .body = "if (count < 4) q <= 0; else q <= d;",
        },
        .{
            .name = "a negation of two signals",
            .score = 3,
            .body = "if (!(rst || clear)) q <= 0; else q <= d;",
        },
        .{ .name = "not the first statement", .score = 2, .body = "count <= count + 1;\nif (!rst_n) q <= 0; else q <= d;" },
        .{ .name = "combinational block", .score = 2, .open = "always_comb begin", .body = "if (!rst_n) q = 0; else q = d;" },
        .{ .name = "always with no edge", .score = 2, .open = "always @(*) begin", .body = "if (!rst_n) q = 0; else q = d;" },
        .{ .name = "latch", .score = 2, .open = "always_latch begin", .body = "if (!rst_n) q = 0; else q = d;" },
        .{ .name = "a second if with the shape of a frame", .score = 2, .body = "if (!rst_n) q <= 0; else q <= d;\nif (!rst_n) r <= 0; else r <= d;" },
    });
}

test "an else if after a frame pays for the level of its block" {
    try score_test.expect_cases(&.{
        // The generate `if` costs 1. The block in it starts at level 1, so the `else if`
        // after the frame costs 2.
        .{ .name = "a frame in a generate if", .score = 3, .source =
        \\module t #(parameter bit HAS_Q = 1) (input logic clk, rst_n, en, d, output logic q);
        \\  if (HAS_Q) begin : g_q
        \\    always_ff @(posedge clk or negedge rst_n) begin
        \\      if (!rst_n) q <= 1'b0;
        \\      else if (en) q <= d;
        \\    end
        \\  end
        \\endmodule
        \\
        },
    });
}

test "a frame with no begin and end" {
    try score_test.expect_cases(&.{
        .{ .name = "always_ff if", .score = 0, .source =
        \\module t(input logic clk, rst_n, d, output logic q);
        \\  always_ff @(posedge clk or negedge rst_n)
        \\    if (!rst_n) q <= 1'b0;
        \\    else q <= d;
        \\endmodule
        \\
        },
        .{ .name = "a frame in a named block", .score = 1, .source =
        \\module t(input logic clk, rst_n, en, d, output logic q);
        \\  always_ff @(posedge clk or negedge rst_n) begin : p_q
        \\    if (!rst_n) begin
        \\      q <= 1'b0;
        \\    end else begin
        \\      if (en) q <= d;
        \\    end
        \\  end
        \\endmodule
        \\
        },
    });
}
