// SPDX-License-Identifier: Apache-2.0

//! Turns what the walk recorded into the score of the file: the roll-up of section 5. Each
//! unit takes the waiver above it on the way.
const std = @import("std");
const score = @import("score.zig");
const walk = @import("score_walker.zig");
const Waivers = @import("score_waivers.zig").Waivers;

const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Walker = walk.Walker;

/// The score of the file that `walker` walked and that `waivers` was read from.
pub fn finish(walker: *Walker, path: []const u8, waivers: *Waivers) Allocator.Error!score.FileScore {
    const containers = try walker.arena.alloc(score.Container, walker.containers.items.len);
    var total: u32 = 0;
    for (walker.containers.items, containers) |*builder, *container| {
        container.* = try finish_container(walker.arena, builder, waivers);
        total +|= container.score;
    }
    std.mem.sort(score.Container, containers, {}, container_before);
    return .{
        .path = path,
        .score = total,
        .containers = containers,
        .unparsed = try merge_unparsed(walker),
        .waiver_faults = try waivers.finish(),
    };
}

fn finish_container(
    arena: Allocator,
    builder: *const walk.ContainerBuilder,
    waivers: *Waivers,
) Allocator.Error!score.Container {
    const units = try arena.alloc(score.Unit, builder.units.items.len);
    var sum: u32 = 0;
    var max: u32 = 0;
    for (builder.units.items, units) |*from, *unit| {
        // The score of a unit is the sum of its increments, which `Walker.charge` keeps.
        assert(from.score == cost_of(from.increments.items));
        unit.* = .{
            .kind = from.kind,
            .name = from.name,
            .line = from.line,
            .score = from.score,
            .increments = from.increments.items,
        };
        sum +|= from.score;
        max = @max(max, from.score);
    }
    assert(max <= sum);
    std.mem.sort(score.Unit, units, {}, unit_before);
    // After the sort, so that the first unit of a line takes the waiver above it.
    for (units) |*unit| unit.waiver = waivers.take(unit.line);
    return .{
        .kind = builder.kind,
        .name = builder.name,
        .line = builder.line,
        .score = sum,
        .max_unit = max,
        .units = units,
    };
}

fn cost_of(increments: []const score.Increment) u32 {
    var cost: u32 = 0;
    for (increments) |increment| cost +|= increment.cost;
    return cost;
}

/// File order. The scope unit has the line of its container, and comes first on that line.
fn unit_before(_: void, left: score.Unit, right: score.Unit) bool {
    if (left.line != right.line) return left.line < right.line;
    return left.kind == .scope and right.kind != .scope;
}

/// File order. What is outside each other container comes first.
fn container_before(_: void, left: score.Container, right: score.Container) bool {
    if (left.line != right.line) return left.line < right.line;
    return left.kind == .file and right.kind != .file;
}

fn range_before(_: void, left: score.LineRange, right: score.LineRange) bool {
    return left.first < right.first;
}

/// The regions with no score, in file order. Two regions that touch become one.
fn merge_unparsed(walker: *Walker) Allocator.Error![]const score.LineRange {
    const ranges = walker.unparsed.items;
    if (ranges.len == 0) return &.{};
    std.mem.sort(score.LineRange, ranges, {}, range_before);
    var merged: std.ArrayList(score.LineRange) = .empty;
    try merged.append(walker.arena, ranges[0]);
    for (ranges[1..]) |range| {
        const last = &merged.items[merged.items.len - 1];
        if (range.first > last.last + 1) {
            try merged.append(walker.arena, range);
        } else last.last = @max(last.last, range.last);
    }
    return merged.items;
}
