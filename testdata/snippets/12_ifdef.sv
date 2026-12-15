// A text-level choice made before the compiler sees the code.
module ifdef_gate (
  input  logic clk,
  input  logic en,
  output logic clk_gated
);
`ifdef FPGA
  assign clk_gated = clk;
`else
  logic en_latched;
  always_latch begin
    if (!clk)
      en_latched = en;
  end
  assign clk_gated = clk & en_latched;
`endif
endmodule
