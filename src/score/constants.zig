// SPDX-License-Identifier: Apache-2.0

//! The limits of the scorer.

/// The most levels of the syntax tree that the walk goes down. A file with deeper code is not
/// scored: `Engine.score` returns `error.TreeTooDeep`. Code with no score, such as a
/// covergroup, may be deeper. The deepest file of the four open-source designs of
/// docs/metric.md, section 8, has 111 levels.
pub const tree_depth_max = 8192;

/// The most bytes of the stack that the walk may take for one level of the tree. A debug
/// build takes about 2,100 for the construct that costs the most, a run of `||`, and a
/// release build about 700.
pub const frame_len_max = 4096;

/// The bytes of the stack that the walk of the deepest tree may take: 32 MiB. build.zig gives
/// the program and the tests a stack of this size. On macOS the linker sets it. On Linux the
/// program raises its own stack limit to it when it starts, up to the hard limit of the shell.
pub const stack_len = tree_depth_max * frame_len_max;

/// The most bytes of a name that a unit or a container keeps. A longer name is cut and ends
/// with `name_cut_mark`.
pub const name_len_max = 60;

/// What a name that was cut ends with.
pub const name_cut_mark = "...";

/// The most nodes that hold one node and nothing else, one inside the other, that the scorer
/// looks through: parentheses around an expression, and the wrappers around a statement.
pub const wrapper_depth_max = 4096;

/// How many children of a declaration are read to find its name. The name is on the
/// declaration, or on the header that is one of its first children.
pub const header_children_max = 4;

/// What a comment starts with when it is a waiver (`score_waivers.zig`), and the word that
/// comes after it.
pub const waiver_mark = "hairball:";
pub const waiver_verb = "allow";

/// The base of the number in a waiver.
pub const decimal = 10;

/// The fewest conditional directives that a file with an include guard holds: the `` `ifndef ``
/// and its `` `endif ``.
pub const guard_directives_min = 2;
