// A build-time choice between two pieces of hardware.
module generate_if #(
  parameter bit USE_REG = 1'b1
) (
  input  logic clk,
  input  logic en,
  input  logic d,
  output logic q
);
  if (USE_REG) begin : g_reg
    always_ff @(posedge clk) begin
      if (en)
        q <= d;
    end
  end else begin : g_wire
    assign q = d;
  end
endmodule
