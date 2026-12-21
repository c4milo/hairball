// SPDX-License-Identifier: Apache-2.0

//! The reports of hairball: the ranked table, the list of each increment, JSON and SARIF.
//! This file holds what they share: the options, the totals and the labels.
const std = @import("std");
const score = @import("score");
const baseline = @import("baseline");

const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;

pub const write_table = @import("report_table.zig").write;
pub const write_explain = @import("report_explain.zig").write;
pub const write_json = @import("report_json.zig").write;
pub const write_sarif = @import("report_sarif.zig").write;
pub const findings = @import("report_findings.zig");
pub const constants = @import("constants.zig");
pub const visible = @import("report_text.zig").visible;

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
    /// How the scores compare with a baseline. Null when the run has none. A score over its
    /// limit is no finding when the baseline has a line for it with that score or a higher
    /// one.
    baseline: ?*const baseline.Comparison = null,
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
    /// Of the units over the limit, those that the baseline covers.
    units_in_baseline: u32 = 0,
    /// Of the containers over the limit, those that the baseline covers.
    containers_in_baseline: u32 = 0,
    /// Lines of the baseline that do not hold as they are.
    baseline_stale: u32 = 0,
    /// Of the units over the limit, those that a waiver covers. None of them is in the
    /// baseline.
    units_waived: u32 = 0,
    /// Waivers that do not hold as they are: one that no unit needs, and a comment that
    /// starts like a waiver and is none.
    waivers_stale: u32 = 0,

    /// What gives a run the exit status 1: each score over a limit that neither a waiver nor
    /// the baseline covers, and each waiver and each line of the baseline that does not hold.
    pub fn findings(summary: *const Summary) u32 {
        assert(summary.units_in_baseline + summary.units_waived <= summary.units_over_limit);
        assert(summary.containers_in_baseline <= summary.containers_over_limit);
        const units = summary.units_over_limit - summary.units_in_baseline - summary.units_waived;
        const containers = summary.containers_over_limit - summary.containers_in_baseline;
        return units +| containers +| summary.waivers_stale +| summary.baseline_stale;
    }
};

/// Whether `value` is over `limit`. A value equal to the limit passes.
pub const is_over = baseline.is_over;

/// The score that the baseline of `options` has for `unit`. Null with no baseline, and for a
/// unit that it has no line for.
pub fn unit_allowance(unit: *const score.Unit, options: Options) ?u32 {
    const comparison = options.baseline orelse return null;
    return comparison.unit_allowance(unit);
}

/// The total that the baseline of `options` has for `container`.
pub fn container_allowance(container: *const score.Container, options: Options) ?u32 {
    const comparison = options.baseline orelse return null;
    return comparison.container_allowance(container);
}

/// Whether the baseline covers a score that is over its limit: it has that score or a
/// higher one for it.
pub fn is_covered(value: u32, allowance: ?u32) bool {
    const allowed = allowance orelse return false;
    return value <= allowed;
}

/// Whether the waiver of `unit` covers a score that is over the limit.
pub fn is_waived(unit: *const score.Unit) bool {
    const waiver = unit.waiver orelse return false;
    return unit.score <= waiver.max;
}

/// Whether `unit` has a waiver that it does not need, since its score is not over the limit.
/// With no limit for a unit, a run says nothing about the waivers.
pub fn has_stale_waiver(unit: *const score.Unit, options: Options) bool {
    return options.unit_limit != null and unit.waiver != null and !is_over(unit.score, options.unit_limit);
}

pub fn summarize(files: []const score.FileScore, options: Options) Summary {
    var summary: Summary = .{};
    for (files) |*file| {
        summary.files += 1;
        summary.score +|= file.score;
        summary.unparsed_files += @intFromBool(file.unparsed.len != 0);
        for (file.containers) |*container| add_container(&summary, container, options);
        if (options.unit_limit != null) summary.waivers_stale += @intCast(file.waiver_faults.len);
    }
    if (options.baseline) |comparison| summary.baseline_stale = @intCast(comparison.stale.len);
    assert(summary.files == files.len);
    assert(summary.units_over_limit <= summary.units);
    assert(summary.containers_over_limit <= summary.containers);
    return summary;
}

fn add_container(summary: *Summary, container: *const score.Container, options: Options) void {
    summary.containers += 1;
    summary.units += @intCast(container.units.len);
    summary.max_unit = @max(summary.max_unit, container.max_unit);
    if (is_over(container.score, options.container_limit)) {
        summary.containers_over_limit += 1;
        const covered = is_covered(container.score, container_allowance(container, options));
        summary.containers_in_baseline += @intFromBool(covered);
    }
    for (container.units) |*unit| {
        summary.waivers_stale += @intFromBool(has_stale_waiver(unit, options));
        if (!is_over(unit.score, options.unit_limit)) continue;
        summary.units_over_limit += 1;
        summary.units_waived += @intFromBool(is_waived(unit));
        summary.units_in_baseline += @intFromBool(is_covered(unit.score, unit_allowance(unit, options)));
    }
}

/// How a report names `unit`: `always_ff p_main`, `task wait_for_ack`, `assign y`, or
/// `module scope` for what the container holds outside its other units.
pub fn unit_label(arena: Allocator, unit: *const score.Unit, container: *const score.Container) Allocator.Error![]const u8 {
    if (unit.kind == .scope) return kind_and_name(arena, @tagName(container.kind), scope_name);
    return kind_and_name(arena, @tagName(unit.kind), unit.name);
}

/// What a report calls the scope unit of a container, after the kind of the container.
const scope_name = "scope";

/// A kind, and a name in the form that a person can read (`visible`).
fn kind_and_name(arena: Allocator, kind: []const u8, name: []const u8) Allocator.Error![]const u8 {
    if (name.len == 0) return kind;
    return std.fmt.allocPrint(arena, "{s} {f}", .{ kind, visible(name) });
}

/// How a report names `container`: `module fsm_next_state`, or `file` for what is outside
/// each other container.
pub fn container_label(arena: Allocator, container: *const score.Container) Allocator.Error![]const u8 {
    return kind_and_name(arena, @tagName(container.kind), container.name);
}

/// How a report names what a line of a baseline stands for: `always_ff in module uart_rx`
/// for a unit, and `module uart_rx` for the total of a container.
pub fn entry_label(arena: Allocator, entry: *const baseline.Entry) Allocator.Error![]const u8 {
    const container = try kind_and_name(arena, @tagName(entry.container_kind), entry.container_name);
    const kind = entry.unit_kind orelse return container;
    const unit = if (kind == .scope)
        try kind_and_name(arena, @tagName(entry.container_kind), scope_name)
    else
        try kind_and_name(arena, @tagName(kind), entry.unit_name);
    return std.fmt.allocPrint(arena, "{s} in {s}", .{ unit, container });
}

/// One line for each waiver and each line of the baseline that does not hold as it is, in the
/// form that a compiler prints an error in.
pub fn write_stale(writer: *Writer, arena: Allocator, files: []const score.FileScore, options: Options) Error!void {
    try findings.write_lines(writer, try findings.stale(arena, files, options));
}

test {
    _ = @import("report_encode.zig");
    _ = @import("report_text.zig");
    _ = @import("report_sarif.zig");
    _ = @import("report_test.zig");
    _ = @import("report_sarif_test.zig");
    _ = @import("report_waivers_test.zig");
}
