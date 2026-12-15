// Find the first request bit that is set.
module for_loop #(
  parameter int WIDTH = 8
) (
  input  logic [WIDTH-1:0] req,
  output logic [WIDTH-1:0] first_one
);
  logic found;

  always_comb begin
    first_one = '0;
    found     = 1'b0;
    for (int i = 0; i < WIDTH; i++) begin
      if (req[i] && !found) begin
        first_one[i] = 1'b1;
        found        = 1'b1;
      end
    end
  end
endmodule
