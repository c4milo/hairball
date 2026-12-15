// SPDX-License-Identifier: Apache-2.0

//! The reset frame of a clocked block (section 4.5, V1): the `if` that sets the registers to
//! their first values, and the `else` that holds the logic. The frame is free.
const std = @import("std");
const tree_sitter = @import("tree-sitter");
const score = @import("score.zig");
const tags = @import("score_tags.zig");
const constants = @import("constants.zig");
const walk = @import("score_walker.zig");

const Node = tree_sitter.Node;
const Walker = walk.Walker;

/// What the head of an always block holds.
pub const BlockShape = struct {
    /// The label of the first `begin`, as in `begin : name`.
    label: []const u8 = "",
    /// Whether the event list holds `posedge` or `negedge`.
    has_edge: bool = false,
    /// The first statement of the block, when it is an `if`.
    first_if: ?Node = null,
    seen_begin: bool = false,
};

/// Reads the head of the always block `always_node`: the event list, the label, and the first
/// statement.
pub fn block_shape(walker: *const Walker, always_node: Node) BlockShape {
    var shape: BlockShape = .{};
    var current = walker.child_with_tag(always_node, .statement);
    var steps: u32 = 0;
    while (current) |node| : (steps += 1) {
        if (steps == constants.wrapper_depth_max) break;
        current = step_into(walker, node, &shape);
    }
    return shape;
}

/// Reads one node of the head of a block into `shape`. Returns the node to read next.
fn step_into(walker: *const Walker, node: Node, shape: *BlockShape) ?Node {
    switch (walker.tag_of(node)) {
        .statement => return inner_statement(walker, node),
        .timing_control => return read_timing_control(walker, node, shape),
        .seq_block => return read_begin(walker, node, shape),
        .conditional_statement => shape.first_if = node,
        else => {},
    }
    return null;
}

/// What the statement wrapper `node` holds. A statement with a label or an attribute holds
/// more than one node, and the walk of the head stops there.
fn inner_statement(walker: *const Walker, node: Node) ?Node {
    const inner = walker.only_named_child(node) orelse return null;
    return switch (walker.tag_of(inner)) {
        .statement, .timing_control, .seq_block, .conditional_statement => inner,
        else => null,
    };
}

/// `@(posedge clk) statement`: reads the event list, and returns the statement.
fn read_timing_control(walker: *const Walker, node: Node, shape: *BlockShape) ?Node {
    var statement: ?Node = null;
    var index: u32 = 0;
    while (index < node.namedChildCount()) : (index += 1) {
        const child = node.namedChild(index) orelse continue;
        if (walker.tag_of(child) == .statement) {
            statement = child;
        } else if (has_edge(walker, child)) shape.has_edge = true;
    }
    return statement;
}

/// `begin : label ... end`: reads the label of the first `begin`, and returns the first
/// statement.
fn read_begin(walker: *const Walker, node: Node, shape: *BlockShape) ?Node {
    const is_first = !shape.seen_begin;
    shape.seen_begin = true;
    var index: u32 = 0;
    while (index < node.namedChildCount()) : (index += 1) {
        const child = node.namedChild(index) orelse continue;
        if (walker.tag_of(child) == .statement) return child;
        if (is_first and is_label(child)) shape.label = walker.text(child);
    }
    return null;
}

fn is_label(node: Node) bool {
    return std.mem.eql(u8, node.kind(), "simple_identifier");
}

fn has_edge(walker: *const Walker, node: Node) bool {
    if (walker.tag_of(node) == .edge_identifier) return true;
    var index: u32 = 0;
    while (index < node.namedChildCount()) : (index += 1) {
        const child = node.namedChild(index) orelse continue;
        if (has_edge(walker, child)) return true;
    }
    return false;
}

/// The `if` that is the reset frame of a block of kind `kind`, or null when the block has
/// none. A block is clocked when it is an `always_ff`, or an `always` with an edge in its
/// event list.
pub fn frame_of(walker: *const Walker, kind: score.UnitKind, shape: BlockShape) ?Node {
    const clocked = kind == .always_ff or (kind == .always and shape.has_edge);
    if (!clocked) return null;
    const first_if = shape.first_if orelse return null;
    return if (is_reset_frame(walker, first_if)) first_if else null;
}

/// Whether `if_node` has an `else`, and tests a single signal.
fn is_reset_frame(walker: *const Walker, if_node: Node) bool {
    const condition = walker.child_with_tag(if_node, .wrapper) orelse return false;
    return has_else(if_node) and is_single_signal(walker, condition);
}

fn has_else(if_node: Node) bool {
    var index: u32 = 0;
    while (index < if_node.childCount()) : (index += 1) {
        const child = if_node.child(index) orelse continue;
        if (walk.is_token(child, "else")) return true;
    }
    return false;
}

/// Whether `condition` is a single signal: the signal as written (`rst`), negated (`!rst_n`,
/// `~rst_n`), or compared with a literal (`rst_n == 1'b0`).
///
/// The rule reads the shape of the code and never the name of the signal. So `if (enable) ...
/// else ...` at the top of a clocked block passes too. A comparison with a named constant
/// (`rst == RESET_ON`) and a test of two signals (`!rst_n || scan_rst`) do not pass.
pub fn is_single_signal(walker: *const Walker, condition: Node) bool {
    const node = walker.unwrap(condition);
    return switch (walker.tag_of(node)) {
        .primary => is_signal(walker, node),
        .expression => is_negated_signal(walker, node) or is_compared_signal(walker, node),
        else => false,
    };
}

/// A name, with or without a select: `rst_n`, `ctrl.rst`, `rst[0]`.
fn is_signal(walker: *const Walker, node: Node) bool {
    if (walker.tag_of(node) != .primary or walk.is_parenthesized(node)) return false;
    const first = node.namedChild(0) orelse return false;
    const kind = first.kind();
    return std.mem.eql(u8, kind, "hierarchical_identifier") or std.mem.eql(u8, kind, "simple_identifier");
}

/// `!signal` or `~signal`.
fn is_negated_signal(walker: *const Walker, node: Node) bool {
    const argument = node.childByFieldName("argument") orelse return false;
    const operator = node.childByFieldName("operator") orelse return false;
    const token = operator.child(0) orelse return false;
    return tags.is_negation(token.kind()) and is_single_signal(walker, argument);
}

/// `signal == literal`, `signal != literal`, or the same with the sides exchanged.
fn is_compared_signal(walker: *const Walker, node: Node) bool {
    const left = node.childByFieldName("left") orelse return false;
    const right = node.childByFieldName("right") orelse return false;
    const operator = node.childByFieldName("operator") orelse return false;
    if (!tags.is_equality(operator.kind())) return false;
    if (is_signal(walker, walker.unwrap(left))) return walker.is_literal(right);
    return walker.is_literal(left) and is_signal(walker, walker.unwrap(right));
}
