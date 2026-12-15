// SPDX-License-Identifier: Apache-2.0

//! The limits of the scorer.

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

/// The fewest conditional directives that a file with an include guard holds: the `` `ifndef ``
/// and its `` `endif ``.
pub const guard_directives_min = 2;
