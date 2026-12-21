// SPDX-License-Identifier: Apache-2.0

//! The report of `--sarif`: the findings of a run as SARIF 2.1.0, the format that GitHub code
//! scanning and other tools read. A score that a waiver or the baseline covers is no result,
//! since a reader such as GitHub shows each result as an open alert.
//!
//! The structs in this file are the format: each field is one key, which is why their names
//! are the names of SARIF. SARIF takes no `null`, so the encoder leaves out a member whose
//! optional has no value. No field is optional today. A change to the structs is a change to
//! what other tools read, so the golden tests hold it.
const std = @import("std");
const score = @import("score");
const report = @import("report.zig");
const findings = @import("report_findings.zig");
const constants = @import("constants.zig");
const encode = @import("report_encode.zig");

const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;
const utf8 = encode.utf8;

pub const Error = encode.Error;

const Log = struct {
    @"$schema": []const u8,
    version: []const u8,
    runs: [1]Run,
};

const Run = struct {
    tool: Tool,
    results: []const Result,
};

const Tool = struct { driver: Driver };

const Driver = struct {
    name: []const u8,
    version: []const u8,
    informationUri: []const u8,
    rules: []const Descriptor,
};

/// What a rule is, for the reader of a result.
const Descriptor = struct {
    id: []const u8,
    name: []const u8,
    shortDescription: Text,
    fullDescription: Text,
    help: Help,
    helpUri: []const u8,
    defaultConfiguration: Configuration,
    properties: Properties,
};

const Text = struct { text: []const u8 };

/// What to do about a result of a rule. GitHub shows `markdown` in the place of `text`.
const Help = struct {
    text: []const u8,
    markdown: []const u8,
};

const Configuration = struct { level: Level };

const Level = enum { @"error", warning };

/// The properties that GitHub reads to order and to filter the results.
const Properties = struct {
    tags: []const []const u8,
    precision: []const u8,
    @"problem.severity": Level,
};

const Result = struct {
    ruleId: []const u8,
    /// The place of the rule in `Driver.rules`.
    ruleIndex: u32,
    level: Level,
    message: Text,
    /// GitHub reads the first location of a result and no other.
    locations: [1]Location,
    /// One for each increment of a unit over its limit, in the order of the file. GitHub
    /// shows the ones that the message links.
    relatedLocations: []const RelatedLocation,
};

const Location = struct { physicalLocation: PhysicalLocation };

const RelatedLocation = struct {
    /// Its number in the result. The first is 1.
    id: u32,
    physicalLocation: PhysicalLocation,
    message: Text,
};

const PhysicalLocation = struct {
    artifactLocation: ArtifactLocation,
    region: Region,
};

const ArtifactLocation = struct {
    /// The path of the file as a URI reference. GitHub reads a relative one from the root of
    /// the repository.
    uri: []const u8,
};

/// Whole lines. The first line of a file is 1, and both ends are part of the region.
const Region = struct {
    startLine: u32,
    endLine: u32,
};

/// The rule of each `findings.Rule`, in the order of that type.
const descriptors = [_]Descriptor{
    .{
        .id = "unit-score",
        .name = "UnitScore",
        .shortDescription = .{ .text = "A unit scores more than the limit." },
        .fullDescription = .{ .text = "The score of a unit counts what a reader has to hold in mind to follow it: " ++
            "each branch, each loop and each run of logical operators, and more for each level of nesting. " ++
            "A unit is an always block, an initial block, a function, a task, a continuous assignment or a constraint. " ++
            "This one scores more than the limit that --threshold sets, or than the default limit." },
        .help = help("Give the conditions of the unit names, flatten the branches that nest, or split the unit. " ++
            "Run hairball with --explain to list each point of the score with its line. " ++
            "To accept the score of this unit, write a waiver above it: a comment that reads " ++
            "`hairball: allow N, the reason`. " ++
            "To accept the score of each unit that is over the limit today, write a baseline with --write-baseline.", "What the score means"),
        .helpUri = help_uri("What the score means"),
        .defaultConfiguration = .{ .level = .@"error" },
        .properties = .{ .tags = &.{ "maintainability", "readability" }, .precision = precision, .@"problem.severity" = .@"error" },
    },
    .{
        .id = "module-score",
        .name = "ModuleScore",
        .shortDescription = .{ .text = "The total of a container is over the limit." },
        .fullDescription = .{ .text = "The total of a container is the sum of the scores of its units. " ++
            "A container is a module, an interface, a program, a package, a class or a checker. " ++
            "This one has a total over the limit that --module-threshold sets." },
        .help = help("Lower the scores of its units, or split the container. " ++
            "To accept the total that it has today, record it in a baseline with --write-baseline.", "Set the limit"),
        .helpUri = help_uri("Set the limit"),
        .defaultConfiguration = .{ .level = .@"error" },
        .properties = .{ .tags = &.{ "maintainability", "readability" }, .precision = precision, .@"problem.severity" = .@"error" },
    },
    .{
        .id = "baseline",
        .name = "Baseline",
        .shortDescription = .{ .text = "A line of the baseline is out of date." },
        .fullDescription = .{ .text = "The baseline records a score that the code no longer has. " ++
            "The unit or the container scores less than the line says, or nothing over the limit is left for the line." },
        .help = help("Write the baseline again with --write-baseline. " ++
            "It then holds the scores of today, and a later change cannot bring the old score back.", "Start with a baseline"),
        .helpUri = help_uri("Start with a baseline"),
        .defaultConfiguration = .{ .level = .@"error" },
        .properties = .{ .tags = &.{"maintainability"}, .precision = precision, .@"problem.severity" = .@"error" },
    },
    .{
        .id = "not-parsed",
        .name = "NotParsed",
        .shortDescription = .{ .text = "Part of a file was not parsed." },
        .fullDescription = .{ .text = "The parser could not read these lines, so nothing in them has a score. " ++
            "The rest of the file is scored. " ++
            "The usual cause is a macro or a compiler directive that breaks the syntax of the file, " ++
            "since hairball does not run the preprocessor." },
        .help = help("Check that the lines are valid Verilog or SystemVerilog. " ++
            "Where a macro is the cause, the lines stay with no score. " ++
            "With --strict, a file with such lines gives the exit status 2.", "What the score cannot tell you"),
        .helpUri = help_uri("What the score cannot tell you"),
        .defaultConfiguration = .{ .level = .warning },
        .properties = .{ .tags = &.{"maintainability"}, .precision = precision, .@"problem.severity" = .warning },
    },
    .{
        .id = "waiver",
        .name = "Waiver",
        .shortDescription = .{ .text = "A waiver does not hold as it is." },
        .fullDescription = .{ .text = "A waiver is a comment above a unit that accepts its score, up to a number and for a reason. " ++
            "The unit below this one is not over the limit and needs none, " ++
            "or the comment starts like a waiver and is the waiver of no unit." },
        .help = help("Remove the comment when the unit is not over the limit. " ++
            "If not, write `hairball: allow N, the reason` on a line of its own, right above the unit. " ++
            "N is the highest score to accept.", "Accept one block with a reason"),
        .helpUri = help_uri("Accept one block with a reason"),
        .defaultConfiguration = .{ .level = .@"error" },
        .properties = .{ .tags = &.{"maintainability"}, .precision = precision, .@"problem.severity" = .@"error" },
    },
};

/// How sure a result is. The same file gives the same score, so each result is certain.
const precision = "very-high";

/// The help of a rule: `text`, and for a reader of markdown the same text with a link to the
/// part of the README that has the heading `heading`.
fn help(comptime text: []const u8, comptime heading: []const u8) Help {
    return .{ .text = text, .markdown = text ++ "\n\nRead more: [" ++ heading ++ "](" ++ help_uri(heading) ++ ")" };
}

/// The steps that the compiler may take to write the links of the rules. Its default is 1,000,
/// which is less than their headings need.
const uri_branches_max = 10_000;

/// The link to the part of the README that has the heading `heading`. GitHub names a heading
/// by its small letters, with a `-` for each blank.
fn help_uri(comptime heading: []const u8) []const u8 {
    @setEvalBranchQuota(uri_branches_max);
    comptime var anchor: [heading.len]u8 = @splat(0);
    inline for (heading, &anchor) |byte, *out| {
        comptime assert(std.ascii.isAlphabetic(byte) or byte == ' ');
        out.* = if (byte == ' ') '-' else std.ascii.toLower(byte);
    }
    const name = anchor;
    return constants.tool_uri ++ "#" ++ &name;
}

comptime {
    assert(descriptors.len == std.meta.fields(findings.Rule).len);
    for (descriptors, 0..) |descriptor, index| {
        const rule: findings.Rule = @enumFromInt(index);
        assert(std.mem.eql(u8, descriptor.id, rule.tag()));
    }
}

/// The characters of a path that a URI takes as they are, next to letters and digits
/// (RFC 3986, section 2.3, and the `/` between the names).
const uri_plain = "-._~/";

/// What starts the URI of a path that begins at the root of the file system.
const uri_file_scheme = "file://";

/// What starts a path that names the folder of the run, which a URI reference leaves out.
const this_folder = "./";

/// The characters that take a `\` before them in the text of a link of a message
/// (SARIF 2.1.0, section 3.11.6).
const link_escaped = "[]\\";

pub fn write(
    writer: *Writer,
    arena: Allocator,
    files: []const score.FileScore,
    options: report.Options,
    version: []const u8,
) Error!void {
    const over = try findings.over_limit(arena, files, options);
    const unparsed = try findings.unparsed(arena, files);
    assert(over.len == report.summarize(files, options).findings());
    const results = try arena.alloc(Result, over.len + unparsed.len);
    for (over, results[0..over.len]) |*finding, *result| result.* = try result_of(arena, finding);
    for (unparsed, results[over.len..]) |*finding, *result| result.* = try result_of(arena, finding);
    const log: Log = .{
        .@"$schema" = constants.sarif_schema,
        .version = constants.sarif_version,
        .runs = .{.{
            .tool = .{ .driver = .{
                .name = constants.tool_name,
                .version = try utf8(arena, version),
                .informationUri = constants.tool_uri,
                .rules = &descriptors,
            } },
            .results = results,
        }},
    };
    // A line for each member and each element, as the JSON report has, so that a change to
    // a stored report reads as the lines that changed.
    try encode.write(Log, writer, arena, &log, .{ .framing = .text, .whitespace = .indent_2, .null_members = .omitted });
}

fn result_of(arena: Allocator, finding: *const findings.Finding) Allocator.Error!Result {
    assert(finding.line != 0);
    assert(finding.line <= finding.last_line);
    const place: ArtifactLocation = .{ .uri = try uri_of(arena, finding.path) };
    const related = try arena.alloc(RelatedLocation, finding.increments.len);
    for (finding.increments, related, 1..) |increment, *location, id| {
        location.* = .{
            .id = @intCast(id),
            .physicalLocation = .{
                .artifactLocation = place,
                .region = .{ .startLine = increment.line, .endLine = increment.line },
            },
            .message = .{ .text = try utf8(arena, try increment_text(arena, increment)) },
        };
    }
    const rule_index = @intFromEnum(finding.rule);
    return .{
        .ruleId = finding.rule.tag(),
        .ruleIndex = rule_index,
        .level = descriptors[rule_index].defaultConfiguration.level,
        .message = .{ .text = try utf8(arena, try message_text(arena, finding)) },
        .locations = .{.{ .physicalLocation = .{
            .artifactLocation = place,
            .region = .{ .startLine = finding.line, .endLine = finding.last_line },
        } }},
        .relatedLocations = related,
    };
}

/// What a result says. The first sentence is the finding, and it is all that GitHub shows
/// where it has little room. For a unit, a second sentence links its largest increments:
/// `The largest points: [+3 if (nesting 2) on line 9](4), [+1 if on line 7](2).` The number
/// of a link is the `id` of the related location, which is how SARIF links a message to a line.
fn message_text(arena: Allocator, finding: *const findings.Finding) Allocator.Error![]const u8 {
    var text: std.ArrayList(u8) = .empty;
    try text.print(arena, "{s}.", .{finding.message});
    var places: [constants.sarif_links_max]u32 = @splat(0);
    const linked = largest(finding.increments, &places);
    for (linked, 0..) |place, index| {
        const increment = finding.increments[place];
        try text.appendSlice(arena, if (index == 0) " The largest points: [" else ", [");
        for (try increment_text(arena, increment)) |byte| {
            if (std.mem.indexOfScalar(u8, link_escaped, byte) != null) try text.append(arena, '\\');
            try text.append(arena, byte);
        }
        // The related location of an increment has its place in the unit, from 1, as its id.
        try text.print(arena, " on line {d}]({d})", .{ increment.line, place + 1 });
    }
    if (linked.len != 0) try text.append(arena, '.');
    return text.items;
}

/// The places in `increments` of the ones that add the most to the score, the largest first,
/// and in the order of the file where two add the same. An increment that adds nothing is
/// not one of them. The result is the start of `places`, so it has `places.len` at most.
fn largest(increments: []const score.Increment, places: []u32) []const u32 {
    assert(places.len != 0);
    var count: usize = 0;
    for (increments, 0..) |increment, index| {
        if (increment.cost == 0) continue;
        // The place of this one: after each that adds as much or more.
        var at = count;
        while (at != 0 and increments[places[at - 1]].cost < increment.cost) at -= 1;
        if (at == places.len) continue;
        if (count != places.len) count += 1;
        @memmove(places[at + 1 .. count], places[at .. count - 1]);
        places[at] = @intCast(index);
    }
    assert(count <= increments.len);
    return places[0..count];
}

/// What an increment adds, as `--explain` words it: `+3 if (nesting 2)`.
fn increment_text(arena: Allocator, increment: score.Increment) Allocator.Error![]const u8 {
    if (increment.nesting == 0) return std.fmt.allocPrint(arena, "+{d} {s}", .{ increment.cost, increment.what });
    return std.fmt.allocPrint(arena, "+{d} {s} (nesting {d})", .{ increment.cost, increment.what, increment.nesting });
}

/// The path of a file as a URI reference (RFC 3986). `./rtl/uart rx.sv` gives
/// `rtl/uart%20rx.sv`, which a reader takes from the root of the repository. A path from the
/// root of the file system gives a `file` URI.
fn uri_of(arena: Allocator, path: []const u8) Allocator.Error![]const u8 {
    var rest = path;
    while (std.mem.startsWith(u8, rest, this_folder)) rest = rest[this_folder.len..];
    var uri: std.ArrayList(u8) = .empty;
    if (std.fs.path.isAbsolutePosix(rest)) try uri.appendSlice(arena, uri_file_scheme);
    for (rest) |byte| {
        if (std.ascii.isAlphanumeric(byte) or std.mem.indexOfScalar(u8, uri_plain, byte) != null) {
            try uri.append(arena, byte);
        } else {
            try uri.print(arena, "%{X:0>2}", .{byte});
        }
    }
    return uri.items;
}

const testing = std.testing;

test "a path becomes a URI reference" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const cases = [_]struct { path: []const u8, uri: []const u8 }{
        .{ .path = "rtl/uart_rx.sv", .uri = "rtl/uart_rx.sv" },
        .{ .path = "./rtl/uart_rx.sv", .uri = "rtl/uart_rx.sv" },
        .{ .path = "././a.v", .uri = "a.v" },
        .{ .path = "../ip/a-b~c.v", .uri = "../ip/a-b~c.v" },
        .{ .path = "rtl/uart rx.sv", .uri = "rtl/uart%20rx.sv" },
        .{ .path = "rtl/50%.sv", .uri = "rtl/50%25.sv" },
        // A `:` in the first name would read as the scheme of a URI.
        .{ .path = "a:b/c.sv", .uri = "a%3Ab/c.sv" },
        .{ .path = "rtl/caf\u{e9}.sv", .uri = "rtl/caf%C3%A9.sv" },
        .{ .path = "rtl/\xff.sv", .uri = "rtl/%FF.sv" },
        .{ .path = "/work/rtl/a.sv", .uri = "file:///work/rtl/a.sv" },
    };
    for (cases) |case| try testing.expectEqualStrings(case.uri, try uri_of(arena, case.path));
}
