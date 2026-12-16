// SPDX-License-Identifier: Apache-2.0

//! Cases for `? :` and for runs of logical operators: docs/metric.md, section 4.3.
const expect_cases = @import("score_test.zig").expect_cases;
const expect_statements = @import("score_test.zig").expect_statements;

test "the conditional operator" {
    try expect_statements(&.{
        .{ .name = "one", .score = 1, .source = "x = a ? b : c;" },
        .{ .name = "chain on the false side (V2)", .score = 3, .source = "x = a ? b : c ? d : e ? f : g;" },
        .{ .name = "chain through parentheses", .score = 2, .source = "x = a ? b : (c ? d : e);" },
        .{ .name = "nested on the true side", .score = 3, .source = "x = a ? (b ? c : d) : e;" },
        .{ .name = "in the condition, which is not deeper", .score = 2, .source = "x = (a ? b : c) ? d : e;" },
        .{ .name = "a link of a chain keeps the level", .score = 4, .source = "x = a ? b : c ? (d ? e : f) : g;" },
        .{ .name = "in an if", .score = 3, .source = "if (a) x = b ? c : d;" },
        .{ .name = "two in one statement", .score = 2, .source = "x = (a ? b : c) + (d ? e : f);" },
        .{ .name = "in a call argument", .score = 1, .source = "x = f(a ? b : c);" },
        // The false side is one level deeper for what is no link of the chain.
        .{
            .name = "in a concatenation on the false side",
            .score = 3,
            .source = "x = a ? {1'b0, b} : {1'b1, (c ? d : e)};",
        },
        // A link of a chain costs 1 at each level.
        .{ .name = "a chain in an if", .score = 4, .source = "if (a) x = b ? c : d ? e : f;" },
    });
}

test "runs of && and ||" {
    try expect_statements(&.{
        .{ .name = "one run", .score = 1, .source = "x = a && b && c;" },
        .{ .name = "two runs", .score = 2, .source = "x = a && b || c;" },
        .{ .name = "three runs", .score = 3, .source = "x = a && b || c && d;" },
        .{ .name = "parentheses do not start a run", .score = 1, .source = "x = a && (b && c);" },
        .{ .name = "parentheses keep the order of the operators", .score = 2, .source = "x = a && (b || c);" },
        .{ .name = "back to the first kind", .score = 3, .source = "x = a || (b && c) || d;" },
        .{ .name = "negation starts a run", .score = 2, .source = "x = a && !(b && c);" },
        .{ .name = "a call argument starts a run", .score = 2, .source = "x = a && f(b && c);" },
        .{ .name = "each side of ?: starts a run", .score = 3, .source = "x = (a && b) ? (c && d) : e;" },
        .{ .name = "comparisons are free", .score = 1, .source = "x = (a == b) && (c != d) && (e < f);" },
    });
}

test "& and | count only in a condition (V3)" {
    try expect_statements(&.{
        .{ .name = "outside a condition", .score = 0, .source = "x = a & b | c;" },
        .{ .name = "in an if", .score = 2, .source = "if (a & b) x = 1;" },
        .{ .name = "two kinds in an if", .score = 3, .source = "if (a & b | c) x = 1;" },
        .{ .name = "mixed with &&", .score = 2, .source = "if (a & b && c) x = 1;" },
        .{ .name = "under a negation", .score = 2, .source = "if (!(a & b)) x = 1;" },
        .{ .name = "a mask under a comparison", .score = 1, .source = "if ((flags & mask) == 0) x = 1;" },
        .{ .name = "a mask in an index", .score = 1, .source = "if (lut[i & 3]) x = 1;" },
        .{ .name = "reduction operators are free", .score = 1, .source = "if (&bits) x = 1;" },
        .{ .name = "xor is free", .score = 1, .source = "if (a ^ b) x = 1;" },
        .{ .name = "in the test of ?:", .score = 2, .source = "x = (a & b) ? c : d;" },
        .{ .name = "in the sides of ?:", .score = 1, .source = "x = a ? (b & c) : (d | e);" },
        .{ .name = "in the body of an if", .score = 1, .source = "if (a) x = b & c;" },
        .{ .name = "in a loop test", .score = 2, .source = "for (int i = 0; (i < 4) & run; i++) x[i] = 0;" },
        .{ .name = "in the test of while", .score = 2, .source = "while (a & b) x = 1;" },
        .{ .name = "in the test of do while", .score = 2, .source = "do x = 1; while (a & b);" },
        .{ .name = "in the count of a repeat", .score = 1, .source = "repeat (a & b) x = 1;" },
        .{ .name = "in an else if", .score = 3, .source = "if (a) x = 1; else if (b | c) x = 2;" },
        .{ .name = "in a side of ?: in a condition", .score = 2, .source = "if (a ? (b | c) : d) x = 1;" },
        .{ .name = "in a call argument in a condition", .score = 1, .source = "if (f(a & b)) x = 1;" },
    });
}

test "expressions outside the always blocks" {
    try expect_cases(&.{
        .{ .name = "a continuous assignment", .score = 2, .source =
        \\module flat(input logic a, b, c, output logic y);
        \\  assign y = a && b || c;
        \\endmodule
        \\
        },
        .{ .name = "a declaration with a value", .score = 1, .source =
        \\module flat(input logic a, b, c);
        \\  wire y = a ? b : c;
        \\endmodule
        \\
        },
        .{ .name = "a port of an instance", .score = 1, .source =
        \\module flat(input logic a, b, c);
        \\  child u_child (.d(a ? b : c));
        \\endmodule
        \\
        },
        // A `? :` in a constant expression costs what any other `? :` costs.
        .{ .name = "the value of a localparam", .score = 1, .source =
        \\module flat #(parameter bit WIDE = 0);
        \\  localparam int WIDTH = WIDE ? 32 : 16;
        \\endmodule
        \\
        },
        .{ .name = "the default of a parameter", .score = 1, .source =
        \\module flat #(parameter bit WIDE = 0, parameter int WIDTH = WIDE ? 32 : 16);
        \\endmodule
        \\
        },
        .{ .name = "a chain in a localparam (V2)", .score = 3, .source =
        \\module flat #(parameter int N = 4);
        \\  localparam int BITS = (N <= 4) ? 2 : (N <= 16) ? 4 : (N <= 64) ? 6 : 8;
        \\endmodule
        \\
        },
        .{ .name = "a chain in a localparam, through parentheses", .score = 2, .source =
        \\module flat #(parameter int N = 4);
        \\  localparam int BITS = (N <= 4) ? 2 : ((N <= 16) ? 4 : 6);
        \\endmodule
        \\
        },
        .{ .name = "nested on the true side of a localparam", .score = 3, .source =
        \\module flat #(parameter bit A = 0, parameter bit B = 0);
        \\  localparam int MODE = A ? (B ? 3 : 2) : 0;
        \\endmodule
        \\
        },
        .{ .name = "&& in the test of a constant ?:", .score = 2, .source =
        \\module flat #(parameter bit A = 0, parameter bit B = 0);
        \\  localparam int MODE = (A && B) ? 1 : 0;
        \\endmodule
        \\
        },
        // The test of a `? :` is a condition, in a constant expression too (V3).
        .{ .name = "& in the test of a constant ?:", .score = 2, .source =
        \\module flat #(parameter bit A = 0, parameter bit B = 0);
        \\  localparam int MODE = (A & B) ? 1 : 0;
        \\endmodule
        \\
        },
        .{ .name = "a localparam in a generate if is one level deep", .score = 3, .source =
        \\module flat #(parameter bit SMALL = 0, parameter bit WIDE = 0);
        \\  if (SMALL) begin : g_small
        \\    localparam int WIDTH = WIDE ? 32 : 16;
        \\  end
        \\endmodule
        \\
        },
        .{ .name = "the test of a generate if", .score = 2, .source =
        \\module flat #(parameter bit A = 0, parameter bit B = 0, parameter bit C = 0) (output logic y);
        \\  if (A ? B : C) begin : g_on
        \\    assign y = 1'b1;
        \\  end
        \\endmodule
        \\
        },
        .{ .name = "the range of a declaration", .score = 1, .source =
        \\module flat #(parameter bit WIDE = 0);
        \\  logic [(WIDE ? 8 : 4)-1:0] bus;
        \\endmodule
        \\
        },
        .{ .name = "a localparam of a function goes to the function", .score = 1, .source =
        \\module flat #(parameter bit WIDE = 0);
        \\  function automatic int width();
        \\    localparam int WIDTH = WIDE ? 32 : 16;
        \\    return WIDTH;
        \\  endfunction
        \\endmodule
        \\
        },
        .{ .name = "a module with no branches", .score = 0, .source =
        \\module flat(input logic clk, input logic [7:0] d, output logic [7:0] q);
        \\  logic [7:0] sum;
        \\  assign sum = d + 8'd1;
        \\  always_ff @(posedge clk) q <= sum;
        \\endmodule
        \\
        },
    });
}
