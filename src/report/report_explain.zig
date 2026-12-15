// SPDX-License-Identifier: Apache-2.0

//! The report of `--explain`: each file, each container, each unit and each increment, in the
//! order of the file. It shows where each point of a score comes from.
const std = @import("std");
const score = @import("score");
const report = @import("report.zig");

const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;

pub fn write(writer: *Writer, arena: Allocator, files: []const score.FileScore, options: report.Options) report.Error!void {
    for (files) |*file| try write_file(writer, arena, file, options);
}

fn write_file(writer: *Writer, arena: Allocator, file: *const score.FileScore, options: report.Options) report.Error!void {
    try writer.print("{s}  score {d}\n", .{ file.path, file.score });
    for (file.unparsed) |range| {
        try writer.print("  not parsed: lines {d} to {d}\n", .{ range.first, range.last });
    }
    for (file.containers) |*container| {
        if (container.score == 0 and !options.all) continue;
        try writer.print("  {s}  line {d}  score {d}\n", .{
            try report.container_label(arena, container), container.line, container.score,
        });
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
    try writer.print("    {s}  line {d}  score {d}\n", .{
        try report.unit_label(arena, unit, container), unit.line, unit.score,
    });
    for (unit.increments) |increment| try write_increment(writer, increment);
}

fn write_increment(writer: *Writer, increment: score.Increment) Writer.Error!void {
    try writer.print("      line {d}  +{d}  {s}", .{ increment.line, increment.cost, increment.what });
    if (increment.nesting != 0) try writer.print("  (nesting {d})", .{increment.nesting});
    try writer.writeByte('\n');
}
