// SPDX-License-Identifier: Apache-2.0

//! How the table, `--explain` and the messages print a text that comes from a source file, from
//! a baseline or from a path. A stranger may have written it. A control character in it could
//! clear the screen of a terminal, and a line break could add a line that looks like one of the
//! report. So each character that is not seen as itself is written as its code. The JSON report
//! writes the text as it is, since JSON has escapes of its own.
const std = @import("std");
const constants = @import("constants.zig");

const Writer = std.Io.Writer;

/// `text` for the format `{f}`, with each hidden character written as its code: `\x1b` for a
/// byte and for a character of ASCII, and `\u{202e}` for another one. A text with no such
/// character is written as it is. A `\` stays one `\`, because the name of an escaped
/// identifier starts with it.
pub fn visible(text: []const u8) Visible {
    return .{ .text = text };
}

pub const Visible = struct {
    text: []const u8,

    pub fn format(self: Visible, writer: *Writer) Writer.Error!void {
        var rest = self.text;
        // The bytes at the start of `rest` that are written as they are.
        var plain: usize = 0;
        while (plain < rest.len) {
            const character = first_character(rest[plain..]);
            if (character.code_point) |code_point| {
                if (!is_hidden(code_point)) {
                    plain += character.bytes.len;
                    continue;
                }
            }
            try writer.writeAll(rest[0..plain]);
            try write_code(writer, character);
            rest = rest[plain + character.bytes.len ..];
            plain = 0;
        }
        try writer.writeAll(rest);
    }
};

const Character = struct {
    bytes: []const u8,
    /// Null for a byte that is no part of a UTF-8 character.
    code_point: ?u21,
};

/// The character that `text` starts with.
fn first_character(text: []const u8) Character {
    const invalid: Character = .{ .bytes = text[0..1], .code_point = null };
    const len = std.unicode.utf8ByteSequenceLength(text[0]) catch return invalid;
    if (len > text.len) return invalid;
    const code_point = std.unicode.utf8Decode(text[0..len]) catch return invalid;
    return .{ .bytes = text[0..len], .code_point = code_point };
}

fn is_hidden(code_point: u21) bool {
    for (constants.hidden_ranges) |range| {
        if (code_point >= range.first and code_point <= range.last) return true;
    }
    return false;
}

fn write_code(writer: *Writer, character: Character) Writer.Error!void {
    if (character.bytes.len == 1) return writer.print("\\x{x:0>2}", .{character.bytes[0]});
    try writer.print("\\u{{{x}}}", .{character.code_point.?});
}

const testing = std.testing;

test "a character that is not seen as itself is written as its code" {
    const cases = [_]struct { text: []const u8, printed: []const u8 }{
        .{ .text = "", .printed = "" },
        .{ .text = "module uart_rx", .printed = "module uart_rx" },
        .{ .text = "\\bus[3]", .printed = "\\bus[3]" },
        .{ .text = "caf\u{e9} \u{65e5}\u{672c}", .printed = "caf\u{e9} \u{65e5}\u{672c}" },
        .{ .text = "\x1b[31mred", .printed = "\\x1b[31mred" },
        .{ .text = "a\nb\r\tc\x00\x7f", .printed = "a\\x0ab\\x0d\\x09c\\x00\\x7f" },
        // U+009B starts a control sequence too, as `ESC [` does.
        .{ .text = "a\u{9b}2Jb", .printed = "a\\u{9b}2Jb" },
        // Line breaks of Unicode, and characters that turn the direction of the text.
        .{ .text = "\u{2028}\u{202e}x\u{2066}", .printed = "\\u{2028}\\u{202e}x\\u{2066}" },
        // Bytes that are no UTF-8: a lone one, and a character that is cut short.
        .{ .text = "a\xffb\x9b", .printed = "a\\xffb\\x9b" },
        .{ .text = "a\xe6\x97", .printed = "a\\xe6\\x97" },
    };
    for (cases) |case| {
        var buffer: [64]u8 = undefined;
        try testing.expectEqualStrings(case.printed, try std.fmt.bufPrint(&buffer, "{f}", .{visible(case.text)}));
    }
}
