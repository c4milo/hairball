// SPDX-License-Identifier: Apache-2.0

//! The default report: the units ranked by score, then the containers ranked by total, then
//! one line for each score over a limit, then the totals.
const std = @import("std");
const score = @import("score");
const report = @import("report.zig");

const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;

/// One line of the table of units.
const UnitRow = struct {
    score: u32,
    unit: []const u8,
    container: []const u8,
    path: []const u8,
    line: u32,
};

/// One line of the table of containers.
const ContainerRow = struct {
    score: u32,
    units: usize,
    max_unit: u32,
    container: []const u8,
    path: []const u8,
    line: u32,
};

/// The blank columns between two columns of a table.
const gap = "  ";

pub fn write(writer: *Writer, arena: Allocator, files: []const score.FileScore, options: report.Options) report.Error!void {
    const summary = report.summarize(files, options);
    const unit_rows = try collect_units(arena, files, options);
    const container_rows = try collect_containers(arena, files, options);
    try write_units(writer, unit_rows);
    try write_containers(writer, container_rows);
    try write_findings(writer, arena, files, options);
    try report.write_stale(writer, arena, options);
    // A blank line parts the findings from the totals.
    if (summary.findings() != 0) try writer.writeByte('\n');
    try write_summary(writer, summary, options);
}

fn collect_units(arena: Allocator, files: []const score.FileScore, options: report.Options) Allocator.Error![]const UnitRow {
    var rows: std.ArrayList(UnitRow) = .empty;
    for (files) |*file| {
        for (file.containers) |*container| try add_unit_rows(arena, &rows, file, container, options);
    }
    std.mem.sort(UnitRow, rows.items, {}, unit_row_before);
    const top = options.top orelse return rows.items;
    return rows.items[0..@min(rows.items.len, top)];
}

fn add_unit_rows(
    arena: Allocator,
    rows: *std.ArrayList(UnitRow),
    file: *const score.FileScore,
    container: *const score.Container,
    options: report.Options,
) Allocator.Error!void {
    const container_label = try report.container_label(arena, container);
    for (container.units) |*unit| {
        if (unit.score == 0 and !options.all) continue;
        try rows.append(arena, .{
            .score = unit.score,
            .unit = try report.unit_label(arena, unit, container),
            .container = container_label,
            .path = file.path,
            .line = unit.line,
        });
    }
}

fn collect_containers(arena: Allocator, files: []const score.FileScore, options: report.Options) Allocator.Error![]const ContainerRow {
    var rows: std.ArrayList(ContainerRow) = .empty;
    for (files) |*file| {
        for (file.containers) |*container| {
            if (container.score == 0 and !options.all) continue;
            try rows.append(arena, .{
                .score = container.score,
                .units = container.units.len,
                .max_unit = container.max_unit,
                .container = try report.container_label(arena, container),
                .path = file.path,
                .line = container.line,
            });
        }
    }
    std.mem.sort(ContainerRow, rows.items, {}, container_row_before);
    return rows.items;
}

/// The highest score first, then the order of the files and of the lines.
fn unit_row_before(_: void, left: UnitRow, right: UnitRow) bool {
    if (left.score != right.score) return left.score > right.score;
    return location_before(left.path, left.line, right.path, right.line);
}

fn container_row_before(_: void, left: ContainerRow, right: ContainerRow) bool {
    if (left.score != right.score) return left.score > right.score;
    return location_before(left.path, left.line, right.path, right.line);
}

fn location_before(left_path: []const u8, left_line: u32, right_path: []const u8, right_line: u32) bool {
    return switch (std.mem.order(u8, left_path, right_path)) {
        .lt => true,
        .gt => false,
        .eq => left_line < right_line,
    };
}

fn write_units(writer: *Writer, rows: []const UnitRow) Writer.Error!void {
    if (rows.len == 0) return;
    var unit_width: usize = "UNIT".len;
    var container_width: usize = "CONTAINER".len;
    for (rows) |row| {
        unit_width = @max(unit_width, row.unit.len);
        container_width = @max(container_width, row.container.len);
    }
    try writer.print("SCORE" ++ gap ++ "{[unit]s:<[unit_width]}" ++ gap ++ "{[container]s:<[container_width]}" ++ gap ++ "LOCATION\n", .{
        .unit = "UNIT",
        .unit_width = unit_width,
        .container = "CONTAINER",
        .container_width = container_width,
    });
    for (rows) |row| {
        try writer.print("{[score]d:>5}" ++ gap ++ "{[unit]s:<[unit_width]}" ++ gap ++ "{[container]s:<[container_width]}" ++ gap ++ "{[path]s}:{[line]d}\n", .{
            .score = row.score,
            .unit = row.unit,
            .unit_width = unit_width,
            .container = row.container,
            .container_width = container_width,
            .path = row.path,
            .line = row.line,
        });
    }
    try writer.writeByte('\n');
}

fn write_containers(writer: *Writer, rows: []const ContainerRow) Writer.Error!void {
    if (rows.len == 0) return;
    var container_width: usize = "CONTAINER".len;
    for (rows) |row| container_width = @max(container_width, row.container.len);
    try writer.print("TOTAL" ++ gap ++ "UNITS" ++ gap ++ "  MAX" ++ gap ++ "{[container]s:<[container_width]}" ++ gap ++ "LOCATION\n", .{
        .container = "CONTAINER",
        .container_width = container_width,
    });
    for (rows) |row| {
        try writer.print("{[score]d:>5}" ++ gap ++ "{[units]d:>5}" ++ gap ++ "{[max_unit]d:>5}" ++ gap ++ "{[container]s:<[container_width]}" ++ gap ++ "{[path]s}:{[line]d}\n", .{
            .score = row.score,
            .units = row.units,
            .max_unit = row.max_unit,
            .container = row.container,
            .container_width = container_width,
            .path = row.path,
            .line = row.line,
        });
    }
    try writer.writeByte('\n');
}

/// One line for each unit and each container over its limit that no baseline covers, in the
/// form that a compiler prints an error in, so that an editor can go to the line.
fn write_findings(writer: *Writer, arena: Allocator, files: []const score.FileScore, options: report.Options) report.Error!void {
    for (files) |*file| {
        for (file.containers) |*container| {
            try write_container_findings(writer, arena, file, container, options);
        }
    }
}

fn write_container_findings(
    writer: *Writer,
    arena: Allocator,
    file: *const score.FileScore,
    container: *const score.Container,
    options: report.Options,
) report.Error!void {
    const container_label = try report.container_label(arena, container);
    const container_allowance = report.container_allowance(container, options);
    const container_over = report.is_over(container.score, options.container_limit);
    if (container_over and !report.is_covered(container.score, container_allowance)) {
        try writer.print("{s}:{d}: error: [module-score] {s} scored {d} (max {d}", .{
            file.path, container.line, container_label, container.score, options.container_limit.?,
        });
        try write_allowance(writer, container_allowance, options);
    }
    for (container.units) |*unit| {
        if (!report.is_over(unit.score, options.unit_limit)) continue;
        const allowance = report.unit_allowance(unit, options);
        if (report.is_covered(unit.score, allowance)) continue;
        try writer.print("{s}:{d}: error: [unit-score] {s} in {s} scored {d} (max {d}", .{
            file.path, unit.line, try report.unit_label(arena, unit, container), container_label, unit.score, options.unit_limit.?,
        });
        try write_allowance(writer, allowance, options);
    }
}

/// Ends the line of a finding. With a baseline, the line says what the baseline has for the
/// score: a lower score, or no line.
fn write_allowance(writer: *Writer, allowance: ?u32, options: report.Options) Writer.Error!void {
    if (options.baseline == null) return writer.writeAll(")\n");
    const allowed = allowance orelse return writer.writeAll(", not in the baseline)\n");
    try writer.print(", the baseline records {d})\n", .{allowed});
}

fn write_summary(writer: *Writer, summary: report.Summary, options: report.Options) Writer.Error!void {
    try writer.print("{d} files, {d} containers, {d} units, score {d}, highest unit {d}\n", .{
        summary.files, summary.containers, summary.units, summary.score, summary.max_unit,
    });
    if (summary.unparsed_files != 0) {
        try writer.print("{d} files hold regions that were not parsed; --explain lists the lines\n", .{summary.unparsed_files});
    }
    if (options.unit_limit) |limit| {
        try writer.print("{d} units over the limit of {d}", .{ summary.units_over_limit, limit });
        try write_covered(writer, summary.units_in_baseline, options);
    }
    if (options.container_limit) |limit| {
        try writer.print("{d} containers over the limit of {d}", .{ summary.containers_over_limit, limit });
        try write_covered(writer, summary.containers_in_baseline, options);
    }
    if (summary.baseline_stale != 0) {
        try writer.print("{d} lines of the baseline are out of date; --write-baseline writes it again\n", .{summary.baseline_stale});
    }
}

/// Ends a line of the totals. With a baseline, the line says how many of the scores over the
/// limit the baseline covers.
fn write_covered(writer: *Writer, covered: u32, options: report.Options) Writer.Error!void {
    if (options.baseline != null) try writer.print(", {d} of them in the baseline", .{covered});
    try writer.writeByte('\n');
}
