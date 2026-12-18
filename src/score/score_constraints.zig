// SPDX-License-Identifier: Apache-2.0

//! Constraints (section 4.7, V9). A declared `constraint` is a unit, and what is in its block
//! costs what the same statements cost. The block after `randomize() with` is scored the same
//! way, into the unit that holds the call.
const std = @import("std");
const tree_sitter = @import("tree-sitter");
const score = @import("score.zig");
const walk = @import("score_walker.zig");

const Node = tree_sitter.Node;
const Walker = walk.Walker;
const Error = score.Error;

/// `constraint name { ... }` in a class, or `constraint class::name { ... }` outside it.
pub fn declaration(walker: *Walker, node: Node, nesting: u32) Error!void {
    const name = try walker.clean_name(declared_name(walker, node));
    const before = try walker.open_unit(.constraint, name, walk.line_of(node));
    defer walker.close_unit(before);
    try walker.children(nesting, false);
}

/// The name of a constraint: the last name in front of its block.
fn declared_name(walker: *const Walker, node: Node) []const u8 {
    var name: []const u8 = "";
    var index: u32 = 0;
    while (index < node.namedChildCount()) : (index += 1) {
        const child = node.namedChild(index) orelse continue;
        if (walker.tag_of(child) == .constraint_block) break;
        if (std.mem.eql(u8, child.kind(), "simple_identifier")) name = walker.text(child);
    }
    return name;
}

/// The block of a constraint, declared or inline. In it, `a -> b` is an `if` (`implication`).
pub fn block(walker: *Walker, nesting: u32) Error!void {
    const before = walker.in_constraint;
    walker.in_constraint = true;
    defer walker.in_constraint = before;
    try walker.children(nesting, false);
}

/// Where the walk is in the parts of one constraint.
const State = struct {
    /// Whether the constraint comes after an `else`, so that its `if` is an `else if`.
    chained: bool,
    /// Whether the last token was an `else`, at line `else_line`.
    after_else: bool = false,
    else_line: u32 = 0,
};

/// One constraint of a block. `if`, `else if`, `else` and `foreach` cost what the statements
/// cost, and `a -> { ... }` costs what `if (a) { ... }` costs. The set under each of them is
/// one level deeper. `soft`, `dist`, `unique` and `solve ... before` are free.
pub fn expression(walker: *Walker, node: Node, nesting: u32) Error!void {
    var state: State = .{ .chained = walker.take_pending(node) != null };
    var next = walker.first_child();
    while (next) |child| : (next = walker.next_child()) {
        if (child.isNamed()) {
            try part(walker, &state, child, nesting);
        } else try token(walker, &state, child, nesting);
    }
}

fn token(walker: *Walker, state: *State, child: Node, nesting: u32) Error!void {
    const line = walk.line_of(child);
    if (walk.is_token(child, "else")) {
        state.after_else = true;
        state.else_line = line;
    } else if (walk.is_token(child, "if")) {
        if (state.chained) return walker.flat(line, "else if");
        try walker.structural(line, nesting, "if");
    } else if (walk.is_token(child, "foreach") or walk.is_token(child, "->")) {
        try walker.structural(line, nesting, child.kind());
    }
}

fn part(walker: *Walker, state: *State, child: Node, nesting: u32) Error!void {
    switch (walker.tag_of(child)) {
        // The test of an `if`, or the left side of `->`.
        .expression => try walker.visit(child, nesting, true),
        .constraint_set => try set(walker, state, child, nesting),
        else => try walker.visit(child, nesting, false),
    }
}

/// The set of constraints under an `if`, an `else`, a `foreach` or a `->`.
fn set(walker: *Walker, state: *State, child: Node, nesting: u32) Error!void {
    if (!state.after_else) return walker.visit(child, nesting + 1, false);
    state.after_else = false;
    if (direct_if(walker, child)) |inner| {
        // An `else` that holds an `if` and nothing else is an `else if`.
        walker.pending = .{ .node = inner };
        return walker.visit(child, nesting, false);
    }
    try walker.flat(state.else_line, "else");
    try walker.visit(child, nesting + 1, false);
}

/// The `if` that is all of `set_node`, with no braces around it.
fn direct_if(walker: *const Walker, set_node: Node) ?Node {
    if (walk.child_token(set_node, "{") != null) return null;
    const only = walker.only_named_child(set_node) orelse return null;
    if (walker.tag_of(only) != .constraint_expression) return null;
    return if (walk.child_token(only, "if") != null) only else null;
}

/// `a -> b` as an operator in a constraint. It costs what `if (a) b` costs: +1 and the
/// nesting penalty. `a` is a condition, and `b` is one level deeper.
pub fn implication(walker: *Walker, nesting: u32) Error!void {
    var after_arrow = false;
    var next = walker.first_child();
    while (next) |child| : (next = walker.next_child()) {
        if (walk.is_token(child, "->")) {
            after_arrow = true;
            try walker.structural(walk.line_of(child), nesting, "->");
        } else if (after_arrow) {
            try walker.visit(child, nesting + 1, false);
        } else try walker.visit(child, nesting, true);
    }
}
