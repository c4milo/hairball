// SPDX-License-Identifier: Apache-2.0

// A UART receiver: 8 data bits, least significant bit first, an optional parity bit and one
// stop bit.
//
// This is the "before" of the example in the README. It is written the way such code often
// grows: one clocked block that keeps the bit timer, the state, the shift register and the
// error flags. examples/after/uart_rx.sv is the same receiver after a cleanup.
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
  localparam logic [1:0] IDLE = 2'd0, START = 2'd1, DATA = 2'd2, STOP = 2'd3;

  logic [1:0]       state;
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

  // Two flops bring rx into the clock domain, and a third keeps its last value. They reset
  // to 0, the level of a busy line, so a frame that is under way when the reset ends is not
  // taken for a start bit.
  always_ff @(posedge clk or negedge rst_n) begin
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

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state      <= IDLE;
      clk_cnt    <= '0;
      bit_cnt    <= '0;
      shift      <= '0;
      parity     <= 1'b0;
      data       <= '0;
      valid      <= 1'b0;
      frame_err  <= 1'b0;
      parity_err <= 1'b0;
    end else begin
      valid <= 1'b0;
      if (state == IDLE) begin
        if (rx_prev && !rx_q) begin
          state   <= START;
          clk_cnt <= '0;
        end
      end else if (state == START) begin
        if (clk_cnt == HALF_BIT) begin
          if (!rx_q) begin
            state      <= DATA;
            clk_cnt    <= '0;
            bit_cnt    <= '0;
            parity     <= parity_odd;
            frame_err  <= 1'b0;
            parity_err <= 1'b0;
          end else begin
            state <= IDLE;
          end
        end else begin
          clk_cnt <= clk_cnt + 1'b1;
        end
      end else if (state == DATA) begin
        if (clk_cnt == FULL_BIT) begin
          clk_cnt <= '0;
          if (bit_cnt < 4'd8) begin
            shift   <= {rx_q, shift[7:1]};
            parity  <= parity ^ rx_q;
            bit_cnt <= bit_cnt + 1'b1;
            if (bit_cnt == 4'd7) begin
              if (!parity_en) begin
                state <= STOP;
              end
            end
          end else begin
            if (rx_q != parity) begin
              parity_err <= 1'b1;
            end
            state <= STOP;
          end
        end else begin
          clk_cnt <= clk_cnt + 1'b1;
        end
      end else begin
        if (clk_cnt == FULL_BIT) begin
          state <= IDLE;
          if (rx_q) begin
            if (!parity_err) begin
              data  <= shift;
              valid <= 1'b1;
            end
          end else begin
            frame_err <= 1'b1;
          end
        end else begin
          clk_cnt <= clk_cnt + 1'b1;
        end
      end
    end
  end
endmodule
