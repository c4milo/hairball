// The same hardware as 08, with the four conditions named once.
module flat_condition (
  input  logic       clk,
  input  logic       valid,
  input  logic       busy,
  input  logic       addr_hit,
  input  logic       write,
  input  logic [3:0] addr,
  input  logic [7:0] wdata
);
  logic [7:0] mem [16];
  logic       do_write;

  assign do_write = valid && !busy && addr_hit && write;

  always_ff @(posedge clk) begin
    if (do_write)
      mem[addr] <= wdata;
  end
endmodule
