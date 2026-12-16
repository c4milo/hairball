// SPDX-License-Identifier: Apache-2.0

//! Cases for generate constructs: docs/metric.md, section 4.6.
const expect_cases = @import("score_test.zig").expect_cases;

test "generate if, for and case" {
    try expect_cases(&.{
        .{ .name = "if", .score = 1, .source =
        \\module g #(parameter int W = 8) (input logic a, output logic y);
        \\  if (W == 8) begin : g_narrow
        \\    assign y = a;
        \\  end
        \\endmodule
        \\
        },
        .{ .name = "if, else if and else", .score = 3, .source =
        \\module g #(parameter int W = 8) (input logic a, b, c, output logic y);
        \\  if (W == 8) begin : g_narrow
        \\    assign y = a;
        \\  end else if (W == 16) begin : g_wide
        \\    assign y = b;
        \\  end else begin : g_other
        \\    assign y = c;
        \\  end
        \\endmodule
        \\
        },
        .{ .name = "the test of a generate if is a condition", .score = 2, .source =
        \\module g #(parameter bit A = 1, parameter bit B = 1) (input logic a, output logic y);
        \\  if (A & B) begin : g_both
        \\    assign y = a;
        \\  end
        \\endmodule
        \\
        },
        .{ .name = "if in a generate region", .score = 2, .source =
        \\module g #(parameter bit FAST = 1) (input logic a, b, output logic y);
        \\  generate
        \\    if (FAST) assign y = a;
        \\    else assign y = b;
        \\  endgenerate
        \\endmodule
        \\
        },
        .{ .name = "for", .score = 1, .source =
        \\module g #(parameter int N = 4) (input logic [N-1:0] a, output logic [N-1:0] y);
        \\  for (genvar i = 0; i < N; i++) begin : g_bit
        \\    assign y[i] = ~a[i];
        \\  end
        \\endmodule
        \\
        },
        .{ .name = "case", .score = 1, .source =
        \\module g #(parameter int KIND = 0) (input logic a, b, output logic y);
        \\  case (KIND)
        \\    0: assign y = a;
        \\    1: assign y = b;
        \\    default: assign y = 1'b0;
        \\  endcase
        \\endmodule
        \\
        },
        .{ .name = "if in for", .score = 3, .source =
        \\module g #(parameter int N = 4) (input logic [N-1:0] a, output logic [N-1:0] y);
        \\  for (genvar i = 0; i < N; i++) begin : g_bit
        \\    if (i == 0) begin : g_first
        \\      assign y[i] = a[i];
        \\    end
        \\  end
        \\endmodule
        \\
        },
        .{ .name = "if in an else block is not an else if", .score = 4, .source =
        \\module g #(parameter int W = 8) (input logic a, b, output logic y);
        \\  if (W == 8) begin : g_narrow
        \\    assign y = a;
        \\  end else begin : g_other
        \\    if (W == 16) begin : g_wide
        \\      assign y = b;
        \\    end
        \\  end
        \\endmodule
        \\
        },
    });
}

test "generate constructs inside generate constructs" {
    try expect_cases(&.{
        // A generate `else if` costs 1 at each level: it has no nesting penalty.
        .{ .name = "else if in an if", .score = 4, .source =
        \\module g #(parameter A = 1, B = 0, C = 1) (input logic a, output logic y);
        \\  if (A) begin : g_a
        \\    if (B) begin : g_b
        \\      assign y = a;
        \\    end else if (C) begin : g_c
        \\      assign y = ~a;
        \\    end
        \\  end
        \\endmodule
        \\
        },
        .{ .name = "if in an item of a case", .score = 3, .source =
        \\module g #(parameter MODE = 0, INV = 1) (input logic a, output logic y);
        \\  case (MODE)
        \\    0: begin : g_zero
        \\      if (INV) begin : g_inv
        \\        assign y = ~a;
        \\      end
        \\    end
        \\    default: begin : g_other
        \\      assign y = a;
        \\    end
        \\  endcase
        \\endmodule
        \\
        },
        .{ .name = "case in an if", .score = 3, .source =
        \\module g #(parameter A = 1, MODE = 0) (input logic a, output logic y);
        \\  if (A) begin : g_a
        \\    case (MODE)
        \\      0: begin : g_zero
        \\        assign y = a;
        \\      end
        \\      default: begin : g_other
        \\        assign y = ~a;
        \\      end
        \\    endcase
        \\  end
        \\endmodule
        \\
        },
        .{ .name = "if in an else block with no label", .score = 4, .source =
        \\module g #(parameter A = 1, B = 0) (input logic a, output logic y);
        \\  if (A) begin
        \\    assign y = a;
        \\  end else begin
        \\    if (B) begin
        \\      assign y = ~a;
        \\    end
        \\  end
        \\endmodule
        \\
        },
        .{ .name = "if and else if in an else block", .score = 5, .source =
        \\module g #(parameter A = 1, B = 0, C = 0) (input logic a, output logic y);
        \\  if (A) begin
        \\    assign y = a;
        \\  end else begin
        \\    if (B) assign y = ~a;
        \\    else if (C) assign y = 1'b0;
        \\  end
        \\endmodule
        \\
        },
    });
}

test "the tests of generate constructs are conditions (V3)" {
    try expect_cases(&.{
        .{ .name = "the test of a for", .score = 2, .source =
        \\module g #(parameter N = 4, EN = 1) (input logic [N-1:0] a, output logic [N-1:0] y);
        \\  for (genvar i = 0; (i < N) & EN; i++) begin : g_bit
        \\    assign y[i] = a[i];
        \\  end
        \\endmodule
        \\
        },
        .{ .name = "parentheses in the test of an if", .score = 3, .source =
        \\module g #(parameter A = 1, B = 0, C = 1) (input logic a, output logic y);
        \\  if ((A & B) | C) begin : g_on
        \\    assign y = a;
        \\  end
        \\endmodule
        \\
        },
        .{ .name = "an index in the test of an if", .score = 1, .source =
        \\module g #(parameter A = 1, B = 0, parameter int T [4] = '{0, 1, 2, 3})
        \\  (input logic a, output logic y);
        \\  if (T[A & B] == 0) begin : g_on
        \\    assign y = a;
        \\  end
        \\endmodule
        \\
        },
    });
}

test "the depth of a generate construct carries into the units (V5)" {
    try expect_cases(&.{
        .{ .name = "a block in a generate if", .score = 3, .source =
        \\module g #(parameter bit HAS_EN = 1) (input logic clk, en, d, output logic q);
        \\  if (HAS_EN) begin : g_en
        \\    always_ff @(posedge clk) begin
        \\      if (en) q <= d;
        \\    end
        \\  end
        \\endmodule
        \\
        },
        .{ .name = "an assign in a generate for", .score = 3, .source =
        \\module g #(parameter int N = 4) (input logic [N-1:0] a, b, input logic s, output logic [N-1:0] y);
        \\  for (genvar i = 0; i < N; i++) begin : g_bit
        \\    assign y[i] = s ? a[i] : b[i];
        \\  end
        \\endmodule
        \\
        },
        .{ .name = "a logical run has no nesting cost", .score = 2, .source =
        \\module g #(parameter int N = 4) (input logic [N-1:0] a, b, output logic [N-1:0] y);
        \\  for (genvar i = 0; i < N; i++) begin : g_bit
        \\    assign y[i] = a[i] && b[i];
        \\  end
        \\endmodule
        \\
        },
        .{ .name = "a reset frame stays free in a generate if", .score = 1, .source =
        \\module g #(parameter bit HAS_Q = 1) (input logic clk, rst_n, d, output logic q);
        \\  if (HAS_Q) begin : g_q
        \\    always_ff @(posedge clk or negedge rst_n) begin
        \\      if (!rst_n) q <= 1'b0;
        \\      else q <= d;
        \\    end
        \\  end
        \\endmodule
        \\
        },
    });
}
