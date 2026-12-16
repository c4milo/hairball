// SPDX-License-Identifier: Apache-2.0

// A testbench for uart_rx. It does two things.
//
// First it checks the receiver: each of the 256 bytes in each parity mode, a sender whose
// clock is a little slow or fast, the frames that must fail, and the cases that upset a
// careless receiver (a glitch, a break, a reset in the middle of a frame). The last line it
// prints is PASS or FAIL.
//
// Then it sends random frames, with noise and resets between them. All the way it prints
// each change of the outputs with its clock cycle. Run it once with
// examples/before/uart_rx.sv and once with examples/after/uart_rx.sv. The two prints are the
// same, which shows that the cleanup did not change what the receiver does.
//
//   iverilog -g2012 -o before.vvp examples/uart_rx_tb.sv examples/before/uart_rx.sv
//   iverilog -g2012 -o after.vvp examples/uart_rx_tb.sv examples/after/uart_rx.sv
//   vvp before.vvp > before.txt
//   vvp after.vvp > after.txt
//   cmp before.txt after.txt && tail -n 1 after.txt
module uart_rx_tb;
  localparam int CLKS_PER_BIT = 16;
  localparam int RANDOM_FRAMES = 4000;

  logic       clk = 1'b0;
  logic       rst_n = 1'b1;
  logic       rx = 1'b1;
  logic       parity_en = 1'b0;
  logic       parity_odd = 1'b0;
  logic [7:0] data;
  logic       valid;
  logic       frame_err;
  logic       parity_err;

  int          seed = 32'h5eed_cafe;
  int          cycle = 0;
  int          bytes_seen = 0;
  int          errors = 0;
  int          skew = 0;
  int unsigned fault = 0;
  logic [10:0] outputs_before = '0;

  uart_rx #(
    .CLKS_PER_BIT(CLKS_PER_BIT)
  ) dut (
    .clk(clk),
    .rst_n(rst_n),
    .rx(rx),
    .parity_en(parity_en),
    .parity_odd(parity_odd),
    .data(data),
    .valid(valid),
    .frame_err(frame_err),
    .parity_err(parity_err)
  );

  always #5 clk = ~clk;

  // Counts the bytes, and prints the outputs each time one of them changes.
  always @(posedge clk) begin
    cycle <= cycle + 1;
    if (valid) bytes_seen <= bytes_seen + 1;
    if ({valid, data, frame_err, parity_err} !== outputs_before) begin
      $display("%0d valid=%b data=%h frame_err=%b parity_err=%b", cycle, valid, data, frame_err, parity_err);
    end
    outputs_before <= {valid, data, frame_err, parity_err};
  end

  // Counts a check that failed, and says where.
  task automatic check(input logic ok, input string what);
    if (!ok) begin
      errors++;
      $display("FAIL at cycle %0d: %s", cycle, what);
    end
  endtask

  // Holds the line at `level` for `clocks` clock cycles.
  task automatic hold(input logic level, input int unsigned clocks);
    rx = level;
    repeat (clocks) @(negedge clk);
  endtask

  // The length of bit `index` of a frame, in clock cycles. With a skew of 1 or -1 every third
  // bit is one cycle longer or shorter, as from a sender whose clock is about 2 percent off.
  function automatic int unsigned bit_len(input int index);
    return unsigned'(CLKS_PER_BIT + ((index % 3 == 2) ? skew : 0));
  endfunction

  // Sends one frame. `bad_parity` flips its parity bit, and `bad_stop` sends a stop bit of 0.
  task automatic send(input logic [7:0] value, input logic bad_parity, input logic bad_stop);
    hold(1'b0, bit_len(0));
    for (int i = 0; i < 8; i++) hold(value[i], bit_len(1 + i));
    if (parity_en) hold(^value ^ parity_odd ^ bad_parity, bit_len(9));
    hold(!bad_stop, bit_len(10));
  endtask

  // Sends a good frame, and checks that this byte arrives and no error flag is up.
  task automatic send_good(input logic [7:0] value);
    int seen;
    seen = bytes_seen;
    send(value, 1'b0, 1'b0);
    check(bytes_seen == seen + 1, "a good frame gives one byte");
    check(data === value, "the byte is the one that was sent");
    check(!frame_err && !parity_err, "a good frame sets no error flag");
  endtask

  // Sends a frame that must fail, checks that no byte arrives and that the flags say why,
  // then lets the line go idle.
  task automatic send_bad(input logic bad_parity, input logic bad_stop);
    int seen;
    seen = bytes_seen;
    send(8'h5a, bad_parity, bad_stop);
    check(bytes_seen == seen, "a bad frame gives no byte");
    check(parity_err === bad_parity, "parity_err tells of a bad parity bit");
    check(frame_err === bad_stop, "frame_err tells of a bad stop bit");
    hold(1'b1, CLKS_PER_BIT);
  endtask

  // The cases with a known answer.
  task automatic check_receiver;
    int seen;

    // Each byte with no parity, with even parity and with odd parity, back to back.
    for (int mode = 0; mode < 3; mode++) begin
      parity_en  = (mode != 0);
      parity_odd = (mode == 2);
      for (int unsigned value = 0; value < 256; value++) send_good(8'(value));
    end

    // Each byte again from a sender that is slow, then from one that is fast. A receiver
    // that does not sample the middle of each bit loses these.
    parity_en  = 1'b1;
    parity_odd = 1'b0;
    for (int side = 0; side < 2; side++) begin
      skew = (side == 0) ? 1 : -1;
      for (int unsigned value = 0; value < 256; value++) send_good(8'(value));
    end
    skew = 0;

    // A bad parity bit, a bad stop bit and both. A good frame follows each one.
    send_bad(1'b1, 1'b0);
    send_good(8'ha5);
    send_bad(1'b0, 1'b1);
    send_good(8'h3c);
    send_bad(1'b1, 1'b1);
    send_good(8'h00);

    // A glitch shorter than half a bit is not a start bit.
    seen = bytes_seen;
    hold(1'b0, CLKS_PER_BIT / 2 - 3);
    hold(1'b1, 2 * CLKS_PER_BIT);
    check(bytes_seen == seen && !frame_err, "a short glitch is not a frame");
    send_good(8'h81);

    // A break: the line stays low for longer than a frame. That is one framing error. The
    // receiver then waits for an idle line, so the frame after the break arrives whole.
    seen = bytes_seen;
    hold(1'b0, 30 * CLKS_PER_BIT);
    check(bytes_seen == seen && frame_err, "a break is a framing error and gives no byte");
    hold(1'b1, CLKS_PER_BIT);
    send_good(8'hc3);

    // A reset in the middle of a frame: what is left of that frame is not a new frame.
    seen = bytes_seen;
    hold(1'b0, CLKS_PER_BIT);
    hold(1'b1, CLKS_PER_BIT);
    hold(1'b0, 2 * CLKS_PER_BIT);
    rst_n = 1'b0;
    hold(1'b0, 2);
    rst_n = 1'b1;
    hold(1'b0, 4 * CLKS_PER_BIT);
    hold(1'b1, 2 * CLKS_PER_BIT);
    check(bytes_seen == seen && !frame_err && !parity_err, "a frame cut by a reset is dropped");
    send_good(8'h7e);
  endtask

  // A number from 0 to limit - 1. The seed makes every run draw the same numbers.
  function automatic int unsigned pick(input int unsigned limit);
    int unsigned draw;
    draw = $unsigned($random(seed));
    return draw % limit;
  endfunction

  // What can happen between two random frames: an idle line, a glitch, noise while the parity
  // settings move, a reset, or nothing at all.
  task automatic gap;
    case (pick(12))
      0: hold(1'b0, 1 + pick(CLKS_PER_BIT / 2 - 2));
      1: begin
        repeat (20 + pick(200)) begin
          hold(1'(pick(2)), 1 + pick(5));
          if (pick(16) == 0) parity_en = ~parity_en;
          if (pick(16) == 0) parity_odd = ~parity_odd;
        end
      end
      2: begin
        rst_n = 1'b0;
        hold(1'(pick(2)), 1 + pick(4));
        rst_n = 1'b1;
      end
      3, 4: ;
      default: hold(1'b1, 1 + pick(3 * CLKS_PER_BIT));
    endcase
    rx = 1'b1;
  endtask

  initial begin
    // Reset, then leave the line idle for a while.
    #2 rst_n = 1'b0;
    repeat (4) @(negedge clk);
    rst_n = 1'b1;
    hold(1'b1, 2 * CLKS_PER_BIT);
    check_receiver();

    // Random frames. One in eight has a bad parity bit, and one in eight a bad stop bit.
    for (int frame = 0; frame < RANDOM_FRAMES; frame++) begin
      if (pick(4) == 0) parity_en = 1'(pick(2));
      if (pick(4) == 0) parity_odd = 1'(pick(2));
      fault = pick(8);
      skew  = int'(pick(3)) - 1;
      send(8'(pick(256)), fault == 1, fault == 2);
      gap();
    end
    hold(1'b1, 4 * CLKS_PER_BIT);

    if (errors == 0) $display("PASS: %0d bytes received, every check held", bytes_seen);
    else $display("FAIL: %0d checks did not hold", errors);
    $finish(0);
  end
endmodule
