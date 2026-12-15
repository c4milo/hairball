// Next-state logic of a small state machine.
module fsm_next_state (
  input  logic clk,
  input  logic rst_n,
  input  logic start,
  input  logic ready,
  input  logic error,
  input  logic done,
  output logic busy
);
  typedef enum logic [1:0] {IDLE, LOAD, RUN, FAIL} state_e;
  state_e state_q, state_d;

  always_comb begin
    state_d = state_q;
    case (state_q)
      IDLE: begin
        if (start)
          state_d = LOAD;
      end
      LOAD: begin
        if (ready && !error)
          state_d = RUN;
        else if (error)
          state_d = FAIL;
      end
      RUN: begin
        if (done)
          state_d = IDLE;
      end
      default: state_d = IDLE;
    endcase
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n)
      state_q <= IDLE;
    else
      state_q <= state_d;
  end

  assign busy = (state_q != IDLE);
endmodule
