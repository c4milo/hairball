// Waivers that do not hold, for a limit of 2. Each comment says what is wrong with the one
// that comes after it.
module faults (
    input  logic       clk,
    input  logic [3:0] a,
    output logic       v,
    output logic       w,
    output logic       x,
    output logic       y,
    output logic       z
);
  // The block scores more than the number.
  // hairball: allow 2, was two conditions
  always_ff @(posedge clk) begin
    if (a[0]) begin
      if (a[1]) v <= 1'b1;
    end
  end

  // The block is not over the limit.
  // hairball: allow 5, was a deep block
  assign w = a[0] ? a[1] : a[2];

  // There is no reason.
  // hairball: allow 5
  always_comb begin
    x = 1'b0;
    if (a[0]) begin
      if (a[1]) x = 1'b1;
    end
  end

  // The next line of code is a declaration.
  // hairball: allow 5, too far away
  logic spare;
  assign y = a[3]; // hairball: allow 5, on the wrong side

  // The number is missing, and then the unit has two.
  // hairball: off
  // hairball: allow 3, holds
  // hairball: allow 4, one too many
  always_comb begin
    z = spare;
    if (a[2]) begin
      if (a[3]) z = 1'b1;
    end
  end
endmodule
