// SPDX-License-Identifier: Apache-2.0

//! The report of `--json`. The structs in this file are the format: each field is one key.
//! A change to them is a change to what other tools read, so the golden tests hold it.
const std = @import("std");
const score = @import("score");
const baseline = @import("baseline");
const report = @import("report.zig");

const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;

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
};

const Limits = struct {
    unit: ?u32,
    module: ?u32,
};

const File = struct {
    path: []const u8,
    score: u32,
    unparsed: []const score.LineRange,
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
    increments: []const score.Increment,
};

/// The name of the tool in the report.
const tool_name = "hairball";

pub fn write(
    writer: *Writer,
    arena: Allocator,
    files: []const score.FileScore,
    options: report.Options,
    version: []const u8,
) report.Error!void {
    const views = try arena.alloc(File, files.len);
    for (files, views) |*file, *view| view.* = try file_view(arena, file, options);
    const root: Root = .{
        .tool = tool_name,
        .version = version,
        .limits = .{ .unit = options.unit_limit, .module = options.container_limit },
        .summary = report.summarize(files, options),
        .baseline = if (options.baseline) |comparison| try baseline_view(arena, comparison) else null,
        .files = views,
    };
    try writer.print("{f}\n", .{std.json.fmt(root, .{ .whitespace = .indent_2 })});
}

fn baseline_view(arena: Allocator, comparison: *const baseline.Comparison) Allocator.Error!Baseline {
    const stale = try arena.alloc(Stale, comparison.stale.len);
    for (comparison.stale, stale) |*from, *view| {
        view.* = .{
            .line = from.entry.line,
            .path = from.entry.path,
            .container_kind = from.entry.container_kind,
            .container_name = from.entry.container_name,
            .kind = from.entry.kind_label(),
            .name = from.entry.unit_name,
            .recorded = from.entry.score,
            .score = if (from.now) |*now| now.entry.score else null,
        };
    }
    return .{ .path = comparison.file, .stale = stale };
}

fn file_view(arena: Allocator, file: *const score.FileScore, options: report.Options) Allocator.Error!File {
    const containers = try arena.alloc(Container, file.containers.len);
    for (file.containers, containers) |*container, *view| {
        view.* = try container_view(arena, container, options);
    }
    return .{ .path = file.path, .score = file.score, .unparsed = file.unparsed, .containers = containers };
}

fn container_view(arena: Allocator, container: *const score.Container, options: report.Options) Allocator.Error!Container {
    const units = try arena.alloc(Unit, container.units.len);
    for (container.units, units) |*unit, *view| {
        view.* = .{
            .kind = unit.kind,
            .name = unit.name,
            .line = unit.line,
            .score = unit.score,
            .over_limit = report.is_over(unit.score, options.unit_limit),
            .in_baseline = report.is_covered(unit.score, report.unit_allowance(unit, options)),
            .increments = unit.increments,
        };
    }
    return .{
        .kind = container.kind,
        .name = container.name,
        .line = container.line,
        .score = container.score,
        .max_unit = container.max_unit,
        .over_limit = report.is_over(container.score, options.container_limit),
        .in_baseline = report.is_covered(container.score, report.container_allowance(container, options)),
        .units = units,
    };
}
