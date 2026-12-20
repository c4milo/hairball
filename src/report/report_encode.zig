// SPDX-License-Identifier: Apache-2.0

//! What the JSON report and the SARIF report share: the JSON encoder of stdx, which writes a
//! value a chunk at a time, and the repair of a string that is not UTF-8, which a JSON string
//! has to be.
const std = @import("std");
const stdx = @import("stdx");
const report = @import("report.zig");
const constants = @import("constants.zig");

const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;
const json = stdx.encoding.json;

pub const Error = report.Error || error{
    /// The report takes more than `constants.report_len_max` bytes.
    ReportTooLarge,
};

/// How the encoder writes a value: with or without blanks, and with or without a member for
/// an optional that has no value.
pub const Options = json.ValueEncoderOptions;

/// Writes `value` as one JSON text, and a line feed after it. Each string of `value` is
/// UTF-8 (`utf8`).
pub fn write(comptime T: type, writer: *Writer, arena: Allocator, value: *const T, options: Options) Error!void {
    const chunk = try arena.alloc(u8, constants.encode_chunk_len);
    try encode(T, writer, value, options, chunk, constants.report_len_max / constants.encode_chunk_len);
    try writer.writeByte('\n');
}

/// Writes `value` as one JSON text, a `chunk` at a time. A text of more than `chunks_max`
/// chunks is `error.ReportTooLarge`.
fn encode(
    comptime T: type,
    writer: *Writer,
    value: *const T,
    options: Options,
    chunk: []u8,
    chunks_max: usize,
) (Writer.Error || error{ReportTooLarge})!void {
    var state: json.ValueEncoder(T) = undefined;
    state.init(options, stdx.platform.CpuFeatures.detect());
    for (0..chunks_max) |_| {
        const progress = state.encode(value, chunk) catch |cause| switch (cause) {
            // Each string of the value is UTF-8 (`utf8`), no field holds the text of a number,
            // and the type sets the depth.
            error.InvalidUtf8, error.InvalidNumber, error.DepthTooLarge => unreachable,
        };
        try writer.writeAll(chunk[0..progress.written]);
        if (progress.status == .done) return;
        // A call that ends for want of room wrote into the room that it had.
        assert(progress.written != 0);
    }
    return error.ReportTooLarge;
}

/// `bytes` as UTF-8, which a JSON string has to be: `bytes` itself when it is UTF-8, and else
/// a copy with U+FFFD in the place of each part that is not.
pub fn utf8(arena: Allocator, bytes: []const u8) Allocator.Error![]const u8 {
    if (std.unicode.utf8ValidateSlice(bytes)) return bytes;
    return std.fmt.allocPrint(arena, "{f}", .{std.unicode.fmtUtf8(bytes)});
}

const testing = std.testing;

test "a string that is not UTF-8 gets U+FFFD where it is not" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const plain = "always_ff p_main";
    try testing.expectEqual(@as([*]const u8, plain), (try utf8(arena, plain)).ptr);
    try testing.expectEqualStrings("caf\u{e9}", try utf8(arena, "caf\u{e9}"));
    try testing.expectEqualStrings("a\u{fffd}b", try utf8(arena, "a\xffb"));
}

const Sample = struct {
    name: []const u8,
    line: ?u32,
    scores: []const u32,
};

test "a value is written in each form, a chunk at a time, and no further than the limit" {
    const sample: Sample = .{ .name = "uart_rx", .line = null, .scores = &.{ 45, 3 } };
    const cases = [_]struct { options: Options, text: []const u8 }{
        .{
            .options = .{ .framing = .text, .whitespace = .minified, .null_members = .written },
            .text = "{\"name\":\"uart_rx\",\"line\":null,\"scores\":[45,3]}",
        },
        .{
            .options = .{ .framing = .text, .whitespace = .minified, .null_members = .omitted },
            .text = "{\"name\":\"uart_rx\",\"scores\":[45,3]}",
        },
        .{
            .options = .{ .framing = .text, .whitespace = .indent_2, .null_members = .written },
            .text =
            \\{
            \\  "name": "uart_rx",
            \\  "line": null,
            \\  "scores": [
            \\    45,
            \\    3
            \\  ]
            \\}
            ,
        },
    };
    var chunk: [16]u8 = undefined;
    for (cases) |case| {
        var whole: Writer.Allocating = .init(testing.allocator);
        defer whole.deinit();
        try encode(Sample, &whole.writer, &sample, case.options, &chunk, case.text.len);
        try testing.expectEqualStrings(case.text, whole.written());

        var cut: Writer.Allocating = .init(testing.allocator);
        defer cut.deinit();
        try testing.expectError(error.ReportTooLarge, encode(Sample, &cut.writer, &sample, case.options, &chunk, 2));
    }
}
