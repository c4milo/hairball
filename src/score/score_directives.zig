// SPDX-License-Identifier: Apache-2.0

//! The conditional directives of the preprocessor (section 4.6), the include guard that is
//! free, and the regions that have no score.
//!
//! The parser reads each branch of an `` `ifdef `` in place, and gives each directive as a
//! node beside the code that it guards. So one count of the open `` `ifdef ``, kept in file
//! order, says how deep each node is.
const std = @import("std");
const tree_sitter = @import("tree-sitter");
const score = @import("score.zig");
const tags = @import("score_tags.zig");
const constants = @import("constants.zig");
const walk = @import("score_walker.zig");

const Allocator = std.mem.Allocator;
const Node = tree_sitter.Node;
const Walker = walk.Walker;

/// The bytes between two tokens that are not a comment.
const white_space = " \t\r\n";

/// The directive that an include guard has after its `` `ifndef ``.
const define = "`define";

fn directive_of(node: Node) ?tags.Directive {
    const token = node.child(0) orelse return null;
    return tags.directive_by_token.get(token.kind());
}

/// `` `ifdef `` and `` `ifndef ``: +1 and the nesting penalty, and what comes after is one
/// level deeper, up to the `` `endif ``. `` `elsif `` and `` `else ``: +1.
pub fn directive(walker: *Walker, node: Node, nesting: u32) Allocator.Error!void {
    const token = node.child(0) orelse return;
    const what = tags.directive_by_token.get(token.kind()) orelse return;
    const line = walk.line_of(node);
    switch (what) {
        .ifdef, .ifndef => {
            if (walker.guard_open == node.startByte()) return;
            try walker.structural(line, nesting, token.kind());
            walker.directive_depth += 1;
        },
        .elsif, .@"else" => try walker.flat(line, token.kind()),
        .endif => close_directive(walker, node),
    }
}

fn close_directive(walker: *Walker, node: Node) void {
    if (walker.guard_close == node.startByte()) return;
    walker.directive_depth -|= 1;
}

/// A region that the parser did not read. Nothing in it has a score.
pub fn unparsed_region(walker: *Walker, node: Node) Allocator.Error!void {
    try walker.add_unparsed(node);
    depth_only(walker);
}

/// Walks a region that has no score. The walk keeps the count of open `` `ifdef `` right for
/// the code after the region, and does nothing else.
pub fn depth_only(walker: *Walker) void {
    var next = walker.first_child();
    while (next) |child| : (next = walker.next_child()) {
        if (!child.isNamed()) continue;
        if (is_directive(walker, child)) {
            count_depth(walker, child);
        } else depth_only(walker);
    }
}

fn is_directive(walker: *const Walker, node: Node) bool {
    return !node.isError() and walker.tag_of(node) == .directive;
}

fn count_depth(walker: *Walker, node: Node) void {
    switch (directive_of(node) orelse return) {
        .ifdef, .ifndef => {
            if (walker.guard_open != node.startByte()) walker.directive_depth += 1;
        },
        .elsif, .@"else" => {},
        .endif => close_directive(walker, node),
    }
}

/// The `` `ifndef `` and the `` `endif `` of an include guard, by their offsets.
const Guard = struct { open: u32, close: u32 };

/// Finds the include guard of the file, when it has one, before the walk starts.
pub fn find_include_guard(walker: *Walker) Allocator.Error!void {
    var all: std.ArrayList(Node) = .empty;
    try collect(walker, &all);
    const guard = guard_of(walker, all.items) orelse return;
    walker.guard_open = guard.open;
    walker.guard_close = guard.close;
}

/// Each conditional directive under the node that the cursor is on, in file order.
fn collect(walker: *Walker, all: *std.ArrayList(Node)) Allocator.Error!void {
    var next = walker.first_child();
    while (next) |child| : (next = walker.next_child()) {
        if (!child.isNamed()) continue;
        if (is_directive(walker, child)) {
            try all.append(walker.arena, child);
        } else try collect(walker, all);
    }
}

/// An include guard is an `` `ifndef X `` that wraps the whole file, with `` `define X ``
/// after it.
fn guard_of(walker: *const Walker, all: []const Node) ?Guard {
    if (all.len < constants.guard_directives_min) return null;
    const first = all[0];
    const last = all[all.len - 1];
    if (!closes_at_last(all)) return null;
    if (!wraps_file(walker, first, last)) return null;
    if (!defines_own_name(walker, first)) return null;
    return .{ .open = first.startByte(), .close = last.startByte() };
}

/// Whether the first directive is an `` `ifndef `` that the last directive closes, with no
/// `` `else `` of its own.
fn closes_at_last(all: []const Node) bool {
    if (directive_of(all[0]) != .ifndef) return false;
    var depth: u32 = 0;
    for (all, 0..) |node, index| {
        switch (directive_of(node) orelse continue) {
            .ifdef, .ifndef => depth += 1,
            .elsif, .@"else" => if (depth == 1) return false,
            .endif => {
                depth -|= 1;
                if (depth == 0) return index == all.len - 1;
            },
        }
    }
    return false;
}

/// Whether the file holds only white space and comments outside `first` and `last`.
fn wraps_file(walker: *const Walker, first: Node, last: Node) bool {
    const before = walker.source[0..first.startByte()];
    const after = walker.source[last.endByte()..];
    return skip_trivia(before).len == 0 and skip_trivia(after).len == 0;
}

/// Whether a `` `define `` of the name that `ifndef_node` tests comes right after it.
fn defines_own_name(walker: *const Walker, ifndef_node: Node) bool {
    const name_node = ifndef_node.namedChild(0) orelse return false;
    const name = std.mem.trim(u8, walker.text(name_node), white_space);
    if (name.len == 0) return false;
    const after = skip_trivia(walker.source[ifndef_node.endByte()..]);
    if (!std.mem.startsWith(u8, after, define)) return false;
    const defined = std.mem.trimStart(u8, after[define.len..], " \t");
    if (!std.mem.startsWith(u8, defined, name)) return false;
    return defined.len == name.len or !is_name_byte(defined[name.len]);
}

fn is_name_byte(byte: u8) bool {
    return std.ascii.isAlphanumeric(byte) or byte == '_' or byte == '$';
}

/// `text` without the white space and the comments that it starts with.
fn skip_trivia(text: []const u8) []const u8 {
    var rest = std.mem.trimStart(u8, text, white_space);
    while (comment_length(rest)) |length| {
        rest = std.mem.trimStart(u8, rest[length..], white_space);
    }
    return rest;
}

/// The length of the comment that `text` starts with, or null when it starts with none. A
/// comment that never ends takes the rest of the text.
fn comment_length(text: []const u8) ?usize {
    if (std.mem.startsWith(u8, text, "//")) {
        const end = std.mem.indexOfScalar(u8, text, '\n') orelse return text.len;
        return end + 1;
    }
    if (std.mem.startsWith(u8, text, "/*")) {
        const end = std.mem.indexOf(u8, text, "*/") orelse return text.len;
        return end + "*/".len;
    }
    return null;
}

const testing = std.testing;

test "skip_trivia stops at the first code" {
    try testing.expectEqualStrings("`ifndef X", skip_trivia("// a\n/* b\n c */  `ifndef X"));
    try testing.expectEqualStrings("", skip_trivia("  // a comment and nothing else"));
    try testing.expectEqualStrings("", skip_trivia(" /* a comment that never ends"));
    try testing.expectEqualStrings("x // y", skip_trivia("\n\tx // y"));
}
