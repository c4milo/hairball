// SPDX-License-Identifier: Apache-2.0

//! What the walk does with each node kind of the grammar, and the small tables of tokens that
//! the rules of docs/metric.md name.
const std = @import("std");
const tree_sitter = @import("tree-sitter");

/// What the walk does with a node. A node kind that needs nothing is `other`.
pub const Tag = enum(u8) {
    other,
    comment,
    macro_definition,
    /// Section 4.7: what has no score, such as a property, a covergroup or a `specify` block.
    skipped,
    directive,
    module,
    interface,
    program,
    package,
    class,
    checker,
    always,
    always_keyword,
    initial,
    final,
    function,
    task,
    constructor,
    continuous_assign,
    assignment,
    net_declaration_assignment,
    /// A node around one statement. It adds nothing.
    statement,
    timing_control,
    edge_identifier,
    seq_block,
    par_block,
    conditional_statement,
    case_statement,
    case_keyword,
    case_expression,
    case_item,
    loop_statement,
    disable_statement,
    /// An assertion that can hold statements (V8).
    assertion,
    action_block,
    /// A declared constraint, which is a unit (V9).
    constraint,
    constraint_block,
    constraint_set,
    constraint_expression,
    randcase,
    randcase_item,
    /// A production of a `randsequence` (V11).
    rs_production,
    /// `if`, `repeat` or `case` between the productions of a `randsequence`.
    rs_branch,
    generate_block,
    conditional_generate,
    if_generate,
    loop_generate,
    case_generate,
    case_generate_item,
    conditional_expression,
    expression,
    /// A node around one expression. It passes on whether the expression is a condition.
    wrapper,
    primary,
    tf_call,
};

const tag_by_kind = std.StaticStringMap(Tag).initComptime(.{
    .{ "one_line_comment", .comment },
    .{ "block_comment", .comment },
    .{ "text_macro_definition", .macro_definition },
    .{ "conditional_compilation_directive", .directive },

    .{ "module_declaration", .module },
    .{ "interface_declaration", .interface },
    .{ "program_declaration", .program },
    .{ "package_declaration", .package },
    .{ "class_declaration", .class },
    .{ "interface_class_declaration", .class },
    .{ "checker_declaration", .checker },

    .{ "always_construct", .always },
    .{ "always_keyword", .always_keyword },
    .{ "initial_construct", .initial },
    .{ "final_construct", .final },
    .{ "function_declaration", .function },
    .{ "task_declaration", .task },
    .{ "class_constructor_declaration", .constructor },
    .{ "continuous_assign", .continuous_assign },
    .{ "net_assignment", .assignment },
    .{ "variable_assignment", .assignment },
    .{ "net_decl_assignment", .net_declaration_assignment },

    .{ "statement_or_null", .statement },
    .{ "statement", .statement },
    .{ "statement_item", .statement },
    .{ "function_statement", .statement },
    .{ "function_statement_or_null", .statement },
    .{ "procedural_timing_control_statement", .timing_control },
    .{ "edge_identifier", .edge_identifier },
    .{ "seq_block", .seq_block },
    .{ "par_block", .par_block },
    .{ "conditional_statement", .conditional_statement },
    .{ "case_statement", .case_statement },
    .{ "case_keyword", .case_keyword },
    .{ "case_expression", .case_expression },
    .{ "case_item", .case_item },
    .{ "case_inside_item", .case_item },
    .{ "case_pattern_item", .case_item },
    .{ "loop_statement", .loop_statement },
    .{ "disable_statement", .disable_statement },

    .{ "generate_block", .generate_block },
    .{ "conditional_generate_construct", .conditional_generate },
    .{ "if_generate_construct", .if_generate },
    .{ "loop_generate_construct", .loop_generate },
    .{ "case_generate_construct", .case_generate },
    .{ "case_generate_item", .case_generate_item },

    .{ "conditional_expression", .conditional_expression },
    .{ "expression", .expression },
    .{ "constant_expression", .expression },
    .{ "cond_predicate", .wrapper },
    .{ "mintypmax_expression", .wrapper },
    .{ "constant_mintypmax_expression", .wrapper },
    .{ "case_item_expression", .wrapper },
    .{ "primary", .primary },
    .{ "constant_primary", .primary },
    .{ "tf_call", .tf_call },

    .{ "assert_property_statement", .assertion },
    .{ "assume_property_statement", .assertion },
    .{ "cover_property_statement", .assertion },
    .{ "cover_sequence_statement", .assertion },
    .{ "expect_property_statement", .assertion },
    .{ "simple_immediate_assert_statement", .assertion },
    .{ "simple_immediate_assume_statement", .assertion },
    .{ "simple_immediate_cover_statement", .assertion },
    .{ "deferred_immediate_assert_statement", .assertion },
    .{ "deferred_immediate_assume_statement", .assertion },
    .{ "deferred_immediate_cover_statement", .assertion },
    .{ "action_block", .action_block },

    .{ "constraint_declaration", .constraint },
    .{ "extern_constraint_declaration", .constraint },
    .{ "constraint_block", .constraint_block },
    .{ "constraint_set", .constraint_set },
    .{ "constraint_expression", .constraint_expression },

    .{ "randcase_statement", .randcase },
    .{ "randcase_item", .randcase_item },
    .{ "rs_production", .rs_production },
    .{ "rs_if_else", .rs_branch },
    .{ "rs_repeat", .rs_branch },
    .{ "rs_case", .rs_branch },

    .{ "restrict_property_statement", .skipped },
    .{ "property_declaration", .skipped },
    .{ "sequence_declaration", .skipped },
    .{ "covergroup_declaration", .skipped },
    .{ "clocking_declaration", .skipped },
    .{ "specify_block", .skipped },
    .{ "udp_declaration", .skipped },
});

/// The tag of each node kind of `language`, by kind id. The caller owns the table.
pub fn table(gpa: std.mem.Allocator, language: *const tree_sitter.Language) std.mem.Allocator.Error![]Tag {
    const tags = try gpa.alloc(Tag, language.nodeKindCount());
    for (tags, 0..) |*tag, id| {
        tag.* = tag_of_kind(language, @intCast(id));
    }
    return tags;
}

fn tag_of_kind(language: *const tree_sitter.Language, id: u16) Tag {
    // A token such as `if` has the name of no node.
    if (!language.nodeKindIsNamed(id)) return .other;
    const kind = language.nodeKindForId(id) orelse return .other;
    return tag_by_kind.get(kind) orelse .other;
}

/// The conditional directives of the preprocessor (section 4.6).
pub const Directive = enum { ifdef, ifndef, elsif, @"else", endif };

pub const directive_by_token = std.StaticStringMap(Directive).initComptime(.{
    .{ "`ifdef", .ifdef },
    .{ "`ifndef", .ifndef },
    .{ "`elsif", .elsif },
    .{ "`else", .@"else" },
    .{ "`endif", .endif },
});

/// The loops of section 4.2, and whether the expression in the head of each is a condition.
/// The one of `repeat` is a count.
pub const loop_has_condition = std.StaticStringMap(bool).initComptime(.{
    .{ "for", true },
    .{ "while", true },
    .{ "do", true },
    .{ "repeat", false },
    .{ "forever", false },
    .{ "foreach", false },
});

/// The two kinds of logical operator. A run goes on while the kind stays (section 4.3).
pub const Logic = enum { none, all, any };

/// The kind of `operator`. `&` and `|` are logical only where `in_condition` is set (V3).
pub fn logic_of(operator: []const u8, in_condition: bool) Logic {
    if (std.mem.eql(u8, operator, "&&")) return .all;
    if (std.mem.eql(u8, operator, "||")) return .any;
    if (!in_condition) return .none;
    if (std.mem.eql(u8, operator, "&")) return .all;
    if (std.mem.eql(u8, operator, "|")) return .any;
    return .none;
}

const equality_operators = std.StaticStringMap(void).initComptime(.{ .{"=="}, .{"!="}, .{"==="}, .{"!=="} });

pub fn is_equality(operator: []const u8) bool {
    return equality_operators.has(operator);
}

pub fn is_negation(operator: []const u8) bool {
    return std.mem.eql(u8, operator, "!") or std.mem.eql(u8, operator, "~");
}

const testing = std.testing;

test "& and | are logical in a condition only" {
    try testing.expectEqual(Logic.all, logic_of("&&", false));
    try testing.expectEqual(Logic.any, logic_of("||", false));
    try testing.expectEqual(Logic.none, logic_of("&", false));
    try testing.expectEqual(Logic.none, logic_of("|", false));
    try testing.expectEqual(Logic.all, logic_of("&", true));
    try testing.expectEqual(Logic.any, logic_of("|", true));
    try testing.expectEqual(Logic.none, logic_of("^", true));
}

extern fn tree_sitter_systemverilog() callconv(.c) *const tree_sitter.Language;

/// The node kinds with no tag that the files beside this one compare by name.
const kinds_by_name = [_][]const u8{
    "primary_literal",
    "simple_identifier",
    "hierarchical_identifier",
};

/// The tokens that the files beside this one compare by name, and those of `logic_of` and
/// `is_negation`.
const tokens_by_name = [_][]const u8{
    "if", "else",   "for",     "case",     "?", ":", "(",
    "&&", "||",     "&",       "|",        "!", "~", "{",
    "->", "repeat", "foreach", "randcase",
};

/// The fields that the files beside this one read by name.
const fields_by_name = [_][]const u8{ "operator", "left", "right", "argument", "name" };

fn expect_kinds(
    language: *const tree_sitter.Language,
    kinds: []const []const u8,
    named: bool,
) !void {
    for (kinds) |kind| {
        errdefer std.debug.print("not in the grammar: {s}\n", .{kind});
        try testing.expect(language.idForNodeKind(kind, named) != 0);
    }
}

// A name that the grammar does not have matches no node, and the walk then skips a rule with
// no error. This test fails when a new version of the grammar gives a node another name.
test "each name that the walk compares with is a name of the grammar" {
    const language = tree_sitter_systemverilog();
    try expect_kinds(language, tag_by_kind.keys(), true);
    try expect_kinds(language, &kinds_by_name, true);
    try expect_kinds(language, directive_by_token.keys(), false);
    try expect_kinds(language, loop_has_condition.keys(), false);
    try expect_kinds(language, equality_operators.keys(), false);
    try expect_kinds(language, &tokens_by_name, false);
    for (fields_by_name) |field| {
        errdefer std.debug.print("not in the grammar: {s}\n", .{field});
        try testing.expect(language.fieldIdForName(field) != 0);
    }
    // The check does find a name that is not there.
    try testing.expectEqual(@as(u16, 0), language.idForNodeKind("no_such_kind", true));
    try testing.expectEqual(@as(u16, 0), language.fieldIdForName("no_such_field"));
}

test "the node kinds that the walk reads have a tag" {
    try testing.expectEqual(Tag.always, tag_by_kind.get("always_construct").?);
    try testing.expectEqual(Tag.expression, tag_by_kind.get("constant_expression").?);
    try testing.expectEqual(Tag.skipped, tag_by_kind.get("covergroup_declaration").?);
    try testing.expectEqual(null, tag_by_kind.get("module_instantiation"));
}
