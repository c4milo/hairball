// SPDX-License-Identifier: Apache-2.0

//! Expressions (section 4.3): runs of logical operators, and `? :`.
const std = @import("std");
const tree_sitter = @import("tree-sitter");
const score = @import("score.zig");
const tags = @import("score_tags.zig");
const walk = @import("score_walker.zig");

const Node = tree_sitter.Node;
const Walker = walk.Walker;
const Error = score.Error;

/// An expression. `in_condition` says that it is the test of a condition, where `&` and `|`
/// count as `&&` and `||` (V3).
pub fn expression(walker: *Walker, node: Node, nesting: u32, in_condition: bool) Error!void {
    // With no operator, the node holds another expression and nothing else.
    const operator = node.childByFieldName("operator") orelse return walker.children(nesting, in_condition);
    if (node.childByFieldName("left") == null) {
        // One operand. What is under `!` or `~` is still the condition. Under each other
        // operator it is data.
        return walker.children(nesting, in_condition and negates(operator));
    }
    // The operands of a comparison, of arithmetic and of a shift are data.
    if (tags.logic_of(operator.kind(), in_condition) == .none) return walker.children(nesting, false);
    try logical_run(walker, node, nesting, in_condition);
}

/// Whether the operator node of an expression with one operand is `!` or `~`.
fn negates(operator: Node) bool {
    const token = operator.child(0) orelse return false;
    return tags.is_negation(token.kind());
}

/// A run of logical operators: +1 for the first, and +1 each time the kind changes. A run
/// goes on through parentheses. What is under `!`, an argument of a call and a side of `? :`
/// each start a run of their own.
fn logical_run(walker: *Walker, node: Node, nesting: u32, in_condition: bool) Error!void {
    var own_run: walk.Run = .{};
    const run = if (walker.take_pending(node, .run)) |pending| pending.run.? else &own_run;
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
        walker.pending = .{ .node = inner, .what = .run, .run = run };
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
/// the first one (V2).
pub fn ternary(walker: *Walker, node: Node, nesting: u32) Error!void {
    const line = question_line(node);
    if (walker.take_pending(node, .ternary_chain) != null) {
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

/// The line of the `?` of the `? :` at `node`.
fn question_line(node: Node) u32 {
    var index: u32 = 0;
    while (index < node.childCount()) : (index += 1) {
        const child = node.child(index) orelse continue;
        if (walk.is_token(child, "?")) return walk.line_of(child);
    }
    return walk.line_of(node);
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
    if (walker.tag_of(inner) != .conditional_expression) return walker.visit(child, nesting + 1, false);
    walker.pending = .{ .node = inner, .what = .ternary_chain };
    try walker.visit(child, nesting, false);
}
