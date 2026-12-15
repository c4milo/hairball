// SPDX-License-Identifier: Apache-2.0

//! Generate constructs (section 4.6): the `if`, `for` and `case` that decide which hardware a
//! module holds. They are charged like the statements of the same names, and what they hold is
//! one level deeper (V5).
const std = @import("std");
const tree_sitter = @import("tree-sitter");
const score = @import("score.zig");
const constants = @import("constants.zig");
const walk = @import("score_walker.zig");

const Node = tree_sitter.Node;
const Walker = walk.Walker;
const Error = score.Error;

/// Where the walk is in the parts of one generate `if`.
const IfState = struct {
    /// Whether this `if` comes after an `else`, so it is an `else if`.
    chained: bool,
    seen_if: bool = false,
    seen_test: bool = false,
    /// Whether the last token was an `else`, at line `else_line`.
    after_else: bool = false,
    else_line: u32 = 0,
};

/// `if (test) block else block` at module level.
pub fn if_generate(walker: *Walker, node: Node, nesting: u32) Error!void {
    var state: IfState = .{ .chained = walker.take_pending(node, .generate_else_if) != null };
    var next = walker.first_child();
    while (next) |child| : (next = walker.next_child()) {
        if (child.isNamed()) {
            try if_part(walker, &state, child, nesting);
        } else try if_token(walker, &state, child, nesting);
    }
}

fn if_token(walker: *Walker, state: *IfState, token: Node, nesting: u32) Error!void {
    if (walk.is_token(token, "else")) {
        state.after_else = true;
        state.else_line = walk.line_of(token);
        return;
    }
    if (state.seen_if or !walk.is_token(token, "if")) return;
    state.seen_if = true;
    if (state.chained) return walker.flat(walk.line_of(token), "generate else if");
    try walker.structural(walk.line_of(token), nesting, "generate if");
}

fn if_part(walker: *Walker, state: *IfState, part: Node, nesting: u32) Error!void {
    switch (walker.tag_of(part)) {
        .comment, .directive => try walker.visit(part, nesting, false),
        .expression => try if_test_or_body(walker, state, part, nesting),
        else => try if_body(walker, state, part, nesting),
    }
}

/// The first expression of a generate `if` is its test.
fn if_test_or_body(walker: *Walker, state: *IfState, part: Node, nesting: u32) Error!void {
    if (state.seen_test) return if_body(walker, state, part, nesting);
    state.seen_test = true;
    try walker.visit(part, nesting, true);
}

fn if_body(walker: *Walker, state: *IfState, body: Node, nesting: u32) Error!void {
    if (!state.after_else) return walker.visit(body, nesting + 1, false);
    state.after_else = false;
    if (direct_if_generate(walker, body)) |inner| {
        // An `else` that holds a generate `if` and nothing else is an `else if`.
        walker.pending = .{ .node = inner, .what = .generate_else_if };
        return walker.visit(body, nesting, false);
    }
    try walker.flat(state.else_line, "generate else");
    try walker.visit(body, nesting + 1, false);
}

/// The generate `if` that is all of `body`, with no `begin` around it.
fn direct_if_generate(walker: *const Walker, body: Node) ?Node {
    var current = body;
    var steps: u32 = 0;
    while (steps < constants.wrapper_depth_max) : (steps += 1) {
        switch (walker.tag_of(current)) {
            .if_generate => return current,
            .generate_block, .conditional_generate => {},
            else => return null,
        }
        if (starts_with_token(current)) return null;
        current = walker.only_named_child(current) orelse return null;
    }
    return null;
}

/// Whether the first child of `node` is a token, as the `begin` of a block is.
fn starts_with_token(node: Node) bool {
    const first = node.child(0) orelse return true;
    return !first.isNamed();
}

/// `for (genvar i = 0; i < N; i++) block` at module level.
pub fn loop_generate(walker: *Walker, nesting: u32) Error!void {
    var seen_test = false;
    var next = walker.first_child();
    while (next) |child| : (next = walker.next_child()) {
        if (walk.is_token(child, "for")) try walker.structural(walk.line_of(child), nesting, "generate for");
        switch (walker.tag_of(child)) {
            .generate_block => try walker.visit(child, nesting + 1, false),
            .expression => {
                // The first expression is the test of the loop.
                try walker.visit(child, nesting, !seen_test);
                seen_test = true;
            },
            else => try walker.visit(child, nesting, false),
        }
    }
}

/// `case (parameter) value: block ... endcase` at module level.
pub fn case_generate(walker: *Walker, nesting: u32) Error!void {
    var next = walker.first_child();
    while (next) |child| : (next = walker.next_child()) {
        if (walk.is_token(child, "case")) try walker.structural(walk.line_of(child), nesting, "generate case");
        if (walker.tag_of(child) == .case_generate_item) {
            try case_item(walker, nesting);
        } else try walker.visit(child, nesting, false);
    }
}

/// One item of a generate `case`. Its block is one level deeper.
fn case_item(walker: *Walker, nesting: u32) Error!void {
    var next = walker.first_child();
    while (next) |part| : (next = walker.next_child()) {
        const deeper: u32 = @intFromBool(walker.tag_of(part) == .generate_block);
        try walker.visit(part, nesting + deeper, false);
    }
}
