// A decoder: one selector compared with a list of constants.
module case_decoder (
  input  logic [1:0] opcode,
  output logic [1:0] alu_op
);
  localparam logic [1:0] ALU_ADD = 2'd0, ALU_SUB = 2'd1, ALU_AND = 2'd2, ALU_OR = 2'd3;

  always_comb begin
    unique case (opcode)
      2'b00:   alu_op = ALU_ADD;
      2'b01:   alu_op = ALU_SUB;
      2'b10:   alu_op = ALU_AND;
      default: alu_op = ALU_OR;
    endcase
  end
endmodule
