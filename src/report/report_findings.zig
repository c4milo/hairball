// SPDX-License-Identifier: Apache-2.0

//! What a run finds: each score over a limit that no waiver and no baseline covers, each
//! waiver and each line of the baseline that does not hold as it is, and each region that the
//! parser did not read. The table and `--explain` print all but the last as lines, and the
//! SARIF report writes each as a result. One list serves them, so that the reports say the
//! same.
const std = @import("std");
const score = @import("score");
const report = @import("report.zig");

const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;

/// What a finding is about.
pub const Rule = enum {
    unit_score,
    module_score,
    baseline,
    not_parsed,
    waiver,

    /// The name of the rule in a report.
    pub fn tag(rule: Rule) []const u8 {
        return switch (rule) {
            .unit_score => "unit-score",
            .module_score => "module-score",
            .baseline => "baseline",
            .not_parsed => "not-parsed",
            .waiver => "waiver",
        };
    }
};

pub const Finding = struct {
    rule: Rule,
    /// The path of the file, as the run names it. A report that prints it as text takes it
    /// through `report.visible`.
    path: []const u8,
    /// The first line that the finding is about. The first line of a file is 1.
    line: u32,
    /// The last line. It is `line` for each finding but a region that was not parsed.
    last_line: u32,
    /// What is wrong, with no period at its end and with no hidden character:
    /// `always_ff in module uart_rx scored 45 (max 15)`.
    message: []const u8,
    /// The increments of the unit, for a unit over its limit. Empty for each other finding.
    increments: []const score.Increment = &.{},
};

/// Each score over a limit that nothing covers, in the order of the files, and then what
/// `stale` lists. `Summary.findings` is their count.
pub fn over_limit(arena: Allocator, files: []const score.FileScore, options: report.Options) Allocator.Error![]const Finding {
    var findings: std.ArrayList(Finding) = .empty;
    for (files) |*file| {
        for (file.containers) |*container| try add_container(arena, &findings, file, container, options);
    }
    try findings.appendSlice(arena, try stale(arena, files, options));
    return findings.items;
}

/// Each waiver that does not hold as it is, in the order of the files, and then each line of
/// the baseline of `options` that does not. A unit that got better and is still over the limit
/// is named at its place in the source. A line that nothing over the limit is left for is
/// named at its place in the baseline file.
pub fn stale(arena: Allocator, files: []const score.FileScore, options: report.Options) Allocator.Error![]const Finding {
    var findings: std.ArrayList(Finding) = .empty;
    if (options.unit_limit) |limit| {
        for (files) |*file| try add_waivers(arena, &findings, file, options, limit);
    }
    try add_baseline(arena, &findings, options);
    return findings.items;
}

/// One finding for each region that the parser did not read, in the order of the files.
pub fn unparsed(arena: Allocator, files: []const score.FileScore) Allocator.Error![]const Finding {
    var findings: std.ArrayList(Finding) = .empty;
    for (files) |*file| {
        for (file.unparsed) |range| {
            const message = if (range.first == range.last)
                try std.fmt.allocPrint(arena, "line {d} was not parsed and has no score", .{range.first})
            else
                try std.fmt.allocPrint(arena, "lines {d} to {d} were not parsed and have no score", .{ range.first, range.last });
            try findings.append(arena, .{
                .rule = .not_parsed,
                .path = file.path,
                .line = range.first,
                .last_line = range.last,
                .message = message,
            });
        }
    }
    return findings.items;
}

/// One line for each finding, in the form that a compiler prints an error in, so that an
/// editor can go to the line.
pub fn write_lines(writer: *Writer, findings: []const Finding) Writer.Error!void {
    for (findings) |finding| {
        try writer.print("{f}:{d}: error: [{s}] {s}\n", .{ report.visible(finding.path), finding.line, finding.rule.tag(), finding.message });
    }
}

fn add_container(
    arena: Allocator,
    findings: *std.ArrayList(Finding),
    file: *const score.FileScore,
    container: *const score.Container,
    options: report.Options,
) Allocator.Error!void {
    const container_label = try report.container_label(arena, container);
    const container_allowance = report.container_allowance(container, options);
    const container_over = report.is_over(container.score, options.container_limit);
    if (container_over and !report.is_covered(container.score, container_allowance)) {
        try findings.append(arena, .{
            .rule = .module_score,
            .path = file.path,
            .line = container.line,
            .last_line = container.line,
            .message = try std.fmt.allocPrint(arena, "{s} scored {d} (max {d}{s})", .{
                container_label,                                         container.score, options.container_limit.?,
                try allowance_note(arena, container_allowance, options),
            }),
        });
    }
    for (container.units) |*unit| {
        if (!report.is_over(unit.score, options.unit_limit)) continue;
        if (report.is_waived(unit) or report.is_covered(unit.score, report.unit_allowance(unit, options))) continue;
        try findings.append(arena, .{
            .rule = .unit_score,
            .path = file.path,
            .line = unit.line,
            .last_line = unit.line,
            .message = try std.fmt.allocPrint(arena, "{s} in {s} scored {d} (max {d}{s})", .{
                try report.unit_label(arena, unit, container), container_label,
                unit.score,                                    options.unit_limit.?,
                try unit_note(arena, unit, options),
            }),
            .increments = unit.increments,
        });
    }
}

/// What a finding about `unit` says after its limit: what its waiver allows, or else what the
/// baseline has for it.
fn unit_note(arena: Allocator, unit: *const score.Unit, options: report.Options) Allocator.Error![]const u8 {
    const waiver = unit.waiver orelse return allowance_note(arena, report.unit_allowance(unit, options), options);
    return std.fmt.allocPrint(arena, ", the waiver on line {d} allows {d}", .{ waiver.line, waiver.max });
}

/// What a finding says after its limit. With a baseline, it says what the baseline has for
/// the score: a lower score, or no line.
fn allowance_note(arena: Allocator, allowance: ?u32, options: report.Options) Allocator.Error![]const u8 {
    if (options.baseline == null) return "";
    const allowed = allowance orelse return ", not in the baseline";
    return std.fmt.allocPrint(arena, ", the baseline records {d}", .{allowed});
}

/// Adds each waiver of `file` that does not hold, in the order of its lines.
fn add_waivers(
    arena: Allocator,
    findings: *std.ArrayList(Finding),
    file: *const score.FileScore,
    options: report.Options,
    limit: u32,
) Allocator.Error!void {
    const first = findings.items.len;
    for (file.waiver_faults) |*fault| {
        try findings.append(arena, waiver_finding(file.path, fault.line, fault_text(fault.cause)));
    }
    for (file.containers) |*container| {
        for (container.units) |*unit| {
            if (!report.has_stale_waiver(unit, options)) continue;
            const message = try std.fmt.allocPrint(arena, "{s} in {s} scored {d} and needs no waiver (max {d})", .{
                try report.unit_label(arena, unit, container), try report.container_label(arena, container), unit.score, limit,
            });
            try findings.append(arena, waiver_finding(file.path, unit.waiver.?.line, message));
        }
    }
    std.mem.sort(Finding, findings.items[first..], {}, line_before);
}

fn line_before(_: void, left: Finding, right: Finding) bool {
    return left.line < right.line;
}

fn waiver_finding(path: []const u8, line: u32, message: []const u8) Finding {
    return .{ .rule = .waiver, .path = path, .line = line, .last_line = line, .message = message };
}

/// What is wrong with a comment that starts like a waiver.
fn fault_text(cause: score.WaiverFault.Cause) []const u8 {
    return switch (cause) {
        .unreadable => "the waiver does not read `hairball: allow N, the reason`",
        .no_reason => "the waiver has no reason; write `hairball: allow N, the reason`",
        .not_alone => "the waiver is on a line with code; put it on a line of its own above the unit",
        .no_unit => "the waiver covers nothing: the next line of code does not start a unit",
        .repeated => "the unit has a waiver already",
    };
}

fn add_baseline(arena: Allocator, findings: *std.ArrayList(Finding), options: report.Options) Allocator.Error!void {
    const comparison = options.baseline orelse return;
    for (comparison.stale) |*line| {
        const label = try report.entry_label(arena, &line.entry);
        if (line.now) |*now| {
            try findings.append(arena, .{
                .rule = .baseline,
                .path = now.source_path,
                .line = now.line,
                .last_line = now.line,
                .message = try std.fmt.allocPrint(arena, "{s} scored {d}, and the baseline records {d}", .{
                    label, now.entry.score, line.entry.score,
                }),
            });
        } else {
            try findings.append(arena, .{
                .rule = .baseline,
                .path = comparison.file,
                .line = line.entry.line,
                .last_line = line.entry.line,
                .message = try std.fmt.allocPrint(arena, "{s} of {f} is recorded at {d} and {s}", .{
                    label,            report.visible(line.entry.path),
                    line.entry.score, if (line.has_waiver) "now has a waiver" else "is no longer over the limit",
                }),
            });
        }
    }
}
