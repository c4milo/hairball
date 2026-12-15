// SPDX-License-Identifier: Apache-2.0

//! The report of `--json`. The structs in this file are the format: each field is one key.
//! A change to them is a change to what other tools read, so the golden tests hold it.
const std = @import("std");
const score = @import("score");
const report = @import("report.zig");

const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;

const Root = struct {
    tool: []const u8,
    version: []const u8,
    limits: Limits,
    summary: report.Summary,
    files: []const File,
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
    units: []const Unit,
};

const Unit = struct {
    kind: score.UnitKind,
    name: []const u8,
    line: u32,
    score: u32,
    over_limit: bool,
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
        .files = views,
    };
    try writer.print("{f}\n", .{std.json.fmt(root, .{ .whitespace = .indent_2 })});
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
        .units = units,
    };
}
