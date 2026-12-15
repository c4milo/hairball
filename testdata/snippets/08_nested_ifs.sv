// Four conditions, each inside the one before.
module nested_ifs (
  input  logic       clk,
  input  logic       valid,
  input  logic       busy,
  input  logic       addr_hit,
  input  logic       write,
  input  logic [3:0] addr,
  input  logic [7:0] wdata
);
  logic [7:0] mem [16];

  always_ff @(posedge clk) begin
    if (valid) begin
      if (!busy) begin
        if (addr_hit) begin
          if (write)
            mem[addr] <= wdata;
        end
      end
    end
  end
endmodule
