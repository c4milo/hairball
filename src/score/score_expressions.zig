// SPDX-License-Identifier: Apache-2.0

//! Expressions (section 4.3): runs of logical operators, and `? :`.
const std = @import("std");
const tree_sitter = @import("tree-sitter");
const score = @import("score.zig");
const tags = @import("score_tags.zig");
const constraints = @import("score_constraints.zig");
const walk = @import("score_walker.zig");

const Node = tree_sitter.Node;
const Walker = walk.Walker;
const Error = score.Error;

/// An expression. `in_condition` says that it is the test of a condition, where `&` and `|`
/// count as `&&` and `||` (V3).
pub fn expression(walker: *Walker, node: Node, nesting: u32, in_condition: bool) Error!void {
    const operator = node.childByFieldName("operator") orelse {
        // With no operator, the node is the `? :` of a constant expression, or it holds another
        // expression and nothing else.
        if (is_ternary(walker, node)) return ternary(walker, node, nesting);
        return walker.children(nesting, in_condition);
    };
    if (node.childByFieldName("left") == null) {
        // One operand. What is under `!` or `~` is still the condition. Under each other
        // operator it is data.
        return walker.children(nesting, in_condition and walk.negates(operator));
    }
    if (walker.in_constraint and walk.is_token(operator, "->")) return constraints.implication(walker, nesting);
    // The operands of a comparison, of arithmetic and of a shift are data.
    if (tags.logic_of(operator.kind(), in_condition) == .none) return walker.children(nesting, false);
    try logical_run(walker, node, nesting, in_condition);
}

/// A run of logical operators: +1 for the first, and +1 each time the kind changes. A run
/// goes on through parentheses. What is under `!`, an argument of a call and a side of `? :`
/// each start a run of their own.
fn logical_run(walker: *Walker, node: Node, nesting: u32, in_condition: bool) Error!void {
    var own_run: walk.Run = .{};
    const run = if (walker.take_pending(node)) |pending| pending.run.? else &own_run;
    var next = walker.first_child();
    while (next) |child| : (next = walker.next_child()) {
        if (child.isNamed()) {
            try run_operand(walker, child, nesting, in_condition, run);
        } else try run_operator(walker, child, in_condition, run);
    }
}

fn run_operator(walker: *Walker, token: Node, in_condition: bool, run: *walk.Run) Error!void {
    const logic = tags.logic_of(token.kind(), in_condition);
    if (logic == .none or logic == run.last) return;
    run.last = logic;
    try walker.flat(walk.line_of(token), token.kind());
}

/// An operand of a logical operator. When it is a logical operation too, it goes on with the
/// same run.
fn run_operand(walker: *Walker, operand: Node, nesting: u32, in_condition: bool, run: *walk.Run) Error!void {
    const inner = walker.unwrap(operand);
    if (is_logical(walker, inner, in_condition)) {
        walker.pending = .{ .node = inner, .run = run };
    }
    try walker.visit(operand, nesting, in_condition);
}

fn is_logical(walker: *const Walker, node: Node, in_condition: bool) bool {
    if (walker.tag_of(node) != .expression) return false;
    if (node.childByFieldName("left") == null) return false;
    const operator = node.childByFieldName("operator") orelse return false;
    return tags.logic_of(operator.kind(), in_condition) != .none;
}

/// The three parts of `test ? a : b`.
const TernaryPart = enum { condition, when_true, when_false };

/// `test ? a : b`: +1 and the nesting penalty, and both sides are one level deeper. A `? :`
/// that is the false side of another is a link of a chain: +1 with no penalty, at the level of
/// the first one (V2). The one of a constant expression, such as the value of a `localparam`,
/// costs the same.
pub fn ternary(walker: *Walker, node: Node, nesting: u32) Error!void {
    const line = walk.line_of(walk.child_token(node, "?") orelse node);
    if (walker.take_pending(node) != null) {
        try walker.flat(line, "?: chain");
    } else try walker.structural(line, nesting, "?:");

    var part: TernaryPart = .condition;
    var next = walker.first_child();
    while (next) |child| : (next = walker.next_child()) {
        if (child.isNamed()) {
            try ternary_part(walker, part, child, nesting);
        } else part = part_after(part, child);
    }
}

/// Whether `node` is a `? :`. The grammar gives the one of a constant expression no kind of
/// its own: it is a `constant_expression` with a `?` among its children.
fn is_ternary(walker: *const Walker, node: Node) bool {
    return switch (walker.tag_of(node)) {
        .conditional_expression => true,
        .expression => walk.child_token(node, "?") != null,
        else => false,
    };
}

fn part_after(part: TernaryPart, token: Node) TernaryPart {
    if (walk.is_token(token, "?")) return .when_true;
    if (walk.is_token(token, ":")) return .when_false;
    return part;
}

fn ternary_part(walker: *Walker, part: TernaryPart, child: Node, nesting: u32) Error!void {
    switch (part) {
        .condition => try walker.visit(child, nesting, true),
        .when_true => try walker.visit(child, nesting + 1, false),
        .when_false => try false_side(walker, child, nesting),
    }
}

fn false_side(walker: *Walker, child: Node, nesting: u32) Error!void {
    const inner = walker.unwrap(child);
    if (!is_ternary(walker, inner)) return walker.visit(child, nesting + 1, false);
    walker.pending = .{ .node = inner };
    try walker.visit(child, nesting, false);
}
