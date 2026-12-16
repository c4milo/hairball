// SPDX-License-Identifier: Apache-2.0

//! Cases for branches, loops, jumps and calls: docs/metric.md, sections 4.1, 4.2 and 4.4.
const expect_cases = @import("score_test.zig").expect_cases;
const expect_statements = @import("score_test.zig").expect_statements;

test "if, else if and else" {
    try expect_statements(&.{
        .{ .name = "if", .score = 1, .source = "if (a) x = 1;" },
        .{ .name = "if and else", .score = 2, .source = "if (a) x = 1; else x = 2;" },
        .{ .name = "else if chain", .score = 4, .source = "if (a) x = 1; else if (b) x = 2; else if (c) x = 3; else x = 4;" },
        .{ .name = "if in if", .score = 3, .source = "if (a) begin if (b) x = 1; end" },
        .{ .name = "if in else", .score = 4, .source = "if (a) x = 1; else begin if (b) x = 2; end" },
        .{ .name = "if in else if", .score = 4, .source = "if (a) x = 1; else if (b) begin if (c) x = 2; end" },
        .{ .name = "unique if", .score = 2, .source = "unique if (a) x = 1; else if (b) x = 2;" },
        .{ .name = "two ifs in a row", .score = 2, .source = "if (a) x = 1;\nif (b) x = 2;" },
        .{ .name = "three levels", .score = 6, .source = "if (a) begin if (b) begin if (c) x = 1; end end" },
        // An `else if` costs 1 at each level: it has no nesting penalty.
        .{
            .name = "else if in an if",
            .score = 4,
            .source = "if (a) begin if (b) x = 1; else if (c) x = 2; end",
        },
        .{
            .name = "else unique if in an if",
            .score = 4,
            .source = "if (a) begin if (b) x = 1; else unique if (c) x = 2; end",
        },
    });
}

test "case costs 1 for the whole statement" {
    try expect_statements(&.{
        .{ .name = "case", .score = 1, .source = "case (s) 2'd0: x = 1; 2'd1: x = 2; default: x = 0; endcase" },
        .{ .name = "casez", .score = 1, .source = "casez (s) 2'b1?: x = 1; default: x = 0; endcase" },
        .{ .name = "unique case", .score = 1, .source = "unique case (s) 2'd0: x = 1; 2'd1: x = 2; endcase" },
        .{ .name = "case inside", .score = 1, .source = "case (s) inside [0:3]: x = 1; default: x = 0; endcase" },
        .{ .name = "if in a case item", .score = 3, .source = "case (s) 2'd0: if (a) x = 1; default: x = 0; endcase" },
        .{ .name = "case in if", .score = 3, .source = "if (a) begin case (s) 2'd0: x = 1; default: x = 0; endcase end" },
        .{
            .name = "if in an item of case inside",
            .score = 3,
            .source = "case (s) inside [0:3]: if (a) x = 1; default: x = 0; endcase",
        },
    });
    try expect_cases(&.{
        .{ .name = "if in an item of case matches", .score = 3, .source =
        \\module m;
        \\  typedef union tagged { void Invalid; int Valid; } maybe_t;
        \\  maybe_t v;
        \\  int s;
        \\  logic a;
        \\  always_comb begin
        \\    s = 0;
        \\    case (v) matches
        \\      tagged Invalid: s = 0;
        \\      tagged Valid .n: if (a) s = n;
        \\    endcase
        \\  end
        \\endmodule
        \\
        },
    });
}

test "case with a constant selector costs 1 for each item (V4)" {
    try expect_statements(&.{
        .{ .name = "three items", .score = 3, .source = "case (1'b1) a: x = 1; b: x = 2; c: x = 3; endcase" },
        .{ .name = "default counts", .score = 3, .source = "case (1'b1) a: x = 1; b: x = 2; default: x = 0; endcase" },
        .{ .name = "one item", .score = 1, .source = "case (1'b1) a: x = 1; endcase" },
        .{ .name = "selector 1", .score = 2, .source = "case (1) a: x = 1; b: x = 2; endcase" },
        .{ .name = "items are not deeper for their cost", .score = 5, .source = "if (g) begin case (1'b1) a: x = 1; b: x = 2; c: x = 3; endcase end" },
        .{ .name = "body of an item is deeper", .score = 4, .source = "case (1'b1) a: if (p) x = 1; b: x = 2; endcase" },
        .{ .name = "an item is a condition, so & counts", .score = 3, .source = "case (1'b1) a & b: x = 1; c: x = 2; endcase" },
        // The grammar gives a directive between two items as an item. It costs what a directive
        // costs (section 4.6) and no more.
        .{ .name = "a directive between items is no item", .score = 4, .source = "case (1'b1)\na: x = 1;\n`ifdef F\nb: x = 2;\n`endif\ndefault: x = 0;\nendcase" },
        .{ .name = "a directive before the first item is no item", .score = 3, .source = "case (1'b1)\n`ifdef F\na: x = 1;\n`endif\nb: x = 2;\nendcase" },
        .{ .name = "an item of a plain case is not a condition", .score = 1, .source = "case (s) a & b: x = 1; default: x = 0; endcase" },
    });
}

test "loops" {
    try expect_statements(&.{
        .{ .name = "for", .score = 1, .source = "for (int i = 0; i < 4; i++) x[i] = y[i];" },
        .{ .name = "foreach", .score = 1, .source = "foreach (x[i]) x[i] = y[i];" },
        .{ .name = "if in for", .score = 3, .source = "for (int i = 0; i < 4; i++) begin if (y[i]) x = i; end" },
        .{ .name = "for in for", .score = 3, .source = "for (int i = 0; i < 4; i++) for (int j = 0; j < 4; j++) x[i][j] = 0;" },
    });
    try expect_cases(&.{
        .{ .name = "while, repeat, forever and do while", .score = 4, .source =
        \\module loops;
        \\  initial begin
        \\    while (busy) @(posedge clk);
        \\    repeat (4) @(posedge clk);
        \\    do @(posedge clk); while (busy);
        \\  end
        \\  initial forever #5 clk = ~clk;
        \\endmodule
        \\
        },
        .{ .name = "if in forever", .score = 3, .source =
        \\module loops;
        \\  initial begin
        \\    forever begin
        \\      @(posedge clk);
        \\      if (done) $finish;
        \\    end
        \\  end
        \\endmodule
        \\
        },
    });
}

test "jumps and calls" {
    try expect_cases(&.{
        .{ .name = "disable", .score = 2, .source =
        \\module jumps(input logic clk, stop);
        \\  always @(posedge clk) begin : p_watch
        \\    if (stop) disable p_watch;
        \\  end
        \\endmodule
        \\
        },
        .{ .name = "return, break and continue are free", .score = 5, .source =
        \\module jumps;
        \\  function automatic int first_set(logic [7:0] bits);
        \\    for (int i = 0; i < 8; i++) begin
        \\      if (!bits[i]) continue;
        \\      if (i > 6) break;
        \\      return i;
        \\    end
        \\    return -1;
        \\  endfunction
        \\endmodule
        \\
        },
        .{ .name = "recursion counts once", .score = 3, .source =
        \\module calls;
        \\  function automatic int unsigned fib(int unsigned n);
        \\    if (n < 2) return n;
        \\    else return fib(n - 1) + fib(n - 2);
        \\  endfunction
        \\endmodule
        \\
        },
        .{ .name = "a call of another function is free", .score = 0, .source =
        \\module calls;
        \\  function automatic int twice(int n);
        \\    return double(n) + double(n);
        \\  endfunction
        \\endmodule
        \\
        },
        .{ .name = "fork makes its body deeper", .score = 2, .source =
        \\module threads;
        \\  initial begin
        \\    fork
        \\      if (a) x = 1;
        \\    join
        \\  end
        \\endmodule
        \\
        },
        .{ .name = "begin and end are free", .score = 1, .source =
        \\module blocks;
        \\  always_comb begin
        \\    begin : inner
        \\      begin
        \\        if (a) x = 1;
        \\      end
        \\    end
        \\  end
        \\endmodule
        \\
        },
        .{ .name = "waits are free", .score = 0, .source =
        \\module waits;
        \\  initial begin
        \\    wait (ready);
        \\    @(posedge clk);
        \\    #10 x = 1;
        \\  end
        \\endmodule
        \\
        },
    });
}
