// SPDX-License-Identifier: Apache-2.0
//
// Test input for hairball. The assignment in the always_comb block is not valid
// SystemVerilog on purpose: the parser cannot read that region, and the tool has
// to say so and still score the rest.
module unparsed_region (
  input  logic a,
  input  logic b,
  output logic y,
  output logic z
);
  assign y = a ? b : 1'b0;

  always_comb begin
    z = = ;
  end
endmodule
