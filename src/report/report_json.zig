// SPDX-License-Identifier: Apache-2.0

//! The report of `--json`. The structs in this file are the format: each field is one key.
//! A change to them is a change to what other tools read, so the golden tests hold it. An
//! optional with no value is a member with `null`.
const std = @import("std");
const score = @import("score");
const baseline = @import("baseline");
const report = @import("report.zig");
const encode = @import("report_encode.zig");

const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;
const utf8 = encode.utf8;

pub const Error = encode.Error;

const Root = struct {
    tool: []const u8,
    version: []const u8,
    limits: Limits,
    summary: report.Summary,
    /// Null when the run has no baseline.
    baseline: ?Baseline,
    files: []const File,
};

const Baseline = struct {
    /// The path of the baseline file, as it was given.
    path: []const u8,
    /// The lines of the file that do not hold as they are.
    stale: []const Stale,
};

const Stale = struct {
    /// The line of the baseline file. The first line is 1.
    line: u32,
    /// The path of the source file as the baseline has it: from the folder of the baseline.
    path: []const u8,
    container_kind: score.ContainerKind,
    container_name: []const u8,
    /// The kind of the unit, or `total` for the total of the container.
    kind: []const u8,
    name: []const u8,
    /// The score that the line records.
    recorded: u32,
    /// The score of the unit now, when it is still over the limit. Null when nothing over
    /// the limit is left for the line.
    score: ?u32,
    /// Whether nothing is left for the line since the unit now has a waiver.
    has_waiver: bool,
};

const Limits = struct {
    unit: ?u32,
    module: ?u32,
};

const File = struct {
    path: []const u8,
    score: u32,
    unparsed: []const score.LineRange,
    /// The comments that start like a waiver and are the waiver of no unit.
    waiver_faults: []const score.WaiverFault,
    containers: []const Container,
};

const Container = struct {
    kind: score.ContainerKind,
    name: []const u8,
    line: u32,
    score: u32,
    max_unit: u32,
    over_limit: bool,
    /// Whether the baseline covers a total that is over the limit.
    in_baseline: bool,
    units: []const Unit,
};

const Unit = struct {
    kind: score.UnitKind,
    name: []const u8,
    line: u32,
    score: u32,
    over_limit: bool,
    /// Whether the baseline covers a score that is over the limit.
    in_baseline: bool,
    /// Whether the waiver covers a score that is over the limit.
    waived: bool,
    /// The comment above the unit that accepts its score. Null when it has none.
    waiver: ?score.Waiver,
    increments: []const score.Increment,
};

pub fn write(
    writer: *Writer,
    arena: Allocator,
    files: []const score.FileScore,
    options: report.Options,
    version: []const u8,
) Error!void {
    const views = try arena.alloc(File, files.len);
    for (files, views) |*file, *view| view.* = try file_view(arena, file, options);
    const root: Root = .{
        .tool = report.constants.tool_name,
        .version = try utf8(arena, version),
        .limits = .{ .unit = options.unit_limit, .module = options.container_limit },
        .summary = report.summarize(files, options),
        .baseline = if (options.baseline) |comparison| try baseline_view(arena, comparison) else null,
        .files = views,
    };
    // A line for each member and each element, two blanks a level.
    try encode.write(Root, writer, arena, &root, .{ .framing = .text, .whitespace = .indent_2, .null_members = .written });
}

fn baseline_view(arena: Allocator, comparison: *const baseline.Comparison) Allocator.Error!Baseline {
    const stale = try arena.alloc(Stale, comparison.stale.len);
    for (comparison.stale, stale) |*from, *view| {
        view.* = .{
            .line = from.entry.line,
            .path = try utf8(arena, from.entry.path),
            .container_kind = from.entry.container_kind,
            .container_name = try utf8(arena, from.entry.container_name),
            .kind = from.entry.kind_label(),
            .name = try utf8(arena, from.entry.unit_name),
            .recorded = from.entry.score,
            .score = if (from.now) |*now| now.entry.score else null,
            .has_waiver = from.has_waiver,
        };
    }
    return .{ .path = try utf8(arena, comparison.file), .stale = stale };
}

fn file_view(arena: Allocator, file: *const score.FileScore, options: report.Options) Allocator.Error!File {
    const containers = try arena.alloc(Container, file.containers.len);
    for (file.containers, containers) |*container, *view| {
        view.* = try container_view(arena, container, options);
    }
    return .{
        .path = try utf8(arena, file.path),
        .score = file.score,
        .unparsed = file.unparsed,
        .waiver_faults = file.waiver_faults,
        .containers = containers,
    };
}

fn waiver_view(arena: Allocator, given: ?score.Waiver) Allocator.Error!?score.Waiver {
    const waiver = given orelse return null;
    return .{ .line = waiver.line, .max = waiver.max, .reason = try utf8(arena, waiver.reason) };
}

fn container_view(arena: Allocator, container: *const score.Container, options: report.Options) Allocator.Error!Container {
    const units = try arena.alloc(Unit, container.units.len);
    for (container.units, units) |*unit, *view| {
        view.* = .{
            .kind = unit.kind,
            .name = try utf8(arena, unit.name),
            .line = unit.line,
            .score = unit.score,
            .over_limit = report.is_over(unit.score, options.unit_limit),
            .in_baseline = report.is_covered(unit.score, report.unit_allowance(unit, options)),
            .waived = report.is_over(unit.score, options.unit_limit) and report.is_waived(unit),
            .waiver = try waiver_view(arena, unit.waiver),
            .increments = unit.increments,
        };
    }
    return .{
        .kind = container.kind,
        .name = try utf8(arena, container.name),
        .line = container.line,
        .score = container.score,
        .max_unit = container.max_unit,
        .over_limit = report.is_over(container.score, options.container_limit),
        .in_baseline = report.is_covered(container.score, report.container_allowance(container, options)),
        .units = units,
    };
}
