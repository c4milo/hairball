# hairball

hairball is a linter for Verilog and SystemVerilog. It gives each block of code a cognitive complexity score: a number for how hard the block is for a person to follow.

Status: prototype, version 0.1.0. The rules are stable and tested. The command line may still change.

## What the score means

The score counts the things a reader has to keep in mind to follow a block:

- Each `if`, `case`, loop and `? :` adds 1.
- Each of those adds 1 more for every level of nesting it sits in. An `if` inside an `if` inside a `case` adds 3.
- `else` and `else if` add 1, with nothing extra for nesting.
- A run of `&&` or `||` adds 1. A change from one to the other adds 1 more.
- Straight-line code adds nothing. A module with 30 plain registers and 30 plain assignments scores 0.

The method is Sonar's Cognitive Complexity (G. Ann Campbell, SonarSource), adapted to hardware code. A few rules are different because RTL is different. For example, the reset `if` / `else` that wraps almost every clocked block is free, and a `generate` or an `` `ifdef `` counts as a branch. [docs/metric.md](docs/metric.md) has every rule, the reason for it, and 15 worked examples.

A small example. Four conditions, each inside the one before:

```systemverilog
always_ff @(posedge clk) begin
  if (valid) begin            // +1
    if (!busy) begin          // +2  (nesting 1)
      if (addr_hit) begin     // +3  (nesting 2)
        if (write)            // +4  (nesting 3)
          mem[addr] <= wdata;
      end
    end
  end
end
```

This block scores 10. The same logic as `if (valid && !busy && addr_hit && write)` scores 2.

### What gets a score

A unit is the smallest thing with a score of its own:

| Unit | Shown as |
|---|---|
| `always`, `always_ff`, `always_comb`, `always_latch` block | the keyword and the block label: `always_ff p_count` |
| `initial`, `final` block | the keyword |
| `function`, `task` | `function clamp`, `task wait_for_ack` |
| `assign x = ...;` and `wire x = ...;` | `assign x` |
| Everything else in a module that can score: `generate` constructs, `` `ifdef ``, expressions in instance port lists | `module scope` |

The score of a module is the sum of its units. The report also shows how many units the module has and the highest one. A total of 120 spread over 40 blocks and a total of 120 in two blocks are different problems.

### How to read the numbers

hairball was run on four open-source designs: PicoRV32, SERV, Ibex and part of OpenTitan. Leaving out plain assignments, they hold 1527 blocks:

- Half of the blocks score 2 or less.
- 9 in 10 score 12 or less.
- About 1 in 12 scores more than 15, and about 1 in 24 scores more than 25.
- The highest is 447: the main state machine of PicoRV32, one `always` block of about 570 lines.

Section 8 of [docs/metric.md](docs/metric.md) has the full tables. hairball has no default limit yet. You choose one with `--threshold`.

## Build

You need [Zig](https://ziglang.org) 0.16.

```bash
zig build -Drelease
```

The program is `zig-out/bin/hairball`. The first build downloads the packages that `build.zig.zon` pins: the tree-sitter library and its Zig bindings, the SystemVerilog grammar, and stdx.

## Run

Give it files or folders. A folder is searched for files that end in `.v`, `.sv`, `.vh` or `.svh`.

```bash
hairball rtl/
```

```text
SCORE  UNIT         CONTAINER              LOCATION
   10  always_ff    module nested_ifs      rtl/nested_ifs.sv:13
    9  always_comb  module fsm_next_state  rtl/fsm_next_state.sv:14
    1  assign y     module mux_assign      rtl/mux_assign.sv:8

TOTAL  UNITS    MAX  CONTAINER              LOCATION
   10      1     10  module nested_ifs      rtl/nested_ifs.sv:2
    9      3      9  module fsm_next_state  rtl/fsm_next_state.sv:2
    1      1      1  module mux_assign      rtl/mux_assign.sv:2

3 files, 3 containers, 5 units, score 20, highest unit 10
```

The first table ranks the units. The second ranks the modules, interfaces, packages and classes by their totals. Units and modules that score 0 are left out unless you pass `--all`.

### Options

| Option | What it does |
|---|---|
| `--threshold N` | exit with status 1 when a unit scores more than N |
| `--module-threshold N` | exit with status 1 when a module scores more than N |
| `--top N` | list only the N units with the highest scores |
| `--all` | list the units and modules that score 0 too |
| `--explain` | list each increment of each score, with its line |
| `--json` | write the report as JSON |
| `--strict` | exit with status 2 when part of a file did not parse |
| `--verbose` | log each file as it is scored |
| `--version` | print the version |
| `-h`, `--help` | print the help |

### Where a score comes from

`--explain` lists every point:

```bash
hairball --explain rtl/fsm_next_state.sv
```

```text
rtl/fsm_next_state.sv  score 9
  module fsm_next_state  line 2  score 9
    always_comb  line 14  score 9
      line 16  +1  case
      line 18  +2  if  (nesting 1)
      line 22  +2  if  (nesting 1)
      line 22  +1  &&
      line 24  +1  else if
      line 28  +2  if  (nesting 1)
```

### Limits and exit status

```bash
hairball --threshold 8 rtl/
```

A unit over the limit prints a line in the form a compiler uses for an error, so an editor or a CI log can link to it:

```text
rtl/nested_ifs.sv:13: error: [unit-score] always_ff in module nested_ifs scored 10 (max 8)
```

| Exit status | Meaning |
|---|---|
| 0 | every file was scored, and no score is over a limit |
| 1 | a unit or a module is over its limit |
| 2 | a wrong argument, a file that could not be read, or with `--strict` a file with a region that did not parse |

A score equal to the limit passes.

### JSON

`--json` writes one object: the tool and its version, the limits, the totals, then each file with its containers, units and increments.

```json
{
  "tool": "hairball",
  "version": "0.1.0",
  "limits": { "unit": 25, "module": null },
  "summary": { "files": 1, "containers": 1, "units": 1, "score": 1, "max_unit": 1,
               "unparsed_files": 0, "units_over_limit": 0, "containers_over_limit": 0 },
  "files": [
    {
      "path": "rtl/mux_assign.sv",
      "score": 1,
      "unparsed": [],
      "containers": [
        {
          "kind": "module", "name": "mux_assign", "line": 2, "score": 1, "max_unit": 1,
          "over_limit": false,
          "units": [
            {
              "kind": "assign", "name": "y", "line": 8, "score": 1, "over_limit": false,
              "increments": [ { "line": 8, "cost": 1, "nesting": 0, "what": "?:" } ]
            }
          ]
        }
      ]
    }
  ]
}
```

## What the score cannot tell you

A low score does not mean that the code is good. It means that the code has few branches to hold in mind. The score leaves these out:

- **Whether the hardware is correct, fast or small.** It reads the shape of the code and nothing else.
- **How blocks interact.** Fifty simple blocks that read and write each other's signals can be harder than one big block. Each block is scored alone.
- **Data path difficulty.** A block of arithmetic with no branches scores 0, even when the arithmetic is subtle.
- **Timing.** Clock domain crossings and pipeline depth are invisible to it.
- **Bit widths and types.** hairball reads syntax and does not compile the design. So it cannot tell a one-bit flag from a 32-bit mask, and `&` and `|` count only where a condition is expected.
- **Which configuration you build.** Every branch of an `` `ifdef `` and of a `generate` is scored, even branches that are never built together.
- **Macros.** A macro call is free. Its body and its arguments are not scored.
- **Assertions, properties, covergroups and constraints.** They score 0 in this version.
- **Names, comments and layout.** Bad names make any score look better than the code reads.
- **Size.** A long block with no branches scores low.

hairball does not run the preprocessor. Where a macro or an `` `ifdef `` breaks the syntax of a file, the parser cannot read those lines. For example, a macro in the place of a module name, or an `` `ifdef `` in the middle of a port list. hairball then warns, lists the lines under `--explain`, gives them no score and scores the rest of the file. With `--strict` this is an error. In the four designs above, 51 lines in 14 files of 300 did not parse.

## Develop

```bash
zig build test
```

This runs everything a change has to pass:

- The tests of each module. `zig build test-score` and the like run one module alone.
- A comparison of what the program prints for `testdata/` with the stored expected results in `testdata/expected/`. After a change of behaviour, `zig build test -Dupdate-golden` writes them again. Read the diff before you commit it.
- The lint and the cognitive complexity limit of [pepegrillo](https://github.com/c4milo/pepegrillo) over hairball's own Zig code. A function scores 15 or less, a file holds 500 lines or less, a number over 1 has a name, and a module imports another by its name. `tools/lint.zig` holds the rules and their settings.
- The format check, `zig fmt`.

Commit messages are [Conventional Commits](https://www.conventionalcommits.org): `type(scope): description`, for example `feat(score): count generate loops`. `zig build lint-commits` checks the commits of a branch, and `zig build hooks` installs a pre-push hook that does the same. `tools/commit_lint.zig` lists the scopes.

### Layout

| Path | What is there |
|---|---|
| `docs/metric.md` | the rules of the score and the worked examples |
| `src/prefilter/` | blanks the arguments of macro calls before the parser sees the file |
| `src/score/` | the scorer: one walk over the syntax tree of a file |
| `src/report/` | the table, the `--explain` list and the JSON |
| `src/cli/` | the arguments, the search for files and the exit status |
| `testdata/snippets/` | the 15 examples of `docs/metric.md`, written for this project |
| `testdata/expected/` | the stored expected results |
| `tools/` | hairball's settings for pepegrillo's lint, complexity score and commit linter |

## Credits and license

hairball is under the [Apache License 2.0](LICENSE).

- The parser is [tree-sitter](https://github.com/tree-sitter/tree-sitter) with [tree-sitter-systemverilog](https://github.com/gmlarumbe/tree-sitter-systemverilog) by Gonzalo M. Larumbe. Both are under the MIT license.
- The method is from "Cognitive Complexity: a new way of measuring understandability" by G. Ann Campbell, SonarSource.
- The designs of section 8 of `docs/metric.md` are not part of this repository. That section names each one with its license and its commit.
