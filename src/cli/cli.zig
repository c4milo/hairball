// SPDX-License-Identifier: Apache-2.0

//! The command line of hairball: reads the arguments, scores each file, writes the report and
//! picks the exit status. `src/main.zig` gives it the real files and writers, and the tests
//! give it buffers.
const std = @import("std");
const stdx = @import("stdx");
const score = @import("score");
const report = @import("report");
const build_options = @import("build_options");
const arguments = @import("cli_arguments.zig");
const baseline_options = @import("cli_baseline.zig");
const files = @import("cli_files.zig");

pub const constants = @import("constants.zig");

/// The least buffer that the writer of `Context.err` may have, in bytes: the logger writes one
/// record at a time into it.
pub const err_buffer_len_min = stdx.log.constants.record_len_max;

const Allocator = std.mem.Allocator;

/// Writes the problems of a run to the standard error, one line each.
pub const Logger = stdx.log.Logger(.{ .format = .text, .level = .info });

/// What a run reads from and writes to.
pub const Context = struct {
    /// Holds what lives for one step, such as the text of one file.
    gpa: Allocator,
    /// Holds what lives until the end of the run.
    arena: Allocator,
    io: std.Io,
    /// The folder that the paths of the command line start from.
    cwd: std.Io.Dir,
    /// Gets the report.
    out: *std.Io.Writer,
    /// Gets the problems. Its buffer holds `err_buffer_len_min` bytes or more.
    err: *std.Io.Writer,
    color: stdx.log.ColorProfile = .none,
};

pub const Error = Allocator.Error || std.Io.Writer.Error || error{IncompatibleLanguage};

/// Runs hairball with `given`, whose first item is the name of the program. The result is
/// the exit status.
pub fn run(context: *const Context, given: []const [:0]const u8) Error!u8 {
    switch (try arguments.parse(context.arena, given)) {
        .help => try context.out.writeAll(arguments.help),
        .version => try context.out.print("hairball {s}\n", .{build_options.version}),
        .usage_error => |message| {
            try context.err.print("hairball: {s}\n\n{s}", .{ message, arguments.help });
            return constants.exit_failure;
        },
        .run => |options| return score_paths(context, &options),
    }
    return constants.exit_ok;
}

fn score_paths(context: *const Context, options: *const arguments.Options) Error!u8 {
    var logger: Logger = undefined;
    logger.init(.{ .writer = context.err }, &.{
        .prefix = "hairball",
        .level = if (options.verbose) .info else .warn,
        .color_profile = context.color,
    });

    const collected = try files.collect(context.arena, context.io, context.cwd, options.paths, options.excludes);
    for (collected.failures) |failure| {
        logger.err(&.{}, "cannot read the path", .{ .path = failure.path, .cause = @errorName(failure.cause) });
    }

    var engine = try score.Engine.init(context.gpa);
    defer engine.deinit();
    var scores: std.ArrayList(score.FileScore) = .empty;
    var failures = collected.failures.len;
    for (collected.paths) |path| {
        const file_score = score_file(context, &engine, path) catch |cause| switch (cause) {
            error.OutOfMemory => return error.OutOfMemory,
            else => {
                logger.err(&.{}, "cannot score the file", .{ .path = path, .cause = @errorName(cause) });
                failures += 1;
                continue;
            },
        };
        logger.info(&.{}, "scored", .{ .path = path, .score = file_score.score });
        if (file_score.unparsed.len != 0) {
            logger.warn(&.{}, "part of the file was not parsed", .{ .path = path, .regions = file_score.unparsed.len });
        }
        try scores.append(context.arena, file_score);
    }

    var report_options = options.report;
    report_options.baseline = baseline_options.apply(context, &logger, options, scores.items, failures) catch |cause| switch (cause) {
        // The report then has no baseline, and the status says that the run is not whole.
        error.BaselineFailed => failed: {
            failures += 1;
            break :failed null;
        },
        else => |other| return other,
    };

    const written = try write_report(context, &logger, options.format, scores.items, report_options);
    failures += @intFromBool(!written);
    return exit_status(report.summarize(scores.items, report_options), failures, options.strict);
}

fn score_file(context: *const Context, engine: *score.Engine, path: []const u8) !score.FileScore {
    const source = try context.cwd.readFileAlloc(context.io, path, context.gpa, .limited(constants.source_len_max));
    defer context.gpa.free(source);
    return engine.score(context.arena, path, source);
}

/// Writes the report in `format`. The result is false for a report that is too large to
/// write whole, which the log then names.
fn write_report(
    context: *const Context,
    logger: *Logger,
    format: arguments.Format,
    scores: []const score.FileScore,
    options: report.Options,
) Error!bool {
    const written = switch (format) {
        .table => report.write_table(context.out, context.arena, scores, options),
        .explain => report.write_explain(context.out, context.arena, scores, options),
        .json => report.write_json(context.out, context.arena, scores, options, build_options.version),
        .sarif => report.write_sarif(context.out, context.arena, scores, options, build_options.version),
    };
    written catch |cause| switch (cause) {
        error.ReportTooLarge => {
            logger.err(&.{}, "the report is too large", .{ .bytes_max = report.constants.report_len_max });
            return false;
        },
        else => |other| return other,
    };
    return true;
}

/// A path that was not read counts more than a score over a limit: the scores are not whole.
/// A baseline that was not read or written counts as such a path, and so does a report that
/// was not written whole.
fn exit_status(summary: report.Summary, failures: usize, strict: bool) u8 {
    if (failures != 0) return constants.exit_failure;
    if (strict and summary.unparsed_files != 0) return constants.exit_failure;
    if (summary.findings() != 0) return constants.exit_over_limit;
    return constants.exit_ok;
}

test {
    _ = @import("cli_arguments.zig");
    _ = @import("cli_baseline.zig");
    _ = @import("cli_files.zig");
    _ = @import("cli_golden_test.zig");
    _ = @import("cli_baseline_test.zig");
    _ = @import("cli_sarif_test.zig");
    _ = @import("cli_hostile_test.zig");
}
