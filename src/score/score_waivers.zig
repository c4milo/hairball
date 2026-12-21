// SPDX-License-Identifier: Apache-2.0

//! Waivers: comments that accept the score of one unit, up to a number and for a reason.
//!
//!     // hairball: allow 45, the states follow the table in the protocol spec
//!     always_ff @(posedge clk) begin
//!
//! A waiver stands on a line of its own and covers the unit that the next line of code
//! starts. It changes no score. The reports decide what it means for a limit.
//!
//! The mark is looked up in the text, and the tree then says whether it is in a comment. A
//! file with no waiver takes one search of its text and no walk.
const std = @import("std");
const tree_sitter = @import("tree-sitter");
const score = @import("score.zig");
const constants = @import("constants.zig");
const directives = @import("score_directives.zig");
const walk = @import("score_walker.zig");

const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Node = tree_sitter.Node;
const Walker = walk.Walker;

/// What a comment may have before the mark: the characters that open it, and white space.
const comment_lead = "/*! \t\r\n";
const white_space = " \t\r\n";

/// How an attribute starts and ends, as in `(* keep *) always_comb`.
const attribute_open = "(*";
const attribute_close = "*)";
/// Every signal, as in `@(*)`. It starts like an attribute and is none.
const every_signal = "(*)";

/// A waiver, and the lines that the unit it covers may start on: from the first line of code
/// after the comment to the line that the attributes there end before.
const Found = struct {
    waiver: score.Waiver,
    first_line: u32,
    last_line: u32,
    taken: bool = false,
};

/// What the text of a waiver says after the mark.
const Terms = struct { max: u32, reason: []const u8 };

/// The waivers of one file.
pub const Waivers = struct {
    arena: Allocator,
    found: std.ArrayList(Found) = .empty,
    faults: std.ArrayList(score.WaiverFault) = .empty,

    /// Reads the waivers of the file that `walker` walked. `root` is the root of its tree.
    pub fn read(walker: *Walker, root: Node) Allocator.Error!Waivers {
        var waivers: Waivers = .{ .arena = walker.arena };
        var at: usize = 0;
        while (std.mem.indexOfPos(u8, walker.source, at, constants.waiver_mark)) |start| {
            at = start + constants.waiver_mark.len;
            const comment = comment_at(walker, root, start) orelse continue;
            try waivers.add(walker, comment, at);
        }
        return waivers;
    }

    /// Takes the waiver for a unit that starts on `line`. Each waiver is taken once.
    pub fn take(waivers: *Waivers, line: u32) ?score.Waiver {
        for (waivers.found.items) |*found| {
            if (found.taken or line < found.first_line or line > found.last_line) continue;
            found.taken = true;
            return found.waiver;
        }
        return null;
    }

    /// The comments that are no waiver of a unit, in the order of the file. Each unit took
    /// its waiver before, so one that is left covers no unit.
    pub fn finish(waivers: *Waivers) Allocator.Error![]const score.WaiverFault {
        for (waivers.found.items) |*found| {
            if (!found.taken) try waivers.fault(found.waiver.line, .no_unit);
        }
        std.mem.sort(score.WaiverFault, waivers.faults.items, {}, fault_before);
        return waivers.faults.items;
    }

    fn fault(waivers: *Waivers, line: u32, cause: score.WaiverFault.Cause) Allocator.Error!void {
        try waivers.faults.append(waivers.arena, .{ .line = line, .cause = cause });
    }

    /// Adds the waiver in `comment`, whose text after the mark starts at `text_start`.
    fn add(waivers: *Waivers, walker: *Walker, comment: Node, text_start: usize) Allocator.Error!void {
        const line = walk.line_of(comment);
        if (!is_alone(walker.source, comment)) return waivers.fault(line, .not_alone);
        const terms = read_terms(comment_text(walker, comment, text_start)) catch |cause| switch (cause) {
            error.Unreadable => return waivers.fault(line, .unreadable),
            error.NoReason => return waivers.fault(line, .no_reason),
        };
        const lines = code_lines(walker.source, comment);
        // The waivers are in the order of the file, so one for the same code is the last.
        if (waivers.found.getLastOrNull()) |before| {
            if (before.first_line == lines.first) return waivers.fault(line, .repeated);
        }
        try waivers.found.append(waivers.arena, .{
            .waiver = .{ .line = line, .max = terms.max, .reason = try walker.single_spaced(terms.reason) },
            .first_line = lines.first,
            .last_line = lines.last,
        });
    }
};

fn fault_before(_: void, left: score.WaiverFault, right: score.WaiverFault) bool {
    return left.line < right.line;
}

/// The comment that starts with the mark at `mark_start`. Null when the mark is in a string or
/// in the middle of a comment.
fn comment_at(walker: *const Walker, root: Node, mark_start: usize) ?Node {
    const mark_end = mark_start + constants.waiver_mark.len;
    const node = root.descendantForByteRange(@intCast(mark_start), @intCast(mark_end)) orelse return null;
    if (walker.tag_of(node) != .comment) return null;
    const lead = walker.source[node.startByte()..mark_start];
    return if (std.mem.trim(u8, lead, comment_lead).len == 0) node else null;
}

/// The text of `comment` from `text_start`, without the end of a block comment.
fn comment_text(walker: *const Walker, comment: Node, text_start: usize) []const u8 {
    const text = walker.source[text_start..comment.endByte()];
    const is_block = std.mem.startsWith(u8, walker.text(comment), "/*");
    const inner = if (is_block and std.mem.endsWith(u8, text, "*/")) text[0 .. text.len - "*/".len] else text;
    return std.mem.trim(u8, inner, white_space);
}

/// Whether the lines of `comment` hold nothing else.
fn is_alone(source: []const u8, comment: Node) bool {
    const before = source[0..comment.startByte()];
    const after = source[comment.endByte()..];
    const line_start = if (std.mem.lastIndexOfScalar(u8, before, '\n')) |end| end + 1 else 0;
    const line_end = std.mem.indexOfScalar(u8, after, '\n') orelse after.len;
    return std.mem.trim(u8, before[line_start..], white_space).len == 0 and
        std.mem.trim(u8, after[0..line_end], white_space).len == 0;
}

/// Reads `allow 45, the reason`.
fn read_terms(text: []const u8) error{ Unreadable, NoReason }!Terms {
    if (!std.mem.startsWith(u8, text, constants.waiver_verb)) return error.Unreadable;
    const after_verb = text[constants.waiver_verb.len..];
    const number_on = std.mem.trimStart(u8, after_verb, white_space);
    if (number_on.len == after_verb.len) return error.Unreadable;

    const digits = std.mem.indexOfNone(u8, number_on, "0123456789") orelse number_on.len;
    const max = std.fmt.parseInt(u32, number_on[0..digits], constants.decimal) catch return error.Unreadable;
    const rest = std.mem.trimStart(u8, number_on[digits..], white_space);
    if (rest.len == 0) return error.NoReason;
    if (rest[0] != ',') return error.Unreadable;
    const reason = std.mem.trim(u8, rest[1..], white_space);
    if (!has_word(reason)) return error.NoReason;
    return .{ .max = max, .reason = reason };
}

/// Whether `text` has a letter or a digit, of any script.
fn has_word(text: []const u8) bool {
    for (text) |byte| {
        if (std.ascii.isAlphanumeric(byte) or !std.ascii.isAscii(byte)) return true;
    }
    return false;
}

/// The line of the first code after `comment`, and the line of the first code after the
/// attributes that come there.
fn code_lines(source: []const u8, comment: Node) struct { first: u32, last: u32 } {
    const after = source[comment.endByte()..];
    const end_line = comment.endPoint().row + 1;
    var rest = directives.skip_trivia(after);
    const first = end_line + line_breaks(after[0 .. after.len - rest.len]);
    while (std.mem.startsWith(u8, rest, attribute_open) and !std.mem.startsWith(u8, rest, every_signal)) {
        const close = std.mem.indexOf(u8, rest, attribute_close) orelse break;
        rest = directives.skip_trivia(rest[close + attribute_close.len ..]);
    }
    const last = end_line + line_breaks(after[0 .. after.len - rest.len]);
    assert(first <= last);
    return .{ .first = first, .last = last };
}

fn line_breaks(text: []const u8) u32 {
    return @intCast(std.mem.count(u8, text, "\n"));
}

const testing = std.testing;

test "read_terms takes a number, a comma and a reason" {
    const terms = try read_terms("allow 45, the states follow the table, see page 3");
    try testing.expectEqual(@as(u32, 45), terms.max);
    try testing.expectEqualStrings("the states follow the table, see page 3", terms.reason);
    try testing.expectEqualStrings("\u{e9}", (try read_terms("allow\t0 ,\u{e9}")).reason);
}

test "read_terms refuses what is not a whole waiver" {
    for ([_][]const u8{
        "", "allow", "allow all, x", "allow45, x", "allow -1, x", "allow 4294967296, x", "allow 45 x", "Allow 45, x", "deny 45, x",
    }) |text| try testing.expectError(error.Unreadable, read_terms(text));
    for ([_][]const u8{ "allow 45", "allow 45,", "allow 45, ...", "allow 45,  \t" }) |text| {
        try testing.expectError(error.NoReason, read_terms(text));
    }
}
