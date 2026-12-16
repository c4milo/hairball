// SPDX-License-Identifier: Apache-2.0

//! The program: gives the command line its files, its writers and its arguments.
const std = @import("std");
const stdx = @import("stdx");
const cli = @import("cli");

/// The bytes of the report that wait in memory before a write to the standard output.
const out_buffer_len = 65536;

/// The bytes of the log that wait in memory before a write to the standard error: what the
/// logger needs for one record.
const err_buffer_len = cli.err_buffer_len_min;

pub fn main(init: std.process.Init) !u8 {
    var out_buffer: [out_buffer_len]u8 = undefined;
    var err_buffer: [err_buffer_len]u8 = undefined;
    // Streaming, so that a write goes where the stream is. A positional writer starts at the
    // first byte of the file, which is wrong for `hairball rtl >> report.txt`.
    var out = std.Io.File.Writer.initStreaming(.stdout(), init.io, &out_buffer);
    var err = std.Io.File.Writer.initStreaming(.stderr(), init.io, &err_buffer);

    const arena = init.arena.allocator();
    const context: cli.Context = .{
        .gpa = init.gpa,
        .arena = arena,
        .io = init.io,
        .cwd = std.Io.Dir.cwd(),
        .out = &out.interface,
        .err = &err.interface,
        .color = try color_profile(init),
    };
    const status = cli.run(&context, try init.minimal.args.toSlice(arena)) catch |cause| switch (cause) {
        // The reader of the report went away, as in `hairball rtl | head`.
        error.WriteFailed => return cli.constants.exit_failure,
        else => return cause,
    };
    out.interface.flush() catch return cli.constants.exit_failure;
    err.interface.flush() catch return cli.constants.exit_failure;
    return status;
}

/// Color for the log when the standard error is a terminal and `NO_COLOR` is not set
/// (https://no-color.org).
fn color_profile(init: std.process.Init) !stdx.log.ColorProfile {
    if (init.environ_map.get("NO_COLOR")) |value| {
        if (value.len != 0) return .none;
    }
    const is_terminal = try std.Io.File.stderr().supportsAnsiEscapeCodes(init.io);
    return if (is_terminal) .ansi else .none;
}
