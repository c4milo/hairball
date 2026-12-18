// A timer for the tests of the baseline. With `--threshold 2`, its one block is over the
// limit.
module timer (
  input  logic       clk,
  input  logic       run,
  output logic [7:0] count,
  output logic       expired
);
  // 1 + 2 = 3.
  always_ff @(posedge clk) begin
    if (run) begin
      if (count != '0)
        count <= count - 1'b1;
    end
  end

  assign expired = (count == '0);
endmodule
