// SPDX-License-Identifier: Apache-2.0

//! Tests of the whole scorer: the snippets of docs/metric.md, section 7, and the roll-up to
//! units and containers. The tests of one kind of construct are in the test file of its part,
//! and they use `expect_cases` and `expect_statements` of this file.
const std = @import("std");
const score = @import("score.zig");

const testing = std.testing;

/// The most bytes of a snippet.
const snippet_len_max = 65536;

/// One source text and the score of its file.
pub const Case = struct {
    name: []const u8,
    source: []const u8,
    score: u32,
};

/// Checks the file score of each case. A failure names the case.
pub fn expect_cases(cases: []const Case) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var engine = try score.Engine.init(testing.allocator);
    defer engine.deinit();
    for (cases) |case| {
        const result = try engine.score(arena_state.allocator(), case.name, case.source);
        errdefer std.debug.print("case: {s}\n", .{case.name});
        try testing.expectEqual(@as(usize, 0), result.unparsed.len);
        try testing.expectEqual(case.score, result.score);
    }
}

/// Like `expect_cases`, for cases whose source is the statements of one `always_comb` block.
pub fn expect_statements(cases: []const Case) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const wrapped = try arena_state.allocator().alloc(Case, cases.len);
    for (cases, wrapped) |case, *target| {
        target.* = case;
        target.source = try std.fmt.allocPrint(
            arena_state.allocator(),
            "module t;\n  always_comb begin\n{s}\n  end\nendmodule\n",
            .{case.source},
        );
    }
    try expect_cases(wrapped);
}

const Snippet = struct {
    file: []const u8,
    score: u32,
};

/// The scores of section 7 of docs/metric.md, by hand.
const snippets = [_]Snippet{
    .{ .file = "01_mux_assign.sv", .score = 1 },
    .{ .file = "02_ternary_chain.sv", .score = 3 },
    .{ .file = "03_ternary_nested.sv", .score = 3 },
    .{ .file = "04_counter_reset.sv", .score = 2 },
    .{ .file = "05_counter_reset_flat.sv", .score = 2 },
    .{ .file = "06_case_decoder.sv", .score = 1 },
    .{ .file = "07_fsm_next_state.sv", .score = 9 },
    .{ .file = "08_nested_ifs.sv", .score = 10 },
    .{ .file = "09_flat_condition.sv", .score = 2 },
    .{ .file = "10_for_loop.sv", .score = 4 },
    .{ .file = "11_generate_if.sv", .score = 4 },
    .{ .file = "12_ifdef.sv", .score = 4 },
    .{ .file = "13_reverse_case.sv", .score = 4 },
    .{ .file = "14_logic_runs.sv", .score = 8 },
    .{ .file = "15_task_loop.sv", .score = 3 },
};

const Fixture = struct {
    arena_state: std.heap.ArenaAllocator,
    engine: score.Engine,

    fn init() !Fixture {
        return .{ .arena_state = .init(testing.allocator), .engine = try score.Engine.init(testing.allocator) };
    }

    fn deinit(fixture: *Fixture) void {
        fixture.engine.deinit();
        fixture.arena_state.deinit();
    }

    fn snippet(fixture: *Fixture, file: []const u8) !score.FileScore {
        const arena = fixture.arena_state.allocator();
        const path = try std.fmt.allocPrint(arena, "testdata/snippets/{s}", .{file});
        const source = try std.Io.Dir.cwd().readFileAlloc(testing.io, path, arena, .limited(snippet_len_max));
        return fixture.engine.score(arena, path, source);
    }

    fn text(fixture: *Fixture, source: []const u8) !score.FileScore {
        return fixture.engine.score(fixture.arena_state.allocator(), "test.sv", source);
    }
};

/// The score of the first unit of `kind` in the first container of `result`.
fn unit_score(result: score.FileScore, kind: score.UnitKind) ?u32 {
    for (result.containers[0].units) |unit| {
        if (unit.kind == kind) return unit.score;
    }
    return null;
}

test "the snippets of docs/metric.md score what the document says" {
    var fixture: Fixture = try .init();
    defer fixture.deinit();
    for (snippets) |snippet| {
        const result = try fixture.snippet(snippet.file);
        errdefer std.debug.print("snippet: {s}\n", .{snippet.file});
        try testing.expectEqual(@as(usize, 0), result.unparsed.len);
        try testing.expectEqual(@as(usize, 1), result.containers.len);
        try testing.expectEqual(score.ContainerKind.module, result.containers[0].kind);
        try testing.expectEqual(snippet.score, result.score);
        try testing.expectEqual(snippet.score, result.containers[0].score);
    }
}

test "example 7: the score is in the next-state block, and the register is free" {
    var fixture: Fixture = try .init();
    defer fixture.deinit();
    const result = try fixture.snippet("07_fsm_next_state.sv");
    try testing.expectEqual(@as(?u32, 9), unit_score(result, .always_comb));
    try testing.expectEqual(@as(?u32, 0), unit_score(result, .always_ff));
    try testing.expectEqual(@as(u32, 9), result.containers[0].max_unit);
}

test "example 11: the generate depth carries into the block" {
    var fixture: Fixture = try .init();
    defer fixture.deinit();
    const result = try fixture.snippet("11_generate_if.sv");
    try testing.expectEqual(@as(?u32, 2), unit_score(result, .scope));
    try testing.expectEqual(@as(?u32, 2), unit_score(result, .always_ff));
    try testing.expectEqual(@as(?u32, 0), unit_score(result, .assign));
}

test "example 12: the ifdef depth carries into the block" {
    var fixture: Fixture = try .init();
    defer fixture.deinit();
    const result = try fixture.snippet("12_ifdef.sv");
    try testing.expectEqual(@as(?u32, 2), unit_score(result, .scope));
    try testing.expectEqual(@as(?u32, 2), unit_score(result, .always_latch));
}

test "units have the names that the report shows" {
    var fixture: Fixture = try .init();
    defer fixture.deinit();
    const result = try fixture.text(
        \\module names(input logic clk, a, b, output logic y, z);
        \\  wire w = a ? b : 1'b0;
        \\  assign y = a ? b : w;
        \\  always_ff @(posedge clk) begin : p_register
        \\    if (a) z <= b;
        \\  end
        \\  function automatic logic pick(logic s);
        \\    if (s) return a;
        \\    return b;
        \\  endfunction
        \\endmodule
        \\
    );
    const units = result.containers[0].units;
    try testing.expectEqualStrings("names", result.containers[0].name);
    try testing.expectEqual(@as(usize, 4), units.len);
    try testing.expectEqual(score.UnitKind.assign, units[0].kind);
    try testing.expectEqualStrings("w", units[0].name);
    try testing.expectEqualStrings("y", units[1].name);
    try testing.expectEqual(score.UnitKind.always_ff, units[2].kind);
    try testing.expectEqualStrings("p_register", units[2].name);
    try testing.expectEqual(score.UnitKind.function, units[3].kind);
    try testing.expectEqualStrings("pick", units[3].name);
    try testing.expectEqual(@as(u32, 4), result.score);
}

test "each kind of container rolls up its own units" {
    var fixture: Fixture = try .init();
    defer fixture.deinit();
    const result = try fixture.text(
        \\package helpers;
        \\  function automatic int clamp(int value);
        \\    if (value < 0) return 0;
        \\    return value;
        \\  endfunction
        \\endpackage
        \\
        \\class driver;
        \\  task run(int count);
        \\    repeat (count) begin
        \\      if (count > 1) $display("many");
        \\    end
        \\  endtask
        \\endclass
        \\
        \\interface bus(input logic clk);
        \\  logic valid, ready, fire;
        \\  assign fire = valid && ready;
        \\endinterface
        \\
    );
    try testing.expectEqual(@as(usize, 3), result.containers.len);
    try testing.expectEqual(score.ContainerKind.package, result.containers[0].kind);
    try testing.expectEqual(@as(u32, 1), result.containers[0].score);
    try testing.expectEqual(score.ContainerKind.class, result.containers[1].kind);
    try testing.expectEqual(@as(u32, 3), result.containers[1].score);
    try testing.expectEqual(score.ContainerKind.interface, result.containers[2].kind);
    try testing.expectEqual(@as(u32, 1), result.containers[2].score);
    try testing.expectEqual(@as(u32, 5), result.score);
}

test "a program, a checker and an interface class are containers" {
    var fixture: Fixture = try .init();
    defer fixture.deinit();
    const result = try fixture.text(
        \\program stimulus(input logic clk, a);
        \\  initial begin
        \\    if (a) $display("a");
        \\  end
        \\endprogram
        \\
        \\checker follows(logic clk, a, b);
        \\  logic seen;
        \\  always_ff @(posedge clk) begin
        \\    if (a) seen <= b;
        \\  end
        \\endchecker
        \\
        \\interface class shape;
        \\  pure virtual function int area();
        \\endclass
        \\
    );
    const expected = [_]struct { kind: score.ContainerKind, name: []const u8, score: u32 }{
        .{ .kind = .program, .name = "stimulus", .score = 1 },
        .{ .kind = .checker, .name = "follows", .score = 1 },
        .{ .kind = .class, .name = "shape", .score = 0 },
    };
    try testing.expectEqual(expected.len, result.containers.len);
    for (expected, result.containers) |want, container| {
        try testing.expectEqual(want.kind, container.kind);
        try testing.expectEqualStrings(want.name, container.name);
        try testing.expectEqual(want.score, container.score);
    }
    try testing.expectEqual(@as(u32, 2), result.score);
}

test "a final block and a constructor are units" {
    var fixture: Fixture = try .init();
    defer fixture.deinit();
    const result = try fixture.text(
        \\module ends(input logic a);
        \\  final begin
        \\    if (a) $display("a");
        \\  end
        \\endmodule
        \\
        \\class counter;
        \\  int value;
        \\  function new(int start);
        \\    if (start > 0) value = start;
        \\    else value = 1;
        \\  endfunction
        \\endclass
        \\
    );
    try testing.expectEqual(@as(usize, 2), result.containers.len);
    const final_units = result.containers[0].units;
    try testing.expectEqual(@as(usize, 1), final_units.len);
    try testing.expectEqual(score.UnitKind.final, final_units[0].kind);
    try testing.expectEqual(@as(u32, 1), final_units[0].score);
    const class_units = result.containers[1].units;
    try testing.expectEqual(@as(usize, 1), class_units.len);
    try testing.expectEqual(score.UnitKind.function, class_units[0].kind);
    try testing.expectEqualStrings("new", class_units[0].name);
    try testing.expectEqual(@as(u32, 2), class_units[0].score);
}

test "a name keeps its bytes up to the limit, and a longer one is cut" {
    var fixture: Fixture = try .init();
    defer fixture.deinit();
    const longest = "n" ** score.constants.name_len_max;
    const result = try fixture.text("module names;\n  function logic " ++ longest ++
        "(logic v);\n    return v;\n  endfunction\n  function logic " ++ longest ++
        "_more(logic v);\n    return v;\n  endfunction\nendmodule\n");
    const units = result.containers[0].units;
    try testing.expectEqual(@as(usize, 2), units.len);
    try testing.expectEqualStrings(longest, units[0].name);
    try testing.expectEqualStrings(longest ++ score.constants.name_cut_mark, units[1].name);
}

test "what is outside each container comes first, and so does the scope of a container" {
    var fixture: Fixture = try .init();
    defer fixture.deinit();
    const result = try fixture.text(
        \\module first(input logic a, output logic x);
        \\  assign x = a ? 1'b1 : 1'b0;
        \\endmodule
        \\function automatic logic pick(input logic v);
        \\  if (v) return 0;
        \\  return 1;
        \\endfunction
        \\module last(input logic a, output logic x);
        \\  assign x = a;
        \\  if (1) begin : g_on
        \\    assign x = ~a;
        \\  end
        \\endmodule
        \\
    );
    try testing.expectEqual(@as(usize, 3), result.containers.len);
    // The function is read after the first module, and the report still starts with it.
    try testing.expectEqual(score.ContainerKind.file, result.containers[0].kind);
    try testing.expectEqualStrings("first", result.containers[1].name);
    try testing.expectEqualStrings("last", result.containers[2].name);
    // The generate `if` is read after the first assignment, and the scope still comes first.
    const units = result.containers[2].units;
    try testing.expectEqual(@as(usize, 3), units.len);
    try testing.expectEqual(score.UnitKind.scope, units[0].kind);
    try testing.expectEqual(@as(u32, 9), units[1].line);
    try testing.expectEqual(@as(u32, 11), units[2].line);
}

test "an increment holds its line, its cost and its nesting" {
    var fixture: Fixture = try .init();
    defer fixture.deinit();
    const result = try fixture.text(
        \\module steps(input logic a, b, output logic y);
        \\  always_comb begin
        \\    y = 1'b0;
        \\    if (a) begin
        \\      if (b) y = 1'b1;
        \\    end
        \\  end
        \\endmodule
        \\
    );
    const increments = result.containers[0].units[0].increments;
    try testing.expectEqual(@as(usize, 2), increments.len);
    try testing.expectEqual(score.Increment{ .line = 4, .cost = 1, .nesting = 0, .what = increments[0].what }, increments[0]);
    try testing.expectEqual(score.Increment{ .line = 5, .cost = 2, .nesting = 1, .what = increments[1].what }, increments[1]);
    try testing.expectEqualStrings("if", increments[0].what);
}

test "a region that does not parse is reported, and the rest is scored" {
    var fixture: Fixture = try .init();
    defer fixture.deinit();
    const result = try fixture.text(
        \\module broken(input logic a, b, output logic y, z);
        \\  assign y = a ? b : 1'b0;
        \\  always_comb begin
        \\    z = = ;
        \\  end
        \\endmodule
        \\
    );
    try testing.expect(result.unparsed.len != 0);
    try testing.expect(result.unparsed[0].first >= 3);
    try testing.expectEqual(@as(?u32, 1), unit_score(result, .assign));
}

test "a token that is not there is a region with no score" {
    var fixture: Fixture = try .init();
    defer fixture.deinit();
    // The file ends with no `endmodule`.
    const result = try fixture.text(
        \\module open(input logic a, output logic y);
        \\  always_comb begin
        \\    if (a) y = 1'b1;
        \\  end
        \\
    );
    try testing.expectEqual(@as(usize, 1), result.unparsed.len);
    try testing.expectEqual(score.LineRange{ .first = 4, .last = 4 }, result.unparsed[0]);
    try testing.expectEqual(@as(u32, 1), result.score);
}

test "regions with no score that touch are one region" {
    var fixture: Fixture = try .init();
    defer fixture.deinit();
    const result = try fixture.text(
        \\module broken(input logic a, output logic x, y, z);
        \\  assign x = a +* ;
        \\  assign y = a +* ;
        \\  always_comb begin
        \\    if (a) x = 1'b1;
        \\  end
        \\  assign z = a +* ;
        \\endmodule
        \\
    );
    try testing.expectEqual(@as(usize, 2), result.unparsed.len);
    try testing.expectEqual(score.LineRange{ .first = 2, .last = 3 }, result.unparsed[0]);
    try testing.expectEqual(score.LineRange{ .first = 7, .last = 7 }, result.unparsed[1]);
    try testing.expectEqual(@as(u32, 1), result.score);
}

test "assertions, properties and constraints are not scored (section 4.7)" {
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
        .{ .name = "constraint", .score = 0, .source =
        \\class packet;
        \\  rand int length;
        \\  rand bit short;
        \\  constraint c_length { if (short) length < 8; else length < 64; }
        \\endclass
        \\
        },
    });
}

test "specify, clocking, primitive and randsequence are not scored (section 4.7)" {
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
        .{ .name = "randsequence, with the statements inside it", .score = 0, .source =
        \\module gen(input logic mode);
        \\  int count;
        \\  initial begin
        \\    randsequence (main)
        \\      main : first second;
        \\      first : if (mode) add else sub;
        \\      second : repeat (3) add;
        \\      add : { count = count + 1; };
        \\      sub : { if (count > 0 && mode) count = count - 1; };
        \\    endsequence
        \\  end
        \\endmodule
        \\
        },
    });
}

test {
    _ = @import("score_branches_test.zig");
    _ = @import("score_expressions_test.zig");
    _ = @import("score_reset_test.zig");
    _ = @import("score_generate_test.zig");
    _ = @import("score_directives_test.zig");
    _ = @import("score_inputs_test.zig");
    _ = @import("score_limits_test.zig");
}
