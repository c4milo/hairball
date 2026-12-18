// SPDX-License-Identifier: Apache-2.0

//! The constructs of testbench code that are no plain statement (section 4.7): assertions
//! (V8), and `randcase` and `randsequence` (V11). Constraints are in score_constraints.zig.
const std = @import("std");
const tree_sitter = @import("tree-sitter");
const score = @import("score.zig");
const directives = @import("score_directives.zig");
const walk = @import("score_walker.zig");

const Node = tree_sitter.Node;
const Walker = walk.Walker;
const Error = score.Error;

/// An assertion: `assert`, `assume`, `cover` or `expect`, immediate or concurrent. What it
/// checks has no score (V8). The statements that run when it passes or fails are normal
/// code, at the level of the assertion.
pub fn assertion(walker: *Walker, nesting: u32) Error!void {
    var next = walker.first_child();
    while (next) |child| : (next = walker.next_child()) {
        switch (walker.tag_of(child)) {
            .action_block, .statement => try walker.visit(child, nesting, false),
            else => directives.depth_only(walker),
        }
    }
}

/// `randcase`: +1 and the nesting penalty for the statement, as for a `case`. The statement
/// of each item is one level deeper. The weight of an item is no condition (V11).
pub fn randcase(walker: *Walker, nesting: u32) Error!void {
    var next = walker.first_child();
    while (next) |child| : (next = walker.next_child()) {
        if (walk.is_token(child, "randcase")) {
            try walker.structural(walk.line_of(child), nesting, "randcase");
        }
        if (walker.tag_of(child) == .randcase_item) {
            try walker.children_with_body(nesting, .statement, false);
        } else try walker.visit(child, nesting, false);
    }
}

/// One production of a `randsequence` (V11). With alternatives, as in `a : b | c;`, one of
/// them is picked at random: +1 and the nesting penalty, as for a `randcase`, and each
/// alternative is one level deeper. A code block of a production is normal code.
pub fn production(walker: *Walker, node: Node, nesting: u32) Error!void {
    if (walk.child_token(node, "|") == null) return walker.children(nesting, false);
    try walker.structural(walk.line_of(node), nesting, "alternatives");
    try walker.children(nesting + 1, false);
}

/// The keywords that start a branch between the productions of a `randsequence`.
const branch_keywords = std.StaticStringMap(void).initComptime(.{ .{"if"}, .{"repeat"}, .{"case"} });

/// `if`, `repeat` or `case` between the productions of a `randsequence`. Each costs what its
/// statement costs, and the productions under it are one level deeper (V11).
pub fn production_branch(walker: *Walker, nesting: u32) Error!void {
    var in_test = false;
    var next = walker.first_child();
    while (next) |child| : (next = walker.next_child()) {
        if (child.isNamed()) {
            try branch_part(walker, child, nesting, in_test);
        } else if (walk.is_token(child, "else")) {
            try walker.flat(walk.line_of(child), "else");
        } else if (branch_keywords.has(child.kind())) {
            // The expression after `if` is a condition. The one after `repeat` is a count.
            in_test = walk.is_token(child, "if");
            try walker.structural(walk.line_of(child), nesting, child.kind());
        }
    }
}

fn branch_part(walker: *Walker, part: Node, nesting: u32, in_test: bool) Error!void {
    switch (walker.tag_of(part)) {
        .expression => try walker.visit(part, nesting, in_test),
        .case_expression => try walker.visit(part, nesting, false),
        else => try walker.visit(part, nesting + 1, false),
    }
}
