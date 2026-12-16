// SPDX-License-Identifier: Apache-2.0

//! Prepares source text for the parser.
//!
//! The parser does not run the Verilog preprocessor. The arguments of a macro call, as in
//! `` `ASSERT(Name_A, a |-> b) ``, are often not legal code at the place of the call, and the
//! parser then gives up on that region. `blank_macro_arguments` writes spaces over those
//! arguments. Each byte keeps its offset and each line break stays, so a line number of the
//! result is a line number of the file.
const std = @import("std");

/// The directives of the language. They are not macro calls, so the text after them stays.
const directives = std.StaticStringMap(void).initComptime(.{
    .{"define"},            .{"undef"},               .{"undefineall"},
    .{"ifdef"},             .{"ifndef"},              .{"elsif"},
    .{"else"},              .{"endif"},               .{"include"},
    .{"timescale"},         .{"default_nettype"},     .{"resetall"},
    .{"celldefine"},        .{"endcelldefine"},       .{"pragma"},
    .{"line"},              .{"begin_keywords"},      .{"end_keywords"},
    .{"unconnected_drive"}, .{"nounconnected_drive"}, .{"__FILE__"},
    .{"__LINE__"},
});

/// The directive that starts a macro definition.
const define = "define";

/// One `` `name `` in the source.
const Macro = struct {
    name: []const u8,
    /// The offset of the byte after the name.
    end: usize,
};

/// Returns a copy of `source` with spaces in place of the arguments of each macro call. The
/// caller owns the copy.
pub fn blank_macro_arguments(gpa: std.mem.Allocator, source: []const u8) std.mem.Allocator.Error![]u8 {
    const blanked = try gpa.dupe(u8, source);
    var index: usize = 0;
    while (next_macro(source, index)) |macro| {
        index = blank_call(source, blanked, macro);
    }
    return blanked;
}

/// The first back quote at or after `from` that starts a name.
fn next_macro(source: []const u8, from: usize) ?Macro {
    var index = from;
    while (std.mem.indexOfScalarPos(u8, source, index, '`')) |tick| {
        index = tick + 1;
        const length = name_length(source[index..]);
        if (length == 0) continue;
        return .{ .name = source[index..][0..length], .end = index + length };
    }
    return null;
}

/// How many bytes at the start of `text` are a name.
fn name_length(text: []const u8) usize {
    if (text.len == 0 or !is_name_start(text[0])) return 0;
    var length: usize = 1;
    while (length < text.len and is_name_byte(text[length])) length += 1;
    return length;
}

fn is_name_start(byte: u8) bool {
    return std.ascii.isAlphabetic(byte) or byte == '_';
}

/// Whether `byte` may be in a Verilog name after its first byte.
pub fn is_name_byte(byte: u8) bool {
    return std.ascii.isAlphanumeric(byte) or byte == '_' or byte == '$';
}

/// Blanks the arguments of `macro`, when it is a call. Returns the offset to search on from.
fn blank_call(source: []const u8, blanked: []u8, macro: Macro) usize {
    // The body of a definition is not a call.
    if (std.mem.eql(u8, macro.name, define)) return definition_end(source, macro.end);
    if (directives.has(macro.name)) return macro.end;
    const open = std.mem.indexOfNonePos(u8, source, macro.end, " \t") orelse return macro.end;
    if (source[open] != '(') return macro.end;
    const close = matching_parenthesis(source, open) orelse return macro.end;
    for (blanked[open + 1 .. close]) |*byte| {
        if (byte.* != '\n' and byte.* != '\r') byte.* = ' ';
    }
    return close + 1;
}

/// The offset after the definition that `from` is inside of. A line that ends with a backslash
/// continues on the next line.
fn definition_end(source: []const u8, from: usize) usize {
    var index = from;
    while (std.mem.indexOfScalarPos(u8, source, index, '\n')) |line_end| {
        index = line_end + 1;
        const line = std.mem.trimEnd(u8, source[0..line_end], "\r");
        if (!std.mem.endsWith(u8, line, "\\")) return index;
    }
    return source.len;
}

/// The offset of the `)` that closes the `(` at `open`. A parenthesis in a string literal does
/// not count.
fn matching_parenthesis(source: []const u8, open: usize) ?usize {
    var depth: usize = 0;
    var index = open;
    while (index < source.len) : (index += 1) {
        switch (source[index]) {
            '"' => index = string_end(source, index),
            '(' => depth += 1,
            ')' => {
                depth -= 1;
                if (depth == 0) return index;
            },
            else => {},
        }
    }
    return null;
}

/// The offset of the quote that closes the string literal that opens at `open`, or the last
/// offset of `source` when none closes it.
fn string_end(source: []const u8, open: usize) usize {
    var index = open + 1;
    while (index < source.len) : (index += 1) {
        if (source[index] == '"') return index;
        // A backslash takes the next byte with it.
        if (source[index] == '\\') index += 1;
    }
    return source.len - 1;
}

const testing = std.testing;

fn expect_blanked(source: []const u8, expected: []const u8) !void {
    const blanked = try blank_macro_arguments(testing.allocator, source);
    defer testing.allocator.free(blanked);
    try testing.expectEqualStrings(expected, blanked);
}

test "the arguments of a macro call become spaces" {
    try expect_blanked(
        "`ASSERT(Name_A, a |-> b)\nassign x = y;",
        "`ASSERT(               )\nassign x = y;",
    );
}

test "a line break in the arguments stays" {
    try expect_blanked("`CHECK(a,\n  b)\n", "`CHECK(  \n   )\n");
    try expect_blanked("`CHECK(a,\r\n  b)", "`CHECK(  \r\n   )");
}

test "a parenthesis in a string literal does not close the call" {
    try expect_blanked(
        "`LOG((\"x)\"), f(1))  y",
        "`LOG(            )  y",
    );
    try expect_blanked("`LOG(\"a\\\")\") z", "`LOG(      ) z");
}

test "directives and definitions stay as written" {
    const source =
        \\`define MAX(a, b) ((a) > (b) ? (a) : \
        \\                   (b))
        \\`ifdef FOO
        \\`include "x.svh"
        \\`timescale 1ns/1ps
        \\wire w = `WIDTH;
        \\
    ;
    try expect_blanked(source, source);
}

test "a macro call in a definition that goes on after a backslash stays as written" {
    const source = "`define OPEN \\\n  `CALL(\nassign x = a;\n`define CLOSE )\n";
    try expect_blanked(source, source);
}

test "a directive before a parenthesis is no macro call" {
    const source = "`ifdef FIRST\n(a && b)\n`else (c || d)\n`endif\n";
    try expect_blanked(source, source);
}

test "spaces and tabs before the parenthesis are part of the call" {
    try expect_blanked("`CHECK (a && b)\n", "`CHECK (      )\n");
    try expect_blanked("`CHECK \t(a && b)\n", "`CHECK \t(      )\n");
    // A line break ends the macro: the parenthesis on the next line opens no call.
    try expect_blanked("`WIDTH\n(a && b)\n", "`WIDTH\n(a && b)\n");
}

test "a dollar sign is part of a macro name" {
    try expect_blanked("`CHECK$ONE(a && b)\n", "`CHECK$ONE(      )\n");
}

test "a call that never closes stays as written" {
    try expect_blanked("`BROKEN(a, b", "`BROKEN(a, b");
    try expect_blanked("`BROKEN(\"a", "`BROKEN(\"a");
}

test "a back quote that starts no name is passed over" {
    try expect_blanked("x = `(1); `", "x = `(1); `");
}
