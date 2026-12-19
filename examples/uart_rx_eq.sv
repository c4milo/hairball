// SPDX-License-Identifier: Apache-2.0

// A proof that examples/before/uart_rx.sv and examples/after/uart_rx.sv behave the same.
//
// This module holds both versions of the receiver and gives them the same inputs. Each
// `assert` states something that must hold in every clock cycle. examples/uart_rx_eq.sby
// gives the module to a solver. The solver searches for inputs that break an `assert`, and
// it shows that there are none.
//
// The solver works by induction: if the assertions hold for a few clock cycles in a row,
// whatever the registers held at the start, then they hold in the next cycle too. The
// assertions on the outputs alone are too weak for that step. Two receivers whose registers
// differ can agree on their outputs for a while and part later. So the assertions also say
// how the registers of the two versions relate, and the solver proves those as well.
//
// The registers are not ports of the receiver. The script in examples/uart_rx_eq.sby reads
// the two files as they are, names the modules uart_rx_before and uart_rx_after, and makes
// their registers ports.
//
// A name that ends in `_b` belongs to the version before the cleanup, and one that ends in
// `_a` to the version after it.
module uart_rx_eq #(
  // Clock cycles in one bit. The script sets it for both versions and for this module.
  parameter int CLKS_PER_BIT = 16
) (
  input logic clk,
  input logic rst_n,
  input logic rx,
  input logic parity_en,
  input logic parity_odd
);
  localparam int CNT_W = $clog2(CLKS_PER_BIT);
  localparam logic [CNT_W-1:0] HALF_BIT = CNT_W'(CLKS_PER_BIT / 2 - 1);
  localparam logic [1:0] IDLE = 2'd0, START = 2'd1;

  // The outputs.
  logic [7:0]       data_b,       data_a;
  logic             valid_b,      valid_a;
  logic             frame_err_b,  frame_err_a;
  logic             parity_err_b, parity_err_a;

  // The registers.
  logic [1:0]       state_b,      state_a;
  logic [CNT_W-1:0] clk_cnt_b,    clk_cnt_a;
  logic [3:0]       bit_cnt_b,    bit_cnt_a;
  logic [7:0]       shift_b,      shift_a;
  logic             parity_b,     parity_a;
  logic             rx_meta_b,    rx_meta_a;
  logic             rx_q_b,       rx_q_a;
  logic             rx_prev_b,    rx_prev_a;

  uart_rx_before u_before (
    .clk, .rst_n, .rx, .parity_en, .parity_odd,
    .data(data_b), .valid(valid_b), .frame_err(frame_err_b), .parity_err(parity_err_b),
    .state(state_b), .clk_cnt(clk_cnt_b), .bit_cnt(bit_cnt_b), .shift(shift_b),
    .parity(parity_b), .rx_meta(rx_meta_b), .rx_q(rx_q_b), .rx_prev(rx_prev_b)
  );

  uart_rx_after u_after (
    .clk, .rst_n, .rx, .parity_en, .parity_odd,
    .data(data_a), .valid(valid_a), .frame_err(frame_err_a), .parity_err(parity_err_a),
    .state(state_a), .clk_cnt(clk_cnt_a), .bit_cnt(bit_cnt_a), .shift(shift_a),
    .parity(parity_a), .rx_meta(rx_meta_a), .rx_q(rx_q_a), .rx_prev(rx_prev_a)
  );

  // The comparison starts when both versions have been through a reset.
  logic was_reset = 1'b0;
  always_ff @(posedge clk) begin : p_was_reset
    if (!rst_n) was_reset <= 1'b1;
  end

  always_comb begin : p_same
    if (was_reset) begin
      // The claim: the outputs are equal.
      assert (data_b == data_a);
      assert (valid_b == valid_a);
      assert (frame_err_b == frame_err_a);
      assert (parity_err_b == parity_err_a);

      // What the induction needs: these registers are equal too.
      assert (state_b == state_a);
      assert (bit_cnt_b == bit_cnt_a);
      assert (shift_b == shift_a);
      assert (parity_b == parity_a);
      assert (rx_meta_b == rx_meta_a);
      assert (rx_q_b == rx_q_a);
      assert (rx_prev_b == rx_prev_a);

      // The bit timers are equal while a frame arrives. In IDLE they differ: the version
      // before keeps its last count, and the version after holds 0. No output shows it,
      // because both start the next frame at 0.
      if (state_b != IDLE) assert (clk_cnt_b == clk_cnt_a);

      // In START the timer stops at the middle of the bit. The induction needs this line for
      // some values of CLKS_PER_BIT, 868 among them. Without it, it starts from a count
      // that the receiver never reaches in START.
      if (state_b == START) assert (clk_cnt_b <= HALF_BIT);
    end
  end

  // The proof is about something: the receiver can deliver a byte.
  always_comb begin : p_reachable
    cover (was_reset && valid_b && data_b == 8'ha5);
  end
endmodule
