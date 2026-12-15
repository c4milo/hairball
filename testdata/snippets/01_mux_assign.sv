// A two-way selector (a "mux") written as one continuous assignment.
module mux_assign (
  input  logic       sel,
  input  logic [7:0] a,
  input  logic [7:0] b,
  output logic [7:0] y
);
  assign y = sel ? a : b;
endmodule
