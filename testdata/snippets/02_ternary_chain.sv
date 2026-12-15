// A priority selector written as a chain of ?: operators.
module ternary_chain (
  input  logic       sel_a,
  input  logic       sel_b,
  input  logic       sel_c,
  input  logic [7:0] a,
  input  logic [7:0] b,
  input  logic [7:0] c,
  input  logic [7:0] d,
  output logic [7:0] y
);
  assign y = sel_a ? a :
             sel_b ? b :
             sel_c ? c : d;
endmodule
