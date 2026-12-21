# hairball

hairball is a linter for Verilog and SystemVerilog. It gives each block of code a cognitive complexity score, a number for how hard the block is for a person to follow. It ranks the blocks, and it exits with an error when one of them is over a limit.

https://github.com/user-attachments/assets/4a608fa8-314a-4c25-9122-69aec631a7f7

The demo is a video of 24 seconds with no sound. Pause it at any point to read the code. It runs hairball on the two versions of the [example](#example-clean-up-a-block-that-scores-45) in this repository. The points next to the code are the ones that `hairball --explain` lists for those lines. The same video is in the repository: [docs/demo/hairball.mp4](docs/demo/hairball.mp4).

<details>
<summary>The video in words</summary>

The video shows the points that hairball gives to the lines of a UART receiver. Each `if` adds 1 point, and each level of nesting adds 1 more. The one large block scores 45, the limit is 15, and hairball reports an error. After a cleanup of the same receiver, each condition has a name, the highest block scores 10 and hairball reports no error. The last frame splits the total of each version in two: 1 point for each condition, and the points for nesting. The total is 46 before, of which 23 points are for nesting, and 30 after, of which 4 points are for nesting.

</details>

Use it to:

- find the blocks that deserve a second look in a code review
- keep new code under a limit [in CI](#run-it-in-ci)
- start on a design that already exists, with a [baseline](#start-with-a-baseline) of the scores it has today
- accept one block over the limit, with a [comment](#accept-one-block-with-a-reason) that says why
- see which lines make a block hard to follow

> [!NOTE]
> hairball is a prototype, version 0.4.0. The scoring rules are stable and tested. The command line may still change.

## Quick start

Each [release](https://github.com/c4milo/hairball/releases) has the program for Linux and macOS, on x86-64 and aarch64: `hairball-v<version>-<arch>-<os>.tar.gz`, with the SHA-256 of each archive in `SHA256SUMS`. The Linux programs are static, so they need no library of the system. Unpack the archive and copy `hairball` to a folder on your `PATH`.

The macOS programs are not notarized. macOS refuses to run one that a browser downloaded until you clear its quarantine flag with `xattr -d com.apple.quarantine hairball`. A download with `curl` has no such flag.

To build hairball yourself you need [Zig](https://ziglang.org/download/) 0.16. CI builds and tests it on Linux and macOS.

```bash
zig build -Drelease
```

The build writes the program to `zig-out/bin/hairball`. Copy it to a folder on your `PATH`, or call it by that path. The first build downloads the packages that `build.zig.zon` pins: the tree-sitter library and its Zig bindings, the SystemVerilog grammar, and stdx.

Give hairball files or folders. It searches a folder for files that end in `.v`, `.sv`, `.vh` or `.svh`. This repository has a module to try it on:

```bash
hairball examples/before
```

```text
SCORE  UNIT          CONTAINER       LOCATION
   45  always_ff     module uart_rx  examples/before/uart_rx.sv:65
    1  module scope  module uart_rx  examples/before/uart_rx.sv:17

TOTAL  UNITS    MAX  CONTAINER       LOCATION
   46      3     45  module uart_rx  examples/before/uart_rx.sv:17

examples/before/uart_rx.sv:65: error: [unit-score] always_ff in module uart_rx scored 45 (max 15)

1 files, 1 containers, 3 units, score 46, highest unit 45
1 units over the limit of 15
```

The report has three parts:

1. The first table ranks the blocks, highest score first. `LOCATION` is the file and the line where the block starts. The row `module scope` holds what scores outside every block. Here that is 1 point for the `if` that checks the parameter of the module.
2. The second table ranks the modules by the sum of their rows in the first table.
3. Each `error:` line names a block that scores more than the limit, which is 15 unless you change it. When there is such a line, hairball exits with status 1.

Then point it at your own code: `hairball path/to/rtl`.

## Example: clean up a block that scores 45

`examples/` holds one module in two versions. The module is a UART receiver, the circuit that turns the bits on a serial line into bytes. Both versions have the same ports, and their outputs are the same in every clock cycle.

### Before: one block does everything

[examples/before/uart_rx.sv](examples/before/uart_rx.sv) is written the way such a module often grows. One `always_ff` block holds the state machine, the bit timer, the shift register and the error flags. hairball scores that block 45, three times the limit.

Here is the part of the block that receives the data bits. The comments are added for this page. They show the points that `hairball --explain` lists for each line.

```systemverilog
end else if (state == DATA) begin        // +1
  if (clk_cnt == FULL_BIT) begin         // +2  (nesting 1)
    clk_cnt <= '0;
    if (bit_cnt < 4'd8) begin            // +3  (nesting 2)
      shift   <= {rx_q, shift[7:1]};
      parity  <= parity ^ rx_q;
      bit_cnt <= bit_cnt + 1'b1;
      if (bit_cnt == 4'd7) begin         // +4  (nesting 3)
        if (!parity_en) begin            // +5  (nesting 4)
          state <= STOP;
        end
      end
    end else begin                       // +1
      if (rx_q != parity) begin          // +4  (nesting 3)
        parity_err <= 1'b1;
      end
      state <= STOP;
    end
  end else begin                         // +1
    clk_cnt <= clk_cnt + 1'b1;
  end
```

These 21 lines add 21 of the 45 points. Try to answer one question from them: when does the receiver leave the `DATA` state? The answer is spread over five conditions, each inside the one before, and over two places that assign `state`.

### After: each condition has a name

[examples/after/uart_rx.sv](examples/after/uart_rx.sv) gives each condition a name and each job a block of its own. The same question now has a one-line answer, `DATA: if (data_end) state <= STOP;`, and the state machine reads as one line for each state:

```systemverilog
assign sample   = (state == DATA) && full_bit;
assign data_bit = (bit_cnt < 4'd8);
assign last_bit = !data_bit || (bit_cnt == 4'd7 && !parity_en);
assign data_end = sample && last_bit;

// One line for each state: what ends it, and what comes next.
always_ff @(posedge clk or negedge rst_n) begin : p_state
  if (!rst_n) begin
    state <= IDLE;
  end else begin
    case (state)
      IDLE:  if (rx_fall)       state <= START;
      START: if (start_ok)      state <= DATA;
             else if (half_bit) state <= IDLE;
      DATA:  if (data_end)      state <= STOP;
      STOP:  if (full_bit)      state <= IDLE;
      default:                  state <= IDLE;
    endcase
  end
end
```

```bash
hairball examples/after
```

```text
SCORE  UNIT               CONTAINER       LOCATION
   10  always_ff p_state  module uart_rx  examples/after/uart_rx.sv:100
    6  always_ff p_flags  module uart_rx  examples/after/uart_rx.sv:132
    3  always_ff p_shift  module uart_rx  examples/after/uart_rx.sv:116
    2  assign last_bit    module uart_rx  examples/after/uart_rx.sv:71
    2  always_ff p_timer  module uart_rx  examples/after/uart_rx.sv:91
    1  module scope       module uart_rx  examples/after/uart_rx.sv:17
    1  assign rx_fall     module uart_rx  examples/after/uart_rx.sv:66
    1  assign start_ok    module uart_rx  examples/after/uart_rx.sv:67
    1  assign sample      module uart_rx  examples/after/uart_rx.sv:68
    1  assign stop_end    module uart_rx  examples/after/uart_rx.sv:69
    1  assign data_end    module uart_rx  examples/after/uart_rx.sv:72
    1  assign frame_ok    module uart_rx  examples/after/uart_rx.sv:73

TOTAL  UNITS    MAX  CONTAINER       LOCATION
   30     16     10  module uart_rx  examples/after/uart_rx.sv:17

1 files, 1 containers, 16 units, score 30, highest unit 10
0 units over the limit of 15
```

|                            | Before | After |
|:---------------------------|-------:|------:|
| Highest unit               |     45 |    10 |
| Units over the limit of 15 |      1 |     0 |
| Units that score 1 or more |      2 |    12 |
| Total of the module        |     46 |    30 |
| Exit status                |      1 |     0 |

The total is still 30. The receiver does the same work, so its conditions are still in the code. The 45 points of the one block are now 29 points in 11 units, and no condition sits more than one level deep. A reader can check each unit alone. The check of the parameter is the same in both versions, 1 point at `module scope`.

The cleanup also has a cost that the score does not show: a reader now follows named signals from one unit to the next. [What the score cannot tell you](#what-the-score-cannot-tell-you) has more on that.

The cleanup was written by hand. hairball pointed at the block, and `--explain` showed which lines carry the points.

### Check that both versions behave the same

A cleanup is only safe when the behaviour stays the same. [examples/uart_rx_tb.sv](examples/uart_rx_tb.sv) is a testbench, a program that drives the receiver in a simulator. It does two things:

- It checks the receiver: each of the 256 bytes in each parity mode, a sender whose clock is a little slow or fast, frames that must fail, a glitch on the line, and a reset in the middle of a frame.
- It sends 4000 random frames with noise and resets between them, and prints each change of the outputs with its clock cycle.

Run it once with each version and compare what the two runs print. These commands use [Icarus Verilog](https://steveicarus.github.io/iverilog/), version 13.0:

```bash
iverilog -g2012 -o before.vvp examples/uart_rx_tb.sv examples/before/uart_rx.sv
iverilog -g2012 -o after.vvp examples/uart_rx_tb.sv examples/after/uart_rx.sv
vvp before.vvp > before.txt
vvp after.vvp > after.txt
cmp before.txt after.txt && tail -n 1 after.txt
```

```text
PASS: 3607 bytes received, every check held
```

`cmp` prints nothing when the two files are equal. Each holds 11512 lines.

The testbench tries many inputs. A proof covers all of them. [examples/uart_rx_eq.sv](examples/uart_rx_eq.sv) holds both versions, gives them the same inputs, and asserts that their outputs are equal in every clock cycle. [SymbiYosys](https://github.com/YosysHQ/sby) gives that module to a solver, which searches for inputs that break an assertion:

```bash
sby -t examples/uart_rx_eq.sby
```

It runs four tasks, and each ends with `DONE (PASS, rc=0)`. Three of them are the proof for 4, 16 and 868 clock cycles in one bit. The fourth checks that the receiver in the proof can deliver a byte. These tasks ran with SymbiYosys 0.72, Yosys 0.72 and the solver Z3 5.4.2.

CI runs the same command when a file under `examples/` changes. It then changes one condition in one version and checks that the proof fails. The steps are in `.github/workflows/proof.yml`, and the tools come from the [OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build).

The proof says that the two versions are equal. It does not say that either one is a correct receiver. The first part of the testbench checks that. The proof also treats the reset as a signal that changes in step with the clock.

## Read the report

The report uses two terms.

A **unit** is the smallest piece of code with a score of its own. The intro of this page calls it a block.

| Unit | Shown as |
|:---|:---|
| `always`, `always_ff`, `always_comb`, `always_latch` block | the keyword and the label of the block: `always_ff p_state` |
| `initial`, `final` block | the keyword |
| `function`, `task` | `function clamp`, `task wait_for_ack` |
| `assign x = ...;` and `wire x = ...;` | `assign x` |
| `constraint` block of a class | `constraint c_length` |
| Everything else in a module that can score: `generate` constructs, `` `ifdef ``, expressions in the port lists of instances | `module scope` |

A **container** is what holds units: a `module`, `interface`, `program`, `package`, `class` or `checker`. Code outside all of them is listed under a container named `file`.

The second table has one row for each container:

| Column | Meaning |
|:---|:---|
| `TOTAL` | the sum of the scores of its units |
| `UNITS` | how many units it holds |
| `MAX` | the score of its highest unit |

Read the three together. A total of 120 spread over 40 units and a total of 120 in two units are different problems.

Units and containers that score 0 are left out. Pass `--all` to list them.

## What the score means

The score counts the things a reader has to keep in mind to follow a unit:

- Each `if`, `case`, loop and `? :` adds 1.
- Each of those adds 1 more for every level of nesting it sits in. An `if` inside an `if` inside a `case` adds 3.
- `else` and `else if` add 1, with nothing extra for nesting.
- A run of `&&` or `||` adds 1. A change from one to the other adds 1 more.
- Straight-line code adds nothing. A module with 30 plain registers and 30 plain assignments scores 0.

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

This unit scores 10. The same logic written as `if (valid && !busy && addr_hit && write)` scores 2.

The method is Sonar's Cognitive Complexity[^paper], adapted to hardware code. A few rules differ because hardware code differs from software. For example, the reset `if` / `else` that wraps almost every clocked block is free, and a `generate` or an `` `ifdef `` counts as a branch. [docs/metric.md](docs/metric.md) has every rule, the reason for it, and 16 worked examples.

Testbench code is scored by the same rules. A constraint of a class is scored like the statements it reads as, and a `randcase` costs what a `case` costs.

> [!NOTE]
> The rules for constraints, for `randcase` and for the statements of an assertion are new in release 0.3.0. Release 0.2.0 scores a constraint 0 and does not charge a `randcase`.

### What counts as a high score

hairball was run on four open-source designs: PicoRV32, SERV, Ibex and part of OpenTitan. Leaving out `assign` statements, they hold 1527 units:

- Half of them score 2 or less.
- 9 in 10 score 13 or less.
- About 1 in 12 scores more than 15, and about 1 in 25 scores more than 25.
- The highest is 447: the main state machine of PicoRV32, one `always` block of about 570 lines.

The default limit is 15. Expect hairball to report some units the first time you run it on an existing design. [Start with a baseline](#start-with-a-baseline) shows how to accept those and still stop new ones. Section 8 of [docs/metric.md](docs/metric.md) has the full tables.

### A state machine with 8 or more states

A state machine is most often one `case` on the state, with an `if` in each item that picks the next state. The `case` adds 1, and each of those `if`s adds 2. So a machine with one condition for each state scores 1, plus 2 for each state: 15 with 7 states and 17 with 8.

That puts a machine with 8 or more states over the default limit, even when it is written like the block `p_state` of the [example](#after-each-condition-has-a-name). hairball has no separate rule for state machines, and the limit is the same for them. What to do with such a block:

1. Give the conditions names first, as the example does. That leaves one `if` in each state.
2. If the block is still over the limit, accept it with a [waiver](#accept-one-block-with-a-reason) that says why, or record it in a [baseline](#start-with-a-baseline). hairball then fails when the block gets worse.

In the four designs above, the 7 state machines with 8 or more states sit in blocks that score from 42 to 447. None of them is near the limit, and a kinder rule for `case` would bring none of them under it. Section 8 of [docs/metric.md](docs/metric.md) has the numbers, and choice H2 in its section 9 says why the rule stays as it is.

## Use it

### Set the limit

A unit may score 15 by default. A score equal to the limit passes.

```bash
hairball --threshold 20 examples/before          # a unit may score 20
hairball --no-threshold examples/before          # report the scores and set no limit
hairball --module-threshold 40 examples/before   # also limit the total of each container
```

A unit over the limit prints one line in the form a compiler uses for an error, so an editor or a CI log can link to the file and line:

```text
examples/before/uart_rx.sv:65: error: [unit-score] always_ff in module uart_rx scored 45 (max 15)
```

A container over `--module-threshold` prints the same kind of line with `[module-score]`:

```text
examples/before/uart_rx.sv:17: error: [module-score] module uart_rx scored 46 (max 40)
```

| Exit status | Meaning |
|:---:|:---|
| 0 | every file was scored, and no score is over a limit |
| 1 | a unit or a container is over its limit and no [baseline](#start-with-a-baseline) or [waiver](#accept-one-block-with-a-reason) covers it, or a waiver or a line of the baseline is out of date |
| 2 | a wrong argument, a file that could not be read or scored, a baseline that could not be read or written, or with `--strict` a file with a region that did not parse |

hairball does not score a file that is larger than 64 MiB, or one whose syntax tree is deeper than 8,192 levels. It names the file on the standard error and scores the rest. The deepest file of the four designs above has 111 levels, so only generated code gets near the second limit.

In CI, run hairball as one step of the job. Any status other than 0 fails the step. [Run it in CI](#run-it-in-ci) has a job to copy.

### Leave out code you do not maintain

Generated code and vendor IP often score high, and nobody on your team edits them. `--exclude` leaves a file or a folder out. Give it once for each path:

```bash
hairball --exclude before examples               # all of examples/ except examples/before/
hairball --exclude ip --exclude sim/models rtl   # two excludes
```

An exclude matches where its names appear in a path as whole names, one after the other, at any depth:

| Exclude | Leaves out | Keeps |
|:---|:---|:---|
| `ip` | `rtl/ip/pll.v`, `rtl/core/ip/fifo.v` | `rtl/ip_wrap/top.v` |
| `sim/models` | `sim/models/ram.v`, `block/sim/models/rom.v` | `sim/tb/models.v` |
| `pll.v` | `rtl/ip/pll.v` | `rtl/ip/pll_bb.v` |

There are no wildcards. A folder that is left out is never opened. An exclude also holds for a file that you give by name, so you can pass a list of changed files as it is.

### Run it in CI

The Linux program of a release is one static file, so a CI job has nothing else to install. The job downloads the archive, checks its SHA-256 and runs the program. This GitHub Actions workflow scores the folder `rtl` of each pull request:

```yaml
name: hairball
on: pull_request

permissions:
  contents: read

jobs:
  hairball:
    runs-on: ubuntu-latest
    env:
      VERSION: v0.4.0
      SHA256: e898acda43bf17a8bacafccc0aeea2fdc810c1fd022c79f779586966f6abd17a
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
      - name: Install hairball
        run: |
          cd "$RUNNER_TEMP"
          name="hairball-$VERSION-x86_64-linux"
          curl -fsSLO "https://github.com/c4milo/hairball/releases/download/$VERSION/$name.tar.gz"
          echo "$SHA256  $name.tar.gz" | sha256sum --check
          tar -xzf "$name.tar.gz"
          echo "$PWD/$name" >> "$GITHUB_PATH"
      - name: Score the RTL
        run: hairball rtl
```

The job fails when a unit scores more than 15, and when hairball cannot read or score a file. The log holds the report, with one `error:` line for each unit over the limit. The last step takes every option of this page: `--threshold`, `--exclude`, and `--strict` to fail on a file with a region that did not parse.

For another release, change `VERSION` and `SHA256`. For a runner on arm64 Linux, change `x86_64-linux` to `aarch64-linux`, and `SHA256` with it. The file `SHA256SUMS` of each release lists the archives with their SHA-256. The SHA-256 is written in the job so that the step fails if the archive of a release is ever replaced.

Another CI system runs the same three commands, `curl`, `sha256sum` and `tar`, on any Linux image that has them. Only the line with `GITHUB_PATH` is specific to GitHub Actions. It puts the folder of the program on the `PATH` of the steps that follow.

A design that already exists will likely fail its first run. [Start with a baseline](#start-with-a-baseline) shows how to accept the scores it has today, and two ways to start without one.

### Start with a baseline

A design that already exists has units over the limit, and nobody cleans them all up before the first CI run. A baseline is a file that records the scores that are over a limit today. With it, hairball fails only for what the file does not record: a new unit over the limit, or a recorded unit that got worse.

> [!NOTE]
> The two baseline options are new in release 0.3.0. Release 0.2.0 does not have them.

Write the baseline once, and commit it with the design:

```bash
hairball --write-baseline hairball-baseline.txt rtl
```

Then give it to each run:

```bash
hairball --baseline hairball-baseline.txt rtl
```

```text
SCORE  UNIT          CONTAINER       LOCATION
   45  always_ff     module uart_rx  rtl/uart_rx.sv:65
    1  module scope  module uart_rx  rtl/uart_rx.sv:17

TOTAL  UNITS    MAX  CONTAINER       LOCATION
   46      3     45  module uart_rx  rtl/uart_rx.sv:17

1 files, 1 containers, 3 units, score 46, highest unit 45
1 units over the limit of 15, 1 of them in the baseline
```

The report still ranks every unit. The block that scores 45 has no `error:` line, because the baseline records it at 45. The exit status is 0.

**A recorded unit that gets worse fails the run.** One more nested `if` in that block takes it to 47:

```text
rtl/uart_rx.sv:65: error: [unit-score] always_ff in module uart_rx scored 47 (max 15, the baseline records 45)
```

A unit over the limit that the baseline has no line for ends with `(max 15, not in the baseline)`.

**A recorded unit that gets better fails the run too**, until the baseline is written again. This is the run after the cleanup of the [example](#example-clean-up-a-block-that-scores-45):

```text
hairball-baseline.txt:5: error: [baseline] always_ff in module uart_rx of rtl/uart_rx.sv is recorded at 45 and is no longer over the limit

1 files, 1 containers, 16 units, score 30, highest unit 10
0 units over the limit of 15, 0 of them in the baseline
1 lines of the baseline are out of date; --write-baseline writes it again
```

Run the first command again and commit the file with the cleanup. The file then no longer holds the old score. If the block grows back later, the run fails until someone adds a line to the baseline, and a reviewer sees that line in the diff. If the old line could stay, the block could grow back to 45 with no error.

The baseline is a text file with one line for each recorded score. The fields of a line are parted by a tab:

```text
# hairball baseline 1
# Each line is a unit, or the total of a container, that was over its limit when this
# file was written. Fields, parted by a tab: score, kind, name, container, and the
# path from this folder. Do not edit it: `hairball --write-baseline` writes it again.
45	always_ff	-	module uart_rx	rtl/uart_rx.sv
```

| Field | In the line above | Meaning |
|:---|:---|:---|
| score | `45` | the score when the file was written |
| kind | `always_ff` | the kind of the unit, or `total` for the total of a container |
| name | `-` | the name of the unit, or `-` when it has none |
| container | `module uart_rx` | the container that holds the unit |
| path | `rtl/uart_rx.sv` | the source file, from the folder of the baseline file |

How hairball matches the lines of the file to the units of a run:

- **A line holds no line number.** Code that moves inside a file, or that is added above a block, does not change the baseline.
- **A unit with a name is matched by its name.** A block with a label (`begin : p_rx`), a function and a task have a name. An `assign` has the name of the signal it drives.
- **Blocks with no label are matched as a group.** Nothing tells an `always` block with no label from the next one. So for each module and each kind of block, hairball compares the scores over the limit with the scores in the file, the highest with the highest. The run passes when the two lists are equal. If two such blocks of one module trade their scores, the run passes too. Give a block a label to record it on its own.
- **A rename needs a new baseline.** A unit that gets another name, or that moves to another module or file, is a new unit for the baseline.
- **Paths start at the folder of the baseline file.** So hairball can run from any folder, with relative or absolute paths.
- **A run may score part of the design.** A line for a file that exists and that the run did not score is left alone. A line for a file that is gone is out of date.
- **The total of a container has a line too**, with the kind `total`, when the run sets `--module-threshold`.
- **Write the baseline with the limits that CI uses.** The file holds the scores over the limits of the run that wrote it. After a change of `--threshold` or `--module-threshold`, write it again.

`--write-baseline` writes nothing when a path could not be read or scored, so a design that was only partly read does not become the baseline. The two options do not go together in one run.

In the job of [Run it in CI](#run-it-in-ci), the last step becomes `hairball --baseline hairball-baseline.txt rtl`.

Two other ways to start need no baseline:

- Leave out the files that hold the units over the limit, each with an `--exclude`. Take a file back in when its units are cleaned up.
- Raise `--threshold` to the highest score of the design, and lower it as the highest units are cleaned up. Until then, new code may score that high too. `hairball --top 1 --no-threshold rtl` shows that score.

### Accept one block with a reason

Some blocks are over the limit and should stay as they are, such as a decoder that follows a table in a spec. A waiver accepts one of them. It is a comment on a line of its own, right above the block:

```systemverilog
  // hairball: allow 45, the states follow the table in the protocol spec
  always_ff @(posedge clk or negedge rst_n) begin
```

> [!NOTE]
> Waivers are not in release 0.4.0. Until the next release, [build hairball yourself](#quick-start) to use them.

The block keeps its score and its place in the report. It has no `error:` line, and the last line counts it:

```text
1 files, 1 containers, 3 units, score 46, highest unit 45
1 units over the limit of 15, 1 of them waived
```

The number is the highest score that the waiver accepts. A block that grows past it fails the run. This is the run when the comment says `allow 44`:

```text
rtl/uart_rx.sv:66: error: [unit-score] always_ff in module uart_rx scored 45 (max 15, the waiver on line 65 allows 44)
```

What to know when you write one:

- **The reason is required.** `--explain` prints it next to the score, and `--json` has it for each unit.
- **A waiver covers one unit**: the one that starts on the next line of code. Blank lines, other comments and attributes such as `(* keep *)` may come between. Right above a `module`, it covers the row `module scope`. The row `file scope`, which holds what is outside each module, cannot have a waiver, so use the baseline for it. No comment turns the limit off for a file.
- **A waiver that is not needed fails the run.** When the unit is back under the limit, remove the comment. If it stayed, the block could grow again with no error.
- **A comment that starts with `hairball:` and is not a waiver of a unit fails the run too**, so that a typing error does not pass in silence. The line says what is wrong with it.
- **It has no effect on the total of a container** that `--module-threshold` limits.
- **It takes the place of a line in the [baseline](#start-with-a-baseline).** `--write-baseline` leaves out a unit with a waiver. After you add one for a recorded unit, write the baseline again.
- **With `--no-threshold`, no waiver is checked**, since no unit has a limit.

Use a baseline for the scores that a design has on the first day, and a waiver for a block that a reviewer has looked at and agreed to. For code that you cannot edit, use `--exclude` or the baseline.

### See where a score comes from

`--explain` lists every point of every score with its line. A score over its limit is marked, with the reason of its waiver when it has one. With a baseline, the mark also says if the baseline covers the score.

```bash
hairball --explain examples/before/uart_rx.sv
```

```text
examples/before/uart_rx.sv  score 46
  module uart_rx  line 17  score 46
    module scope  line 17  score 1
      line 46  +1  generate if
    always_ff  line 65  score 45  (over the limit of 15)
      line 66  +0  reset frame
      line 78  +1  if
      line 79  +2  if  (nesting 1)
      line 79  +1  &&
      line 83  +1  else if
      line 84  +2  if  (nesting 1)
      line 85  +3  if  (nesting 2)
      line 92  +1  else
      line 95  +1  else
      line 98  +1  else if
      line 99  +2  if  (nesting 1)
      line 101  +3  if  (nesting 2)
      line 105  +4  if  (nesting 3)
      line 106  +5  if  (nesting 4)
      line 110  +1  else
      line 111  +4  if  (nesting 3)
      line 116  +1  else
      line 119  +1  else
      line 120  +2  if  (nesting 1)
      line 122  +3  if  (nesting 2)
      line 123  +4  if  (nesting 3)
      line 127  +1  else
      line 130  +1  else
```

The line `+0  reset frame` is the reset `if` / `else` around the block. It is free, and the code inside it starts again at nesting 0.

The line `+1  generate if` is the `if` at line 46 that checks the parameter `CLKS_PER_BIT`. It stands outside every block, so its point goes to `module scope`. A tool answers such an `if` when it builds the design, and hairball counts it like any other `if`.

### Read the report from a script

`--json` writes one object: the tool and its version, the limits, the totals, then each file with its containers, its units and their increments. The exit status is the same as for the table. With `--baseline`, `baseline` holds the path of the file and each of its lines that is out of date, and `in_baseline` is true for a score that the baseline covers. `waiver` holds the line, the number and the reason of the [waiver](#accept-one-block-with-a-reason) above a unit, and `waived` is true when it covers a score over the limit. `waiver_faults` lists the comments that start like a waiver and are none.

```bash
hairball --json testdata/snippets/01_mux_assign.sv
```

<details>
<summary>The JSON for a file with one unit</summary>

```json
{
  "tool": "hairball",
  "version": "0.4.0",
  "limits": {
    "unit": 15,
    "module": null
  },
  "summary": {
    "files": 1,
    "containers": 1,
    "units": 1,
    "score": 1,
    "max_unit": 1,
    "unparsed_files": 0,
    "units_over_limit": 0,
    "containers_over_limit": 0,
    "units_in_baseline": 0,
    "containers_in_baseline": 0,
    "baseline_stale": 0,
    "units_waived": 0,
    "waivers_stale": 0
  },
  "baseline": null,
  "files": [
    {
      "path": "testdata/snippets/01_mux_assign.sv",
      "score": 1,
      "unparsed": [],
      "waiver_faults": [],
      "containers": [
        {
          "kind": "module",
          "name": "mux_assign",
          "line": 2,
          "score": 1,
          "max_unit": 1,
          "over_limit": false,
          "in_baseline": false,
          "units": [
            {
              "kind": "assign",
              "name": "y",
              "line": 8,
              "score": 1,
              "over_limit": false,
              "in_baseline": false,
              "waived": false,
              "waiver": null,
              "increments": [
                {
                  "line": 8,
                  "cost": 1,
                  "nesting": 0,
                  "what": "?:"
                }
              ]
            }
          ]
        }
      ]
    }
  ]
}
```

</details>

### Send the findings to GitHub code scanning

`--sarif` writes the findings of a run as [SARIF](https://docs.oasis-open.org/sarif/sarif/v2.1.0/sarif-v2.1.0.html) 2.1.0, the format that [GitHub code scanning](https://docs.github.com/en/code-security/reference/code-scanning/sarif-files/sarif-support) reads. GitHub then shows each finding as an alert on its line. The exit status is the same as for the table.

> [!NOTE]
> `--sarif` is new in release 0.4.0. Release 0.3.0 does not have it.

```bash
hairball --sarif examples/before > hairball.sarif
```

The report is JSON with a line for each member, as `--json` writes it. It holds five rules, and one result for each finding:

| Rule | A result is | Level |
|:---|:---|:---|
| `unit-score` | a unit over its limit, at the first line of the unit | `error` |
| `module-score` | a container over the limit of `--module-threshold`, at its first line | `error` |
| `baseline` | a line of the [baseline](#start-with-a-baseline) that is out of date | `error` |
| `not-parsed` | a region that the parser did not read, over its lines | `warning` |
| `waiver` | a [waiver](#accept-one-block-with-a-reason) that no unit needs, or a comment that starts like one and is none | `error` |

- The message of a result starts with the text of the `error:` line that the table prints for it.
- A result of `unit-score` lists each increment of the unit in `relatedLocations`, with its line and the words of `--explain`.
- The message of such a result has a second sentence that links the five largest increments. GitHub shows an increment only where the message links it, and these five say where to cut first. `--explain` lists each one.
- A score that a waiver or the baseline covers is no result. GitHub shows each result as an open alert, so the report holds what fails the run and the regions that were not parsed.
- A path is written as it was given, as a URI. Run hairball from the root of the repository, so that GitHub finds the files.

<details>
<summary>The result for the example, with the first 2 of its 23 increments</summary>

```json
{
  "ruleId": "unit-score",
  "ruleIndex": 0,
  "level": "error",
  "message": {
    "text": "always_ff in module uart_rx scored 45 (max 15). The largest points: [+5 if (nesting 4) on line 106](14), [+4 if (nesting 3) on line 105](13), [+4 if (nesting 3) on line 111](16), [+4 if (nesting 3) on line 123](21), [+3 if (nesting 2) on line 85](7)."
  },
  "locations": [
    {
      "physicalLocation": {
        "artifactLocation": {
          "uri": "examples/before/uart_rx.sv"
        },
        "region": {
          "startLine": 65,
          "endLine": 65
        }
      }
    }
  ],
  "relatedLocations": [
    {
      "id": 1,
      "physicalLocation": {
        "artifactLocation": {
          "uri": "examples/before/uart_rx.sv"
        },
        "region": {
          "startLine": 66,
          "endLine": 66
        }
      },
      "message": {
        "text": "+0 reset frame"
      }
    },
    {
      "id": 2,
      "physicalLocation": {
        "artifactLocation": {
          "uri": "examples/before/uart_rx.sv"
        },
        "region": {
          "startLine": 78,
          "endLine": 78
        }
      },
      "message": {
        "text": "+1 if"
      }
    }
  ]
}
```

</details>

To send the report from the workflow of [Run it in CI](#run-it-in-ci), give it one more permission:

```yaml
permissions:
  contents: read
  security-events: write
```

Then put these two steps in the place of its last step:

```yaml
      - name: Score the RTL
        run: hairball --sarif rtl > hairball.sarif
      - name: Send the findings to GitHub
        if: ${{ !cancelled() }}
        uses: github/codeql-action/upload-sarif@536ab0cf61cdc964bbc218ac93b5274e7c297b2c # v4.39.7
        with:
          sarif_file: hairball.sarif
          category: hairball
```

The first step still fails the job when a score is over a limit, and `if: ${{ !cancelled() }}` lets the second step run after that. The log of the first step holds the warnings and no table, since the report goes to the file.

Three limits are GitHub's:

- GitHub shows an alert in a pull request when the pull request changes the lines of the alert. For a unit that is its first line. Each other alert is in the Security tab of the repository.
- A pull request from a fork gets a token that cannot write, so the second step fails there.
- A private repository needs GitHub Code Security for code scanning.

### Options

| Option | What it does | Default |
|:---|:---|:---|
| `--threshold N` | exit with status 1 when a unit scores more than N | 15 |
| `--no-threshold` | set no limit for a unit | |
| `--module-threshold N` | exit with status 1 when a container scores more than N | no limit |
| `--exclude PATH` | leave out the files and folders named PATH, at any depth. Give it once for each path | nothing is left out |
| `--baseline FILE` | pass a score over a limit when FILE records it, and exit with status 1 when a line of FILE is out of date. See [Start with a baseline](#start-with-a-baseline) | no baseline |
| `--write-baseline FILE` | write each score that is over a limit to FILE, as the baseline for the runs that follow | |
| `--top N` | list only the N units with the highest scores. The table of containers stays whole | every unit |
| `--all` | list the units and containers that score 0 too | |
| `--explain` | list each increment of each score, with its line | |
| `--json` | write the report as JSON | |
| `--sarif` | write the findings as SARIF 2.1.0, for [GitHub code scanning](#send-the-findings-to-github-code-scanning) | |
| `--strict` | exit with status 2 when part of a file did not parse | |
| `--verbose` | log each file as it is scored | |
| `--version` | print the version | |
| `-h`, `--help` | print the help | |

When `--threshold` and `--no-threshold` are both given, the last one holds. `--baseline` and `--write-baseline` do not go together. Of `--explain`, `--json` and `--sarif`, the last one holds too.

## What the score cannot tell you

A low score says that a unit has few branches to hold in mind. It says nothing about the rest:

- **Whether the hardware is correct, fast or small.** hairball reads the shape of the code and nothing else.
- **How units interact.** Fifty simple blocks that read and write each other's signals can be harder than one big block. Each unit is scored alone.
- **Data path difficulty.** A block of arithmetic with no branches scores 0, even when the arithmetic is subtle.
- **Timing.** Clock domain crossings and pipeline depth are invisible to it.
- **Bit widths and types.** hairball reads syntax and does not compile the design. So it cannot tell a one-bit flag from a 32-bit mask, and `&` and `|` count only where a condition is expected.
- **Which configuration you build.** Every branch of an `` `ifdef `` and of a `generate` is scored, even branches that are never built together.
- **Macros.** A macro call is free. Its body and its arguments are not scored. An assertion or a constraint that is written as a macro call scores 0.
- **What an assertion checks, properties, sequences and covergroups.** They score 0. The statements that an assertion holds are scored like any other statement.
- **`specify` blocks, `clocking` blocks and `primitive` tables.** They score 0. They are tables and lists, with no flow to follow.
- **Names, comments and layout.** Bad names make any score look better than the code reads.
- **Size.** A long block with no branches scores low.

> [!WARNING]
> hairball does not run the preprocessor. Where a macro or an `` `ifdef `` breaks the syntax of a file, the parser cannot read those lines. Two examples are a macro in the place of a module name and an `` `ifdef `` in the middle of a port list. hairball then warns, gives those lines no score and scores the rest of the file. `--explain` lists the lines. With `--strict` this is an error. In the four designs above, 51 lines in 14 files of 300 did not parse.

## Develop

```bash
zig build test
```

This runs everything a change has to pass:

- The tests of each module. `zig build test-score` and the like run one module alone.
- A comparison of what the program prints for `testdata/` and `examples/` with the stored expected results in `testdata/expected/`. After a change of behaviour, `zig build test -Dupdate-golden` writes them again, and the stored baseline `testdata/baseline/same.txt` with them. Read the diff before you commit it.
- The lint and the cognitive complexity limit of [pepegrillo](https://github.com/c4milo/pepegrillo) over hairball's own Zig code. A function scores 15 or less, a file holds 500 lines or less, a number over 1 has a name, and a module imports another by its name. `tools/lint.zig` holds the rules and their settings.
- The format check, `zig fmt`.

CI runs the same command on Linux (x86-64 and aarch64) and on macOS (arm64), for each push to `main` and each pull request, once for the debug build and once with `-Drelease`. `.github/workflows/ci.yml` holds the steps, and `tools/install_zig.sh` installs the pinned Zig release there.

`zig build dist` builds the archives of a release in `zig-out/dist`: the program for Linux and macOS, each on x86-64 and aarch64, and `SHA256SUMS`. The Linux programs are static. Each archive also holds the licenses of the code that the program links. A tag `v<version>` pushed to GitHub runs `.github/workflows/release.yml`, which runs the tests, builds the archives and publishes them as a release. Started by hand on a branch, the workflow does the same and publishes nothing. After a release, write its version and the SHA-256 of its x86-64 Linux archive into the job of [Run it in CI](#run-it-in-ci) and into `.github/workflows/readme.yml`. That workflow runs the same job on `examples/after` when this page changes, and it fails when the two jobs differ.

Commit messages are [Conventional Commits](https://www.conventionalcommits.org): `type(scope): description`, for example `feat(score): count generate loops`. `zig build lint-commits` checks the commits of a branch, and `zig build hooks` installs a pre-push hook that does the same. `tools/commit_lint.zig` lists the scopes.

### Keep the example and the demo in step

Three places show what hairball prints for `examples/`: this page, the video, and the files `testdata/expected/example_*`. `zig build test` checks the last of the three. When it reports a change there, update the samples on this page and the three scenes in `docs/demo/compositions/`. They hold a copy of the code, of the report and of the points that `hairball --explain` lists. The last scene holds the sums of those points.

`docs/demo/` is a [HyperFrames](https://github.com/heygen-com/hyperframes) project: HTML that renders to video. To render the video again you need Node.js 22 or later and FFmpeg:

```bash
npx hyperframes@0.9.52 render docs/demo --format mp4 --fps 30 --quality looks -o docs/demo/hairball.mp4
```

`npx` downloads HyperFrames the first time. The render also needs the network: the page loads the GSAP animation library from the jsDelivr CDN, and HyperFrames fetches the JetBrains Mono font from Google Fonts.

GitHub shows a video player on this page only for a file that was uploaded to GitHub as an attachment. A link to `docs/demo/hairball.mp4` stays a link. After a render, drag the new file into a comment box on github.com, for example in a new issue of this repository. GitHub uploads the file and writes its URL into the box. Put that URL in place of the one at the top of this page, on a line of its own.

### Layout

| Path | What is there |
|:---|:---|
| `docs/metric.md` | the rules of the score and the worked examples |
| `docs/demo/` | the video at the top of this page and its source |
| `examples/` | a UART receiver before and after a cleanup, its testbench, and a proof that the two behave the same. Written for this project |
| `src/prefilter/` | blanks the arguments of macro calls before the parser sees the file |
| `src/score/` | the scorer: one walk over the syntax tree of a file |
| `src/baseline/` | the baseline file, and the comparison of its lines with the scores of a run |
| `src/report/` | the table, the `--explain` list, the JSON and the SARIF |
| `src/cli/` | the arguments, the search for files and the exit status |
| `testdata/snippets/` | the 16 examples of `docs/metric.md`, written for this project |
| `testdata/limits/` | a file with one unit at the default limit and one unit over it |
| `testdata/baseline/` | a small design and two baselines for it: one that is up to date and one that is older |
| `testdata/waivers/` | a file with two waivers that hold, and a file with each fault that a waiver can have |
| `testdata/expected/` | the stored expected results |
| `tools/` | hairball's settings for pepegrillo's lint, complexity score and commit linter, and the script that installs Zig in CI |

## Sponsor

[CoreWeave](https://www.coreweave.com) sponsors hairball.

## Credits and license

hairball is under the [Apache License 2.0](LICENSE).

- The parser is [tree-sitter](https://github.com/tree-sitter/tree-sitter) with [tree-sitter-systemverilog](https://github.com/gmlarumbe/tree-sitter-systemverilog) by Gonzalo M. Larumbe. Both are under the MIT license.
- The designs of section 8 of `docs/metric.md` are not part of this repository. That section names each one with its license and its commit.
- The demo is rendered with [HyperFrames](https://github.com/heygen-com/hyperframes) and set in JetBrains Mono.

[^paper]: G. Ann Campbell, "Cognitive Complexity: a new way of measuring understandability", SonarSource, version 1.7, 29 August 2023.
