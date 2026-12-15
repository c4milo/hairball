// A counter. The outer if/else is the reset frame that almost every
// clocked block has.
module counter_reset (
  input  logic       clk,
  input  logic       rst_n,
  input  logic       clear,
  input  logic       enable,
  output logic [7:0] count
);
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      count <= '0;
    end else begin
      if (clear)
        count <= '0;
      else if (enable)
        count <= count + 1'b1;
    end
  end
endmodule
