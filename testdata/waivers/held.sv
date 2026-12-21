// Two blocks over a limit of 2, each with a waiver that holds.
module arbiter (
    input  logic       clk,
    input  logic       rst_n,
    input  logic [2:0] request,
    input  logic       lock,
    output logic [2:0] grant,
    output logic       busy
);
  // hairball: allow 4, the order of the requests is the priority of the spec
  always_comb begin
    if (request[0]) grant = 3'b001;
    else if (request[1]) grant = 3'b010;
    else if (request[2]) grant = 3'b100;
    else grant = 3'b000;
  end

  /* hairball: allow 9, waits for a split of the lock */
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) busy <= 1'b0;
    else if (lock) begin
      if (request != 0) busy <= 1'b1;
    end
  end
endmodule
