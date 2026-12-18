// SPDX-License-Identifier: Apache-2.0

//! The limits and the fixed numbers of the command line.

/// The largest source file that hairball reads, in bytes: 64 MiB. A larger file is reported
/// and not scored.
pub const source_len_max = 67_108_864;

/// The highest score that a unit may have when no option sets a limit: choice T1 of
/// docs/metric.md. `--no-threshold` sets no limit.
pub const unit_limit_default = 15;

/// The exit status when each file was scored and no score is over a limit.
pub const exit_ok = 0;

/// The exit status when a unit or a container is over its limit and no baseline covers it,
/// and when a line of the baseline is out of date.
pub const exit_over_limit = 1;

/// The exit status for a wrong argument, for a path that hairball could not read, for a file
/// that it could not score, for a baseline that it could not read or write, and under
/// `--strict` for a file with a region that was not parsed.
pub const exit_failure = 2;

/// The base of the numbers that the options take.
pub const decimal = 10;
