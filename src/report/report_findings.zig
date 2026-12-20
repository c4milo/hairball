// SPDX-License-Identifier: Apache-2.0

//! What a run finds: each score over a limit that no baseline covers, each line of the
//! baseline that does not hold as it is, and each region that the parser did not read. The
//! table and `--explain` print the first two as lines, and the SARIF report writes all three
//! as results. One list serves them, so that the reports say the same.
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

    /// The name of the rule in a report.
    pub fn tag(rule: Rule) []const u8 {
        return switch (rule) {
            .unit_score => "unit-score",
            .module_score => "module-score",
            .baseline => "baseline",
            .not_parsed => "not-parsed",
        };
    }
};

pub const Finding = struct {
    rule: Rule,
    /// The path of the file, as the run names it.
    path: []const u8,
    /// The first line that the finding is about. The first line of a file is 1.
    line: u32,
    /// The last line. It is `line` for each finding but a region that was not parsed.
    last_line: u32,
    /// What is wrong, with no period at its end:
    /// `always_ff in module uart_rx scored 45 (max 15)`.
    message: []const u8,
    /// The increments of the unit, for a unit over its limit. Empty for each other finding.
    increments: []const score.Increment = &.{},
};

/// Each score over a limit that the baseline of `options` does not cover, in the order of the
/// files, and then each line of the baseline that does not hold. `Summary.findings` is their
/// count.
pub fn over_limit(arena: Allocator, files: []const score.FileScore, options: report.Options) Allocator.Error![]const Finding {
    var findings: std.ArrayList(Finding) = .empty;
    for (files) |*file| {
        for (file.containers) |*container| try add_container(arena, &findings, file, container, options);
    }
    try add_stale(arena, &findings, options);
    return findings.items;
}

/// Each line of the baseline of `options` that does not hold as it is. A unit that got better
/// and is still over the limit is named at its place in the source. A line that nothing over
/// the limit is left for is named at its place in the baseline file.
pub fn stale(arena: Allocator, options: report.Options) Allocator.Error![]const Finding {
    var findings: std.ArrayList(Finding) = .empty;
    try add_stale(arena, &findings, options);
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
        try writer.print("{s}:{d}: error: [{s}] {s}\n", .{ finding.path, finding.line, finding.rule.tag(), finding.message });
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
        const allowance = report.unit_allowance(unit, options);
        if (report.is_covered(unit.score, allowance)) continue;
        try findings.append(arena, .{
            .rule = .unit_score,
            .path = file.path,
            .line = unit.line,
            .last_line = unit.line,
            .message = try std.fmt.allocPrint(arena, "{s} in {s} scored {d} (max {d}{s})", .{
                try report.unit_label(arena, unit, container), container_label,
                unit.score,                                    options.unit_limit.?,
                try allowance_note(arena, allowance, options),
            }),
            .increments = unit.increments,
        });
    }
}

/// What a finding says after its limit. With a baseline, it says what the baseline has for
/// the score: a lower score, or no line.
fn allowance_note(arena: Allocator, allowance: ?u32, options: report.Options) Allocator.Error![]const u8 {
    if (options.baseline == null) return "";
    const allowed = allowance orelse return ", not in the baseline";
    return std.fmt.allocPrint(arena, ", the baseline records {d}", .{allowed});
}

fn add_stale(arena: Allocator, findings: *std.ArrayList(Finding), options: report.Options) Allocator.Error!void {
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
                .message = try std.fmt.allocPrint(arena, "{s} of {s} is recorded at {d} and is no longer over the limit", .{
                    label, line.entry.path, line.entry.score,
                }),
            });
        }
    }
}
