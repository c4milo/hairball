// A small link layer for the tests of the baseline. With `--threshold 2`, five of its units
// are over the limit: two `always_ff` blocks with no label, a block with a label, a function
// and the scope of the module.
module link #(
  parameter int CRC = 1
) (
  input  logic       clk,
  input  logic       start,
  input  logic       ready,
  input  logic       last,
  input  logic       error,
  input  logic [7:0] in,
  output logic [7:0] out,
  output logic       busy,
  output logic       done,
  output logic       crc_ok
);
  // 1 + 2 + 3 = 6.
  always_ff @(posedge clk) begin
    if (start) begin
      if (ready) begin
        if (!error)
          out <= in;
      end
    end
  end

  // 1 + 2 = 3.
  always_ff @(posedge clk) begin
    if (ready) begin
      if (last)
        done <= 1'b1;
    end
  end

  // 1: under the limit.
  always_ff @(posedge clk) begin
    if (start)
      done <= 1'b0;
  end

  // An `if` with `&&`, an `else if` and an `else`: 4.
  always_comb begin : p_busy
    busy = 1'b0;
    if (start && !done)
      busy = 1'b1;
    else if (!ready)
      busy = 1'b1;
    else
      busy = error;
  end

  // A loop with an `if` in it: 1 + 2 = 3.
  function automatic logic parity(input logic [7:0] value);
    parity = 1'b0;
    for (int i = 0; i < 8; i++) begin
      if (value[i])
        parity = ~parity;
    end
  endfunction

  // A generate `if` with an `else if` and an `else`, charged to the scope of the module: 3.
  if (CRC == 0) begin : g_none
    assign crc_ok = 1'b1;
  end else if (CRC == 1) begin : g_parity
    assign crc_ok = parity(in);
  end else begin : g_both
    assign crc_ok = parity(in) ^ parity(out);
  end
endmodule
