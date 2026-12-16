// SPDX-License-Identifier: Apache-2.0

//! Cases for `` `ifdef `` and the include guard: docs/metric.md, section 4.6.
const std = @import("std");
const score = @import("score.zig");
const expect_cases = @import("score_test.zig").expect_cases;

const testing = std.testing;

/// Checks the file score of `source`, which holds the one region `region` that the parser
/// did not read.
fn expect_score_with_region(source: []const u8, expected: u32, region: score.LineRange) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var engine = try score.Engine.init(testing.allocator);
    defer engine.deinit();
    const result = try engine.score(arena_state.allocator(), "test.sv", source);
    try testing.expectEqual(@as(usize, 1), result.unparsed.len);
    try testing.expectEqual(region, result.unparsed[0]);
    try testing.expectEqual(expected, result.score);
}

/// One module, the score of its module scope line, and the score of each other unit in file
/// order.
const UnitCase = struct {
    name: []const u8,
    source: []const u8,
    scope: u32,
    units: []const u32,
};

/// Checks which unit takes the points of each case. A failure names the case.
fn expect_units(cases: []const UnitCase) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var engine = try score.Engine.init(testing.allocator);
    defer engine.deinit();
    for (cases) |case| {
        const result = try engine.score(arena, case.name, case.source);
        errdefer std.debug.print("case: {s}\n", .{case.name});
        try testing.expectEqual(@as(usize, 0), result.unparsed.len);
        try testing.expectEqual(@as(usize, 1), result.containers.len);
        var scope: u32 = 0;
        var units: std.ArrayList(u32) = .empty;
        for (result.containers[0].units) |unit| {
            if (unit.kind == .scope) scope = unit.score else try units.append(arena, unit.score);
        }
        try testing.expectEqual(case.scope, scope);
        try testing.expectEqualSlices(u32, case.units, units.items);
    }
}

test "ifdef, ifndef, elsif and else" {
    try expect_cases(&.{
        .{ .name = "ifdef at module scope", .score = 1, .source =
        \\module d(input logic a, output logic y);
        \\`ifdef FAST
        \\  assign y = a;
        \\`endif
        \\endmodule
        \\
        },
        .{ .name = "ifndef and else", .score = 2, .source =
        \\module d(input logic a, b, output logic y);
        \\`ifndef FAST
        \\  assign y = a;
        \\`else
        \\  assign y = b;
        \\`endif
        \\endmodule
        \\
        },
        .{ .name = "elsif and else", .score = 3, .source =
        \\module d(input logic a, b, c, output logic y);
        \\`ifdef FAST
        \\  assign y = a;
        \\`elsif SMALL
        \\  assign y = b;
        \\`else
        \\  assign y = c;
        \\`endif
        \\endmodule
        \\
        },
        .{ .name = "nested", .score = 3, .source =
        \\module d(input logic a, output logic y);
        \\`ifdef FAST
        \\`ifdef SMALL
        \\  assign y = a;
        \\`endif
        \\`endif
        \\endmodule
        \\
        },
        .{ .name = "two in a row", .score = 2, .source =
        \\module d(input logic a, b, output logic y, z);
        \\`ifdef FAST
        \\  assign y = a;
        \\`endif
        \\`ifdef SMALL
        \\  assign z = b;
        \\`endif
        \\endmodule
        \\
        },
        .{ .name = "around a module", .score = 1, .source =
        \\`ifdef SIMULATION
        \\module d(input logic a, output logic y);
        \\  assign y = a;
        \\endmodule
        \\`endif
        \\
        },
    });
}

test "the depth of an ifdef carries into the units (V5)" {
    try expect_cases(&.{
        .{ .name = "a block in an ifdef", .score = 3, .source =
        \\module d(input logic a, b, output logic y);
        \\`ifdef FAST
        \\  always_comb begin
        \\    y = 1'b0;
        \\    if (a) y = b;
        \\  end
        \\`endif
        \\endmodule
        \\
        },
        .{ .name = "an ifdef in a block", .score = 3, .source =
        \\module d(input logic a, b, output logic y);
        \\  always_comb begin
        \\    y = 1'b0;
        \\`ifdef FAST
        \\    if (a) y = b;
        \\`endif
        \\  end
        \\endmodule
        \\
        },
        // Code with no score takes no charge for its `ifdef`, and the depth still follows it.
        .{ .name = "an ifdef in a covergroup", .score = 3, .source =
        \\module d(input logic clk, a, b, output logic y);
        \\`ifdef FORMAL
        \\  covergroup cg @(posedge clk);
        \\`ifdef STRICT
        \\    coverpoint a;
        \\`endif
        \\    coverpoint b;
        \\  endgroup
        \\  always_comb begin
        \\    y = 1'b0;
        \\    if (a) y = b;
        \\  end
        \\`endif
        \\endmodule
        \\
        },
        .{ .name = "an ifdef in an assertion", .score = 3, .source =
        \\module d(input logic a, b, output logic y);
        \\  always_comb begin
        \\    y = 1'b0;
        \\`ifdef CHECKS
        \\    assert (a
        \\`ifdef STRICT
        \\      && b
        \\`endif
        \\    );
        \\    if (a) y = b;
        \\`endif
        \\  end
        \\endmodule
        \\
        },
        .{ .name = "after the endif the depth is back", .score = 2, .source =
        \\module d(input logic a, b, output logic y, z);
        \\`ifdef FAST
        \\  assign z = a;
        \\`endif
        \\  always_comb begin
        \\    y = 1'b0;
        \\    if (a) y = b;
        \\  end
        \\endmodule
        \\
        },
    });
}

// The grammar takes a directive between items and between statements. The parser passes over
// one that is in the middle of a port list or of an expression.
test "a directive that the parser passed over still opens or closes a level" {
    try expect_cases(&.{
        .{ .name = "an endif in an assertion closes the ifdef before it", .score = 2, .source =
        \\module d(input logic a, b, output logic y);
        \\  always_comb begin
        \\    y = 1'b0;
        \\`ifdef CHECKS
        \\    assert (a
        \\`endif
        \\    );
        \\    if (a) y = b;
        \\  end
        \\endmodule
        \\
        },
        .{ .name = "an ifdef in an assertion is open after it", .score = 2, .source =
        \\module d(input logic a, b, output logic y);
        \\  always_comb begin
        \\    y = 1'b0;
        \\    assert (a
        \\`ifdef CHECKS
        \\    );
        \\    if (a) y = b;
        \\`endif
        \\  end
        \\endmodule
        \\
        },
    });
}

test "an ifdef around the one port of a module is closed after the port list" {
    // The `ifdef` is a node and costs 1. The parser passes over the `endif`.
    try expect_score_with_region(
        \\module d (
        \\`ifdef SIMULATION
        \\  input logic clk
        \\`endif
        \\);
        \\  logic y;
        \\  always_comb begin
        \\    y = 1'b0;
        \\    if (clk) y = 1'b1;
        \\  end
        \\endmodule
        \\
    , 2, .{ .first = 4, .last = 4 });
}

test "an include guard stays free around a directive that the parser passed over" {
    try expect_score_with_region(
        \\`ifndef BENCH_SV
        \\`define BENCH_SV
        \\module d (
        \\`ifdef SIMULATION
        \\  input logic clk
        \\`endif
        \\);
        \\  logic y;
        \\  always_comb begin
        \\    y = 1'b0;
        \\    if (clk) y = 1'b1;
        \\  end
        \\endmodule
        \\`endif
        \\
    , 2, .{ .first = 6, .last = 6 });
}

test "an include guard is free" {
    try expect_cases(&.{
        .{ .name = "guard around a package", .score = 1, .source =
        \\// A header.
        \\`ifndef HELPERS_SVH
        \\`define HELPERS_SVH
        \\package helpers;
        \\  function automatic int clamp(int value);
        \\    if (value < 0) return 0;
        \\    return value;
        \\  endfunction
        \\endpackage
        \\`endif // HELPERS_SVH
        \\
        },
        .{ .name = "an ifdef in a guard is at level 0", .score = 1, .source =
        \\`ifndef CONFIG_VH
        \\`define CONFIG_VH
        \\`ifdef FAST
        \\`define WIDTH 8
        \\`endif
        \\`endif
        \\
        },
        .{ .name = "an ifndef with no define of its name is charged", .score = 1, .source =
        \\`ifndef SYNTHESIS
        \\module d(input logic a, output logic y);
        \\  assign y = a;
        \\endmodule
        \\`endif
        \\
        },
        .{ .name = "an ifndef with an else is charged", .score = 6, .source =
        \\`ifndef PICK_SV
        \\`define PICK_SV
        \\module d(input logic a, output logic y);
        \\  always_comb begin
        \\    y = 1'b0;
        \\    if (a) y = 1'b1;
        \\  end
        \\endmodule
        \\`else
        \\module e(input logic a, output logic y);
        \\  always_comb begin
        \\    y = 1'b0;
        \\    if (a) y = 1'b1;
        \\  end
        \\endmodule
        \\`endif
        \\
        },
        .{ .name = "a define of a longer name makes no guard", .score = 3, .source =
        \\`ifndef PICK
        \\`define PICK_OTHER
        \\module d(input logic a, output logic y);
        \\  always_comb begin
        \\    y = 1'b0;
        \\    if (a) y = 1'b1;
        \\  end
        \\endmodule
        \\`endif
        \\
        },
        .{ .name = "an ifndef that does not wrap the file is charged", .score = 1, .source =
        \\`ifndef WIDTH
        \\`define WIDTH 8
        \\`endif
        \\module d(input logic a, output logic y);
        \\  assign y = a;
        \\endmodule
        \\
        },
    });
}

// The grammar takes one directive after the body of an `if`, so that an `` `ifdef `` can wrap
// an `else`. With no `else` after it, the directive comes after the `if` in the file.
test "a directive after an if with no else is charged after the if" {
    try expect_units(&.{
        .{ .name = "ifdef after an always block", .scope = 1, .units = &.{1}, .source =
        \\module m(input logic c, e, d, output logic q);
        \\  always @(posedge c)
        \\    if (e) q <= d;
        \\`ifdef TIMING
        \\  wire x;
        \\`endif
        \\endmodule
        \\
        },
        .{ .name = "else between two always blocks", .scope = 2, .units = &.{ 2, 0 }, .source =
        \\module m(input logic c, e, d, output logic q);
        \\`ifdef FAST
        \\  always @(posedge c)
        \\    if (e) q <= d;
        \\`else
        \\  always @(posedge c)
        \\    q <= d;
        \\`endif
        \\endmodule
        \\
        },
        .{ .name = "endif after an always block closes the level", .scope = 1, .units = &.{ 2, 2 }, .source =
        \\module m(input logic c, e, d, a, output logic q, x);
        \\`ifdef FAST
        \\  always @(posedge c)
        \\    if (e) q <= d;
        \\`endif
        \\  always_comb
        \\    if (a) x = 1'b1;
        \\    else x = 1'b0;
        \\endmodule
        \\
        },
        .{ .name = "after an else if", .scope = 1, .units = &.{1}, .source =
        \\module m(input logic c, e, f, d, output logic q);
        \\  always @(posedge c)
        \\    if (e) q <= d;
        \\    else if (f) q <= 1'b0;
        \\`ifdef TIMING
        \\  wire x;
        \\`endif
        \\endmodule
        \\
        },
        .{ .name = "comments around the directive", .scope = 1, .units = &.{1}, .source =
        \\module m(input logic c, e, d, output logic q);
        \\  always @(posedge c)
        \\    if (e) q <= d;
        \\  // timing
        \\`ifdef TIMING // only for simulation
        \\  wire x;
        \\`endif
        \\endmodule
        \\
        },
        // Each `if` takes one directive. The second `` `ifdef `` is inside the first.
        .{ .name = "two directives after two ifs", .scope = 3, .units = &.{3}, .source =
        \\module m(input logic c, a, b, d, output logic q);
        \\  always @(posedge c)
        \\    if (a)
        \\      if (b) q <= d;
        \\`ifdef FAST
        \\`ifdef SMALL
        \\  wire x;
        \\`endif
        \\`endif
        \\endmodule
        \\
        },
        // The `` `ifdef `` is after the generate `if`, so it is not one level deeper.
        .{ .name = "after a generate if with no begin", .scope = 2, .units = &.{2}, .source =
        \\module m #(parameter bit P = 1) (input logic c, e, d, output logic q);
        \\  if (P)
        \\    always @(posedge c)
        \\      if (e) q <= d;
        \\`ifdef TIMING
        \\  wire x;
        \\`endif
        \\endmodule
        \\
        },
        .{ .name = "in a block it stays in the unit", .scope = 0, .units = &.{2}, .source =
        \\module m(input logic a, output logic x, y);
        \\  always_comb begin
        \\    x = 1'b0;
        \\    y = 1'b0;
        \\    if (a) x = 1'b1;
        \\`ifdef FAST
        \\    y = 1'b1;
        \\`endif
        \\  end
        \\endmodule
        \\
        },
        .{ .name = "in a function it stays in the function", .scope = 0, .units = &.{2}, .source =
        \\module m;
        \\  function automatic logic f(input logic a);
        \\    f = 1'b0;
        \\    if (a) f = 1'b1;
        \\`ifdef FAST
        \\    f = 1'b0;
        \\`endif
        \\  endfunction
        \\endmodule
        \\
        },
        .{ .name = "an ifdef that wraps an else is part of the if", .scope = 0, .units = &.{3}, .source =
        \\module m(input logic a, output logic x);
        \\  always_comb
        \\    if (a) x = 1'b1;
        \\`ifdef FAST
        \\    else x = 1'b0;
        \\`endif
        \\endmodule
        \\
        },
    });
}
