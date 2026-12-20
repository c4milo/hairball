// SPDX-License-Identifier: Apache-2.0

//! The fixed text and the fixed numbers of the reports.

/// The name of the tool in the JSON report and in the SARIF report.
pub const tool_name = "hairball";

/// The page of the tool. The help link of each SARIF rule is a heading of its README.
pub const tool_uri = "https://github.com/c4milo/hairball";

/// The version of SARIF that `--sarif` writes.
pub const sarif_version = "2.1.0";

/// The JSON schema of that version, as GitHub's documentation names it.
pub const sarif_schema = "https://json.schemastore.org/sarif-2.1.0.json";

/// The most increments that the message of a SARIF result links: the largest ones of the
/// unit. GitHub shows an increment only where the message links it, and a message that
/// links each one is too long to read for the units that need it most.
pub const sarif_links_max = 5;

/// The bytes of a JSON or SARIF report that the JSON encoder fills before they go to the
/// writer.
pub const encode_chunk_len = 4096;

/// The largest JSON or SARIF report that hairball writes, in bytes: 1 GiB. A larger report
/// is an error. GitHub takes a SARIF report of 10 MB at most, after gzip.
pub const report_len_max = 1_073_741_824;
