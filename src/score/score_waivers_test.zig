// SPDX-License-Identifier: Apache-2.0

//! Tests of the waivers over whole files: which unit a comment covers, and which comments
//! are no waiver.
const std = @import("std");
const score = @import("score.zig");

const Allocator = std.mem.Allocator;
const testing = std.testing;

fn score_text(arena: Allocator, source: []const u8) !score.FileScore {
    var engine = try score.Engine.init(testing.allocator);
    defer engine.deinit();
    return engine.score(arena, "t.sv", source);
}

/// The one unit of `file` that has a waiver. The call fails when it is not one unit.
fn waived_unit(file: *const score.FileScore) !*const score.Unit {
    var waived: ?*const score.Unit = null;
    for (file.containers) |*container| {
        for (container.units) |*unit| {
            if (unit.waiver == null) continue;
            try testing.expect(waived == null);
            waived = unit;
        }
    }
    return waived orelse error.TestUnexpectedResult;
}

const Covered = struct {
    name: []const u8,
    source: []const u8,
    kind: score.UnitKind,
    unit: []const u8 = "",
    /// The line of the comment.
    line: u32 = 2,
};

test "a waiver covers the unit that the next line of code starts" {
    const cases = [_]Covered{
        .{ .name = "an always block", .kind = .always_comb, .source =
        \\module t;
        \\  // hairball: allow 7, why
        \\  always_comb if (a) y = 1;
        \\  always_comb if (b) z = 1;
        \\endmodule
        },
        .{ .name = "a block comment", .kind = .always_comb, .source =
        \\module t;
        \\  /* hairball: allow 7, why */
        \\  always_comb if (a) y = 1;
        \\endmodule
        },
        .{ .name = "a block comment over three lines", .kind = .always_comb, .source =
        \\module t;
        \\  /*
        \\   * hairball: allow 7, why
        \\   */
        \\  always_comb if (a) y = 1;
        \\endmodule
        },
        .{ .name = "blank lines and another comment after it", .kind = .always_ff, .source =
        \\module t;
        \\  // hairball: allow 7, why
        \\
        \\  // Another tool: off.
        \\  always_ff @(posedge clk) if (a) y <= 1;
        \\endmodule
        },
        .{ .name = "an attribute on the line of the block", .kind = .always, .source =
        \\module t;
        \\  // hairball: allow 7, why
        \\  (* keep *) always @(*) if (a) y = 1;
        \\endmodule
        },
        .{ .name = "attributes on lines of their own", .kind = .always, .source =
        \\module t;
        \\  // hairball: allow 7, why
        \\  (* keep *)
        \\  (* mark = "x" *) // why it is here
        \\  always @(*) if (a) y = 1;
        \\endmodule
        },
        .{ .name = "an assignment", .kind = .assign, .unit = "y", .source =
        \\module t;
        \\  // hairball: allow 7, why
        \\  assign y = a ? b : c;
        \\endmodule
        },
        .{ .name = "the first of two assignments", .kind = .assign, .unit = "y", .source =
        \\module t;
        \\  // hairball: allow 7, why
        \\  assign y = a ? b : c, z = a ? c : b;
        \\endmodule
        },
        .{ .name = "a net with a value", .kind = .assign, .unit = "w", .source =
        \\module t;
        \\  // hairball: allow 7, why
        \\  wire w = a ? b : c;
        \\endmodule
        },
        .{ .name = "a function", .kind = .function, .unit = "f", .source =
        \\package p;
        \\  // hairball: allow 7, why
        \\  function automatic int f(int a); return a ? 1 : 2; endfunction
        \\endpackage
        },
        .{ .name = "a method", .kind = .task, .unit = "send", .source =
        \\class c;
        \\  // hairball: allow 7, why
        \\  virtual task send(int a); if (a) $display("x"); endtask
        \\endclass
        },
        .{ .name = "a constraint", .kind = .constraint, .unit = "k", .source =
        \\class c;
        \\  // hairball: allow 7, why
        \\  constraint k { if (a) b == 1; }
        \\endclass
        },
        .{ .name = "a block in a generate", .kind = .always_comb, .line = 3, .source =
        \\module t;
        \\  if (P) begin : g
        \\    // hairball: allow 7, why
        \\    always_comb if (a) y = 1;
        \\  end
        \\endmodule
        },
        .{ .name = "after an instance of another module", .kind = .initial, .line = 3, .source =
        \\module t;
        \\  sub u_sub (.a(a));
        \\  // hairball: allow 7, why
        \\  initial if (a) y = 1;
        \\endmodule
        },
        .{ .name = "what a module holds outside its blocks", .kind = .scope, .line = 1, .source =
        \\// hairball: allow 7, why
        \\module t;
        \\  if (P) begin : g assign y = 1; end
        \\endmodule
        },
    };
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    for (cases) |case| {
        errdefer std.debug.print("case: {s}\n", .{case.name});
        const file = try score_text(arena_state.allocator(), case.source);
        try testing.expectEqual(@as(usize, 0), file.unparsed.len);
        try testing.expectEqual(@as(usize, 0), file.waiver_faults.len);
        const unit = try waived_unit(&file);
        try testing.expectEqual(case.kind, unit.kind);
        try testing.expectEqualStrings(case.unit, unit.name);
        try testing.expectEqual(score.Waiver{ .line = case.line, .max = 7, .reason = unit.waiver.?.reason }, unit.waiver.?);
        try testing.expectEqualStrings("why", unit.waiver.?.reason);
        // A waiver changes no score.
        try testing.expect(unit.score != 0);
    }
}

test "a waiver ends where a line of Windows ends, and its reason has single spaces" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const file = try score_text(
        arena_state.allocator(),
        "module t;\r\n  // hairball: allow 7,  a\tlong  reason \r\n  always_comb if (a) y = 1;\r\nendmodule\r\n",
    );
    try testing.expectEqual(@as(usize, 0), file.waiver_faults.len);
    try testing.expectEqualStrings("a long reason", (try waived_unit(&file)).waiver.?.reason);
}

const Fault = struct {
    name: []const u8,
    source: []const u8,
    faults: []const score.WaiverFault,
};

test "a comment that starts like a waiver and is none is a fault" {
    const cases = [_]Fault{
        .{ .name = "no number", .faults = &.{.{ .line = 2, .cause = .unreadable }}, .source =
        \\module t;
        \\  // hairball: off
        \\  always_comb if (a) y = 1;
        \\endmodule
        },
        .{ .name = "no reason", .faults = &.{.{ .line = 2, .cause = .no_reason }}, .source =
        \\module t;
        \\  // hairball: allow 7
        \\  always_comb if (a) y = 1;
        \\endmodule
        },
        .{ .name = "after code", .faults = &.{.{ .line = 2, .cause = .not_alone }}, .source =
        \\module t;
        \\  always_comb if (a) y = 1; // hairball: allow 7, why
        \\  always_comb if (b) z = 1;
        \\endmodule
        },
        .{ .name = "before code on its line", .faults = &.{.{ .line = 2, .cause = .not_alone }}, .source =
        \\module t;
        \\  /* hairball: allow 7, why */ always_comb if (a) y = 1;
        \\endmodule
        },
        .{ .name = "a declaration between", .faults = &.{.{ .line = 2, .cause = .no_unit }}, .source =
        \\module t;
        \\  // hairball: allow 7, why
        \\  logic y;
        \\  always_comb if (a) y = 1;
        \\endmodule
        },
        .{ .name = "inside the block", .faults = &.{.{ .line = 3, .cause = .no_unit }}, .source =
        \\module t;
        \\  always_comb begin
        \\    // hairball: allow 7, why
        \\    if (a) y = 1;
        \\  end
        \\endmodule
        },
        .{ .name = "a directive between", .faults = &.{.{ .line = 2, .cause = .no_unit }}, .source =
        \\module t;
        \\  // hairball: allow 7, why
        \\`ifdef X
        \\  always_comb if (a) y = 1;
        \\`endif
        \\endmodule
        },
        .{ .name = "the end of the file", .faults = &.{.{ .line = 3, .cause = .no_unit }}, .source =
        \\module t;
        \\endmodule
        \\// hairball: allow 7, why
        },
        .{ .name = "a table that has no score", .faults = &.{.{ .line = 3, .cause = .no_unit }}, .source =
        \\module t;
        \\  covergroup g @(posedge clk);
        \\    // hairball: allow 7, why
        \\    coverpoint a;
        \\  endgroup
        \\endmodule
        },
    };
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    for (cases) |case| {
        errdefer std.debug.print("case: {s}\n", .{case.name});
        const file = try score_text(arena_state.allocator(), case.source);
        try testing.expectEqual(@as(usize, 0), file.unparsed.len);
        try testing.expectEqualSlices(score.WaiverFault, case.faults, file.waiver_faults);
        try testing.expectError(error.TestUnexpectedResult, waived_unit(&file));
    }
}

test "a second waiver for one unit is a fault, and the first one holds" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const file = try score_text(arena_state.allocator(),
        \\module t;
        \\  // hairball: allow 7, why
        \\  // hairball: allow 9, more
        \\  assign y = a ? b : c, z = a ? c : b;
        \\  // hairball: allow
        \\endmodule
    );
    try testing.expectEqualSlices(score.WaiverFault, &.{
        .{ .line = 3, .cause = .repeated },
        .{ .line = 5, .cause = .unreadable },
    }, file.waiver_faults);
    try testing.expectEqual(@as(u32, 7), (try waived_unit(&file)).waiver.?.max);
}

test "the mark outside the start of a comment is no waiver" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const file = try score_text(arena_state.allocator(),
        \\module t;
        \\  // To accept this block, write hairball: allow 7, why
        \\  always_comb if (a) y = 1;
        \\  initial $display("hairball: allow 7, why");
        \\  `LOG(/* hairball: allow */ a)
        \\endmodule
    );
    try testing.expectEqual(@as(usize, 0), file.waiver_faults.len);
    try testing.expectError(error.TestUnexpectedResult, waived_unit(&file));
}
