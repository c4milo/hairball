// SPDX-License-Identifier: Apache-2.0

//! hairball's lint: the conventions of this tree that a parser and a line scanner can check.
//!
//! Run: `zig build lint`, which passes no `--rule`, so every rule registered here runs.
//!
//! The driver and each rule are pepegrillo's. This file holds hairball's configuration of each
//! rule. A finding prints as the Zig compiler prints an error:
//!
//!     path:line:column: error: [rule-name] message
//!
//! This tool is developer tooling. The program never links it.
const std = @import("std");
const pepegrillo = @import("pepegrillo");
const lint = pepegrillo.lint;
const rules = lint.rules;

const zig_files = &.{lint.paths.zig_extension};

/// This file names the words that two rules deny, so those rules do not read it.
const this_file = "tools/lint.zig";

/// determinism: no clock and no random source under `src/`. The same files give the same
/// report on each run, which the stored expected results of the tests need.
const determinism = rules.forbidden_references.Rule(.{
    .name = "determinism",
    .scope = .{ .extensions = zig_files, .include_directories = &.{"src"} },
    .prefixes = &.{
        "std.time",         "std.Random",           "std.crypto.random",
        "std.Io.Clock",     "std.Io.Timestamp.now", "Io.Clock",
        "Io.Timestamp.now",
    },
    .callee_names = &.{
        "fromNow",    "untilNow",    "durationFromNow",   "toClock",
        "toDeadline", "toTimestamp", "toDurationFromNow", "randomSecure",
    },
    .reason = "a report depends on the files that it reads and on nothing else",
});

/// unbounded-loop: a `while (true)` breaks on a named limit.
const unbounded_loop = rules.unbounded_loop.Rule(.{
    .scope = .{ .extensions = zig_files, .include_directories = &.{"src"} },
    .forever = .unless_bounded_break,
    .bound = .{ .segments = &.{"constants"}, .last_segment_suffixes = &.{"_max"} },
});

/// relative-import: a file imports another module by the name build.zig gives it, and never
/// by a path that leaves its own folder.
const relative_import = rules.relative_import.Rule(.{
    .scope = .{ .extensions = zig_files, .include_directories = &.{ "src", "tools" } },
    .mode = .parent_or_absolute,
});

/// markdown: each Markdown file renders on GitHub as written.
const markdown = rules.markdown.Rule(.{
    .scope = .{ .extensions = &.{".md"} },
    .pseudo_list_item = true,
    .fence_language = true,
    .table_columns = true,
    .trailing_whitespace = true,
});

/// file-length: a hand-written file holds 500 lines at most, its tests included.
const file_length = rules.file_length.Rule(.{
    .scope = .{
        .extensions = &.{ ".zig", ".sh" },
        .basenames = &.{"pre-push"},
        .include_directories = &.{ "src", "tools", ".githooks" },
    },
    .message_suffix = "; split the file",
});

/// magic-numbers: a number over 1 has a name. A `constants.zig` is where the names are, and a
/// `_test` file states the numbers that it checks.
const magic_numbers = rules.magic_numbers.Rule(.{
    .scope = .{
        .extensions = zig_files,
        .include_directories = &.{"src"},
        .exclude_basenames = &.{"constants.zig"},
        .exclude_stem_segment = "_test",
    },
});

/// static-alignment: a global of a struct type states its alignment, which Zig 0.16's own
/// x86-64 backend needs to place it right.
const static_alignment = rules.static_alignment.Rule(.{
    .scope = .{ .extensions = zig_files, .include_directories = &.{ "src", "tools" } },
});

/// global-state: no `var` at the top of a file. What a run changes is in a value that the
/// caller holds.
const global_state = rules.global_state.Rule(.{
    .scope = .{ .extensions = zig_files, .include_directories = &.{"src"}, .exclude_stem_segment = "_test" },
});

/// defer-order: a cleanup is registered before a statement that can fail, or what the block
/// took above it is never released.
const defer_order = rules.defer_order.Rule(.{
    .scope = .{ .extensions = zig_files, .include_directories = &.{ "src", "tools" } },
});

/// unreleased-acquire: a folder that a block opens is closed on each path that leaves it.
const unreleased_acquire = rules.unreleased_acquire.Rule(.{
    .scope = .{ .extensions = zig_files, .include_directories = &.{ "src", "tools" } },
    .acquire_prefixes = &.{"open"},
});

/// undefined-fill: a safe build fills a local array set to `undefined` on each call. A file's
/// tests begin at its `const testing = std.testing;`.
const undefined_fill = rules.undefined_fill.Rule(.{
    .scope = .{ .extensions = zig_files, .include_directories = &.{"src"}, .exclude_stem_segment = "_test" },
    .stop_at_testing_import = true,
    // Each is made once a run: the buffers of the two output streams.
    .allowed = &.{
        .{ .path = "src/main.zig", .variable = "out_buffer" },
        .{ .path = "src/main.zig", .variable = "err_buffer" },
    },
});

/// denied-words: no marker of unfinished work, in the code, the scripts or the documents.
const denied_words = rules.denied_words.Rule(.{
    .scope = .{ .extensions = &.{ ".zig", ".md", ".sh" }, .exclude_paths = &.{this_file} },
    .words = &.{ "TODO", "FIXME", "XXX", "HACK" },
    .word_label = "unresolved marker",
});

/// plain-words: the words that this project's writing rules leave out.
const plain_words = rules.denied_words.Rule(.{
    .name = "plain-words",
    .scope = .{ .extensions = &.{ ".zig", ".md", ".sh" }, .exclude_paths = &.{this_file} },
    .words = &.{ "ride", "rides", "riding", "verdict", "verdicts", "genuine", "genuinely", "batteries", "folded" },
    .word_label = "word that the writing rules leave out",
});

/// kept-options-pointer: an `init` copies what it keeps of a `*const` options parameter, so
/// the caller's options may go out of scope after it.
const kept_options_pointer = rules.kept_options_pointer.Rule(.{
    .scope = .{ .extensions = zig_files, .include_directories = &.{"src"} },
});

/// type-function-suffix: a public function that returns a type is named for its thing, never
/// `...Of`.
const type_function_suffix = rules.type_function_suffix.Rule(.{
    .scope = .{ .extensions = zig_files, .include_directories = &.{ "src", "tools" } },
});

/// slow-std: no `std.mem.copyForwards` or `std.mem.copyBackwards`, which copy one byte a step
/// in Zig 0.16; `@memmove` in their place.
const slow_std = rules.slow_std.Rule(.{
    .scope = .{ .extensions = zig_files, .include_directories = &.{ "src", "tools" } },
});

/// standard-terms: a name uses the term that programmers already know, such as `idle_timeout_ns`
/// and not `silence_ns`. The rule holds the list of words.
const standard_terms = rules.standard_terms.Rule(.{ .scope = .{ .extensions = zig_files } });

const registered = .{
    determinism,
    unbounded_loop,
    relative_import,
    markdown,
    file_length,
    magic_numbers,
    static_alignment,
    global_state,
    defer_order,
    unreleased_acquire,
    undefined_fill,
    denied_words,
    plain_words,
    kept_options_pointer,
    type_function_suffix,
    slow_std,
    standard_terms,
};

const Linter = lint.Linter(registered);

pub fn main(init: std.process.Init) !void {
    return Linter.main(init);
}

const testing = std.testing;

test "the registered rules are the rules that this test lists" {
    const expected = [_][]const u8{
        "determinism",    "unbounded-loop",   "relative-import", "markdown",             "file-length",
        "magic-numbers",  "static-alignment", "global-state",    "defer-order",          "unreleased-acquire",
        "undefined-fill", "denied-words",     "plain-words",     "kept-options-pointer", "type-function-suffix",
        "slow-std",       "standard-terms",
    };
    try testing.expectEqual(expected.len, Linter.count);
    inline for (registered, 0..) |rule, index| {
        try testing.expectEqualStrings(expected[index], rule.name);
    }
}

test "the determinism rule refuses a clock under src" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source: [:0]const u8 = "const std = @import(\"std\");\nconst clock = std.time.Instant;\n";
    try testing.expectEqual(1, (try lint.harness.run(arena, determinism, "src/score/score.zig", source)).len);
    try testing.expectEqual(0, (try lint.harness.run(arena, determinism, "tools/lint.zig", source)).len);
}

test "a module is imported by its name" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const reaching: [:0]const u8 = "const score = @import(\"../score/score.zig\");\n";
    const named: [:0]const u8 = "const score = @import(\"score\");\nconst part = @import(\"report_table.zig\");\n";
    try testing.expectEqual(1, (try lint.harness.run(arena, relative_import, "src/report/report.zig", reaching)).len);
    try testing.expectEqual(0, (try lint.harness.run(arena, relative_import, "src/report/report.zig", named)).len);
}
