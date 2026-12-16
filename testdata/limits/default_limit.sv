// Two blocks around the default limit of 15. `p_write` scores 15 and passes. `p_evict` scores 16.
module cache_ctrl (
  input  logic req,
  input  logic hit,
  input  logic write,
  input  logic full,
  input  logic dirty,
  input  logic locked,
  input  logic busy,
  input  logic flush,
  output logic wr_en,
  output logic evict
);
  // 1 + 2 + 3 + 4 + 5 = 15: equal to the limit.
  always_comb begin : p_write
    wr_en = 1'b0;
    if (req) begin
      if (hit) begin
        if (write) begin
          if (!locked) begin
            if (!busy)
              wr_en = 1'b1;
          end
        end
      end
    end
  end

  // The same shape and one more `if`: 16, one over the limit.
  always_comb begin : p_evict
    evict = 1'b0;
    if (flush)
      evict = 1'b1;
    if (req) begin
      if (!hit) begin
        if (full) begin
          if (dirty) begin
            if (!locked)
              evict = 1'b1;
          end
        end
      end
    end
  end
endmodule
