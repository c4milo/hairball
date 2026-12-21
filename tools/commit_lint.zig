// SPDX-License-Identifier: Apache-2.0

//! The commit-message linter: pepegrillo's linter under hairball's configuration. A subject
//! is a Conventional Commit, `type(scope): description`, and the scope is optional.
//!
//! Run: `zig build lint-commits`, which checks `origin/main..HEAD`. `.githooks/pre-push` runs
//! the installed binary on each push.
const std = @import("std");
const pepegrillo = @import("pepegrillo");

/// The scopes a subject may name: each module of build.zig, then the other parts of the tree.
pub const module_scopes = [_][]const u8{
    "prefilter", "score", "baseline", "report", "cli", "metric", "tools", "build", "hooks",
    "testdata",
};

/// First words that describe the commit when they must command it.
const third_person_forms = [_][]const u8{
    "adds",    "fixes", "updates", "removes", "implements", "splits",
    "renames", "moves", "makes",   "drops",   "lands",      "keeps",
};

/// Commands whose spelling ends in `ed` or `ing`. The linter reads the end of a word and not
/// its grammar, so without this list it refuses `seed the property`.
const imperative_exceptions = [_][]const u8{
    "bring",  "embed", "seed", "speed", "feed", "exceed", "proceed", "succeed", "shed", "ring",
    "string",
};

/// The keys a trailer may have. `Co-Authored-By` is not one of them: a commit names no AI
/// tool.
const trailer_keys = [_][]const u8{ "Signed-off-by", "Reviewed-by", "Refs", "Closes" };

pub const config: pepegrillo.commit.Config = .{
    .scope_admits_digits = false,
    .known_scopes = &module_scopes,
    .unknown_scope_reason = "is not a part of hairball that tools/commit_lint.zig lists",
    .third_person_forms = &third_person_forms,
    .imperative_exceptions = &imperative_exceptions,
    .trailer_keys = &trailer_keys,
};

pub fn main(init: std.process.Init) !void {
    return pepegrillo.commit.main(init, config);
}

const testing = std.testing;
const commit = pepegrillo.commit;
const Severity = @TypeOf(config.unknown_scope_severity);

/// Lints `text` under hairball's configuration and returns how many findings are errors.
fn error_count(text: []const u8) !usize {
    return finding_count(text, .@"error");
}

/// Lints `text` under hairball's configuration and returns how many findings are of `severity`.
fn finding_count(text: []const u8, severity: Severity) !usize {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var findings: commit.Findings = .{ .arena = arena, .findings_max = config.findings_max };
    try commit.lint_message_text(arena, config, &findings, "message", text);
    var count: usize = 0;
    for (findings.items.items) |finding| {
        if (finding.severity == severity) count += 1;
    }
    return count;
}

test "a commit in the form that CONTRIBUTING.md asks for passes" {
    try testing.expectEqual(0, try error_count("feat(score): count runs of logical operators\n\nA run costs 1, as docs/metric.md says.\n"));
    try testing.expectEqual(0, try error_count("docs: add the metric definition\n"));
}

test "a subject that describes, a final period and a long subject are refused" {
    try testing.expect(try error_count("feat(score): adds the reset frame\n") > 0);
    try testing.expect(try error_count("feat(score): add the reset frame.\n") > 0);
    try testing.expect(try error_count("feat(score): " ++ "add the reset frame " ** 4 ++ "\n") > 0);
}

test "a scope that is not a part of hairball draws a warning, and the push goes on" {
    try testing.expectEqual(1, try finding_count("feat(parser): add the grammar\n", .warning));
    try testing.expectEqual(0, try error_count("feat(parser): add the grammar\n"));
}

test "no trailer names an AI tool" {
    for (trailer_keys) |key| try testing.expect(!std.mem.eql(u8, key, "Co-Authored-By"));
}
