// SPDX-License-Identifier: Apache-2.0

//! Branches, loops, `fork` and calls (sections 4.1, 4.2 and 4.4).
const std = @import("std");
const tree_sitter = @import("tree-sitter");
const score = @import("score.zig");
const tags = @import("score_tags.zig");
const constants = @import("constants.zig");
const walk = @import("score_walker.zig");

const Node = tree_sitter.Node;
const Walker = walk.Walker;
const Error = score.Error;

/// How an `if` is charged.
const IfMode = enum {
    /// +1 and the nesting penalty. The body is one level deeper.
    normal,
    /// It comes after an `else`, so it is an `else if`: +1 with no penalty.
    chained,
    /// The reset frame of a clocked block: free, and the body is no deeper (section 4.5).
    frame,
};

/// Where the walk is in the parts of one `if`.
const IfState = struct {
    mode: IfMode,
    seen_if: bool = false,
    /// Whether the last token was an `else`, at line `else_line`.
    after_else: bool = false,
    else_line: u32 = 0,
    /// The directive that the `if` ends with, when it has one (`trailing_directive`).
    trailing: ?Node = null,
};

/// An `if` with its `else if` and `else` parts. The parser gives them as one list:
/// `if ( test ) body else if ( test ) body else body`.
pub fn if_statement(walker: *Walker, node: Node, nesting: u32) Error!void {
    var state: IfState = .{
        .mode = if_mode(walker, node),
        .trailing = trailing_directive(walker, node),
    };
    var next = walker.first_child();
    while (next) |child| : (next = walker.next_child()) {
        if (child.isNamed()) {
            try if_part(walker, &state, child, nesting);
        } else try if_token(walker, &state, child, nesting);
    }
}

fn if_mode(walker: *Walker, node: Node) IfMode {
    if (walker.take_frame(node)) return .frame;
    if (walker.take_pending(node) != null) return .chained;
    return .normal;
}

fn if_token(walker: *Walker, state: *IfState, token: Node, nesting: u32) Error!void {
    if (walk.is_token(token, "else")) {
        state.after_else = true;
        state.else_line = walk.line_of(token);
        return;
    }
    if (!walk.is_token(token, "if")) return;
    if (!state.seen_if) {
        state.seen_if = true;
        return charge_first_if(walker, state.mode, walk.line_of(token), nesting);
    }
    if (!state.after_else) return;
    state.after_else = false;
    try charge_else_if(walker, state, nesting);
}

fn charge_first_if(walker: *Walker, mode: IfMode, line: u32, nesting: u32) Error!void {
    switch (mode) {
        .normal => try walker.structural(line, nesting, "if"),
        .chained => try walker.flat(line, "else if"),
        .frame => try walker.note(line, "reset frame"),
    }
}

fn charge_else_if(walker: *Walker, state: *IfState, nesting: u32) Error!void {
    if (state.mode != .frame) return walker.flat(state.else_line, "else if");
    // The frame ends here. This `else if` is charged as an `if` at the level of the block.
    state.mode = .normal;
    try walker.structural(state.else_line, nesting, "else if");
}

fn if_part(walker: *Walker, state: *IfState, part: Node, nesting: u32) Error!void {
    switch (walker.tag_of(part)) {
        .wrapper => try walker.visit(part, nesting, true),
        .statement => try if_body(walker, state, part, nesting),
        .directive => try if_directive(walker, state, part, nesting),
        else => try walker.visit(part, nesting, false),
    }
}

/// A directive among the parts of an `if`. One between a body and an `else` is charged here.
/// The one that the `if` ends with waits for the node that comes after the `if`.
fn if_directive(walker: *Walker, state: *const IfState, part: Node, nesting: u32) Error!void {
    const last = state.trailing orelse return walker.visit(part, nesting, false);
    if (!last.eql(part)) return walker.visit(part, nesting, false);
    try walker.trailing.append(walker.arena, part);
}

/// The directive that is the last part of `node`, an `if`. The grammar takes one directive
/// after each body, so that an `` `ifdef `` can wrap an `else`. With no `else` after it, the
/// directive is no part of the `if`: it comes after the `if` in the file, where it may be
/// outside the block or the unit that the `if` is in.
fn trailing_directive(walker: *const Walker, node: Node) ?Node {
    var index = node.childCount();
    while (index != 0) {
        index -= 1;
        const child = node.child(index) orelse continue;
        switch (walker.tag_of(child)) {
            .comment => {},
            .directive => return child,
            else => return null,
        }
    }
    return null;
}

fn if_body(walker: *Walker, state: *IfState, body: Node, nesting: u32) Error!void {
    const in_frame = state.mode == .frame;
    if (in_frame) return walker.visit(body, nesting, false);
    if (!state.after_else) return walker.visit(body, nesting + 1, false);
    state.after_else = false;
    if (direct_if(walker, body)) |inner| {
        // An `else` that holds an `if` and nothing else is an `else if`.
        walker.pending = .{ .node = inner };
        return walker.visit(body, nesting, false);
    }
    try walker.flat(state.else_line, "else");
    try walker.visit(body, nesting + 1, false);
}

/// The `if` that is all of `statement`, with no `begin` around it.
fn direct_if(walker: *const Walker, statement: Node) ?Node {
    var current = statement;
    var steps: u32 = 0;
    while (steps < constants.wrapper_depth_max) : (steps += 1) {
        switch (walker.tag_of(current)) {
            .statement => current = walker.only_named_child(current) orelse return null,
            .conditional_statement => return current,
            else => return null,
        }
    }
    return null;
}

/// `case`, `casez`, `casex` and `case ... inside`: +1 for the statement. With a constant
/// selector, as in `case (1'b1)`, each item after the first is +1 too (V4).
pub fn case_statement(walker: *Walker, nesting: u32) Error!void {
    var constant_selector = false;
    var items: u32 = 0;
    var next = walker.first_child();
    while (next) |child| : (next = walker.next_child()) {
        switch (walker.tag_of(child)) {
            .case_keyword => try walker.structural(walk.line_of(child), nesting, keyword_of(child)),
            .case_expression => {
                constant_selector = walker.is_literal(child);
                try walker.visit(child, nesting, false);
            },
            .case_item => items += try case_item(walker, child, nesting, constant_selector, items),
            else => {
                // `case (x) inside` holds its keyword as a bare token.
                if (walk.is_token(child, "case")) try walker.structural(walk.line_of(child), nesting, "case");
                try walker.visit(child, nesting, false);
            },
        }
    }
}

/// One item of a `case`, after `items_before` others. Returns how many items it is: 1, or 0
/// for a directive between two items, which the grammar gives as an item too. A directive
/// costs what a directive costs (section 4.6), and it is no item of the `case` (V4).
fn case_item(
    walker: *Walker,
    item: Node,
    nesting: u32,
    constant_selector: bool,
    items_before: u32,
) Error!u32 {
    const is_directive = is_directive_item(walker, item);
    if (!is_directive and constant_selector and items_before != 0) {
        try walker.flat(walk.line_of(item), "case item");
    }
    // With a constant selector, the expression of an item is a condition.
    try walker.children_with_body(nesting, .statement, constant_selector);
    return @intFromBool(!is_directive);
}

/// Whether `item` holds a directive and nothing else.
fn is_directive_item(walker: *const Walker, item: Node) bool {
    const only = walker.only_named_child(item) orelse return false;
    return walker.tag_of(only) == .directive;
}

fn keyword_of(case_keyword: Node) []const u8 {
    const token = case_keyword.child(0) orelse return "case";
    return token.kind();
}

/// `for`, `foreach`, `while`, `do ... while`, `repeat` and `forever`.
pub fn loop_statement(walker: *Walker, nesting: u32) Error!void {
    var charged = false;
    var has_condition = false;
    var next = walker.first_child();
    while (next) |child| : (next = walker.next_child()) {
        if (child.isNamed()) {
            try loop_part(walker, child, nesting, has_condition);
            continue;
        }
        if (charged) continue;
        has_condition = tags.loop_has_condition.get(child.kind()) orelse continue;
        charged = true;
        try walker.structural(walk.line_of(child), nesting, child.kind());
    }
}

fn loop_part(walker: *Walker, part: Node, nesting: u32, has_condition: bool) Error!void {
    switch (walker.tag_of(part)) {
        .statement => try walker.visit(part, nesting + 1, false),
        .expression => try walker.visit(part, nesting, has_condition),
        else => try walker.visit(part, nesting, false),
    }
}

/// 4.4: `fork ... join` is free, and its body is one level deeper.
pub fn fork(walker: *Walker, nesting: u32) Error!void {
    try walker.children_with_body(nesting, .statement, false);
}

/// 4.4: a function or a task that calls itself pays 1, one time.
pub fn call(walker: *Walker, node: Node, nesting: u32) Error!void {
    if (calls_own_unit(walker, node)) {
        walker.unit_pointer(walker.unit.?).recursion_charged = true;
        try walker.flat(walk.line_of(node), "recursion");
    }
    try walker.children(nesting, false);
}

/// Whether `node` calls the function or task that the walk is in, and that unit did not pay
/// for a call to itself yet.
fn calls_own_unit(walker: *Walker, node: Node) bool {
    const reference = walker.unit orelse return false;
    const unit = walker.unit_pointer(reference);
    if (unit.kind != .function and unit.kind != .task) return false;
    if (unit.recursion_charged) return false;
    const callee = node.namedChild(0) orelse return false;
    return std.mem.eql(u8, walker.text(callee), unit.name);
}
