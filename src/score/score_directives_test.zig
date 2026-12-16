// SPDX-License-Identifier: Apache-2.0

//! Cases for `` `ifdef `` and the include guard: docs/metric.md, section 4.6.
const expect_cases = @import("score_test.zig").expect_cases;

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
