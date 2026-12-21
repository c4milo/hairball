// SPDX-License-Identifier: Apache-2.0

//! Scores one Verilog or SystemVerilog file. The rules are in docs/metric.md, and the section
//! numbers in the comments of this module name its sections.
//!
//! tree-sitter-systemverilog parses the file. One walk over the tree, in file order, charges
//! each construct to the unit that holds it (`score_walker.zig`).
const std = @import("std");
const tree_sitter = @import("tree-sitter");
const prefilter = @import("prefilter");
const tags = @import("score_tags.zig");
const Walker = @import("score_walker.zig").Walker;

pub const constants = @import("constants.zig");

const Allocator = std.mem.Allocator;

extern fn tree_sitter_systemverilog() callconv(.c) *const tree_sitter.Language;

/// One step of the score of a unit.
pub const Increment = struct {
    line: u32,
    cost: u32,
    /// The nesting level that the cost holds. 0 for a construct with no nesting penalty.
    nesting: u32,
    /// The construct: `if`, `else if`, `&&`, `` `ifdef `` and so on.
    what: []const u8,
};

pub const UnitKind = enum {
    always,
    always_ff,
    always_comb,
    always_latch,
    initial,
    final,
    function,
    task,
    assign,
    /// A `constraint` block of a class (section 4.7, V9).
    constraint,
    /// What a container holds outside its other units: generate constructs, `` `ifdef `` and
    /// the expressions of declarations and instances (section 5).
    scope,
};

/// A comment above a unit that accepts its score, up to a number and for a reason
/// (`score_waivers.zig`). It changes no score.
pub const Waiver = struct {
    /// The line that the comment starts on.
    line: u32,
    /// The highest score that it accepts.
    max: u32,
    reason: []const u8,
};

/// A comment that starts like a waiver and is the waiver of no unit.
pub const WaiverFault = struct {
    line: u32,
    cause: Cause,

    pub const Cause = enum {
        /// It does not read `allow`, a number, a comma and a reason.
        unreadable,
        no_reason,
        /// Its line holds code too, so it does not say which side it is about.
        not_alone,
        /// The next line of code starts no unit.
        no_unit,
        /// A waiver above it is for the same unit.
        repeated,
    };
};

/// The smallest thing with a score of its own (section 5).
pub const Unit = struct {
    kind: UnitKind,
    /// The label of the block, the name of the function or task, or the signal that the
    /// assignment drives. Empty when there is none.
    name: []const u8,
    line: u32,
    score: u32,
    increments: []const Increment,
    waiver: ?Waiver = null,
};

pub const ContainerKind = enum { module, interface, program, package, class, checker, file };

/// What the units roll up to (section 5). `file` holds what is outside each other container.
pub const Container = struct {
    kind: ContainerKind,
    name: []const u8,
    line: u32,
    /// The sum of the units.
    score: u32,
    /// The highest score of one unit.
    max_unit: u32,
    units: []const Unit,
};

/// Lines of a file. The first line is 1, and both ends are part of the range.
pub const LineRange = struct { first: u32, last: u32 };

pub const FileScore = struct {
    path: []const u8,
    /// The sum of the containers.
    score: u32,
    containers: []const Container,
    /// The regions that the parser did not read. Nothing in them has a score.
    unparsed: []const LineRange,
    /// In the order of the file.
    waiver_faults: []const WaiverFault = &.{},
};

pub const Error = Allocator.Error || error{
    ParseFailed,
    /// The syntax tree has more than `constants.tree_depth_max` levels.
    TreeTooDeep,
};

/// A parser that scores one file after the other.
pub const Engine = struct {
    gpa: Allocator,
    parser: *tree_sitter.Parser,
    /// The tag of each node kind of the grammar, by kind id.
    tags: []const tags.Tag,

    pub fn init(gpa: Allocator) (Allocator.Error || error{IncompatibleLanguage})!Engine {
        const language = tree_sitter_systemverilog();
        const parser = tree_sitter.Parser.create();
        errdefer parser.destroy();
        try parser.setLanguage(language);
        return .{ .gpa = gpa, .parser = parser, .tags = try tags.table(gpa, language) };
    }

    pub fn deinit(self: *Engine) void {
        self.gpa.free(self.tags);
        self.parser.destroy();
    }

    /// Scores `source`. The result is in `arena`, except `path`, which stays the caller's.
    /// The caller may free `source` after the call.
    ///
    /// The walk takes one frame of the stack for each level of the tree, so the caller needs
    /// `constants.stack_len` bytes of stack. A tree that is deeper than
    /// `constants.tree_depth_max` gives `error.TreeTooDeep` and no score.
    pub fn score(self: *Engine, arena: Allocator, path: []const u8, source: []const u8) Error!FileScore {
        const text = try prefilter.blank_macro_arguments(self.gpa, source);
        defer self.gpa.free(text);
        const tree = self.parser.parseString(text, null) orelse return error.ParseFailed;
        defer tree.destroy();
        const root = tree.rootNode();

        var walker: Walker = .{
            .arena = arena,
            .source = source,
            .tags = self.tags,
            .cursor = root.walk(),
        };
        defer walker.cursor.destroy();
        return walker.run(root, path);
    }
};

test {
    _ = @import("score_tags.zig");
    _ = @import("score_directives.zig");
    _ = @import("score_waivers.zig");
    _ = @import("score_test.zig");
    _ = @import("score_waivers_test.zig");
}
