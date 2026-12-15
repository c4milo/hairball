// Runs of && and ||, and the same conditions written with & and |.
module logic_runs (
  input  logic valid,
  input  logic ready,
  input  logic stall,
  input  logic flush,
  output logic a,
  output logic b,
  output logic c
);
  always_comb begin
    a = 1'b0;
    b = 1'b0;
    c = 1'b0;
    if (valid && ready && !stall)
      a = 1'b1;
    if (valid && ready || flush)
      b = 1'b1;
    if (valid & ready | flush)
      c = 1'b1;
  end
endmodule
