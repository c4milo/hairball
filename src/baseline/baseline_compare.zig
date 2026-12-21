// SPDX-License-Identifier: Apache-2.0

//! Compares the scores of a run with the lines of a baseline.
//!
//! Both sides are in the order of `baseline.entry_before`. The units that share a key are
//! then next to each other, the highest score first, and so are the lines for that key. Each
//! such group is matched on its own, in three steps:
//!
//! 1. A unit and a line with the same score are a pair. The unit passes and the line holds.
//! 2. What is left is paired by rank: the highest unit with the highest line, and so on. A
//!    unit under its line passes, and the line is stale: the unit got better. A unit over
//!    its line fails: it got worse.
//! 3. A unit with no line fails: it is not in the baseline. A line with no unit is stale.
//!
//! A unit with a waiver takes no line, whatever it scores: the waiver answers for it.
//!
//! Step 1 comes first so that a unit that did not change keeps its line, whatever the other
//! units of its group did. A run passes only when each line holds and each unit has one, so
//! steps 2 and 3 choose what a failed run says, and never whether it fails.
const std = @import("std");
const score = @import("score");
const baseline = @import("baseline.zig");

const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Entry = baseline.Entry;
const Item = baseline.Item;
const Stale = baseline.Stale;

/// The units and the containers of `files` that are over their limits, in the order of
/// `baseline.entry_before`. `paths` has the path of each file from the folder of the
/// baseline file.
pub fn current(
    arena: Allocator,
    files: []const score.FileScore,
    paths: []const []const u8,
    limits: baseline.Limits,
) Allocator.Error![]const Item {
    assert(files.len == paths.len);
    var items: std.ArrayList(Item) = .empty;
    for (files, paths) |*file, path| {
        for (file.containers) |*container| {
            try add_container(arena, &items, .{ .source = file.path, .recorded = path }, container, limits);
        }
    }
    std.mem.sort(Item, items.items, {}, item_before);
    return items.items;
}

/// The two paths of one file: as the run names it, and as a baseline records it.
const Paths = struct {
    source: []const u8,
    recorded: []const u8,
};

fn add_container(
    arena: Allocator,
    items: *std.ArrayList(Item),
    paths: Paths,
    container: *const score.Container,
    limits: baseline.Limits,
) Allocator.Error!void {
    if (baseline.is_over(container.score, limits.container)) {
        try items.append(arena, .{
            .entry = .{
                .path = paths.recorded,
                .container_kind = container.kind,
                .container_name = container.name,
                .unit_kind = null,
                .unit_name = "",
                .score = container.score,
            },
            .address = @intFromPtr(container),
            .source_path = paths.source,
            .line = container.line,
        });
    }
    for (container.units) |*unit| {
        if (!baseline.is_over(unit.score, limits.unit)) continue;
        try items.append(arena, .{
            .entry = .{
                .path = paths.recorded,
                .container_kind = container.kind,
                .container_name = container.name,
                .unit_kind = unit.kind,
                .unit_name = unit.name,
                .score = unit.score,
            },
            .address = @intFromPtr(unit),
            .source_path = paths.source,
            .line = unit.line,
            .has_waiver = unit.waiver != null,
        });
    }
}

fn item_before(_: void, left: Item, right: Item) bool {
    return baseline.entry_before({}, left.entry, right.entry);
}

fn stale_before(_: void, left: Stale, right: Stale) bool {
    return baseline.entry_before({}, left.entry, right.entry);
}

/// Compares `items`, the result of `current`, with `recorded`, the lines of a baseline. Both
/// are in the order of `baseline.entry_before`. The result is in `arena`.
pub fn compare(arena: Allocator, recorded: []const Entry, items: []const Item) Allocator.Error!baseline.Comparison {
    assert(std.sort.isSorted(Entry, recorded, {}, baseline.entry_before));
    assert(std.sort.isSorted(Item, items, {}, item_before));
    var matcher: Matcher = .{ .arena = arena };
    var entry_index: usize = 0;
    var item_index: usize = 0;
    while (entry_index < recorded.len or item_index < items.len) {
        const key = first_key(recorded[entry_index..], items[item_index..]);
        const entry_end = entry_index + entries_with_key(recorded[entry_index..], key);
        const item_end = item_index + items_with_key(items[item_index..], key);
        // The group holds the head of one side or of both, so the walk goes on.
        assert(entry_end > entry_index or item_end > item_index);
        try matcher.match(recorded[entry_index..entry_end], items[item_index..item_end]);
        entry_index = entry_end;
        item_index = item_end;
    }
    std.mem.sort(Stale, matcher.stale.items, {}, stale_before);
    return .{ .allowances = matcher.allowances, .stale = matcher.stale.items };
}

/// The key of the group that comes first: the lower of the two heads. One side has a head.
fn first_key(recorded: []const Entry, items: []const Item) *const Entry {
    assert(recorded.len != 0 or items.len != 0);
    if (recorded.len == 0) return &items[0].entry;
    if (items.len == 0) return &recorded[0];
    return if (baseline.key_order(&recorded[0], &items[0].entry) == .gt) &items[0].entry else &recorded[0];
}

/// How many of the first lines of `recorded` have the key of `key`.
fn entries_with_key(recorded: []const Entry, key: *const Entry) usize {
    for (recorded, 0..) |*entry, index| {
        if (baseline.key_order(entry, key) != .eq) return index;
    }
    return recorded.len;
}

/// How many of the first units of `items` have the key of `key`.
fn items_with_key(items: []const Item, key: *const Entry) usize {
    for (items, 0..) |*item, index| {
        if (baseline.key_order(&item.entry, key) != .eq) return index;
    }
    return items.len;
}

/// Matches one group after the other and keeps what the comparison holds.
const Matcher = struct {
    arena: Allocator,
    allowances: std.AutoHashMapUnmanaged(usize, u32) = .empty,
    stale: std.ArrayList(Stale) = .empty,

    /// Matches the lines and the units of one key. Both have the highest score first.
    fn match(matcher: *Matcher, recorded: []const Entry, items: []const Item) Allocator.Error!void {
        var open_entries: std.ArrayList(Entry) = .empty;
        var open_items: std.ArrayList(Item) = .empty;
        var counted: std.ArrayList(Item) = .empty;
        for (items) |item| {
            if (!item.has_waiver) try counted.append(matcher.arena, item);
        }
        try matcher.pair_equal(recorded, counted.items, &open_entries, &open_items);
        try matcher.pair_rest(open_entries.items, open_items.items, counted.items.len != items.len);
    }

    /// Step 1. What finds no pair goes to `open_entries` and `open_items`, the highest score
    /// first. No score is then in both.
    fn pair_equal(
        matcher: *Matcher,
        recorded: []const Entry,
        items: []const Item,
        open_entries: *std.ArrayList(Entry),
        open_items: *std.ArrayList(Item),
    ) Allocator.Error!void {
        var entry_index: usize = 0;
        var item_index: usize = 0;
        while (entry_index < recorded.len and item_index < items.len) {
            const entry = &recorded[entry_index];
            const item = &items[item_index];
            if (entry.score == item.entry.score) {
                try matcher.allowances.put(matcher.arena, item.address, entry.score);
                entry_index += 1;
                item_index += 1;
            } else if (entry.score > item.entry.score) {
                try open_entries.append(matcher.arena, entry.*);
                entry_index += 1;
            } else {
                try open_items.append(matcher.arena, item.*);
                item_index += 1;
            }
        }
        try open_entries.appendSlice(matcher.arena, recorded[entry_index..]);
        try open_items.appendSlice(matcher.arena, items[item_index..]);
    }

    /// Steps 2 and 3, over what step 1 left. No score is in both, so no pair is equal.
    /// `has_waiver` says that a unit of the group has a waiver.
    fn pair_rest(
        matcher: *Matcher,
        entries: []const Entry,
        items: []const Item,
        has_waiver: bool,
    ) Allocator.Error!void {
        const pairs = @min(entries.len, items.len);
        for (entries[0..pairs], items[0..pairs]) |entry, *item| {
            assert(entry.score != item.entry.score);
            try matcher.allowances.put(matcher.arena, item.address, entry.score);
            if (entry.score < item.entry.score) continue;
            try matcher.stale.append(matcher.arena, .{ .entry = entry, .now = item.* });
        }
        for (entries[pairs..]) |entry| {
            try matcher.stale.append(matcher.arena, .{ .entry = entry, .now = null, .has_waiver = has_waiver });
        }
    }
};
