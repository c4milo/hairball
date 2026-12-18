// SPDX-License-Identifier: Apache-2.0

//! Reads and writes the baseline file. constants.zig holds its first line and what parts
//! the fields of a line.
const std = @import("std");
const score = @import("score");
const baseline = @import("baseline.zig");
const constants = @import("constants.zig");

const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;
const Entry = baseline.Entry;

/// What is wrong with a line of the file.
pub const LineError = error{
    /// The first line is not `constants.header`.
    MissingHeader,
    /// The line has more or fewer fields than score, kind, name, container and path.
    FieldCount,
    /// The score is no whole number.
    BadScore,
    /// The kind is no kind of unit and is not `constants.total_label`.
    UnknownKind,
    /// The container does not start with a kind of container.
    UnknownContainer,
    EmptyPath,
};

pub const Parsed = union(enum) {
    /// The lines of the file, in the order of `baseline.entry_before`.
    entries: []const Entry,
    failure: Failure,
};

pub const Failure = struct {
    /// The line of the file that is wrong. The first line is 1.
    line: u32,
    cause: LineError,
};

/// One field of a line.
const tab: []const u8 = &.{constants.field_separator};

/// Reads the text of a baseline file. The entries are in `arena`, and their names and paths
/// are parts of `text`.
pub fn parse(arena: Allocator, text: []const u8) Allocator.Error!Parsed {
    assert(text.len <= constants.file_len_max);
    var entries: std.ArrayList(Entry) = .empty;
    var lines = std.mem.splitScalar(u8, text, '\n');
    var number: u32 = 0;
    while (lines.next()) |raw| {
        number += 1;
        const line = std.mem.trimEnd(u8, raw, "\r");
        if (number == 1) {
            if (std.mem.eql(u8, line, constants.header)) continue;
            return .{ .failure = .{ .line = number, .cause = error.MissingHeader } };
        }
        if (line.len == 0 or line[0] == constants.comment_mark) continue;
        var entry = parse_line(line) catch |cause| {
            return .{ .failure = .{ .line = number, .cause = cause } };
        };
        entry.line = number;
        try entries.append(arena, entry);
    }
    std.mem.sort(Entry, entries.items, {}, baseline.entry_before);
    return .{ .entries = entries.items };
}

fn parse_line(line: []const u8) LineError!Entry {
    var fields = std.mem.splitScalar(u8, line, constants.field_separator);
    const score_text = fields.next() orelse return error.FieldCount;
    const kind_text = fields.next() orelse return error.FieldCount;
    const name_text = fields.next() orelse return error.FieldCount;
    const container_text = fields.next() orelse return error.FieldCount;
    const path = fields.next() orelse return error.FieldCount;
    if (fields.next() != null) return error.FieldCount;
    if (path.len == 0) return error.EmptyPath;

    const container_kind_text, const container_name = std.mem.cutScalar(u8, container_text, ' ') orelse .{ container_text, "" };
    return .{
        .path = path,
        .container_kind = std.meta.stringToEnum(score.ContainerKind, container_kind_text) orelse return error.UnknownContainer,
        .container_name = container_name,
        .unit_kind = try parse_kind(kind_text),
        .unit_name = if (std.mem.eql(u8, name_text, constants.no_name)) "" else name_text,
        .score = std.fmt.parseInt(u32, score_text, constants.decimal) catch return error.BadScore,
    };
}

/// The kind of a unit. Null for the total of a container.
fn parse_kind(text: []const u8) LineError!?score.UnitKind {
    if (std.mem.eql(u8, text, constants.total_label)) return null;
    return std.meta.stringToEnum(score.UnitKind, text) orelse error.UnknownKind;
}

/// Whether `text` can be a field of a line: it parts no field and ends no line.
pub fn is_field(text: []const u8) bool {
    return text.len != 0 and std.mem.indexOfAny(u8, text, tab ++ "\r\n") == null;
}

/// Writes the file for `entries`, which are in the order of `baseline.entry_before`. Each
/// path and each name that is not empty passes `is_field`.
pub fn write(writer: *Writer, entries: []const Entry) Writer.Error!void {
    assert(std.sort.isSorted(Entry, entries, {}, baseline.entry_before));
    try writer.writeAll(constants.header ++ "\n" ++ constants.header_note);
    for (entries) |*entry| {
        assert(is_field(entry.path));
        assert(entry.unit_name.len == 0 or is_field(entry.unit_name));
        assert(entry.container_name.len == 0 or is_field(entry.container_name));
        try writer.print("{d}" ++ tab ++ "{s}" ++ tab ++ "{s}" ++ tab ++ "{s}", .{
            entry.score,
            entry.kind_label(),
            if (entry.unit_name.len == 0) constants.no_name else entry.unit_name,
            @tagName(entry.container_kind),
        });
        if (entry.container_name.len != 0) try writer.print(" {s}", .{entry.container_name});
        try writer.print(tab ++ "{s}\n", .{entry.path});
    }
}
