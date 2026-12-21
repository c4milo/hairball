# Cognitive complexity for Verilog and SystemVerilog

Status: draft 8, 2026-12-21. All choices are decided (section 9), the default threshold included. The tool that computes this score is `hairball`. Section 8 holds its results on four open-source designs and on the verification code of two of them.

## 1. What the score is for

The score estimates how hard a piece of RTL is for a person to follow. A higher number means the reader has more branches to keep in mind at once. Use it to find the blocks worth a second look in review, and to stop new code from getting worse.

RTL (register transfer level) is the style of Verilog that describes real hardware: registers that hold values, and the logic between them.

The score says nothing about whether the hardware is correct, fast or small. Section 10 lists what it leaves out.

## 2. The starting point: Sonar's Cognitive Complexity

Source: G. Ann Campbell, "Cognitive Complexity: a new way of measuring understandability", SonarSource, version 1.7, 29 August 2023. The summary below is in my words. Read the paper for the original wording.

The paper wants a number that matches how hard code is to read. McCabe's cyclomatic complexity counts paths through the code. A flat `switch` with four cases and three loops nested in each other can get the same cyclomatic number, and most readers find the loops much harder. The paper uses three rules:

1. Ignore shorthand. If a construct lets the writer say several statements in one readable piece, it costs nothing. A function call is the main example.
2. Add 1 for each break in the linear flow. Code is read top to bottom. A branch or a loop interrupts that.
3. Add more when breaks are nested. A branch inside a branch inside a loop is harder than three branches in a row.

It names four kinds of increment:

| Kind | What it does | Examples in the paper |
|---|---|---|
| Structural | +1, plus the nesting penalty. Its body is one level deeper. | `if`, `? :`, `switch`, loops, `catch`, `#if` |
| Hybrid | +1, no nesting penalty. Its body is one level deeper. | `else if`, `else` |
| Fundamental | +1, no nesting penalty, no effect on depth. | a run of `&&` or `\|\|`, `goto`, a jump to a label, recursion |
| Nesting | +1 for each level of nesting around a structural item. | |

An `if` at the top of a function costs 1. The same `if` inside a `for` inside another `if` costs 3: 1 for itself and 2 for the levels around it.

Other points from the paper that matter for this document:

- A `switch` costs 1 in total, however many cases it has. It compares one value with a list of constants, and a reader takes that in quickly.
- `else if` and `else` cost 1 each with no nesting penalty. The reader already paid for the `if`.
- A run of the same logical operator costs 1. `a && b && c` costs 1. Each change of operator starts a new run, so `a && b || c` costs 2.
- An early `return` is free. `goto`, and a `break` or `continue` that names a label, cost 1.
- The function itself costs nothing. That is why scores can be added up. A class full of trivial functions adds up to about zero, and a class with one tangled function stands out.
- Preprocessor conditionals (`#if`, `#ifdef`) count as structural. Code inside them is one level deeper.
- Appendix A allows narrow exceptions where a language forces an idiom that the rules would punish unfairly. The paper calls them compensating usages and says to add them slowly.
- The paper gives no threshold.

## 3. What is different about RTL

Software runs one statement after another. RTL describes hardware, and all of the hardware is active at the same time. Three things follow from that.

**A module is a set of small parallel pieces.** The pieces are `always` blocks and `assign` statements. Each one describes some logic that is active all the time, next to the others. Inside one `always` block the code still reads top to bottom, and `if` and `case` choose which value a signal gets. Sonar's rules fit well inside a block. They have nothing to say about how blocks affect each other.

**Branches become selectors.** An `if` in RTL does not skip code. It builds a selector that picks one of several values. The reader's question is "under which conditions does this signal get this value?". Nesting makes that question harder, in the same way it does in software.

**Some patterns are forced by the hardware.** Nearly every clocked block starts with `if (reset) ... else ...`. A continuous assignment cannot contain an `if`, so a priority choice is written there as a chain of `? :`. These are idioms in the sense of the paper's Appendix A.

### Hardware words used in this document

| Word | Plain meaning |
|---|---|
| Module | The unit of hardware design. Like a class with wires for inputs and outputs. |
| Signal | A named wire or register. The hardware version of a variable. |
| `always` block | A block of statements that describes logic which is always active. `always_ff`, `always_comb` and `always_latch` are the SystemVerilog forms that state the intent. |
| Clocked block (sequential logic) | An `always` block that updates its signals only on a clock edge, for example `always_ff @(posedge clk)`. It describes registers (also called flip-flops), which are the memory of the design. |
| Combinational logic | Logic with no memory. The outputs depend only on the current inputs. `always_comb` and `assign` describe it. |
| Reset | A signal that forces registers to a known starting value. |
| Mux (multiplexer) | A selector. `sel ? a : b` and `if (sel) y = a; else y = b;` both build one. |
| Latch | A memory element that appears when combinational code does not give a signal a value on every path. It is usually a mistake. |
| Continuous assignment | `assign y = expr;`. One line of combinational logic outside any block. |
| `generate` | Build-time `if`, `case` and `for` at module level. They decide which hardware exists, based on parameters. |
| Preprocessor, `` `ifdef `` | Text-level switches applied before the compiler reads the code. Same idea as `#ifdef` in C. |
| Blocking and nonblocking assignment | `=` takes effect at once, in order, like software. `<=` takes effect at the end of the time step, so all registers update together. |
| State machine (FSM) | A register that holds the current state, plus a `case` on that state that picks the next one. |
| Testbench | Simulation-only code that drives and checks a design. It uses `initial` blocks, tasks, delays and real loops. |
| Assertion | A check that a rule holds while the design runs: `assert (a \|\| b);`. A `property` or a `sequence` gives such a rule a name. |
| Constraint | A rule that limits the random values that a test may pick. It is written in a class. |
| Covergroup | A table of the cases that the tests should reach. The simulator records which of them it has seen. |

## 4. The rules

Each row says whether a construct counts, how much, and why. "Deeper" means statements inside it are scored one nesting level down. V1 to V11 mark the places where this metric leaves Sonar's rules, or where a reader might expect it to. Section 9 records the decision on each.

### 4.1 Branches

| Construct | Cost | Nesting penalty | Body deeper | Why |
|---|---|---|---|---|
| `if` | +1 | yes | yes | Same as Sonar. It adds a condition the reader must hold on to. |
| `else if` | +1 | no | yes | Same as Sonar. Hybrid. |
| `else` | +1 | no | yes | Same as Sonar. Hybrid. |
| `case`, `casez`, `casex`, `case ... inside` | +1 for the whole statement | yes | yes, each item body | Same as Sonar's `switch`. One selector is compared with a list of constants or patterns. A decoder with 40 items reads like a table. |
| `case` with a constant selector, such as `case (1'b1)` (V4) | +1 for the statement, then +1 for each item after the first, `default` included | yes for the statement, no for the items | yes | Each item is its own free-form condition, checked in order. That is an `if` / `else if` chain with a different spelling, so it is charged like one. |
| The reset frame of a clocked block (V1) | 0 | no | no | See 4.5. |
| `unique`, `unique0`, `priority` in front of `if` or `case` | 0 | | | They are promises to the tools about overlap. They add no branch. |

`casez` and `casex` allow "don't care" bits in the items. That makes items overlap, and overlap is a source of bugs. It is still one selector against a table, so the cost stays 1. Linters already have rules about `casex`.

### 4.2 Loops

| Construct | Cost | Nesting penalty | Body deeper | Why |
|---|---|---|---|---|
| `for`, `foreach`, `while`, `do ... while`, `repeat`, `forever` | +1 | yes | yes | Same as Sonar. |

In RTL a `for` loop does not run over time. The tools unroll it into copies of the same logic. The reader still has to think "for each `i`", and still has to see how one pass affects the next (see example 10), so it costs the same as a software loop. In testbench code the loops are real loops.

### 4.3 Expressions

| Construct | Cost | Nesting penalty | Deeper | Why |
|---|---|---|---|---|
| `cond ? a : b` | +1 | yes | yes, both sides | Same as Sonar. It is an `if` / `else` in one expression. |
| `? :` on the false side of another `? :` (V2) | +1 | no | no, it stays at the level of the first one | A chain `c1 ? a : c2 ? b : c` is how a priority choice is written in an `assign`, where `if` is not allowed. It reads top to bottom like `else if`, so it is charged like `else if`. |
| `? :` in a constant expression (V6) | the same as any other `? :` | the same | the same | The value of a `localparam`, the test of a generate `if` and the range of a declaration are fixed when the design is built. The reader still has to follow the choice to know a width or a mode, as with a generate `if`. A chain there is charged as a chain. |
| A run of `&&` or of `\|\|` | +1 per run | no | no | Same as Sonar. `a && b && c` is 1. `a && b \|\| c` is 2. |
| `&` and `\|` inside a condition (V3) | counted as `&&` and `\|\|` | no | no | See below. |
| `!`, `~`, `^`, comparisons, arithmetic, shifts | 0 | | | Same as Sonar. |
| Reduction operators (`&bus`, `\|bus`, `^bus`), `inside`, `{...}` concatenation | 0 | | | Shorthand. `x inside {A, B, C}` replaces a run of `\|\|`. |

**How runs are counted.** Take one expression. List its `&&` and `||` operators in source order, looking through plain parentheses. Add 1 for the first operator. Add 1 each time an operator differs from the one before it. A group under `!` or `~` is its own expression, and so is each argument of a function call and each side of a `? :`. This matches both examples in the paper.

**Why `&` and `|` count inside conditions (V3).** In Verilog, one-bit signals are combined with `&` and `|` as often as with `&&` and `||`. `if (valid & ready)` and `if (valid && ready)` build the same hardware and read the same. If only `&&` counted, the score would depend on a style habit. Outside a condition the tool cannot tell a one-bit flag from a 32-bit mask without compiling the whole design, so there only `&&` and `||` count.

**What a condition is.** The test of an `if` or `else if`, procedural or generate. The test of a `for`, `while` or `do ... while` loop. The part of a `? :` before the `?`. Each item of a `case` with a constant selector (V4).

**Where in a condition `&` and `|` count.** Start at the top of the condition and go down through parentheses, `&&`, `||`, `&`, `|`, `!` and `~` only. An `&` or `|` reached that way combines truth values, so it counts. One that sits under a comparison, an index, a function call or a side of a `? :` works on data, so it does not. Examples: `if (valid & ready)` counts the `&`. `if (!(a & b))` counts it. `if ((flags & MASK) == 0)` does not, and neither does `if (lut[i & 3])`.

### 4.4 Jumps and calls

| Construct | Cost | Why |
|---|---|---|
| `return`, `break`, `continue` | 0 | Same as Sonar. Early exits often make code clearer. |
| `disable name;`, `disable fork;` | +1 | It jumps out of a named block from anywhere inside it. This is Verilog's `goto` to a label. Fundamental. |
| Function or task call, module instance, macro call | 0 | Shorthand. Same as a method call in Sonar. |
| A function that calls itself | +1, once per function | Same as Sonar. The first version of the tool finds direct recursion only. |
| `fork ... join` | 0, and its body is one level deeper | It starts parallel threads in testbench code. Sonar treats nested functions and lambdas this way. |
| `begin ... end`, named or not | 0, no deeper | They are braces. |
| `wait (...)`, `@(...)`, `#delay` | 0 | They pause and then continue on the next line. The flow stays linear. |

### 4.5 Reset frame (V1)

Almost every clocked block looks like this:

```systemverilog
always_ff @(posedge clk or negedge rst_n) begin
  if (!rst_n) begin
    // starting values
  end else begin
    // the real logic
  end
end
```

Under Sonar's rules this frame costs 2 and pushes all of the real logic one level down. A module with 20 plain registers would score 40 before it does anything. The score would then mostly count registers. The paper's Appendix A exists for this kind of forced idiom.

Rule: in a clocked block, when the first statement is an `if` that has an `else`, and its condition is a single signal (as is, negated, or compared with a constant), that `if` and its plain `else` cost 0 and do not make their bodies deeper. An `else if` directly after the frame's `if` is charged as a new `if` at the block's own level.

A block is clocked when it is an `always_ff`, or an `always` with `posedge` or `negedge` in its event list.

The rule looks only at the shape of the code. It never reads the signal's name, so it needs no naming convention. The cost is that `if (en) ... else ...` at the top of a clocked block also gets the frame for free. That is rare, and the most it hides is 2 points.

### 4.6 Build-time structure: `generate` and `` `ifdef ``

| Construct | Cost | Nesting penalty | Deeper | Why |
|---|---|---|---|---|
| generate `if`, `case`, `for` | +1 | yes | yes | They are branches and loops over which hardware exists. The reader must know which parameters are set to know what is there. |
| generate `else if`, `else` | +1 | no | yes | Hybrid, as in 4.1. |
| `` `ifdef ``, `` `ifndef `` | +1 | yes | yes | Sonar counts `#if` and `#ifdef` as structural. |
| `` `elsif ``, `` `else `` | +1 | no | yes | Hybrid. |
| An include guard: an `` `ifndef X `` that wraps the whole file and is followed by `` `define X `` | 0 | no | no | The language has no other way to stop a file being read twice. Compensating usage. |
| `` `define ``, `` `include ``, other directives | 0 | | | They are not branches. The body of a macro is not scored. |

Depth carries into units (V5). An `always` block inside a generate `if` starts at nesting level 1, so every structural item in it costs 1 more. This is what the paper does with a method inside `#if`. The reader of that block has to keep the build-time condition in mind too.

The tool scores every branch of an `` `ifdef ``. It does not pick one configuration.

### 4.7 Testbench constructs

SystemVerilog has constructs that only testbench code uses. Some of them hold branches that the reader has to follow, and those are scored. The others are tables or single checks, and they score 0.

**Assertions (V8).** What an assertion checks scores 0. That covers the expression of an `assert`, `assume`, `cover` or `expect`, and the whole of a `property` or `sequence` declaration. An `&&`, a `? :` or an `if` in there is not counted. A property is written in a small language of its own, with operators such as `|->` and `##1` that describe time, and the rules of 4.1 to 4.4 do not fit it.

An assertion can also hold statements: one that runs when the check passes, and one after `else` that runs when it fails. They are scored as normal code, at the level of the assertion. The assertion adds no level.

```systemverilog
assert (length > 0 && ok) else begin   // +0  the check, with its &&
  if (short) $error("too short");      // +1  a statement, at the level of the assert
end
```

When the assertion stands outside any block, as an `assert property` at module level does, the points of its statements go to the module scope line (section 5).

**Constraints (V9).** A constraint is scored like the statements it reads as.

| In a constraint | Cost | Nesting penalty | Deeper | Why |
|---|---|---|---|---|
| `if` | +1 | yes | yes | As in 4.1. |
| `else if`, `else` | +1 | no | yes | Hybrid, as in 4.1. |
| `foreach` | +1 | yes | yes | As in 4.2. |
| `a -> b` | +1 | yes | yes, `b` is one level deeper | It means `if (a) b`, and it costs the same. `a` is a condition in the sense of 4.3. |
| A run of `&&` or of `\|\|`, a `? :` | as in 4.3 | | | |
| `soft`, `dist`, `inside`, `unique`, `solve ... before`, `disable soft`, `a <-> b` | 0 | | | Each states one rule about values. Nothing is nested under it. |

A `constraint` block of a class is a unit of its own (section 5). The block after `randomize() with` is scored by the same table. Its points go to the unit that holds the call, and its level is the level of the call.

Outside a constraint, `->` and `<->` are operators and cost 0.

**Covergroups (V10).** A `covergroup` scores 0, with all that is in it. It is a table of the cases that the tests should reach. It holds no statement, and an `iff` guard in it cannot nest.

**`randcase` and `randsequence` (V11).** A `randcase` runs one of its items, picked at random by weight. It costs what a `case` costs: +1 with the nesting penalty, and each item is one level deeper. A weight is an expression at the level of the `randcase`, and `&` and `|` do not count in it.

A `randsequence` is a list of named productions. Each production says which other productions run, and in which order. Each part is scored as the statement it reads as:

| In a `randsequence` | Cost | Nesting penalty | Deeper |
|---|---|---|---|
| A production with alternatives, `first \| second` | +1 for the production | yes | yes, each alternative |
| `if`, `repeat`, `case` between productions | +1 | yes | yes |
| `else` | +1 | no | yes |
| A code block, `{ ... }` | scored as normal code | | |
| A production with one alternative, a weight such as `:= 2`, `rand join` | 0 | | |

The `randsequence` keyword costs 0 and adds no level.

**Behind a macro.** A macro call is free and its arguments are not scored (section 10). Many projects write their assertions and their `randomize() with` calls as macro calls, and those score 0 under every rule of this section. Section 8 has the counts for two projects.

**`specify`, `clocking` and `primitive` (V7).** `specify` blocks, `clocking` blocks and `primitive` tables score 0.

- A `specify` block is a table of delays and timing checks. The `if` in front of a path selects the rows that apply. It cannot nest, and no statement runs under it.
- A `clocking` block is a list of signals, with the moments to read and to drive them.
- A `primitive` is a truth table.

Nothing inside them is charged. That includes an `&&` or a `? :` that costs a point elsewhere, for example in the value of a `specparam`. An `` `ifdef `` around one of these blocks is charged as usual (4.6).

## 5. Units and roll-up

A unit is the smallest thing that gets its own score. It plays the part that a method plays in Sonar.

| Unit | Shown as |
|---|---|
| `always`, `always_ff`, `always_comb`, `always_latch` block | the keyword and its line, plus the block label if it has one: `always_ff p_count` |
| `initial`, `final` block | the keyword and its line |
| `function`, `task`, and the constructor of a class | `function` or `task` and its name: `task wait_for_ack` |
| Continuous assignment: `assign x = ...;`, or a declaration with a value such as `wire x = ...;` | `assign` and the target signal: `assign x` |
| `constraint` block of a class (4.7) | `constraint` and its name: `constraint c_length` |
| Module scope | `module scope`: one line per module for everything else that can score, which is generate constructs, `` `ifdef `` outside a unit, and expressions in instance port lists and in declarations, such as the value of a `localparam` |

A unit costs nothing by itself. A module with 30 plain registers and 30 plain assigns scores 0.

Roll-up:

- **Container score** = the sum of its units, module scope included. A container is a `module`, `interface`, `program`, `package`, `class` or `checker`.
- **File score** = the sum of its containers, plus anything at file scope (for example an `` `ifdef `` around a whole module). The report shows what is at file scope as a container named `file`. A method or a constraint whose body is written outside its class, such as `constraint packet::c_length { ... }`, is at file scope too.
- For each container the report also shows the number of units and the highest unit score. A total of 120 spread over 40 blocks and a total of 120 in two blocks are different problems, and the two extra numbers tell them apart.
- A threshold applies to a single unit. Its default is 15 (choice T1 in section 9), and a score equal to the threshold passes. A second, separate limit can apply to the container total. It has no default.

## 6. Decisions on the hardware questions

**Many `always` blocks in one module.** Plain sum, no extra cost per block. Many small blocks is the style most guidelines ask for, and the paper's roll-up works because units are free. What many blocks do add is interaction between blocks: which block drives a signal that another block reads. That is coupling. It needs a different measurement (signals shared between blocks) and is left out of this score.

**One signal assigned in many branches.** Not counted. The branches that hold the assignments are already counted. Counting assignments would also punish a good habit: give the signal a default at the top of the block, then set it again in the branches that need something else. That habit is the usual way to avoid latches.

**Nested `` `ifdef ``.** Counted and nested like any other branch, as in 4.6. Three levels of `` `ifdef `` cost 1 + 2 + 3, plus 3 extra levels on everything inside.

**`generate` loops and conditionals.** Counted like their procedural forms, as in 4.6. Their own cost goes to the module scope line. Their depth carries into the units inside them.

**State machine size.** No separate term. The `case` on the state costs 1. Each conditional transition is an `if` inside a case item, so it costs 2 or more. A machine with 30 states and unconditional transitions is a table and scores 1. A machine with 6 states and tangled transition conditions scores high. That matches how hard each is to read. A machine with one `if` in each state scores 1 + 2 for each state. So 7 states score 15, and 8 states score 17, which is over the default threshold. The rule and the threshold stay as they are for such a machine (H2 in section 9). Section 8 has the numbers behind that choice.

**Mixed blocking and nonblocking assignments.** Not counted. Mixing `=` and `<=` in one block is a correctness risk, and linters already flag it (Verible: `always-ff-non-blocking`, `always-comb-blocking`. svlint: `blocking_assignment_in_always_ff`). A complexity score that also reports lint violations would be harder to reason about.

## 7. Worked examples: small snippets

Each example is a file in `testdata/snippets/`. Examples 1 to 15 parse in Verible and compile in Icarus Verilog. Example 16 holds a constraint and a `randcase`, which Icarus Verilog 13.0 does not accept. It passes the lint of Verilator 5.054. Scores use the recommended rules. "Strict Sonar" is what the paper's rules give with none of V1 to V5.

### Example 1: a mux in an `assign` (`01_mux_assign.sv`)

```systemverilog
assign y = sel ? a : b;                // +1
```

`assign y`: **1**. Strict Sonar: 1.

### Example 2: a chain of `? :` (`02_ternary_chain.sv`)

```systemverilog
assign y = sel_a ? a :                 // +1
           sel_b ? b :                 // +1  chain, no nesting penalty (V2)
           sel_c ? c : d;              // +1  chain
```

`assign y`: **3**. Strict Sonar: 1 + 2 + 3 = 6.

### Example 3: a `? :` inside the true side (`03_ternary_nested.sv`)

```systemverilog
assign y = en ? (sel ? a : b) : '0;    // +1 outer, +2 inner (nesting = 1)
```

`assign y`: **3**. Strict Sonar: 3. The inner one is on the true side, so it is real nesting and V2 does not apply.

### Example 4: a counter with a reset frame (`04_counter_reset.sv`)

```systemverilog
always_ff @(posedge clk or negedge rst_n) begin
  if (!rst_n) begin                    // +0  reset frame (V1)
    count <= '0;
  end else begin                       // +0  reset frame
    if (clear)                         // +1  nesting = 0 because the frame adds no depth
      count <= '0;
    else if (enable)                   // +1
      count <= count + 1'b1;
  end
end
```

`always_ff`: **2**. Strict Sonar: 1 + 1 + 2 + 1 = 5.

### Example 5: the same counter, written flat (`05_counter_reset_flat.sv`)

```systemverilog
always_ff @(posedge clk or negedge rst_n) begin
  if (!rst_n)                          // +0  reset frame (V1)
    count <= '0;
  else if (clear)                      // +1  charged as an `if` at the block's level
    count <= '0;
  else if (enable)                     // +1
    count <= count + 1'b1;
end
```

`always_ff`: **2**. Strict Sonar: 3.

Examples 4 and 5 build the same hardware. With V1 they get the same score. Under strict Sonar they get 5 and 3.

### Example 6: a decoder (`06_case_decoder.sv`)

```systemverilog
always_comb begin
  unique case (opcode)                 // +1 for the whole case
    2'b00:   alu_op = ALU_ADD;
    2'b01:   alu_op = ALU_SUB;
    2'b10:   alu_op = ALU_AND;
    default: alu_op = ALU_OR;
  endcase
end
```

`always_comb`: **1**. Strict Sonar: 1. It would still be 1 with 40 items.

### Example 7: next-state logic of a state machine (`07_fsm_next_state.sv`)

```systemverilog
always_comb begin
  state_d = state_q;
  case (state_q)                       // +1
    IDLE: begin
      if (start)                       // +2  (nesting = 1)
        state_d = LOAD;
    end
    LOAD: begin
      if (ready && !error)             // +2  (nesting = 1), +1 for the run of &&
        state_d = RUN;
      else if (error)                  // +1
        state_d = FAIL;
    end
    RUN: begin
      if (done)                        // +2  (nesting = 1)
        state_d = IDLE;
    end
    default: state_d = IDLE;
  endcase
end

always_ff @(posedge clk or negedge rst_n) begin
  if (!rst_n)                          // +0  reset frame
    state_q <= IDLE;
  else                                 // +0  reset frame
    state_q <= state_d;
end

assign busy = (state_q != IDLE);       // +0
```

| Unit | Score | Strict Sonar |
|---|---|---|
| `always_comb` | 9 | 9 |
| `always_ff` | 0 | 2 |
| `assign busy` | 0 | 0 |
| Module `fsm_next_state` | **9** (3 units, highest 9) | 11 |

### Examples 8 and 9: nested conditions, and the same logic flat

`08_nested_ifs.sv`:

```systemverilog
always_ff @(posedge clk) begin
  if (valid) begin                     // +1
    if (!busy) begin                   // +2  (nesting = 1)
      if (addr_hit) begin              // +3  (nesting = 2)
        if (write)                     // +4  (nesting = 3)
          mem[addr] <= wdata;
      end
    end
  end
end
```

`always_ff`: **10**. The first `if` has no `else`, so it is not a reset frame.

`09_flat_condition.sv`:

```systemverilog
assign do_write = valid && !busy && addr_hit && write;   // +1  one run of &&

always_ff @(posedge clk) begin
  if (do_write)                        // +1
    mem[addr] <= wdata;
end
```

`assign do_write`: 1. `always_ff`: 1. Module: **2**.

Both modules build the same hardware. The score drops from 10 to 2 when the four conditions get one name. This is the behaviour the metric is meant to reward.

### Example 10: a loop (`10_for_loop.sv`)

```systemverilog
always_comb begin
  first_one = '0;
  found     = 1'b0;
  for (int i = 0; i < WIDTH; i++) begin   // +1
    if (req[i] && !found) begin           // +2  (nesting = 1), +1 for the run of &&
      first_one[i] = 1'b1;
      found        = 1'b1;
    end
  end
end
```

`always_comb`: **4**. The loop finds the first bit of `req` that is set. `found` carries information from one pass to the next, which is the part a reader has to work out.

### Example 11: a `generate` choice (`11_generate_if.sv`)

```systemverilog
if (USE_REG) begin : g_reg             // +1  module scope
  always_ff @(posedge clk) begin
    if (en)                            // +2  (nesting = 1, from the generate if) (V5)
      q <= d;
  end
end else begin : g_wire                // +1  module scope
  assign q = d;                        // +0
end
```

| Unit | Score |
|---|---|
| module scope | 2 |
| `always_ff` | 2 |
| `assign q` | 0 |
| Module `generate_if` | **4** |

Without V5 the `always_ff` would score 1 and the module 3.

### Example 12: an `` `ifdef `` (`12_ifdef.sv`)

```systemverilog
`ifdef FPGA                            // +1  module scope
  assign clk_gated = clk;
`else                                  // +1  module scope
  logic en_latched;
  always_latch begin
    if (!clk)                          // +2  (nesting = 1, from the `ifdef) (V5)
      en_latched = en;
  end
  assign clk_gated = clk & en_latched; // +0  `&` outside a condition is not counted
`endif
```

Module scope: 2. `always_latch`: 2. Module `ifdef_gate`: **4**.

### Example 13: `case (1'b1)` (`13_reverse_case.sv`)

```systemverilog
always_comb begin
  priority case (1'b1)                 // +1
    irq_pending:  next_pc = irq_vector;     //     the first item is paid for by the case
    branch_taken: next_pc = branch_target;  // +1  (V4)
    is_jump:      next_pc = jump_target;    // +1
    default:      next_pc = pc + 32'd4;     // +1
  endcase
end
```

`always_comb`: **4**. Strict Sonar: 1. The same logic written as `if` / `else if` / `else if` / `else` scores 4 under both, so V4 makes the two spellings agree.

### Example 14: runs of logical operators (`14_logic_runs.sv`)

```systemverilog
if (valid && ready && !stall)          // +1 if, +1 one run of &&
  a = 1'b1;
if (valid && ready || flush)           // +1 if, +1 for &&, +1 for ||
  b = 1'b1;
if (valid & ready | flush)             // +1 if, +1 for &, +1 for |   (V3)
  c = 1'b1;
```

`always_comb`: 2 + 3 + 3 = **8**. Strict Sonar: 2 + 3 + 1 = 6, because it does not count `&` and `|`.

### Example 15: testbench code (`15_task_loop.sv`)

```systemverilog
task automatic wait_for_ack(output bit ok);
  ok = 1'b0;
  repeat (TIMEOUT) begin               // +1
    @(posedge clk);                    // +0  waits, then continues
    if (ack) begin                     // +2  (nesting = 1)
      ok = 1'b1;
      return;                          // +0  early return
    end
  end
endtask
```

`wait_for_ack`: **3**.

### Example 16: a class with a constraint (`16_class_constraint.sv`)

```systemverilog
class packet;
  rand bit       short;
  rand bit [7:0] length;
  rand bit [7:0] payload[];

  constraint c_length {
    if (short) {                       // +1
      length inside {[1:8]};           // +0  inside is shorthand
    }
    short -> payload.size() == 0;      // +1  reads as: if (short) ...
    foreach (payload[i]) {             // +1
      if (i > 0) {                     // +2  (nesting = 1)
        payload[i] != payload[i-1];
      }
    }
  }

  task automatic send(output bit ok);
    randcase                           // +1
      3: ok = 1'b1;
      1: begin
        if (short) ok = 1'b0;          // +2  (nesting = 1)
      end
    endcase
    assert (length > 0 && ok) else begin   // +0  what the assertion checks
      if (short) $error("a short packet was not sent");   // +1
    end
  endtask
endclass
```

`constraint c_length`: 1 + 1 + 1 + 2 = **5**. `task send`: 1 + 2 + 1 = **4**. The class has these two units, so `packet` scores **9**.

The `&&` in the assertion is part of what it checks, so it costs 0 (V8). The `if` after the `else` is a statement, and it sits at the level of the assertion.

### Summary

| Example | Recommended | Strict Sonar | Which choice makes the difference |
|---|---|---|---|
| 1 mux | 1 | 1 | |
| 2 ternary chain | 3 | 6 | V2 |
| 3 nested ternary | 3 | 3 | |
| 4 counter, nested | 2 | 5 | V1 |
| 5 counter, flat | 2 | 3 | V1 |
| 6 decoder | 1 | 1 | |
| 7 state machine | 9 | 11 | V1 |
| 8 nested ifs | 10 | 10 | |
| 9 flat condition | 2 | 2 | |
| 10 loop | 4 | 4 | |
| 11 generate | 4 | 4 | V5 is Sonar's rule. Without it: 3 |
| 12 ifdef | 4 | 4 | V5 is Sonar's rule. Without it: 3 |
| 13 reverse case | 4 | 1 | V4 |
| 14 logic runs | 8 | 6 | V3 |
| 15 task | 3 | 3 | |
| 16 class with a constraint | 9 | no rule | V9 and V11. The paper has no constraint and no `randcase` |

## 8. Worked examples: open-source designs

These are the results of `hairball` 0.3.0 on four open-source designs, run on 2026-12-18. Release 0.2.0 gives the same scores for them. No file of these designs is part of this repository.

Release 0.1.0 scores four testbench files of PicoRV32 higher than these tables do. Each of them has an `` `ifdef `` in the middle of a port list or a parameter list. Release 0.1.0 lost count of the open `` `ifdef `` there, so the rest of the file was one level too deep.

Releases 0.1.0 and 0.1.1 score 31 units lower than these tables do, 87 points in all. They gave no charge to a `? :` in a constant expression (V6). These designs have 73 of them, all in the value of a `parameter` or a `localparam`.

| Design | Source | Commit | License | What was scored |
|---|---|---|---|---|
| PicoRV32 | <https://github.com/YosysHQ/picorv32> | `ef203c2b0a3fb793280f5114941416c425c5b461` | ISC | every `.v` file, testbenches and scripts included |
| SERV | <https://github.com/olofk/serv> | `f200eb2ed7b69ac1c6b8eddd47654522aeee5ce8` | ISC | `rtl/` |
| Ibex | <https://github.com/lowRISC/ibex> | `71e3fedfa3b7d244e871606832eeddeb0f243551` | Apache-2.0 | `rtl/` |
| OpenTitan | <https://github.com/lowRISC/opentitan> | `7433c2bb5a488beddffcacf15f821bd194cc60f0` | Apache-2.0 | `hw/ip/prim/rtl`, `hw/ip/spi_device/rtl`, `hw/ip/uart/rtl` |

### Totals

| Design | Files | Units | Total score | Highest unit | Files with a region that did not parse |
|---|---|---|---|---|---|
| PicoRV32 | 41 | 458 | 2825 | 447 | 12 |
| SERV | 18 | 293 | 459 | 58 | 0 |
| Ibex | 33 | 2074 | 3619 | 349 | 0 |
| OpenTitan (the three folders) | 208 | 3122 | 3379 | 90 | 2 |

The highest units are what a reader of these designs would expect:

| Score | Unit | File |
|---|---|---|
| 447 | the main `always` block of the processor: one state machine of about 570 lines | `picorv32.v`, line 1402 |
| 349 | the `always_comb` that expands compressed instructions: `case` in `case`, with `if` inside | `ibex_compressed_decoder.sv`, line 219 |
| 235 | the main instruction decoder | `ibex_decoder.sv`, line 233 |
| 175 | the controller state machine | `ibex_controller.sv`, line 544 |
| 90 | `always_comb multimode_combinational` | `prim_sha2_32.sv`, line 64 |
| 58 | the immediate decoder | `serv_immdec.v`, line 49 |

### The spread of unit scores

A continuous assignment is a unit, and most of them score 0: Ibex has 1669 and OpenTitan's three folders have 2293. They would hide the shape of the rest, so this table leaves them out. It counts the blocks: `always` blocks, `initial` blocks, functions, tasks and module scope lines.

| Design | Blocks | Score 0 | Half are at or under | 75% | 90% | 95% | 99% | Over 15 | Over 25 | Over 50 |
|---|---|---|---|---|---|---|---|---|---|---|
| PicoRV32 | 244 | 69 | 3 | 11 | 22 | 43 | 91 | 40 | 19 | 11 |
| SERV | 49 | 5 | 2 | 8 | 15 | 37 | 58 | 5 | 5 | 1 |
| Ibex | 405 | 96 | 2 | 5 | 13 | 30 | 74 | 32 | 24 | 12 |
| OpenTitan | 829 | 380 | 1 | 3 | 9 | 17 | 41 | 47 | 13 | 4 |
| All four | 1527 | 550 | 2 | 5 | 13 | 22 | 73 | 124 | 61 | 28 |

How to read it: in these designs, 9 blocks in 10 score 13 or less. About 1 block in 12 scores more than 15, and about 1 in 25 scores more than 25. This was the input for choice T1 in section 9. With the default threshold of 15, 124 of the 1527 blocks are over it.

### State machines

A machine with one `if` in each state scores 1 + 2 for each state (section 6): 15 with 7 states and 17 with 8. So a tidy machine with 8 or more states is over the default threshold. This part shows how the state machines of the four designs score, and what two kinder rules would change. It was the input for choice H2 in section 9, and it was run on 2026-12-19.

A script looked for each `case` whose selector has `state` or `fsm` in its name, or `st` or `cs` as a word of its name, and counted the items of the `case` without `default`. It found 46. Four of them are in the compressed instruction decoder of Ibex, where one block of 349 points reads the same state in four places, deep inside the decode of an instruction. They are left out, which leaves 42 machines.

| States | Machines | Block over 15 | With a flat `case` | With each state alone |
|---|---|---|---|---|
| 8 or more | 7 | 7 | 7 | 6 |
| 5 to 7 | 9 | 8 | 5 | 2 |
| 4 or fewer | 26 | 7 | 4 | 3 |

- **Block over 15** counts the machines whose block scores more than 15 by the rules of section 4. The block is the unit that holds the `case`, and it can hold more than the machine.
- **With a flat `case`** scores the same blocks with a build of the tool that has one change: the body of an item is at the level of its `case`, so a tidy machine scores 1 + 1 for each state. `case (1'b1)` keeps the rule of V4. This build is not released.
- **With each state alone** takes the item of the `case` with the most points in it, by the rules of section 4, and counts the machines where that item alone is over 15.

The 7 machines with 8 or more states:

| States | Block | With a flat `case` | Highest state alone | The `case` |
|---|---|---|---|---|
| 18 | 81 | 56 | 26 | OpenTitan, `prim_ascon_duplex.sv`, line 354 |
| 13 | 88 | 70 | 8 | PicoRV32, `picosoc/spimemio.v`, line 235 |
| 10 | 175 | 137 | 110 | Ibex, `ibex_controller.sv`, line 586 |
| 9 | 67 | 48 | 31 | OpenTitan, `spi_tpm.sv`, line 1144 |
| 9 | 42 | 35 | 41 | OpenTitan, `spi_cmdparse.sv`, line 325 |
| 8 | 447 | 386 | 116 | PicoRV32, `picorv32.v`, line 1486 |
| 8 | 65 | 47 | 22 | Ibex, `ibex_load_store_unit.sv`, line 442 |

None of the 7 is a tidy machine. The lowest block scores 42, and a tidy machine with its 9 states would score 19. Their points are in the decisions inside the states: one state of the Ibex controller holds 110 points. A flat `case` brings none of them under 15.

Across all 5947 units of the four designs, a flat `case` changes the score of 82 units. The total goes from 10282 to 9320, and the units over 15 go from 124 to 115. Of the 159 units that hold a `case`, 49 are over 15 today.

### Checked by hand

Three files were scored by hand, line by line, and compared with `hairball --explain`. All three agree.

| File | Score | What it exercises |
|---|---|---|
| `serv/rtl/serv_bufreg.v` | 38 | generate `if` and `else if` whose depth carries into `always` blocks and assignments, `? :` chains, `&` in the test of a `? :` |
| `ibex/rtl/ibex_csr.sv` | 5 | two reset frames, each with an `else if` after it, one of them inside a generate `if` |
| `ibex/rtl/ibex_counter.sv` | 18 | `` `ifdef `` with `` `else ``, a `? :` in a `localparam` inside the `` `ifdef ``, nested generate `if` and `else`, two reset frames that score 0 |

One more check does not depend on the rules: the number of `assign` units that the tool finds is equal to the number of lines that start with `assign` in Ibex (1669) and in OpenTitan's three folders (2293).

One line of `serv_bufreg.v` shows the condition rule of 4.3:

```verilog
if (i_init ? (i_cnt0 | i_cnt1) : i_en)   // +2 if, +2 ?:, and the | is not counted
```

The `|` is on a side of the `? :`. It is not reached from the top of the condition through logical operators alone, so it does not count.

### What did not parse

The tool does not run the preprocessor, so it sees macros and `` `ifdef `` as they are written. In PicoRV32, 24 regions in 12 files did not parse, 48 lines in all. The tool reports the lines, gives them no score, and scores the rest of the file. An `` `ifdef `` or an `` `endif `` on such a line has no score of its own, and it still opens or closes a level for the code after it. The causes:

- A macro in the place of a module name: `` `PICORV32_REGS cpuregs ( ... ); ``.
- An `` `ifdef `` in the middle of a port list or a parameter list.
- `` `error ``, which is not a directive of the standard.
- `expect` used as the name of a task. It is a keyword in SystemVerilog, and the file is Verilog-2005.
- `restrict(...)`, a statement of the Yosys formal flow.

Ibex and SERV parsed in full. In OpenTitan's three folders, 3 lines in 2 files did not parse.

### Verification code

The rules of 4.7 for the statements of an assertion, for constraints and for `randcase` (V8, V9 and V11) are new in release 0.3.0. They change nothing in the tables above: the four designs score the same with them and without them.

To see what the rules do, the verification code of Ibex and OpenTitan was scored on 2026-12-18, at the commits of the first table. It is testbench code with classes, random values and constraints. The folder `hw/ip/tlul` holds the RTL of that block as well. The Ibex part includes riscv-dv, a generator of random RISC-V programs that Ibex keeps a copy of. All of it has the Apache-2.0 license, and no file of it is part of this repository.

| Design | Folders | Files | Lines | Units apart from `assign` | Total score | Units over 15 | Highest unit |
|---|---|---|---|---|---|---|---|
| Ibex | `dv/uvm`, `dv/formal`, `vendor/google_riscv-dv` | 213 | 36169 | 1057 | 3812 | 50 | 84 |
| OpenTitan | `hw/dv/sv`, `hw/ip/uart/dv`, `hw/ip/spi_device/dv`, `hw/ip/prim/fpv`, `hw/ip/tlul` | 571 | 63757 | 2193 | 8139 | 99 | 270 |

The highest unit is the task `process_upstream_spi_host_fifo` in `spi_device_scoreboard.sv`, line 152. It scores 270 with or without the new rules.

Release 0.2.0 scores these folders 11307 in all. Release 0.3.0 scores them 11951. Of the 644 new points, 543 are in constraints. The rest comes from 16 `randcase` statements and from the blocks after `randomize() with`. The folders hold 73 assertions that are written out, and no statement of them holds a branch or an operator that costs a point, so V8 changes no score here.

| Design | Constraint units | Score 0 | Over 5 | Over 15 | Highest |
|---|---|---|---|---|---|
| Ibex | 162 | 61 | 21 | 4 | 80 |
| OpenTitan | 185 | 152 | 2 | 0 | 13 |

The four constraints over 15 are in riscv-dv, and they score 80, 36, 18 and 16. The highest is `illegal_func3_c` in `riscv_illegal_instr.sv`, line 310. It lists 20 arrows under `if` and `else`: 12 of them two levels deep and 8 of them three levels deep. An arrow costs what an `if` costs, so each one costs 3 or 4. With a flat cost of 1 for an arrow, this constraint would score 32.

**What macros hide.** Both projects write most of their assertions as macro calls. The eight folders hold 457 calls of macros whose name starts with `ASSERT`, `ASSUME` or `COVER`, and the RTL folders of the first table hold 835 more. The eight folders also hold 176 calls of macros such as `` `DV_CHECK_RANDOMIZE_WITH_FATAL ``, where a constraint block is an argument. The arguments of a macro call are not scored (section 10), so all of these score 0.

**What did not parse.** 1571 lines in 38 files, which is 1.6% of the lines. 1189 of them are in one file of riscv-dv that builds its covergroups with macros. 105 are in a template file (`.tpl.sv`) that a script has to fill in before it is SystemVerilog.

**`randsequence`.** None of the 1084 files of this section holds one, so the `randsequence` rule of 4.7 is checked with hand-written cases only.

## 9. Choices

Each row is a decision for the project owner. Sections 4 to 7 assume the recommendation until a row is decided.

| ID | Question | Options | Recommendation | Status |
|---|---|---|---|---|
| V1 | Is the reset frame of a clocked block free? | (a) Free, by the shape rule in 4.5. (b) Charged as a normal `if` / `else`. | (a). Without it the score mostly counts registers, and examples 4 and 5 disagree. | Decided 2026-12-15: (a) |
| V2 | Is a chain of `? :` charged like `else if`? | (a) Yes, +1 per link, flat. (b) Strict Sonar, each link nests in the one before. | (a). A chain reads top to bottom. Under (b) a 5-way chain costs 15 and the same choice as `if` / `else if` costs 5. | Decided 2026-12-15: (a) |
| V3 | Do `&` and `\|` count as logical operators? | (a) Only inside conditions. (b) Never, only `&&` and `\|\|`. (c) Everywhere. | (a). Under (b) the score depends on a style habit. Under (c) bit masks in data paths get charged. | Decided 2026-12-15: (a) |
| V4 | How is `case (1'b1)` charged? | (a) Like an `if` / `else if` chain, +1 per item. (b) +1 like any `case`. | (a). Each item is a free-form condition, which is the exact reason Sonar gives for charging `else if` chains more than `switch`. | Decided 2026-12-15: (a) |
| V5 | Does `generate` and `` `ifdef `` depth carry into the blocks inside? | (a) Yes, as Sonar does for `#if`. (b) No. They are charged at module scope only and blocks always start at level 0. | (a). It follows the paper. The price is that the same block scores more when it sits inside a `generate`. | Decided 2026-12-15: (a) |
| V6 | Is a `? :` in a constant expression charged, such as the value of a `localparam`? | (a) Yes, like any other `? :`. (b) No, a choice between parameter values is free. | (a). The metric already charges choices that are settled when the design is built, such as a generate `if`, and it charges an `&&` in the same expression. Under (b) an 8-way chain costs 0 in a `localparam` and 7 in an `assign`. The price is that a module with many derived parameters scores more. | Decided 2026-12-16: (a). Releases 0.1.0 and 0.1.1 did not charge it |
| V7 | Are `specify` blocks, `clocking` blocks and `primitive` tables scored? | (a) No, they score 0. (b) Yes: a path with an `if` is charged like an `if`, `ifnone` like an `else`, a `&&&` condition +1, and logical operators and `? :` as elsewhere. (c) Only logical operators and `? :` in them. | (a). A `specify` block is a table. In the cell models that ship with Yosys 0.72 (ISC license), about 1,000 blocks hold about 30,700 statements, and under 1 in 100 of them is a path with an `if`. That `if` selects rows. It cannot nest, and no statement runs under it. A `clocking` block is a list of signals and a `primitive` is a truth table. Under (b) the score of a cell library would count the rows of its delay tables. Under (c) the `&&` in `if (a && b) (x => y) = 1;` costs 1 and the `if` costs 0. The price of (a) is that a `? :` costs 1 in a `localparam` (V6) and 0 in a `specparam`. | Decided 2026-12-16: (a). This is what releases 0.1.0 and 0.1.1 do |
| V8 | Are assertions scored? | (a) No, all of an assertion scores 0. (b) The arrow of a property (`\|->`, `\|=>`) costs +1, and logical operators count as elsewhere. (c) What the assertion checks scores 0, and the statements it holds are scored as normal code. | (c). Under (b) the score depends on whether a team writes `assert property` or a macro call, and each added check raises the score of its block. Under (c) an `if` cannot hide after the `else` of an assertion. The price is that a long property scores 0. | Decided 2026-12-18: (c). Release 0.2.0 does (a) |
| V9 | Are constraints scored? | (a) No, they score 0, the block after `randomize() with` included. (b) Yes, like the statements they read as (4.7). A `constraint` block of a class is a unit, and `a -> b` costs what `if (a) b` costs. | (b). A constraint with an `if` / `else if` chain reads like the same chain in a function. Release 0.2.0 was also uneven: in the block after `randomize() with` it charged an `&&` and gave an `if` no charge. The price is that a project with constraints gets new units, and that a constraint with many arrows under an `if` scores high. The highest of section 8 scores 80. | Decided 2026-12-18: (b). Release 0.2.0 scores a `constraint` block 0 |
| V10 | Are covergroups scored? | (a) No, they score 0. (b) An `iff` guard and the logical operators in them count. | (a). A covergroup is a table, as a `specify` block is (V7). The verification code of section 8 holds 79 of them, with no `if` and no loop, and 66 of them hold no operator. The price is that an `&&` costs 1 in a function and 0 in a covergroup. | Decided 2026-12-18: (a). This is what release 0.2.0 does |
| V11 | Are `randcase` and `randsequence` charged? | (a) Yes. `randcase` costs what `case` costs, and each part of a `randsequence` costs what the statement it reads as costs (4.7). (b) No. `randcase` is free and the statements in it are scored. `randsequence` scores 0, with all that is in it. | (a). The reader has to hold "one of these runs" in mind, as with a `case`. The price is that the `randsequence` rule is checked with hand-written cases only, since the code of section 8 holds none. | Decided 2026-12-18: (a). Release 0.2.0 does (b) |
| R1 | How do units roll up to a module? | (a) Plain sum, with the unit count and highest unit shown next to it. (b) Sum plus a cost per block. | (a). A cost per block would push people toward fewer, larger blocks. | Decided 2026-12-15: (a) |
| H1 | Do hardware extras add points: a signal assigned in many branches, mixed `=` and `<=`, number of states? | (a) No. (b) Yes, some of them. | (a) for the score. Any of them can become a separate column later if real designs show a need. | Decided 2026-12-15: (a) |
| H2 | Does a state machine with many states get a kinder rule or a higher threshold? A tidy one with 8 states scores 17. | (a) No. The rules of 4.1 and the threshold apply as they are, and such a block goes into a baseline. (b) The body of a `case` item is not one level deeper. (c) Each item of a `case` on a state is a unit of its own. (d) A higher default threshold. | (a). In the designs of section 8, no machine with 8 or more states comes under 15 with (b), and one of 7 does with (c). (b) leaves Sonar's rule for `switch` and lowers 82 units, decoders among them. (c) needs to know which `case` is a state machine, and the tool reads syntax only. (d) at 25 drops 63 of the 124 units that are over 15. | Decided 2026-12-19: (a) |
| T1 | Does the tool ship with a default threshold? | (a) No default until the tool has run on real designs and the spread of scores is known. (b) A fixed number from day one. | (a). The paper gives no number. Sonar's own rule has a default for software, but I could not load the rule page on 2026-12-15 to confirm the value, so it is not quoted here. | Decided 2026-12-15: (a), and after the run of section 8 the default is 15 for a unit. The container total has no default |
| T2 | Can a team accept one unit over the limit, with a reason? | (a) Yes, with a comment above the unit that has a number and a reason. (b) Yes, with a reason in the baseline file. (c) No. | (a). The comment moves with the code, and a reviewer sees it next to the unit. A file has to name the unit. In 1,084 files of PicoRV32, SERV, Ibex and OpenTitan, 117 of the 273 units over 15 have no name, and 37 of those share their module and kind with another one. The price is that the RTL has to be edited, and that a comment can be used to quiet the tool. So the number is a ceiling, the reason is required, and a comment that is not needed is an error. No score changes. | Decided 2026-12-21: (a) |

## 10. What the score does not measure

- **How blocks interact.** Fifty simple blocks that all read and write each other's signals can be harder than one big block. The score sees each block alone.
- **Data path difficulty.** A block of arithmetic with no branches scores 0, even if the arithmetic is subtle.
- **Timing.** Clock domain crossings, pipeline depth and the relation between a signal and its delayed copies are invisible to it.
- **Bit widths and types.** The tool reads syntax only and does not compile the design. That is why `&` outside a condition cannot be classified.
- **One configuration.** Every `` `ifdef `` branch and every `generate` branch is scored, even branches that are never built together.
- **What is inside macros.** A macro call is free, and its body is not scored. The arguments of a macro call are not scored either, since the tool cannot know what the macro does with them. That holds for an assertion or a constraint that is written as a macro call too (4.7).
- **Code that needs the preprocessor to make sense.** The tool reads the file as written. Where a macro or an `` `ifdef `` breaks the syntax, the tool reports the lines as not parsed and gives them no score. Section 8 lists the cases found so far.
- **What an assertion checks, properties, sequences and covergroups.** They score 0. See 4.7.
- **`specify` blocks, `clocking` blocks and `primitive` tables.** See 4.7.
- **Names, comments and layout.** Bad names make any score optimistic.
- **Size.** A long flat block scores low. Length is a different number.

## 11. Prior art

Searched on 2026-12-15 (web search, GitHub repository search, and the rule lists of the two open-source linters).

| Tool | What it measures | State |
|---|---|---|
| [HDL Complexity Tool (HCT)](https://hct.sourceforge.net/) | McCabe cyclomatic complexity per module or file, plus counts of I/O, nets and lines | Last news item 2009 |
| UVMLint, described in "Halstead, McCabe, and Lint in Action: Quality Metrics for SystemVerilog Testbenches", DVCon India 2025 | Halstead and cyclomatic metrics, aimed at testbench code | Availability of the tool is unknown |
| [Sigasi](https://www.sigasi.com/manual/creating-editing-exploring-code/linting/verilog/verilog_deep_nesting_conditional_loop_statements/) | A lint rule that flags conditionals and loops nested deeper than a limit | Commercial |
| Defacto STAR | Cyclomatic complexity for Verilog, VHDL and SystemVerilog | Commercial |
| [A gist by zegervdv](https://gist.github.com/zegervdv/8dfcf02d82b7a1ecf71aa91b4bf8d944) | Halstead metrics, in Python, on Verible's syntax tree | A single script |
| [lizard](https://github.com/terryyin/lizard) | Cyclomatic complexity for about 30 languages | No Verilog, SystemVerilog or VHDL |
| [Verible](https://chipsalliance.github.io/verible/verilog_lint.html) lint | Style and correctness rules | No complexity rule in the rule list |
| [svlint](https://github.com/dalance/svlint) | 155 syntax rules and 4 text rules | No complexity rule among the rule names |

No tool was found that computes Sonar-style cognitive complexity for Verilog or SystemVerilog. A search like this cannot prove that none exists.
