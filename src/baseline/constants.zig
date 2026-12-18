// SPDX-License-Identifier: Apache-2.0

//! The limits and the fixed text of the baseline file.

/// The largest baseline file that hairball reads, in bytes: 16 MiB. A line takes about 100
/// bytes, so the file of a design with 100,000 units over the limit fits.
pub const file_len_max = 16_777_216;

/// The first line of the file. The number is the version of the format: a reader that does
/// not know it refuses the file.
pub const header = "# hairball baseline 1";

/// The lines after the header, for the person who opens the file.
pub const header_note =
    \\# Each line is a unit, or the total of a container, that was over its limit when this
    \\# file was written. Fields, parted by a tab: score, kind, name, container, and the
    \\# path from this folder. Do not edit it: `hairball --write-baseline` writes it again.
    \\
;

/// What starts a line that is a comment.
pub const comment_mark = '#';

/// What parts the fields of a line.
pub const field_separator = '\t';

/// The kind of a line that records the total of a container, where a unit has its kind.
pub const total_label = "total";

/// The name of a unit that has none.
pub const no_name = "-";

/// What parts the names of a path in the file, on each system.
pub const path_separator = '/';

/// The base of the scores in the file.
pub const decimal = 10;
