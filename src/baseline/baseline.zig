// SPDX-License-Identifier: Apache-2.0

//! The baseline of a design: a file that records each unit and each container that was over
//! its limit when the file was written. A run that reads it passes while the code has those
//! scores over the limit and no other.
//!
//! No line of the file names a line of the source, so code may move. A unit is known by its
//! file, its container, its kind and its name. Most `always` blocks have no name, so the
//! units that share those four are compared as a group: their scores over the limit, the
//! highest first (`baseline_compare.zig`).
const std = @import("std");
const score = @import("score");
const file = @import("baseline_file.zig");
const comparing = @import("baseline_compare.zig");

pub const constants = @import("constants.zig");

pub const parse = file.parse;
pub const write = file.write;
pub const Parsed = file.Parsed;
pub const LineError = file.LineError;
pub const is_field = file.is_field;
pub const current = comparing.current;
pub const compare = comparing.compare;

/// The highest score that a unit and a container may have. Null sets no limit.
pub const Limits = struct {
    unit: ?u32 = null,
    container: ?u32 = null,
};

/// Whether `value` is over `limit`. A value equal to the limit passes.
pub fn is_over(value: u32, limit: ?u32) bool {
    const max = limit orelse return false;
    return value > max;
}

/// One line of the file: a unit, or the total of a container, and its score.
pub const Entry = struct {
    /// The path of the source file from the folder of the baseline file, with `/` between
    /// its names.
    path: []const u8,
    container_kind: score.ContainerKind,
    container_name: []const u8,
    /// The kind of the unit. Null for the total of the container.
    unit_kind: ?score.UnitKind,
    /// Empty for a unit with no name, and for a total.
    unit_name: []const u8,
    score: u32,
    /// The line of the baseline file that holds the entry. 0 for an entry of this run, which
    /// no file holds yet.
    line: u32 = 0,

    /// The kind as the file writes it.
    pub fn kind_label(entry: *const Entry) []const u8 {
        return if (entry.unit_kind) |kind| @tagName(kind) else constants.total_label;
    }
};

/// Orders two entries by what a unit is known by: each field but the score. The kinds are
/// ordered by their names, so that a new kind does not move the lines of a file.
pub fn key_order(left: *const Entry, right: *const Entry) std.math.Order {
    const Pair = struct { []const u8, []const u8 };
    const pairs = [_]Pair{
        .{ left.path, right.path },
        .{ @tagName(left.container_kind), @tagName(right.container_kind) },
        .{ left.container_name, right.container_name },
        .{ left.kind_label(), right.kind_label() },
        .{ left.unit_name, right.unit_name },
    };
    for (pairs) |pair| {
        const order = std.mem.order(u8, pair[0], pair[1]);
        if (order != .eq) return order;
    }
    return .eq;
}

/// The order of the lines of the file: by key, and the highest score first.
pub fn entry_before(_: void, left: Entry, right: Entry) bool {
    return switch (key_order(&left, &right)) {
        .lt => true,
        .gt => false,
        .eq => left.score > right.score,
    };
}

/// A unit or a container of this run that is over its limit.
pub const Item = struct {
    /// The line that a baseline of this run holds for it.
    entry: Entry,
    /// The address of its `score.Unit` or `score.Container`, which a report looks it up by.
    address: usize,
    /// The path of its file as the run names it.
    source_path: []const u8,
    /// Its line in that file.
    line: u32,
    /// Whether a comment in the source answers for the unit (`score.Waiver`). A baseline then
    /// has no line for it.
    has_waiver: bool = false,
};

/// A line of the baseline that does not hold as it is: the code is better than it says.
pub const Stale = struct {
    entry: Entry,
    /// The unit or container that the line stands for, which is over its limit and scores
    /// less than the line. Null when nothing over the limit is left for the line.
    now: ?Item,
    /// Whether nothing is left for the line and a unit with its key has a waiver, which
    /// answers for the unit in the place of the line.
    has_waiver: bool = false,
};

/// How the scores of a run compare with a baseline.
pub const Comparison = struct {
    /// The path of the baseline file, as it was given.
    file: []const u8 = "",
    /// The score that the baseline has for a unit or a container over its limit, by the
    /// address of the unit or container. One with no entry here is not in the baseline.
    allowances: std.AutoHashMapUnmanaged(usize, u32) = .empty,
    /// The lines of the baseline that do not hold as they are, in the order of the file.
    stale: []const Stale = &.{},

    pub fn unit_allowance(comparison: *const Comparison, unit: *const score.Unit) ?u32 {
        return comparison.allowances.get(@intFromPtr(unit));
    }

    pub fn container_allowance(comparison: *const Comparison, container: *const score.Container) ?u32 {
        return comparison.allowances.get(@intFromPtr(container));
    }
};

test {
    _ = @import("baseline_file.zig");
    _ = @import("baseline_compare.zig");
    _ = @import("baseline_test.zig");
}
