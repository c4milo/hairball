// SPDX-License-Identifier: Apache-2.0

// A UART receiver: 8 data bits, least significant bit first, an optional parity bit and one
// stop bit.
//
// This is the "after" of the example in the README: examples/before/uart_rx.sv with a name
// for each question and a block for each group of registers. The two modules behave the
// same. examples/uart_rx_tb.sv checks both and prints what they do.
//
// How to use it:
//   - `valid` is high for one clock cycle when a byte with a good parity bit and a good stop
//     bit has arrived. `data` holds that byte until the next one.
//   - `parity_err` and `frame_err` go high when a frame fails. They stay high until the start
//     bit of the next frame. A frame that fails gives no `valid`.
//   - `parity_en` and `parity_odd` must not change while a frame is arriving.
//   - `rx` may change at any time. `rst_n` must go high in step with `clk`.
module uart_rx #(
  // Clock cycles in one bit: the clock frequency divided by the baud rate.
  parameter int CLKS_PER_BIT = 16
) (
  input  logic       clk,
  input  logic       rst_n,
  input  logic       rx,
  input  logic       parity_en,
  input  logic       parity_odd,
  output logic [7:0] data,
  output logic       valid,
  output logic       frame_err,
  output logic       parity_err
);
  localparam int CNT_W = $clog2(CLKS_PER_BIT);
  localparam logic [CNT_W-1:0] HALF_BIT = CNT_W'(CLKS_PER_BIT / 2 - 1);
  localparam logic [CNT_W-1:0] FULL_BIT = CNT_W'(CLKS_PER_BIT - 1);

  typedef enum logic [1:0] {IDLE, START, DATA, STOP} state_t;

  state_t           state;
  logic [CNT_W-1:0] clk_cnt;
  logic [3:0]       bit_cnt;
  logic [7:0]       shift;
  logic             parity;
  logic             rx_meta;
  logic             rx_q;
  logic             rx_prev;

  // The receiver needs a few clock cycles in each bit to find the middle of the bit.
  if (CLKS_PER_BIT < 4) begin : g_clks_per_bit
    $error("CLKS_PER_BIT must be 4 or more");
  end

  // Where the bit timer stands.
  logic half_bit;
  logic full_bit;
  assign half_bit = (clk_cnt == HALF_BIT);
  assign full_bit = (clk_cnt == FULL_BIT);

  // What happens in this clock cycle.
  logic rx_fall;
  logic start_ok;
  logic sample;
  logic stop_end;
  logic data_bit;
  logic last_bit;
  logic data_end;
  logic frame_ok;
  assign rx_fall  = rx_prev && !rx_q;
  assign start_ok = (state == START) && half_bit && !rx_q;
  assign sample   = (state == DATA) && full_bit;
  assign stop_end = (state == STOP) && full_bit;
  assign data_bit = (bit_cnt < 4'd8);
  assign last_bit = !data_bit || (bit_cnt == 4'd7 && !parity_en);
  assign data_end = sample && last_bit;
  assign frame_ok = stop_end && rx_q && !parity_err;

  // Two flops bring rx into the clock domain, and a third keeps its last value. They reset
  // to 0, the level of a busy line, so a frame that is under way when the reset ends is not
  // taken for a start bit.
  always_ff @(posedge clk or negedge rst_n) begin : p_sync
    if (!rst_n) begin
      rx_meta <= 1'b0;
      rx_q    <= 1'b0;
      rx_prev <= 1'b0;
    end else begin
      rx_meta <= rx;
      rx_q    <= rx_meta;
      rx_prev <= rx_q;
    end
  end

  // The bit timer starts again when a bit ends and while the line is idle.
  always_ff @(posedge clk or negedge rst_n) begin : p_timer
    if (!rst_n) begin
      clk_cnt <= '0;
    end else begin
      clk_cnt <= (state == IDLE || start_ok || full_bit) ? '0 : clk_cnt + 1'b1;
    end
  end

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

  // The shift register takes the 8 data bits and keeps the parity of what it took.
  always_ff @(posedge clk or negedge rst_n) begin : p_shift
    if (!rst_n) begin
      bit_cnt <= '0;
      shift   <= '0;
      parity  <= 1'b0;
    end else if (start_ok) begin
      bit_cnt <= '0;
      parity  <= parity_odd;
    end else if (sample && data_bit) begin
      bit_cnt <= bit_cnt + 1'b1;
      shift   <= {rx_q, shift[7:1]};
      parity  <= parity ^ rx_q;
    end
  end

  // The outputs: the byte, its strobe and the two error flags.
  always_ff @(posedge clk or negedge rst_n) begin : p_flags
    if (!rst_n) begin
      data       <= '0;
      valid      <= 1'b0;
      frame_err  <= 1'b0;
      parity_err <= 1'b0;
    end else begin
      valid <= frame_ok;
      if (frame_ok) data <= shift;
      if (start_ok) begin
        frame_err  <= 1'b0;
        parity_err <= 1'b0;
      end
      if (sample && !data_bit && (rx_q != parity)) parity_err <= 1'b1;
      if (stop_end && !rx_q)                       frame_err  <= 1'b1;
    end
  end
endmodule
