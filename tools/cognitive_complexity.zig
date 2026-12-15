// SPDX-License-Identifier: Apache-2.0

//! The cognitive-complexity score of hairball's own Zig code: a function or a `test` block
//! stays at 15 or less.
//!
//! Run: `zig build lint`, which passes `--max 15`, build.zig and each source directory.
//!
//! The scorer is pepegrillo's. It prints one line for each declaration over the threshold, as
//! the Zig compiler prints an error. hairball gives Verilog the same kind of score.
const std = @import("std");
const pepegrillo = @import("pepegrillo");

pub fn main(init: std.process.Init) !void {
    return pepegrillo.complexity.main(init);
}
