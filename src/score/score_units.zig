// SPDX-License-Identifier: Apache-2.0

//! Containers and units (section 5): a module and what else rolls units up, and the blocks,
//! subroutines and assignments that each have a score of their own.
const std = @import("std");
const tree_sitter = @import("tree-sitter");
const score = @import("score.zig");
const constants = @import("constants.zig");
const reset = @import("score_reset.zig");
const walk = @import("score_walker.zig");

const Node = tree_sitter.Node;
const Walker = walk.Walker;
const Error = score.Error;

/// A module, interface, program, package, class or checker.
pub fn container(walker: *Walker, node: Node, nesting: u32, kind: score.ContainerKind) Error!void {
    const index: u32 = @intCast(walker.containers.items.len);
    try walker.containers.append(walker.arena, .{
        .kind = kind,
        .name = try walker.clean_name(declared_name(walker, node)),
        .line = walk.line_of(node),
    });
    try walker.open_containers.append(walker.arena, index);
    const unit_before = walker.unit;
    walker.unit = null;
    try walker.children(nesting, false);
    walker.unit = unit_before;
    _ = walker.open_containers.pop();
}

/// The name of a container. It is on the declaration, or on the header that is one of its
/// first children.
fn declared_name(walker: *const Walker, node: Node) []const u8 {
    if (node.childByFieldName("name")) |name| return walker.text(name);
    return name_of_child(walker, node, constants.header_children_max);
}

/// The name that one of the first `children_max` named children of `node` declares.
fn name_of_child(walker: *const Walker, node: Node, children_max: u32) []const u8 {
    const count = @min(node.namedChildCount(), children_max);
    var index: u32 = 0;
    while (index < count) : (index += 1) {
        const child = node.namedChild(index) orelse continue;
        if (child.childByFieldName("name")) |name| return walker.text(name);
    }
    return "";
}

/// An `initial` or `final` block, or a constructor: a unit with a name that the caller gives.
pub fn block(walker: *Walker, node: Node, nesting: u32, kind: score.UnitKind, name: []const u8) Error!void {
    const before = try walker.open_unit(kind, try walker.clean_name(name), walk.line_of(node));
    defer walker.close_unit(before);
    try walker.children(nesting, false);
}

/// A function or a task. Its name is on its body declaration.
pub fn subroutine(walker: *Walker, node: Node, nesting: u32, kind: score.UnitKind) Error!void {
    const name = name_of_child(walker, node, node.namedChildCount());
    try block(walker, node, nesting, kind, name);
}

/// An `always`, `always_ff`, `always_comb` or `always_latch` block.
pub fn always(walker: *Walker, node: Node, nesting: u32) Error!void {
    const kind = always_kind(walker, node);
    const shape = reset.block_shape(walker, node);
    const before = try walker.open_unit(kind, try walker.clean_name(shape.label), walk.line_of(node));
    defer walker.close_unit(before);
    const frame_before = walker.frame;
    defer walker.frame = frame_before;
    walker.frame = reset.frame_of(walker, kind, shape);
    try walker.children(nesting, false);
}

fn always_kind(walker: *const Walker, node: Node) score.UnitKind {
    const keyword = walker.child_with_tag(node, .always_keyword) orelse return .always;
    return std.meta.stringToEnum(score.UnitKind, walker.text(keyword)) orelse .always;
}

/// `assign a = b, c = d;`. Each assignment in it is a unit.
pub fn continuous_assign(walker: *Walker, nesting: u32) Error!void {
    const before = walker.in_continuous_assign;
    walker.in_continuous_assign = true;
    try walker.children(nesting, false);
    walker.in_continuous_assign = before;
}

/// `a = b`. It is a unit when it is part of a continuous assignment.
pub fn assignment(walker: *Walker, node: Node, nesting: u32) Error!void {
    if (walker.in_continuous_assign and walker.unit == null) return assign_unit(walker, node, nesting);
    try walker.children(nesting, false);
}

/// A name in a net declaration. It is a unit when it has a value, as in `wire a = b;`.
pub fn net_declaration_assignment(walker: *Walker, node: Node, nesting: u32) Error!void {
    const has_value = walker.child_with_tag(node, .expression) != null;
    if (has_value and walker.unit == null) return assign_unit(walker, node, nesting);
    try walker.children(nesting, false);
}

/// The unit of one assignment. Its name is the signal that the assignment drives.
fn assign_unit(walker: *Walker, node: Node, nesting: u32) Error!void {
    const target = if (node.namedChild(0)) |first| walker.text(first) else "";
    try block(walker, node, nesting, .assign, target);
}
