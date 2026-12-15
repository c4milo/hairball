// "case (1'b1)": each item is its own condition, checked in order.
module reverse_case (
  input  logic        irq_pending,
  input  logic        branch_taken,
  input  logic        is_jump,
  input  logic [31:0] pc,
  input  logic [31:0] irq_vector,
  input  logic [31:0] branch_target,
  input  logic [31:0] jump_target,
  output logic [31:0] next_pc
);
  always_comb begin
    priority case (1'b1)
      irq_pending:  next_pc = irq_vector;
      branch_taken: next_pc = branch_target;
      is_jump:      next_pc = jump_target;
      default:      next_pc = pc + 32'd4;
    endcase
  end
endmodule
