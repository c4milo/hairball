// SPDX-License-Identifier: Apache-2.0

//! The two baseline options of the command line. `--write-baseline` writes the file from the
//! scores of the run, and `--baseline` reads it. Both then compare the scores with the lines
//! of the file, so a run that writes a baseline reports what a run that reads it reports.
//!
//! A baseline records the path of a source file from its own folder, so the file holds for
//! a run that starts in another folder.
const std = @import("std");
const score = @import("score");
const baseline = @import("baseline");
const arguments = @import("cli_arguments.zig");
const cli = @import("cli.zig");

const Allocator = std.mem.Allocator;
const Context = cli.Context;
const Logger = cli.Logger;

pub const Error = cli.Error || error{
    /// The baseline was not read or not written. The log has the cause.
    BaselineFailed,
};

/// How `scores` compare with the baseline that `options` names. Null when they name none.
/// `failures` counts the paths of the run that were not read or scored.
pub fn apply(
    context: *const Context,
    logger: *Logger,
    options: *const arguments.Options,
    scores: []const score.FileScore,
    failures: usize,
) Error!?*const baseline.Comparison {
    const file = options.write_baseline orelse options.baseline orelse return null;
    const limits: baseline.Limits = .{
        .unit = options.report.unit_limit,
        .container = options.report.container_limit,
    };
    const paths = try recorded_paths(context, logger, file, scores);
    const items = try baseline.current(context.arena, scores, paths, limits);
    const recorded = if (options.write_baseline != null)
        try write_file(context, logger, file, items, failures)
    else
        try read_file(context, logger, file, paths, limits);

    const comparison = try context.arena.create(baseline.Comparison);
    comparison.* = try baseline.compare(context.arena, recorded, items);
    comparison.file = file;
    return comparison;
}

/// The folder of the baseline file at `file`.
fn folder_of(file: []const u8) []const u8 {
    return std.fs.path.dirname(file) orelse ".";
}

/// The path of each file of `scores` as a baseline at `file` records it: from the folder of
/// the baseline, with `/` between its names.
fn recorded_paths(
    context: *const Context,
    logger: *Logger,
    file: []const u8,
    scores: []const score.FileScore,
) Error![]const []const u8 {
    // Both paths start from the folder that the run starts in, and its name parts them when
    // one of the two goes up from it, as in `--baseline ../ci/baseline.txt`.
    const start = std.process.currentPathAlloc(context.io, context.arena) catch |cause| switch (cause) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            logger.err(&.{}, "cannot name the folder that the run starts in", .{ .cause = @errorName(cause) });
            return error.BaselineFailed;
        },
    };
    const paths = try context.arena.alloc([]const u8, scores.len);
    for (scores, paths) |*file_score, *path| {
        const relative = try std.fs.path.relative(context.arena, start, null, folder_of(file), file_score.path);
        if (std.fs.path.sep != baseline.constants.path_separator) {
            std.mem.replaceScalar(u8, relative, std.fs.path.sep, baseline.constants.path_separator);
        }
        path.* = relative;
    }
    return paths;
}

/// Writes the baseline of this run to `file`. The result is the lines of the file.
fn write_file(
    context: *const Context,
    logger: *Logger,
    file: []const u8,
    items: []const baseline.Item,
    failures: usize,
) Error![]const baseline.Entry {
    if (failures != 0) {
        // A baseline with no line for a file that was not scored would fail the next run.
        logger.err(&.{}, "the baseline is not written: a path was not read or scored", .{ .path = file });
        return error.BaselineFailed;
    }
    var entries: std.ArrayList(baseline.Entry) = .empty;
    for (items) |*item| {
        if (item.has_waiver) continue;
        if (!baseline.is_field(item.entry.path)) {
            logger.err(&.{}, "the baseline cannot record a path with a tab or a line break", .{ .path = item.source_path });
            return error.BaselineFailed;
        }
        try entries.append(context.arena, item.entry);
    }
    var text: std.Io.Writer.Allocating = .init(context.arena);
    try baseline.write(&text.writer, entries.items);
    context.cwd.writeFile(context.io, .{ .sub_path = file, .data = text.written() }) catch |cause| {
        logger.err(&.{}, "cannot write the baseline", .{ .path = file, .cause = @errorName(cause) });
        return error.BaselineFailed;
    };
    return entries.items;
}

/// Reads the baseline at `file`. The result is the lines that this run answers for. `paths`
/// has the files that the run scored, as a baseline records them.
fn read_file(
    context: *const Context,
    logger: *Logger,
    file: []const u8,
    paths: []const []const u8,
    limits: baseline.Limits,
) Error![]const baseline.Entry {
    const limit: std.Io.Limit = .limited(baseline.constants.file_len_max);
    const text = context.cwd.readFileAlloc(context.io, file, context.arena, limit) catch |cause| switch (cause) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            logger.err(&.{}, "cannot read the baseline", .{ .path = file, .cause = @errorName(cause) });
            return error.BaselineFailed;
        },
    };
    switch (try baseline.parse(context.arena, text)) {
        .entries => |entries| return of_this_run(context, file, entries, paths, limits),
        .failure => |failure| {
            logger.err(&.{}, "cannot read the baseline", .{
                .path = file,
                .line = failure.line,
                .cause = @errorName(failure.cause),
            });
            return error.BaselineFailed;
        },
    }
}

/// The lines of `entries` that this run answers for: those of the files that it scored, and
/// those of files that are gone. A line of a file that is there and that the run did not
/// score is left out, so that a run over one folder can read the baseline of a whole design.
/// So is a line for a limit that the run does not set: with `--no-threshold` no unit is over
/// a limit, and the lines of the units say nothing about the run.
fn of_this_run(
    context: *const Context,
    file: []const u8,
    entries: []const baseline.Entry,
    paths: []const []const u8,
    limits: baseline.Limits,
) Allocator.Error![]const baseline.Entry {
    var scored: std.StringHashMapUnmanaged(void) = .empty;
    for (paths) |path| try scored.put(context.arena, path, {});

    var kept: std.ArrayList(baseline.Entry) = .empty;
    // The lines of one file are next to each other, so each file is looked up once.
    var path: []const u8 = "";
    var keeps = false;
    for (entries) |entry| {
        if (!std.mem.eql(u8, entry.path, path)) {
            path = entry.path;
            keeps = scored.contains(path) or !try is_there(context, folder_of(file), path);
        }
        if (keeps and has_limit(limits, &entry)) try kept.append(context.arena, entry);
    }
    return kept.items;
}

/// Whether the run sets the limit that `entry` is over: the one of a container for a total,
/// and the one of a unit for each other line.
fn has_limit(limits: baseline.Limits, entry: *const baseline.Entry) bool {
    return if (entry.unit_kind == null) limits.container != null else limits.unit != null;
}

/// Whether there is a file at `path` under `folder`.
fn is_there(context: *const Context, folder: []const u8, path: []const u8) Allocator.Error!bool {
    const joined = try std.fs.path.join(context.arena, &.{ folder, path });
    context.cwd.access(context.io, joined, .{}) catch return false;
    return true;
}
