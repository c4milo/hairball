// SPDX-License-Identifier: Apache-2.0

//! The reports of hairball: the ranked table, the list of each increment, and JSON. This file
//! holds what the three share: the options, the totals and the labels.
const std = @import("std");
const score = @import("score");

const assert = std.debug.assert;
const Allocator = std.mem.Allocator;

pub const write_table = @import("report_table.zig").write;
pub const write_explain = @import("report_explain.zig").write;
pub const write_json = @import("report_json.zig").write;

pub const Error = Allocator.Error || std.Io.Writer.Error;

pub const Options = struct {
    /// Whether the table lists the units and containers that score 0.
    all: bool = false,
    /// The most units that the table lists. Null lists each one.
    top: ?u32 = null,
    /// The highest score that a unit may have. Null sets no limit.
    unit_limit: ?u32 = null,
    /// The highest score that a container may have. Null sets no limit.
    container_limit: ?u32 = null,
};

/// The totals of one run.
pub const Summary = struct {
    files: u32 = 0,
    containers: u32 = 0,
    units: u32 = 0,
    score: u32 = 0,
    max_unit: u32 = 0,
    /// Files with a region that the parser did not read.
    unparsed_files: u32 = 0,
    units_over_limit: u32 = 0,
    containers_over_limit: u32 = 0,
};

/// Whether `value` is over `limit`. A value equal to the limit passes.
pub fn is_over(value: u32, limit: ?u32) bool {
    const max = limit orelse return false;
    return value > max;
}

pub fn summarize(files: []const score.FileScore, options: Options) Summary {
    var summary: Summary = .{};
    for (files) |*file| {
        summary.files += 1;
        summary.score +|= file.score;
        summary.unparsed_files += @intFromBool(file.unparsed.len != 0);
        for (file.containers) |*container| add_container(&summary, container, options);
    }
    assert(summary.files == files.len);
    assert(summary.units_over_limit <= summary.units);
    assert(summary.containers_over_limit <= summary.containers);
    return summary;
}

fn add_container(summary: *Summary, container: *const score.Container, options: Options) void {
    summary.containers += 1;
    summary.units += @intCast(container.units.len);
    summary.max_unit = @max(summary.max_unit, container.max_unit);
    summary.containers_over_limit += @intFromBool(is_over(container.score, options.container_limit));
    for (container.units) |*unit| {
        summary.units_over_limit += @intFromBool(is_over(unit.score, options.unit_limit));
    }
}

/// How a report names `unit`: `always_ff p_main`, `task wait_for_ack`, `assign y`, or
/// `module scope` for what the container holds outside its other units.
pub fn unit_label(arena: Allocator, unit: *const score.Unit, container: *const score.Container) Allocator.Error![]const u8 {
    const kind = if (unit.kind == .scope) @tagName(container.kind) else @tagName(unit.kind);
    const name = if (unit.kind == .scope) "scope" else unit.name;
    if (name.len == 0) return kind;
    return std.fmt.allocPrint(arena, "{s} {s}", .{ kind, name });
}

/// How a report names `container`: `module fsm_next_state`, or `file` for what is outside
/// each other container.
pub fn container_label(arena: Allocator, container: *const score.Container) Allocator.Error![]const u8 {
    if (container.name.len == 0) return @tagName(container.kind);
    return std.fmt.allocPrint(arena, "{s} {s}", .{ @tagName(container.kind), container.name });
}

test {
    _ = @import("report_test.zig");
}
