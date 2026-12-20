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

/// The bytes of the SARIF report that the JSON encoder fills before they go to the writer.
pub const sarif_chunk_len = 4096;

/// The largest SARIF report that hairball writes, in bytes: 1 GiB. GitHub takes a report of
/// 10 MB at most, after gzip. A larger report is an error.
pub const sarif_len_max = 1_073_741_824;
