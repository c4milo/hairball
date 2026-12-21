// SPDX-License-Identifier: Apache-2.0

//! The conditional directives of the preprocessor (section 4.6), the include guard that is
//! free, and the regions that have no score.
//!
//! The parser reads each branch of an `` `ifdef `` in place, and gives each directive as a
//! node beside the code that it guards. So one count of the open `` `ifdef ``, kept in file
//! order, says how deep each node is. A directive in the middle of a port list or of an
//! expression is no node, and the walk of the region around it counts its token
//! (`is_directive`).
const std = @import("std");
const tree_sitter = @import("tree-sitter");
const prefilter = @import("prefilter");
const tags = @import("score_tags.zig");
const constants = @import("constants.zig");
const walk = @import("score_walker.zig");

const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Node = tree_sitter.Node;
const Walker = walk.Walker;

/// The bytes between two tokens that are not a comment.
const white_space = " \t\r\n";

/// The directive that an include guard starts with, and the one that it has after it.
const ifndef = "`ifndef";
const define = "`define";

/// Which directive `node` is: the node of a directive, or the bare token of one that the
/// parser passed over (see `is_directive`).
fn directive_of(node: Node) ?tags.Directive {
    const token = if (node.isNamed()) node.child(0) orelse return null else node;
    return tags.directive_by_token.get(token.kind());
}

/// `` `ifdef `` and `` `ifndef ``: +1 and the nesting penalty, and what comes after is one
/// level deeper, up to the `` `endif ``. `` `elsif `` and `` `else ``: +1. The two directives
/// of an include guard are free.
pub fn directive(walker: *Walker, node: Node, nesting: u32) Allocator.Error!void {
    const token = node.child(0) orelse return;
    const what = tags.directive_by_token.get(token.kind()) orelse return;
    if (is_guard(walker, node)) return;
    switch (what) {
        .ifdef, .ifndef => try walker.structural(walk.line_of(node), nesting, token.kind()),
        .elsif, .@"else" => try walker.flat(walk.line_of(node), token.kind()),
        .endif => {},
    }
    // The charge comes first, so an `` `ifdef `` pays for the level that it is in.
    move_depth(walker, what);
}

/// Charges the directives that wait in `walker.trailing`. The walk is at the node that comes
/// after them, so they go to the unit that is open there, at its level `nesting`.
pub fn charge_trailing(walker: *Walker, nesting: u32) Allocator.Error!void {
    assert(walker.trailing.items.len != 0);
    for (walker.trailing.items) |node| try directive(walker, node, nesting);
    walker.trailing.clearRetainingCapacity();
}

/// Whether `node` is the `` `ifndef `` or the `` `endif `` of the include guard of the file.
fn is_guard(walker: *const Walker, node: Node) bool {
    const guard = walker.guard orelse return false;
    const start = node.startByte();
    return start == guard.open or start == guard.close;
}

/// Moves the count of open `` `ifdef `` over one directive that is no part of the guard. An
/// `` `endif `` with no `` `ifdef `` before it leaves the count at 0.
fn move_depth(walker: *Walker, what: tags.Directive) void {
    switch (what) {
        .ifdef, .ifndef => walker.directive_depth += 1,
        .elsif, .@"else" => {},
        .endif => walker.directive_depth -|= 1,
    }
}

/// A region that the parser did not read. Nothing in it has a score.
pub fn unparsed_region(walker: *Walker, node: Node) Allocator.Error!void {
    try walker.add_unparsed(node);
    depth_only(walker);
}

/// Walks a region that has no score. The walk keeps the count of open `` `ifdef `` right for
/// the code after the region, and does nothing else.
pub fn depth_only(walker: *Walker) void {
    var region: DirectiveWalk = .{};
    while (region.next(walker)) |node| count_depth(walker, node);
}

/// The conditional directives under the node that the cursor starts on, in file order, those
/// that the parser passed over included. The walk steps the cursor and takes no frame of the
/// stack for a level of the tree, so the depth of the tree does not limit it. It does not go
/// into a directive.
const DirectiveWalk = struct {
    /// How many levels the cursor is below the node that it started on.
    depth: u32 = 0,
    /// Whether the next step goes into the node that the cursor is on.
    descend: bool = true,

    /// The next directive, or null when none is left. The cursor is then back on the node
    /// that it started on.
    fn next(self: *DirectiveWalk, walker: *Walker) ?Node {
        while (self.step(walker)) {
            const node = walker.cursor.node();
            const found = is_directive(walker, node);
            self.descend = node.isNamed() and !found;
            if (found) return node;
        }
        assert(self.depth == 0);
        return null;
    }

    /// Moves the cursor to the next node in file order. False when no node is left.
    fn step(self: *DirectiveWalk, walker: *Walker) bool {
        if (self.descend and walker.cursor.gotoFirstChild()) {
            self.depth += 1;
            return true;
        }
        while (self.depth != 0) {
            if (walker.cursor.gotoNextSibling()) return true;
            const has_parent = walker.cursor.gotoParent();
            assert(has_parent);
            self.depth -= 1;
        }
        self.descend = false;
        return false;
    }
};

/// Whether `node` is a conditional directive. The grammar takes a directive between items and
/// between statements. One in the middle of a port list or of an expression is no node: the
/// parser passes over it and leaves its bare token in an error node. That token still opens
/// or closes a level of the file, so it is a directive here too.
fn is_directive(walker: *const Walker, node: Node) bool {
    if (!node.isNamed()) return tags.directive_by_token.has(node.kind());
    return walker.tag_of(node) == .directive;
}

fn count_depth(walker: *Walker, node: Node) void {
    const what = directive_of(node) orelse return;
    if (is_guard(walker, node)) return;
    move_depth(walker, what);
}

/// The `` `ifndef `` and the `` `endif `` of an include guard, by their offsets.
pub const Guard = struct { open: u32, close: u32 };

/// Finds the include guard of the file, when it has one, before the walk starts.
pub fn find_include_guard(walker: *Walker) Allocator.Error!void {
    assert(walker.guard == null);
    if (!may_open_with_guard(walker.source)) return;
    var all: std.ArrayList(Node) = .empty;
    try collect(walker, &all);
    walker.guard = guard_of(walker, all.items);
}

/// Whether an `` `ifndef `` is in the comments that `source` starts with, or right after
/// them. A file with an include guard always passes, and only such a file needs the walk
/// over its whole tree that looks for the guard.
fn may_open_with_guard(source: []const u8) bool {
    const code_start = source.len - skip_trivia(source).len;
    const head = source[0..@min(source.len, code_start + ifndef.len)];
    return std.mem.indexOf(u8, head, ifndef) != null;
}

/// Each conditional directive under the node that the cursor is on, in file order.
fn collect(walker: *Walker, all: *std.ArrayList(Node)) Allocator.Error!void {
    var file: DirectiveWalk = .{};
    while (file.next(walker)) |node| try all.append(walker.arena, node);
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
    assert(first.startByte() < last.startByte());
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
    return defined.len == name.len or !prefilter.is_name_byte(defined[name.len]);
}

/// `text` without the white space and the comments that it starts with.
pub fn skip_trivia(text: []const u8) []const u8 {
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

test "may_open_with_guard passes each file that starts with an ifndef" {
    try testing.expect(may_open_with_guard("`ifndef X\n`define X\n`endif\n"));
    try testing.expect(may_open_with_guard("// a\n/* b */\n  `ifndef X\n`define X\n`endif\n"));
    // A comment that never ends: the tree decides, so the text check lets the file pass.
    try testing.expect(may_open_with_guard("/* `ifndef X\n`define X\n`endif\n"));
    try testing.expect(!may_open_with_guard("module m;\n`ifndef X\n`endif\nendmodule\n"));
    try testing.expect(!may_open_with_guard("`ifdef X\n`endif\n"));
    try testing.expect(!may_open_with_guard("// only a comment"));
    try testing.expect(!may_open_with_guard(""));
}
