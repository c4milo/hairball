// SPDX-License-Identifier: Apache-2.0

//! The report of `--explain`: each file, each container, each unit and each increment, in the
//! order of the file. It shows where each point of a score comes from, and marks each score
//! that is over its limit, so that an exit status of 1 has its reason on the page. The mark of
//! a unit with a waiver has the reason that the waiver gives. With a baseline, the mark says
//! what the baseline has for the score. The waivers and the lines of the baseline that do not
//! hold come last.
const std = @import("std");
const score = @import("score");
const report = @import("report.zig");

const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;

pub fn write(writer: *Writer, arena: Allocator, files: []const score.FileScore, options: report.Options) report.Error!void {
    for (files) |*file| try write_file(writer, arena, file, options);
    try report.write_stale(writer, arena, files, options);
}

fn write_file(writer: *Writer, arena: Allocator, file: *const score.FileScore, options: report.Options) report.Error!void {
    try writer.print("{f}  score {d}\n", .{ report.visible(file.path), file.score });
    for (file.unparsed) |range| {
        try writer.print("  not parsed: lines {d} to {d}\n", .{ range.first, range.last });
    }
    for (file.containers) |*container| {
        if (container.score == 0 and !options.all) continue;
        try writer.print("  {s}  line {d}  score {d}", .{
            try report.container_label(arena, container), container.line, container.score,
        });
        const allowance = report.container_allowance(container, options);
        try write_limit_mark(writer, container.score, options.container_limit, allowance, options);
        for (container.units) |*unit| try write_unit(writer, arena, unit, container, options);
    }
    try writer.writeByte('\n');
}

fn write_unit(
    writer: *Writer,
    arena: Allocator,
    unit: *const score.Unit,
    container: *const score.Container,
    options: report.Options,
) report.Error!void {
    if (unit.score == 0 and !options.all) return;
    try writer.print("    {s}  line {d}  score {d}", .{
        try report.unit_label(arena, unit, container), unit.line, unit.score,
    });
    if (unit.waiver != null and report.is_over(unit.score, options.unit_limit)) {
        const waiver = unit.waiver.?;
        try writer.print("  (over the limit of {d}, the waiver on line {d} allows {d}: {f})\n", .{
            options.unit_limit.?, waiver.line, waiver.max, report.visible(waiver.reason),
        });
    } else try write_limit_mark(writer, unit.score, options.unit_limit, report.unit_allowance(unit, options), options);
    for (unit.increments) |increment| try write_increment(writer, increment);
}

/// Ends the line of a score, with a mark when the score is over `limit`. With a baseline,
/// the mark says whether the baseline has that score for it, another score, or no line.
fn write_limit_mark(writer: *Writer, value: u32, limit: ?u32, allowance: ?u32, options: report.Options) Writer.Error!void {
    if (!report.is_over(value, limit)) return writer.writeByte('\n');
    try writer.print("  (over the limit of {d}", .{limit.?});
    if (options.baseline == null) return writer.writeAll(")\n");
    const allowed = allowance orelse return writer.writeAll(", not in the baseline)\n");
    if (allowed == value) return writer.writeAll(", in the baseline)\n");
    try writer.print(", the baseline records {d})\n", .{allowed});
}

fn write_increment(writer: *Writer, increment: score.Increment) Writer.Error!void {
    try writer.print("      line {d}  +{d}  {s}", .{ increment.line, increment.cost, increment.what });
    if (increment.nesting != 0) try writer.print("  (nesting {d})", .{increment.nesting});
    try writer.writeByte('\n');
}
