// SPDX-License-Identifier: Apache-2.0

//! hairball's build: the program, its modules and the checks.
//!
//! - `zig build` builds `zig-out/bin/hairball`. `-Drelease` builds ReleaseSafe.
//! - `zig build run -- <arguments>` runs it.
//! - `zig build test` runs the lint, the format check, the hook check, each module's tests,
//!   the tools' own tests and a check of the built program. `zig build test-<module>` runs the tests of one module alone.
//!   `-Dupdate-golden` writes the files of testdata/expected again from what the program prints.
//! - `zig build lint-commits` checks the commit messages of `origin/main..HEAD`, and
//!   `-Dcommit-range=<range>` picks another range. `zig build hooks` points this clone's
//!   core.hooksPath at .githooks.
//!
//! The tools take pepegrillo, a lazy package in build.zig.zon, which the program never links.
const std = @import("std");
const score_constants = @import("src/score/constants.zig");

/// The version that `hairball --version` and the JSON report print. build.zig.zon is the one
/// place that states it.
const version: []const u8 = @import("build.zig.zon").version;

/// The cognitive-complexity threshold of a function and of a `test` block. Never raised: a
/// function over it is split.
const cognitive_complexity_max = "15";

/// Every directory `zig build lint` scores and `zig build fmt` checks, beside build.zig itself.
const source_directories = [_][]const u8{ "src", "tools" };

/// Every directory and file the rules of tools/lint.zig read.
const lint_rule_directories = [_][]const u8{ "src", "tools", "docs", ".githooks" };
const lint_rule_files = [_][]const u8{ "build.zig", "README.md" };

/// Every tool whose own tests `zig build test` runs.
const tool_test_roots = [_][]const u8{ "tools/lint.zig", "tools/commit_lint.zig" };

/// The git revision range `zig build lint-commits` checks when `-Dcommit-range` names none.
const commit_lint_range = "origin/main..HEAD";

/// The directory `zig build hooks` points this clone's core.hooksPath at, and its pre-push
/// hook: a copy of pepegrillo's, which `zig build test` compares byte for byte.
const hooks_directory = ".githooks";
const pre_push_hook = hooks_directory ++ "/pre-push";

/// The modules of the program, in the order of their imports.
const Graph = struct {
    prefilter: *std.Build.Module,
    score: *std.Build.Module,
    report: *std.Build.Module,
    cli: *std.Build.Module,
    program: *std.Build.Module,

    const Entry = struct { name: []const u8, module: *std.Build.Module };

    /// The modules that have tests.
    fn tested(graph: *const Graph) [4]Entry {
        return .{
            .{ .name = "prefilter", .module = graph.prefilter },
            .{ .name = "score", .module = graph.score },
            .{ .name = "report", .module = graph.report },
            .{ .name = "cli", .module = graph.cli },
        };
    }
};

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{ .preferred_optimize_mode = .ReleaseSafe });
    const update_golden = b.option(bool, "update-golden", "Write testdata/expected again from what the program prints") orelse false;

    const graph = add_modules(b, target, optimize, update_golden);

    const hairball = b.addExecutable(.{ .name = "hairball", .root_module = graph.program });
    // The walk of the deepest tree that hairball scores needs this much stack.
    hairball.stack_size = score_constants.stack_len;
    b.installArtifact(hairball);

    const run = b.addRunArtifact(hairball);
    run.step.dependOn(b.getInstallStep());
    if (b.args) |arguments| run.addArgs(arguments);
    b.step("run", "Run hairball").dependOn(&run.step);

    // A project that depends on hairball needs the program and its modules, and no check.
    if (b.pkg_hash.len != 0) return;

    const test_step = b.step("test", "Run the lint, the format check and every test");
    for (graph.tested()) |entry| {
        const module_test_binary = b.addTest(.{ .name = entry.name, .root_module = entry.module });
        module_test_binary.stack_size = score_constants.stack_len;
        const module_tests = b.addRunArtifact(module_test_binary);
        // The tests read testdata/ from the root of the project, and `-Dupdate-golden` writes
        // there, so a cached result is never right.
        module_tests.setCwd(b.path("."));
        module_tests.has_side_effects = true;
        test_step.dependOn(&module_tests.step);
        b.step(b.fmt("test-{s}", .{entry.name}), b.fmt("Run the {s} tests alone", .{entry.name})).dependOn(&module_tests.step);
    }

    test_step.dependOn(add_program_check(b, hairball));

    const fmt = b.addFmt(.{ .paths = &(.{"build.zig"} ++ source_directories), .check = true });
    b.step("fmt", "Check the format of every Zig source").dependOn(&fmt.step);
    test_step.dependOn(&fmt.step);

    const pepegrillo_dependency = b.lazyDependency("pepegrillo", .{}) orelse return;
    const pepegrillo = pepegrillo_dependency.module("pepegrillo");

    test_step.dependOn(add_lint_step(b, pepegrillo));
    for (tool_test_roots) |root| {
        const tool_tests = b.addTest(.{ .name = std.fs.path.stem(root), .root_module = tool_module(b, pepegrillo, root) });
        test_step.dependOn(&b.addRunArtifact(tool_tests).step);
    }
    test_step.dependOn(add_hook_check_step(b, pepegrillo_dependency));
    add_commit_lint_step(b, pepegrillo);
    add_hooks_step(b);

    const pepegrillo_build = b.lazyImport(@This(), "pepegrillo") orelse return;
    pepegrillo_build.add_guide_step(b, pepegrillo_dependency);
}

/// The module graph. Each module imports the others by name, so no file reaches into the
/// folder of another module.
fn add_modules(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    update_golden: bool,
) Graph {
    const tree_sitter = b.dependency("tree_sitter", .{ .target = target, .optimize = optimize }).module("tree_sitter");
    // stdx builds in Debug or in ReleaseSafe.
    const stdx = b.dependency("stdx", .{ .target = target, .release = optimize != .Debug }).module("stdx");

    const options = b.addOptions();
    options.addOption([]const u8, "version", version);
    options.addOption(bool, "update_golden", update_golden);

    const prefilter = b.createModule(.{
        .root_source_file = b.path("src/prefilter/prefilter.zig"),
        .target = target,
        .optimize = optimize,
    });

    const score = b.createModule(.{
        .root_source_file = b.path("src/score/score.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "tree-sitter", .module = tree_sitter },
            .{ .name = "prefilter", .module = prefilter },
        },
    });
    score.linkLibrary(add_grammar(b, target));

    const report = b.createModule(.{
        .root_source_file = b.path("src/report/report.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "score", .module = score }},
    });

    const cli = b.createModule(.{
        .root_source_file = b.path("src/cli/cli.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "score", .module = score },
            .{ .name = "report", .module = report },
            .{ .name = "stdx", .module = stdx },
            .{ .name = "build_options", .module = options.createModule() },
        },
    });

    const program = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "cli", .module = cli },
            .{ .name = "stdx", .module = stdx },
        },
    });

    return .{ .prefilter = prefilter, .score = score, .report = report, .cli = cli, .program = program };
}

/// The SystemVerilog grammar of tree-sitter: one generated C file of tables, about 65 MB. It
/// is a library of its own so that it compiles once, and always with optimization, since a
/// parser without it is slow.
fn add_grammar(b: *std.Build, target: std.Build.ResolvedTarget) *std.Build.Step.Compile {
    const grammar = b.dependency("tree_sitter_systemverilog", .{});
    const module = b.createModule(.{ .target = target, .optimize = .ReleaseFast, .link_libc = true });
    module.addIncludePath(grammar.path("src"));
    module.addCSourceFile(.{ .file = grammar.path("src/parser.c"), .flags = &.{"-std=c11"} });
    return b.addLibrary(.{ .name = "tree-sitter-systemverilog", .linkage = .static, .root_module = module });
}

/// `zig build program-check`: runs the built program, which the tests of the modules do not
/// reach: src/main.zig, its exit status and its writes to a file.
fn add_program_check(b: *std.Build, hairball: *std.Build.Step.Compile) *std.Build.Step {
    const version_run = b.addRunArtifact(hairball);
    version_run.addArg("--version");
    version_run.expectStdOutEqual("hairball " ++ version ++ "\n");

    const limit_run = b.addRunArtifact(hairball);
    limit_run.setCwd(b.path("."));
    limit_run.addArgs(&.{ "--threshold", "9", "testdata/snippets" });
    limit_run.expectExitCode(1);
    limit_run.addCheck(.{ .expect_stdout_match = "[unit-score] always_ff in module nested_ifs scored 10 (max 9)" });

    // Two runs that append to one file leave two lines in it.
    const append_run = b.addSystemCommand(&.{ "sh", "-c", "\"$1\" --version > \"$2\" && \"$1\" --version >> \"$2\" && grep -c hairball \"$2\"", "sh" });
    append_run.addArtifactArg(hairball);
    _ = append_run.addOutputFileArg("appended.txt");
    append_run.expectStdOutEqual("2\n");

    const step = b.step("program-check", "Run the built program and check what it prints");
    step.dependOn(&version_run.step);
    step.dependOn(&limit_run.step);
    step.dependOn(&append_run.step);
    return step;
}

/// A host module that imports `pepegrillo`, compiled in Debug: each tool, and nothing else.
fn tool_module(b: *std.Build, pepegrillo: *std.Build.Module, root_source_file: []const u8) *std.Build.Module {
    const module = b.createModule(.{
        .root_source_file = b.path(root_source_file),
        .target = b.graph.host,
        .optimize = .Debug,
    });
    module.addImport("pepegrillo", pepegrillo);
    return module;
}

/// `zig build lint`: the cognitive-complexity score, then the rules of tools/lint.zig.
fn add_lint_step(b: *std.Build, pepegrillo: *std.Build.Module) *std.Build.Step {
    const complexity = b.addExecutable(.{
        .name = "cognitive_complexity",
        .root_module = tool_module(b, pepegrillo, "tools/cognitive_complexity.zig"),
    });
    const complexity_run = b.addRunArtifact(complexity);
    complexity_run.addArgs(&.{ "--max", cognitive_complexity_max });
    complexity_run.addFileArg(b.path("build.zig"));
    for (source_directories) |directory| complexity_run.addDirectoryArg(b.path(directory));

    const rules = b.addExecutable(.{ .name = "lint", .root_module = tool_module(b, pepegrillo, "tools/lint.zig") });
    const rules_run = b.addRunArtifact(rules);
    // The paths are relative to the root of the project, so that a rule's scope can name `src`.
    rules_run.setCwd(b.path("."));
    rules_run.addArgs(&lint_rule_directories);
    rules_run.addArgs(&lint_rule_files);
    rules_run.has_side_effects = true;
    rules_run.step.dependOn(&complexity_run.step);

    const step = b.step("lint", "Score cognitive complexity, then run the rules of tools/lint.zig");
    step.dependOn(&rules_run.step);
    return step;
}

/// `zig build hook-check`: .githooks/pre-push must equal the hook of the pinned pepegrillo.
/// After a pepegrillo bump, copy the new hook over it.
fn add_hook_check_step(b: *std.Build, pepegrillo: *std.Build.Dependency) *std.Build.Step {
    const compare = b.addSystemCommand(&.{"cmp"});
    compare.addFileArg(pepegrillo.path("hooks/pre-push"));
    compare.addFileArg(b.path(pre_push_hook));
    const step = b.step("hook-check", "Require " ++ pre_push_hook ++ " to equal pepegrillo's hook");
    step.dependOn(&compare.step);
    return step;
}

/// `zig build lint-commits`: the commit rules over the commits this branch adds.
/// `zig build install-commit-lint` installs the linter alone, which .githooks/pre-push runs.
fn add_commit_lint_step(b: *std.Build, pepegrillo: *std.Build.Module) void {
    const range = b.option([]const u8, "commit-range", "The git revision range that lint-commits checks") orelse commit_lint_range;
    const tool = b.addExecutable(.{
        .name = "commit_lint",
        .root_module = tool_module(b, pepegrillo, "tools/commit_lint.zig"),
    });
    const install_tool = b.addInstallArtifact(tool, .{});
    b.getInstallStep().dependOn(&install_tool.step);
    b.step("install-commit-lint", "Install the commit-message linter alone").dependOn(&install_tool.step);
    const run = b.addRunArtifact(tool);
    run.addArgs(&.{ "--range", range });
    b.step("lint-commits", "Check the commit messages this branch adds").dependOn(&run.step);
}

fn add_hooks_step(b: *std.Build) void {
    const run = b.addSystemCommand(&.{ "git", "config", "core.hooksPath", hooks_directory });
    b.step("hooks", "Point this clone's core.hooksPath at " ++ hooks_directory).dependOn(&run.step);
}
