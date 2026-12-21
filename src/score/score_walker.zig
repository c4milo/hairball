// SPDX-License-Identifier: Apache-2.0

//! The walk over the tree of one file: where the cursor is, which unit takes a charge, and
//! which function reads each node kind. The functions that read the constructs of
//! docs/metric.md are in the files beside this one.
const std = @import("std");
const tree_sitter = @import("tree-sitter");
const score = @import("score.zig");
const tags = @import("score_tags.zig");
const constants = @import("constants.zig");
const units = @import("score_units.zig");
const branches = @import("score_branches.zig");
const expressions = @import("score_expressions.zig");
const generate = @import("score_generate.zig");
const directives = @import("score_directives.zig");
const verification = @import("score_verification.zig");
const constraints = @import("score_constraints.zig");
const result = @import("score_result.zig");
const Waivers = @import("score_waivers.zig").Waivers;

const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Node = tree_sitter.Node;
const Tag = tags.Tag;
const Error = score.Error;

/// The state of one run of logical operators (section 4.3).
pub const Run = struct { last: tags.Logic = .none };

/// A message from a node to one node below it: "you go on with the chain that I started". The
/// sender finds the receiver by a look ahead, and the receiver takes the message when the walk
/// reaches it. The kind of the receiver says which chain it is: an `if` after an `else`, a
/// `? :` that is the false side of another, or an operand of a run of logical operators, which
/// gets the `run` to go on with.
pub const Pending = struct {
    node: Node,
    run: ?*Run = null,
};

pub const UnitBuilder = struct {
    kind: score.UnitKind,
    name: []const u8,
    line: u32,
    score: u32 = 0,
    increments: std.ArrayList(score.Increment) = .empty,
    /// Whether the unit paid for a call to itself (section 4.4).
    recursion_charged: bool = false,
};

pub const ContainerBuilder = struct {
    kind: score.ContainerKind,
    name: []const u8,
    line: u32,
    units: std.ArrayList(UnitBuilder) = .empty,
    /// The index of the unit of kind `scope`, when the container has one.
    scope_unit: ?u32 = null,
};

/// A unit, by the index of its container and its index in it.
pub const UnitReference = struct { container: u32, unit: u32 };

pub const Walker = struct {
    arena: Allocator,
    /// The file as written. The names of units are read from it.
    source: []const u8,
    tags: []const Tag,
    /// On the node that the walk reads.
    cursor: tree_sitter.TreeCursor,
    /// How many levels of the tree the walk is in: 1 at the root, 0 outside the walk.
    depth: u32 = 0,

    containers: std.ArrayList(ContainerBuilder) = .empty,
    /// The containers around the node that the walk reads, outermost first.
    open_containers: std.ArrayList(u32) = .empty,
    file_container: ?u32 = null,
    unit: ?UnitReference = null,
    in_continuous_assign: bool = false,
    /// Whether the walk is in the block of a constraint, where `a -> b` is an `if` (V9).
    in_constraint: bool = false,

    /// How many `` `ifdef `` are open at the node that the walk reads.
    directive_depth: u32 = 0,
    /// The include guard of the file, when it has one.
    guard: ?directives.Guard = null,

    /// The `if` that is the reset frame of the block that the walk is in (section 4.5).
    frame: ?Node = null,
    pending: ?Pending = null,
    /// The directives that the parser read as the end of an `if`. Each one comes after that
    /// `if` in the file, so the walk charges it at the node that it reaches next
    /// (`directives.charge_trailing`).
    trailing: std.ArrayList(Node) = .empty,

    unparsed: std.ArrayList(score.LineRange) = .empty,

    /// Walks the tree under `root` and returns the score of the file.
    pub fn run(self: *Walker, root: Node, path: []const u8) Error!score.FileScore {
        assert(self.depth == 0);
        try directives.find_include_guard(self);
        self.cursor.reset(root);
        try self.visit(root, 0, false);
        assert(self.depth == 0);
        // A directive that still waits is the last thing in the file.
        if (self.trailing.items.len != 0) try directives.charge_trailing(self, 0);
        // The walk closed each container and each unit that it opened.
        assert(self.open_containers.items.len == 0);
        assert(self.unit == null);
        assert(!self.in_continuous_assign);
        assert(!self.in_constraint);
        var waivers = try Waivers.read(self, root);
        return result.finish(self, path, &waivers);
    }

    // The tree.

    pub fn first_child(self: *Walker) ?Node {
        return if (self.cursor.gotoFirstChild()) self.cursor.node() else null;
    }

    /// The next child. After the last child the cursor goes back to the parent, so a loop over
    /// children runs to its end.
    pub fn next_child(self: *Walker) ?Node {
        if (self.cursor.gotoNextSibling()) return self.cursor.node();
        _ = self.cursor.gotoParent();
        return null;
    }

    pub fn tag_of(self: *const Walker, node: Node) Tag {
        const id = node.kindId();
        return if (id < self.tags.len) self.tags[id] else .other;
    }

    pub fn text(self: *const Walker, node: Node) []const u8 {
        return self.source[node.startByte()..node.endByte()];
    }

    /// The one named child of `node`. A comment does not count.
    pub fn only_named_child(self: *const Walker, node: Node) ?Node {
        var found: ?Node = null;
        var index: u32 = 0;
        while (index < node.namedChildCount()) : (index += 1) {
            const child = node.namedChild(index) orelse continue;
            if (self.tag_of(child) == .comment) continue;
            if (found != null) return null;
            found = child;
        }
        return found;
    }

    /// The first named child of `node` with the tag `tag`.
    pub fn child_with_tag(self: *const Walker, node: Node, tag: Tag) ?Node {
        var index: u32 = 0;
        while (index < node.namedChildCount()) : (index += 1) {
            const child = node.namedChild(index) orelse continue;
            if (self.tag_of(child) == tag) return child;
        }
        return null;
    }

    /// The expression inside the parentheses and the wrappers that `node` starts with.
    pub fn unwrap(self: *const Walker, node: Node) Node {
        var current = node;
        var steps: u32 = 0;
        while (steps < constants.wrapper_depth_max) : (steps += 1) {
            if (!self.holds_one_expression(current)) return current;
            current = self.only_named_child(current) orelse return current;
        }
        return current;
    }

    fn holds_one_expression(self: *const Walker, node: Node) bool {
        return switch (self.tag_of(node)) {
            .expression => node.childByFieldName("operator") == null,
            .wrapper, .case_expression => true,
            .primary => is_parenthesized(node),
            else => false,
        };
    }

    /// Whether `node` is a number or another literal, with or without parentheses.
    pub fn is_literal(self: *const Walker, node: Node) bool {
        const inner = self.unwrap(node);
        if (self.tag_of(inner) != .primary) return false;
        const only = self.only_named_child(inner) orelse return false;
        return std.mem.eql(u8, only.kind(), "primary_literal");
    }

    // The score.

    pub fn unit_pointer(self: *Walker, reference: UnitReference) *UnitBuilder {
        return &self.containers.items[reference.container].units.items[reference.unit];
    }

    fn current_container(self: *Walker) Allocator.Error!u32 {
        if (self.open_containers.getLastOrNull()) |index| return index;
        if (self.file_container) |index| return index;
        const index: u32 = @intCast(self.containers.items.len);
        try self.containers.append(self.arena, .{ .kind = .file, .name = "", .line = 1 });
        self.file_container = index;
        return index;
    }

    fn add_unit(self: *Walker, kind: score.UnitKind, name: []const u8, line: u32) Allocator.Error!UnitReference {
        const container = try self.current_container();
        const list = &self.containers.items[container].units;
        try list.append(self.arena, .{ .kind = kind, .name = name, .line = line });
        return .{ .container = container, .unit = @intCast(list.items.len - 1) };
    }

    /// Starts a unit. Returns the unit that was open, which `close_unit` takes.
    pub fn open_unit(self: *Walker, kind: score.UnitKind, name: []const u8, line: u32) Allocator.Error!?UnitReference {
        const before = self.unit;
        self.unit = try self.add_unit(kind, name, line);
        return before;
    }

    pub fn close_unit(self: *Walker, before: ?UnitReference) void {
        self.unit = before;
    }

    /// The unit that takes what is outside each other unit of the container (section 5).
    fn scope_unit(self: *Walker) Allocator.Error!UnitReference {
        const container = try self.current_container();
        if (self.containers.items[container].scope_unit) |unit| {
            return .{ .container = container, .unit = unit };
        }
        const reference = try self.add_unit(.scope, "", self.containers.items[container].line);
        self.containers.items[container].scope_unit = reference.unit;
        return reference;
    }

    fn charge(self: *Walker, line: u32, cost: u32, nesting: u32, what: []const u8) Allocator.Error!void {
        // A charge is 1 and its nesting penalty. A note is free.
        if (cost != 0) assert(cost == 1 + nesting);
        if (cost == 0) assert(nesting == 0);
        const reference = self.unit orelse try self.scope_unit();
        const unit = self.unit_pointer(reference);
        // A score stops at the largest number of its type.
        unit.score +|= cost;
        try unit.increments.append(self.arena, .{ .line = line, .cost = cost, .nesting = nesting, .what = what });
    }

    /// +1, and +1 for each level of nesting. An open `` `ifdef `` is a level too (section 4.6,
    /// V5).
    pub fn structural(self: *Walker, line: u32, nesting: u32, what: []const u8) Allocator.Error!void {
        const level = nesting + self.directive_depth;
        try self.charge(line, 1 + level, level, what);
    }

    /// +1 with no nesting penalty.
    pub fn flat(self: *Walker, line: u32, what: []const u8) Allocator.Error!void {
        try self.charge(line, 1, 0, what);
    }

    /// Records a construct that is free, so that the report says why it is.
    pub fn note(self: *Walker, line: u32, what: []const u8) Allocator.Error!void {
        if (self.unit != null) try self.charge(line, 0, 0, what);
    }

    pub fn add_unparsed(self: *Walker, node: Node) Allocator.Error!void {
        const start = node.startPoint();
        var end = node.endPoint();
        // A region that ends at the start of a line does not hold that line.
        if (end.column == 0 and end.row > start.row) end.row -= 1;
        try self.unparsed.append(self.arena, .{ .first = start.row + 1, .last = end.row + 1 });
    }

    /// Copies a name out of the source as `single_spaced` does, cut at `constants.name_len_max`
    /// bytes.
    pub fn clean_name(self: *Walker, raw: []const u8) Allocator.Error![]const u8 {
        const name = try self.single_spaced(raw);
        if (name.len <= constants.name_len_max) return name;
        return std.mem.concat(self.arena, u8, &.{ name[0..constants.name_len_max], constants.name_cut_mark });
    }

    /// Copies text out of the source, with one space for each run of white space.
    pub fn single_spaced(self: *Walker, raw: []const u8) Allocator.Error![]const u8 {
        var copy: std.ArrayList(u8) = .empty;
        var words = std.mem.tokenizeAny(u8, raw, " \t\r\n");
        while (words.next()) |word| {
            if (copy.items.len != 0) try copy.append(self.arena, ' ');
            try copy.appendSlice(self.arena, word);
        }
        return copy.items;
    }

    /// Takes the message that waits for `node`.
    pub fn take_pending(self: *Walker, node: Node) ?Pending {
        const pending = self.pending orelse return null;
        if (!pending.node.eql(node)) return null;
        self.pending = null;
        return pending;
    }

    /// Whether `node` is the reset frame of the block. The frame is taken once.
    pub fn take_frame(self: *Walker, node: Node) bool {
        const frame = self.frame orelse return false;
        if (!frame.eql(node)) return false;
        self.frame = null;
        return true;
    }

    // The walk.

    /// Visits each child of the node that the cursor is on.
    pub fn children(self: *Walker, nesting: u32, in_condition: bool) Error!void {
        var next = self.first_child();
        while (next) |child| : (next = self.next_child()) try self.visit(child, nesting, in_condition);
    }

    /// Visits each child of the node that the cursor is on. A child with the tag `body` is one
    /// level deeper and is no condition. Each other child gets `in_condition`.
    pub fn children_with_body(
        self: *Walker,
        nesting: u32,
        body: Tag,
        in_condition: bool,
    ) Error!void {
        assert(body == .statement or body == .generate_block);
        var next = self.first_child();
        while (next) |child| : (next = self.next_child()) {
            if (self.tag_of(child) == body) {
                try self.visit(child, nesting + 1, false);
            } else try self.visit(child, nesting, in_condition);
        }
    }

    /// Visits `node`, which the cursor is on. `nesting` is the level of the code around it.
    /// `in_condition` says that `node` is the test of a condition, where `&` and `|` count
    /// (section 4.3, V3).
    pub fn visit(self: *Walker, node: Node, nesting: u32, in_condition: bool) Error!void {
        // Each level of the tree takes a frame of the stack, so the depth has a limit.
        if (self.depth == constants.tree_depth_max) return error.TreeTooDeep;
        self.depth += 1;
        defer self.depth -= 1;
        // The nesting grows by 1 a level at most.
        assert(nesting < self.depth);

        const tag = self.tag_of(node);
        // A comment can come between a directive that waits and the code after it.
        if (tag != .comment and self.trailing.items.len != 0) {
            try directives.charge_trailing(self, nesting);
        }

        if (node.isError()) return directives.unparsed_region(self, node);
        if (node.isMissing()) return self.add_unparsed(node);

        switch (tag) {
            .comment, .macro_definition => {},
            .skipped => directives.depth_only(self),
            .directive => try directives.directive(self, node, nesting),

            .module => try units.container(self, node, nesting, .module),
            .interface => try units.container(self, node, nesting, .interface),
            .program => try units.container(self, node, nesting, .program),
            .package => try units.container(self, node, nesting, .package),
            .class => try units.container(self, node, nesting, .class),
            .checker => try units.container(self, node, nesting, .checker),

            .always => try units.always(self, node, nesting),
            .initial => try units.block(self, node, nesting, .initial, ""),
            .final => try units.block(self, node, nesting, .final, ""),
            .function => try units.subroutine(self, node, nesting, .function),
            .task => try units.subroutine(self, node, nesting, .task),
            .constructor => try units.block(self, node, nesting, .function, "new"),
            .continuous_assign => try units.continuous_assign(self, nesting),
            .assignment => try units.assignment(self, node, nesting),
            .net_declaration_assignment => try units.net_declaration_assignment(self, node, nesting),

            .conditional_statement => try branches.if_statement(self, node, nesting),
            .case_statement => try branches.case_statement(self, nesting),
            .loop_statement => try branches.loop_statement(self, nesting),
            .par_block => try branches.fork(self, nesting),
            // 4.4: a jump to a label.
            .disable_statement => try self.flat(line_of(node), "disable"),
            .tf_call => try branches.call(self, node, nesting),

            .assertion => try verification.assertion(self, nesting),
            .randcase => try verification.randcase(self, nesting),
            .rs_production => try verification.production(self, node, nesting),
            .rs_branch => try verification.production_branch(self, nesting),
            .constraint => try constraints.declaration(self, node, nesting),
            .constraint_block => try constraints.block(self, nesting),
            .constraint_expression => try constraints.expression(self, node, nesting),

            .if_generate => try generate.if_generate(self, node, nesting),
            .loop_generate => try generate.loop_generate(self, nesting),
            .case_generate => try generate.case_generate(self, nesting),

            .conditional_expression => try expressions.ternary(self, node, nesting),
            .expression => try expressions.expression(self, node, nesting, in_condition),
            .wrapper, .case_expression => try self.children(nesting, in_condition),
            .primary => try self.children(nesting, in_condition and is_parenthesized(node)),

            .other,
            .always_keyword,
            .statement,
            .timing_control,
            .edge_identifier,
            .seq_block,
            .case_keyword,
            .case_item,
            .action_block,
            .constraint_set,
            .randcase_item,
            .generate_block,
            .conditional_generate,
            .case_generate_item,
            => try self.children(nesting, false),
        }
    }
};

pub fn line_of(node: Node) u32 {
    return node.startPoint().row + 1;
}

/// Whether `node` starts with a `(`, as a parenthesized expression does.
pub fn is_parenthesized(node: Node) bool {
    const first = node.child(0) orelse return false;
    return is_token(first, "(");
}

/// Whether `node` is the token `token`.
pub fn is_token(node: Node, token: []const u8) bool {
    assert(token.len != 0);
    return !node.isNamed() and std.mem.eql(u8, node.kind(), token);
}

/// The first child of `node` that is the token `token`.
pub fn child_token(node: Node, token: []const u8) ?Node {
    var index: u32 = 0;
    while (index < node.childCount()) : (index += 1) {
        const child = node.child(index) orelse continue;
        if (is_token(child, token)) return child;
    }
    return null;
}

/// Whether `operator`, the operator node of an expression with one operand, is `!` or `~`.
pub fn negates(operator: Node) bool {
    const token = operator.child(0) orelse return false;
    return tags.is_negation(token.kind());
}
