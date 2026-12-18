// SPDX-License-Identifier: Apache-2.0

//! Cases for docs/metric.md, section 4.7: assertions (V8), constraints (V9), covergroups
//! (V10), `randcase` and `randsequence` (V11), and the blocks with no score (V7).
const std = @import("std");
const score = @import("score.zig");
const expect_cases = @import("score_test.zig").expect_cases;
const expect_in = @import("score_test.zig").expect_in;
const expect_statements = @import("score_test.zig").expect_statements;
const Case = @import("score_test.zig").Case;

const testing = std.testing;

/// For cases that are the statements of a task of a class.
fn expect_task(cases: []const Case) !void {
    try expect_in("class t;\n  task run();\n{s}\n  endtask\nendclass\n", cases);
}

/// For cases that are the constraints of one constraint block.
fn expect_constraints(cases: []const Case) !void {
    try expect_in("class t;\n  constraint c {{\n{s}\n  }}\nendclass\n", cases);
}

/// For cases that are the productions of one `randsequence`.
fn expect_productions(cases: []const Case) !void {
    try expect_in("module t;\n  initial begin\n    randsequence (main)\n{s}\n    endsequence\n  end\nendmodule\n", cases);
}

test "a property, a sequence, a covergroup and what an assertion checks are not scored (section 4.7)" {
    try expect_cases(&.{
        .{ .name = "concurrent assertion", .score = 0, .source =
        \\module checks(input logic clk, a, b);
        \\  property p_follow;
        \\    @(posedge clk) a |-> (b || !a);
        \\  endproperty
        \\  assert property (p_follow);
        \\endmodule
        \\
        },
        .{ .name = "immediate assertion", .score = 0, .source =
        \\module checks(input logic a, b);
        \\  always_comb begin
        \\    assert (a || b) else $error("neither");
        \\  end
        \\endmodule
        \\
        },
        .{ .name = "sequence", .score = 0, .source =
        \\module checks(input logic clk, a, b, c);
        \\  sequence s_ab;
        \\    a ##1 (b && c || a) ##[1:3] (c ? a : b);
        \\  endsequence
        \\  property p_if;
        \\    @(posedge clk) if (a) (b |=> c) else (c |-> b);
        \\  endproperty
        \\endmodule
        \\
        },
        .{ .name = "covergroup", .score = 0, .source =
        \\module counted(input logic clk, rst_n, a, b);
        \\  covergroup cg @(posedge clk);
        \\    cp_a: coverpoint a iff (rst_n && b);
        \\    cp_b: coverpoint b { bins hi = {1}; }
        \\    both: cross cp_a, cp_b {
        \\      bins set = binsof(cp_a) intersect {1} && binsof(cp_b) intersect {1};
        \\    }
        \\  endgroup
        \\endmodule
        \\
        },
    });
}

test "specify, clocking and primitive are not scored (section 4.7)" {
    try expect_cases(&.{
        .{ .name = "specify block", .score = 0, .source =
        \\module timed(input logic a, b, en, clk, output logic y);
        \\  assign y = a & b;
        \\  specify
        \\    specparam t_rise = (a && b) ? 2 : 3;
        \\    if (en) (a => y) = t_rise;
        \\    ifnone (b => y) = 1;
        \\    $setup(a, posedge clk &&& (en && b), 1);
        \\  endspecify
        \\endmodule
        \\
        },
        .{ .name = "clocking block", .score = 0, .source =
        \\module sampled(input logic clk, a, b, output logic y);
        \\  clocking cb @(posedge clk);
        \\    default input #1 output #2;
        \\    input ok = a && b || y;
        \\    output y;
        \\  endclocking
        \\endmodule
        \\
        },
        // A `?` in the table stands for any value. It is not the `? :` operator.
        .{ .name = "primitive table", .score = 0, .source =
        \\primitive mux2(output y, input a, b, s);
        \\  table
        \\    0 ? 0 : 0;
        \\    1 ? 0 : 1;
        \\    ? 0 1 : 0;
        \\    ? 1 1 : 1;
        \\  endtable
        \\endprimitive
        \\
        },
    });
}

test "V8: what an assertion checks is free, and its statements are normal code" {
    try expect_statements(&.{
        .{ .name = "operators in the check", .score = 0, .source = "assert (a && b || c) else $error(\"no\");" },
        .{ .name = "? : in the check", .score = 0, .source = "assert (a ? b : c);" },
        .{ .name = "if in the fail statement", .score = 1, .source = "assert (a) else begin if (b) x = 1; end" },
        .{
            .name = "if in the pass statement",
            .score = 1,
            .source = "assert (a) begin if (b) x = 1; end else $error(\"no\");",
        },
        .{ .name = "operators in the fail statement", .score = 1, .source = "assert (a) else x = b && c;" },
        // The assertion is no level: the `if` in it is at the level of the assertion.
        .{
            .name = "an assertion in an if",
            .score = 3,
            .source = "if (c) begin assert (a) else begin if (b) x = 1; end end",
        },
        .{ .name = "assume", .score = 1, .source = "assume (a) else begin if (b) x = 1; end" },
        .{ .name = "cover", .score = 1, .source = "cover (a) begin if (b) x = 1; end" },
        .{ .name = "assert #0", .score = 1, .source = "assert #0 (a) else begin if (b) x = 1; end" },
        .{ .name = "assert final", .score = 1, .source = "assert final (a) else begin if (b) x = 1; end" },
    });
}

test "V8: the statements of an assertion outside a block go to the scope of the module" {
    try expect_cases(&.{
        .{ .name = "assert property", .score = 1, .source =
        \\module t(input logic clk, a, b, c);
        \\  a_one: assert property (@(posedge clk) a |-> (b || c)) else begin
        \\    if (c) $error("x");
        \\  end
        \\endmodule
        \\
        },
        .{ .name = "cover property", .score = 1, .source =
        \\module t(input logic clk, a, b);
        \\  c_one: cover property (@(posedge clk) a ##1 b) begin
        \\    if (b) $display("hit");
        \\  end
        \\endmodule
        \\
        },
        .{ .name = "assert #0", .score = 1, .source =
        \\module t(input logic a, b, c);
        \\  assert #0 (a || b) else begin
        \\    if (c) $error("top");
        \\  end
        \\endmodule
        \\
        },
        .{ .name = "expect", .score = 1, .source =
        \\module t(input logic clk, a, b, c);
        \\  initial begin
        \\    expect (@(posedge clk) a ##1 b) else begin
        \\      if (c) $error("e");
        \\    end
        \\  end
        \\endmodule
        \\
        },
    });
}

test "V11: randcase costs what a case costs" {
    try expect_task(&.{
        .{ .name = "randcase", .score = 1, .source = "randcase 3: x = 1; 1: x = 2; endcase" },
        .{ .name = "if in an item", .score = 3, .source = "randcase 3: x = 1; 1: begin if (a) x = 2; end endcase" },
        .{ .name = "randcase in if", .score = 3, .source = "if (a) begin randcase 1: x = 1; 1: x = 2; endcase end" },
        .{
            .name = "randcase in an item",
            .score = 3,
            .source = "randcase 1: randcase 1: x = 1; 1: x = 2; endcase 1: x = 3; endcase",
        },
        .{ .name = "operators in an item", .score = 2, .source = "randcase 1: x = a && b; 1: x = 2; endcase" },
        // A weight is at the level of the statement. It is no condition.
        .{ .name = "? : in a weight", .score = 2, .source = "randcase (a ? 1 : 2): x = 1; 1: x = 2; endcase" },
        .{ .name = "& in a weight", .score = 1, .source = "randcase (a & b): x = 1; 1: x = 2; endcase" },
    });
}

test "V11: a randsequence is scored by the statements that its parts stand for" {
    try expect_productions(&.{
        .{ .name = "one rule each", .score = 0, .source = "main : first second; first : { x = 1; }; second : { x = 2; };" },
        .{ .name = "if in a code block", .score = 1, .source = "main : first; first : { if (a) x = 1; };" },
        .{ .name = "alternatives", .score = 1, .source = "main : first | second; first : { x = 1; }; second : { x = 2; };" },
        .{ .name = "three alternatives", .score = 1, .source = "main : first | second | first;" },
        .{ .name = "weights", .score = 1, .source = "main : first := 2 | second := 1;" },
        // An alternative is one level deeper, as the item of a `randcase` is.
        .{
            .name = "if in an alternative",
            .score = 3,
            .source = "main : { if (a) x = 1; } | first; first : { x = 2; };",
        },
        .{ .name = "if and else", .score = 2, .source = "main : if (a) first else second;" },
        .{ .name = "& in the test of an if", .score = 2, .source = "main : if (a & b) first;" },
        .{ .name = "repeat", .score = 1, .source = "main : repeat (3) first;" },
        .{ .name = "& in the count of a repeat", .score = 1, .source = "main : repeat (a & b) first;" },
        .{ .name = "case", .score = 1, .source = "main : case (s) 0: first; default: second; endcase;" },
        .{ .name = "rand join", .score = 0, .source = "main : rand join first second;" },
        .{
            .name = "each kind",
            .score = 5,
            .source =
            \\      main : first second;
            \\      first : if (mode) add else sub;
            \\      second : repeat (3) add;
            \\      add : { count = count + 1; };
            \\      sub : { if (count > 0 && mode) count = count - 1; };
            ,
        },
    });
    try expect_statements(&.{.{
        .name = "randsequence in if",
        .score = 3,
        .source = "if (a) begin randsequence (main) main : first | second; endsequence end",
    }});
}

test "V9: a constraint costs what the same statements cost" {
    try expect_constraints(&.{
        .{ .name = "if and else", .score = 2, .source = "if (a) x < 8; else x < 64;" },
        .{
            .name = "else if chain",
            .score = 3,
            .source = "if (a) { x < 1; } else if (b) { x < 2; } else { x < 3; }",
        },
        .{ .name = "if in if", .score = 3, .source = "if (a) { if (b) { x < 2; } }" },
        // In braces, the `if` is in the `else`. It is no `else if`.
        .{ .name = "if in the braces of an else", .score = 4, .source = "if (a) { x < 1; } else { if (b) { x < 2; } }" },
        .{ .name = "foreach", .score = 1, .source = "foreach (q[i]) q[i] < 4;" },
        .{ .name = "if in foreach", .score = 3, .source = "foreach (q[i]) { if (i > 0) q[i] > q[i-1]; }" },
        .{ .name = "a run of &&", .score = 1, .source = "x > 1 && x < 9;" },
        .{ .name = "two kinds of operator", .score = 2, .source = "(a && b) || c;" },
        .{ .name = "& in the test of an if", .score = 2, .source = "if (a & b) { x < 1; }" },
        .{ .name = "& in data", .score = 0, .source = "(x & 3) == 0;" },
        .{ .name = "? :", .score = 1, .source = "x == (a ? 1 : 2);" },
        .{
            .name = "what is free",
            .score = 0,
            .source = "soft x < 4; x dist {1 := 2, 2 := 1}; unique {x, y}; solve a before x; x inside {[1:8]}; disable soft x;",
        },
    });
}

test "V9: a -> b in a constraint costs what if (a) b costs" {
    try expect_constraints(&.{
        .{ .name = "arrow", .score = 1, .source = "a -> x < 2;" },
        .{ .name = "arrow and a set", .score = 1, .source = "a -> { x < 2; y < 3; }" },
        .{ .name = "arrow in if", .score = 3, .source = "if (a) { b -> x < 2; }" },
        .{ .name = "arrow in the set of an arrow", .score = 3, .source = "a -> { b -> x < 2; }" },
        .{ .name = "if in the set of an arrow", .score = 3, .source = "a -> { if (b) { x < 2; } }" },
        .{ .name = "three arrows in a row", .score = 3, .source = "a -> x < 1; b -> x < 2; c -> x < 3;" },
        // The left side is a condition, so `&` counts in it (V3). The right side is data.
        .{ .name = "& on the left", .score = 2, .source = "a & b -> x < 1;" },
        .{ .name = "& on the left of a set", .score = 2, .source = "a & b -> { x < 1; }" },
        .{ .name = "& on the right", .score = 1, .source = "a -> (x & 3) == 0;" },
        .{ .name = "&& on the right", .score = 2, .source = "a -> x > 1 && x < 9;" },
    });
}

test "V9: the constraints after randomize() with go to the unit of the call" {
    try expect_task(&.{
        .{
            .name = "if and else",
            .score = 3,
            .source = "if (!randomize(x) with { if (a) { x < 3; } else { x > 5; } }) x = 0;",
        },
        .{ .name = "arrow", .score = 1, .source = "void'(std::randomize(x) with { a -> x < 3; });" },
        .{ .name = "operators", .score = 1, .source = "void'(randomize(x) with { x > 1 && x < 9; });" },
        // The constraints are at the level of the call.
        .{
            .name = "a call in an if",
            .score = 3,
            .source = "if (c) begin void'(randomize(x) with { if (a) { x < 3; } }); end",
        },
        // Outside a constraint, `->` is an operator with no cost.
        .{ .name = "an arrow in a statement", .score = 0, .source = "x = (a -> b);" },
        .{
            .name = "an arrow after a call",
            .score = 0,
            .source = "void'(randomize(x) with { x < 3; }); y = (a -> b);",
        },
    });
}

test "V9: a declared constraint is a unit with its name" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var engine = try score.Engine.init(testing.allocator);
    defer engine.deinit();
    const result = try engine.score(arena_state.allocator(), "test.sv",
        \\class packet;
        \\  rand int length;
        \\  rand bit short;
        \\  extern constraint c_outside;
        \\  static constraint c_length { if (short) length < 8; else length < 64; }
        \\  constraint c_free { length > 0; }
        \\  function void check();
        \\    if (short) length = 1;
        \\  endfunction
        \\endclass
        \\constraint packet::c_outside { short -> length < 4; }
        \\
    );
    try testing.expectEqual(@as(usize, 0), result.unparsed.len);
    try testing.expectEqual(@as(u32, 4), result.score);
    try testing.expectEqual(@as(usize, 2), result.containers.len);

    // A constraint that is written outside its class is a unit of the file, as a method is.
    const file = result.containers[0];
    try testing.expectEqual(score.ContainerKind.file, file.kind);
    try testing.expectEqual(@as(usize, 1), file.units.len);
    try testing.expectEqual(score.UnitKind.constraint, file.units[0].kind);
    try testing.expectEqualStrings("c_outside", file.units[0].name);
    try testing.expectEqual(@as(u32, 11), file.units[0].line);
    try testing.expectEqual(@as(u32, 1), file.units[0].score);

    // The line `extern constraint c_outside;` has no block, and it is no unit.
    const units = result.containers[1].units;
    try testing.expectEqual(@as(usize, 3), units.len);
    try testing.expectEqual(score.UnitKind.constraint, units[0].kind);
    try testing.expectEqualStrings("c_length", units[0].name);
    try testing.expectEqual(@as(u32, 2), units[0].score);
    try testing.expectEqual(score.UnitKind.constraint, units[1].kind);
    try testing.expectEqualStrings("c_free", units[1].name);
    try testing.expectEqual(@as(u32, 0), units[1].score);
    try testing.expectEqual(score.UnitKind.function, units[2].kind);
    try testing.expectEqual(@as(u32, 1), units[2].score);
}

test "V9: the steps of a constraint have the names of the steps of a statement" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var engine = try score.Engine.init(testing.allocator);
    defer engine.deinit();
    const result = try engine.score(arena_state.allocator(), "test.sv",
        \\class packet;
        \\  constraint c_all {
        \\    if (a) {
        \\      b -> x < 2;
        \\    } else if (c) {
        \\      foreach (q[i]) q[i] < 4;
        \\    } else {
        \\      x > 1 && x < 9;
        \\    }
        \\  }
        \\endclass
        \\
    );
    const increments = result.containers[0].units[0].increments;
    const expected = [_]score.Increment{
        .{ .line = 3, .cost = 1, .nesting = 0, .what = "if" },
        .{ .line = 4, .cost = 2, .nesting = 1, .what = "->" },
        .{ .line = 5, .cost = 1, .nesting = 0, .what = "else if" },
        .{ .line = 6, .cost = 2, .nesting = 1, .what = "foreach" },
        .{ .line = 7, .cost = 1, .nesting = 0, .what = "else" },
        .{ .line = 8, .cost = 1, .nesting = 0, .what = "&&" },
    };
    try testing.expectEqual(expected.len, increments.len);
    for (expected, increments) |want, got| {
        try testing.expectEqual(want.line, got.line);
        try testing.expectEqual(want.cost, got.cost);
        try testing.expectEqual(want.nesting, got.nesting);
        try testing.expectEqualStrings(want.what, got.what);
    }
}
