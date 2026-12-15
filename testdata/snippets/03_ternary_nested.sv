// A ?: inside the "true" side of another ?:.
module ternary_nested (
  input  logic       en,
  input  logic       sel,
  input  logic [7:0] a,
  input  logic [7:0] b,
  output logic [7:0] y
);
  assign y = en ? (sel ? a : b) : '0;
endmodule
